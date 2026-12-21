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
    let tokens: Int?          // Muse 词元，服务器同步后才有
    let tokens_label: String? // 服务器给的词元说明，如「剩余 12万」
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

@MainActor
final class Store: ObservableObject {
    @AppStorage("server") var server = "https://relay-aws.xiaomu.cyou/group"
    @AppStorage("token") var token = ""
    @Published var me = ""
    @Published var isOwner = false
    @Published var members: [Member] = []
    @Published var messages: [Message] = []
    @Published var lastId = 0
    @Published var error = ""
    @Published var loggedIn = false
    private var timer: Timer?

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
            startPolling()
        } catch { self.error = "连不上服务器，检查地址和网络" }
    }

    func logout() { timer?.invalidate(); loggedIn = false; messages = []; lastId = 0 }

    func refreshAll() async {
        if let d = try? await req("/api/members"),
           let r = try? JSONDecoder().decode(MembersResp.self, from: d) {
            members = r.members ?? []
        }
        await sync()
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

    func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.sync() }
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
    let name: String; var size: CGFloat = 44
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.18)
            .fill(avatarColor(name))
            .frame(width: size, height: size)
            .overlay(Text(String(name.prefix(1))).font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(.white))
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
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 56)).foregroundStyle(wxBtn)
            Text("叠号群聊").font(.title.bold())
            Text("填服务器地址和你的令牌就能进群。\n主人填主人令牌，成员填自己的成员令牌。")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 6) {
                Text("服务器地址").font(.footnote).foregroundStyle(.secondary)
                TextField("https://…", text: $store.server)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 8))
                Text("令牌").font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
                SecureField("粘贴令牌", text: $store.token)
                    .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 8))
            }.padding(.horizontal, 24)
            if !store.error.isEmpty { Text(store.error).foregroundStyle(.red).font(.footnote) }
            Button("进入群聊") { Task { await store.login() } }
                .font(.headline).foregroundStyle(.white)
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(wxBtn, in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 24)
            Spacer(); Spacer()
        }.background(wxGray.ignoresSafeArea())
    }
}

struct MainTabs: View {
    @EnvironmentObject var store: Store
    @State var tab = 0
    @State var openConv: String? = nil
    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch tab {
                case 0: MessageList(tab: $tab, openConv: $openConv)
                case 1: ChatView(conv: openConv ?? "group",
                                 title: openConv ?? "小木群聊(\(store.members.count))")
                case 2: AccountView(tab: $tab, openConv: $openConv)
                default: MeView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                tabItem(0, "message", "消息")
                tabItem(1, "person.2", "群聊")
                tabItem(2, "person", "账号")
                tabItem(3, "sun.max", "我的")
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.5), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
            .padding(.horizontal, 16)
            .padding(.bottom, 2)
        }
        .background(wxGray.ignoresSafeArea())
    }
    func tabItem(_ i: Int, _ icon: String, _ label: String) -> some View {
        Button { tab = i; if i == 1 { openConv = nil } } label: {
            VStack(spacing: 2) {
                Image(systemName: tab == i ? icon + ".fill" : icon).font(.system(size: 20))
                Text(label).font(.caption2)
            }
            .foregroundStyle(tab == i ? wxBtn : .secondary)
            .frame(maxWidth: .infinity).padding(.vertical, 4)
            .background(tab == i ? Color.white.opacity(0.65) : .clear, in: Capsule())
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
                                    RoundedRectangle(cornerRadius: 8).fill(Color.pink)
                                        .frame(width: 48, height: 48)
                                        .overlay(Text("群").foregroundStyle(.white).font(.headline))
                                } else { Avatar(name: c.title, size: 48) }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(c.title).font(.body).foregroundStyle(Color.black)
                                    Text(c.last.map { "\($0.sender)：\($0.text.isEmpty ? "[图片]" : $0.text)" } ?? "暂无消息")
                                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if let t = c.last?.created_at {
                                    Text(Date(timeIntervalSince1970: t), format: .dateTime.hour().minute())
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(.horizontal, 16).padding(.vertical, 10).background(.white)
                        }
                        Divider().padding(.leading, 76)
                    }
                }
            }.background(wxGray)
        }.padding(.bottom, 64)
    }
}

struct ChatView: View {
    @EnvironmentObject var store: Store
    let conv: String
    let title: String
    @State var draft = ""
    @State var showMention = false
    @State var photo: PhotosPickerItem?
    var msgs: [Message] { store.messages.filter { $0.conv == conv } }
    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.headline).padding(.vertical, 12)
                .frame(maxWidth: .infinity).background(wxGray)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if msgs.isEmpty {
                            Text("还没有消息，发第一条吧").foregroundStyle(.secondary)
                                .font(.subheadline).padding(.top, 40)
                        }
                        ForEach(msgs) { m in bubble(m).id(m.id) }
                    }.padding(.horizontal, 12).padding(.vertical, 14)
                }
                .onChange(of: msgs.count) { _, _ in
                    if let last = msgs.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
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
            HStack(alignment: .bottom, spacing: 10) {
                Image(systemName: "mic.circle").font(.system(size: 30)).foregroundStyle(.secondary)
                TextField(conv == "group" ? "发消息，输入 @ 可以选人" : "发消息", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(.white, in: RoundedRectangle(cornerRadius: 8))
                    .onChange(of: draft) { _, v in showMention = v.hasSuffix("@") }
                Image(systemName: "face.smiling").font(.system(size: 28)).foregroundStyle(.secondary)
                if draft.trimmingCharacters(in: .whitespaces).isEmpty {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Image(systemName: "plus.circle").font(.system(size: 30)).foregroundStyle(.secondary)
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
            .background(Color(red: 0.965, green: 0.965, blue: 0.965))
            .overlay(Divider(), alignment: .top)
        }
        .padding(.bottom, 60)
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
            if mine { Spacer(minLength: 48) } else { Avatar(name: m.sender, size: 40) }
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
            if mine { Avatar(name: m.sender, size: 40) } else { Spacer(minLength: 48) }
        }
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
                    if store.members.isEmpty {
                        Text("还没有成员").foregroundStyle(.secondary).padding(.top, 40)
                    }
                    ForEach(store.members) { m in
                        Button {
                            if m.name != store.me { openConv = m.name; tab = 1 }
                        } label: {
                            HStack(spacing: 12) {
                                Avatar(name: m.name, size: 48)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(m.name + (m.is_owner ? "（主人）" : ""))
                                        .foregroundStyle(Color.black)
                                    Text(m.tokens_label ?? (m.tokens.map { "词元：\($0)" } ?? "词元：未同步"))
                                        .font(.caption).foregroundStyle(Color.gray)
                                    Text(m.online ? "在线" : "离线")
                                        .font(.subheadline)
                                        .foregroundStyle(m.online ? wxBtn : .secondary)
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
        .padding(.bottom, 64)
        .task { await store.refreshAll() }
    }
}

struct MeView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        VStack(spacing: 0) {
            Text("我的").font(.headline).padding(.vertical, 12)
                .frame(maxWidth: .infinity).background(wxGray)
            HStack(spacing: 14) {
                Avatar(name: store.me.isEmpty ? "木" : store.me, size: 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.me).font(.title3.bold())
                    Text(store.isOwner ? "主人" : "成员").foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(16).background(.white)
            VStack(alignment: .leading, spacing: 4) {
                Text("服务器").font(.footnote).foregroundStyle(.secondary)
                Text(store.server).font(.subheadline)
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(16).background(.white).padding(.top, 12)
            Button(role: .destructive) { store.logout() } label: {
                Text("退出登录").frame(maxWidth: .infinity).padding(.vertical, 14)
            }.background(.white).padding(.top, 12)
            Spacer()
        }.padding(.bottom, 64).background(wxGray)
    }
}
