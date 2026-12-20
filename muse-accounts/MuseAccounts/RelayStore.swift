import Foundation
import SwiftUI
import AVFoundation

// 中转客户端：只走 AWS（relay-aws.xiaomu.cyou），不再连 CF，避免显示 CF/串号。
// App 不直连 Muse、不存 Muse 密码；账号常驻在中转，断线由中转重连。
@MainActor
final class RelayStore: ObservableObject {
static let endpoints: [(key: String, label: String, base: String)] = [
("aws", "AWS 中转", "https://relay-aws.xiaomu.cyou"),
]

@Published var paired = false
@Published var relayLabel = "未连接"
@Published var relayOK = false
@Published var accounts: [RelayAccount] = []
@Published var sessions: [SessionInfo] = []
@Published var spaces: [SpaceItem] = []
@Published var tasks: [TaskItem] = []
@Published var approvals: [Approval] = []
@Published var groupMessages: [Msg] = []
@Published var chatMessages: [String: [Msg]] = [:] // accountKey -> 单聊
@Published var replying: Set<String> = [] // accountKey 正在回复
@Published var toast = ""
@Published var memoryEnabled = true
@Published var memoryText = ""
@Published var avatarCache: [String: Data] = [:]
@Published var mediaCache: [String: Data] = [:]
@Published var groupId = ""
@Published var groupEndpoint = "aws"
var groupIdsByEndpoint: [String: String] = [:] // 每分片一个群，跨分片并行派发
var historyGroupIds: [String: [String]] = [:] // 成员为当前账号子集的旧群，历史合并显示（加号后历史不丢）
var pendingGroupAccounts = Set<String>() // 群发在途账号，事件没带 group_id 时靠它归群
private var streamLastChunk: [String: String] = [:]
private var avatarPathByAccount: [String: String] = [:]
var accountAliases: [String: String] = [:] // ep|aid -> 可见账号 id（同邮箱双分片映射，防群头像名字对不上）

private var tokens: [String: String] = [:] // endpoint -> token
private var wsTasks: [String: URLSessionWebSocketTask] = [:]
private var seenFinal = Set<String>() // 回复去重：message_id / 内容指纹
private var streamMsgId: [String: String] = [:] // accountKey|session -> 流式消息 id
private var hiddenSessions = Set<String>()
private var knownGroupSessions = Set<String>() // accountKey|sessionId 群专用会话，不进旁聊列表
var activeChat: (account: RelayAccount, sessionId: String?)? = nil // 当前打开的单聊，定时同步
private var hiddenSpaces = Set<String>()
private var readBaseline: [String: Int] = [:] // session key -> 已读到的服务端未读数
private var started = false

init() {
for ep in Self.endpoints {
if let d = Keychain.load("relay-token-\(ep.key)"),
let t = String(data: d, encoding:.utf8),!t.isEmpty {
tokens[ep.key] = t
}
}
paired = !tokens.isEmpty
hiddenSessions = Set(UserDefaults.standard.stringArray(forKey: "hiddenSessions") ?? [])
knownGroupSessions = Set(UserDefaults.standard.stringArray(forKey: "knownGroupSessions") ?? [])
hiddenSpaces = Set(UserDefaults.standard.stringArray(forKey: "hiddenSpaces") ?? [])
readBaseline = (UserDefaults.standard.dictionary(forKey: "readBaseline") as? [String: Int]) ?? [:]
if let d = UserDefaults.standard.data(forKey: "tasks"),
let t = try? JSONDecoder().decode([TaskItem].self, from : d) { tasks = t}
}

func showToast(_ s: String) {
toast = s
Task { try? await Task.sleep(nanoseconds : 2_200_000_000); if toast == s { toast = ""}}
}

// MARK: 配对
func pair(code: String) async -> Bool {
var okAny = false
for ep in Self.endpoints {
guard let url = URL(string: ep.base + "/api/pair") else { continue}
var req = URLRequest(url: url)
req.httpMethod = "POST"
req.setValue("application/json", forHTTPHeaderField: "Content-Type")
req.httpBody = jsonData(["code": code])
req.timeoutInterval = 15
if let (data, resp) = try? await URLSession.shared.data(for : req),
(resp as? HTTPURLResponse)?.statusCode == 200 {
let token = jsonObject(data).str("token")
if !token.isEmpty {
tokens[ep.key] = token
Keychain.save("relay-token-\(ep.key)", Data(token.utf8))
okAny = true
}
}
}
if okAny { paired = true; await start()}
return okAny
}

func unpair() {
for ep in Self.endpoints { Keychain.delete("relay-token-\(ep.key)")}
tokens = [:]; paired = false; accounts = []
wsTasks.values.forEach { $0.cancel(with:.goingAway, reason: nil)}
wsTasks = [:]
}

// MARK: HTTP
private func base(_ ep: String) -> String {
Self.endpoints.first { $0.key == ep }?.base ?? Self.endpoints[0].base
}
@discardableResult
func api(_ ep: String, _ method: String, _ path: String, body: [String: Any]? = nil) async -> (Int, [String : Any]) {
guard let token = tokens[ep], let url = URL(string: base(ep) + path) else { return (0, [:])}
var req = URLRequest(url: url)
req.httpMethod = method
req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
req.timeoutInterval = 30
if let body {
req.setValue("application/json", forHTTPHeaderField: "Content-Type")
req.httpBody = jsonData(body)
}
do {
let (data, resp) = try await URLSession.shared.data(for: req)
return ((resp as? HTTPURLResponse)?.statusCode ?? 0, jsonObject(data))
} catch { return (0, ["error": error.localizedDescription])}
}
func apiData(_ ep: String, _ path: String) async -> Data? {
guard let token = tokens[ep], let url = URL(string: base(ep) + path) else { return nil}
var req = URLRequest(url: url)
req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
req.timeoutInterval = 30
guard let (data, resp) = try? await URLSession.shared.data(for : req),
(resp as? HTTPURLResponse)?.statusCode == 200 else { return nil}
return data
}

// MARK: 启动 / 刷新
private var refreshing = false
func start() async {
guard paired else { return}
for ep in Self.endpoints where tokens[ep.key] != nil { connectWS(ep.key)}
if started { return }
started = true
await refreshAll()
// 消息/旁聊同步：每 6 秒刷会话列表，每 30 秒刷空间（不扫描，省流量）
Task { [weak self] in
var tick = 0
while let self, !Task.isCancelled {
try? await Task.sleep(nanoseconds: 6_000_000_000)
guard self.paired else { continue }
tick += 1
await self.loadGroupMessages()
if let ac = self.activeChat { await self.loadChat(ac.account, sessionId: ac.sessionId, markRead: false) }
await self.refreshSessions()
if tick % 5 == 0 {
await self.refreshAccounts()
await self.refreshSpaces(scan: false)
}
}
}
}

func refreshAll() async {
if refreshing { return }
refreshing = true
defer { refreshing = false }
await refreshAccounts()
await ensureGroup()
await refreshSessions()
for a in accounts { await loadChat(a, markRead: false) }
await refreshSpaces()
await refreshMemory()
await refreshApprovals()
for a in accounts { await loadAvatar(a)}
}
func refreshAccounts() async {
var all: [RelayAccount] = []
var label = paired ? "AWS 中转 · 连接中" : "未连接"; var ok = false
for ep in Self.endpoints {
guard tokens[ep.key] != nil else { continue}
let (code, obj) = await api(ep.key, "GET", "/api/accounts")
if code == 200 {
if !ok { label = "AWS 中转 · 已连接"; ok = true}
for a in obj.arr("accounts") {
let aid = a.str("id"); if aid.isEmpty { continue}
all.append(RelayAccount(
id: "\(ep.key)|\(aid)", accountId: aid, endpoint: ep.key,
name: a.str("name"), email: a.str("email"), status: a.str("status"),
avatarRelayPath: a.str("avatar_relay_path"), themeColor: a.str("theme_color")))
}
}
}
// 同邮箱多分片去重：AWS 优先
var seen = Set<String>(); var dedup: [RelayAccount] = []
for a in all {
let k = a.email.isEmpty ? a.id : a.email.lowercased()
if seen.insert(k).inserted { dedup.append(a)}
}
if !dedup.isEmpty || accounts.isEmpty { accounts = dedup }
accountAliases = [:]
for a in all {
let k = a.email.isEmpty ? a.id : a.email.lowercased()
if let v = dedup.first(where: { ($0.email.isEmpty ? $0.id : $0.email.lowercased()) == k }) {
accountAliases[a.id] = v.id
}
}
relayLabel = label; relayOK = ok
for a in accounts { await loadAvatar(a)}
}

private var refreshingSessions = false
func refreshSessions() async {
if refreshingSessions { return }
refreshingSessions = true
defer { refreshingSessions = false }
var out: [SessionInfo] = []
for a in accounts {
let (code, obj) = await api(a.endpoint, "GET", "/api/accounts/\(a.accountId)/sessions")
guard code == 200 else { continue}
let list = obj.arr("sessions").isEmpty ? obj.dict("result").arr("sessions") : obj.arr("sessions")
for s in list {
let sid = s.str("session_id", "id"); if sid.isEmpty { continue}
let key = "\(a.id)|\(sid)"
if hiddenSessions.contains(key) || knownGroupSessions.contains(key) { continue}
out.append(SessionInfo(id: key, accountKey: a.id, sessionId: sid,
title: s.str("title").isEmpty ? "旁聊" : s.str("title"),
isPrimary: s.bool("is_primary"),
unread: displayUnread(key: key, server: Int(s.num("unread_count"))), serverUnread: Int(s.num("unread_count"))))
}
}
var seenIds = Set<String>()
out = out.filter { seenIds.insert($0.id).inserted }
if !out.isEmpty || sessions.isEmpty { sessions = out }
}

func displayUnread(key: String, server: Int) -> Int {
let base = readBaseline[key] ?? 0
if server < base { readBaseline[key] = 0; saveBaseline(); return server }
return max(0, server - base)
}
func saveBaseline() { UserDefaults.standard.set(readBaseline, forKey: "readBaseline") }
func markRead(_ s: SessionInfo) {
let cur = sessions.first(where: { $0.id == s.id })?.serverUnread ?? s.serverUnread
readBaseline[s.id] = cur
saveBaseline()
if let i = sessions.firstIndex(where: { $0.id == s.id }) { sessions[i].unread = 0 }
}
func refreshSpaces(scan: Bool = true) async {
var out: [SpaceItem] = []
var gotOK = false
for ep in Self.endpoints where tokens[ep.key] != nil {
let (code, obj) = await api(ep.key, "GET", scan ? "/api/spaces?scan=1" : "/api/spaces")
guard code == 200 else { continue}
gotOK = true
for s in obj.arr("spaces") {
let sid = s.str("id", "slug", "asset_id"); if sid.isEmpty { continue}
let key = "\(ep.key)|\(sid)"
if hiddenSpaces.contains(key) { continue}
let aid = s.str("account_id")
let acct = accounts.first { $0.endpoint == ep.key && $0.accountId == aid }
let aname = acct?.displayName ?? ""
let sdesc = s.str("summary", "desc")
let sname = s.str("name", "title")
let asset = s.str("asset_id", "slug")
// 构建完成事件不是空间：没名字没简介没链接的 web-artifact 记录直接过滤，防一排假空间
if sname.isEmpty && sdesc.isEmpty && s.str("url", "href", "link").isEmpty
&& (asset.hasPrefix("web-artifact") || asset.isEmpty) { continue }
let dedupKey = "\(ep.key)|\(aid)|\(asset.isEmpty ? sid : asset)"
if hiddenSpaces.contains(dedupKey) || out.contains(where: { $0.id == dedupKey }) { continue }
let sessTitle = sessions.first { $0.accountKey == (acct?.id ?? "") && $0.sessionId == s.str("session_id") }?.title ?? ""
let created = s.num("created_at")
let dateText: String = created > 0 ? { let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"; return f.string(from: Date(timeIntervalSince1970: created > 1e12 ? created / 1000 : created)) }() : ""
let fallbackName = (!sessTitle.isEmpty && sessTitle != "WhatsApp" && sessTitle != "旁聊") ? "\(sessTitle) · 空间" : (aname.isEmpty ? "空间 \(dateText)" : "\(aname) 的空间 \(dateText)")
let slugName = (!asset.isEmpty && !asset.contains("web-artifact")
&& asset.range(of: "^[a-z0-9][a-z0-9-]{2,60}$", options: .regularExpression) != nil
&& asset.range(of: "[0-9a-f]{8}-[0-9a-f-]{27,}", options: .regularExpression) == nil)
? asset : ""
var shownName = sname.isEmpty ? (slugName.isEmpty ? fallbackName : slugName) : sname
if out.contains(where: { $0.name == shownName }) {
shownName += " · \(String(asset.suffix(4)))"
}
out.append(SpaceItem(id: dedupKey, serverId: sid,
name: shownName,
desc: sdesc.isEmpty ? "已建好 · 点开查看" : sdesc, endpoint: ep.key,
url: s.str("url", "href", "link"), assetId: asset,
accountKey: acct?.id ?? "", sessionId: s.str("session_id"),
status: s.str("status")))
}
}
if gotOK || !out.isEmpty { spaces = out }
}

func refreshMemory() async {
for ep in Self.endpoints where tokens[ep.key] != nil {
let (code, obj) = await api(ep.key, "GET", "/api/memory")
if code == 200 {
let m = obj.dict("memory")
memoryEnabled = m.bool("enabled"); memoryText = m.str("text")
return
}
}
}

func saveMemory() async {
for ep in Self.endpoints where tokens[ep.key] != nil {
_ = await api(ep.key, "PUT", "/api/memory",
body: ["enabled": memoryEnabled, "text": memoryText])
}
showToast(memoryEnabled ? "记忆融合已开，全部号共享" : "记忆融合已关")
}

func resolveKey(_ ep: String, _ aid: String) -> String {
let raw = "\(ep)|\(aid)"
return accountAliases[raw] ?? accounts.first { $0.endpoint == ep && $0.accountId == aid }?.id ?? raw
}
func refreshApprovals() async {
for a in accounts {
let (code, obj) = await api(a.endpoint, "GET", "/api/accounts/\(a.accountId)/status")
guard code == 200 else { continue }
let st = obj.dict("status")
parseApprovals(accountKey: a.id, payload: ["approvals": st.arr("approvals")])
}
}

// MARK: 头像 / 媒体
func loadAvatar(_ a: RelayAccount) async {
guard !a.avatarRelayPath.isEmpty else { return}
if avatarCache[a.id] != nil && avatarPathByAccount[a.id] == a.avatarRelayPath { return }
if let d = await apiData(a.endpoint, a.avatarRelayPath) {
avatarCache[a.id] = d; avatarPathByAccount[a.id] = a.avatarRelayPath
}
}
func mediaPlayerItem(accountKey: String, path: String) -> AVPlayerItem? {
guard let a = accounts.first(where: { $0.id == accountKey }),
let token = tokens[a.endpoint] else { return nil }
let full = path.hasPrefix("/") ? path : "/api/accounts/\(a.accountId)/media?url=\(path.addingPercentEncoding(withAllowedCharacters:.urlQueryAllowed) ?? path)"
guard let url = URL(string: base(a.endpoint) + full) else { return nil }
let asset = AVURLAsset(url: url, options: [
"AVURLAssetHTTPHeaderFieldsKey": ["Authorization": "Bearer \(token)"]])
return AVPlayerItem(asset: asset)
}
func loadMedia(accountKey: String, path: String) async {
let lower = path.lowercased()
if lower.contains(".mp4") || lower.contains(".mov") || lower.contains(".m4v") { return }
let key = accountKey + "|" + path
guard mediaCache[key] == nil,
let a = accounts.first(where: { $0.id == accountKey}) else { return}
let full = path.hasPrefix("/") ? path : "/api/accounts/\(a.accountId)/media?url=\(path.addingPercentEncoding(withAllowedCharacters:.urlQueryAllowed) ?? path)"
if let d = await apiData(a.endpoint, full) { mediaCache[key] = d}
}

// MARK: 单聊
func appSessionId(_ a: RelayAccount) -> String {
let k = "app-session-\(a.id)"
if let s = UserDefaults.standard.string(forKey: k) { return s}
let s = UUID().uuidString
UserDefaults.standard.set(s, forKey: k)
return s
}
func loadChat(_ a: RelayAccount, sessionId: String? = nil, markRead shouldMark: Bool = true) async {
let sid = sessionId ?? appSessionId(a)
if shouldMark, let s = sessions.first(where: { $0.accountKey == a.id && $0.sessionId == sid }) { markRead(s) }
let listKey = sessionId == nil ? a.id : a.id + "|" + sid
let (code, obj) = await api(a.endpoint, "GET",
"/api/accounts/\(a.accountId)/history?session_id=\(sid)&limit=50")
guard code == 200 else { return}
var msgs: [Msg] = []
var occurrence: [String: Int] = [:]
for m in obj.arr("messages") {
let text = m.str("text", "content"); if text.isEmpty && m.arr("media").isEmpty { continue}
let seedBase = listKey + "|" + m.str("role") + "|" + Self.normalizeText(text)
+ "|" + mediaPaths(m).map { ($0 as NSString).lastPathComponent }.joined(separator: ",")
let occ = occurrence[seedBase, default: 0]; occurrence[seedBase] = occ + 1
msgs.append(Msg(id: m.str("id").isEmpty ? Self.stableMsgId(seedBase + "|\(occ)") : m.str("id"),
role: m.str("role").isEmpty ? "assistant" : m.str("role"),
text: text, accountKey: a.id, sessionId: sid,
mediaPaths: mediaPaths(m)))
}
let cleaned = dedupMsgs(msgs)
// 历史还没收录的本地消息（刚发的/流式中）保留，避免闪没和跳动
let local = (chatMessages[listKey] ?? []).filter { l in
let lt = Self.normalizeText(l.text)
return !cleaned.contains { c in
if c.id == l.id { return true }
guard c.role == l.role else { return false }
let ct = Self.normalizeText(c.text)
if !lt.isEmpty && !ct.isEmpty && (ct == lt || ct.hasPrefix(lt) || lt.hasPrefix(ct)) { return true }
return lt.isEmpty && !Set(c.mediaPaths.map { ($0 as NSString).lastPathComponent })
.isDisjoint(with: l.mediaPaths.map { ($0 as NSString).lastPathComponent })
}
}
chatMessages[listKey] = dedupMsgs(cleaned + local.filter { !$0.done || Date().timeIntervalSince($0.time) < 180 })
}
private func mediaPaths(_ m: [String: Any]) -> [String] {
var out: [String] = []
if let arr = m["media"] as? [Any] {
for item in arr {
if let s = item as? String { out.append(s)}
else if let d = item as? [String : Any] {
let p = d.str("relay_path", "url", "path")
if !p.isEmpty { out.append(p)}
}
}
}
var seenBase = Set<String>(); var dedup: [String] = []
for p in out { let b = (p as NSString).lastPathComponent; if seenBase.insert(b).inserted { dedup.append(p) } }
return dedup
}
// 文本去重：整段重复、逐句重复、逐行重复都压掉（定稿/历史拼接常见）
static func normalizeText(_ raw: String) -> String {
var t = raw
if let r = t.range(of: "【我这次说的话】") { t = String(t[r.upperBound...]) }
else if t.contains("【群聊里上一条回复】") || t.contains("【共享记忆】") { return "" }
t = t.replacingOccurrences(of: "\\[\\[hatch_widget:[^\\]]+\\]\\]", with: "", options: .regularExpression)
t = t.replacingOccurrences(of: "sandbox://\\S+", with: "", options: .regularExpression)
t = t.trimmingCharacters(in: .whitespacesAndNewlines)
// 整段重复 2/3/4 遍（无分隔拼接）只留一遍，反复压到不再重复
var changed = true
while changed {
changed = false
for n in [2, 3, 4] where t.count >= n && t.count % n == 0 {
let unit = t.count / n
let idx = t.index(t.startIndex, offsetBy: unit)
let head = String(t[..<idx])
if String(repeating: head, count: n) == t { t = head; changed = true; break }
}
}
var lines: [String] = []
for line in t.components(separatedBy: "\n") {
if lines.last != line { lines.append(line) }
}
t = lines.joined(separator: "\n")
// 逐句去重：同一句连着出现两次只留一次
var parts: [String] = []; var cur = ""
for ch in t {
cur.append(ch)
if "。！？!?；;".contains(ch) { parts.append(cur); cur = "" }
}
if !cur.isEmpty { parts.append(cur) }
var out: [String] = []
for part in parts {
let key = part.trimmingCharacters(in: .whitespacesAndNewlines)
if key.isEmpty { continue }
if out.last?.trimmingCharacters(in: .whitespacesAndNewlines) == key { continue }
out.append(part)
}
return out.joined().trimmingCharacters(in: .whitespacesAndNewlines)
}
private func dedupMsgs(_ msgs: [Msg]) -> [Msg] {
var out: [Msg] = []
for var m in msgs {
m.text = Self.normalizeText(m.text)
if m.text.isEmpty && m.mediaPaths.isEmpty { continue }
// 相邻同角色同账号同文 = 同一条（历史+定稿各一份），只留一条
if let last = out.last, last.role == m.role, last.accountKey == m.accountKey,
last.text == m.text, !m.text.isEmpty {
if out[out.count - 1].mediaPaths.isEmpty { out[out.count - 1].mediaPaths = m.mediaPaths }
continue
}
if out.contains(where: { $0.id == m.id }) { continue }
// 非相邻重复（群里被别人回复隔开的历史+定稿各一份）：同账号同文且时间接近只留一条
if !m.text.isEmpty, out.contains(where: {
$0.role == m.role && $0.accountKey == m.accountKey && $0.text == m.text
&& abs($0.time.timeIntervalSince(m.time)) < 120
}) { continue }
out.append(m)
}
return out
}
static func stableMsgId(_ seed: String) -> String {
var h1: UInt64 = 1469598103934665603
for b in seed.utf8 { h1 = (h1 ^ UInt64(b)) &* 1099511628211 }
return "h\(h1)"
}

func sendChat(_ a: RelayAccount, text: String, image: Data?, sessionId: String? = nil) async {
let sid = sessionId ?? appSessionId(a)
let listKey = sessionId == nil ? a.id : a.id + "|" + sid
var list = chatMessages[listKey] ?? []
list.append(Msg(id: UUID().uuidString, role: "user", text: text,
accountKey: a.id, sessionId: sid))
chatMessages[listKey] = list
replying.insert(a.id)
var body: [String: Any] = ["session_id": sid, "message": text]
if let image {
body["items"] = [["type": "image", "mime_type": "image/jpeg",
"data_base64": image.base64EncodedString(), "filename": "photo.jpg"]]
}
let (code, obj) = await api(a.endpoint, "POST", "/api/accounts/\(a.accountId)/send", body: body)
if code != 200 {
replying.remove(a.id)
showToast(obj.str("error").isEmpty ? "发送失败，检查中转连接" : obj.str("error"))
} else {
pollChat(a, sessionId: sessionId)
}
}
// 秒收兜底：发送后 1.2 秒一轮拉历史，新回复一出现就显示，不等事件流
private var polling = Set<String>()
func pollChat(_ a: RelayAccount, sessionId: String? = nil) {
let key = a.id + "|" + (sessionId ?? "")
guard !polling.contains(key) else { return }
polling.insert(key)
let listKey = sessionId == nil ? a.id : a.id + "|" + sessionId!
let beforeCount = (chatMessages[listKey] ?? []).filter { $0.role == "assistant" && $0.done }.count
Task {
defer { polling.remove(key) }
for _ in 0..<50 {
try? await Task.sleep(nanoseconds: 1_200_000_000)
await loadChat(a, sessionId: sessionId)
let nowCount = (chatMessages[listKey] ?? []).filter { $0.role == "assistant" && $0.done }.count
if nowCount > beforeCount || !replying.contains(a.id) { break }
}
replying.remove(a.id)
await refreshSessions()
}
}
func pollGroup(targets: [RelayAccount]) {
guard !polling.contains("group") else { return }
polling.insert("group")
let targetIds = Set(targets.map { $0.id })
Task {
defer { polling.remove("group") }
let before = groupMessages.filter { $0.role == "assistant" }.count
for _ in 0..<75 {
try? await Task.sleep(nanoseconds: 1_200_000_000)
await loadGroupMessages()
await refreshApprovals()
let got = groupMessages.filter { $0.role == "assistant" }.count - before
if got >= targets.count { break }
if got > 0 && replying.intersection(targetIds).isEmpty { break }
}
// 只清群发这几个号，不误清单聊的正在回复
for id in targetIds { replying.remove(id); pendingGroupAccounts.remove(id) }
await loadGroupMessages()
}
}

// MARK: 群聊
func ensureGroup() async {
// 每分片各建一个群（成员=该分片全部账号）；成员对不上就新建，
// 避免旧群只有1个成员、@别的分片账号被派错人
for ep in Self.endpoints {
let members = accounts.filter { $0.endpoint == ep.key}
guard !members.isEmpty, tokens[ep.key] != nil else { continue}
let want = Set(members.map { $0.accountId})
let (code, obj) = await api(ep.key, "GET", "/api/groups")
guard code == 200 else { continue }
historyGroupIds[ep.key] = obj.arr("groups").filter {
let ms = Set($0.arr("members").map { $0.str("account_id")})
return !ms.isEmpty && ms.isSubset(of: want)
}.map { $0.str("id") }
if let g = obj.arr("groups").first(where: {
Set($0.arr("members").map { $0.str("account_id")}) == want
}) {
groupIdsByEndpoint[ep.key] = g.str("id")
} else {
let (c2, o2) = await api(ep.key, "POST", "/api/groups",
body: ["name": "群聊", "member_account_ids": members.map { $0.accountId}])
if c2 == 200 || c2 == 201 {
groupIdsByEndpoint[ep.key] = o2.dict("group").str("id")
historyGroupIds[ep.key, default: []].append(o2.dict("group").str("id"))
}
}
}
if let gid = groupIdsByEndpoint["aws"] {
groupId = gid; groupEndpoint = "aws"
} else if let first = groupIdsByEndpoint.first {
groupId = first.value; groupEndpoint = first.key
}
await loadGroupMessages()
}
func loadGroupMessages() async {
var msgs: [Msg] = []
// 合并旧群历史（加号前 2 人群等）+ 当前群，按落库时间排，历史不丢、顺序不跳
var sources: [(String, String)] = []
for (ep, gids) in historyGroupIds { for gid in gids { sources.append((ep, gid)) } }
if sources.isEmpty {
for (ep, gid) in groupIdsByEndpoint { sources.append((ep, gid)) }
}
for (ep, gid) in sources {
let (code, obj) = await api(ep, "GET", "/api/groups/\(gid)/messages?limit=500")
guard code == 200 else { continue}
for m in obj.arr("messages") {
let aid = m.str("account_id")
let key = aid.isEmpty ? "" : resolveKey(ep, aid)
msgs.append(Msg(id: m.str("id").isEmpty ? Self.stableMsgId(ep + "|" + gid + "|" + aid + "|" + String(m.str("text").prefix(80))) : m.str("id"),
role: m.str("role").isEmpty ? "assistant" : m.str("role"),
text: m.str("text"), accountKey: key,
sessionId: m.str("session_id"), mediaPaths: mediaPaths(m),
time: m.num("created_at") > 0 ? Date(timeIntervalSince1970: m.num("created_at") / 1000) : Date()))
}
}
// 记住群专用会话，旁聊列表过滤掉（防串话）
var learned = false
for m in msgs where !m.sessionId.isEmpty && !m.accountKey.isEmpty {
if knownGroupSessions.insert("\(m.accountKey)|\(m.sessionId)").inserted { learned = true }
}
if learned {
UserDefaults.standard.set(Array(knownGroupSessions), forKey: "knownGroupSessions")
sessions.removeAll { knownGroupSessions.contains($0.id) }
}
msgs = msgs.enumerated().sorted {
if $0.element.time != $1.element.time { return $0.element.time < $1.element.time }
return $0.offset < $1.offset
}.map { $0.element }
let cleaned = dedupMsgs(msgs)
let local = groupMessages.filter { l in
let lt = Self.normalizeText(l.text)
return !cleaned.contains { c in
if c.id == l.id { return true }
guard c.role == l.role && c.accountKey == l.accountKey else { return false }
let ct = Self.normalizeText(c.text)
return !lt.isEmpty && !ct.isEmpty && (ct == lt || ct.hasPrefix(lt) || lt.hasPrefix(ct))
}
}
let keptLocal = local.filter { !$0.done || Date().timeIntervalSince($0.time) < 180 }
groupMessages = dedupMsgs((cleaned + keptLocal).enumerated().sorted {
if $0.element.time != $1.element.time { return $0.element.time < $1.element.time }
return $0.offset < $1.offset
}.map { $0.element })
}
func sendGroup(text: String, mention: RelayAccount?, image: Data?) async {
if groupIdsByEndpoint.isEmpty { await ensureGroup() }
guard !groupIdsByEndpoint.isEmpty else { showToast("群还没建好，先添加账号"); return}
groupMessages.append(Msg(id: UUID().uuidString, role: "user", text: text,
accountKey: "", sessionId: ""))
// @单选只派到该账号所在分片；不@则所有分片并行派发
let targets = mention.map { [$0]} ?? accounts
targets.forEach { replying.insert($0.id); pendingGroupAccounts.insert($0.id) }
var anyOK = false; var lastError = ""
for ep in Self.endpoints {
let epTargets = targets.filter { $0.endpoint == ep.key}
guard !epTargets.isEmpty, let gid = groupIdsByEndpoint[ep.key] else { continue }
var body: [String: Any] = ["message": text,
"mentions": epTargets.map { $0.accountId}]
if let image {
body["items"] = [["type": "image", "mime_type": "image/jpeg",
"data_base64": image.base64EncodedString(), "filename": "photo.jpg"]]
}
let (code, obj) = await api(ep.key, "POST", "/api/groups/\(gid)/send", body: body)
if code == 200 {
anyOK = true
for r in obj.arr("results") where !r.bool("ok") {
let k = resolveKey(ep.key, r.str("account_id"))
replying.remove(k); pendingGroupAccounts.remove(k)
lastError = r.str("error")
}
} else { lastError = obj.str("error")}
}
if !anyOK {
for t in targets { replying.remove(t.id); pendingGroupAccounts.remove(t.id) }
showToast(lastError.isEmpty ? "群发失败" : lastError)
} else {
if !lastError.isEmpty { showToast("有个号没发出去：\(lastError)") }
pollGroup(targets: targets.filter { pendingGroupAccounts.contains($0.id) })
}
}

// MARK: 账号添加（邮箱验证码）
func addAccount(email: String) async -> (accountId: String, endpoint: String, error: String) {
for ep in Self.endpoints where tokens[ep.key] != nil {
let (c1, o1) = await api(ep.key, "POST", "/api/accounts",
body: ["email": email, "name": ""])
guard c1 == 200 || c1 == 201 else { continue}
let aid = o1.dict("account").str("id")
if aid.isEmpty { continue}
let (c2, o2) = await api(ep.key, "POST", "/api/accounts/\(aid)/login/start",
body: ["email": email])
if c2 == 200 { return (aid, ep.key, "")}
return (aid, ep.key, o2.str("error").isEmpty ? "验证码发送失败" : o2.str("error"))
}
return ("", "", "中转没连上，先配对")
}
func confirmAccount(endpoint: String, accountId: String, code: String) async -> (candidates: [[String: Any]], error: String) {
let (c, o) = await api(endpoint, "POST", "/api/accounts/\(accountId)/login/confirm",
body: ["code": code])
if c == 200 {
if o.bool("needs_selection") { return (o.arr("candidates"), "")}
await refreshAll(); return ([], "")
}
return ([], o.str("error").isEmpty ? "验证码不对或过期" : o.str("error"))
}
func selectAccount(endpoint: String, accountId: String, candidateId: String) async {
_ = await api(endpoint, "POST", "/api/accounts/\(accountId)/login/select",
body: ["account_id": candidateId])
await refreshAll()
}
func deleteAccount(_ a: RelayAccount) async {
_ = await api(a.endpoint, "DELETE", "/api/accounts/\(a.accountId)")
await refreshAll()
}
func reconnect(_ a: RelayAccount) async {
showToast("正在重连 \(a.displayName)…")
_ = await api(a.endpoint, "POST", "/api/accounts/\(a.accountId)/connect", body: [:])
await refreshAll()
}

// MARK: 批准卡
func decide(_ ap: Approval, decision: String) async {
guard let a = accounts.first(where: { $0.id == ap.accountKey}) else { return}
let (code, obj) = await api(a.endpoint, "POST",
"/api/accounts/\(a.accountId)/approvals/\(ap.approvalId)/decide",
body: ["decision": decision])
if code == 200 {
approvals.removeAll { $0.id == ap.id}
showToast("已处理，只对 \(a.displayName) 生效")
} else {
showToast(obj.str("error").isEmpty ? "批准回传失败，去官方 App 点" : obj.str("error"))
}
}

// MARK: 空间 / 旁聊删除、消息清理
func deleteSpace(_ s: SpaceItem) async {
hiddenSpaces.insert(s.id)
UserDefaults.standard.set(Array(hiddenSpaces), forKey: "hiddenSpaces")
spaces.removeAll { $0.id == s.id}
let sid = s.serverId.isEmpty
? (s.id.split(separator: "|").last.map(String.init) ?? "") : s.serverId
_ = await api(s.endpoint, "DELETE", "/api/spaces/\(sid)")
showToast("已删除空间「\(s.name)」")
}
func deleteSession(_ s: SessionInfo) async {
hiddenSessions.insert(s.id)
UserDefaults.standard.set(Array(hiddenSessions), forKey: "hiddenSessions")
sessions.removeAll { $0.id == s.id}
if let a = accounts.first(where: { $0.id == s.accountKey}) {
_ = await api(a.endpoint, "DELETE",
"/api/accounts/\(a.accountId)/sessions/\(s.sessionId)")
}
showToast("已删除旁聊「\(s.title)」")
}
func clearMessages() async {
for s in sessions { readBaseline[s.id] = s.serverUnread }
saveBaseline()
for i in sessions.indices { sessions[i].unread = 0 }
chatMessages = [:]; groupMessages = []; seenFinal = []
for ep in Self.endpoints where tokens[ep.key] != nil {
_ = await api(ep.key, "DELETE", "/api/messages")
}
showToast("消息已清理")
}

// MARK: 任务
func publishTask(title: String, account: RelayAccount?) async {
let item = TaskItem(id: UUID().uuidString, title: title, status: "进行中",
accountKey: account?.id ?? "")
tasks.insert(item, at: 0); saveTasks()
if let account {
_ = await api(account.endpoint, "POST", "/api/tasks",
body: ["account_id": account.accountId, "title": title])
await sendChat(account, text: "\(title)", image: nil)
} else if !groupId.isEmpty {
_ = await api(groupEndpoint, "POST", "/api/tasks",
body: ["group_id": groupId, "title": title])
await sendGroup(text: "\(title)", mention: nil, image: nil)
}
showToast("任务已发布")
}
func saveTasks() {
if let d = try? JSONEncoder().encode(tasks) {
UserDefaults.standard.set(d, forKey: "tasks")
}
}
func deleteTask(_ t: TaskItem) {
tasks.removeAll { $0.id == t.id}; saveTasks()
}

// MARK: 事件流（断线自动重连）
private func connectWS(_ ep: String) {
guard wsTasks[ep] == nil, let token = tokens[ep] else { return}
let wsBase = base(ep).replacingOccurrences(of: "https://", with: "wss://")
guard let url = URL(string: "\(wsBase)/api/events?token=\(token)") else { return}
let task = URLSession.shared.webSocketTask(with: url)
wsTasks[ep] = task
task.resume()
receiveWS(ep, task)
// 保活 ping
Task { [weak self] in
while let self, self.wsTasks[ep] === task {
try? await Task.sleep(nanoseconds : 25_000_000_000)
task.sendPing { _ in}
}
}
}
private func receiveWS(_ ep: String, _ task: URLSessionWebSocketTask) {
task.receive { [weak self] result in
Task { @MainActor in
guard let self else { return}
switch result {
case.success(let msg):
if case.string(let s) = msg,
let d = s.data(using:.utf8) {
self.handleEvent(ep, jsonObject(d))
}
self.receiveWS(ep, task)
case.failure:
self.wsTasks[ep] = nil
try? await Task.sleep(nanoseconds : 3_000_000_000)
self.connectWS(ep)
await self.refreshAll()
}
}
}
}

private func handleEvent(_ ep: String, _ e: [String: Any]) {
let type = e.str("type")
let aid = e.str("account_id")
let accountKey = resolveKey(ep, aid)
let sessionId = e.str("session_id")
let isKnownSide = sessions.contains { $0.accountKey == accountKey && $0.sessionId == sessionId }
let eventGroupId = !e.str("group_id").isEmpty ? e.str("group_id")
: (knownGroupSessions.contains("\(accountKey)|\(sessionId)")
|| (pendingGroupAccounts.contains(accountKey) && !sessionId.isEmpty
&& !isKnownSide
&& accounts.first(where: { $0.id == accountKey }).map { sessionId != appSessionId($0) } ?? false))
? groupId : ""
if !eventGroupId.isEmpty && !sessionId.isEmpty {
knownGroupSessions.insert("\(accountKey)|\(sessionId)")
}
let payload = e.dict("payload")
switch type {
case "delta.text_append":
replying.insert(accountKey)
appendStream(accountKey: accountKey, sessionId: sessionId,
groupId: eventGroupId, text: payload.str("text"))
case "delta.message_done":
if payload.bool("commentary") { return}
replying.remove(accountKey)
finishStream(accountKey: accountKey, sessionId: sessionId,
groupId: eventGroupId, payload: payload)
markTaskDone(accountKey)
case "media", "delta.presentation":
let path = payload.str("relay_path", "url")
if !path.isEmpty { attachMedia(accountKey: accountKey, sessionId: sessionId,
groupId: eventGroupId, path: path)}
case "approvals.snapshot":
parseApprovals(accountKey: accountKey, payload: payload)
case "approvals.decided":
approvals.removeAll { $0.accountKey == accountKey}
case "account.status":
Task { await refreshAll()}
case "sessions.updated":
Task {
await refreshSessions()
if let a = accounts.first(where: { $0.id == accountKey}) {
if !sessionId.isEmpty && sessionId != appSessionId(a)
&& !knownGroupSessions.contains("\(a.id)|\(sessionId)") {
await loadChat(a, sessionId: sessionId, markRead: false)
}
await loadChat(a, markRead: false)
await loadGroupMessages()
}
}
case "spaces.updated", "space_build_completed":
Task { await refreshSpaces() }
case "task.status":
let st = payload.str("status")
if st == "completed" || st == "done" { markTaskDone(accountKey)}
default:
break
}
}

private func isGroupEvent(_ gid: String) -> Bool {!gid.isEmpty}
func chatListKey(accountKey: String, sessionId: String) -> String {
if sessionId.isEmpty { return accountKey }
if let a = accounts.first(where: { $0.id == accountKey }),
sessionId == appSessionId(a) { return accountKey }
return accountKey + "|" + sessionId
}
private func appendStream(accountKey: String, sessionId: String, groupId: String, text: String) {
guard !text.isEmpty else { return}
// 累计快照型增量：新文已包含旧文就替换，不拼接（防每句两遍）
func merged(_ old: String, _ new: String) -> String {
if !old.isEmpty && new.hasPrefix(old) { return new }
return old + new
}
let key = accountKey + "|" + sessionId + "|" + groupId
if streamLastChunk[key] == text { return }
streamLastChunk[key] = text
if isGroupEvent(groupId) {
if let mid = streamMsgId[key],
let i = groupMessages.firstIndex(where: { $0.id == mid}) {
groupMessages[i].text = merged(groupMessages[i].text, text)
} else {
let m = Msg(id: UUID().uuidString, role: "assistant", text: text,
accountKey: accountKey, sessionId: sessionId, done: false)
streamMsgId[key] = m.id; groupMessages.append(m)
}
} else {
let lk = chatListKey(accountKey: accountKey, sessionId: sessionId)
var list = chatMessages[lk] ?? []
if let mid = streamMsgId[key], let i = list.firstIndex(where: { $0.id == mid}) {
list[i].text = merged(list[i].text, text)
} else {
let m = Msg(id: UUID().uuidString, role: "assistant", text: text,
accountKey: accountKey, sessionId: sessionId, done: false)
streamMsgId[key] = m.id; list.append(m)
}
chatMessages[lk] = list
}
}
private func finishStream(accountKey: String, sessionId: String, groupId: String, payload: [String: Any]) {
let text = Self.normalizeText(payload.str("text"))
let mid = payload.str("message_id")
// 去重：同一 message_id 或同账号同文只收一次
let fingerprint = "\(accountKey)|" + (mid.isEmpty ? "\(sessionId)|\(text)" : mid)
let key = accountKey + "|" + sessionId + "|" + groupId
let streamId = streamMsgId[key]
streamMsgId[key] = nil
streamLastChunk[key] = nil
if isGroupEvent(groupId) { pendingGroupAccounts.remove(accountKey) }
if seenFinal.contains(fingerprint) {
// 重复 final：去掉流式占位，不再追加
if isGroupEvent(groupId) {
if let streamId { groupMessages.removeAll { $0.id == streamId}}
} else if let streamId {
chatMessages[chatListKey(accountKey: accountKey, sessionId: sessionId)]?.removeAll { $0.id == streamId}
}
return
}
seenFinal.insert(fingerprint)
let media = mediaPaths(payload)
if isGroupEvent(groupId) {
if let streamId, let i = groupMessages.firstIndex(where: { $0.id == streamId}) {
if !text.isEmpty { groupMessages[i].text = text}
groupMessages[i].done = true
groupMessages[i].mediaPaths = Array(Set(groupMessages[i].mediaPaths + media))
} else if !text.isEmpty || !media.isEmpty {
groupMessages.append(Msg(id: mid.isEmpty ? UUID().uuidString : mid,
role: "assistant", text: text, accountKey: accountKey,
sessionId: sessionId, mediaPaths: media))
}
groupMessages = dedupMsgs(groupMessages)
} else {
let lk = chatListKey(accountKey: accountKey, sessionId: sessionId)
var list = chatMessages[lk] ?? []
if let streamId, let i = list.firstIndex(where: { $0.id == streamId}) {
if !text.isEmpty { list[i].text = text}
list[i].done = true
list[i].mediaPaths = Array(Set(list[i].mediaPaths + media))
} else if !text.isEmpty || !media.isEmpty {
list.append(Msg(id: mid.isEmpty ? UUID().uuidString : mid,
role: "assistant", text: text, accountKey: accountKey,
sessionId: sessionId, mediaPaths: media))
}
chatMessages[lk] = dedupMsgs(list)
}
}
private func attachMedia(accountKey: String, sessionId: String, groupId: String, path: String) {
if isGroupEvent(groupId) {
if let i = groupMessages.lastIndex(where: { $0.accountKey == accountKey}) {
if !groupMessages[i].mediaPaths.contains(path) {
groupMessages[i].mediaPaths.append(path)
}
}
} else {
let lk = chatListKey(accountKey: accountKey, sessionId: sessionId)
if var list = chatMessages[lk],
let i = list.lastIndex(where: { $0.role == "assistant"}) {
if !list[i].mediaPaths.contains(path) { list[i].mediaPaths.append(path)}
chatMessages[lk] = list
}
}
Task { await loadMedia(accountKey: accountKey, path: path)}
}
static func cleanApprovalText(_ raw: String) -> String {
// 过滤 widget/JSON 乱码，只留人话行
var out: [String] = []
for line in raw.components(separatedBy: "\n") {
let l = line.trimmingCharacters(in: .whitespaces)
if l.isEmpty { continue }
if l.hasPrefix("{") || l.hasPrefix("[") || l.hasPrefix("}") || l.hasPrefix("]") { continue }
if l.contains("widget") || l.contains("\"kind\"") || l.contains("assetId")
|| l.contains("sandbox://") || l.contains("hatch_widget") { continue }
if l.count > 40 && !l.contains(" ") && !l.contains("，") && !l.contains("。") { continue }
out.append(l)
}
return out.joined(separator: "\n")
}
private func parseApprovals(accountKey: String, payload: [String: Any]) {
var cards: [Approval] = []
let rawList = payload.arr("approvals").isEmpty ? payload.arr("cards") : payload.arr("approvals")
for c in rawList {
let aid = c.str("id", "approval_id"); if aid.isEmpty { continue}
var opts: [(String, String)] = []
for o in c.arr("options") {
let d = o.str("decision", "value", "id")
if !d.isEmpty { opts.append((d, o.str("label").isEmpty ? d : o.str("label")))}
}
if opts.isEmpty { opts = [("allow_once", "批准"), ("deny_once", "拒绝")]}
let cleanOpts = opts.map { (d, l) -> (String, String) in
let bad = l.count > 12 || l.contains("{") || l.contains("widget") || l == d
if d.contains("allow") || d.contains("approve") { return (d, bad ? "批准" : l) }
if d.contains("deny") || d.contains("reject") { return (d, bad ? "拒绝" : l) }
return (d, bad ? "确认" : l)
}
cards.append(Approval(id: "\(accountKey)|\(aid)", accountKey: accountKey,
approvalId: aid,
title: Self.cleanApprovalText(c.str("title")).isEmpty ? "批准请求" : Self.cleanApprovalText(c.str("title")),
detail: Self.cleanApprovalText(c.str("detail", "description", "summary")),
options: cleanOpts))
}
approvals.removeAll { $0.accountKey == accountKey}
approvals.append(contentsOf: cards)
}
private func markTaskDone(_ accountKey: String) {
if let i = tasks.firstIndex(where: { $0.status == "进行中" &&
($0.accountKey == accountKey || $0.accountKey.isEmpty)}) {
tasks[i].status = "已完成"; saveTasks()
}
}
}
