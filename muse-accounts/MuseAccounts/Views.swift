import SwiftUI
import PhotosUI
import UniformTypeIdentifiers


// MARK: - 主题（液态玻璃 + 柔和渐变氛围，参考 ui-ux-pro-max / design-resources）
enum Theme {
    static let brand = LinearGradient(colors: [.blue, .purple],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
    static let brandSoft = LinearGradient(colors: [Color.blue.opacity(0.16), Color.purple.opacity(0.16)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct AmbientBackground: View, Equatable {   // Equatable：增量刷屏时背景不重算
    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
            RadialGradient(colors: [Color.blue.opacity(0.20), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 420)
            RadialGradient(colors: [Color.purple.opacity(0.18), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 380)
            RadialGradient(colors: [Color.pink.opacity(0.10), .clear],
                           center: .bottom, startRadius: 0, endRadius: 460)
        }
        .ignoresSafeArea()
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @State private var tab = 0
    @State private var keyboardUp = false
    var body: some View {
        ZStack {
            AmbientBackground()
            switch tab {
            case 0: MessagesTab()
            case 1: GroupTab()
            case 2: AccountsTab()
            default: MeTab()
            }
            // Tab 贴最底：VStack+Spacer 顶到忽略安全区后的屏底，底边离屏底 6pt，
            // 只留 Home 条最小间隙（overlay 对齐会被安全区顶起约 34pt）
            if !keyboardUp {
                VStack {
                    Spacer()
                    HStack(spacing: 4) {
                        tabItem(0, "消息", "message.fill")
                        tabItem(1, "群聊", "person.2.fill")
                        tabItem(2, "账号", "person.crop.circle.fill")
                        tabItem(3, "我的", "gearshape.fill")
                    }
                    .padding(6)
                    .frame(maxWidth: 430)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                }
                .ignoresSafeArea(.container, edges: .bottom)
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
    }
    private func tabItem(_ i: Int, _ title: String, _ icon: String) -> some View {
        Button { withTransaction(Transaction(animation: nil)) { tab = i } } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 19, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background {
                if tab == i {
                    Capsule().fill(Theme.brand)
                        .shadow(color: Color.purple.opacity(0.35), radius: 8, y: 3)
                }
            }
            .foregroundStyle(tab == i ? Color.white : Color.secondary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// 动态头像：回复时光环旋转更明显
struct AvatarView: View {
    let runtime: AccountRuntime
    var size: CGFloat = 44
    @State private var spin = false
    var body: some View {
        ZStack {
            if runtime.replying {
                Circle()
                    .stroke(AngularGradient(colors: [.blue, .purple, .pink, .blue],
                                            center: .center), lineWidth: 3)
                    .frame(width: size + 7, height: size + 7)
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .animation(.linear(duration: 1.1).repeatForever(autoreverses: false),
                               value: spin)
                    .onAppear { spin = true }
            }
            if let img = runtime.avatarImage {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(width: size, height: size).clipShape(Circle())
            } else {
                Circle().fill(LinearGradient(colors: [.blue, .purple],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: size, height: size)
                    .overlay(Text(String(runtime.account.name.prefix(1)))
                        .font(.system(size: size * 0.42, weight: .bold))
                        .foregroundStyle(.white))
            }
            Circle().fill(runtime.connected ? Color.green : Color.gray)
                .frame(width: 11, height: 11)
                .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                .offset(x: size / 2 - 4, y: size / 2 - 4)
        }
        .frame(width: size + 8, height: size + 8)
    }
}

struct ApprovalCardView: View {
    @EnvironmentObject var store: Store
    let runtime: AccountRuntime
    let card: ApprovalCard
    @State private var busy = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                Text("批准请求 · \(runtime.account.name)")
                    .font(.subheadline.bold())
                Spacer()
            }
            Text(card.title).font(.headline)
            if !card.detail.isEmpty {
                Text(card.detail).font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                ForEach(Array(card.options.enumerated()), id: \.offset) { _, opt in
                    Button {
                        busy = true
                        Task { await runtime.decide(card, decision: opt.decision); busy = false }
                    } label: {
                        Text(opt.label)
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(opt.decision.contains("deny") || opt.decision.contains("reject")
                                        ? Color.red.opacity(0.14) : Color.accentColor,
                                        in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(opt.decision.contains("deny") || opt.decision.contains("reject")
                                             ? Color.red : Color.white)
                            .contentShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
            }
            if busy { ProgressView().frame(maxWidth: .infinity) }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.orange.opacity(0.45), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }
}

struct BubbleView: View {
    let msg: ChatMessage
    // 图片只解码一次并缓存，增量刷屏时别每帧重新解码
    private static let imageCache = NSCache<NSString, UIImage>()
    private var cachedImage: UIImage? {
        guard let data = msg.imageData else { return nil }
        let key = msg.id as NSString
        if let img = Self.imageCache.object(forKey: key) { return img }
        guard let img = UIImage(data: data) else { return nil }
        Self.imageCache.setObject(img, forKey: key)
        return img
    }
    @State private var showFull = false
    // 显示层再剥一次注入前缀，任何来源的用户气泡都不露共享记忆/群聊互通段
    private var displayText: String {
        msg.role == "user" ? AccountRuntime.stripInjected(msg.text) : msg.text
    }
    var body: some View {
        VStack(alignment: msg.role == "user" ? .trailing : .leading, spacing: 6) {
            if let img = cachedImage {
                Image(uiImage: img).resizable().scaledToFit()
                    .frame(maxWidth: 260, maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .onTapGesture { showFull = true }
                    .fullScreenCover(isPresented: $showFull) {
                        ZStack {
                            Color.black.ignoresSafeArea()
                            Image(uiImage: img).resizable().scaledToFit()
                            VStack {
                                HStack {
                                    Spacer()
                                    Button { showFull = false } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 30))
                                            .foregroundStyle(.white.opacity(0.85))
                                    }
                                    .padding()
                                }
                                Spacer()
                            }
                        }
                        .onTapGesture { showFull = false }
                    }
            }
            if cachedImage == nil, let data = msg.imageData {
                FileChip(name: "图片.png", data: data, mine: msg.role == "user")
            }
            if let data = msg.fileData, !msg.fileName.isEmpty {
                FileChip(name: msg.fileName, data: data, mine: msg.role == "user")
            }
            if !displayText.isEmpty {
                Text(displayText)
                    .font(.body)
                    .foregroundStyle(msg.role == "user" ? Color.white
                                     : msg.role == "system" ? Color.secondary : Color.primary)
                    .padding(.horizontal, 15).padding(.vertical, 11)
                    .background {
                        if msg.role == "user" {
                            RoundedRectangle(cornerRadius: 22).fill(Theme.brand)
                                .shadow(color: Color.purple.opacity(0.28), radius: 8, y: 3)
                        } else {
                            RoundedRectangle(cornerRadius: 22)
                                .fill(.ultraThinMaterial)
                                .overlay(RoundedRectangle(cornerRadius: 22)
                                    .stroke(Color.primary.opacity(0.06)))
                                .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
                        }
                    }
                    .opacity(msg.commentary ? 0.65 : 1)
                    .textSelection(.enabled)
            }
        }
    }
}

struct FileChip: View {
    let name: String; let data: Data; var mine = false
    @State private var url: URL?
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.fill").font(.system(size: 22))
                .foregroundStyle(mine ? Color.white : Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline.bold()).lineLimit(1)
                Text("\(max(1, data.count / 1024)) KB · 点按分享/保存")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let url {
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.primary.opacity(0.07)))
        .onAppear {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try? data.write(to: u); url = u
        }
    }
}

struct Composer: View {
    @Binding var text: String
    var sending: Bool
    var placeholder: String = "发消息…"
    var onSend: (Data?, String?, Data?) -> Void
    @State private var photo: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var showFilePicker = false
    @State private var fileName: String?
    @State private var fileData: Data?
    var body: some View {
        VStack(spacing: 6) {
            if let imageData, let img = UIImage(data: imageData) {
                HStack {
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 10))
                    Button { self.imageData = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            if let fileName, let fileData {
                HStack(spacing: 8) {
                    Image(systemName: "doc.fill").foregroundStyle(Color.accentColor)
                    Text(fileName).font(.subheadline).lineLimit(1)
                    Text("\(max(1, fileData.count / 1024)) KB").font(.caption)
                        .foregroundStyle(.secondary)
                    Button { self.fileName = nil; self.fileData = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                PhotosPicker(selection: $photo, matching: .images) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 30)).foregroundStyle(Color.accentColor)
                }
                Button { showFilePicker = true } label: {
                    Image(systemName: "paperclip.circle.fill")
                        .font(.system(size: 30)).foregroundStyle(Color.secondary)
                }
                .onChange(of: photo) { _, item in
                    Task {
                        guard let item,
                              let data = try? await item.loadTransferable(type: Data.self),
                              let img = UIImage(data: data) else { return }
                        imageData = img.jpegData(compressionQuality: 0.8)
                    }
                }
                TextField(placeholder, text: $text, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Color(.systemBackground).opacity(0.55),
                                in: RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22)
                        .stroke(Color.primary.opacity(0.07)))
                Button {
                    let img = imageData; imageData = nil
                    let fn = fileName; let fd = fileData
                    fileName = nil; fileData = nil
                    onSend(img, fn, fd)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background {
                            if text.isEmpty && imageData == nil && fileData == nil {
                                Circle().fill(Color.secondary.opacity(0.35))
                            } else {
                                Circle().fill(Theme.brand)
                                    .shadow(color: Color.purple.opacity(0.35), radius: 7, y: 3)
                            }
                        }
                }
                .disabled(text.isEmpty && imageData == nil && fileData == nil)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28)
            .stroke(LinearGradient(colors: [Color.white.opacity(0.5), Color.primary.opacity(0.07)],
                                   startPoint: .top, endPoint: .bottom)))
        .shadow(color: .black.opacity(0.10), radius: 14, y: 5)
        .padding(.horizontal, 12).padding(.top, 6)
        .fileImporter(isPresented: $showFilePicker,
                      allowedContentTypes: [.item]) { result in
            if case .success(let url) = result,
               url.startAccessingSecurityScopedResource() {
                defer { url.stopAccessingSecurityScopedResource() }
                if let data = try? Data(contentsOf: url), data.count <= 20 * 1024 * 1024 {
                    fileName = url.lastPathComponent; fileData = data
                }
            }
        }
    }
}

// MARK: - 消息 Tab（单聊）
struct MessagesTab: View {
    @EnvironmentObject var store: Store
    var body: some View {
        NavigationStack {
            Group {
                if store.runtimes.isEmpty {
                    EmptyState(icon: "person.crop.circle.badge.plus",
                               title: "还没添加账号",
                               text: "去「账号」页用邮箱验证码登录你的 Muse，名称头像会自动同步。")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 16) {
                            ForEach(store.runtimes) { rt in
                                accountCard(rt)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 96)
                    }
                }
            }
            .background(AmbientBackground())
            .navigationTitle("消息")
            .onAppear {
                // 只触发保活连接，不等它：切页不会取消连接
                for rt in store.runtimes { rt.ensureConnected() }
            }
        }
    }

    @ViewBuilder
    private func accountCard(_ rt: AccountRuntime) -> some View {
        VStack(spacing: 0) {
            NavigationLink {
                ChatView(runtime: rt, sessionId: primaryId(rt),
                         title: rt.account.name)
            } label: {
                HStack(spacing: 14) {
                    AvatarView(runtime: rt, size: 54)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(rt.account.name).font(.headline)
                                .foregroundStyle(.primary).lineLimit(1)
                            if !rt.approvals.isEmpty {
                                Text("\(rt.approvals.count) 待批准")
                                    .font(.caption2.bold()).foregroundStyle(.white)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Color.orange, in: Capsule())
                            }
                        }
                        Text(rt.account.email).font(.caption)
                            .foregroundStyle(.secondary).lineLimit(1)
                        HStack(spacing: 5) {
                            Circle().fill(rt.connected ? Color.green : Color.gray)
                                .frame(width: 7, height: 7)
                            Text(rt.status).font(.caption)
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            ForEach(rt.sessions.filter { !$0.isPrimary }.prefix(8)) { sess in
                Divider().padding(.leading, 84)
                NavigationLink {
                    ChatView(runtime: rt, sessionId: sess.id, title: sess.title)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "bubble.left.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Theme.brandSoft)
                                .overlay(Image(systemName: "bubble.left.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Color.accentColor)))
                        Text(sess.title).font(.subheadline)
                            .foregroundStyle(.primary).lineLimit(1)
                        Spacer()
                        if sess.unread > 0 {
                            Text("\(sess.unread)").font(.caption.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color.red, in: Capsule())
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26)
            .stroke(LinearGradient(colors: [Color.white.opacity(0.55), Color.primary.opacity(0.06)],
                                   startPoint: .top, endPoint: .bottom)))
        .shadow(color: .black.opacity(0.08), radius: 14, y: 6)
    }

    private func primaryId(_ rt: AccountRuntime) -> String {
        rt.sessions.first(where: { $0.isPrimary })?.id ?? ""
    }
}

struct ChatView: View {
    @EnvironmentObject var store: Store
    @ObservedObject var runtime: AccountRuntime
    let sessionId: String
    let title: String
    @State private var text = ""
    @State private var activeSessionId: String
    @State private var loading = true
    @State private var loadNote = ""

    init(runtime: AccountRuntime, sessionId: String, title: String) {
        self.runtime = runtime
        self.sessionId = sessionId
        self.title = title
        _activeSessionId = State(initialValue: sessionId)
    }

    private var msgs: [ChatMessage] { runtime.messages[activeSessionId] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            if !runtime.connected {
                HStack(spacing: 8) {
                    if loading { ProgressView() }
                    Text(runtime.status.isEmpty ? "未连接" : runtime.status)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    Button("重连") { Task { await prepare() } }
                        .font(.caption.bold())
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Color.orange.opacity(0.12))
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(runtime.approvals) { card in
                            ApprovalCardView(runtime: runtime, card: card)
                        }
                        if msgs.isEmpty && runtime.approvals.isEmpty {
                            VStack(spacing: 12) {
                                if loading {
                                    ProgressView()
                                    Text("正在连接并加载历史…")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                } else {
                                    Image(systemName: "bubble.left.and.bubble.right")
                                        .font(.system(size: 44))
                                        .foregroundStyle(Color.accentColor)
                                    Text("还没有消息").font(.headline)
                                    Text(loadNote.isEmpty
                                         ? "在下面输入框发第一条，\(runtime.account.name) 会在这里回复。"
                                         : loadNote)
                                        .font(.subheadline).foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                    Button("重新加载历史") { Task { await prepare(force: true) } }
                                        .buttonStyle(.bordered)
                                }
                            }
                            .padding(.top, 90)
                            .padding(.horizontal, 32)
                            .frame(maxWidth: .infinity)
                        }
                        ForEach(msgs) { msg in
                            HStack {
                                if msg.role == "user" { Spacer(minLength: 48) }
                                if msg.role != "user" {
                                    AvatarView(runtime: runtime, size: 32)
                                }
                                BubbleView(msg: msg)
                                if msg.role != "user" { Spacer(minLength: 48) }
                            }
                            .id(msg.id)
                        }
                        if runtime.replying {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("\(runtime.account.name) 正在回复…")
                                    .font(.caption).foregroundStyle(.secondary)
                                Button("停止") { Task { await runtime.cancel(sessionId: activeSessionId) } }
                                    .font(.caption.bold())
                                Spacer()
                            }
                        }
                    }
                    .padding(16)
                }
                .onChange(of: msgs.count) { _, _ in
                    if let last = msgs.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
                .onChange(of: msgs.last?.text.count ?? 0) { _, _ in
                    if let last = msgs.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            // 输入框常显；底部留出浮动 Tab 栏高度，避免被 Tab 盖住
            // （NavigationStack 推入页不吃根视图的 safeAreaInset）
            Composer(text: $text, sending: runtime.replying) { img, fn, fd in
                let t = text; text = ""
                let wire = store.wireText(runtime: runtime, sessionId: activeSessionId, text: t)
                Task { await runtime.send(sessionId: activeSessionId, text: t, image: img,
                                          fileName: fn, fileData: fd, wireText: wire) }
            }
            .padding(.bottom, 70)
        }
        .background(AmbientBackground())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await prepare() }
        .onChange(of: runtime.connected) { _, on in
            // 重连后自动同步：会话列表 + 本会话历史合并，不覆盖本地新消息
            if on { Task { await runtime.loadSessions()
                           _ = await runtime.loadHistory(sessionId: activeSessionId) } }
        }
    }

    private func prepare(force: Bool = false) async {
        loading = msgs.isEmpty
        runtime.ensureConnected()
        // 最多等 5 秒连上；等不到先显示已有消息+状态条，连接在后台继续，
        // 连上后 onChange 会自动同步历史，不阻塞界面
        for _ in 0..<50 where !runtime.connected {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        store.save()
        // 进会话时主会话 id 可能还没拉到：连接后补齐，避免历史 key 对不上空白
        if activeSessionId.isEmpty,
           let primary = runtime.sessions.first(where: { $0.isPrimary }) {
            activeSessionId = primary.id
        }
        if runtime.connected {
            if !activeSessionId.isEmpty {
                try? await runtime.subscribe(sessionId: activeSessionId)
            }
            let ok = await runtime.loadHistory(sessionId: activeSessionId, force: force)
            loadNote = ok ? "" : "历史没拉到（看「我的→协议日志」），可以直接在下面发消息。"
        } else {
            loadNote = "还没连上：\(runtime.status)"
        }
        loading = false
    }
}

// MARK: - 群聊 Tab（建群选账号 + 双号并行）
struct GroupTab: View {
    @EnvironmentObject var store: Store
    @State private var text = ""
    @State private var showCreate = false
    // 单独选一个回复：nil=全群都回。存 Store，切 Tab/视图重建不丢选择
    private var targetId: String? {
        get { store.groupTargetId }
        nonmutating set { store.groupTargetId = newValue }
    }
    private var members: [AccountRuntime] {
        store.runtimes.filter { store.groupIds.contains($0.id) }
    }
    private var mergedMessages: [ChatMessage] {
        var all: [ChatMessage] = []
        for rt in members {
            all += rt.messages[rt.account.groupSessionId] ?? []
        }
        // 群聊每个账号各存一份用户消息，合并时只留一份：
        // 同文且时间相差 10 秒内视为同一条（旧逻辑按整秒，跨秒就重叠多份）
        var kept: [(key: String, time: Date)] = []
        return all.sorted { $0.time < $1.time }.filter { m in
            guard m.imageData == nil, m.fileData == nil, !m.text.isEmpty else { return true }
            // 用户同文、助手同账号同文，10 秒内只留一份（历史+流式双份重叠）
            let norm = AccountRuntime.norm(m.text)
                .replacingOccurrences(of: "^@\\S+\\s+", with: "", options: .regularExpression)
            let key = m.role + "|" + (m.role == "assistant" ? m.accountId : "") + "|" + norm
            if kept.contains(where: {
                $0.key == key && abs($0.time.timeIntervalSince(m.time)) < 10
            }) { return false }
            kept.append((key, m.time))
            return true
        }
    }
    var body: some View {
        let merged = mergedMessages   // 一次 body 只算一次合并排序，别每处引用都重算
        return NavigationStack {
            VStack(spacing: 0) {
                memberBar
                if members.count < 2 {
                    VStack(spacing: 14) {
                        Image(systemName: "person.2.badge.plus")
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 92, height: 92)
                            .background(Circle().fill(Theme.brand)
                                .shadow(color: Color.purple.opacity(0.35), radius: 16, y: 8))
                        Text(members.isEmpty ? "还没建群" : "群里还差一个账号")
                            .font(.title3.bold())
                        Text("点下面「建群 / 选账号」，勾选两个 Muse 拉进群，群聊里同题双号同时并行回复。")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button { showCreate = true } label: {
                            Label("建群 / 选账号", systemImage: "plus.circle.fill")
                                .font(.headline)
                                .padding(.horizontal, 22).padding(.vertical, 13)
                                .background(Theme.brand, in: Capsule())
                                .foregroundStyle(.white)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(32)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 14) {
                                ForEach(members) { rt in
                                    ForEach(rt.approvals) { card in
                                        ApprovalCardView(runtime: rt, card: card)
                                    }
                                }
                                if merged.isEmpty {
                                    Text("群建好了，在下面发第一条，两个 Muse 会同时回复。")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                        .padding(.top, 70).padding(.horizontal, 32)
                                }
                                ForEach(merged) { msg in
                                    groupRow(msg).id(msg.id)
                                }
                                ForEach(members.filter { $0.replying }) { rt in
                                    HStack(spacing: 8) {
                                        AvatarView(runtime: rt, size: 30)
                                        ProgressView()
                                        Text("\(rt.account.name) 正在回复…")
                                            .font(.caption).foregroundStyle(.secondary)
                                        Spacer()
                                    }
                                }
                            }
                            .padding(16)
                        }
                        .onChange(of: merged.count) { _, _ in
                            if let last = merged.last {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                    targetBar
                    Composer(text: $text, sending: false,
                             placeholder: targetName.map { "@\($0)，只让他回复…" }
                                 ?? "发消息，群里都回复；点成员可只@一个") { img, fn, fd in
                        let t = text; text = ""
                        sendToAll(t, img, fn, fd)
                    }
                    .padding(.bottom, 70)
                }
            }
            .background(AmbientBackground())
            .navigationTitle("群聊")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showCreate = true } label: {
                        Label("建群", systemImage: "person.2.badge.plus")
                    }
                }
            }
            .sheet(isPresented: $showCreate) { CreateGroupView() }
            .task { await prepare() }
            .onChange(of: store.groupIds) { _, _ in Task { await prepare() } }
        }
    }

    private var targetName: String? {
        members.first(where: { $0.id == targetId })?.account.name
    }

    // 单选回复条：全部 / 每个成员，选谁就只让谁回
    private var targetBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                targetChip(id: nil, label: "全部回复")
                ForEach(members) { rt in
                    targetChip(id: rt.id, label: "@\(rt.account.name)")
                }
            }
            .padding(.horizontal, 16).padding(.top, 8)
        }
    }
    private func targetChip(id: String?, label: String) -> some View {
        Button {
            targetId = (targetId == id) ? nil : id
        } label: {
            Text(label).font(.caption.bold())
                .padding(.horizontal, 13).padding(.vertical, 7)
                .background {
                    if targetId == id { Capsule().fill(Theme.brand) }
                    else { Capsule().fill(.ultraThinMaterial) }
                }
                .overlay(Capsule().stroke(Color.primary.opacity(0.07)))
                .foregroundStyle(targetId == id ? Color.white : Color.primary)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var memberBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(members) { rt in
                    Button {
                        targetId = (targetId == rt.id) ? nil : rt.id
                    } label: {
                        HStack(spacing: 7) {
                            AvatarView(runtime: rt, size: 28)
                            Text(rt.account.name).font(.subheadline.bold()).lineLimit(1)
                            if targetId == rt.id {
                                Text("@").font(.caption.bold()).foregroundStyle(.white)
                                    .frame(width: 18, height: 18)
                                    .background(Circle().fill(Theme.brand))
                            }
                            Circle().fill(rt.connected ? Color.green : Color.gray)
                                .frame(width: 7, height: 7)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(
                            targetId == rt.id ? Color.purple.opacity(0.7)
                                : Color.primary.opacity(0.07),
                            lineWidth: targetId == rt.id ? 1.8 : 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button { showCreate = true } label: {
                    Label(members.isEmpty ? "建群" : "加人", systemImage: "plus")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Theme.brand, in: Capsule())
                        .foregroundStyle(.white)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private func groupRow(_ msg: ChatMessage) -> some View {
        if msg.role == "user" {
            HStack { Spacer(minLength: 48); BubbleView(msg: msg) }
        } else if let rt = members.first(where: { $0.id == msg.accountId }) {
            HStack(alignment: .top, spacing: 8) {
                VStack(spacing: 3) {
                    AvatarView(runtime: rt, size: 38)
                    Text(rt.account.name).font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(1).frame(width: 52)
                }
                BubbleView(msg: msg)
                Spacer(minLength: 40)
            }
        } else {
            HStack { BubbleView(msg: msg); Spacer(minLength: 40) }
        }
    }
    private func prepare() async {
        // 各成员并行预热：连接+订阅同时进行，历史后台拉，不串行堵群聊打开
        await withTaskGroup(of: Void.self) { group in
            for rt in members {
                if rt.account.groupSessionId.isEmpty {
                    rt.account.groupSessionId = UUID().uuidString.lowercased()
                }
                rt.ensureConnected()
                group.addTask {
                    try? await rt.subscribe(sessionId: rt.account.groupSessionId)
                    _ = await rt.loadHistory(sessionId: rt.account.groupSessionId)
                }
            }
        }
        store.save()
    }
    private func sendToAll(_ raw: String, _ img: Data?, _ fn: String?, _ fd: Data?) {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var targets = members
        // @路由（叠号式点名）：@名字只让那个回，@全体/全部回复全群回；
        // 没写对名字时退回已选的单选，不擅自变全群
        if t.hasPrefix("@全体") || t.hasPrefix("@全部") {
            targets = members
            t = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        } else if t.hasPrefix("@"),
                  let rt = members.filter({ t.hasPrefix("@\($0.account.name)") })
                      .max(by: { $0.account.name.count < $1.account.name.count }) {
            targets = [rt]
            targetId = rt.id
            t = String(t.dropFirst(rt.account.name.count + 1))
                .trimmingCharacters(in: .whitespaces)
        } else if let targetId, let one = members.first(where: { $0.id == targetId }) {
            targets = [one]
        }
        if t.isEmpty { t = raw }
        let display = targets.count == 1 && members.count > 1
            ? "@\(targets[0].account.name) \(t)" : t
        for rt in targets {
            let sid = rt.account.groupSessionId
            var extra = ""
            if store.sharedMemoryEnabled {
                let others = members.filter { $0.id != rt.id }.compactMap { other -> String? in
                    guard let last = (other.messages[other.account.groupSessionId] ?? [])
                        .last(where: { $0.role == "assistant" && $0.done && !$0.text.isEmpty })
                    else { return nil }
                    return "【群聊里 \(other.account.name) 上一条回复】\n\(String(last.text.prefix(240)))"
                }
                extra = others.joined(separator: "\n\n")
            }
            let wire = store.wireText(runtime: rt, sessionId: sid, text: t, extra: extra)
            Task { await rt.send(sessionId: sid, text: display, image: img,
                                 fileName: fn, fileData: fd, wireText: wire) }
        }
    }
}

// 建群：勾选账号拉进群（选择持久保存）
struct CreateGroupView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("勾选要拉进群的 Muse 账号，至少两个。群聊里发一条，群里每个 Muse 同时并行回复。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if store.runtimes.isEmpty {
                    Section {
                        Text("还没添加账号，先去「账号」页用邮箱验证码登录。")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(store.runtimes) { rt in
                    Button {
                        if store.groupIds.contains(rt.id) {
                            store.groupIds.removeAll { $0 == rt.id }
                        } else {
                            store.groupIds.append(rt.id)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            AvatarView(runtime: rt, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rt.account.name).font(.headline)
                                    .foregroundStyle(.primary)
                                Text(rt.account.email).font(.caption)
                                    .foregroundStyle(.secondary).lineLimit(1)
                                Text(rt.connected ? "已连接" : rt.status)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: store.groupIds.contains(rt.id)
                                  ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 24))
                                .foregroundStyle(store.groupIds.contains(rt.id)
                                                 ? Color.accentColor : Color.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Section {
                    Text("已选 \(store.groupIds.count) 个" +
                         (store.groupIds.count >= 2 ? "，可以开始群聊了。" : "，再选一个就能建群。"))
                        .font(.subheadline)
                }
            }
            .navigationTitle("建群 / 选账号")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 账号 Tab
struct AccountsTab: View {
    @EnvironmentObject var store: Store
    @State private var showLogin = false
    var body: some View {
        NavigationStack {
            List {
                ForEach(store.runtimes) { rt in
                    Section {
                        HStack(spacing: 12) {
                            AvatarView(runtime: rt, size: 52)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(rt.account.name).font(.headline)
                                Text(rt.account.email).font(.caption).foregroundStyle(.secondary)
                                Text(rt.status).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Button(rt.connected ? "断开" : "连接") {
                                Task {
                                    if rt.connected { rt.disconnect() }
                                    else { rt.ensureConnected() }
                                }
                            }
                            .buttonStyle(.bordered)
                        }
                        Toggle("加入群聊", isOn: Binding(
                            get: { store.groupIds.contains(rt.id) },
                            set: { on in
                                if on { store.groupIds.append(rt.id) }
                                else { store.groupIds.removeAll { $0 == rt.id } }
                            }))
                        NavigationLink("独立代理") { ProxyView(runtime: rt) }
                    }
                }
                .onDelete { idx in
                    for i in idx { store.remove(store.runtimes[i]) }
                }
                Button {
                    showLogin = true
                } label: {
                    Label("添加 Muse 账号", systemImage: "plus.circle.fill")
                        .font(.headline)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AmbientBackground())
            .navigationTitle("账号")
            .sheet(isPresented: $showLogin) { LoginView() }
        }
    }
}

struct LoginView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var email = ""
    @State private var code = ""
    @State private var step = 0
    @State private var busy = false
    @State private var note = ""
    @State private var candidates: [(String, String)] = []
    @State private var http: HatchHTTP?
    var body: some View {
        NavigationStack {
            Form {
                Section("邮箱验证码登录") {
                    TextField("Muse 登录邮箱", text: $email)
                        .keyboardType(.emailAddress).autocapitalization(.none)
                    if step >= 1 {
                        TextField("邮箱里的 6 位验证码", text: $code)
                            .keyboardType(.numberPad)
                    }
                    if !note.isEmpty {
                        Text(note).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if busy { ProgressView().frame(maxWidth: .infinity) }
                    Button(step == 0 ? "发送验证码" : "登录") { Task { await go() } }
                        .disabled(busy || email.isEmpty || (step >= 1 && code.isEmpty))
                        .frame(maxWidth: .infinity)
                }
                if !candidates.isEmpty {
                    Section("这个邮箱有多个账号，选一个") {
                        ForEach(Array(candidates.enumerated()), id: \.offset) { _, c in
                            Button(c.1.isEmpty ? c.0 : c.1) {
                                Task { await pick(c.0) }
                            }
                        }
                    }
                }
                Section {
                    Text("密码不用填，App 不存密码。登录会话只存这台手机的钥匙串。未放行的账号会明确报错。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("添加账号")
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() } } }
        }
    }
    private func go() async {
        busy = true; defer { busy = false }
        do {
            if step == 0 {
                let h = HatchHTTP(cookies: [:], proxy: ProxyConfig(),
                                  log: { s in Task { @MainActor in store.log(s) } })
                http = h
                note = try await h.sendOTP(email: email.trimmingCharacters(in: .whitespaces))
                step = 1
            } else if let http {
                if let cands = try await http.confirmOTP(code: code.trimmingCharacters(in: .whitespaces)) {
                    candidates = cands
                    note = "选一个账号继续"
                } else {
                    finish(http)
                }
            }
        } catch {
            note = error.localizedDescription
        }
    }
    private func pick(_ id: String) async {
        guard let http else { return }
        busy = true; defer { busy = false }
        do { try await http.selectAccount(id: id); finish(http) }
        catch { note = error.localizedDescription }
    }
    private func finish(_ http: HatchHTTP) {
        var account = Account()
        account.email = email.trimmingCharacters(in: .whitespaces)
        account.cookies = http.cookies
        store.add(account)
        dismiss()
    }
}

struct ProxyView: View {
    @EnvironmentObject var store: Store
    @ObservedObject var runtime: AccountRuntime
    var body: some View {
        Form {
            Picker("代理类型", selection: $runtime.account.proxy.type) {
                Text("不用代理").tag("none")
                Text("HTTP").tag("http")
                Text("SOCKS5").tag("socks5")
            }
            if runtime.account.proxy.type != "none" {
                TextField("主机", text: $runtime.account.proxy.host)
                    .autocapitalization(.none)
                TextField("端口", value: $runtime.account.proxy.port, format: .number)
                    .keyboardType(.numberPad)
            }
            Section {
                Text("填了独立代理，这个账号不用开 QX。Hysteria2 不能直接填，用 Hy2 时开 QX 走系统代理。改完断开重连生效。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("独立代理")
        .onDisappear { store.save() }
    }
}

// MARK: - 我的 Tab
struct MeTab: View {
    @EnvironmentObject var store: Store
    var body: some View {
        NavigationStack {
            List {
                Section("叠号Muse") {
                    LabeledContent("版本",
                                   value: Bundle.main.infoDictionary?["CFBundleShortVersionString"]
                                       as? String ?? "1.0.2")
                    LabeledContent("账号数", value: "\(store.runtimes.count)")
                    Text("原生直连 Muse 官方通道：邮箱验证码登录、双号并行、批准卡 App 内处理。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("记忆融合（大号小号一份记忆）") {
                    Toggle("开启记忆融合", isOn: $store.sharedMemoryEnabled)
                    Text("官方没有把两个账号记忆在服务端合并的接口。开启后，App 把下面这份共享记忆注入每个账号的会话，群聊里还会互通对方上一条回复，两个 Muse 按同一份记忆回答。记忆改了会自动注入更新版。")
                        .font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $store.sharedMemory)
                        .frame(minHeight: 120)
                        .font(.subheadline)
                    Button("立即重新同步到两个账号") { store.resyncSharedMemory() }
                        .disabled(!store.sharedMemoryEnabled)
                }
                Section("协议日志（连不上看这里）") {
                    if store.logs.isEmpty {
                        Text("暂无日志").foregroundStyle(.secondary)
                    }
                    ForEach(Array(store.logs.suffix(120).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption2.monospaced())
                            .textSelection(.enabled)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AmbientBackground())
            .navigationTitle("我的")
        }
    }
}

struct EmptyState: View {
    let icon: String; let title: String; let text: String
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 92, height: 92)
                .background(Circle().fill(Theme.brand)
                    .shadow(color: Color.purple.opacity(0.35), radius: 16, y: 8))
                .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 1))
            Text(title).font(.title3.bold())
            Text(text).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
