import SwiftUI
import PhotosUI
import AVKit
import UniformTypeIdentifiers

// 叠号群聊 · 真原生 SwiftUI（微信原生态长相）
// 接口：群服务器 /api/me /api/members /api/sync /api/messages /api/upload，鉴权头 X-Token

struct Member: Identifiable, Decodable {
    var id: String { name }
    let name: String
    let is_owner: Bool
    let online: Bool
    let last_active: Double?
    let tokens: Int?          // 剩余词元，成员上报后才有
    let tokens_used: Int?     // 已用（对标 Muse APP 进度条）
    let tokens_total: Int?    // 总量
    let tokens_percent: Double? // 已用百分比 0-100
    let tokens_label: String? // 成员给的词元说明（可选）
    let avatar_url: String?   // 真头像地址，成员上传后才有
    let tokens_updated_at: Double?

    // 进度 0-1：优先百分比，其次已用/总量；都没上报为 nil（不造假）
    var tokenProgress: Double? {
        if let tokens_percent { return min(1, max(0, tokens_percent / 100)) }
        if let tokens_used, let tokens_total, tokens_total > 0 {
            return min(1, max(0, Double(tokens_used) / Double(tokens_total)))
        }
        return nil
    }
    static func wan(_ n: Int) -> String {
        n >= 10000 ? String(format: "%.1f万", Double(n) / 10000) : "\(n)"
    }
    var tokenText: String {
        if let tokens_used, let tokens_total, tokens_total > 0 {
            let pct = tokenProgress.map { Int(($0 * 100).rounded()) } ?? 0
            return "词元 已用 \(Self.wan(tokens_used))/\(Self.wan(tokens_total)) · \(pct)%"
        }
        if let p = tokenProgress {
            return "词元 已用 \(Int((p * 100).rounded()))%"
        }
        if let tokens_label, !tokens_label.isEmpty { return tokens_label }
        guard let tokens else { return "词元：未同步" }
        return "词元：剩余 \(Self.wan(tokens))"
    }
}

struct Message: Identifiable, Decodable, Equatable {
    let id: Int
    let conv: String
    let sender: String
    let text: String
    let image_url: String?
    let video_url: String?
    let msg_id: String
    let mentions: [String]
    let created_at: Double
}

struct MeResp: Decodable { let ok: Bool; let name: String?; let is_owner: Bool?; let error: String? }
struct MembersResp: Decodable { let ok: Bool; let members: [Member]? }
struct SyncResp: Decodable { let ok: Bool; let messages: [Message]?; let last_id: Int? }
struct SendResp: Decodable { let ok: Bool; let message: Message?; let error: String? }
struct UploadResp: Decodable { let ok: Bool; let url: String?; let error: String? }
struct AvatarResp: Decodable { let ok: Bool; let avatar_url: String?; let error: String? }

struct TaskAssignment: Identifiable, Decodable {
    var id: String { assignee }
    let assignee: String
    let status: String          // pending/claimed/done/tested/test_failed
    let result: String
    let tester: String?
    let test_result: String
    var statusText: String {
        switch status {
        case "pending": return "待领取"
        case "claimed": return "进行中"
        case "done": return "已完成·待测试"
        case "tested": return "测试通过"
        case "test_failed": return "测试未通过"
        default: return status
        }
    }
    var statusColor: Color {
        switch status {
        case "tested": return wxBtn
        case "done": return .orange
        case "claimed": return .blue
        case "test_failed": return .red
        default: return Color.gray
        }
    }
}

struct GroupTask: Identifiable, Decodable {
    let id: Int
    let title: String
    let detail: String
    let creator: String
    let cancelled: Bool
    let created_at: Double
    let assignments: [TaskAssignment]
    var doneCount: Int { assignments.filter { $0.status == "done" || $0.status == "tested" }.count }
    var overallText: String {
        if cancelled { return "已取消" }
        if assignments.allSatisfy({ $0.status == "tested" }) { return "全部测试通过" }
        if assignments.contains(where: { $0.status == "done" }) { return "待测试" }
        if assignments.contains(where: { $0.status == "claimed" }) { return "进行中" }
        return "待领取"
    }
}
struct TasksResp: Decodable { let ok: Bool; let tasks: [GroupTask]?; let error: String? }
struct TaskResp: Decodable { let ok: Bool; let task: GroupTask?; let error: String? }

// 内置素材包（scripts/make_assets.py 打包时生成）：16 壁纸 / 48 表情 / 24 预设头像
let wallpaperNames = (1...16).map { String(format: "wallpaper-%02d", $0) }
let stickerNames = (1...48).map { String(format: "sticker-%02d", $0) }
let avatarPresetNames = (1...24).map { String(format: "avatar-%02d", $0) }

final class BundledImageCache {
    static let shared = BundledImageCache()
    private var cache: [String: UIImage] = [:]
    func image(_ name: String) -> UIImage? {
        if let hit = cache[name] { return hit }
        let dirs: [String?] = [nil, "Resources", "Resources/Wallpapers",
                               "Resources/Stickers", "Resources/Avatars",
                               "Resources/Illustrations", "Wallpapers",
                               "Stickers", "Avatars", "Illustrations"]
        for dir in dirs {
            if let path = Bundle.main.path(forResource: name, ofType: "jpg",
                                           inDirectory: dir),
               let img = UIImage(contentsOfFile: path) {
                cache[name] = img
                return img
            }
        }
        return nil
    }
}

struct BundledImage: View {
    let name: String
    var body: some View {
        if let img = BundledImageCache.shared.image(name) {
            Image(uiImage: img).resizable().scaledToFill()
        } else {
            Color.gray.opacity(0.2)
        }
    }
}

// 固定高度横幅图：容器定高 + 裁剪，图片再大也只占这一格，不挡字不压列表
struct BannerImage: View {
    let name: String
    var height: CGFloat = 120
    var corner: CGFloat = 0
    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay { BundledImage(name: name) }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: corner))
            .allowsHitTesting(false)
    }
}

@MainActor
final class Store: ObservableObject {
    @AppStorage("server") var server = "https://relay-aws.xiaomu.cyou/group"
    @AppStorage("token") var token = ""
    @Published var me = ""
    @Published var isOwner = false
    @Published var members: [Member] = []
    @Published var tasks: [GroupTask] = []
    @Published var messages: [Message] = []
    @Published var lastId = 0
    @Published var error = ""
    @Published var loggedIn = false
    private var timer: Timer?
    private var streamTask: Task<Void, Never>?

    var base: String { server.hasSuffix("/") ? String(server.dropLast()) : server }

    private func req(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> Data {
        var r = URLRequest(url: URL(string: base + path)!)
        r.httpMethod = method
        r.setValue(token, forHTTPHeaderField: "X-Token")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, _) = try await URLSession.shared.data(for: r)
        return data
    }

    func login() async {
        error = ""
        do {
            let me = try JSONDecoder().decode(MeResp.self, from: try await req("/api/me"))
            guard me.ok, let name = me.name else { error = me.error ?? "令牌不对"; return }
            self.me = name; isOwner = me.is_owner ?? false; loggedIn = true
            await refreshAll()
            startStream()   // 秒回长连接为主
            startPolling()  // 轮询兜底
        } catch { self.error = "连不上服务器，检查地址和网络" }
    }

    func logout() {
        timer?.invalidate()
        streamTask?.cancel(); streamTask = nil
        loggedIn = false; messages = []; lastId = 0
    }

    // SSE 长连接：新消息服务器立刻推过来，断线自动重连（带最后 id 补发）
    func startStream() {
        streamTask?.cancel()
        streamTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.loggedIn else { return }
                do {
                    var r = URLRequest(url: URL(string: self.base
                        + "/api/stream?since=\(self.lastId)")!)
                    r.setValue(self.token, forHTTPHeaderField: "X-Token")
                    r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    r.timeoutInterval = 3600
                    let (bytes, resp) = try await URLSession.shared.bytes(for: r)
                    guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                        throw URLError(.badServerResponse)
                    }
                    for try await line in bytes.lines {
                        if Task.isCancelled { return }
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5)
                            .trimmingCharacters(in: .whitespaces)
                        guard let data = payload.data(using: .utf8),
                              let m = try? JSONDecoder().decode(Message.self,
                                                                 from: data)
                        else { continue }  // ready 事件等非消息 payload 跳过
                        self.ingest(m)
                    }
                } catch {
                    if Task.isCancelled { return }
                }
                // 断线等 2 秒重连；期间消息靠重连补发 + 轮询兜底
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func ingest(_ m: Message) {
        messages.removeAll { $0.id < 0 && $0.msg_id == m.msg_id }
        if !messages.contains(where: { $0.id == m.id }) {
            messages.append(m)
            messages.sort { $0.id < $1.id }
        }
        lastId = max(lastId, m.id)
    }

    func refreshMembers() async {
        if let d = try? await req("/api/members"),
           let r = try? JSONDecoder().decode(MembersResp.self, from: d) {
            members = r.members ?? []
        }
    }

    func refreshAll() async {
        await refreshMembers()
        await sync()
        await refreshTasks()
    }

    func refreshTasks() async {
        if let d = try? await req("/api/tasks"),
           let r = try? JSONDecoder().decode(TasksResp.self, from: d) {
            tasks = r.tasks ?? []
        }
    }

    @discardableResult
    func taskAction(_ path: String, body: [String: Any]) async -> String? {
        guard let d = try? await req(path, method: "POST", body: body),
              let r = try? JSONDecoder().decode(TaskResp.self, from: d) else {
            return "连不上服务器"
        }
        await refreshTasks()
        await sync()
        return r.ok ? nil : (r.error ?? "操作失败")
    }

    func createTask(title: String, detail: String, assignees: [String]) async -> String? {
        await taskAction("/api/tasks",
                         body: ["title": title, "detail": detail,
                                "assignees": assignees])
    }

    func avatarURL(for name: String) -> URL? {
        guard let path = members.first(where: { $0.name == name })?.avatar_url,
              !path.isEmpty else { return nil }
        return imageURL(path)
    }

    func sync() async {
        guard let d = try? await req("/api/sync?since=\(lastId)"),
              let r = try? JSONDecoder().decode(SyncResp.self, from: d),
              let msgs = r.messages else { return }
        let known = Set(messages.map(\.id))
        let fresh = msgs.filter { !known.contains($0.id) }
        let freshMids = Set(fresh.map(\.msg_id))
        messages.removeAll { $0.id < 0 && freshMids.contains($0.msg_id) }
        messages += fresh
        messages.sort { $0.id < $1.id }
        if let l = r.last_id { lastId = max(lastId, l) }
    }

    // 轮询兜底：消息主要靠长连接推，这里每 10 秒对一次账，
    // 顺带刷新头像/词元/在线/任务。长连接断了也能在 10 秒内补上。
    func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                await self.sync()
                await self.refreshMembers()
                await self.refreshTasks()
            }
        }
    }

    func send(conv: String, text: String, imageURL: String? = nil,
              videoURL: String? = nil) async {
        let mentions = members.map(\.name).filter { text.contains("@\($0)") }
        let mid = UUID().uuidString
        var body: [String: Any] = ["conv": conv, "text": text,
                                   "msg_id": mid, "mentions": mentions]
        if let imageURL { body["image_url"] = imageURL }
        if let videoURL { body["video_url"] = videoURL }
        // 秒回体感：先本地上屏（负 id 待确认），服务器回执/长连接推回时按 msg_id 替换去重
        let pending = Message(id: -Int(Date().timeIntervalSince1970 * 1000) % 2_000_000_000,
                              conv: conv, sender: me, text: text,
                              image_url: imageURL, video_url: videoURL,
                              msg_id: mid, mentions: mentions,
                              created_at: Date().timeIntervalSince1970)
        messages.append(pending)
        if let d = try? await req("/api/messages", method: "POST", body: body),
           let r = try? JSONDecoder().decode(SendResp.self, from: d), let m = r.message {
            ingest(m)
        } else {
            await sync() // 发送回执丢了靠同步对账，pending 会被真消息替换
        }
    }

    func upload(_ data: Data, filename: String = "image.jpg") async -> String? {
        let body: [String: Any] = ["filename": filename, "data": data.base64EncodedString()]
        guard let d = try? await req("/api/upload", method: "POST", body: body),
              let r = try? JSONDecoder().decode(UploadResp.self, from: d) else { return nil }
        return r.url
    }

    func uploadAvatar(_ data: Data) async {
        let body: [String: Any] = ["filename": "avatar.jpg",
                                   "data": data.base64EncodedString()]
        if let d = try? await req("/api/avatar", method: "POST", body: body),
           let r = try? JSONDecoder().decode(AvatarResp.self, from: d), r.ok {
            await refreshMembers()
        }
    }

    func sendSticker(conv: String, name: String) async {
        guard let img = BundledImageCache.shared.image(name),
              let data = img.jpegData(compressionQuality: 0.9),
              let url = await upload(data) else { return }
        await send(conv: conv, text: "", imageURL: url)
    }

    func imageURL(_ path: String) -> URL? {
        path.hasPrefix("http") ? URL(string: path) : URL(string: base + path)
    }
}

// 原生 SwiftUI 单白底：页面背景一律白色，不加渐变、不乱改；
// 液态玻璃只保留系统 TabView 自带材质（原生态）。
let wxGray = Color(white: 0.96) // 中性浅灰，只给输入框/芯片/对方气泡衬底
let wxGreen = Color(red: 0.584, green: 0.925, blue: 0.412)
let wxBtn = Color(red: 0.027, green: 0.757, blue: 0.376)
// Tab 不挡内容：各页滚动内容底部留白够悬浮液态玻璃 Tab 的高度+间距，
// 最后一项能完整滚到 Tab 上方露出，不被胶囊盖住（空间细节图同此留白）。
let tabClearance: CGFloat = 96

// 大按键整块可点：热区 = 整块（含内边距/背景/空白），不只中间文字或图标。
// 所有大按钮、列表行、卡片按钮统一套 wholeTap()，最小热区 44pt。
extension View {
    func wholeTap(minHeight: CGFloat = 44) -> some View {
        self.frame(minHeight: minHeight)
            .contentShape(Rectangle())
    }
}

// 全部融合：单白底延伸到状态栏/导航栏/Tab栏底下（ignoresSafeArea 全边），
// 导航栏底隐藏、滚动内容底透明，内容可滚到栏底下；
// 状态栏/导航/Tab 与页面同为一块白，无接缝、无色差、无分隔线。
extension View {
    func fusedWhite() -> some View {
        self.background(Color.white.ignoresSafeArea(.all))
            .scrollContentBackground(.hidden)
            .toolbarBackground(.hidden, for: .navigationBar)
    }
}

func avatarColor(_ name: String) -> Color {
    let palette: [Color] = [.teal, .orange, .pink, .blue, .purple, .green, .indigo, .red]
    return palette[abs(name.hashValue) % palette.count]
}

struct Avatar: View {
    let name: String; var size: CGFloat = 44; var url: URL? = nil
    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                            .frame(width: size, height: size).clipped()
                    } else { letter }
                }
            } else { letter }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18))
    }
    var letter: some View {
        RoundedRectangle(cornerRadius: size * 0.18)
            .fill(avatarColor(name))
            .frame(width: size, height: size)
            .overlay(Text(String(name.prefix(1))).font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(.white))
    }
}

struct GroupAvatar: View {
    @EnvironmentObject var store: Store
    var size: CGFloat = 48
    var body: some View {
        let cell = (size - 8) / 3
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: 2), count: 3),
                  spacing: 2) {
            ForEach(Array(store.members.prefix(9))) { m in
                Avatar(name: m.name, size: cell, url: store.avatarURL(for: m.name))
            }
        }
        .padding(3)
        .frame(width: size, height: size)
        .background(Color.gray.opacity(0.15),
                    in: RoundedRectangle(cornerRadius: size * 0.18))
    }
}

struct ContentView: View {
    @StateObject var store = Store()
    var body: some View {
        Group {
            if store.loggedIn { MainTabs().environmentObject(store) }
            else { LoginView().environmentObject(store) }
        }
        .background(Color.white.ignoresSafeArea(.all))
        .task { if !store.token.isEmpty { await store.login() } }
    }
}

struct LoginView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                BannerImage(name: "login-hero", height: 190, corner: 18)
                    .padding(.top, 24)
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 44)).foregroundStyle(wxBtn)
                Text("叠号群聊").font(.title.bold()).foregroundStyle(Color.black)
                Text("填服务器地址和你的令牌就能进群。\n主人填主人令牌，成员填自己的成员令牌。")
                    .font(.subheadline).foregroundStyle(Color.gray)
                    .multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 6) {
                    Text("服务器地址").font(.footnote).foregroundStyle(Color.gray)
                    TextField("https://…", text: $store.server)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(12)
                        .background(wxGray, in: RoundedRectangle(cornerRadius: 8))
                    Text("令牌").font(.footnote).foregroundStyle(Color.gray)
                        .padding(.top, 8)
                    SecureField("粘贴令牌", text: $store.token)
                        .padding(12)
                        .background(wxGray, in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(16)
                .background(.white, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.gray.opacity(0.2)))
                if !store.error.isEmpty {
                    Text(store.error).foregroundStyle(.red).font(.footnote)
                }
                Button { Task { await store.login() } } label: {
                    Text("进入群聊").font(.headline).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(wxBtn, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
        }
        .fusedWhite()
    }
}

struct MainTabs: View {
    @EnvironmentObject var store: Store
    @State var tab = 0
    var body: some View {
        // Tab 栏原生态：系统 TabView（iOS 26 自动液态玻璃），不自绘、不乱改；
        // 背景融合靠页面底色与系统毛玻璃材质一致，贴底且不压小白条由系统保证。
        TabView(selection: $tab) {
            NavigationStack { MessageList() }
                .tabItem { Label("消息", systemImage: "message") }.tag(0)
            NavigationStack {
                ChatView(conv: "group", title: "小木群聊(\(store.members.count))",
                         onBack: { tab = 0 })
            }
            .tabItem { Label("群聊", systemImage: "person.2") }.tag(1)
            NavigationStack { TaskView() }
                .tabItem { Label("任务", systemImage: "checkmark.square") }.tag(2)
            // 账号和我的合并一页：成员/词元/真头像/个人设置同页
            NavigationStack { MeView() }
                .tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(3)
        }
        .tint(wxBtn)
        // 全部融合：TabView 后同样垫延伸全屏的单白底，Tab 栏全透明
        // （外观在 MuseGroupApp），液态玻璃胶囊浮在白内容上，无底条无接缝。
        .background(Color.white.ignoresSafeArea(.all))
    }
}

struct MessageList: View {
    @EnvironmentObject var store: Store
    var convs: [(key: String, title: String, last: Message?)] {
        var list: [(String, String, Message?)] =
            [("group", "小木群聊", store.messages.last { $0.conv == "group" })]
        for m in store.members where m.name != store.me {
            list.append((m.name, m.name, store.messages.last { $0.conv == m.name }))
        }
        return list
    }
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(convs, id: \.key) { c in
                    NavigationLink {
                        ChatView(conv: c.key, title: c.key == "group" ? "小木群聊(\(store.members.count))" : c.title)
                    } label: {
                        HStack(spacing: 12) {
                            if c.key == "group" { GroupAvatar(size: 48) }
                            else { Avatar(name: c.title, size: 48, url: store.avatarURL(for: c.title)) }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.title).font(.body).foregroundStyle(Color.black)
                                Text(c.last.map { "\($0.sender)：\($0.text.isEmpty ? ($0.video_url != nil ? "[视频]" : "[图片]") : $0.text)" } ?? "暂无消息")
                                    .font(.subheadline).foregroundStyle(Color.gray).lineLimit(1)
                            }
                            Spacer()
                            if let t = c.last?.created_at {
                                Text(Date(timeIntervalSince1970: t), format: .dateTime.hour().minute())
                                    .font(.caption).foregroundStyle(Color.gray)
                            }
                        }.padding(.horizontal, 16).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 76)
                }
            }
            .padding(.bottom, tabClearance)
        }
        .fusedWhite()
        .navigationTitle("消息")
    }
}

struct ChatView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let conv: String
    let title: String
    var onBack: (() -> Void)? = nil   // 群聊 Tab 根页传：回主页；推送页不传：系统返回
    func goBack() { if let onBack { onBack() } else { dismiss() } }
    var mentionedNames: [String] {
        store.members.map(\.name).filter { draft.contains("@\($0)") }
    }
    @State var draft = ""
    @State var showMention = false
    @State var showStickers = false
    @State var photo: PhotosPickerItem?
    var msgs: [Message] { store.messages.filter { $0.conv == conv } }
    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if msgs.isEmpty {
                            BundledImage(name: "empty-chat")
                                .frame(width: 240, height: 180)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                                .padding(.top, 40)
                            Text("还没有消息，发第一条吧").foregroundStyle(.secondary)
                                .font(.subheadline)
                        }
                        ForEach(msgs) { m in bubble(m).id(m.id) }
                    }.padding(.horizontal, 12).padding(.top, 14)
                    .padding(.bottom, tabClearance)
                }
                .onChange(of: msgs.count) { _, _ in
                    if let last = msgs.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
                .onChange(of: conv) { _, _ in
                    if let last = msgs.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
                .onAppear { if let last = msgs.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            if showMention && conv == "group" {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(mentionedNames.isEmpty ? "选要 @ 的人（可多选）"
                             : "已 @ \(mentionedNames.count) 人，可继续选")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button { showMention = false } label: {
                            Text("完成").font(.subheadline.bold()).foregroundStyle(wxBtn)
                                .padding(.horizontal, 14).frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }.padding(.horizontal, 12)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(store.members.filter { $0.name != store.me }) { m in
                                let picked = mentionedNames.contains(m.name)
                                Button {
                                    if picked {
                                        draft = draft.replacingOccurrences(
                                            of: "@\(m.name) ", with: "")
                                    } else if draft.hasSuffix("@") {
                                        draft += "\(m.name) "
                                    } else {
                                        draft += "@\(m.name) "
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        if picked {
                                            Image(systemName: "checkmark")
                                                .font(.caption.bold())
                                        }
                                        Text("@\(m.name)")
                                    }
                                    .padding(.horizontal, 14).frame(minHeight: 44)
                                    .background(picked ? wxBtn.opacity(0.15) : wxGray,
                                                in: Capsule())
                                    .foregroundStyle(picked ? wxBtn : Color.black)
                                    .contentShape(Capsule())
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, 12)
                    }
                }.padding(.vertical, 6).background(Color.white)
            }
            if showStickers {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6),
                              spacing: 8) {
                        ForEach(stickerNames, id: \.self) { name in
                            Button {
                                showStickers = false
                                Task { await store.sendSticker(conv: conv, name: name) }
                            } label: {
                                BundledImage(name: name)
                                    .aspectRatio(1, contentMode: .fill)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .contentShape(RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain)
                        }
                    }.padding(12)
                }
                .frame(height: 230)
                .background(Color.white)
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField(conv == "group" ? "发消息，输入 @ 可以选人（可多选）" : "发消息", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(wxGray, in: RoundedRectangle(cornerRadius: 8))
                    .onChange(of: draft) { _, v in
                        if v.hasSuffix("@") { showMention = true }
                    }
                Button { showStickers.toggle() } label: {
                    Image(systemName: "face.smiling").font(.system(size: 28))
                        .foregroundStyle(showStickers ? wxBtn : Color.gray)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if draft.trimmingCharacters(in: .whitespaces).isEmpty {
                    PhotosPicker(selection: $photo, matching: .any(of: [.images, .videos])) {
                        Image(systemName: "plus.circle").font(.system(size: 30)).foregroundStyle(Color.gray)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                } else {
                    Button {
                        let t = draft; draft = ""; showMention = false
                        Task { await store.send(conv: conv, text: t) }
                    } label: {
                        Text("发送").font(.subheadline.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 18).frame(minHeight: 44)
                            .background(wxBtn, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.white)
        }
        .fusedWhite()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                // 返回键只要图标，不要文字；整块 44×44 可点
                Button { goBack() } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
            }
        }
        // 左边缘右滑返回（群聊回主页，私聊回上一页）
        .simultaneousGesture(
            DragGesture(minimumDistance: 15)
                .onEnded { v in
                    if v.startLocation.x < 30 && v.translation.width > 80
                        && abs(v.translation.height) < 80 {
                        goBack()
                    }
                }
        )
                .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    // 相册选图或视频都能发：按类型给后缀，服务器据此分流
                    let isVideo = item.supportedContentTypes.contains {
                        $0.conforms(to: .movie) || $0.conforms(to: .video)
                    }
                    let ext = item.supportedContentTypes.first?
                        .preferredFilenameExtension ?? (isVideo ? "mp4" : "jpg")
                    if let url = await store.upload(
                        data, filename: "media.\(ext)") {
                        if isVideo {
                            await store.send(conv: conv, text: "", videoURL: url)
                        } else {
                            await store.send(conv: conv, text: "", imageURL: url)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder func bubble(_ m: Message) -> some View {
        let mine = m.sender == store.me
        HStack(alignment: .top, spacing: 8) {
            if mine { Spacer(minLength: 48) } else {
                Avatar(name: m.sender, size: 40, url: store.avatarURL(for: m.sender))
            }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                if conv == "group" {
                    Text(m.sender).font(.caption).foregroundStyle(.secondary)
                }
                if let img = m.image_url, let url = store.imageURL(img) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFit()
                        } else {
                            ProgressView().frame(width: 160, height: 120)
                        }
                    }
                    .frame(maxWidth: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                if let vid = m.video_url, let url = store.imageURL(vid) {
                    VideoBubble(url: url)
                }
                if !m.text.isEmpty {
                    Text(m.text)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(mine ? wxGreen : wxGray,
                                    in: RoundedRectangle(cornerRadius: 6))
                }
            }
            if mine {
                Avatar(name: m.sender, size: 40, url: store.avatarURL(for: m.sender))
            } else { Spacer(minLength: 48) }
        }
    }
}

// 视频气泡：点播放键在气泡里播（服务器支持 Range 分段）
struct VideoBubble: View {
    let url: URL
    @State var player: AVPlayer?
    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
            } else {
                Color.black.opacity(0.85)
                    .overlay(Image(systemName: "play.circle.fill")
                        .font(.system(size: 44)).foregroundStyle(.white))
            }
        }
        .frame(width: 240, height: 180)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .onAppear { if player == nil { player = AVPlayer(url: url) } }
        .onDisappear { player?.pause() }
    }
}

struct TaskView: View {
    @EnvironmentObject var store: Store
    @State var filter = 0            // 0全部 1我的 2待测试 3已完成
    @State var showPublish = false
    @State var acting: GroupTask? = nil
    @State var actionKind = ""       // complete / testPass / testFail
    @State var resultText = ""
    @State var errorText = ""

    var shown: [GroupTask] {
        store.tasks.filter { t in
            switch filter {
            case 1: return t.assignments.contains { $0.assignee == store.me }
            case 2: return t.assignments.contains { $0.status == "done" }
            case 3: return !t.assignments.isEmpty
                && t.assignments.allSatisfy { $0.status == "tested" }
            default: return true
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Text("任务").font(.headline)
                Spacer()
                Button { showPublish = true } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 24)).foregroundStyle(wxBtn)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 16).padding(.vertical, 10).background(Color.white)
            Picker("", selection: $filter) {
                Text("全部").tag(0); Text("我的").tag(1)
                Text("待测试").tag(2); Text("已完成").tag(3)
            }
            .pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 8)
            if !errorText.isEmpty {
                Text(errorText).font(.footnote).foregroundStyle(.red)
                    .padding(.bottom, 6)
            }
            ScrollView {
                LazyVStack(spacing: 12) {
                    if shown.isEmpty {
                        Text("还没有任务，点右上角 + 发布")
                            .foregroundStyle(.secondary).padding(.top, 60)
                    }
                    ForEach(shown) { t in card(t) }
                }.padding(.horizontal, 16).padding(.top, 16)
                .padding(.bottom, tabClearance)
            }.background(Color.white)
        }
        .fusedWhite()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .task { await store.refreshTasks() }
        .sheet(isPresented: $showPublish) { PublishTaskView() }
        .sheet(item: $acting) { t in
            VStack(alignment: .leading, spacing: 14) {
                Text(actionKind == "complete" ? "完成回执" : "测试回执")
                    .font(.headline)
                Text("任务 #\(t.id)「\(t.title)」").foregroundStyle(.secondary)
                TextEditor(text: $resultText)
                    .frame(height: 140)
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.gray.opacity(0.3)))
                Text(actionKind == "complete"
                     ? "写清做了什么、结果在哪"
                     : "写清测了什么、结果如何")
                    .font(.caption).foregroundStyle(.secondary)
                Button {
                    let kind = actionKind, text = resultText
                    acting = nil; resultText = ""
                    Task { await submit(task: t, kind: kind, text: text) }
                } label: {
                    Text("提交").font(.headline).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(wxBtn, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
                Spacer()
            }.padding(20)
        }
    }

    func submit(task t: GroupTask, kind: String, text: String) async {
        let err: String?
        switch kind {
        case "complete":
            err = await store.taskAction("/api/tasks/\(t.id)/complete",
                                         body: ["result": text])
        case "testPass":
            err = await store.taskAction("/api/tasks/\(t.id)/test",
                                         body: ["passed": true, "result": text])
        default:
            err = await store.taskAction("/api/tasks/\(t.id)/test",
                                         body: ["passed": false, "result": text])
        }
        errorText = err ?? ""
    }

    @ViewBuilder func card(_ t: GroupTask) -> some View {
        let mine = t.assignments.first { $0.assignee == store.me }
        let canTest = t.assignments.contains {
            $0.status == "done" && (t.creator == store.me || $0.assignee != store.me)
        }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text("#\(t.id) \(t.title)").font(.headline)
                    .foregroundStyle(Color.black)
                Spacer()
                Text(t.overallText).font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(wxBtn.opacity(0.15), in: Capsule())
                    .foregroundStyle(wxBtn)
            }
            if !t.detail.isEmpty {
                Text(t.detail).font(.subheadline).foregroundStyle(Color.gray)
            }
            Text("\(t.creator) 发布 · \(t.doneCount)/\(t.assignments.count) 已完成")
                .font(.caption).foregroundStyle(Color.gray)
            Divider()
            ForEach(t.assignments) { a in
                HStack(alignment: .top, spacing: 10) {
                    Avatar(name: a.assignee, size: 36,
                           url: store.avatarURL(for: a.assignee))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(a.assignee).font(.subheadline)
                                .foregroundStyle(Color.black)
                            Text(a.statusText).font(.caption.bold())
                                .foregroundStyle(a.statusColor)
                        }
                        if !a.result.isEmpty {
                            Text("回执：\(a.result)").font(.caption)
                                .foregroundStyle(Color.gray)
                        }
                        if let tester = a.tester, !a.test_result.isEmpty {
                            Text("\(tester) 测试：\(a.test_result)").font(.caption)
                                .foregroundStyle(Color.gray)
                        }
                    }
                    Spacer()
                }
            }
            if !t.cancelled {
                HStack(spacing: 10) {
                    if let mine, mine.status == "pending" || mine.status == "test_failed" {
                        actionButton("领取") {
                            Task {
                                errorText = await store.taskAction(
                                    "/api/tasks/\(t.id)/claim", body: [:]) ?? ""
                            }
                        }
                    }
                    if let mine, ["claimed", "pending", "test_failed"].contains(mine.status) {
                        actionButton("完成") {
                            actionKind = "complete"; acting = t
                        }
                    }
                    if canTest {
                        actionButton("测试通过") {
                            actionKind = "testPass"; acting = t
                        }
                        actionButton("测试不通过") {
                            actionKind = "testFail"; acting = t
                        }
                    }
                    if t.creator == store.me {
                        Button {
                            Task {
                                errorText = await store.taskAction(
                                    "/api/tasks/\(t.id)/cancel", body: [:]) ?? ""
                            }
                        } label: {
                            Text("取消任务").font(.subheadline).foregroundStyle(.red)
                                .padding(.horizontal, 14).frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14).background(.white, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .stroke(Color.gray.opacity(0.2)))
    }

    func actionButton(_ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(label).font(.subheadline.bold()).foregroundStyle(.white)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(wxBtn, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
    }
}

struct PublishTaskView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var title = ""
    @State var detail = ""
    @State var picked: Set<String> = []
    @State var errorText = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("发布任务").font(.title3.bold())
            TextField("任务标题，如：做一个APP并测试好", text: $title)
                .padding(12).background(wxGray, in: RoundedRectangle(cornerRadius: 8))
            Text("任务说明").font(.footnote).foregroundStyle(.secondary)
            TextEditor(text: $detail).frame(height: 110)
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.gray.opacity(0.3)))
            Text("指派给谁（可多选）").font(.footnote).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(store.members) { m in
                        Button {
                            if picked.contains(m.name) { picked.remove(m.name) }
                            else { picked.insert(m.name) }
                        } label: {
                            HStack(spacing: 12) {
                                Avatar(name: m.name, size: 40,
                                       url: store.avatarURL(for: m.name))
                                Text(m.name).foregroundStyle(Color.black)
                                Text(m.online ? "在线" : "离线")
                                    .font(.caption)
                                    .foregroundStyle(m.online ? wxBtn : Color.gray)
                                Spacer()
                                Image(systemName: picked.contains(m.name)
                                      ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(picked.contains(m.name)
                                                     ? wxBtn : Color.gray)
                            }.padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider().padding(.leading, 52)
                    }
                }
            }
            if !errorText.isEmpty {
                Text(errorText).font(.footnote).foregroundStyle(.red)
            }
            Button {
                Task {
                    if let err = await store.createTask(
                        title: title.trimmingCharacters(in: .whitespaces),
                        detail: detail, assignees: Array(picked)) {
                        errorText = err
                    } else { dismiss() }
                }
            } label: {
                Text("发布并分发").font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(title.trimmingCharacters(in: .whitespaces).isEmpty
                                || picked.isEmpty ? Color.gray : wxBtn,
                                in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty
                      || picked.isEmpty)
        }.padding(20)
    }
}


// 「我的」合并页：个人资料 + 全部成员（真头像/词元/在线，点成员进私聊）
// + 换头像 + 服务器 + 退出登录，原账号页内容全并到这里，Tab 只剩 4 个。
struct MeView: View {
    @EnvironmentObject var store: Store
    @State var photo: PhotosPickerItem?
    var myMember: Member? { store.members.first { $0.name == store.me } }
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                // 资料卡：封面定高在卡内，头像名字在封面下方白底行，不叠压
                VStack(spacing: 0) {
                    BannerImage(name: "me-cover", height: 110)
                    HStack(spacing: 14) {
                        Avatar(name: store.me.isEmpty ? "木" : store.me, size: 56,
                               url: store.avatarURL(for: store.me))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.me).font(.title3.bold())
                                .foregroundStyle(Color.black)
                            Text((store.isOwner ? "主人" : "成员")
                                 + " · " + (myMember?.tokenText ?? "词元：未同步"))
                                .font(.subheadline).foregroundStyle(Color.gray)
                        }
                        Spacer()
                    }
                    .padding(16)
                    if let myMember {
                        tokenBar(myMember)
                            .padding(.horizontal, 16).padding(.bottom, 14)
                    }
                }
                .background(.white)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 12)
                .padding(.top, 12)

                // 全部成员：真头像 + 词元 + 在线状态，点成员进私聊
                VStack(alignment: .leading, spacing: 0) {
                    Text("全部成员（\(store.members.count)）")
                        .font(.headline).foregroundStyle(Color.black)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                    if store.members.isEmpty {
                        Text("还没有成员").foregroundStyle(.secondary)
                            .padding(.horizontal, 16).padding(.bottom, 16)
                    }
                    ForEach(store.members) { m in
                        if m.name == store.me {
                            memberRow(m, tag: "我")
                        } else {
                            NavigationLink {
                                ChatView(conv: m.name, title: m.name)
                            } label: {
                                memberRow(m, tag: nil)
                            }.buttonStyle(.plain)
                        }
                        Divider().padding(.leading, 76)
                    }
                }
                .background(.white)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 12)

                // 换头像
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("换头像").font(.headline)
                        Spacer()
                        PhotosPicker(selection: $photo, matching: .images) {
                            Text("从相册选").font(.subheadline).foregroundStyle(wxBtn)
                                .padding(.horizontal, 12).frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                    }
                    Text("或点一个预设头像").font(.caption).foregroundStyle(.secondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6),
                              spacing: 8) {
                        ForEach(avatarPresetNames, id: \.self) { name in
                            Button {
                                Task {
                                    if let img = BundledImageCache.shared.image(name),
                                       let data = img.jpegData(compressionQuality: 0.9) {
                                        await store.uploadAvatar(data)
                                    }
                                }
                            } label: {
                                BundledImage(name: name)
                                    .aspectRatio(1, contentMode: .fill)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .contentShape(RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(16).background(.white)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 12)

                VStack(alignment: .leading, spacing: 4) {
                    Text("服务器").font(.footnote).foregroundStyle(.secondary)
                    Text(store.server).font(.subheadline)
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16).background(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 12)
                Button(role: .destructive) { store.logout() } label: {
                    Text("退出登录").frame(maxWidth: .infinity).padding(.vertical, 14)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .background(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 16)
            }
            .padding(.bottom, tabClearance)
        }
        .fusedWhite()
        .navigationTitle("我的")
        .task { await store.refreshAll() }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await store.uploadAvatar(data)
                }
            }
        }
    }

    // 词元进度条（对标 Muse APP）：绿<70% 橙<90% 红>=90%，没上报灰空条
    @ViewBuilder func tokenBar(_ m: Member) -> some View {
        let p = m.tokenProgress
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.gray.opacity(0.18))
                if let p {
                    Capsule().fill(p >= 0.9 ? Color.red
                                   : p >= 0.7 ? Color.orange : wxBtn)
                        .frame(width: max(6, geo.size.width * p))
                }
            }
        }
        .frame(height: 6)
    }

    @ViewBuilder func memberRow(_ m: Member, tag: String?) -> some View {
        HStack(spacing: 12) {
            Avatar(name: m.name, size: 48, url: store.avatarURL(for: m.name))
            VStack(alignment: .leading, spacing: 3) {
                Text(m.name + (m.is_owner ? "（主人）" : ""))
                    .foregroundStyle(Color.black)
                Text(m.tokenText).font(.caption).foregroundStyle(Color.gray)
                tokenBar(m).frame(maxWidth: 220)
                Text(m.online ? "在线" : "离线")
                    .font(.subheadline)
                    .foregroundStyle(m.online ? wxBtn : Color.gray)
            }
            Spacer()
            if let tag {
                Text(tag).font(.caption.bold()).foregroundStyle(wxBtn)
            }
            Circle().fill(m.online ? wxBtn : Color.gray.opacity(0.4))
                .frame(width: 10, height: 10)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white)
        .wholeTap()
    }
}
