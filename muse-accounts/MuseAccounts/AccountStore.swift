import Foundation
import SwiftUI
import UIKit

@MainActor
final class AccountRuntime: ObservableObject, Identifiable {
    let id: String
    @Published var account: Account
    @Published var status: String = "未连接"
    @Published var connected = false
    @Published var replying = false
    @Published var sessions: [ChatSessionInfo] = []
    @Published var messages: [String: [ChatMessage]] = [:] // sessionId -> 消息
    @Published var approvals: [ApprovalCard] = []
    @Published var avatarImage: UIImage?
    var conn: HatchConnection?
    var http: HatchHTTP?
    private var buffers: [String: Data] = [:]
    private var fetchedMedia = Set<String>()   // 图片 URL 去重：presentation+resources 同图只拉一次
    private var lastActiveSessionId = ""
    private var cachedConnect: (vm: String, token: String, notary: String, until: Date)?
    private var foregroundObserver: NSObjectProtocol?
    private var pendingDelta: [String: String] = [:]   // 增量合并缓冲，60ms 刷一次屏
    private var deltaFlushTask: Task<Void, Never>?
    private var sessionsInFlight = false
    private var lastSessionsAt = Date.distantPast
    private var historyInFlight = Set<String>()
    private var lastHistoryAt: [String: Date] = [:]
    private var pingTimer: Timer?
    private var connectTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var manualOff = false
    private var reconnectAttempt = 0
    private var pingFailures = 0   // 连续心跳失败计数，单次不判死
    private var subscribedKeys = Set<String>()   // 本条连接上已就绪的订阅（global/sessionId）
    private var sendChains: [String: Task<Void, Never>] = [:]  // 每会话发送队列，串行排队
    let log: LogFn

    init(account: Account, log: @escaping LogFn) {
        self.id = account.id; self.account = account; self.log = log
        if !account.avatarPath.isEmpty,
           let data = try? Data(contentsOf: Self.avatarURL(account.avatarPath)) {
            avatarImage = UIImage(data: data)
        }
        // 切后台 iOS 会掐 WebSocket，回前台立刻验活：活着不动，死了马上重连，
        // 别等用户发消息才发现断了、状态还一直闪「连接失败」。
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.foregroundCheck() }
        }
    }

    private func foregroundCheck() async {
        guard !manualOff else { return }
        if connected, let conn {
            if await conn.wsPing() { status = "已连接"; return }
            log("回前台验活失败，自动重连")
            connected = false
            subscribedKeys = []
            buffers = [:]
            conn.disconnect()
        }
        ensureConnected()
    }
    static func avatarURL(_ name: String) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(name)
    }

    // 保活：连接跑在独立任务里，切页/返回取消页面任务不会断连接；
    // 断线自动重连（退避），令牌约 25 分钟过期，20 分钟主动续连换新令牌。
    func ensureConnected() {
        manualOff = false
        guard !connected, connectTask == nil else { return }
        connectTask = Task { [weak self] in
            guard let self else { return }
            while !self.manualOff, !self.connected {
                await self.connectOnce()
                if self.manualOff { break }
                if self.connected { break }
                self.reconnectAttempt += 1
                let delay = min(15.0, pow(2.0, Double(min(self.reconnectAttempt - 1, 4))))
                if !self.status.contains("未放行"), !self.status.contains("登录失效") {
                    self.status = "重连中…"
                }
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            self.connectTask = nil
            // 断开通知恰好落在任务收尾时 ensureConnected 会被旧任务挡住，这里补一脚
            if !self.manualOff, !self.connected { self.ensureConnected() }
        }
    }

    // 兼容旧调用：确保连接并等它完成；调用方页面被取消也不会取消连接本身
    func connect() async {
        ensureConnected()
        await connectTask?.value
    }

    private func connectOnce() async {
        if connected { return }
        status = reconnectAttempt == 0 ? "连接中…" : "重连中…"
        let http = HatchHTTP(cookies: account.cookies, proxy: account.proxy, log: log)
        self.http = http
        do {
            // 重连先试缓存令牌（20 分钟内）：省掉 auth/check+session+token 三连请求，
            // 断线恢复从十几秒降到一两秒；缓存令牌连不上再走完整链刷新。
            var info: (String, String, String)
            if let c = cachedConnect, c.until > Date() {
                info = (c.vm, c.token, c.notary)
            } else {
                info = try await http.connectInfo()
                account.cookies = http.cookies
                cachedConnect = (info.0, info.1, info.2, Date().addingTimeInterval(20 * 60))
            }
            account.vmId = info.0
            let conn = HatchConnection(proxy: account.proxy, log: log)
            conn.onDisconnect = { [weak self, weak conn] in
                Task { @MainActor in
                    // 旧连接的断开通知不能误杀新连接
                    guard let self, !self.manualOff, self.conn === conn else { return }
                    self.connected = false
                    self.replying = false
                    self.subscribedKeys = []
                    self.buffers = [:]
                    self.status = "重连中…"
                    self.log("断线，自动重连")
                    self.ensureConnected()
                }
            }
            do {
                try await conn.connect(vmId: info.0, authToken: info.1, notary: info.2)
            } catch {
                if Self.isCancelled(error) { throw error }
                log("连接失败，刷新令牌+唤醒 VM 后重试：\(error.localizedDescription)")
                cachedConnect = nil
                await http.wake(vmId: info.0)
                try await Task.sleep(nanoseconds: 3_000_000_000)
                let fresh = try await http.connectInfo()
                account.cookies = http.cookies
                account.vmId = fresh.0
                cachedConnect = (fresh.0, fresh.1, fresh.2, Date().addingTimeInterval(20 * 60))
                try await conn.connect(vmId: fresh.0, authToken: fresh.1, notary: fresh.2)
            }
            self.conn = conn
            subscribedKeys = []
            buffers = [:]
            connected = true
            reconnectAttempt = 0
            pingFailures = 0
            status = "已连接"
            let sub = try await subscribe(sessionId: nil)
            guard sub == 200 else {
                connected = false; subscribedKeys = []; buffers = [:]
                conn.disconnect(); self.conn = nil
                throw NSError(domain: "Muse", code: 10,
                              userInfo: [NSLocalizedDescriptionKey: "订阅失败（\(sub)），自动重连"])
            }
            startKeepalive()
            // 名称头像/会话列表串行后台拉：一连上就并发三四个请求抢发送队列，
            // 是连上几秒卡顿/被踢的诱因之一；串行不堵发消息。
            Task {
                await loadIdentity()
                await loadSessions(force: true)
            }
        } catch {
            if Self.isCancelled(error) {
                // 页面切走等取消不算连接失败，不显示「已取消」，保活循环会重试
                status = "连接中…"
                log("连接被取消（切页），自动重试")
            } else {
                status = error.localizedDescription
                log("连接失败：\(error.localizedDescription)")
            }
        }
    }

    private static func isCancelled(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    private func startKeepalive() {
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.pingOrReconnect() }
        }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            // 令牌约 25 分钟过期：20 分钟后、且不在回复时才主动续连，
            // 回复中途断开重连会把这一轮打断（看起来像连上就断）。
            try? await Task.sleep(nanoseconds: 20 * 60 * 1_000_000_000)
            while let self, !self.manualOff, self.connected, self.replying {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
            guard let self, !self.manualOff, self.connected else { return }
            self.log("令牌到期前主动续连")
            self.cachedConnect = nil
            self.connected = false
            self.subscribedKeys = []
            self.buffers = [:]
            self.conn?.disconnect()
            self.ensureConnected()
        }
    }

    private func pingOrReconnect() async {
        guard connected, let conn else { return }
        // 最近 60 秒收到过帧说明通道活着，不用 ping（叠号式保活：别频繁探活误杀）
        if Date().timeIntervalSince(conn.lastReceiveAt) < 60 {
            pingFailures = 0
            return
        }
        // WebSocket 协议 ping，不占 Noise 队列、不依赖未知 RPC 路径
        if await conn.wsPing() { pingFailures = 0; return }
        pingFailures += 1
        if pingFailures >= 3, Date().timeIntervalSince(conn.lastReceiveAt) > 90, connected, !manualOff {
            pingFailures = 0
            log("心跳连续无响应，自动重连")
            status = "重连中…"
            connected = false
            subscribedKeys = []
            buffers = [:]
            conn.disconnect()
            ensureConnected()
        }
    }

    func disconnect() {
        manualOff = true
        connectTask?.cancel(); connectTask = nil
        refreshTask?.cancel(); refreshTask = nil
        pingTimer?.invalidate()
        conn?.disconnect(); conn = nil
        subscribedKeys = []
        connected = false; replying = false; status = "未连接"
    }

    // 订阅就绪才算数：同一条连接重复订阅直接跳过，避免重复流互相干扰；
    // 断线重连后 subscribedKeys 已清空，会重新订阅。
    @discardableResult
    func subscribe(sessionId: String?) async throws -> Int {
        // 只订阅全局一条流：再按会话订阅会重复收到同一事件，消息翻倍重叠。
        // 全局事件 payload 带 session_id，handleLine 按会话分发。
        if sessionId != nil { return 200 }
        let key = "global"
        if subscribedKeys.contains(key) { return 200 }
        guard let conn else { return 0 }
        var body: [String: Any] = ["capabilities": ["delta_stream", "chat_cancel"]]
        if let sessionId { body["session_id"] = sessionId }
        let status = try await conn.subscribe(path: "/chat/subscribe", body: body) { [weak self] data in
            Task { @MainActor in self?.feed(data, key: key) }
        }
        if status == 200 { subscribedKeys.insert(key) }
        log("订阅 \(key) → \(status)")
        return status
    }

    // 发消息前等连接+订阅就绪（全局订阅必备，会话订阅 404=新会话待创建，不拦）
    private func waitReady(sessionId: String) async -> Bool {
        ensureConnected()
        for _ in 0..<300 where !connected {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard connected else { return false }
        _ = try? await subscribe(sessionId: nil)
        return connected && subscribedKeys.contains("global")
    }

    private func feed(_ data: Data, key: String) {
        var buf = buffers[key] ?? Data()
        buf += data
        var start = buf.startIndex
        while let nl = buf[start...].firstIndex(of: 0x0A) {
            handleLine(Data(buf[start..<nl]))
            start = buf.index(after: nl)
        }
        buffers[key] = start == buf.startIndex ? buf : Data(buf[start...])
    }

    private func handleLine(_ line: Data) {
        guard !line.isEmpty else { return }
        // 不做整行哈希去重：相同文本的增量行（「。」「的」）会被误吞丢字，
        // 现在只订阅全局一条流，不会双份；消息级去重在 finish/合并处做。
        guard let text = String(data: line, encoding: .utf8) else { return }
        let obj = jsonObject(line)
        guard (obj["type"] as? String) == "event" else { return }
        let event = obj["event"] as? String ?? ""
        let payload = obj.dict("payload")
        switch event {
        case "delta.text_append":
            let sid = payload.str("session_id")
            let t = payload["text"] as? String ?? ""
            appendDelta(sessionId: sid, text: t)
        case "delta.message_done":
            finishMessage(sessionId: resolveSessionId(payload), payload: payload)
        case "delta.presentation":
            handlePresentation(payload)
        case "task.status", "agent.status":
            if (payload["status"] as? String) == "running" { replying = true }
        case "approvals.snapshot", "needs_approval":
            handleApprovals(payload, raw: text)
        case "client.invoke":
            // 不注册工具；意外收到就错误回传，避免一轮挂满超时
            let invokeId = payload.str("invoke_id")
            log("收到 client.invoke（未注册工具，拒绝）\(payload.str("command_id"))")
            Task {
                _ = try? await conn?.call(verb: "POST", path: "/client/invoke-result", body: [
                    "invoke_id": invokeId, "ok": false,
                    "error": ["code": "unsupported", "message": "client has no device commands"]])
            }
        case "sessions.updated":
            Task { await loadSessions() }   // 内部节流，回复期间不抢队列
        default:
            break
        }
    }

    // 增量先攒进缓冲，60ms 合并刷一次：逐 token 改 @Published 会让
    // 整个列表（群聊还要排序合并）每字重排，MainActor 队列越积越慢。
    private func appendDelta(sessionId: String, text: String) {
        guard !text.isEmpty else { return }
        if !replying { replying = true }
        pendingDelta[sessionId, default: ""] += text
        guard deltaFlushTask == nil else { return }
        deltaFlushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard let self else { return }
            self.deltaFlushTask = nil
            self.flushDelta()
        }
    }

    private func flushDelta() {
        guard !pendingDelta.isEmpty else { return }
        let pending = pendingDelta; pendingDelta = [:]
        for (sessionId, text) in pending {
            var list = messages[sessionId] ?? []
            if var last = list.last, last.role == "assistant", !last.done {
                last.text += text
                list[list.count - 1] = last
            } else {
                list.append(ChatMessage(role: "assistant", text: text,
                                        accountId: account.id, done: false))
            }
            messages[sessionId] = list
        }
    }

    private func finishMessage(sessionId: String, payload: [String: Any]) {
        flushDelta()   // 先把攒着的增量刷出来，再用 transcript 校正
        let status = payload["status"] as? String ?? ""
        // transcript 权威全文
        var fullText = ""
        var commentaryOnly = true
        let transcript = payload.dict("transcript")
        for msg in transcript.arr("messages") {
            for item in msg.arr("content") where (item["type"] as? String) == "text" {
                let recipient = item["recipient"] as? String ?? ""
                if recipient != "commentary" { commentaryOnly = false }
                fullText += item["text"] as? String ?? ""
            }
        }
        var list = messages[sessionId] ?? []
        if var last = list.last, last.role == "assistant", !last.done {
            if !fullText.isEmpty { last.text = fullText }
            last.done = true
            last.commentary = commentaryOnly && status == "completed"
            list[list.count - 1] = last
        } else if !fullText.isEmpty {
            // 定稿事件重复到达（双订阅/重连回放）时，上一条同文就不重复追加
            let dup = list.last.map {
                $0.role == "assistant" && $0.done && Self.norm($0.text) == Self.norm(fullText)
            } ?? false
            if !dup {
                list.append(ChatMessage(role: "assistant", text: fullText,
                                        accountId: account.id, done: true,
                                        commentary: commentaryOnly))
            }
        }
        if status == "failed" {
            list.append(ChatMessage(role: "system", text: "这一轮失败了，再发一次试试。",
                                    accountId: account.id))
        }
        messages[sessionId] = list
        if !commentaryOnly || status != "completed" { replying = false }
        // resources 兜底附件（与 presentation 同图按 URL 去重）
        for url in Self.mediaURLs(in: payload["resources"] ?? []) {
            fetchMedia(url: url, sessionId: sessionId)
        }
    }

    // 事件归属会话：session_id 缺失时看 chat_context，再兜底最近活跃/群聊/主会话。
    // 旧版 presentation 无 session_id 时图片落进 messages[""]，界面永远看不到。
    private func resolveSessionId(_ payload: [String: Any]) -> String {
        let sid = payload.str("session_id", "chat_id")
        if !sid.isEmpty { return sid }
        let ctx = payload.dict("chat_context").str("chat_id", "session_id")
        if !ctx.isEmpty { return ctx }
        if !lastActiveSessionId.isEmpty { return lastActiveSessionId }
        if !account.groupSessionId.isEmpty { return account.groupSessionId }
        return sessions.first(where: { $0.isPrimary })?.id ?? ""
    }

    // 递归找媒体 URL：variants.original / url / original_url / metadata(JSON字符串) 等
    // 形态都认，只认含 /media/ 或图片视频文件后缀的，避免把头像等无关链接拉进来。
    static func mediaURLs(in any: Any) -> [String] {
        var out: [String] = []
        func isMedia(_ s: String) -> Bool {
            let lower = s.lowercased()
            if lower.contains("/media/") || lower.contains("/fs/raw/") { return true }
            let exts = [".png", ".jpg", ".jpeg", ".webp", ".gif", ".mp4", ".mov",
                        ".mp3", ".wav", ".pdf"]
            return exts.contains { lower.contains($0) }
        }
        func walk(_ v: Any) {
            if let s = v as? String {
                if isMedia(s), !out.contains(s) { out.append(s) }
                // metadata 可能是 JSON 字符串，里面藏着 variants.original
                if s.hasPrefix("{"), let obj = try? JSONSerialization.jsonObject(
                    with: Data(s.utf8)) {
                    walk(obj)
                }
            } else if let d = v as? [String: Any] {
                for (k, val) in d {
                    // 明确的媒体字段名：值即使没后缀/没 /media/ 也认
                    if ["original", "url", "path", "image_path", "file_path", "src", "href"]
                        .contains(k), let s = val as? String, !s.isEmpty,
                       !s.hasPrefix("http") || isMedia(s) || s.contains("metaaivm") {
                        let cleaned = s.hasPrefix("sandbox://")
                            ? String(s.dropFirst("sandbox://".count)) : s
                        if !out.contains(cleaned) { out.append(cleaned) }
                        continue
                    }
                    // variants 里只取 original，避免同一图多尺寸重复拉
                    if k == "variants", let variants = val as? [String: Any] {
                        if let orig = variants["original"] { walk(orig) }
                        continue
                    }
                    walk(val)
                }
            } else if let a = v as? [Any] {
                for item in a { walk(item) }
            }
        }
        walk(any)
        return out
    }

    private func handlePresentation(_ payload: [String: Any]) {
        let sid = resolveSessionId(payload)
        let urls = Self.mediaURLs(in: payload["data"] ?? payload)
        log("presentation 附件 \(urls.count) 个 → 会话 \(sid.isEmpty ? "主聊天" : sid)")
        if urls.isEmpty {
            log("presentation 没找到媒体URL，data字段：\(payload.dict("data").keys.sorted().joined(separator: ","))")
        }
        for url in urls { fetchMedia(url: url, sessionId: sid) }
    }

    private func fetchMedia(url: String, sessionId: String) {
        // 去重按「会话+URL」：全局去重会让图片只进第一个会话，群聊/单聊另一边永远看不到
        let dedupKey = sessionId + "|" + url
        guard !fetchedMedia.contains(dedupKey) else { return }
        fetchedMedia.insert(dedupKey)
        // URL 可能是完整 https://<vm>.metaaivm.com/...（只在隧道内可达，取 path 走隧道）
        // 也可能是 /media/raw/... 相对路径
        var path = url
        if let comps = URLComponents(string: url), comps.scheme != nil {
            path = comps.path
            if let q = comps.query { path += "?\(q)" }
        }
        if !path.hasPrefix("/") { path = "/" + path }
        let name = path.split(separator: "/").last.map(String.init) ?? "附件"
        // 路径候选：原样 / media/raw / fs/raw，形态没钉死就逐个试
        var candidates = [path]
        let bare = String(path.drop(while: { $0 == "/" }))
        for pre in ["/media/raw/", "/fs/raw/"] {
            if !bare.hasPrefix("media/raw/"), !bare.hasPrefix("fs/raw/") {
                candidates.append(pre + bare)
            }
        }
        Task {
            for attempt in 0..<3 {
                var resp: RPCResponse?
                if let conn {
                    for cand in candidates {
                        if let r = try? await conn.call(verb: "GET", path: cand, timeout: 60),
                           r.status == 200, !r.body.isEmpty { resp = r; break }
                    }
                }
                if let resp {
                    log("附件拉取成功 \(name) \(resp.body.count) 字节")
                    var list = self.messages[sessionId] ?? []
                    if UIImage(data: resp.body) != nil {
                        list.append(ChatMessage(role: "assistant", text: "",
                                                accountId: self.account.id, imageData: resp.body))
                    } else {
                        list.append(ChatMessage(role: "assistant", text: "",
                                                accountId: self.account.id,
                                                fileName: name, fileData: resp.body))
                    }
                    self.messages[sessionId] = list
                    return
                }
                // 生成后数分钟内可取，刚生成可能还没就绪，隔几秒重试
                log("附件拉取失败 \(name) 第 \(attempt + 1) 次")
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
            self.fetchedMedia.remove(dedupKey)
            var list = self.messages[sessionId] ?? []
            list.append(ChatMessage(role: "system",
                                    text: "附件 \(name) 没拉下来，去官方 App 看这张图。",
                                    accountId: self.account.id))
            self.messages[sessionId] = list
        }
    }

    // 批准卡：原生字段未完全钉死，递归找带 id 的批准对象，容错渲染
    private func handleApprovals(_ payload: [String: Any], raw: String) {
        log("批准事件原文：\(String(raw.prefix(600)))")
        var found: [[String: Any]] = []
        func walk(_ any: Any) {
            if let d = any as? [String: Any] {
                let id = d.str("approvalId", "approval_id", "id")
                let hasOptions = d["options"] != nil || d["choices"] != nil
                let hasTitle = d["title"] != nil || d["question"] != nil || d["policySubject"] != nil
                if !id.isEmpty && (hasOptions || hasTitle) { found.append(d) }
                for v in d.values { walk(v) }
            } else if let a = any as? [Any] {
                for v in a { walk(v) }
            }
        }
        walk(payload)
        var cards: [ApprovalCard] = []
        for d in found {
            let id = d.str("approvalId", "approval_id", "id")
            var options: [(String, String)] = []
            for o in d.arr("options") + d.arr("choices") {
                let decision = o.str("decision", "choiceId", "id", "value")
                let label = o.str("label", "title", "text")
                if !decision.isEmpty { options.append((decision, label.isEmpty ? decision : label)) }
            }
            if options.isEmpty {
                options = [("allow_once", "允许一次"), ("deny_once", "拒绝")]
            }
            var detailLines: [String] = []
            for item in d.arr("details") {
                detailLines.append("\(item.str("label"))：\(item.str("value"))")
            }
            let detail = detailLines.isEmpty
                ? d.str("question", "description", "policySubject", "subject")
                : detailLines.joined(separator: "\n")
            cards.append(ApprovalCard(
                id: id, accountId: account.id,
                title: d.str("title", "question", "policySubject").isEmpty
                    ? "需要你批准" : d.str("title", "question", "policySubject"),
                detail: detail, options: options, rawJSON: raw))
        }
        // snapshot 语义：以最新快照为准对账
        approvals = cards
    }

    func decide(_ card: ApprovalCard, decision: String) async {
        guard let conn else { return }
        log("批准回传 \(card.id) → \(decision)")
        // 原生路径未钉死：候选路径逐个试，日志记录哪个通（见 docs/protocol-approval.md §3.4）
        let candidates: [(Int, String, [String: Any])] = [
            (1, "/approvals/\(card.id)/decide", ["decision": decision]),
            (1, "/approvals/decide", ["approval_id": card.id, "decision": decision]),
            (1, "/approvals/\(card.id)", ["decision": decision]),
            (0, "/approvals/\(card.id)/decide", ["decision": decision]),
            (0, "/chat/approvals/\(card.id)", ["decision": decision]),
        ]
        for (service, path, body) in candidates {
            if let resp = try? await conn.call(verb: "POST", path: path, body: body, service: service) {
                log("批准候选 service=\(service) \(path) → \(resp.status) \(String(data: resp.body.prefix(200), encoding: .utf8) ?? "")")
                if resp.status == 200 || resp.status == 201 || resp.status == 204 {
                    approvals.removeAll { $0.id == card.id }
                    return
                }
            }
        }
        log("批准回传候选全失败，去官方 App/网页点批准，日志已记录")
    }

    func loadIdentity() async {
        guard let conn else { return }
        guard let resp = try? await conn.call(verb: "GET", path: "/identity"),
              resp.status == 200 else { log("identity 拉取失败"); return }
        let result = jsonObject(resp.body).dict("result")
        let name = result["name"] as? String ?? ""
        if !name.isEmpty { account.displayName = name }
        let avatar = result.dict("avatar")
        account.themeColor = avatar["chat_theme_color"] as? String ?? ""
        let imagePath = avatar.str("image_path", "canonical_path")
        if !imagePath.isEmpty {
            for prefix in ["/media/raw/", "/fs/raw/"] {
                if let r = try? await conn.call(verb: "GET", path: prefix + imagePath),
                   r.status == 200, let img = UIImage(data: r.body) {
                    avatarImage = img
                    let file = "avatar-\(account.id).png"
                    try? r.body.write(to: Self.avatarURL(file))
                    account.avatarPath = file
                    break
                }
            }
        }
        log("名称头像已同步：\(account.name)")
    }

    func loadSessions(force: Bool = false) async {
        guard let conn, !sessionsInFlight else { return }
        // 节流：20 秒内不重复拉，回复期间不拉（别和发消息抢发送队列）
        if !force, replying || Date().timeIntervalSince(lastSessionsAt) < 20 { return }
        sessionsInFlight = true
        defer { sessionsInFlight = false; lastSessionsAt = Date() }
        guard let resp = try? await conn.call(verb: "GET", path: "/api/session/list"),
              resp.status == 200 else { return }
        let result = jsonObject(resp.body).dict("result")
        let list = result.arr("sessions").map { s in
            ChatSessionInfo(id: s.str("session_id", "id"),
                            title: s.str("title").isEmpty ? "旁聊" : s.str("title"),
                            isPrimary: (s["is_primary"] as? Bool) ?? false,
                            unread: (s["unread_count"] as? Int) ?? 0)
        }.filter { !$0.id.isEmpty }
        if !list.isEmpty { sessions = list }
    }

    // 剥掉发送时注入的共享记忆/群聊互通前缀，只留用户原文。
    // 标记后可能跟换行/空格/无换行，取最后一次出现的位置之后的内容。
    static func stripInjected(_ text: String) -> String {
        if let r = text.range(of: "【我这次说的话】", options: .backwards) {
            return String(text[r.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 只有注入段、没有原文标记的历史行不显示注入内容
        if text.hasPrefix("【共享记忆") || text.hasPrefix("【群聊里") {
            return ""
        }
        return text
    }
    static func norm(_ text: String) -> String {
        stripInjected(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    func loadHistory(sessionId: String, force: Bool = false) async -> Bool {
        guard let conn else { log("历史未拉：还没连接"); return false }
        // 节流：同会话 20 秒内不重复拉、同时只拉一份，历史同步不阻塞收发
        if historyInFlight.contains(sessionId) { return true }
        if !force, let last = lastHistoryAt[sessionId],
           Date().timeIntervalSince(last) < 20 { return true }
        historyInFlight.insert(sessionId)
        defer { historyInFlight.remove(sessionId); lastHistoryAt[sessionId] = Date() }
        var path = "/chat/history?limit=30"
        if !sessionId.isEmpty { path += "&session_id=\(sessionId)" }
        guard let resp = try? await conn.call(verb: "GET", path: path) else {
            log("历史拉取失败：通道无响应")
            return false
        }
        guard resp.status == 200 else {
            log("历史拉取失败：HTTP \(resp.status) \(String(data: resp.body.prefix(200), encoding: .utf8) ?? "")")
            return false
        }
        let top = jsonObject(resp.body)
        let result = top.dict("result").isEmpty ? top : top.dict("result")
        var events = result.arr("chat_events")
        if events.isEmpty { events = result.arr("messages") }
        if events.isEmpty { events = result.arr("events") }
        if events.isEmpty { events = result.arr("history") }
        var msgs: [ChatMessage] = []
        for ev in events {
            let payload = ev.dict("payload").isEmpty ? ev : ev.dict("payload")
            let kind = (ev.str("type", "event") + " " + payload.str("role", "sender", "recipient"))
                .lowercased()
            var text = payload.str("text", "content", "message")
            if text.isEmpty {
                // content 可能是 [{type:text, text:...}] 数组
                text = payload.arr("content")
                    .filter { ($0["type"] as? String) == "text" || $0["text"] != nil }
                    .map { $0["text"] as? String ?? "" }
                    .joined()
            }
            // 历史附件：resources/presentation 里的媒体 URL 拉下来渲染，
            // 文本里的 [image:...]/[file:...] 占位剥掉不显示
            let media = Self.mediaURLs(in: payload["resources"] ?? [])
                + Self.mediaURLs(in: payload["data"] ?? [:])
            for url in media { fetchMedia(url: url, sessionId: sessionId) }
            text = text.replacingOccurrences(
                of: "\\[(image|file):[^\\]]*\\]", with: "",
                options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            if kind.contains("user") || kind.contains("human") {
                msgs.append(ChatMessage(role: "user", text: text, accountId: account.id))
            } else if kind.contains("assistant") || kind.contains("agent")
                        || kind.contains("message_done") || kind.contains("commentary") {
                msgs.append(ChatMessage(role: "assistant", text: text, accountId: account.id))
            }
        }
        if !msgs.isEmpty {
            // 历史用户消息可能带注入前缀，显示时剥掉只留原文，避免和本地气泡重叠两份
            msgs = msgs.compactMap { m in
                guard m.role == "user" else { return m }
                var copy = m; copy.text = Self.stripInjected(m.text)
                return copy.text.isEmpty ? nil : copy
            }
            // 同步合并：历史为准；本地只保留正在流式/带附件/历史还没有的（规范化比对去重）
            let existing = messages[sessionId] ?? []
            let histKeys = Set(msgs.map { $0.role + "|" + Self.norm($0.text) })
            let localOnly = existing.filter { m in
                if m.imageData != nil || m.fileData != nil { return true }
                if !m.done, m.role == "assistant" {
                    // 流式中但历史已有同文定稿 → 已覆盖，丢弃防重叠
                    return !histKeys.contains("assistant|" + Self.norm(m.text))
                }
                return !histKeys.contains(m.role + "|" + Self.norm(m.text))
            }
            messages[sessionId] = msgs + localOnly.filter {
                !$0.text.isEmpty || $0.imageData != nil || $0.fileData != nil
            }
        }
        log("历史 \(sessionId.isEmpty ? "主聊天" : sessionId) \(msgs.count) 条（事件 \(events.count) 个）")
        return true
    }

    // text=界面显示原文；wireText=实际发给 Muse 的文本（记忆融合注入时带共享上下文）
    // 同一会话串行排队：上一条没发完，下一条自动等，不并发撞 409。
    func send(sessionId: String, text: String, image: Data? = nil,
              fileName: String? = nil, fileData: Data? = nil,
              wireText: String? = nil) async {
        lastActiveSessionId = sessionId
        var list = messages[sessionId] ?? []
        list.append(ChatMessage(role: "user", text: text, accountId: account.id,
                                imageData: image, fileName: fileName ?? "", fileData: fileData))
        messages[sessionId] = list
        let prev = sendChains[sessionId]
        let job = Task { [weak self] in
            await prev?.value
            await self?.deliver(sessionId: sessionId, text: text, image: image,
                                fileName: fileName, fileData: fileData, wireText: wireText)
        }
        sendChains[sessionId] = job
        await job.value
    }

    private func setNotice(sessionId: String, id: String, text: String?) {
        var list = messages[sessionId] ?? []
        list.removeAll { $0.id == id }
        if let text {
            list.append(ChatMessage(id: id, role: "system", text: text, accountId: account.id))
        }
        messages[sessionId] = list
    }

    // 409=会话正忙（上一轮还在生成/别处正在回复）。不报错放弃：
    // 等订阅就绪后排队自动重发，退避最长约 3 分钟，界面中文说明。
    private func deliver(sessionId: String, text: String, image: Data?,
                         fileName: String? = nil, fileData: Data? = nil,
                         wireText: String?) async {
        let wire = wireText ?? text
        let noticeId = "send-notice-\(UUID().uuidString)"
        var body: [String: Any] = ["message": wire,
                                   "capabilities": ["delta_stream", "chat_cancel"]]
        if !sessionId.isEmpty { body["session_id"] = sessionId }
        var items: [[String: Any]] = []
        if let image {
            items.append(["type": "image", "mime_type": "image/jpeg",
                          "data_base64": image.base64EncodedString(), "filename": "photo.jpg"])
        }
        if let fileData {
            let name = fileName ?? "file"
            items.append(["type": "file", "mime_type": Self.mimeType(name),
                          "data_base64": fileData.base64EncodedString(), "filename": name])
        }
        if !items.isEmpty {
            body["items"] = [["type": "text", "text": wire]] + items
        }
        let delays: [Double] = [3, 5, 8, 12, 20, 30, 45, 60]
        for attempt in 0...delays.count {
            if !(await waitReady(sessionId: sessionId)) {
                if attempt == delays.count { break }
                setNotice(sessionId: sessionId, id: noticeId,
                          text: "还没连上，正在自动重连，消息已排队，不用再点发送。")
                try? await Task.sleep(nanoseconds: UInt64(delays[attempt] * 1_000_000_000))
                continue
            }
            guard let conn else { continue }
            do {
                let resp = try await conn.call(verb: "POST", path: "/chat/stream", body: body)
                let respText = String(data: resp.body.prefix(300), encoding: .utf8) ?? ""
                log("chat/stream → \(resp.status) \(respText)")
                if resp.status == 200 || resp.status == 201 || resp.status == 202 {
                    setNotice(sessionId: sessionId, id: noticeId, text: nil)
                    replying = true
                    return
                }
                if [409, 429, 502, 503].contains(resp.status) {
                    if attempt == delays.count { break }
                    setNotice(sessionId: sessionId, id: noticeId,
                              text: "对方正忙，上一轮还没结束。消息已排队，会自动重发，不用再点。")
                    try? await Task.sleep(nanoseconds: UInt64(delays[attempt] * 1_000_000_000))
                    continue
                }
                replying = false
                let why: String
                switch resp.status {
                case 400: why = "发送失败：消息格式被服务端拒绝（400），看「我的→协议日志」。"
                case 401, 403: why = "发送失败：登录失效（\(resp.status)），去「账号」页重新连接。"
                case 404: why = "发送失败：这个会话不存在了（404），回消息列表重新进。"
                default: why = "发送失败（\(resp.status)），看「我的→协议日志」或重连后再发。"
                }
                setNotice(sessionId: sessionId, id: noticeId, text: why)
                return
            } catch {
                log("发送异常：\(error.localizedDescription)")
                if attempt == delays.count { break }
                setNotice(sessionId: sessionId, id: noticeId,
                          text: "连接不稳，消息已排队自动重发，不用再点。")
                try? await Task.sleep(nanoseconds: UInt64(delays[attempt] * 1_000_000_000))
            }
        }
        replying = false
        setNotice(sessionId: sessionId, id: noticeId,
                  text: "排队等了 3 分钟对方还在忙，这条没发出去。等回复结束后再发一次。")
    }

    static func mimeType(_ name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf": return "application/pdf"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "txt", "md": return "text/plain"
        case "json": return "application/json"
        case "mp4": return "video/mp4"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        case "zip": return "application/zip"
        case "doc": return "application/msword"
        case "docx": return "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        case "xls": return "application/vnd.ms-excel"
        case "xlsx": return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        default: return "application/octet-stream"
        }
    }

    func cancel(sessionId: String) async {
        _ = try? await conn?.call(verb: "POST", path: "/chat/cancel",
                                  body: ["session_id": sessionId])
        replying = false
    }
}

@MainActor
final class Store: ObservableObject {
    @Published var runtimes: [AccountRuntime] = []
    @Published var logs: [String] = []
    @Published var groupTargetId: String? // 群聊@单选，存 Store 切 Tab 不丢
    @Published var groupIds: [String] = [] { // 群聊选中的账号（持久保存）
        didSet { UserDefaults.standard.set(groupIds, forKey: "groupIds") }
    }
    // 记忆融合：大号小号共用一份共享记忆。官方协议没有服务端记忆合并接口，
    // App 把共享记忆注入每个账号的会话上下文，两个 Muse 都按同一份记忆回答。
    @Published var sharedMemoryEnabled: Bool {
        didSet { UserDefaults.standard.set(sharedMemoryEnabled, forKey: "sharedMemoryEnabled") }
    }
    @Published var sharedMemory: String {
        didSet { UserDefaults.standard.set(sharedMemory, forKey: "sharedMemory") }
    }
    private var injectedKeys: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "sharedMemoryInjected") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "sharedMemoryInjected") }
    }
    private var lastExtraHash: [String: UInt64] = [:]   // 群聊他人回复没变就不重复注入
    // 稳定哈希（String.hashValue 每次启动都变，会导致共享记忆每次重启重注入、变慢）
    static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
    }

    init() {
        sharedMemoryEnabled = UserDefaults.standard.bool(forKey: "sharedMemoryEnabled")
        sharedMemory = UserDefaults.standard.string(forKey: "sharedMemory") ?? ""
        load()
    }

    // 生成实际发送文本：需要时在用户原文前带共享记忆（每账号每会话每版只注入一次，
    // 记忆改了自动注入更新版）；extra 为群聊里其他成员的上一条回复（互通上下文）。
    func wireText(runtime: AccountRuntime, sessionId: String, text: String,
                  extra: String = "") -> String {
        var parts: [String] = []
        let memory = sharedMemory.trimmingCharacters(in: .whitespacesAndNewlines)
        if sharedMemoryEnabled, !memory.isEmpty {
            let key = "\(runtime.id)|\(sessionId)|\(Self.stableHash(memory))"
            if !injectedKeys.contains(key) {
                var keys = injectedKeys; keys.insert(key); injectedKeys = keys
                // 注入体积封顶，太长会拖慢首字；超长部分请在「我的」里精简共享记忆
                let capped = memory.count > 4000 ? String(memory.prefix(4000)) : memory
                parts.append("【共享记忆·大号小号融合】下面这份记忆是我的两个 Muse 账号共用的，请记住并按它回答，之后不用复述：\n\(capped)")
                log("共享记忆已注入 \(runtime.account.name)（\(capped.count) 字）")
            }
        }
        if !extra.isEmpty {
            // 他人上一条回复每条消息都重复注入会让上下文越滚越大、越回越慢；
            // 内容没变就跳过，变了才注入（封顶 800 字）
            let h = Self.stableHash(extra)
            let k = "\(runtime.id)|\(sessionId)"
            if lastExtraHash[k] != h {
                lastExtraHash[k] = h
                parts.append(String(extra.prefix(800)))
            }
        }
        if parts.isEmpty { return text }
        return parts.joined(separator: "\n\n") + "\n\n【我这次说的话】\n" + text
    }

    // 立即同步：清掉注入记录，下次给每个账号发消息时重新注入最新共享记忆
    func resyncSharedMemory() {
        injectedKeys = []
        log("共享记忆已标记重新同步，下次发消息注入两个账号")
    }

    private static let logFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f
    }()
    func log(_ s: String) {
        logs.append("\(Self.logFormatter.string(from: Date())) \(s)")
        if logs.count > 300 { logs.removeFirst(logs.count - 300) }
    }

    func load() {
        guard let data = Keychain.load("accounts"),
              let accounts = try? JSONDecoder().decode([Account].self, from: data) else { return }
        runtimes = accounts.map { AccountRuntime(account: $0, log: { [weak self] s in
            Task { @MainActor in self?.log(s) }
        }) }
        let saved = UserDefaults.standard.stringArray(forKey: "groupIds") ?? []
        let valid = saved.filter { id in runtimes.contains { $0.id == id } }
        groupIds = valid.isEmpty ? Array(runtimes.prefix(2).map { $0.id }) : valid
        // 连接预热错峰：同出口多号同时连易触发限流（叠号同代理保活思路），间隔 1.5 秒
        for (i, rt) in runtimes.enumerated() {
            if i == 0 { rt.ensureConnected() } else {
                Task { try? await Task.sleep(nanoseconds: UInt64(i) * 1_500_000_000)
                       rt.ensureConnected() }
            }
        }
    }
    func save() {
        let accounts = runtimes.map { $0.account }
        if let data = try? JSONEncoder().encode(accounts) {
            Keychain.save("accounts", data)
        }
    }
    func add(_ account: Account) {
        let rt = AccountRuntime(account: account, log: { [weak self] s in
            Task { @MainActor in self?.log(s) }
        })
        runtimes.append(rt)
        if groupIds.count < 2 { groupIds.append(rt.id) }
        save()
        rt.ensureConnected()
    }
    func remove(_ rt: AccountRuntime) {
        rt.disconnect()
        runtimes.removeAll { $0.id == rt.id }
        groupIds.removeAll { $0 == rt.id }
        save()
    }
}
