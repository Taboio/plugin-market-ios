# Muse 官方网页客户端协议：登录与账号

> 范围：`muse.ai`（Meta Muse / Hatch）邮箱验证码登录链、会话 cookie、VM/token 换取、名称头像、额度/订阅、错误状态。
> 日期：2026-12-20。内部接口无版本承诺，随时可能变；实现时以字段容错解析为准，不要写死单一形态。
> 方法：公开网页搜索 + GitHub 公开仓库的协议描述/抓包复盘交叉核对。未用真实账号登录、未发验证码。未使用 `ldjx7/multi-agent-account-manager`（叠号），未抄任何仓库代码；下文只记协议事实（端点、字段名、状态词）。
> 可信度标注：**实测**＝来源声称真机/真实账号抓包或端到端跑通；**多源一致**＝两个以上独立公开来源说法相同；**单源**＝只有一个来源，未交叉验证；**推断**＝由已知事实推导，联调时必须验证。

## 0. 一页结论

已有账号的邮箱验证码登录主链（多源一致）：

```text
GET  https://muse.ai/                                  拿初始 cookie（datr 等，可选但更稳）
POST https://muse.ai/api/auth/native/restart           → 201 {csrf_token, flow_state, saved_accounts, tos, password_encryption}
POST https://muse.ai/api/auth/native/send-otp          → 201 {registration_state:"otp_sent", flow, has_muse_account, password_login_available}
POST https://muse.ai/api/auth/native/confirm-otp       → 200 {redirect_to, auth_meta_session:{frl_access_token, frl_account_id}} + Set-Cookie: hatch_sess
   └ 或 200 {registration_state:"account_selection_required", accounts:[...]}（同一邮箱多个账号）
POST https://muse.ai/api/auth/native/select-account    → 200 同 confirm-otp 成功形态（仅选号分支）
POST https://muse.ai/api/auth/save-account             → 200 {}（提交/记住登录，合并其 Set-Cookie）
POST https://muse.ai/api/auth/check                    → 200 {ok, access_token, viewer_id, session_binding_id, outcome}
GET  https://muse.ai/api/session?vm_state=live         → 200 {status:"assigned", vm_id, endpoint_url, vm_state, ...}
POST https://muse.ai/api/hatch/token                   → 200 {token, notary_token?}   （token 即 WS 的 auth_token，约 25 分钟）
WSS  wss://hatch.metaaivm.com/v1/noise?vm_id=...&auth_token=...&notary_token=...&app_id=hatch-web&app_version=2&request_id=<uuid>
```

关键事实：

- 登录态的根本凭证是 cookie **`hatch_sess`**（约 880–890 字符，HttpOnly，`Max-Age=2592000` 即 30 天，`Domain=.muse.ai; Secure; SameSite=Lax`）。只带它一个 cookie 就能完成 auth/check → session → hatch/token → Noise 全链（实测，Orbweaver 单 cookie 对照实验；多源一致）。
- `frl_access_token` 是 Meta 账号层令牌，出现在 confirm-otp / select-account / register-completion / confirm-password 的响应体里。已有账号登录时**不需要用它**（hatch_sess 已由 Set-Cookie 下发）；不要落盘、不要打日志（多源一致）。
- CSRF 不是 cookie 抄写：`restart` 响应 JSON 的 `csrf_token`（约 43 字符）放进请求头 `X-Hatch-CSRF-Token`，后续 native 请求都带（多源一致）。
- 额度没有 REST 接口：走 Next.js Server Action `fetchSubscriptionAction`，`Next-Action` hash 随前端部署轮换，必须动态发现（单源详细文档 + 字段与 useapi.net 公开说明互证，见 §9）。
- 「Muse 本人」的名称/头像不在 HTTPS 账号接口里，在 Noise 隧道内 `GET /identity`（实测，见 §8）。Meta 账号本人的姓名/头像没有找到稳定公开接口（见 §8.2，未钉死）。

## 1. 通用请求头

### 1.1 登录链（native auth）每一步都带

| 头 | 值 | 说明 | 可信度 |
|---|---|---|---|
| `Content-Type` | `application/json` | 所有 native POST | 多源一致 |
| `Origin` | `https://muse.ai` | POST 必带；缺失在 auth/check 实测 403 | 实测 |
| `Referer` | `https://muse.ai/` | save-account 有来源用 `https://muse.ai/access/disclosure` | 多源一致 |
| `User-Agent` | 浏览器形态 UA | 与 sec-* 一起构成「浏览器一致性」检查 | 实测（缺失组合 403，单项未隔离） |
| `Sec-Fetch-Site` | `same-origin` | 缺失时边缘网关直接 `403 {"error":"Forbidden"}` | 实测/多源一致 |
| `Sec-Fetch-Mode` | `cors` | POST 必带 | 多源一致 |
| `Sec-Fetch-Dest` | `empty` |  | 多源一致 |
| `Cookie` | 本账号独立 cookie jar 的全部 muse.ai cookie | 每一步合并响应 `Set-Cookie` 后再发下一步 | 多源一致 |
| `X-Hatch-Waterfall-Id` | 客户端自生成 UUID | 同一次登录瀑布流全程复用同一个；restart 时生成新值 | 多源一致 |
| `X-Hatch-CSRF-Token` | `restart` 响应的 `csrf_token` | restart 本身不带（它负责签发）；send-otp 起每一步都带，包括 select-account、save-account | 多源一致 |
| `X-Hatch-Caa-Reg-Entry-Point` | `login_home` | 官方前端会带；实测省略也不报错 | 实测（可省略） |
| `X-Hatch-Activation-Source` | 视入口而定 | 同上，可省略 | 实测（可省略） |
| `Accept` | `application/json` | 推断的常规值，未见来源强调 | 推断 |

注意（推断，待 iOS 实机验证）：`Sec-Fetch-*` 在浏览器里是 forbidden header，`URLSession` 能否原样发出需实机抓包确认；若被系统剥掉，`POST /api/auth/check` 这类 POST 可能吃 403。GET `/api/session` 实测不带 `Sec-Fetch-*` 也能 200，403 主要卡 POST。

TLS 指纹：有来源称非 Chrome TLS 会被边缘重置，也有来源用普通 curl / 平台 TLS / TLS1.2-only 全部跑通并做了对照（Orbweaver，2026-11-28）。结论：**不依赖 Chrome TLS 指纹**（实测，后者有对照实验，更可信）；但 IP 信誉/地区风控仍然存在（见 §10）。

### 1.2 登录后控制面（auth/check、session、hatch/token、vm/wake）

- `Cookie: hatch_sess=...`（其余 cookie 有则一并带）。
- POST 同样带 `Origin` / `Referer` / `Sec-Fetch-*` / `Content-Type: application/json`。
- `Authorization: Bearer <access_token>`：官方前端在 hatch/token、vm/wake 上会带 auth/check 返回的 `access_token`；实测 hatch/token 只带 cookie 不带 Bearer 也能 200，反过来只有 Bearer 没 cookie 是 401。建议照官方带上，但不要把 auth/check 失败当成唯一死刑（实测）。
- `x-app-id: hatch-web`：部分客户端在 session 请求上带；Noise 隧道内 RPC 头也用它。HTTPS 控制面是否必需未证实（单源）。

## 2. 第 0 步：`GET https://muse.ai/`

- 作用：拿站点通用 cookie（如 `datr`、`ig_did`、`dpr`、`wd`、`theme`），未登录时可能经 `auth.muse.ai` 的 aymh 跳转链回来。
- 是否必需：有抓包复盘称裸请求无 cookie jar 时 native 接口多为 403；也有实测从 restart 直接起步用 curl 跑通。稳妥做法是先 GET `/` 并保存全部 Set-Cookie，再 restart（多源，结论取保守侧）。
- 未登录访问 `/` 返回 200 落地页，响应头可能带 `x-matched-path: /oidc/logged-out`，可据此判未登录（单源，2026-12 补充）。

## 3. `POST /api/auth/native/restart`

完整 URL：`https://muse.ai/api/auth/native/restart`

请求体（两种观测形态都可）：

```json
{}
```

```json
{ "resume": false }
```

`resume:false` 表示放弃旧瀑布流、重新开始；CSRF 过期自愈时前端就是重调 restart 并传 `resume:false`（多源一致）。

响应 `201`，关键字段（多源一致）：

| 字段 | 类型/观测 | 用途 |
|---|---|---|
| `csrf_token` | string，约 43 字符 | 后续请求头 `X-Hatch-CSRF-Token` |
| `flow_state` | string，常见 `"started"` | 状态机；还可能出现 `"new"`（随后前端 POST `{}` 到 `/api/auth/native/start`）、`two_factor_required`、`completion_required`、`reactivation_required`、`linking_disclosure_required`、`registration_blocked`、`ntp_upsell_restart_required`（后一组为读前端 bundle 所得，未实测触发，单源） |
| `saved_accounts_available` | bool | 本设备是否有已保存账号 |
| `saved_accounts` | array，可空 | 已保存账号列表；元素字段未钉死（见 §8.2） |
| `tos` | `{clause[], groups[], content_version}` | 欢迎/条款文案；`content_version` 形如 `ntp_welcome:hatch_v5_f2_muse+docs_v1`，注册分支要原样回传 |
| `password_encryption` | `{key_id, public_key}` | 密码登录/设密时客户端加密密码的公钥；`key_id` 为 0–255 整数，`public_key` 为 64 位 hex 或 base64。邮箱验证码登录用不到 |

Set-Cookie（抓包观测，单源详细清单；名字多源互证）：先以 `Max-Age=0` 清理旧的 `hatch_native_auth_csrf`、`hatch_native_auth_temp`、`hatch_native_auth_state`、`hatch_native_auth_provider_sso`、`hatch_native_auth_provider_completion`、`hatch_native_auth_provider_disclosure`、`hatch_native_auth_save_login`（host-only 与 `Domain=.muse.ai` 各一份），再写入：

| Cookie | 值长度观测 | Max-Age | 属性 |
|---|---|---|---|
| `hatch_native_auth_csrf` | 约 87 | 600 | HttpOnly; Secure; SameSite=Strict; Path=/ |
| `hatch_native_auth_temp` | 约 376 | 600 | 同上 |
| `hatch_native_auth_state` | 约 519 | 600 | 同上 |
| `hatch_native_auth_device` | 约 107 | 2592000（30 天） | 同上 |

注意 `hatch_native_auth_csrf` cookie（约 87 字符，带签名后缀）与响应体 `csrf_token`（约 43 字符）**不是同一个值**，服务端并行校验两个（单源抓包复盘，与多源「header 用 body 值」一致）。restart 不会重置已有的 `hatch_sess`、`__Host-hatch_one_tap`。

## 4. `POST /api/auth/native/send-otp`

完整 URL：`https://muse.ai/api/auth/native/send-otp`

请求体（多源一致）：

```json
{ "contact_point": "<邮箱或手机号>", "region": "US" }
```

- `contact_point`：邮箱或手机号，一个输入框两用。
- `region`：两字母地区码，前端按当前 locale/地区填（如 `US`、`CN` 均有观测）；有来源称无地区时可省略（单源）。它影响风控与文案，**不是**绕地区限制的开关。

响应 `201`（多源一致）：

| 字段 | 观测值 | 含义 |
|---|---|---|
| `registration_state` | `"otp_sent"` | 验证码已发 |
| `flow` | `"login"` 或 `"register"` | 已有账号走 login，新邮箱走 register |
| `has_muse_account` | bool | 该 contact_point 是否已有 Muse 账号 |
| `password_login_available` | bool | true 时可改走密码登录 `confirm-password`，不必收码 |

Set-Cookie：更新 `hatch_native_auth_state`（单源抓包）。

分支判断（多源一致）：

- `flow=login, has_muse_account=true`：正常已有账号，继续 confirm-otp。
- `flow=register, has_muse_account=false`：新账号注册分支，confirm-otp 后进 `completion_required`，要走 register-completion（见 §11），不是本 App 的主路径，但必须识别并给用户明确提示，不要误报登录成功。
- `password_login_available=true`：可提示用户改用密码（本协议文档不展开密码加密细节；`confirm-password` 请求体为 `{password:"#PWD_BROWSER:5:<ts>:<b64>", remember_device:true}`，响应与 confirm-otp 成功同形，单源抓包复盘）。

重发验证码：前端 bundle 里有 `POST /api/auth/native/resend-otp`，请求体疑似 `{}`，未实测（单源，读 bundle）。实现重发前需联调验证；退路是重新走 restart → send-otp。

## 5. `POST /api/auth/native/confirm-otp`

完整 URL：`https://muse.ai/api/auth/native/confirm-otp`

请求体（多源一致，字段取并集）：

```json
{
  "otp_code": "123456",
  "remember_device": true,
  "supports_muse_link_transparency": true,
  "security_key_related_origins": false,
  "return_to": "/"
}
```

- `otp_code`：6 位数字（邮箱码常见 6 位）。
- `remember_device`：true 时 `hatch_sess` 为 30 天持久 cookie（实测）。
- `supports_muse_link_transparency`：**必须为 true**，多源强调缺了会失败（注册分支尤其）。
- `security_key_related_origins`：观测到 true/false 两种都有成功样本，非关键字段。
- `return_to`：观测到 `"/"`，可带。

响应分三种形态：

### 5.1 已有账号成功：`200`

```json
{
  "redirect_to": "/",
  "auth_meta_session": {
    "frl_access_token": "<Meta 令牌，勿存勿打日志>",
    "frl_account_id": "<数字字符串>"
  }
}
```

Set-Cookie 下发 **`hatch_sess`**（实测：`Max-Age=2592000; Domain=.muse.ai; HttpOnly; Secure; SameSite=Lax`，值约 889 字符），同时可能下发/更新 `hatch_native_auth_device`、`datr` 等。拿到 hatch_sess 即登录成功，继续 save-account（§7）。

`redirect_to` 观测值有 `"/"` 与 `"/access"`：落到 `/access` 说明账号还没完成激活（年龄验证/条款/地区门，见 §10、§11），不能直接当可用账号。

### 5.2 同一邮箱多个账号：`200` + 选号

```json
{
  "registration_state": "account_selection_required",
  "accounts": [ { "...": "候选账号，字段见下" } ],
  "csrf_token": "<可能刷新，继续用最新值>"
}
```

- 触发条件：一个 contact_point 对应多个 Muse/Meta 账号（实测复现，Code-Hex/MuseKnock PR 描述，2026-12-06 生产复现）。
- `accounts[]` 元素字段**未完全钉死**：公开客户端的容错解析顺序为 ID 取 `id` / `account_id` / `abra_user_id` / `fbid` / `user_id`，展示名取 `name` / `display_name` / `email` / `contact_point` / `username`（单源，PR 描述）。这说明真实字段名在这些候选之内，但哪一个是现行字段需联调抓包确认。解析时按此顺序容错，选号时回传选中的 ID。
- 注意状态词在 `registration_state` 里，不是布尔字段；只查布尔 `account_selection_required` 会漏判（实测教训，多源转述）。

### 5.3 新账号：`200` + 待补全

```json
{
  "registration_state": "completion_required",
  "masked_contact": "l***@example.com",
  "tos": { "clause": [], "groups": [], "content_version": "ntm_create_account:..." }
}
```

这是注册分支，下一步是 register-completion（§11）。`tos.content_version` 要原样回传。

### 5.4 失败

- CSRF 过期/瀑布流错位：`403 {"type":"csrfFailed","title":"Request blocked","detail":"Refresh the page and try again.","status":403}`（实测样本）。自愈：restart(`resume:false`) 拿新 csrf + 新 waterfall，重新 send-otp。
- 验证码错误/过期：具体 `type` 未在公开来源中钉死（recovery 流程的错码是 `400 {"type":"invalidCode",...}`，confirm-otp 是否同名未证实，单源类比）。实现上把 4xx 的 `type/title/detail` 原样透传给 UI，不要自己编错误文案。
- checkpoint / 地区：见 §10。

## 6. `POST /api/auth/native/select-account`

完整 URL：`https://muse.ai/api/auth/native/select-account`

请求体（多源一致，取并集）：

```json
{
  "account_id": "<accounts[] 里选中的 ID>",
  "remember_device": true,
  "security_key_related_origins": false
}
```

最小形态只有 `{"account_id": ...}` 也有成功来源。带 `X-Hatch-CSRF-Token`（用 confirm-otp 响应里最新的 `csrf_token`，若有刷新）。

响应 `200`：与 confirm-otp 成功同形 `{redirect_to, auth_meta_session:{frl_access_token, frl_account_id}}` + Set-Cookie `hatch_sess`（多源一致）。选号后仍可能接两步验证分支（`two_factor_required`），响应要继续按状态机处理，不要假设一次到位（单源 PR 描述）。

## 7. `POST /api/auth/save-account`

完整 URL：`https://muse.ai/api/auth/save-account`（注意：不在 `/native/` 下，公开代码搜索中 `native/save-account` 零结果）

请求体：`{}`（多源一致）。带 `X-Hatch-CSRF-Token`；有来源 Referer 用 `https://muse.ai/access/disclosure`。

响应 `200`，响应体观测为 `{}`（单源 mock/样本）。作用与 cookie 下发存在来源分歧，如实记录：

- 一说 save-account 才下发 `hatch_sess`（ztkv 账号管理器注释）。
- 一说 confirm-otp 已下发 hatch_sess，save-account 是「让上游记住这个账号」的提交步，失败不影响本次登录、只是下次少一步（free-riding-agent 注释）。
- 还有客户端记录：跳过 save-account 保存的会话后来 auth/check 不过，要靠补调 save-account 修复（MuseAI-API 注释）。

结论（推断，保守）：**每一步的 Set-Cookie 都合并进 jar，save-account 必调**；它至少承担「保存登录/one-tap 凭据落盘」语义，可能下发或刷新 `__Host-hatch_one_tap` 等 cookie。save-account 失败时不要立刻判登录失败，先用 auth/check 验证 hatch_sess 是否可用。

相关：`__Host-hatch_one_tap` 是 one-tap 免密续签 cookie，有来源称其有效期约 90 天、可用它免验证码续签 hatch_sess（单源，未交叉验证；one-tap 登录接口本身未在公开来源中钉死）。本 App 第一版不要依赖它。

## 8. 名称与头像

这里有两套完全不同的「名称头像」，不要混：

### 8.1 Muse 本人（助手）的名称/头像：Noise 隧道内 `GET /identity`

- 传输：已建立 Noise 连接后，隧道内 HTTP 语义请求 `GET /identity`（不是 muse.ai 的 HTTPS 路径，拼到 muse.ai 域名下无效）。
- 响应（实测，Orbweaver）：

```json
{
  "ok": true,
  "result": {
    "name": "<Muse 名称>",
    "name_set": true,
    "path": "workspace/...",
    "updated_ms": 0,
    "avatar": {
      "image_exists": true,
      "video_exists": true,
      "canonical_path": "workspace/avatars/...",
      "chat_theme_color": "#RRGGBB",
      "image_path": "workspace/avatars/...",
      "darkmode_image_path": "workspace/avatars/...",
      "video_variants": {},
      "aspect_ratio_video_variants": {},
      "darkmode_video_variants": {},
      "call_idle_videos": {},
      "call_portraits": {},
      "video_call_eligible": false,
      "assets_revision": 0
    }
  }
}
```

- 头像文件本身：隧道内 `GET /media/raw/<path>`，`<path>` 为 `avatar.image_path` 等 workspace 相对路径（实测）。动态头像对应 `video_variants` 里的视频文件，同样走 `/media/raw/`。
- 这正是账号列表里每个账号应显示的「名称 + 头像」（每个 Muse 账号的助手形象不同）。代价是必须先连上该账号的 VM 才能拿；离线时只能用本地缓存的上次结果。

### 8.2 Meta 账号本人的姓名/头像：未钉死

公开来源里没有稳定的 HTTPS 接口能直接返回当前登录 Meta 账号的姓名/头像 URL：

- `POST /api/auth/check` 只给 `viewer_id`（数字 ID），无姓名头像（多源一致）。
- restart 的 `saved_accounts[]`、confirm-otp 的 `accounts[]`、aymh 的 `POST /api/auth/native/aymh-cards`（请求 `{"handle":"hatchaymh:..."}`，响应含 `accounts` / `meta_accounts` / `removal_ref`，单源抓包）都可能带展示名，但元素字段名没有公开样本钉死。
- 有第三方切换器工具靠扫描页面内嵌 JSON 里形如 `display_name` / `profile_pic_url` / `avatar_url` 的键来猜账号名（单源，启发式，不可作协议依据）。

实现建议：账号列表主展示用 §8.1 的 Muse 名称/头像 + 本地保存的登录邮箱；Meta 姓名/头像等联调抓包确认 `saved_accounts[]` / `accounts[]` 真实字段后再接，不要先写死猜测字段。

## 9. 登录后控制面三件套

### 9.1 `POST https://muse.ai/api/auth/check`

- 请求体：空或 `{}` 均有来源（页面内 `fetch('/api/auth/check',{method:'POST'})` 无 body 亦可，单源）。
- 成功 `200`（多源一致）：

```json
{
  "ok": true,
  "access_token": "<ABRA 前缀的 Meta 访问令牌>",
  "session_binding_id": "...",
  "viewer_id": "...",
  "outcome": "validated"
}
```

- 未登录/无 cookie：`401`（实测对照）。会话失效形态：`401 {"type":"hatchAdmissionInvalidated","reason":"session","status":401}`，服务端可能同时清掉 hatch_sess（多源一致）。
- 账号未激活（年龄验证/条款未完成）：`403 {"type":"hatchAdmissionInvalidated","reason":"activation","status":403}`（单源抓包样本）。
- 缺浏览器一致性头：`403 {"error":"Forbidden"}`，与登录失效的 401 是两回事，排查时先分清（多源一致）。
- 响应头可能带 `x-hatch-session-refreshed: 1`（表示会话 cookie 已被刷新，须合并 Set-Cookie）与 `x-hatch-auth-check-id`（单源）。

### 9.2 `GET https://muse.ai/api/session?vm_state=live`

- 不带 query 的 `GET /api/session` 也可用；`vm_state=live` 是官方前端/多家客户端的现行形态（多源一致）。
- 成功 `200` 关键字段（多源一致，取并集）：

| 字段 | 说明 |
|---|---|
| `status` | `"assigned"` 表示已分配 VM；`"unavailable"` 表示 VM 重启中；`"none"` 表示无默认 VM（未激活账号样本，单源） |
| `vm_id` | 个人 VM 的 UUID |
| `endpoint_url` | 形如 `wss://<vm_id>.metaaivm.com/` |
| `vm_state` | 如 `"UNKNOWN"`；实测它不是睡眠信号，VM 睡着时也可能读 UNKNOWN，不要拿它判活 |
| `vm_state_source` | 如 `"live"` |
| `vms` | 数组形态的 VM 列表（元素含 `is_preferred` 等，单源）；与顶层 `vm_id` 并存时优先顶层，缺失时取 `is_preferred=true` 的元素 |
| `vm_resolution_issue` | `status="unavailable"` 时出现，如 `{"kind":"retryable"}`；这是 VM 问题不是登录问题，稍后重试或 wake |

- 未登录：`401 {"error":"Authentication required","sessionRecovery":{"scope":"hatch","reason":"authentication"}}`（单源抓包样本）。
- 副作用：此请求被多家客户端当作会话续签/保活手段（响应可能 Set-Cookie 刷新 `hatch_sess` / `hatch_vml`，并带 `x-hatch-session-refreshed: 1`）。每次调用后合并 Set-Cookie（多源一致）。

### 9.3 `POST https://muse.ai/api/hatch/token`

请求体（多源一致）：

```json
{ "vmAddress": "wss://<vm_id>.metaaivm.com/", "vmName": "<vm_id>" }
```

- `vmAddress` 也可直接用 session 返回的 `endpoint_url`。
- 可选 `force_refresh: true` 强制换新 token（单源）。
- 头：cookie + `Authorization: Bearer <access_token>`（官方形态；实测只带 cookie 也能过）。

响应 `200`（多源一致）：

```json
{ "token": "s0:<JWT>", "notary_token": "<可选>" }
```

- `token` 即 WS 连接的 `auth_token`，有效期约 25 分钟（多源一致；JWT 自带过期时间，客户端应按过期前刷新，不要写死 25 分钟整）。
- `notary_token` 可能缺失；缺失时另有 `POST /api/hatch/noise-notary-token`，请求 `{"vmName":"<vm_id>"}`，响应 `{"notaryToken":"endorsement.v1...."}`（单源协议文档）。WS URL 里 notary 为可选参数。
- 偶发 `403 Forbidden` 瞬时失败、重试可过，有客户端做最多 5 次重试（单源）。重试要有退避，不要无间隔连打。

WS 连接（供对照，非本篇重点）：`wss://hatch.metaaivm.com/v1/noise?vm_id=<vm_id>&auth_token=<token>&notary_token=<可选>&app_id=hatch-web&app_version=2&request_id=<uuid>`，Noise_XX_25519_AESGCM_SHA256。token 改一字符 403、无 token 401、token 与 vm_id 不匹配 403、VM 睡眠 502（实测对照）。

VM 睡眠唤醒：`POST https://muse.ai/api/hatch/vm/wake`，请求体观测形态有 `{"vm_id":"...","retry_count":0,"connect_attempt_id":"<uuid>"}` 与注册流程用的 `{"wake_trigger":"mount","open_id":"<uuid>","away_ms":0}` 两种（多源，字段取并集发送更稳，推断）；响应 `200 {"status":"wake_requested"}`。唤醒后约 5–10 秒可连（实测）；唤醒已醒的 VM 无副作用。

## 10. 错误与门禁状态总表

错误响应通用形态（多源一致）：

```json
{ "type": "<机器可读类型>", "title": "<标题>", "detail": "<说明>", "status": 403 }
```

也有简形态 `{"error":"Forbidden"}` / `{"error":"Authentication required"}`。解析时两种都容错，UI 展示优先 `detail`，其次 `title`/`error`。

| 场景 | 信号 | 含义/处置 | 可信度 |
|---|---|---|---|
| 未登录/cookie 失效 | auth/check、session 返回 401；或 `type=hatchAdmissionInvalidated, reason=session` | 重新走邮箱验证码登录 | 实测/多源 |
| 账号未激活（未放行） | auth/check `403 hatchAdmissionInvalidated, reason=activation`；confirm 后 `redirect_to=/access`；session `status=none` | 年龄验证/条款/激活未完成，去官方网页完成，不要反复重试登录 | 单源样本+多源旁证 |
| 地区受限/候补 | bootstrap 落地 HTML 内嵌 `resolvedDestination="waitlist"` 或 `status.isGeoGated=true`；或 native 步 `403 {"type":"regionNotSupported"}`（读 bundle，单源）；网页文案 “Muse isn't available in your country or region yet” | 账号已注册但地区未开放；换已开放地区网络或等开放。`status` 里还有 `waitlistStatus`（如 `"admitted"`）、`hasHatchAccess`、`hasCompletedActivation`、`isTosAccepted` 可判读 | 多源一致（waitlist/isGeoGated）；regionNotSupported 单源 |
| checkpoint 真人验证 | 任一步 `403 {"type":"checkpointRequired","checkpointUrl":"..."}` | 触发 Meta 安全检查；只能去官方网页完成验证，App 内不要内嵌打开 checkpointUrl 硬闯（多家客户端选择转人工） | 单源读 bundle + 多源客户端处置 |
| CSRF 失效 | `403 {"type":"csrfFailed",...}` | restart 重开瀑布流、重发验证码 | 实测样本 |
| 缺浏览器一致性头 | `403 {"error":"Forbidden"}` | 补 Origin/Referer/Sec-Fetch-*/UA；与登录失效区分 | 实测/多源 |
| 选号 | `registration_state=account_selection_required` + `accounts[]` | 走 select-account（§6） | 实测 |
| 两步验证 | `registration_state=two_factor_required`（或 flow_state 同名）；响应可能带 `two_factor_methods[]` | 需 TOTP 等二次验证；公开来源有 `POST /api/auth/native/two-factor` 一说（单源），字段未钉死，第一版转官方网页完成 | 单源 |
| 注册待补全 | `registration_state=completion_required` | 新账号，走 register-completion（§11）或提示用户先去官网注册 | 多源 |
| 注册被拦 | `flow_state=registration_blocked` / `type=registrationBlocked` | 风控拦截（IP 信誉等），换网络稍后再试，不要连打 | 单源 |
| 验证码错误 | 4xx + problem 对象（type 未钉死） | 透传 detail；注意尝试次数限制未知，不要自动重试提交 | 推断 |
| 限流 | 429（有客户端文案提及 IP/账号级 429） | 退避 1–2 分钟；关掉多余 muse.ai 标签页 | 单源 |
| VM 睡眠 | WS upgrade 502；session 仍 assigned | vm/wake 后重试连接，不是登录问题 | 实测 |
| VM 重启中 | session `status=unavailable, vm_resolution_issue.kind=retryable` | 稍后重试 | 多源 |

关于「未放行」：公开来源里没有单一的 `not_admitted` 之类状态词；未放行实际表现为上面三类组合——`reason=activation`（未激活）、waitlist/isGeoGated（地区未开放）、`hasHatchAccess=false`。账号体检应组合 auth/check + session + 落地页状态判读，不要只看一个信号（多源客户端实践）。

## 11. 注册/激活分支（识别用，非主路径）

新邮箱 confirm-otp 后 `completion_required`，完整注册链（多源一致，细节单源抓包）：

```text
POST /api/auth/native/register-completion
  请求 {date_of_birth:"YYYY-MM-DD", tos_content_version:"<confirm 返回值>", remember_device:true}
       （另有来源称还带 first_name/last_name；字段集未完全钉死）
  响应 200 {redirect_to:"/access", auth_meta_session:{frl_access_token, frl_account_id}}
       Set-Cookie: hatch_sess（约 886 字符）；清理 hatch_native_auth_*、oauth_csrf_token，
       hatch_gw/hatch_vml/hatch_post_login_intent 多为 Max-Age=0 清理
POST https://auth.meta.com/hatch/session/bootstrap/
  Content-Type: application/x-www-form-urlencoded，body: frl_access_token=<...>
  → 302 到 auth.meta.com/oidc/callback/?code=...&state=... → 302 到 muse.ai/
  落地 HTML 内嵌 disclosureText/disclosureVersion（如 "HATCH_ROW_v0"）与地区门状态
POST /api/hatch/accept-tos
  请求 {saw_meta_ai_tos:false, client_request_timestamp:"<unix 秒字符串>",
        entry_point:"web_onboarding_flow", nux_type:"ROW",
        disclosure_version:"<落地页动态值>", disclosure_text:"<落地页动态原文>"}
  响应 200 {success:true}   （disclosure 必须用服务端动态值，写死会 403，多源一致）
POST /api/hatch/vm/wake     激活后唤醒 VM
GET  /api/hatch/invite      200 表示账号有效（邀请面板，见 §12）
```

年龄验证（$1 临时授权 checkout 等）夹在 bootstrap 与 accept-tos 之间，细节超出本篇范围；本 App 遇到 `redirect_to=/access` 或 `reason=activation` 时应引导用户去官方网页完成激活，而不是在 App 内复刻 checkout。

## 12. 额度 / 订阅

### 12.1 主接口：Next.js Server Action `fetchSubscriptionAction`

- 传输：`POST https://muse.ai/...`（页面路由如 `/settings/usage`；精确 POST 路径随前端实现，靠 `Next-Url` 头标明来源页，单源详细文档），HTTPS + 登录 cookie（`hatch_sess` 等），不需要 Noise 连接。
- 关键头（单源，2026-12 实测补充）：`Next-Action: <42 位 hex hash>`、`Accept: text/x-component`、`Next-Url: <页面路径>`、`x-deployment-id: <HTML 里 data-dpl-id 的值>`，外加 §1 的浏览器一致性头。
- 请求体：Next `encodeReply` 编码的 JSON 数组，参数对象 `{includeAgreement: boolean}`（默认 true；只要额度条可传 false）。精确 wire 形态置信度中，联调需抓包确认。
- **hash 会随前端部署轮换**（几乎每日部署）：不能写死。发现方法：带登录 cookie 抓已登录 HTML（`/`、`/settings`、`/settings/usage`）及嵌套 JS chunk，找 `createServerReference(..., "fetchSubscriptionAction")` 对应的 hash，逐个候选 POST 校验。未登录的落地页没有订阅 chunk，先判登录态再抓（单源，2026-12-20 更新）。
- 响应：RSC flight 多行文本，`subscription` 对象可能被拆到多行并以 `"$2"` 等引用拼接，数字可能序列化为 `"$n160000000"`，日期可能为 `"$D<iso>"`；解析器要先建行表再解引用（单源）。

响应 `subscription` 字段（单源完整样本，字段与 useapi.net 公开额度说明互证）：

| 字段 | 说明 |
|---|---|
| `tier.tierId` / `tier.name` / `tier.tierCode` / `tier.isPaid` / `tier.rank` | 套餐；免费档样本 `tierId="hatch_free", name="Muse Free", tierCode="HATCH_FREE", isPaid=false`。付费档 tierCode 有 `PRODUCT_TIER_1`（Power）、`PRODUCT_TIER_2`（Maximum）一说（useapi.net 公开说明，单源） |
| `usage.state` | `METERED` / `UNLIMITED` / `UNKNOWN` |
| `usage.percentUsed` | 0–100，周额度已用百分比 |
| `usage.resetsAt` | Unix 秒，额度重置时间 |
| `usage.quotaStatus` | 样本 `SUFFICIENT`；耗尽态枚举未钉死 |
| `statusSubtitle` / `usageRowLabel` / `usageRowValueLabel` | 服务端格式化文案，如 “Weekly limit resets on Nov 9”、“Free plan”、“3% used”，可直接展示 |
| `topupBalance` / `topupTotal` | 额外 token 池余额/总量（邀请奖励、购买的 Additional tokens，不过期） |
| `topupRowLabel` / `topupRowValueLabel` | 如 “Additional tokens”、“0% used (4B tokens left)” |
| `topupEligible` / `entryPointCtaLabel` / `managementActions` / `agreement` | 购买入口、升级 CTA、取消/续订等管理动作、协议周期（`agreement.currentPeriodEndTime` 等） |

刷新节奏：官方前端 React Query `staleTime` 60 秒；客户端建议前台可见时 60–120 秒轮询、发消息前后各刷一次（单源建议）。无官方额度推送；Noise `chat.stream` 不带剩余额度事件，网关方法表里也没有只读 `usage.*`/`quota.*` RPC（单源核查）。

相关 Server Action（hash 同样轮换，仅记名字）：`fetchSubscriptionPlansAction`（套餐列表）、`cancelSubscriptionAction`、`reactivateSubscriptionAction`、`mintPaymentPortalAction`、`redeemComplimentarySubscriptionAction`。购买/取消建议外链官方 Settings，不要在 App 内复刻支付。

### 12.2 邀请额度（控制面 HTTPS）

- `GET https://muse.ai/api/hatch/invite` → 200：字段含 `has_redeemed_invite_code`、`code`（自己的邀请码，未生成时 null）、`max_uses`、`uses_remaining`、`use_count`、`invite_link`、`share_text`、`reward` 等（多源一致，字段取并集）。
- `POST https://muse.ai/api/hatch/invite` 请求 `{}` → 生成/拉取自己的邀请码 `{code, max_uses, use_count, invite_link, share_text}`（单源抓包；`max_uses` 观测 30，也有 20 的说法，随 rollout 变）。
- `POST https://muse.ai/api/hatch/invite-code/redeem` 请求 `{"code":"<6 位>","supportsRedemptionStatus":true}` → `{success, redemptionStatus, waitlistStatus}`；`redemptionStatus` 观测值 `redeemed` / `already_redeemed` / `used_up` / `invalid`。注意先 vm/wake 再兑码，否则有效码也可能报 `invalid`（多源一致）。

## 13. Token 与会话刷新方式汇总

| 凭据 | 有效期 | 刷新方式 |
|---|---|---|
| `hatch_sess` cookie | 30 天（`Max-Age=2592000`，实测） | 无 refresh token 概念；靠控制面请求（auth/check、session）响应 Set-Cookie 滑动续期（`x-hatch-session-refreshed: 1` 时合并新 cookie）。是否真滑动、滑动幅度未钉死（多源实践 + 单源头观测）。彻底失效（401 reason=session）只能重新走邮箱验证码登录 |
| `hatch_native_auth_*` | csrf/temp/state 600 秒；device 30 天 | 每次 restart 重新下发；过期就 restart 重开瀑布流 |
| `__Host-hatch_one_tap` | 约 90 天（单源，未验证） | one-tap 免密续签 hatch_sess，接口未钉死，第一版不依赖 |
| `hatch_vml` / `hatch_gw` | vml 约 48 小时（单源）；新版会话可能根本不下发这两个 cookie（单源，2026-10 后观测） | session 请求顺带刷新；缺失不等于未登录，不要把它们当必需 cookie |
| `access_token`（auth/check） | 未钉死 | 每次需要时重新 POST auth/check 现取；有客户端缓存 15 分钟（单源实践） |
| `token`（hatch/token，即 WS auth_token） | 约 25 分钟 | 过期前或 WS 被拒（401/403）时重新 POST /api/hatch/token 换新，再完整重做 Noise 握手；不能在旧连接上热换 |
| `notary_token` | 未钉死（内嵌过期时间，如 `timeout:<epoch>` 一说，单源） | 随 hatch/token 一起换；缺失时单独调 noise-notary-token |
| `frl_access_token` | 未钉死 | 一次性交接令牌，用完即弃，不保存 |

保活实践（多源客户端）：长驻时周期性 `GET /api/session?vm_state=live`（合并 Set-Cookie）+ 按需 wake；有客户端每 600 秒轮换一次会话 cookie。频率别过高，避免触发风控/限流。

登出：前端 bundle 里有 `/api/logout`（单源读 bundle），语义（只退本会话还是全设备）未验证。App 内「移除账号」第一版只删本地 cookie 即可，不要贸然调 logout 把用户其他设备一起踢下线。

## 14. Cookie 清单总表

| Cookie | 何时下发 | 作用 | 必需性 |
|---|---|---|---|
| `hatch_sess` | confirm-otp / select-account / register-completion / save-account 的 Set-Cookie | 主登录会话，控制面与额度接口的根本凭证 | **必需，单独一个就够**（实测） |
| `hatch_native_auth_csrf` | restart | 与 header CSRF 并行校验的签名 cookie | 登录链必需 |
| `hatch_native_auth_state` | restart，send-otp 更新 | 瀑布流状态 | 登录链必需 |
| `hatch_native_auth_temp` | restart | 登录过渡状态 | 登录链带上 |
| `hatch_native_auth_device` | restart / confirm-otp | 设备标识，30 天；`remember_device` 相关 | 带上 |
| `hatch_native_auth_provider_sso` / `_completion` / `_disclosure` / `_save_login` | restart 时多被清理 | 第三方登录/保存登录过渡 | 有则带 |
| `__Host-hatch_one_tap` | 登录后 | one-tap 免密续签 | 可选 |
| `hatch_gw` | 登录后（旧版） | 网关相关 | 可选，新版可能没有 |
| `hatch_vml` | 登录后（旧版） | VM 租约 | 可选，新版可能没有 |
| `hatch_post_login_intent` | 登录过渡 | 登录后意图 | 可选 |
| `oauth_csrf_token` | completion 前后 | OIDC 过渡 | 有则带 |
| `datr` / `ig_did` / `dpr` / `wd` / `_fbp` / `ps_l` / `ps_n` / `theme` / `__stripe_mid` | 访问站点时 | Meta 站点通用/风控/偏好 | 有则带，datr 建议保留 |

存储要求：每账号独立 cookie jar，整体加密落盘（Keychain），日志永不打印 cookie/token 值，只记长度与状态码。

## 15. 本次无凭据实测记录（2026-12-20）

按任务要求尝试了无凭据验证，但本机环境直连 `muse.ai` 被出口代理以 `403 Forbidden` 拦截（TLS 隧道建立失败，请求未到达 muse.ai），文本抓取通道同样被拦。因此：

- 未能实测端点存在性、未登录响应形态、Set-Cookie 属性；上文所有「实测」均指公开来源作者的实测，已逐条标注来源类型。
- 这不证明端点不存在或协议有误，只证明本环境无直连出口。联调时应在真机/可达网络上先跑一遍无凭据探针：`GET /`、`POST restart {}`、`GET /api/session`（预期 401）、`POST /api/auth/check`（预期 401），记录状态码与 Set-Cookie 名字后再接登录链。

## 16. 未钉死清单（联调时逐项抓包确认）

1. `accounts[]` / `saved_accounts[]` 元素真实字段名（ID、展示名、头像）。
2. confirm-otp 错码/过期码的 `type` 与尝试次数限制；resend-otp 的确切请求体。
3. save-account 的响应体与它到底下发/刷新哪些 cookie；`__Host-hatch_one_tap` 续签接口。
4. two-factor 分支的接口与字段（`two_factor_methods[]` 形态、提交端点）。
5. `access_token` / `notary_token` 的确切有效期；hatch_sess 滑动续期的触发条件与幅度。
6. fetchSubscriptionAction 的精确 POST 路径与请求体 wire 形态；`quotaStatus` 耗尽态枚举；付费档完整字段。
7. iOS `URLSession` 发 `Sec-Fetch-*` 头是否被系统剥掉；被剥时 auth/check POST 是否 403。
8. `/api/logout` 语义（单会话/全设备）。

## 17. 来源

公开协议描述/抓包复盘（只取协议事实，未抄代码）：

- lichao199208/muse2api `docs/muse-auth-protocol-full.md`（抓包逆向复盘，2026-11-05）、`docs/museai/QUOTA.md` 与 `docs/museai/protocol.md`（qybaihe/botark，额度与控制面）。
- Uplift-Foundation/Orbweaver `docs/muse-findings.md`（真实账号对照实验：单 cookie、sec 头、curl 登录链、错误码，2026-11-28）。
- Echiiiro453/muse-gateway README（session → hatch/token → Noise 链，token 约 25 分钟）。
- nikships/muse-cli 及 museai-acp / muse-bot 的公开说明（hatch_sess 必需、auth/check + session 验证登录）。
- fierzone/MUSE_MCP 等 Muse-Chat-MCP 系列 README（auth/check 响应字段、vm/wake）。
- Code-Hex/MuseKnock PR #7（account_selection_required 实测复现与 accounts 容错解析）。
- duwqijlk/muse-protocol 及其公开转述（explainx.ai、baike.dev）：注册链、supports_muse_link_transparency、hatch_sess 下发点、waitlist/isGeoGated、invite 兑换 reason。注：该仓库无开源许可证，本篇只引用其公开描述的协议事实。
- ztkv/muse.ai-account-manager、he1pu/muse-team-kit、ThedoRap/free-riding-agent、mojyack/claude-light 等公开仓库的端点/字段注释（select-account、save-account 语义分歧来源）。
- useapi.net Muse setup 公开文档（quota.tier/percentUsed/resetsAt/quotaStatus、tierCode、topupLabel，2026-12-19 版）。
- 地区开放与 waitlist 文案：nodemaven、hail.so 等公开指南（2026-12）。

以上来源均为第三方逆向/转述，非 Meta 官方文档；字段与状态词可能随服务端部署变化，实现时保留容错与原始错误透传。
