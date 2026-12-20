# Muse 官方网页客户端实时通道协议

> 研究日期：2026-12-20。本文只记协议事实，不抄任何仓库的实现代码；未引用、未查看被排除的叠号仓库。
> 这是未公开的内部协议，无官方规格书，字段随时可能变。每条结论标注来源与可信度：
> **高**＝官方公开 SDK 与独立逆向实现互相印证；**中**＝单一逆向实现且自称实测跑通；
> **低**＝单一二手描述，未交叉验证；**未钉死**＝公开资料不足，需实机抓包/联调确认。

## 0. 来源

| 代号 | 来源 | 性质 |
| --- | --- | --- |
| [官方SDK] | Meta 官方 `meta/muse-gadget-sdk`（Apache-2.0，Linux `musegadget` 的 noise/framing/envelope/link_client 与 README）https://github.com/meta/muse-gadget-sdk | 官方公开，设备端（app_id 不同），但 Noise 传输层与网页端同一套 |
| [网关] | `Echiiiro453/muse-gateway`（MIT，逆向官方 Chrome 扩展/网页通道，README 协议笔记 + 其帧编解码所用的字段号）https://github.com/Echiiiro453/muse-gateway | 第三方逆向，自称实测跑通 |
| [抓包表] | `duclm1x1/Muse-Chat-MCP` 的真实会话抓包汇总 https://glama.ai/mcp/servers/duclm1x1/Muse-Chat-MCP | 第三方观察 |
| [SDK解读] | Gadget SDK 与 Tailscale 对比文 https://zenn.dev/nuits_jp/articles/2026-12-18-muse-gadget-sdk-vs-tailscale-hook?locale=en | 二手 |
| [3DS] | 第三方 3DS 客户端的协议摘要（会话列表/历史字段）https://miasma.bob.house/49aad608-bd55-4ae6-99d0-958c78f8cbd6?page=8 | 单一二手，低 |

## 1. 总览

通道是「WebSocket 上的 Noise 加密隧道，隧道里跑 HTTP 语义的 Protobuf RPC」：

```
HTTPS (muse.ai, Cookie 登录态)
  GET  /api/session            -> vm_id
  POST /api/hatch/token        -> auth_token（约 25 分钟）+ notary_token
  POST /api/hatch/vm/wake      -> 唤醒休眠 VM（WS 502 时）
        |
WSS wss://hatch.metaaivm.com/v1/noise?vm_id=..&auth_token=..&notary_token=..&app_id=hatch-web&app_version=2&request_id=<uuid>
        |  Noise_XX_25519_AESGCM_SHA256 三消息握手
        v
Protobuf RPC（多路复用 stream_id，请求/响应体为 JSON 或 NDJSON）
  POST /chat/subscribe              NDJSON 事件流（全局 + 按会话）
  POST /chat/stream                 发一轮消息
  POST /chat/cancel                 取消一轮
  POST /client/register-capabilities 注册客户端工具
  POST /client/invoke-result         回工具结果
  GET  /api/session/list             会话列表
  GET  /chat/history?limit=N         历史消息
```

注意骨架里漏了两个 query 参数：`notary_token` 与 `request_id`（[网关][抓包表] 均有
`notary_token`；`request_id` 为每连接新 UUID，是否必填未钉死）。`app_id=hatch-web`、
`app_version=2` 为网页端标识；官方 SDK 设备端用别的 app_id 且把令牌放
`Authorization: Bearer` 头而不是 query（[官方SDK]），说明 query 形式是网页端形态。

前置 HTTPS 细节（[网关]，中）：

- `GET https://muse.ai/api/session`（带登录 Cookie）返回 `vm_id`，或 `vms[]`
  里带 `endpoint_url` 的一项的 `vm_id`/`id`。
- `POST https://muse.ai/api/hatch/token`，体 `{"vmAddress":"<vm_id>.metaaivm.com","vmName":"<vm_id>"}`，
  返回 `token`（即 auth_token，有效期约 25 分钟）与 `notary_token`；若响应无
  notary，再 `POST /api/hatch/noise-notary-token` 体 `{"vmName":"<vm_id>"}` 取
  `notaryToken`。注意两处字段名大小写不同（`notary_token` vs `notaryToken`）。
- VM 休眠时 WS 升级返回 502；`POST /api/hatch/vm/wake` 体 `{"vm_id":".."}` 唤醒，
  可能要等数分钟再重连。

## 2. Noise 握手

协议名 `Noise_XX_25519_AESGCM_SHA256`，客户端是 initiator（发起方）。以下细节
[官方SDK] 与 [网关] 完全一致，可信度高；这正是标准 Noise XX，带三处实现特征。

### 2.1 初始化（prologue 为空）

- 无额外 prologue 数据：`h = ck = 协议名右填 0 到 32 字节`（协议名 28 字节），
  然后 `mixHash("")`，即 `h = SHA256(pad32(name) || "")`。等价于标准 Noise 的
  空 prologue，但注意标准实现对 ≤32 字节协议名是直接把 pad 后的名字当 h/ck、
  再 mixHash(prologue)；这里 prologue 为空串，所以多一次 SHA256。
- `mixHash(d)`：`h = SHA256(h || d)`。
- `mixKey(ikm)`：`ck, k = HKDF2(ck, ikm)`，其中 HKDF2 是 Noise 式两输出：
  `temp = HMAC-SHA256(ck, ikm)`，`o1 = HMAC(temp, 0x01)`，
  `o2 = HMAC(temp, o1 || 0x02)`；`ck=o1`，`k=o2` 作为新 CipherState 密钥，
  **nonce 重置为 0**（每次 mixKey 都换新 CipherState，这是与部分 Noise 库的差异点）。
- CipherState：AES-256-GCM，12 字节 nonce = `4 字节 0 || 8 字节大端计数器`，
  计数器从 0 起、每加密/解密一次加一；无密钥时 encrypt/decrypt 为明文直通
  （不加 16 字节 tag）。`encryptAndHash(pt)` 用当前 `h` 作 AD 加密，再
  `mixHash(密文)`；`decryptAndHash` 对称。

### 2.2 三条消息

| # | 方向 | 线格式 | 长度 |
| --- | --- | --- | --- |
| 1 | 客户端→VM | `e_pub(32) || payload`（此时无密钥，payload 明文） | 网页端 66 字节（见下）；官方 SDK 32 字节 |
| 2 | VM→客户端 | `re_pub(32) || Enc(rs_pub)(32+16) || Enc(payload2)(N+16)` | ≥96 字节 |
| 3 | 客户端→VM | `Enc(s_pub)(32+16) || Enc("")(16)` | 64 字节 |

步骤（标准 XX 的 `-> e` / `<- e, ee, s, es` / `-> s, se`）：

1. 客户端生成临时 X25519 密钥对 e，`mixHash(e_pub)`，payload 经
   encryptAndHash（无密钥＝明文，但仍 mixHash 进 h）。
2. VM 回 re_pub：`mixHash(re_pub)`，`mixKey(DH(e, re))`，解密得 VM 静态公钥
   rs_pub（48 字节密文），`mixKey(DH(e, rs))`，解密 payload2。
3. 客户端**新生成一对静态密钥 s**，`Enc(s_pub)` 后 `mixKey(DH(s, re))`，
   再加密空 payload。
4. `split()`：`k1, k2 = HKDF2(ck, "")`；initiator 的发送密钥=k1、接收密钥=k2，
   两边 nonce 都从 0 起。

### 2.3 payload 与静态密钥（关键结论）

- **msg1 payload**：网页端不是空的。[网关] 实测形态为 34 字节：
  `0x0A 0x20 || 32 字节随机`，即一个 Protobuf 字段 `field 1, bytes, 长度 32`，
  内容是两个 UUID 的字节拼接（纯随机）。语义未钉死（疑似连接/设备随机标识），
  但形态可照抄：每次连接现生成 32 字节随机数装进 field 1。[官方SDK] 设备端
  msg1 payload 为空、只发 32 字节 e_pub 也能连（不同 app_id），所以该字段
  可能只对 hatch-web 必填或仅为标识；不带是否被拒，未钉死，联调时先带上。
- **msg2 payload**：内容未钉死，[网关] 与 [官方SDK] 都直接丢弃不解析。
  实现上必须走完 decryptAndHash（影响 h），但不需理解内容。
- **msg3 payload**：空串（[网关][官方SDK] 一致，高）。
- **静态密钥不持久化**：客户端静态密钥对 s 在每次握手时现生成、用完即弃，
  不落盘、不复用（两来源一致，高）。身份认证靠 WS URL 里的
  auth_token/notary_token，不靠静态密钥；VM 的静态公钥 rs 也未见客户端做
  pinning/校验（[网关] 完全不验）。iOS 端无需为此建钥匙串存储。

## 3. WebSocket 帧格式

- 全部是 **binary message，一条 WS 消息 = 一条 Noise 消息**，无长度前缀、
  无子协议协商（[网关][官方SDK]，高）。握手三条消息各占一条 WS 消息；
  握手后每条 WS 消息是一个 NoiseTransportFrame 的密文。
- 传输加密：每个 NoiseTransportFrame 序列化后单独用发送 CipherState 加密，
  **AD 为空串**，密文 = `ciphertext || 16 字节 GCM tag`。nonce 按发送顺序
  递增，因此**加密与发送必须串行化**，并发请求若帧序与 nonce 序不一致，
  对端 AEAD 校验失败、连接变僵（[网关] 明确警告，中高）。
- 单帧明文上限由分块决定（见 §4），远低于 Noise 65535 上限。

## 4. Protobuf 消息（逐字段）

包名据 [网关] 为 `hatch.noise` / `noise_transport`。以下字段号、类型
[官方SDK] 与 [网关] 逐项一致，可信度高。proto3 语义：默认值字段可省略
（官方编码器省略 0/空，解码器给默认值）；未知字段跳过。

### 4.1 NoiseTransportFrame（最外层分块）

把一个 ServiceRequest（请求方向）或 ServiceResponse（响应方向）的序列化字节
切成 ≤65489 字节的块，每块一个帧、一条 WS 消息。

| 字段号 | 名 | 类型 | 说明 |
| --- | --- | --- | --- |
| 1 | chunk_id | int64 (varint) | 本次组装的随机 int64（可为负，按 int64 回绕解读） |
| 2 | chunk_index | uint32 (varint) | 0 起 |
| 3 | total_chunks | uint32 (varint) | 1..256，缺省按 1 |
| 4 | payload | bytes | 本块数据，≤65489 字节 |

- 空 payload 也发一帧（total=1、payload 空）。
- 接收端按 chunk_id 重组：total 不一致、index 重复/越界、单块超 65489 均报错。
  官方实现上限：同时待重组 16 个、组装总字节 16 MiB、60 秒过期（实现策略，
  非协议硬限，但可作 iOS 端参考值）。
- 65489 的来历：65535（Noise 消息上限）− 16（tag）− 帧头开销余量。

### 4.2 ServiceRequest / ServiceResponse（服务信封）

| 消息 | 字段号 | 名 | 类型 | 说明 |
| --- | --- | --- | --- | --- |
| ServiceRequest | 1 | service | enum (varint) | 目标服务，0 时可省略 |
| ServiceRequest | 2 | payload | bytes | 内含一个 ServiceFrame 序列化 |
| ServiceResponse | 1 | payload | bytes | 内含一个 ServiceFrame 序列化（无 service 字段） |

service 枚举：`0=DAEMON`（聊天等绝大多数 RPC）、`1=SENTINEL`（审批）、
`2=VAULT`、`3=AUTHD`、`6=GADGET`（官方 SDK 设备控制面）。[网关] 另记
`4=SSH_ACCESS`；5 未见定义。网页聊天只用 0；审批卡可能涉及 1（见 §7）。

### 4.3 ServiceFrame（多路复用帧）

| 字段号 | 名 | 类型 | 说明 |
| --- | --- | --- | --- |
| 1 | stream_id | int64 (varint) | 逻辑流号；客户端从 1 起逐请求递增 |
| 2 | request | ApplicationRequest | oneof |
| 3 | response | ApplicationResponse | oneof |
| 4 | body_chunk | BodyChunk | oneof |
| 5 | reset | Reset | oneof |

### 4.4 ApplicationRequest / ApplicationResponse / BodyChunk / Reset / Header

ApplicationRequest（HTTP 语义请求）：

| 字段号 | 名 | 类型 | 说明 |
| --- | --- | --- | --- |
| 1 | verb | string | `GET`/`POST` |
| 2 | path | string | 如 `/chat/stream`，可带 query |
| 3 | headers | repeated Header | |
| 4 | body | bytes | 请求体（JSON 字节）；大体可分多帧，见下 |
| 5 | end_body | bool | 体是否发完；单帧请求为 true |

ApplicationResponse：

| 字段号 | 名 | 类型 | 说明 |
| --- | --- | --- | --- |
| 1 | status | int32 (varint) | HTTP 状态码 |
| 2 | headers | repeated Header | |
| 3 | body | bytes | 首块响应体 |
| 4 | end_body | bool | true＝响应结束；流式响应为 false，后续走 body_chunk |

BodyChunk：`1=data (bytes)`，`2=end_body (bool)`。流式响应（subscribe、
chat/stream 的事件流）在首个 response 帧之后以 body_chunk 续传，
end_body=true 的块结束该流。请求方向同理可用 body_chunk 续传大请求体
（官方 SDK 有此用法；网页聊天一般单帧发完，end_body=true）。

Reset：`1=code (enum)`，`2=reason (string)`。code：`0=UNSPECIFIED`、
`1=CANCELLED`、`2=TIMEOUT`、`3=PROTOCOL_ERROR`、`4=REFUSED_STREAM`、
`5=INTERNAL_ERROR`、`6=SERVICE_UNAVAILABLE`。客户端主动取消一条流也是发
Reset(code=1)（与 §6 的 `/chat/cancel` 是两回事：前者断流，后者停生成）。

Header：`1=key (string)`，`2=value (string)`。

### 4.5 请求头惯例（[网关][官方SDK]，中高）

隧道内请求带：`x-app-id: hatch-web`、`x-request-id: <每请求新 UUID>`、
非 GET 带 `Content-Type: application/json`；subscribe 另可带
`Accept: application/x-ndjson`（官方 SDK）。[网关] 另带
`Accept-Encoding: identity` 避免 zstd 响应体，iOS 端建议照带。
隧道内**禁止** `Authorization`/`Cookie` 头（[网关] 称会被拒，中）。

## 5. RPC 路径清单（service=DAEMON，除注明外）

| 方法+路径 | 用途 | 来源/可信度 |
| --- | --- | --- |
| POST /chat/subscribe | NDJSON 事件流订阅 | 高 |
| POST /chat/stream | 发一轮消息 | 高 |
| POST /chat/cancel | 取消某会话当前生成 | 中（[网关]） |
| POST /client/register-capabilities | 注册客户端工具 | 中（[网关]） |
| POST /client/invoke-result | 回工具执行结果 | 中（[网关]） |
| GET /api/session/list | 会话列表 | 中（[网关][3DS]） |
| GET /chat/history?limit=N[&session_id=..] | 历史消息 | 中高（[官方SDK][3DS]） |
| POST /api/ping | 心跳保活（[网关] 每 20 秒） | 中，是否必需未钉死 |
| GET /identity | 身份探活（[网关] watchdog 用） | 低，响应结构未钉死 |
| GET /fs/raw/<path>、POST /fs/upload | VM 文件读写（官方 SDK 设备面） | 高（官方），网页令牌权限未钉死 |

[抓包表] 记的方法名 `chat.stream`/`chat.history`/`chat.mark_seen` 是其对
路径的点式记法；`mark_seen`（标已读）的确切路径与请求体未钉死
（疑似 `/chat/mark-seen` 或 `/api/session/...`，勿猜，联调抓包确认）。
完整路径表（网页端据称有两百余个）公开资料无可信全集，本文只列聊天必需集。

## 6. 聊天流程

### 6.1 订阅 POST /chat/subscribe

请求体 JSON，两种形态（[网关][官方SDK]，高）：

- 全局订阅：`{"capabilities":["delta_stream","chat_cancel"]}`（无 session_id）。
  绑定到主会话（primary）；注册 device_commands 前必须先有全局订阅。
- 按会话订阅：`{"session_id":"<uuid>","capabilities":["delta_stream","chat_cancel"]}`。
  官方 SDK 只发 `{"session_id":".."}`（不带 capabilities）也可，说明
  capabilities 可选；其确切作用未钉死，照带无害。

响应：首帧 response status=200 后，body 以 NDJSON 续传（每行一个 JSON
事件，`\n` 分隔；行可能跨 body_chunk 切分，需按字节缓冲拼行）。订阅流
不结束（无 end_body），断开即退订。会话不存在时 subscribe 返回 404
（官方 SDK 用此探测旁聊是否存在，高）。

- **无回放**：订阅只收之后的新事件（[网关] 称无 replay；官方 SDK 文档亦称
  live-only）。[网关] 提到请求体本可带 `after_*_seq` 类字段做续传，但它
  故意不带；字段确切名与语义未钉死。断线重连后靠 `/chat/history` 补齐。
- 全局与按会话订阅会收到**字节完全相同**的重复事件行，客户端需按整行去重
  （[网关]，中）。
- 先订阅、后发消息，否则可能漏掉本轮开头事件。

### 6.2 发消息 POST /chat/stream

请求体 JSON 字段（[网关][官方SDK]，高）：

| 字段 | 类型 | 必填 | 说明 |
| --- | --- | --- | --- |
| session_id | string (UUID) | 否 | 目标会话；省略＝主聊天；**新 UUID 即新建会话**（见 §6.4） |
| message | string | 是* | 用户文本 |
| capabilities | string[] | 否 | `["delta_stream","chat_cancel"]` |
| items | array | 否 | 多模态附件，见 §8；*有 items 时文本应同时放进 items 的 text 项（官方 SDK 称服务端只读 items），[网关] 则 message 与 items 并发亦可——两说并存，稳妥做法两处都放 |
| device_id | string | 否 | 设备端标识（官方 SDK）；网页端不带 |
| output_modality | string | 否 | `"text"`/`"voice"`（官方 SDK）；网页端不带 |
| device | string | 否 | 设备形态提示（官方 SDK）；网页端不带 |

注意：没有 chat_id 字段——会话标识统一叫 `session_id`（事件里偶见
`chat_context.chat_id` 是同一值的别名位置，见 §7）。

响应：该流本身只回一个确认（status 200 + 小 JSON 体，[网关] 只看 status；
官方 SDK 把响应 JSON 原样返回，字段构成未钉死，疑似含
ok/message_id/session_id）。**回复内容不在这条流上**，而是经 subscribe
事件流推送（§7）。发消息与收事件是两条独立的逻辑流，靠 session_id 关联。

### 6.3 取消 POST /chat/cancel

体 `{"session_id":".."}`，status 200 为成功（[网关]，中）。停掉该会话
正在进行的生成；随后事件流会出现 status=interrupted 的 message_done。

### 6.4 新建会话 / 主会话

没有独立的建会话接口：**向一个服务端没见过的 session_id（客户端自选 UUID）
发第一条 /chat/stream，即创建该旁聊**（[官方SDK] 明文 + [网关] 实测，高）。
[网关] 的「预物化」技巧：先用新 UUID 发一条内容为 `ok` 的 stream、立刻
/chat/cancel，约 1 秒会话即存在且无回复，再正常订阅使用；注意取消后会
迟到一个残余的 message_done，需吞掉别误判为下一轮结束。主聊天是账号的
primary 会话，其 session_id 从会话列表 `is_primary=true` 的一项取
（或发消息时省略 session_id）。

### 6.5 会话列表 GET /api/session/list

隧道内 GET，响应 JSON `{"result":{"sessions":[...]}}`（[网关]，中）。
[3DS] 记可带 query `?include_peer_sidechats=false`，每项字段含
`session_id`、`is_primary`、`title`、`unread_count`、`pinned`、
`archived`、`peer_sidechat` 及更新时间（字段名未逐一核实，低）。
排序/过滤（主聊天优先、置顶、按更新时间）是客户端行为。

### 6.6 历史消息 GET /chat/history

`GET /chat/history?limit=N`（主聊天）或 `&session_id=<uuid>`（旁聊）
（[官方SDK][3DS]，中高）。响应据 [3DS] 为
`{"result":{"chat_events":[...]}}`，行是事件对象，类型含 `message.user`、
`message.assistant`、`delta.message_done`，文本中可能夹 `[file:...]`、
`[image:...]` 占位。limit 上限：有说法称历史窗口最多回最近 50 条事件
（二手，中低）；官方 SDK 建议 limit=1 避免响应超帧限——那是设备端帧限，
网页端大响应靠 body_chunk 分块，不受此限，但仍建议分页小步取。
chat_events 每行的确切字段（id/时间/seq/分页游标）未钉死，联调时打印一份
真实响应再定模型；勿按猜测写死。

## 7. subscribe 事件

每行 JSON 信封：`{"type":"event","event":"<事件名>","payload":{...}}`
（高）。非 event 行忽略。已确认事件：

| 事件 | payload 关键字段 | 说明 |
| --- | --- | --- |
| delta.text_append | `session_id`、`text` | 文本增量，顺序拼接即回复正文 |
| delta.message_done | `session_id`、`status`、`transcript`、`resources[]` | 一条助手消息定稿，见下 |
| delta.presentation | `data.images[]`/`data.videos[]`、`display_text`、`reply_to_text` | 生成的图片/视频，见 §8 |
| task.status | `status`（如 `running`） | 任务/生成进行状态，约每 7 秒重复 running |
| agent.status | 未钉死 | 活动状态类 |
| client.invoke | `command_id`、`invoke_id`、`params_json` | 模型调用客户端工具，见 §9 |
| approvals.snapshot | 未钉死 | 待批准快照（批准卡）；字段需抓包 |
| sessions.updated | 未钉死 | 会话列表变化通知 |

另有 `model_lock` 一名在 [网关] 注释中作为协议噪声提及，形态未钉死。
事件全集未钉死；客户端必须容忍未知事件名（忽略并计数），这也是
[网关] 的协议漂移监测做法。

delta.message_done 细节（[网关]，中高）：

- `status` ∈ `completed` / `failed` / `interrupted`。failed 即本轮错误
  的主要信号；没有独立的 error 事件被确认，错误也可能以 /chat/stream
  的非 200 status 或流 Reset 形式出现，三处都要处理。
- `transcript.messages[]` 是定稿消息数组；最后一条的
  `content[]` 中 `type="text"` 项的 `text` 拼起来是权威全文，
  可用来校正增量拼接。content 项带 `recipient`，值为 `commentary`
  的是过程旁白（「我来生成…」类），不是最终答复。
- 一轮可能出现**多个** message_done：工具调用/生成媒体前先来一个
  commentary 的中间 done，之后才是最终 done。只凭第一个 done 收尾会截断。
  判据：中间 done 的 transcript 只有 commentary 文本。
- `resources[]`：本轮产出的附件清单，每项含 `kind`（image/video/…）、
  `label`、`mime`/`mime_type`、`size_bytes`，及 `metadata`（JSON 字符串）
  内的 `variants.original`（VM 媒体 URL）、`publication_id` 等；
  是 presentation 丢失时的兜底来源，按 URL 去重。
- 事件归属会话：`payload.session_id`，缺失时看
  `payload.chat_context.chat_id`；client.invoke 常两者皆无，靠它到达的
  订阅流/连接归属判定（见 §9）。

## 8. 附件与媒体

### 8.1 发送图片/文件（[网关][官方SDK]，高）

走 /chat/stream 的 `items` 数组，内联 base64，无独立上传接口：

```json
{"session_id":"<uuid>","message":"看看这张图",
 "capabilities":["delta_stream","chat_cancel"],
 "items":[
   {"type":"text","text":"看看这张图"},
   {"type":"image","mime_type":"image/png","data_base64":"<base64>","filename":"photo.png"}
 ]}
```

- item 类型：`text`（字段 text）、`image`、`file`（后两者字段
  `mime_type`、`data_base64`、可选 `filename`）。语音为
  `{"type":"file","mime_type":"audio/wav",...}`（官方 SDK）。
- 官方 SDK 限制（设备面）：图片 ≤2 MiB、mime 限 jpeg/png/gif/webp。
  [网关] 网页面实测探针（中）：txt/pdf/docx/xlsx/pptx/md/csv/json/zip
  的内容标记均被模型读到，PNG 像素内文字可读；畸形 base64 回 HTTP 500。
  网页面真实上限未钉死，iOS 端先按单附件 ≤10 MB、图片压缩后发送。
- `file_ref`（疑似先上传后引用的格式）两来源均未验证，不要用。

### 8.2 接收生成的图片/视频

delta.presentation 的 `payload.data.images[]`/`videos[]` 每项含
`label`、`mime`、`byte_len`、`width`、`height`、`duration_ms`（视频）、
`publication_id`、`variants.original`（URL）。该 URL 的主机是
`<vm-id>.metaaivm.com`，**公网 DNS 不解析，只能在 Noise 隧道内以
GET 请求取字节**（任意一条已连接的隧道即可，生成后数分钟内有效；
确切 path 形态照 URL 原样用）。iOS 端需把取回的字节缓存后本地展示，
不能把原 URL 直接交给系统图片加载。message_done 的 resources[] 是
同一附件的冗余来源（§7）。

## 9. 客户端工具（device_commands / client.invoke）

这是官方扩展让模型调用客户端本地能力的通道（[网关]，中）。普通聊天
客户端可以不注册任何工具，跳过本节；但事件流里仍可能收到
client.invoke（账号下其它已配对节点触发），应忽略或拒绝。

1. 先建全局订阅（§6.1），再 `POST /client/register-capabilities`，体：

```json
{"client_id":"<持久 UUID>","platform":"web","display_name":"<显示名>",
 "version":"0.0.0",
 "capabilities":{"data_sources":{},
   "device_commands":{"<command_id>":{"description":"..",
     "required":{"<参数名>":{"type":"string","description":".."}},
     "optional":{},"permissions":[],"timeout_ms":300000,
     "supports_background_execution":true}},
   "hatch_app_commands":{}}}
```

   `client_id` 持久化后该节点会作为账号的已配对「设备」出现在设置里；
   能力绑定在连接上，断线重连后须重新注册。`hatch_app_commands` 是
   网页 UI 命令面（模型不走它），响应含
   `accepted_hatch_app_commands`/`rejected_ids` 等字段（细节中低）。
2. 模型决定调用时，事件流推 `client.invoke`，
   payload `{"command_id":"..","invoke_id":"<uuid>","params_json":"<JSON 字符串>"}`。
   路由按**连接/节点**而非会话：并行多轮共用一条连接会串话，
   [网关] 因此一会话一连接；单连接单轮的客户端无此问题。
   服务端 invoke 超时约 125 秒。
3. 执行后 `POST /client/invoke-result`（同一条连接），体：
   成功 `{"invoke_id":"..","ok":true,"payload_json":"<JSON 字符串>"}`；
   失败 `{"invoke_id":"..","ok":false,"error":{"code":"..","message":".."}}`
   （失败形态为 [网关] 的推测实现，未实测，中低）。
4. 工具轮的事件序：中间 message_done（文本＝调用前旁白）→ 新消息开始
   的增量 → 最终 message_done，其 transcript 为权威全文。

批准卡（Sentinel 审批）与此不同：事件名为 approvals.snapshot，
操作面据第三方描述在 service=SENTINEL 的 `/approvals*` 路径上，
网页令牌可用、设备令牌 403。确切路径/请求体/事件字段**未钉死**，
是本协议最大的公开资料空白，联调时优先抓包这一块。

## 10. 未钉死清单（联调时逐项确认）

1. msg1 payload 的 32 字节随机字段语义、hatch-web 是否必填。
2. msg2 payload 内容。
3. WS query 中 request_id 是否必填；notary_token 缺失时的错误形态。
4. /chat/stream 确认响应的 JSON 字段。
5. subscribe 的 `after_*_seq` 续传字段名与语义；capabilities 取值全集。
6. approvals.snapshot 字段 + Sentinel 审批操作路径/请求体（批准/拒绝）。
7. sessions.updated、agent.status、task.status（除 status 外）字段。
8. /chat/history 的 chat_events 行字段、分页游标、limit 真上限。
9. /api/session/list 每项完整字段；mark_seen 路径与请求体。
10. 会话改名/归档/置顶/删除的路径（公开资料无可信描述）。
11. 媒体 URL 在隧道内 GET 的确切 path 形态与有效期。
12. 错误事件是否存在独立类型；failed 的 message_done 是否带错误详情字段。
13. 心跳必需性（WS ping 帧 vs POST /api/ping）与空闲断开时长。

## 11. iOS 实现要点（由上文直接推出）

- CryptoKit 有 X25519（Curve25519.KeyAgreement）与 AES-GCM、SHA256/HMAC，
  Noise XX 可手写约两百行；注意 mixKey 后 nonce 重置、nonce 大端计数、
  空 prologue 多一次 SHA256 这三处与通用 Noise 库的差异，别直接套库默认值。
- 发送侧串行队列：加密与 WS 发送同序（§3）。
- URLSessionWebSocketTask 发 binary message；每条消息即一帧，无长度前缀。
- Protobuf 手写编解码即可（字段少）；varint 注意 int64 负数 chunk_id/stream_id。
- 事件层：NDJSON 按字节拼行、整行去重、未知事件忽略、message_done 以
  transcript 校正全文、commentary 中间 done 不收尾。
- 一账号一条连接起步；多账号即多连接（各自 vm_id/token/订阅），
  client.invoke 按连接归属天然隔离。
