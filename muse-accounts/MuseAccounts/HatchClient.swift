import Foundation

typealias LogFn = (String) -> Void

// URLSession 复用：每次连接新建会重做 TLS 握手，重连/预热都慢一截
private var sessionCache: [String: URLSession] = [:]
private let sessionCacheLock = NSLock()
func makeSession(proxy: ProxyConfig) -> URLSession {
    let cacheKey = "\(proxy.type)|\(proxy.host)|\(proxy.port)"
    sessionCacheLock.lock()
    if let cached = sessionCache[cacheKey] { sessionCacheLock.unlock(); return cached }
    sessionCacheLock.unlock()
    let cfg = URLSessionConfiguration.ephemeral
    cfg.httpMaximumConnectionsPerHost = 6
    cfg.timeoutIntervalForResource = 60
    cfg.httpCookieStorage = nil
    cfg.httpShouldSetCookies = false
    cfg.timeoutIntervalForRequest = 30
    if proxy.type != "none", !proxy.host.isEmpty, proxy.port > 0 {
        // CFNetwork 代理字典键（常量在 iOS 不可用，用键名字符串）
        var dict: [String: Any] = [:]
        if proxy.type == "http" {
            dict["HTTPEnable"] = 1
            dict["HTTPProxy"] = proxy.host
            dict["HTTPPort"] = proxy.port
            dict["HTTPSEnable"] = 1
            dict["HTTPSProxy"] = proxy.host
            dict["HTTPSPort"] = proxy.port
        } else if proxy.type == "socks5" {
            dict["SOCKSEnable"] = 1
            dict["SOCKSProxy"] = proxy.host
            dict["SOCKSPort"] = proxy.port
        }
        cfg.connectionProxyDictionary = dict
    }
    let session = URLSession(configuration: cfg)
    sessionCacheLock.lock(); sessionCache[cacheKey] = session; sessionCacheLock.unlock()
    return session
}

// HTTPS 控制面：登录链 + auth/check + session + hatch/token（docs/protocol-login.md）
final class HatchHTTP {
    var cookies: [String: String]
    let proxy: ProxyConfig
    let log: LogFn
    private var csrf = ""
    private var waterfall = UUID().uuidString
    private lazy var session = makeSession(proxy: proxy)

    init(cookies: [String: String], proxy: ProxyConfig, log: @escaping LogFn) {
        self.cookies = cookies; self.proxy = proxy; self.log = log
    }

    private func mergeCookies(_ resp: HTTPURLResponse, url: URL) {
        var headers: [String: String] = [:]
        for (k, v) in resp.allHeaderFields {
            if let ks = k as? String, let vs = v as? String { headers[ks] = vs }
        }
        for c in HTTPCookie.cookies(withResponseHeaderFields: headers, for: url) {
            if c.value.isEmpty { cookies.removeValue(forKey: c.name) } else { cookies[c.name] = c.value }
        }
    }

    @discardableResult
    func request(_ method: String, _ urlStr: String, body: [String: Any]? = nil,
                 extraHeaders: [String: String] = [:]) async throws -> (Int, [String: Any], Data) {
        let url = URL(string: urlStr)!
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        req.setValue("https://muse.ai", forHTTPHeaderField: "Origin")
        req.setValue("https://muse.ai/", forHTTPHeaderField: "Referer")
        req.setValue("same-origin", forHTTPHeaderField: "Sec-Fetch-Site")
        req.setValue("cors", forHTTPHeaderField: "Sec-Fetch-Mode")
        req.setValue("empty", forHTTPHeaderField: "Sec-Fetch-Dest")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(waterfall, forHTTPHeaderField: "X-Hatch-Waterfall-Id")
        if !csrf.isEmpty { req.setValue(csrf, forHTTPHeaderField: "X-Hatch-CSRF-Token") }
        if !cookies.isEmpty {
            req.setValue(cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; "),
                         forHTTPHeaderField: "Cookie")
        }
        for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = jsonData(body)
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw err("网络响应异常，换网络重试。")
        }
        mergeCookies(http, url: url)
        let obj = jsonObject(data)
        log("\(method) \(url.path) → \(http.statusCode)")
        return (http.statusCode, obj, data)
    }

    // 登录第一步：restart + send-otp。返回中文状态说明，抛错带中文原因。
    func sendOTP(email: String) async throws -> String {
        waterfall = UUID().uuidString
        _ = try? await request("GET", "https://muse.ai/")
        let (code, obj, _) = try await request("POST", "https://muse.ai/api/auth/native/restart",
                                               body: ["resume": false])
        guard code == 201 || code == 200, let token = obj["csrf_token"] as? String else {
            throw err("第1步 restart 失败（\(code)）\(detail(obj))")
        }
        csrf = token
        let (c2, o2, _) = try await request("POST", "https://muse.ai/api/auth/native/send-otp",
                                            body: ["contact_point": email, "region": "US"])
        guard c2 == 201 || c2 == 200 else { throw err("第2步发验证码失败（\(c2)）\(detail(o2))") }
        let flow = o2["flow"] as? String ?? ""
        if flow == "register" { return "这个邮箱还没注册 Muse 账号，先去官网注册激活再回来登录。验证码已发。" }
        return "验证码已发到邮箱，填进来登录。"
    }

    // 返回：nil=登录成功；非nil=选号候选 [(id, 展示名)]
    func confirmOTP(code: String) async throws -> [(String, String)]? {
        let (c, o, _) = try await request("POST", "https://muse.ai/api/auth/native/confirm-otp", body: [
            "otp_code": code, "remember_device": true,
            "supports_muse_link_transparency": true,
            "security_key_related_origins": false, "return_to": "/"])
        if let t = o["csrf_token"] as? String { csrf = t }
        if (o["registration_state"] as? String) == "account_selection_required" {
            return o.arr("accounts").map { a in
                (a.str("id", "account_id", "abra_user_id", "fbid", "user_id"),
                 a.str("name", "display_name", "email", "contact_point", "username"))
            }
        }
        if (o["registration_state"] as? String) == "completion_required" {
            throw err("这个账号还没完成注册/激活，先去 muse.ai 网页完成再登录。")
        }
        guard c == 200 else { throw err("验证码验证失败（\(c)）\(detail(o))") }
        if (o["redirect_to"] as? String) == "/access" {
            throw err("账号未放行/未激活（跳到 /access），去官方网页看状态，这个号先别折腾。")
        }
        try await saveAccount()
        return nil
    }

    func selectAccount(id: String) async throws {
        let (c, o, _) = try await request("POST", "https://muse.ai/api/auth/native/select-account",
                                          body: ["account_id": id, "remember_device": true,
                                                 "security_key_related_origins": false])
        guard c == 200 else { throw err("选号失败（\(c)）\(detail(o))") }
        try await saveAccount()
    }

    private func saveAccount() async throws {
        _ = try? await request("POST", "https://muse.ai/api/auth/save-account", body: [:])
        guard cookies["hatch_sess"] != nil else {
            throw err("登录没拿到 hatch_sess 会话 cookie，换网络重试一次。")
        }
    }

    // 登录后：auth/check → session → hatch/token，返回 (vmId, authToken, notary)
    func connectInfo() async throws -> (String, String, String) {
        var accessToken = ""
        let (c1, o1, _) = try await request("POST", "https://muse.ai/api/auth/check", body: [:])
        if c1 == 401 { throw err("登录失效了，重新输邮箱验证码登录。") }
        if c1 == 403 {
            let reason = o1["reason"] as? String ?? ""
            if reason == "activation" { throw err("账号未放行/未激活，去官方网页完成激活。") }
            log("auth/check 403 \(detail(o1))，继续试 session")
        }
        accessToken = o1["access_token"] as? String ?? ""
        let (c2, o2, _) = try await request("GET", "https://muse.ai/api/session?vm_state=live")
        guard c2 == 200 else { throw err("拿 VM 失败（\(c2)）\(detail(o2))") }
        var vmId = o2["vm_id"] as? String ?? ""
        if vmId.isEmpty {
            for v in o2.arr("vms") where (v["is_preferred"] as? Bool) == true {
                vmId = v.str("vm_id", "id"); break
            }
            if vmId.isEmpty, let first = o2.arr("vms").first { vmId = first.str("vm_id", "id") }
        }
        if (o2["status"] as? String) == "none" || vmId.isEmpty {
            throw err("账号没有分配 VM（可能未放行），去官方网页确认状态。")
        }
        var headers: [String: String] = [:]
        if !accessToken.isEmpty { headers["Authorization"] = "Bearer \(accessToken)" }
        var lastErr = ""
        for attempt in 0..<3 {
            let (c3, o3, _) = try await request("POST", "https://muse.ai/api/hatch/token",
                body: ["vmAddress": "wss://\(vmId).metaaivm.com/", "vmName": vmId],
                extraHeaders: headers)
            if c3 == 200, let token = o3["token"] as? String {
                var notary = o3["notary_token"] as? String ?? ""
                if notary.isEmpty {
                    let (_, o4, _) = try await request("POST", "https://muse.ai/api/hatch/noise-notary-token",
                                                       body: ["vmName": vmId], extraHeaders: headers)
                    notary = o4["notaryToken"] as? String ?? o4["notary_token"] as? String ?? ""
                }
                return (vmId, token, notary)
            }
            lastErr = "取令牌失败（\(c3)）\(detail(o3))"
            if attempt < 2 { try await Task.sleep(nanoseconds: 1_500_000_000) }
        }
        throw err(lastErr)
    }

    func wake(vmId: String) async {
        _ = try? await request("POST", "https://muse.ai/api/hatch/vm/wake",
                               body: ["vm_id": vmId, "retry_count": 0,
                                      "connect_attempt_id": UUID().uuidString])
        log("已发 vm/wake 唤醒")
    }

    private func detail(_ o: [String: Any]) -> String {
        let d = o.str("detail", "title", "error", "type")
        return d.isEmpty ? "" : "：\(d)"
    }
    private func err(_ s: String) -> NSError {
        NSError(domain: "Muse", code: 1, userInfo: [NSLocalizedDescriptionKey: s])
    }
}

// Noise 隧道连接：一条账号一条连接
final class HatchConnection {
    let log: LogFn
    private let proxy: ProxyConfig
    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var handshake: NoiseHandshake?
    private var sendCipher: CipherState?
    private var recvCipher: CipherState?
    private var nextStream: Int64 = 1
    private let lock = NSLock()
    private var pending: [Int64: (status: Int, body: Data, cont: CheckedContinuation<RPCResponse, Error>)] = [:]
    private var chunkHandlers: [Int64: (Data) -> Void] = [:]
    private var firstResponse: [Int64: CheckedContinuation<Int, Error>] = [:]
    private var assemblies: [Int64: (total: Int, parts: [Int: Data])] = [:]
    private var sendTail: Task<Void, Never>?   // 发送串行队列：加密 nonce 必须与上网顺序一致
    private(set) var connected = false
    private(set) var lastReceiveAt = Date()
    var onDisconnect: (() -> Void)?

    init(proxy: ProxyConfig, log: @escaping LogFn) { self.proxy = proxy; self.log = log }

    func connect(vmId: String, authToken: String, notary: String) async throws {
        var comps = URLComponents(string: "wss://hatch.metaaivm.com/v1/noise")!
        comps.queryItems = [
            URLQueryItem(name: "vm_id", value: vmId),
            URLQueryItem(name: "auth_token", value: authToken),
            URLQueryItem(name: "app_id", value: "hatch-web"),
            URLQueryItem(name: "app_version", value: "2"),
            URLQueryItem(name: "request_id", value: UUID().uuidString),
        ]
        if !notary.isEmpty { comps.queryItems?.append(URLQueryItem(name: "notary_token", value: notary)) }
        let s = makeSession(proxy: proxy); session = s
        let t = s.webSocketTask(with: comps.url!); task = t
        t.resume()
        let hs = NoiseHandshake(); handshake = hs
        try await t.send(.data(hs.writeMessage1()))
        // 握手超时：半死连接上 receive 会无限挂，连接状态永远「连接中」
        let msg2: Data
        do {
            msg2 = try await withThrowingTaskGroup(of: Data.self) { group in
                group.addTask { try await self.receiveData(t) }
                group.addTask {
                    try await Task.sleep(nanoseconds: 15_000_000_000)
                    throw NSError(domain: "Muse", code: 6,
                                  userInfo: [NSLocalizedDescriptionKey: "握手超时，自动重连"])
                }
                let first = try await group.next() ?? Data()
                group.cancelAll()
                return first
            }
        } catch {
            t.cancel(with: .abnormalClosure, reason: nil)
            throw error
        }
        guard hs.readMessage2(msg2) else {
            throw NSError(domain: "Muse", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Noise 握手第2步失败，令牌可能过期，点重连。"])
        }
        try await t.send(.data(hs.writeMessage3()))
        sendCipher = hs.sendCipher; recvCipher = hs.recvCipher
        connected = true
        lastReceiveAt = Date()
        log("Noise 握手完成，隧道已通")
        Task { await self.receiveLoop(t) }
    }

    private func receiveData(_ t: URLSessionWebSocketTask) async throws -> Data {
        let msg = try await t.receive()
        switch msg {
        case .data(let d): return d
        case .string(let s): return Data(s.utf8)
        @unknown default: return Data()
        }
    }

    private func receiveLoop(_ t: URLSessionWebSocketTask) async {
        while connected, task === t {
            do {
                let msg = try await t.receive()
                lastReceiveAt = Date()
                guard case .data(let data) = msg else { continue } // 文本帧不是 Noise 帧，忽略防 nonce 错位
                guard let plain = recvCipher?.decrypt(ad: Data(), ciphertext: data) else {
                    // nonce 已错位，后续帧也解不开：立即断开走自动重连，别假活
                    let e = NSError(domain: "Muse", code: 5,
                                    userInfo: [NSLocalizedDescriptionKey: "收到帧解密失败，自动重连"])
                    connected = false
                    log("收到帧解密失败，自动重连")
                    failAll(e)
                    onDisconnect?()
                    break
                }
                handleTransportFrame(plain)
            } catch {
                // 旧连接的收尾不能误杀已经换上的新连接
                if connected, task === t {
                    connected = false
                    log("连接断开：\(error.localizedDescription)")
                    failAll(error)
                    onDisconnect?()
                }
                break
            }
        }
    }

    private func handleTransportFrame(_ plain: Data) {
        let f = Proto.parse(plain)
        let chunkId = Int64(bitPattern: f.first(where: { $0.num == 1 })?.varint ?? 0)
        let idx = Int(f.first(where: { $0.num == 2 })?.varint ?? 0)
        let total = max(1, Int(f.first(where: { $0.num == 3 })?.varint ?? 1))
        let payload = f.first(where: { $0.num == 4 })?.bytes ?? Data()
        lock.lock()
        var asm = assemblies[chunkId] ?? (total, [:])
        asm.parts[idx] = payload
        assemblies[chunkId] = asm
        let complete = asm.parts.count >= total
        if complete { assemblies.removeValue(forKey: chunkId) }
        lock.unlock()
        guard complete else { return }
        var joined = Data()
        for i in 0..<total { joined += asm.parts[i] ?? Data() }
        guard let event = decodeServiceResponse(joined) else { return }
        switch event {
        case .response(let sid, let status, let body, let end):
            lock.lock()
            if let cont = firstResponse.removeValue(forKey: sid) {
                let handler = chunkHandlers[sid]
                lock.unlock(); cont.resume(returning: status)
                if !body.isEmpty { handler?(body) }
            } else if var p = pending[sid] {
                p.status = status; p.body += body
                if end { pending.removeValue(forKey: sid); lock.unlock()
                    p.cont.resume(returning: RPCResponse(status: p.status, body: p.body, endBody: true))
                } else { pending[sid] = p; lock.unlock() }
            } else { lock.unlock() }
            _ = end
        case .bodyChunk(let sid, let data, let end):
            lock.lock()
            let handler = chunkHandlers[sid]
            var p = pending[sid]
            if p != nil {
                p!.body += data
                if end { pending.removeValue(forKey: sid) } else { pending[sid] = p }
            }
            lock.unlock()
            handler?(data)
            if end, let p { p.cont.resume(returning: RPCResponse(status: p.status, body: p.body, endBody: true)) }
        case .reset(let sid, let reason):
            lock.lock()
            let p = pending.removeValue(forKey: sid)
            let first = firstResponse.removeValue(forKey: sid)
            chunkHandlers.removeValue(forKey: sid)
            lock.unlock()
            let e = NSError(domain: "Muse", code: 3,
                            userInfo: [NSLocalizedDescriptionKey: "服务端断流 \(reason)"])
            p?.cont.resume(throwing: e); first?.resume(throwing: e)
        }
    }

    private func failAll(_ error: Error) {
        lock.lock()
        let ps = pending; pending = [:]
        let fs = firstResponse; firstResponse = [:]
        chunkHandlers = [:]
        lock.unlock()
        for (_, p) in ps { p.cont.resume(throwing: error) }
        for (_, f) in fs { f.resume(throwing: error) }
    }

    private func sendFrame(_ frame: Data, service: Int) async throws {
        guard let task, let sendCipher else {
            throw NSError(domain: "Muse", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "还没连上，先点连接。"])
        }
        // 加密与发送必须串行：并发请求若加密顺序与上网顺序不一致，
        // 服务端按 nonce 顺序解密会失败并断开（连上几秒就断的主因）。
        // 所有帧排进同一条队列，前一帧发完才加密发送下一帧。
        let chunks = Frame.transportFrames(Frame.serviceRequest(service: service, frame: frame))
        lock.lock()
        let prev = sendTail
        let work = Task { () throws -> Void in
            await prev?.value
            for chunk in chunks {
                let ct = sendCipher.encrypt(ad: Data(), plaintext: chunk)
                try await task.send(.data(ct))
            }
        }
        sendTail = Task { _ = try? await work.value }
        lock.unlock()
        try await work.value
    }

    // 普通请求：等完整响应。必须有超时：服务端不回的请求会永久挂住，
    // 占着发送队列后面的心跳/历史/图片全堵死，看起来像连接死了。
    func call(verb: String, path: String, body: [String: Any]? = nil,
              service: Int = 0, timeout: Double = 30) async throws -> RPCResponse {
        lock.lock(); let sid = nextStream; nextStream += 1; lock.unlock()
        let frame = Frame.request(streamId: sid, verb: verb, path: path,
                                  body: body.map(jsonData) ?? Data())
        return try await withCheckedThrowingContinuation { cont in
            lock.lock()
            pending[sid] = (0, Data(), cont)
            lock.unlock()
            Task {
                do { try await self.sendFrame(frame, service: service) }
                catch {
                    self.lock.lock(); let p = self.pending.removeValue(forKey: sid); self.lock.unlock()
                    p?.cont.resume(throwing: error)
                }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                self.lock.lock(); let p = self.pending.removeValue(forKey: sid); self.lock.unlock()
                p?.cont.resume(throwing: NSError(
                    domain: "Muse", code: 7,
                    userInfo: [NSLocalizedDescriptionKey: "请求超时 \(path)"]))
            }
        }
    }

    // 流式订阅：返回首帧 status，后续 body chunk 走 onChunk
    func subscribe(path: String, body: [String: Any],
                   onChunk: @escaping (Data) -> Void) async throws -> Int {
        lock.lock(); let sid = nextStream; nextStream += 1
        chunkHandlers[sid] = onChunk
        lock.unlock()
        let frame = Frame.request(streamId: sid, verb: "POST", path: path, body: jsonData(body))
        return try await withCheckedThrowingContinuation { cont in
            lock.lock(); firstResponse[sid] = cont; lock.unlock()
            Task {
                do { try await self.sendFrame(frame, service: 0) }
                catch {
                    self.lock.lock(); let f = self.firstResponse.removeValue(forKey: sid); self.lock.unlock()
                    f?.resume(throwing: error)
                }
            }
            // 订阅流可能先来 body chunk、首帧迟迟不来：等满 12 秒连接还活着
            // 就当订阅已就绪，别让 connectOnce/waitReady 永久挂住。
            Task {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                self.lock.lock(); let f = self.firstResponse.removeValue(forKey: sid); self.lock.unlock()
                if let f {
                    if self.connected { f.resume(returning: 200) }
                    else {
                        f.resume(throwing: NSError(
                            domain: "Muse", code: 8,
                            userInfo: [NSLocalizedDescriptionKey: "订阅超时，自动重连"]))
                    }
                }
            }
        }
    }

    // WebSocket 协议层 ping：不占 Noise 发送队列、不依赖未知 RPC 路径。
    // 旧版拿 POST /api/ping 当心跳，该路径未钉死，不回就会误判假死断连。
    func wsPing() async -> Bool {
        guard connected, let task else { return false }
        return await withCheckedContinuation { cont in
            var resumed = false
            let lock = NSLock()
            func once(_ v: Bool) {
                lock.lock(); defer { lock.unlock() }
                if !resumed { resumed = true; cont.resume(returning: v) }
            }
            task.sendPing { error in once(error == nil) }
            Task {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                once(false)
            }
        }
    }

    func disconnect() {
        connected = false
        let t = task; task = nil
        t?.cancel(with: .normalClosure, reason: nil)
        lock.lock()
        assemblies = [:]
        sendTail = nil
        lock.unlock()
        failAll(NSError(domain: "Muse", code: 9,
                        userInfo: [NSLocalizedDescriptionKey: "连接已断开，自动重连"]))
    }
}
