# Muse 官方网页客户端：批准卡与客户端能力协议

> 调研日期：2026-12-20。范围：只记协议事实，不抄任何仓库代码；未使用被禁止的叠号仓库。
> 目标问题：一个只做「聊天 + 批准卡」的第三方 iOS 客户端，最小能力集是什么？
>
> **先说结论**：批准卡和 `device_commands` 是两条完全不同的通道。
> `device_commands` 是「把本机工具借给模型调用」的通道，纯聊天客户端**不需要、也不应该注册**。
> 批准卡是 Sentinel（宿主侧权限权威）的通道，独立于聊天文本、也独立于 `client.invoke`。
> 最小集 = 聊天订阅/发送 + Sentinel 批准订阅与回传 + 对未知事件的容错渲染，**零个 device command**。
> 但 Sentinel 通道的原生端点/字段在公开资料里只钉到一半（见 §3.4 待实测清单），这是开工前必须抓包钉死的第一件事。

---

## 0. 证据分层（读本文前必看）

公开资料里混着三层东西，混为一谈会写错协议。本文每条事实都标层级：

| 层 | 是什么 | 可信度 | 用法 |
|---|---|---|---|
| **A. 原生 daemon 协议** | Noise 隧道内、官方网页/扩展与用户 VM daemon 之间的 RPC：`/chat/subscribe`、`/client/register-capabilities`、`client.invoke` 等 | 中高：来自逆向仓库 README 的协议笔记，细节到字段名，但非官方文档，可能随版本漂移 | 可作为实现依据，关键字段仍需实测复核 |
| **B. Sentinel 批准通道** | 宿主侧权限服务与客户端之间的批准请求/回传 | 中：架构与事件名有多源印证，端点路径与请求体字段公开资料未完整披露 | 语义可信，线格式待抓包 |
| **C. 第三方归一化 API** | useapi.net 把 Muse 包装成的 REST/SSE API（`approval`、`widget`、`file` 事件等） | 语义高、线格式为零：字段是该服务自创的归一化形状，**不是**原生线格式 | 只能用来理解「批准卡包含哪些信息」，不能照抄端点与字段名去连原生 daemon |

---

## 1. 通道全景

已钉死的连接骨架（A 层）：

1. 浏览器会话 cookie → `GET https://muse.ai/api/session` 拿专属 VM id；
   `POST https://muse.ai/api/hatch/token` 拿约 25 分钟有效的 `auth_token`。
2. `wss://hatch.metaaivm.com/v1/noise?vm_id=...&auth_token=...&app_id=hatch-web&app_version=2`，
   Noise_XX_25519_AESGCM_SHA256 三消息握手，内里是 protobuf RPC
   （`ServiceFrame` / `ServiceRequest` / 分块的 `NoiseTransportFrame`）。
3. 隧道内是 HTTP 式请求/响应：`POST /chat/subscribe` 开 NDJSON 事件流（全局 + 按 session 两路），
   `POST /chat/stream` 发一轮聊天，增量事件以 NDJSON 行回来
   （已知事件名：`delta.text_append`、`delta.message_done`、`delta.presentation`）。
4. 工具通道：`POST /client/register-capabilities` 注册工具集 → daemon 在事件流发 `client.invoke`
   → 客户端 `POST /client/invoke-result` 回结果。
5. 请求头注入 `x-app-id`、`x-request-id`；隧道内禁止带 `Authorization`/`Cookie`；
   用 `Accept-Encoding: identity` 避开 zstd。全局与 session 两路订阅会重复投递逐字节相同的
   NDJSON 行，客户端必须按行去重。VM 空闲休眠时 WS 返回 502，
   `POST /api/hatch/vm/wake` 唤醒（可能要几分钟）。

事件名前缀全集（A 层，来自逆向方的协议漂移监测）：`delta.`、`task.`、`client.`、`media.`、
`presence.`、`command.`、`session.`。不在这些前缀内的事件名被视为未知——
这也提示：**批准卡事件不在上述前缀里**，与 §3「批准走 Sentinel 独立通道」互相印证。

---

## 2. register-capabilities 与 device_commands

### 2.1 已钉死的事实（A 层）

- 端点：`POST /client/register-capabilities`（隧道内）。请求体里工具集位于
  `capabilities.device_commands`，每个 command 带 schema（命令名 + 参数 schema；
  模型看到的是工具目录条目，不是提示词注入）。
- 注册时带一个**持久化 node UUID**；daemon 把它配对为账号的一个「device」，
  在 Muse 设置里可见（形如 `muse-gateway #N`，显示名可由客户端决定）。
- **前置条件**：同一条连接上必须先做全局 `POST /chat/subscribe`，才能注册；
  能力绑定在 connection id 上，**断线重连后必须重新注册**。
- 注册的工具进入模型工具目录；模型决定调用时 daemon 在事件流发：
  `client.invoke {command_id, invoke_id, params_json}`，其中 `command_id` 是注册时的命令名，
  `params_json` 是 JSON 字符串（不是嵌套对象），`invoke_id` 是 uuid。
  事件可能还带 `session_id`（见下条跨应用防护）。
- 回结果：`POST /client/invoke-result`，必须走**收到 invoke 的同一条连接**；
  连接已死则该 invoke 在 daemon 侧失效。invoke 超时约 **125 秒**（daemon 侧）。
- **路由按连接/node，不按 session**：多轮并行共用一条连接时，一个监听者会偷走另一个的 invoke。
  推论（对本项目关键）：双账号群聊必须每账号一条独立连接，批准与 invoke 都按连接隔离；
  同账号多会话并行也要考虑一会话一连接。
- 跨应用防护的已知形态：invoke 若带自己的 `session_id` 且与当前轮 session 不符，
  逆向方选择拒绝并记日志——因为注册的 node 对同账号其他客户端（网页 agent）也可见，
  模型可能从别的会话调用你的 node。
- 另一组能力叫 `hatch_app_commands`，明确标注为 **web app UI 专用**，不是模型工具通道；
  逆向方特意不用它。纯聊天客户端默认不碰它（但见 §3.4：批准 UI 是否挂在它下面待查）。
- command 集合完全由客户端自选：逆向方注册过任意自定义工具（如 `read_file`），
  也注册过只读文件命令集 `list_dir`、`stat`、`read_text`、`zip_list`、`zip_read_text`
  作为常驻 presence node（默认关、显式开启才注册）。没有任何「必需 command」被提及。

### 2.2 未钉死（公开资料没有，禁止猜）

- 请求体除 `capabilities.device_commands` 外的完整字段：node UUID 的字段名、
  显示名字段名、每个 command schema 的确切键名（描述/参数/超时等）、
  `capabilities` 下是否还有别的子键（如 UI 能力声明、媒体能力声明）。
- `POST /client/invoke-result` 的请求体字段：成功结果与错误结果各自的键名与形状。
- 空 `device_commands`（空数组/空对象）是否被接受、注册响应体长什么样、错误码。
- `hatch_app_commands` 的结构与用途清单。

这些只能靠对官方网页客户端公开资源（JS bundle）做静态分析 + 自有账号抓包钉死，
不要照任何第三方仓库的代码形状抄。

### 2.3 不注册能力时服务端行为

- **纯聊天可行**（A 层推论，置信度高）：`chat/subscribe` + `chat/stream` 与注册是分开的步骤，
  注册只决定「模型工具目录里多出哪些本机工具」。逆向方的无工具请求
  （如标题生成）照常跑完；presence node 默认关闭也不影响聊天。
  仍建议实测两条路径：(a) 完全不发 register-capabilities 直接聊天；
  (b) 注册空工具集。哪条被接受用哪条，优先 (a)。
- **服务端工具不受影响**：VM 内的 shell、浏览器、连接器、媒体生成都是服务端能力，
  不依赖客户端注册。它们触发的权限请求走 Sentinel 批准卡（§3），照常出现——
  这正是「只做聊天+批准卡」成立的原因。
- **模型不会调用没注册的工具**：没进工具目录的 command 不会被 invoke。
  但同账号其他已配对 device（官方扩展、presence node 等）仍可能被模型调用，
  那与本客户端无关，其 invoke 不会路由到本连接。
- **意外收到 invoke 时**（陈旧注册、服务端 bug、跨会话调用）：
  不能装死——不回结果会让那一轮挂到 daemon 约 125 秒超时。
  应立即以错误结果回 `invoke-result`（错误体形状待 §2.2 钉死），并在 UI 上不打扰用户。
- **注册的代价**（不注册的理由）：账号设置里多一个可见 device、模型多一条调用本机的路径、
  跨会话被调用的攻击面、断线重注册与超时处理。聊天客户端全部不需要。

---

## 3. 批准卡（Sentinel 通道）

### 3.1 架构事实（B 层，多源印证）

- 批准的权威是 **Sentinel**：宿主侧独立组件，连接器动作与网络出口的唯一许可方。
  agent 只能提议，不能自批；批准状态 agent 写不了；真实凭据由 `hatch-authd` 持有，
  授权后才在网络边界替换。
- 需要批准时执行暂停，卡片在客户端 UI 里以结构化对话框出现，**不经过聊天文本**，
  用户的回答直达 Sentinel——聊天里说「同意」不是批准。
- 批准是严格能力：绑定具体连接器/目的地、具体动作，涉钱时绑定金额。
  可授予的范围由 Sentinel 决定，产品层见过的选项：仅一次、本任务、本会话、
  本站、本 Space、限时、永久（连接器）；购买类每次必问。
- 卡片形态不止一种：聊天内联卡、右侧面板待审列表、批量卡（多条批准分组）可互相转化；
  同一条批准有稳定的 approval ID 与 `policySubject`（形如
  `connector.gmail.users.messages.send`，标识「哪类动作」）。
  官方网页 DOM 上内联卡带 `data-testid="hatch-inline-approval-card"`，
  主按钮带 `data-hatch-approval-primary-action`——这是网页实现细节，
  证明卡片数据在客户端是结构化对象，但字段名不能从 DOM 属性反推线格式。
- 按钮文案随动作与语言变化（如 Gmail 发送卡是 Send / Always allow this recipient /
  Don't send），所以客户端必须按结构化选项渲染，不能写死「Allow/Deny」两按钮了事：
  选项集合是服务端下发的，客户端逐项渲染、原样回传选中项。

### 3.2 事件与回传：已钉死的部分（B 层）

- 原生侧存在实时观察通道：事件名 `approvals.snapshot`（快照）与 `needs_approval`，
  以及指向 Sentinel 的 `/approvals` 路径（架构图层面的标注）。
  决策值见过 `allow_once` 与 `deny_once` 这一对（原生桥接实现只暴露这两个，
  付款类批准在该桥上被 fail-closed 拦截、必须回官方 UI 确认）。
- 批准未答时该轮暂停、无终局事件；答完后继续，拒绝后 agent 绕开该动作继续。
  请求有过期时间，过期即超时终局。重连后未决请求会被重新下发，按 approval ID 去重。
- 后台/定时任务的批准会排队等用户回来，另有待审列表与活动日志可查——
  客户端不能假设批准只发生在当前聊天轮次内。

### 3.3 语义模型（C 层，useapi.net 归一化，仅供理解信息构成）

第三方归一化 API 把批准卡整理成下面的形状。**字段名是该服务自创的**，
但信息构成与产品行为吻合，可作为 UI 设计与抓包对照表：

- 事件 `approval`：`approvalId`、`title`（如 “Share info with deb.nodesource.com”）、
  `question`、`details[]`（`label`/`value` 明细，如 Host、Grants、Method）、
  `options[]`（`decision` + `label`，如 `allow_once`/`Allow once`、`deny`/`Deny`）、
  `expires`（ISO 8601）。
- 回传：`POST /chats/{chatId}/approvals/{approvalId}`，体含所选 `decision`
  （`allow_once` / `allow_always` / `deny`）；返回 `approvalId`、`decision`、`status`。
- 终局事件 `approval.resolved`：`approvalId`、`status`（approved/denied/timed_out）、`decision`。
- 聊天状态事件 `status`：`pending_user_confirmation` 表示本聊天在等自己的批准，
  答后 `user_confirmed` / `user_denied`。
- 未决列表：聊天对象里的 `pendingApprovals`；账号级跨聊天列表另有端点。

与 B 层对照可知：原生决策值至少含 `allow_once`，拒绝在原生桥是 `deny_once`、
在归一化 API 是 `deny`——**回传值必须以原生下发的 options 为准，逐字回传，不要自己造枚举**。

### 3.4 未钉死：开工前必须抓包钉死的清单（B 层线格式）

1. `approvals.snapshot` / `needs_approval` 的订阅方式：挂在 `/chat/subscribe` 全局流上，
   还是 Sentinel 独立服务/独立流？事件信封字段（类型字段名、approval 对象字段名）？
2. Sentinel `/approvals` 的完整路径、方法、请求体（approval id 字段名、decision 字段名、
   是否带 scope/范围字段）、响应与错误码（已决/过期/重复答）。
3. approval 对象原生字段：id、标题/问题、明细、options（每项的决策值与文案字段）、
   `policySubject`、关联 session/chat 标识、过期时间、是否含批量分组 id。
4. 批准是否依赖注册某种能力（如 `hatch_app_commands` 里的 UI 能力声明）才会被下发到本连接，
   还是只要订阅全局流就能收到。**这是「零注册」方案成立与否的关键实验。**
5. 多连接/多账号时批准的路由：按账号广播还是按连接定向？在官方网页已答的批准，
   本客户端如何收到终局并消卡（`approvals.snapshot` 全量对账是否足够）？

实验设计建议：自有账号、官方网页与自研探针并行，触发一条低风险批准
（如访问新站点的网络批准），全程记录原生事件原文，再在探针侧回传决策，
验证 agent 继续执行。付款类批准不要拿来做实验。

---

## 4. widget / options 卡片

- 语义（C 层归一化，置信度高）：助手消息里可带交互卡 `widget`，字段构成：
  `widgetId`、`messageId`、`kind`、`text`、`fallbackText`，以及按 kind 分的载荷：
  - `kind=option`：`options: string[]` 快捷回复选项，逐项渲染成按钮；
  - `kind=html`：`html` 图表/表格卡，只能在沙箱 iframe 里显示；
  - `kind=space_build_completed`：`name`/`summary`/`status`/`assetId`（建好的 web app）；
  - `kind=internal_link_action_card`：`title`/`subtitle`/`linkType`/`url`/`connectorId`/`imageUrl`
    （跳回 muse.ai 做连接器授权等）；
  - 其他 kind：原始 `data` 对象，渲染 `fallbackText` 兜底。
- 回答 option 卡（C 层）：回传所选下标（从 0 起）或自拟文本；
  本质上**答案就是一条新用户消息**。原生侧推论：点选项 = 把选项文本作为用户消息发送，
  不需要专用回传端点（待实测确认 widgetId 是否参与原生回传）。
- 原生线格式（A 层）未公开：widget 在 `delta.*` 事件与历史消息里的确切字段名未知。
  客户端策略：解析消息时容错提取卡片结构；认不出的 kind 一律显示 `fallbackText`/纯文本，
  绝不因未知卡片丢消息。`html` 卡在 iOS 上用沙箱 WKWebView 或直接降级为 fallback 文本，
  二选一在 UI 阶段定；`internal_link_action_card` 的 url 需带登录态打开，
  最小版可只显示标题+提示去官方端处理。

---

## 5. 子代理 / 后台任务事件

- A 层只钉到前缀：`task.*` 是已知事件族，另有 `session.*`、`presence.*`、`command.*`、`media.*`。
  具体事件名与字段公开资料未披露——不要编造。
- 产品行为（B/C 层）：子代理与后台任务在服务端跑，结果以新消息/状态变化回到聊天；
  后台任务触发的批准排队等待（§3.2）；聊天状态有 running/completed 等状态事件。
- 最小客户端策略：
  - `task.*` / `session.*` / `presence.*` / `command.*` / 未知事件：只做活动指示
    （如「正在工作」）与日志，**不阻塞聊天、不弹窗**；
  - 真正需要用户决策的只有 Sentinel 批准卡一条通道；
  - 断线重连后靠重新订阅 + 历史拉取对账，批准靠 snapshot 对账（§3.4-5），
    不假设事件不丢、不重。
- 双账号群聊注意：两账号各自一条连接、各自订阅，事件按连接分发到对应账号的 UI 状态，
  批准卡以 `(账号, approvalId)` 为键，互不影响。

---

## 6. 语音 / 图片 / 视频生成结果

- A 层原生：生成图片/视频时 daemon 发 `delta.presentation` 事件，指向 VM 媒体主机
  （`<vm-id>.metaaivm.com`）——该主机**只在 Noise 隧道内可解析**，
  原始 URL 拿出隧道没用，字节必须经隧道拉取。附件不绑定生成它的那条连接，
  任意连接可取，生成后数分钟内可取。兜底来源：终局 `message_done` 的 `resources[]`
  里有同一 URL，按 URL 去重避免重复展示。`media.*` 是已知事件前缀族。
  `delta.presentation` 除 URL 外的字段（类型、尺寸、alt 文本等）公开资料未披露，待抓包。
- C 层归一化（语义参考）：文件事件 `file` 字段为 `messageId`、`assetId`、
  `type`（image/video/audio/document）、`mime`、`bytes`、
  `origin`（generated=模型生成 / made=agent 工具制作）、播客音频另带 `podcastId`（封面另取）；
  活动事件 `activity` 给出阶段文本（如 “Generating image”）；
  一轮的全部媒体在终局事件里再列一遍，按 `assetId` 去重。
- 语音结论：公开资料里**没有独立的「语音结果事件」**——语音/播客音频与图片视频同走
  文件/presentation 通道，`type=audio` + mime 区分。iOS 侧按音频附件渲染播放器即可；
  实时语音通话是另一套通道，不在本项目范围。
- 上传方向（顺带钉死，A 层）：`chat/stream` 可带多模态 `items`，
  图片项形如 `{type:"image", mime_type, data_base64, filename}`，内联发送，无单独上传端点；
  续轮（工具结果后）无附件通道。最小版可先只做文本，附件后加。

---

## 7. 判断：只做聊天 + 批准卡的最小能力集

### 7.1 必须实现

| 能力 | 说明 |
|---|---|
| 登录态 → VM/token → Noise 连接 | 每账号一条独立连接；token 过期刷新；VM 休眠唤醒与 502 处理 |
| 全局 + session 两路 `chat/subscribe` | NDJSON 解析、逐行去重、断线重订阅 |
| `chat/stream` 发送与流式渲染 | `delta.text_append` 增量、`delta.message_done` 终局（transcript 为权威文本兜底） |
| 会话列表/历史 | 重连对账、群聊双号各自历史（端点细节属消息协议文档范围） |
| **Sentinel 批准订阅 + 渲染 + 回传** | snapshot/needs_approval 观察、按服务端 options 逐项渲染、原样回传 decision、终局消卡、过期处理（线格式按 §3.4 抓包） |
| widget 容错渲染 | option 卡可点（发送选项文本）、未知 kind 显示 fallbackText |
| 媒体容错渲染 | `delta.presentation` + `message_done.resources[]` 去重，字节经隧道拉取；认不出就显示占位，不丢消息 |
| 未知事件容错 | `task.*` 等只做活动指示；任何未知事件不崩、不阻塞 |
| 意外 invoke 的错误回传 | 不注册也防一手，避免一轮挂满 125 秒（错误体形状待钉） |

### 7.2 明确不做（零注册）

- **不注册任何 `device_commands`**：不配对 device、不给模型本机工具、不开 presence node。
  前提是 §3.4-4 实验通过（批准下发不依赖能力注册）；若实验发现必须注册某种 UI 能力，
  只注册那一种、且 `device_commands` 保持为空，两者分开验证。
- 不碰 `hatch_app_commands`（除非 §3.4-4 证明批准挂在它下面）。
- 不做实时语音、浏览器接管、连接器管理、权限设置页——批准卡里选范围已覆盖日常决策，
  深层设置引导用户去官方端。

### 7.3 风险与顺序

1. **第一风险**：Sentinel 线格式未钉死（§3.4）。在抓包实验通过前，批准卡只能算「语义清楚、
   线格式未知」，不能承诺工期。
2. **第二风险**：原生协议非官方公开，版本漂移真实存在（逆向方专门做了事件名漂移监测）。
   客户端要带协议自检：未知事件计数、关键事件缺失时中文报错卡在哪一步。
3. 顺序：先探针验证「零注册聊天 + 收到批准 + 回传成功」一条链，再写 UI；
   链不通就停在探针阶段汇报，不边猜边打包。

---

## 8. 来源与可信度

| 来源 | 用了什么 | 可信度 |
|---|---|---|
| Echiiiro453/muse-gateway（GitHub 公开仓库 README 与协议笔记）https://github.com/Echiiiro453/muse-gateway | §1 通道骨架、§2 注册/invoke/路由/超时、§5 事件前缀、§6 delta.presentation/resources、上传 items | 中高：逆向实测型文档，字段级细节多；非官方，可能漂移 |
| z1010223zero-pixel/telegram-muse-bridge（GitHub 公开仓库 README）https://github.com/z1010223zero-pixel/telegram-muse-bridge | §3.2 `approvals.snapshot`、`needs_approval`、Sentinel `/approvals`、`allow_once`/`deny_once` | 中：单一来源的架构标注，未见字段级披露 |
| useapi.net Muse API 文档 https://useapi.net/docs/api-muse-v1/chat-streaming-guide 与 https://useapi.net/docs/api-muse-v1/post-muse-chats-chatId-approvals-approvalId | §3.3、§4、§6 的归一化语义模型 | 语义高 / 线格式不适用：第三方自创形状，已在文中逐处标注 |
| Auto Approve for Muse 作者博客 https://blog.ezlo.me/en/blog/side-muse-auto-approve/ 与 https://blog.ezlo.me/en/blog/side-muse-batch-approvals/ | §3.1 卡片形态、policySubject、DOM 标记、文案随动作变化 | 中高：对官方网页实测的描述；DOM 细节非线格式 |
| Sentinel 架构解读 https://promptgenius.net/agents/concepts/agent-permission-design 与权限选项整理 https://www.alwaysongtm.com/how-to/muse-permissions-and-approvals | §3.1 架构与选项范围 | 中：二手整理，与 Meta 公开架构描述一致的部分可信 |

未使用：被禁止的叠号仓库；任何仓库的源代码（只读了 README/文档层面的协议描述）。
