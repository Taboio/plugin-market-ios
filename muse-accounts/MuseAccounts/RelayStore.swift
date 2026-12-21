import Foundation
import SwiftUI
import AVFoundation

// 中转客户端：只走 AWS（relay-aws.xiaomu.cyou），不再连 CF，避免显示 CF/串号。
// App 不直连 Muse、不存 Muse 密码；账号常驻在中转，断线由中转重连。
@MainActor
final class RelayStore: ObservableObject {
static let endpoints: [(key: String, label: String, base: String)] = [
("aws", "中转", "https://relay-aws.xiaomu.cyou"),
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
private var streamRaw: [String: String] = [:] // 流式原文累积，显示前剥注入
private var loadingGroup = false
private var loadingChats = Set<String>()
private var lastGroupHistorySync = Date.distantPast
var groupHasMore = true
private var groupOlderExhausted = false
var chatHasMore: [String: Bool] = [:]
var chatLimits: [String: Int] = [:] // listKey -> 已拉历史条数（上拉加载更早）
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
var label = paired ? "中转 · 连接中" : "未连接"; var ok = false
for ep in Self.endpoints {
guard tokens[ep.key] != nil else { continue}
let (code, obj) = await api(ep.key, "GET", "/api/accounts")
if code == 200 {
if !ok { label = "中转 · 已连接"; ok = true}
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

// 名字全中文：英文/拼音 slug 标题不直接显示，用户看不懂英文。
// 群聊就叫群聊；纯英文旁聊名显示「旁聊」，靠账号名区分；带中文的原名保留。
static func chineseName(_ raw: String, fallback: String) -> String {
let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
if t.isEmpty { return fallback }
let lower = t.lowercased()
if lower.contains("group") { return "群聊" }
if lower == "whatsapp" { return "WhatsApp旁聊" }
if lower == "main" || lower.contains("main chat") || lower.contains("primary") { return "主聊天" }
if lower.contains("side chat") || lower.contains("new chat") || lower.contains("untitled") { return fallback }
let hasChinese = t.unicodeScalars.contains { (0x4E00...0x9FFF).contains(Int($0.value)) }
return hasChinese ? t : fallback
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
if hiddenSessions.contains(key) || knownGroupSessions.contains(key) { continue }
// 群专用会话偶尔以英文群名漏进旁聊列表：认出就归群，不显示英文名
if s.str("title").lowercased().contains("group") && !s.bool("is_primary") {
knownGroupSessions.insert(key)
UserDefaults.standard.set(Array(knownGroupSessions), forKey: "knownGroupSessions")
continue
}
out.append(SessionInfo(id: key, accountKey: a.id, sessionId: sid,
title: Self.chineseName(s.str("title"), fallback: s.bool("is_primary") ? "主聊天" : "旁聊"),
isPrimary: s.bool("is_primary"),
unread: displayUnread(key: key, server: Int(s.num("unread_count"))), serverUnread: Int(s.num("unread_count"))))
}
}
var seenIds = Set<String>()
out = out.filter { seenIds.insert($0.id).inserted }
// 同账号同名旁聊编号区分（按 sessionId 稳定排序，名字不跳）
var titleCounts: [String: Int] = [:]
for x in out { titleCounts[x.accountKey + "|" + x.title, default: 0] += 1 }
var titleSeen: [String: Int] = [:]
for i in out.indices where (titleCounts[out[i].accountKey + "|" + out[i].title] ?? 0) > 1 && !out[i].isPrimary {
let k = out[i].accountKey + "|" + out[i].title
titleSeen[k, default: 0] += 1
out[i].title = "\(out[i].title)\(titleSeen[k]!)"
}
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
let cleanSess = Self.chineseName(sessTitle, fallback: "")
let fallbackName = (!cleanSess.isEmpty && cleanSess != "旁聊" && cleanSess != "WhatsApp旁聊")
? "\(cleanSess) · 空间" : (aname.isEmpty ? "空间 \(dateText)" : "\(aname) 的空间 \(dateText)")
// 英文/拼音 slug 名不显示（用户看不懂），一律中文名
var shownName = Self.chineseName(sname, fallback: fallbackName)
if out.contains(where: { $0.name == shownName }) {
var n = 2
while out.contains(where: { $0.name == "\(shownName)\(n)" }) { n += 1 }
shownName = "\(shownName)\(n)"
}
out.append(SpaceItem(id: dedupKey, serverId: sid,
name: shownName,
desc: Self.chineseName(sdesc, fallback: "已建好 · 点开查看"), endpoint: ep.key,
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
@discardableResult
func loadMedia(accountKey: String, path: String) async -> Bool {
let lower = path.lowercased()
if lower.contains(".mp4") || lower.contains(".mov") || lower.contains(".m4v") { return false }
let key = accountKey + "|" + path
if mediaCache[key] != nil { return true }
if path.hasPrefix("local:") { return false }
// 用户自己发的图 accountKey 为空，用任意在线账号的中转拉
guard let a = accounts.first(where: { $0.id == accountKey}) ?? accounts.first else { return false }
let full = path.hasPrefix("/") ? path : "/api/accounts/\(a.accountId)/media?url=\(path.addingPercentEncoding(withAllowedCharacters:.urlQueryAllowed) ?? path)"
if let d = await apiData(a.endpoint, full), UIImage(data: d) != nil {
if mediaCache.count > 80 { mediaCache.removeAll() } // 防图片缓存无限涨拖卡
mediaCache[key] = d
return true
}
return false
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
if loadingChats.contains(listKey) { return }
loadingChats.insert(listKey)
defer { loadingChats.remove(listKey) }
let limit = chatLimits[listKey] ?? 50
let (code, obj) = await api(a.endpoint, "GET",
"/api/accounts/\(a.accountId)/history?session_id=\(sid)&limit=\(limit)")
guard code == 200 else { return}
chatHasMore[listKey] = obj.arr("messages").count >= limit
var msgs: [Msg] = []
var occurrence: [String: Int] = [:]
for m in obj.arr("messages") {
let text = m.str("text", "content"); if text.isEmpty && m.arr("media").isEmpty && Self.optionLabels(m).isEmpty { continue}
let seedBase = listKey + "|" + m.str("role") + "|" + Self.normalizeText(text)
+ "|" + mediaPaths(m).map { Self.mediaKey($0) }.joined(separator: ",")
let occ = occurrence[seedBase, default: 0]; occurrence[seedBase] = occ + 1
msgs.append(Msg(id: m.str("id").isEmpty ? Self.stableMsgId(seedBase + "|\(occ)") : m.str("id"),
role: m.str("role").isEmpty ? "assistant" : m.str("role"),
text: text, accountKey: a.id, sessionId: sid,
mediaPaths: mediaPaths(m), options: Self.optionLabels(m), seq: msgs.count))
}
let cleaned = dedupMsgs(msgs, contentWindow: 0)
// 历史还没收录的本地消息（刚发的/流式中）保留，避免闪没和跳动
let local = (chatMessages[listKey] ?? []).filter { l in
let lt = Self.normalizeText(l.text)
return !cleaned.contains { c in
if c.id == l.id { return true }
guard c.role == l.role else { return false }
let ct = Self.normalizeText(c.text)
if !lt.isEmpty && !ct.isEmpty && (ct == lt || ct.hasPrefix(lt) || lt.hasPrefix(ct)) { return true }
return lt.isEmpty && !Set(c.mediaPaths.map { Self.mediaKey($0) })
.isDisjoint(with: l.mediaPaths.map { Self.mediaKey($0) })
}
}
chatMessages[listKey] = dedupMsgs(cleaned + local.filter { !$0.done || Date().timeIntervalSince($0.time) < 180 }, contentWindow: 0)
}
func loadOlderChat(_ a: RelayAccount, sessionId: String? = nil) async {
let listKey = sessionId == nil ? a.id : a.id + "|" + sessionId!
chatLimits[listKey] = min(500, (chatLimits[listKey] ?? 50) + 50)
await loadChat(a, sessionId: sessionId, markRead: false)
}
private func mediaPaths(_ m: [String: Any]) -> [String] {
var out: [String] = []
func add(_ raw: String) {
var p = raw
// 旧中转会把整段文字（含 [image:... 路径] 标记）塞进 url，
// 解码后带空格的只取里面的 workspace 路径，不然图片永远加载中
let decoded = p.removingPercentEncoding ?? p
if decoded.contains(" ") || decoded.contains("\n") {
if let r = decoded.range(of: "workspace/") {
let tail = decoded[r.lowerBound...].prefix { !$0.isWhitespace && $0 != "]" && $0 != ")" }
p = String(tail)
} else { return }
}
if !p.isEmpty { out.append(p) }
}
for key in ["media", "resources", "attachments", "images", "files"] {
if let arr = m[key] as? [Any] {
for item in arr {
if let str = item as? String { add(str) }
else if let d = item as? [String: Any] {
add(d.str("relay_path", "url", "path", "src", "href", "original", "image_path", "file_path"))
if let v = d["variants"] as? [String: Any] {
if let o = v["original"] as? String { add(o) }
else if let od = v["original"] as? [String: Any] { add(od.str("url", "path", "relay_path")) }
}
}
}
}
}
if let content = m["content"] as? [Any] {
for item in content {
if let d = item as? [String: Any] {
add(d.str("relay_path", "url", "path", "src", "image_path", "file_path"))
}
}
}
let text = m.str("text", "content")
if text.contains("sandbox://") {
for part in text.components(separatedBy: "sandbox://").dropFirst() {
let p = part.prefix { !$0.isWhitespace && $0 != ")" && $0 != "]" }
if p.contains(".") { add(String(p)) }
}
}
var seenBase = Set<String>(); var dedup: [String] = []
for p in out { let b = Self.mediaKey(p); if seenBase.insert(b).inserted { dedup.append(p) } }
return dedup
}
// 图片身份键：relay_path 里的 url 参数解码出真实路径再比对。
// 只比文件名会把不同目录同名图当同一张（串图/吞图），
// relay_path 与原始路径两种形态解码后是同一个键。
static func mediaKey(_ path: String) -> String {
var p = path
if let r = p.range(of: "url=") {
p = String(p[r.upperBound...]).removingPercentEncoding ?? String(p[r.upperBound...])
} else if let r = p.range(of: "path=") {
p = String(p[r.upperBound...]).removingPercentEncoding ?? String(p[r.upperBound...])
}
if p.hasPrefix("sandbox://") { p = String(p.dropFirst("sandbox://".count)) }
while p.hasPrefix("/") { p = String(p.dropFirst()) }
return p.lowercased()
}
// 同一气泡内图片按身份键去重：同图在各账号历史里 relay_path
// 只差账号 id，完整字符串判重会把三份变体塞进一个气泡显示三份。
static func dedupMediaPaths(_ paths: [String]) -> [String] {
var seen = Set<String>(); var out: [String] = []
for p in paths where seen.insert(mediaKey(p)).inserted { out.append(p) }
return out
}
static func appendMedia(_ paths: [String], to existing: inout [String]) {
for p in paths where !existing.contains(where: { mediaKey($0) == mediaKey(p) }) {
existing.append(p)
}
}
// 文本去重：整段重复、逐句重复、逐行重复都压掉（定稿/历史拼接常见）
static func stripInjectedText(_ raw: String) -> String {
var t = raw
if let r = t.range(of: "【我这次说的话】", options: .backwards) {
return String(t[r.upperBound...])
}
for marker in ["【共享记忆】", "【群聊里上一条回复】", "【共享记忆", "【群聊里"] {
if let r = t.range(of: marker) { t = String(t[..<r.lowerBound]) }
}
let head = t.trimmingCharacters(in: .whitespacesAndNewlines)
if head.hasPrefix("下面这份记忆是我的多个") || head.hasPrefix("群聊里上一条回复") { return "" }
return t
}
static func optionLabels(_ m: [String: Any]) -> [String] {
let raw = m["options"] as? [Any] ?? []
var seen = Set<String>(); var out: [String] = []
for s in raw.compactMap({ ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }) where !s.isEmpty {
if seen.insert(s).inserted { out.append(s) }
}
return out
}
static func normalizeText(_ raw: String) -> String {
var t = stripInjectedText(raw)
t = t.replacingOccurrences(of: "\\[\\[hatch_widget:[^\\]]+\\]\\]", with: "", options: .regularExpression)
t = t.replacingOccurrences(of: "sandbox://\\S+", with: "", options: .regularExpression)
t = t.replacingOccurrences(of: "\\[(image|file):[^\\]]*\\]", with: "", options: .regularExpression)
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
private func dedupMsgs(_ msgs: [Msg], contentWindow: TimeInterval = 120) -> [Msg] {
var out: [Msg] = []
var seenIds = Set<String>()
var keptByKey: [String: Int] = [:]
var seenMedia: [String: Date] = [:]
for var m in msgs {
m.text = Self.normalizeText(m.text)
m.mediaPaths = Self.dedupMediaPaths(m.mediaPaths)
m.mediaPaths = m.mediaPaths.filter { p in
guard let prev = seenMedia[m.accountKey + "|" + Self.mediaKey(p)] else { return true }
return abs(prev.timeIntervalSince(m.time)) > 600
}
if m.text.isEmpty && m.mediaPaths.isEmpty && m.options.isEmpty { continue }
if seenIds.contains(m.id) {
if let i = out.firstIndex(where: { $0.id == m.id }) {
Self.appendMedia(m.mediaPaths, to: &out[i].mediaPaths)
if out[i].options.isEmpty { out[i].options = m.options }
}
continue
}
let key = m.text.isEmpty
? m.role + "|" + m.accountKey + "|media|" + m.mediaPaths.map { Self.mediaKey($0) }.sorted().joined(separator: ",") + "|opts|" + m.options.joined(separator: ",")
: m.role + "|" + m.accountKey + "|" + m.text
if let i = keptByKey[key] {
let adjacent = i == out.count - 1
if adjacent || (contentWindow > 0 && abs(out[i].time.timeIntervalSince(m.time)) < contentWindow) {
if out[i].options.isEmpty { out[i].options = m.options }
Self.appendMedia(m.mediaPaths, to: &out[i].mediaPaths)
for p in m.mediaPaths { seenMedia[m.accountKey + "|" + Self.mediaKey(p)] = m.time }
continue
}
}
keptByKey[key] = out.count
seenIds.insert(m.id)
for p in m.mediaPaths { seenMedia[m.accountKey + "|" + Self.mediaKey(p)] = m.time }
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
var localPaths: [String] = []
if let image {
let lp = "local:" + UUID().uuidString
mediaCache[a.id + "|" + lp] = image
localPaths = [lp]
}
list.append(Msg(id: UUID().uuidString, role: "user", text: text,
accountKey: a.id, sessionId: sid, mediaPaths: localPaths))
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
func loadGroupMessages(forceHistorySync: Bool = false) async {
if loadingGroup { return }
loadingGroup = true
defer { loadingGroup = false }
var msgs: [Msg] = []
var sources: [(String, String)] = []
for ep in Self.endpoints {
for gid in historyGroupIds[ep.key] ?? [] { sources.append((ep.key, gid)) }
}
if sources.isEmpty {
for ep in Self.endpoints {
if let gid = groupIdsByEndpoint[ep.key] { sources.append((ep.key, gid)) }
}
}
var seqCounter = 0
for (ep, gid) in sources {
let (code, obj) = await api(ep, "GET", "/api/groups/\(gid)/messages?limit=200")
guard code == 200 else { continue }
for m in obj.arr("messages") {
let aid = m.str("account_id")
let key = aid.isEmpty ? "" : resolveKey(ep, aid)
let rawTs = m.num("created_at")
let ts: Date = rawTs > 1e11 ? Date(timeIntervalSince1970: rawTs / 1000)
: rawTs > 0 ? Date(timeIntervalSince1970: rawTs) : Date()
seqCounter += 1
msgs.append(Msg(id: m.str("id").isEmpty ? Self.stableMsgId(ep + "|" + gid + "|" + aid + "|" + String(m.str("text").prefix(80))) : m.str("id"),
role: m.str("role").isEmpty ? "assistant" : m.str("role"),
text: m.str("text"), accountKey: key,
sessionId: m.str("session_id"), mediaPaths: mediaPaths(m),
options: Self.optionLabels(m), time: ts, seq: seqCounter))
}
}
var learned = false
for m in msgs where !m.sessionId.isEmpty && !m.accountKey.isEmpty {
if knownGroupSessions.insert("\(m.accountKey)|\(m.sessionId)").inserted { learned = true }
}
if learned {
UserDefaults.standard.set(Array(knownGroupSessions), forKey: "knownGroupSessions")
sessions.removeAll { knownGroupSessions.contains($0.id) }
}
msgs.sort {
if $0.time != $1.time { return $0.time < $1.time }
return $0.seq < $1.seq
}
var cleaned = dedupMsgs(msgs)
// 官方 App 里发的图/消息只进群会话历史、不落群库：定期把群会话历史
// 里群库没有的条目（尤其图片）合并进来，群里才看得到。
if forceHistorySync || Date().timeIntervalSince(lastGroupHistorySync) > 25 {
lastGroupHistorySync = Date()
cleaned = await mergeGroupHistory(cleaned)
}
let local = groupMessages.filter { l in
let lt = Self.normalizeText(l.text)
return !cleaned.contains { c in
if c.id == l.id { return true }
guard c.role == l.role && c.accountKey == l.accountKey else { return false }
let ct = Self.normalizeText(c.text)
if !lt.isEmpty && !ct.isEmpty && (ct == lt || ct.hasPrefix(lt) || lt.hasPrefix(ct)) { return true }
return lt.isEmpty && !Set(c.mediaPaths.map { Self.mediaKey($0) })
.isDisjoint(with: l.mediaPaths.map { Self.mediaKey($0) })
}
}
let keptLocal = local.filter { !$0.done || Date().timeIntervalSince($0.time) < 180 }
// 本地新消息（刚发的/流式中）永远排最后，不按手机时钟插进历史里造成乱序
groupMessages = dedupMsgs(cleaned + keptLocal)
groupHasMore = msgs.count >= 200 && !groupOlderExhausted
}
private func mergeGroupHistory(_ cleaned: [Msg]) async -> [Msg] {
var out = cleaned
var pairs: [(RelayAccount, String)] = []
var seenPair = Set<String>()
for m in cleaned where !m.sessionId.isEmpty && !m.accountKey.isEmpty {
let k = m.accountKey + "|" + m.sessionId
if seenPair.insert(k).inserted,
let a = accounts.first(where: { $0.id == m.accountKey }) {
pairs.append((a, m.sessionId))
}
}
for (a, sid) in pairs {
let (code, obj) = await api(a.endpoint, "GET",
"/api/accounts/\(a.accountId)/history?session_id=\(sid)&limit=50")
guard code == 200 else { continue }
let lastTime = out.filter { $0.accountKey == a.id }.map { $0.time }.max() ?? Date()
var extra: [Msg] = []
let histMsgs = obj.arr("messages")
for (idx, m) in histMsgs.enumerated() {
let role = m.str("role").isEmpty ? "assistant" : m.str("role")
let text = Self.normalizeText(m.str("text", "content"))
let media = mediaPaths(m)
if text.isEmpty && media.isEmpty { continue }
let mediaBases = Set(media.map { Self.mediaKey($0) })
if let i = out.firstIndex(where: {
(role == "user" ? $0.accountKey.isEmpty : $0.accountKey == a.id) && $0.role == role
&& ((!text.isEmpty && Self.normalizeText($0.text) == text)
|| !mediaBases.isEmpty && !Set($0.mediaPaths.map { Self.mediaKey($0) }).isDisjoint(with: mediaBases))
}) {
Self.appendMedia(media, to: &out[i].mediaPaths)
continue
}
// 只补官方端独有的用户消息和带图消息，避免把整段历史重复灌进群。
// 只认历史尾部最近几条：更早的图是旧图，补进来会以新图姿态
// 弹到群尾（串图），宁可不补。
guard idx >= histMsgs.count - 6 else { continue }
guard role == "user" || !media.isEmpty else { continue }
extra.append(Msg(id: Self.stableMsgId("gh|" + a.id + "|" + sid + "|" + role + "|" + text + "|" + mediaBases.sorted().joined(separator: ",")),
role: role, text: text,
accountKey: role == "user" ? "" : a.id, sessionId: sid,
mediaPaths: media,
time: lastTime.addingTimeInterval(Double(idx + 1) / 1000),
seq: 900000 + idx))
}
out.append(contentsOf: extra)
}
out.sort {
if $0.time != $1.time { return $0.time < $1.time }
return $0.seq < $1.seq
}
return dedupMsgs(out)
}
// 上拉加载更早群消息：带 before 游标翻页（旧中转忽略游标时靠 id 去重，不会重复）
func loadOlderGroupMessages() async {
guard let oldest = groupMessages.first else { return }
let beforeMs = Int(oldest.time.timeIntervalSince1970 * 1000)
var older: [Msg] = []
for ep in Self.endpoints {
for gid in historyGroupIds[ep.key] ?? [] {
let (code, obj) = await api(ep.key, "GET",
"/api/groups/\(gid)/messages?limit=100&before=\(beforeMs)")
guard code == 200 else { continue }
for (i, m) in obj.arr("messages").enumerated() {
let aid = m.str("account_id")
let rawTs = m.num("created_at")
older.append(Msg(id: m.str("id"),
role: m.str("role").isEmpty ? "assistant" : m.str("role"),
text: m.str("text"),
accountKey: aid.isEmpty ? "" : resolveKey(ep.key, aid),
sessionId: m.str("session_id"), mediaPaths: mediaPaths(m),
options: Self.optionLabels(m),
time: rawTs > 1e11 ? Date(timeIntervalSince1970: rawTs / 1000) : Date(timeIntervalSince1970: rawTs),
seq: i))
}
}
}
let known = Set(groupMessages.map { $0.id })
let fresh = older.filter { !$0.id.isEmpty && !known.contains($0.id) }
if fresh.isEmpty { groupHasMore = false; groupOlderExhausted = true; return }
groupMessages = dedupMsgs((fresh + groupMessages).sorted {
if $0.time != $1.time { return $0.time < $1.time }
return $0.seq < $1.seq
})
}
func sendGroup(text: String, mention: RelayAccount?, image: Data?) async {
if groupIdsByEndpoint.isEmpty { await ensureGroup() }
guard !groupIdsByEndpoint.isEmpty else { showToast("群还没建好，先添加账号"); return}
var localPaths: [String] = []
if let image {
let lp = "local:" + UUID().uuidString
mediaCache["|" + lp] = image
localPaths = [lp]
}
groupMessages.append(Msg(id: UUID().uuidString, role: "user", text: text,
accountKey: "", sessionId: "", mediaPaths: localPaths))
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
var paths: [String] = []
let direct = payload.str("relay_path", "url", "path")
if !direct.isEmpty { paths.append(direct) }
paths.append(contentsOf: mediaPaths(payload))
var seenBase = Set<String>()
for p in paths where seenBase.insert(Self.mediaKey(p)).inserted {
attachMedia(accountKey: accountKey, sessionId: sessionId,
groupId: eventGroupId, path: p)
}
if paths.isEmpty && !eventGroupId.isEmpty {
Task { await loadGroupMessages(forceHistorySync: true) }
}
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
await loadGroupMessages(forceHistorySync: true)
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
guard !text.isEmpty else { return }
let key = accountKey + "|" + sessionId + "|" + groupId
if streamLastChunk[key] == text { return }
streamLastChunk[key] = text
let rawOld = streamRaw[key] ?? ""
let raw = (!rawOld.isEmpty && text.hasPrefix(rawOld)) ? text : rawOld + text
streamRaw[key] = raw
let shown = Self.stripInjectedText(raw)
if isGroupEvent(groupId) {
if let mid = streamMsgId[key],
let i = groupMessages.firstIndex(where: { $0.id == mid}) {
groupMessages[i].text = shown
} else if !shown.isEmpty {
let m = Msg(id: UUID().uuidString, role: "assistant", text: shown,
accountKey: accountKey, sessionId: sessionId, done: false)
streamMsgId[key] = m.id; groupMessages.append(m)
}
} else {
let lk = chatListKey(accountKey: accountKey, sessionId: sessionId)
var list = chatMessages[lk] ?? []
if let mid = streamMsgId[key], let i = list.firstIndex(where: { $0.id == mid}) {
list[i].text = shown
} else if !shown.isEmpty {
let m = Msg(id: UUID().uuidString, role: "assistant", text: shown,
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
let media = mediaPaths(payload)
let opts = Self.optionLabels(payload)
let mediaBases = media.map { Self.mediaKey($0) }.sorted().joined(separator: ",")
let fingerprint = "\(accountKey)|\(sessionId)|\(text)|\(mediaBases)|\(opts.joined(separator: ","))"
let key = accountKey + "|" + sessionId + "|" + groupId
let streamId = streamMsgId[key]
streamMsgId[key] = nil
streamLastChunk[key] = nil
if isGroupEvent(groupId) { pendingGroupAccounts.remove(accountKey) }
if seenFinal.contains(fingerprint) || (!mid.isEmpty && seenFinal.contains("mid|" + mid)) {
// 重复 final：去掉流式占位；后到的选项按钮/图片并进已有消息，不吞
if isGroupEvent(groupId) {
if let streamId { groupMessages.removeAll { $0.id == streamId}}
if !opts.isEmpty || !media.isEmpty {
if let i = groupMessages.lastIndex(where: { (!mid.isEmpty && $0.id == mid) || ($0.accountKey == accountKey && $0.text == text) }) {
if !opts.isEmpty { groupMessages[i].options = opts }
groupMessages[i].mediaPaths = Self.dedupMediaPaths(groupMessages[i].mediaPaths + media)
} else if !opts.isEmpty {
groupMessages.append(Msg(id: mid.isEmpty ? UUID().uuidString : mid,
role: "assistant", text: text, accountKey: accountKey,
sessionId: sessionId, mediaPaths: media, options: opts))
}
groupMessages = dedupMsgs(groupMessages)
}
} else {
let lk = chatListKey(accountKey: accountKey, sessionId: sessionId)
if let streamId { chatMessages[lk]?.removeAll { $0.id == streamId} }
if !opts.isEmpty || !media.isEmpty {
var list = chatMessages[lk] ?? []
if let i = list.lastIndex(where: { (!mid.isEmpty && $0.id == mid) || ($0.accountKey == accountKey && $0.text == text) }) {
if !opts.isEmpty { list[i].options = opts }
list[i].mediaPaths = Self.dedupMediaPaths(list[i].mediaPaths + media)
} else if !opts.isEmpty {
list.append(Msg(id: mid.isEmpty ? UUID().uuidString : mid,
role: "assistant", text: text, accountKey: accountKey,
sessionId: sessionId, mediaPaths: media, options: opts))
}
chatMessages[lk] = dedupMsgs(list)
}
}
return
}
seenFinal.insert(fingerprint)
if !mid.isEmpty { seenFinal.insert("mid|" + mid) }
if seenFinal.count > 600 { seenFinal.removeAll() }
streamRaw[key] = nil
if isGroupEvent(groupId) {
if let streamId, let i = groupMessages.firstIndex(where: { $0.id == streamId}) {
if !text.isEmpty { groupMessages[i].text = text}
groupMessages[i].done = true
if !mid.isEmpty { groupMessages[i].id = mid }
groupMessages[i].mediaPaths = Self.dedupMediaPaths(groupMessages[i].mediaPaths + media)
if !opts.isEmpty { groupMessages[i].options = opts }
} else if !text.isEmpty || !media.isEmpty || !opts.isEmpty {
groupMessages.append(Msg(id: mid.isEmpty ? UUID().uuidString : mid,
role: "assistant", text: text, accountKey: accountKey,
sessionId: sessionId, mediaPaths: media, options: opts))
}
groupMessages = dedupMsgs(groupMessages)
} else {
let lk = chatListKey(accountKey: accountKey, sessionId: sessionId)
var list = chatMessages[lk] ?? []
if let streamId, let i = list.firstIndex(where: { $0.id == streamId}) {
if !text.isEmpty { list[i].text = text}
list[i].done = true
if !mid.isEmpty { list[i].id = mid }
list[i].mediaPaths = Self.dedupMediaPaths(list[i].mediaPaths + media)
if !opts.isEmpty { list[i].options = opts }
} else if !text.isEmpty || !media.isEmpty || !opts.isEmpty {
list.append(Msg(id: mid.isEmpty ? UUID().uuidString : mid,
role: "assistant", text: text, accountKey: accountKey,
sessionId: sessionId, mediaPaths: media, options: opts))
}
chatMessages[lk] = dedupMsgs(list)
}
}
private func attachMedia(accountKey: String, sessionId: String, groupId: String, path: String) {
let base = Self.mediaKey(path)
if isGroupEvent(groupId) {
let already = groupMessages.contains {
$0.accountKey == accountKey && $0.mediaPaths.contains { Self.mediaKey($0) == base }
}
if !already {
if let i = groupMessages.lastIndex(where: { $0.accountKey == accountKey && !$0.done })
?? groupMessages.lastIndex(where: { $0.accountKey == accountKey }) {
groupMessages[i].mediaPaths.append(path)
} else if !accountKey.isEmpty {
groupMessages.append(Msg(id: Self.stableMsgId("media|" + accountKey + "|" + base),
role: "assistant", text: "", accountKey: accountKey,
sessionId: sessionId, mediaPaths: [path]))
}
}
} else {
let lk = chatListKey(accountKey: accountKey, sessionId: sessionId)
var list = chatMessages[lk] ?? []
let already = list.contains {
$0.mediaPaths.contains { Self.mediaKey($0) == base }
}
if !already {
if let i = list.lastIndex(where: { $0.role == "assistant" }) {
list[i].mediaPaths.append(path)
} else {
list.append(Msg(id: Self.stableMsgId("media|" + accountKey + "|" + base),
role: "assistant", text: "", accountKey: accountKey,
sessionId: sessionId, mediaPaths: [path]))
}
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
