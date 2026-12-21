import SwiftUI
import PhotosUI

// 叠号群聊 · 真原生 SwiftUI（微信原生态长相）
// 接口：群服务器 /api/me /api/members /api/sync /api/messages /api/upload，鉴权头 X-Token

struct Member: Identifiable, Decodable {
    var id: String { name }
    let name: String
    let is_owner: Bool
    let online: Bool
    let last_active: Double?
    let tokens: Int?          // Muse 词元，成员上报后才有
    let tokens_label: String? // 成员给的词元说明，如「剩余 12万」
    let avatar_url: String?   // 真头像地址，成员上传后才有
    let tokens_updated_at: Double?

    var tokenText: String {
        if let tokens_label, !tokens_label.isEmpty { return tokens_label }
        guard let tokens else { return "词元：未同步" }
        if tokens >= 10000 {
            return String(format: "词元：%.1f万", Double(tokens) / 10000)
        }
        return "词元：\(tokens)"
    }
}

struct Message: Identifiable, Decodable, Equatable {
    let id: Int
    let conv: String
    let sender: String
    let text: String
    let image_url: String?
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
    @AppStorage("wallpaper") var wallpaper = ""   // 聊天背景，空=默认灰底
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
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func ingest(_ m: Message) {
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
        messages += msgs.filter { !known.contains($0.id) }
        messages.sort { $0.id < $1.id }
        if let l = r.last_id { lastId = max(lastId, l) }
    }

    // 轮询兜底：消息主要靠长连接推，这里每 10 秒对一次账，
    // 顺带刷新头像/词元/在线/任务。长连接断了也能在 10 秒内补上。
    func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                await self.sync()
                await self.refreshMembers()
                await self.refreshTasks()
            }
        }
    }

    func send(conv: String, text: String, imageURL: String? = nil) async {
        let mentions = members.map(\.name).filter { text.contains("@\($0)") }
        var body: [String: Any] = ["conv": conv, "text": text,
                                   "msg_id": UUID().uuidString, "mentions": mentions]
        if let imageURL { body["image_url"] = imageURL }
        if let d = try? await req("/api/messages", method: "POST", body: body),
           let r = try? JSONDecoder().decode(SendResp.self, from: d), let m = r.message,
           !messages.contains(where: { $0.id == m.id }) {
            messages.append(m); lastId = max(lastId, m.id)
        }
    }

    func upload(_ data: Data) async -> String? {
        let body: [String: Any] = ["filename": "image.jpg", "data": data.base64EncodedString()]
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

let wxGray = Color(red: 0.929, green: 0.929, blue: 0.929)
let wxGreen = Color(red: 0.584, green: 0.925, blue: 0.412)
let wxBtn = Color(red: 0.027, green: 0.757, blue: 0.376)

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
                if !store.error.isEmpty {
                    Text(store.error).foregroundStyle(.red).font(.footnote)
                }
                Button("进入群聊") { Task { await store.login() } }
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(wxBtn, in: RoundedRectangle(cornerRadius: 10))
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
        }
        .background(wxGray.ignoresSafeArea())
    }
}

struct MainTabs: View {
    @EnvironmentObject var store: Store
    @State var tab = 0
    @State var openConv: String? = nil
    var body: some View {
        ZStack(alignment: .bottom) {
            // 五页常驻不销毁，切页只改透明度：不重建、不重拉头像、不跳滚动位置
            ZStack {
                MessageList(tab: $tab, openConv: $openConv)
                    .opacity(tab == 0 ? 1 : 0)
                    .allowsHitTesting(tab == 0)
                ChatView(conv: openConv ?? "group",
                         title: openConv ?? "小木群聊(\(store.members.count))")
                    .opacity(tab == 1 ? 1 : 0)
                    .allowsHitTesting(tab == 1)
                TaskView()
                    .opacity(tab == 2 ? 1 : 0)
                    .allowsHitTesting(tab == 2)
                AccountView(tab: $tab, openConv: $openConv)
                    .opacity(tab == 3 ? 1 : 0)
                    .allowsHitTesting(tab == 3)
                MeView()
                    .opacity(tab == 4 ? 1 : 0)
                    .allowsHitTesting(tab == 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transaction { $0.animation = nil }
            HStack {
                tabItem(0, "message", "message.fill", "消息")
                tabItem(1, "person.2", "person.2.fill", "群聊")
                // checklist 没有 .fill 版本（旧写法选中时图标空白），
                // 任务用 checkmark.square / .fill，选中未选中都看得清
                tabItem(2, "checkmark.square", "checkmark.square.fill", "任务")
                tabItem(3, "person", "person.fill", "账号")
                tabItem(4, "sun.max", "sun.max.fill", "我的")
            }
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.25), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
            .padding(.horizontal, 16)
            .padding(.bottom, 1)
        }
        .background(wxGray.ignoresSafeArea())
    }
    // 私聊页在 tab=1 打开，但高亮应落在「消息」；群聊才高亮「群聊」
    var highlight: Int { (tab == 1 && openConv != nil) ? 0 : tab }
    func tabItem(_ i: Int, _ icon: String, _ filledIcon: String,
                 _ label: String) -> some View {
        Button { tab = i; if i == 1 { openConv = nil } } label: {
            VStack(spacing: 1) {
                Image(systemName: highlight == i ? filledIcon : icon)
                    .font(.system(size: 20, weight: .semibold))
                Text(label).font(.caption2)
                    .fontWeight(highlight == i ? .semibold : .regular)
            }
            .foregroundStyle(highlight == i ? wxBtn : Color.gray)
            .frame(maxWidth: .infinity).padding(.vertical, 2)
            .background(highlight == i ? Color.white.opacity(0.65) : .clear, in: Capsule())
        }
    }
}

struct MessageList: View {
    @EnvironmentObject var store: Store
    @Binding var tab: Int
    @Binding var openConv: String?
    var convs: [(key: String, title: String, last: Message?)] {
        var list: [(String, String, Message?)] =
            [("group", "小木群聊", store.messages.last { $0.conv == "group" })]
        for m in store.members where m.name != store.me {
            list.append((m.name, m.name, store.messages.last { $0.conv == m.name }))
        }
        return list
    }
    var body: some View {
        VStack(spacing: 0) {
            Text("消息").font(.headline).padding(.vertical, 12)
                .frame(maxWidth: .infinity).background(wxGray)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(convs, id: \.key) { c in
                        Button {
                            openConv = c.key == "group" ? nil : c.key; tab = 1
                        } label: {
                            HStack(spacing: 12) {
                                if c.key == "group" {
                                    GroupAvatar(size: 48)
                                } else {
                                    Avatar(name: c.title, size: 48,
                                           url: store.avatarURL(for: c.title))
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(c.title).font(.body).foregroundStyle(Color.black)
                                    Text(c.last.map { "\($0.sender)：\($0.text.isEmpty ? "[图片]" : $0.text)" } ?? "暂无消息")
                                        .font(.subheadline).foregroundStyle(Color.gray).lineLimit(1)
                                }
                                Spacer()
                                if let t = c.last?.created_at {
                                    Text(Date(timeIntervalSince1970: t), format: .dateTime.hour().minute())
                                        .font(.caption).foregroundStyle(Color.gray)
                                }
                            }.padding(.horizontal, 16).padding(.vertical, 10).background(.white)
                        }
                        Divider().padding(.leading, 76)
                    }
                }
            }.background(wxGray)
        }.padding(.bottom, 52)
    }
}

struct ChatView: View {
    @EnvironmentObject var store: Store
    let conv: String
    let title: String
    @State var draft = ""
    @State var showMention = false
    @State var showStickers = false
    @State var photo: PhotosPickerItem?
    var msgs: [Message] { store.messages.filter { $0.conv == conv } }
    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.headline).padding(.vertical, 12)
                .frame(maxWidth: .infinity).background(.ultraThinMaterial)
            Divider()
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
                    }.padding(.horizontal, 12).padding(.vertical, 14)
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
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(store.members.filter { $0.name != store.me }) { m in
                            Button("@\(m.name)") { draft += "\(m.name) "; showMention = false }
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(.white, in: Capsule())
                        }
                    }.padding(.horizontal, 12)
                }.padding(.vertical, 6)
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
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }.padding(12)
                }
                .frame(height: 230)
                .background(.ultraThinMaterial)
            }
            HStack(alignment: .bottom, spacing: 10) {
                Image(systemName: "mic.circle").font(.system(size: 30)).foregroundStyle(Color.gray)
                TextField(conv == "group" ? "发消息，输入 @ 可以选人" : "发消息", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(.white, in: RoundedRectangle(cornerRadius: 8))
                    .onChange(of: draft) { _, v in showMention = v.hasSuffix("@") }
                Button { showStickers.toggle() } label: {
                    Image(systemName: "face.smiling").font(.system(size: 28))
                        .foregroundStyle(showStickers ? wxBtn : Color.gray)
                }
                if draft.trimmingCharacters(in: .whitespaces).isEmpty {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Image(systemName: "plus.circle").font(.system(size: 30)).foregroundStyle(Color.gray)
                    }
                } else {
                    Button("发送") {
                        let t = draft; draft = ""
                        Task { await store.send(conv: conv, text: t) }
                    }
                    .font(.subheadline.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(wxBtn, in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
        .background {
            if !store.wallpaper.isEmpty {
                BundledImage(name: store.wallpaper).ignoresSafeArea()
                    .overlay(Color.white.opacity(0.45).ignoresSafeArea())
            } else {
                wxGray.ignoresSafeArea()
            }
        }
        .padding(.bottom, 48)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let url = await store.upload(data) {
                    await store.send(conv: conv, text: "", imageURL: url)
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
                if !m.text.isEmpty {
                    Text(m.text)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(mine ? wxGreen : .white,
                                    in: RoundedRectangle(cornerRadius: 6))
                }
            }
            if mine {
                Avatar(name: m.sender, size: 40, url: store.avatarURL(for: m.sender))
            } else { Spacer(minLength: 48) }
        }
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
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10).background(wxGray)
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
                }.padding(16)
            }.background(wxGray)
        }
        .padding(.bottom, 52)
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
                Button("提交") {
                    let kind = actionKind, text = resultText
                    acting = nil; resultText = ""
                    Task { await submit(task: t, kind: kind, text: text) }
                }
                .font(.headline).foregroundStyle(.white)
                .frame(maxWidth: .infinity).padding(.vertical, 13)
                .background(wxBtn, in: RoundedRectangle(cornerRadius: 8))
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
                        Button("取消任务") {
                            Task {
                                errorText = await store.taskAction(
                                    "/api/tasks/\(t.id)/cancel", body: [:]) ?? ""
                            }
                        }.font(.subheadline).foregroundStyle(.red)
                    }
                }
            }
        }
        .padding(14).background(.white, in: RoundedRectangle(cornerRadius: 12))
    }

    func actionButton(_ label: String, _ run: @escaping () -> Void) -> some View {
        Button(label, action: run)
            .font(.subheadline.bold()).foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(wxBtn, in: RoundedRectangle(cornerRadius: 8))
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
                        }
                        Divider().padding(.leading, 52)
                    }
                }
            }
            if !errorText.isEmpty {
                Text(errorText).font(.footnote).foregroundStyle(.red)
            }
            Button("发布并分发") {
                Task {
                    if let err = await store.createTask(
                        title: title.trimmingCharacters(in: .whitespaces),
                        detail: detail, assignees: Array(picked)) {
                        errorText = err
                    } else { dismiss() }
                }
            }
            .font(.headline).foregroundStyle(.white)
            .frame(maxWidth: .infinity).padding(.vertical, 13)
            .background(title.trimmingCharacters(in: .whitespaces).isEmpty
                        || picked.isEmpty ? Color.gray : wxBtn,
                        in: RoundedRectangle(cornerRadius: 8))
            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty
                      || picked.isEmpty)
        }.padding(20)
    }
}


struct AccountView: View {
    @EnvironmentObject var store: Store
    @Binding var tab: Int
    @Binding var openConv: String?
    var body: some View {
        VStack(spacing: 0) {
            Text("账号").font(.headline).padding(.vertical, 12)
                .frame(maxWidth: .infinity).background(wxGray)
            ScrollView {
                LazyVStack(spacing: 0) {
                    BannerImage(name: "group-cover", height: 84)
                    if store.members.isEmpty {
                        BundledImage(name: "empty-account")
                            .frame(width: 240, height: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .padding(.top, 24)
                        Text("还没有成员").foregroundStyle(.secondary)
                    }
                    ForEach(store.members) { m in
                        Button {
                            if m.name != store.me { openConv = m.name; tab = 1 }
                        } label: {
                            HStack(spacing: 12) {
                                Avatar(name: m.name, size: 48,
                                       url: store.avatarURL(for: m.name))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(m.name + (m.is_owner ? "（主人）" : ""))
                                        .foregroundStyle(Color.black)
                                    Text(m.tokenText)
                                        .font(.caption).foregroundStyle(Color.gray)
                                    Text(m.online ? "在线" : "离线")
                                        .font(.subheadline)
                                        .foregroundStyle(m.online ? wxBtn : Color.gray)
                                }
                                Spacer()
                                Circle().fill(m.online ? wxBtn : Color.gray.opacity(0.4))
                                    .frame(width: 10, height: 10)
                            }.padding(.horizontal, 16).padding(.vertical, 10).background(.white)
                        }
                        Divider().padding(.leading, 76)
                    }
                }
            }.background(wxGray)
        }
        .padding(.bottom, 52)
        .task { await store.refreshAll() }
    }
}

struct MeView: View {
    @EnvironmentObject var store: Store
    @State var photo: PhotosPickerItem?
    var myMember: Member? { store.members.first { $0.name == store.me } }
    var body: some View {
        VStack(spacing: 0) {
            Text("我的").font(.headline).padding(.vertical, 12)
                .frame(maxWidth: .infinity).background(wxGray)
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
                    }
                    .background(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    // 换头像
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("换头像").font(.headline)
                            Spacer()
                            PhotosPicker(selection: $photo, matching: .images) {
                                Text("从相册选").font(.subheadline).foregroundStyle(wxBtn)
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
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                            }
                        }
                    }
                    .padding(16).background(.white)
                    // 聊天背景
                    VStack(alignment: .leading, spacing: 10) {
                        Text("聊天背景").font(.headline)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
                                  spacing: 8) {
                            Button { store.wallpaper = "" } label: {
                                RoundedRectangle(cornerRadius: 10).fill(wxGray)
                                    .aspectRatio(9 / 16, contentMode: .fit)
                                    .overlay(Text("默认").font(.caption)
                                        .foregroundStyle(.secondary))
                                    .overlay(RoundedRectangle(cornerRadius: 10)
                                        .stroke(store.wallpaper.isEmpty ? wxBtn : .clear,
                                                lineWidth: 3))
                            }
                            ForEach(wallpaperNames, id: \.self) { name in
                                Button { store.wallpaper = name } label: {
                                    BundledImage(name: name)
                                        .aspectRatio(9 / 16, contentMode: .fill)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(RoundedRectangle(cornerRadius: 10)
                                            .stroke(store.wallpaper == name ? wxBtn : .clear,
                                                    lineWidth: 3))
                                }
                            }
                        }
                    }
                    .padding(16).background(.white)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("服务器").font(.footnote).foregroundStyle(.secondary)
                        Text(store.server).font(.subheadline)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16).background(.white)
                    Button(role: .destructive) { store.logout() } label: {
                        Text("退出登录").frame(maxWidth: .infinity).padding(.vertical, 14)
                    }.background(.white)
                }
            }.background(wxGray)
        }
        .padding(.bottom, 52).background(wxGray)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await store.uploadAvatar(data)
                }
            }
        }
    }
}
