import Foundation
import SwiftUI
import PhotosUI
import UIKit

// UI 照二版预览（深色青蓝液态玻璃）：五栏、Tab 贴最底、输入框紧贴 Tab 上方 8pt。
enum Theme {
    static var style: String { UserDefaults.standard.string(forKey: "bgStyle") ?? "white" }
    static var isDark: Bool { style == "dark" }
    static var isWhite: Bool { !isDark }
    static var scheme: ColorScheme { isDark ? .dark : .light }
    static var bg: Color { style == "dark" ? Color(red:0.02,green:0.04,blue:0.08) : style == "lightblue" ? Color(red:0.90,green:0.95,blue:1.0) : .white }
    static var bgGrad: [Color] { style == "dark" ? [Color(red:0.02,green:0.05,blue:0.10),Color(red:0.01,green:0.02,blue:0.05)] : style == "lightblue" ? [Color(red:0.82,green:0.91,blue:1.0),Color(red:0.95,green:0.98,blue:1.0)] : [.white,Color(red:0.96,green:0.98,blue:1.0)] }
    static var ink: Color { isDark ? Color(red:0.92,green:0.96,blue:1.0) : Color(red:0.07,green:0.11,blue:0.20) }
    static var muted: Color { isDark ? Color(red:0.56,green:0.70,blue:0.80) : Color(red:0.36,green:0.45,blue:0.57) }
    static var faint: Color { isDark ? Color(red:0.36,green:0.49,blue:0.58) : Color(red:0.55,green:0.63,blue:0.73) }
    static let cyan = Color(red:0.05,green:0.65,blue:0.85)
    static let blue = Color(red:0.15,green:0.42,blue:0.95)
    static let ok = Color(red:0.05,green:0.65,blue:0.42)
    static let warn = Color(red:0.85,green:0.55,blue:0.05)
    static let danger = Color(red:0.90,green:0.25,blue:0.35)
    static var line: Color { isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.09) }
    static var card: [Color] { isDark ? [Color.white.opacity(0.10),Color.white.opacity(0.04)] : [.white.opacity(0.92),Color(red:0.97,green:0.99,blue:1.0).opacity(0.85)] }
    static var field: Color { isDark ? Color.black.opacity(0.35) : Color(red:0.94,green:0.96,blue:0.99) }
    static var chip: Color { isDark ? Color.white.opacity(0.10) : Color(red:0.92,green:0.95,blue:1.0) }
    static var bubble: [Color] { isDark ? [Color.white.opacity(0.13),Color.white.opacity(0.05)] : [.white,Color(red:0.95,green:0.98,blue:1.0)] }
    static var tabBg: [Color] { isDark ? [Color.white.opacity(0.14),Color.white.opacity(0.06)] : [.white.opacity(0.95),Color(red:0.94,green:0.97,blue:1.0).opacity(0.92)] }
    static var shadow: Color { isDark ? .black.opacity(0.45) : .black.opacity(0.10) }
    static let grad = LinearGradient(colors:[cyan,blue],startPoint:.topLeading,endPoint:.bottomTrailing)
}

// Loose PNG artwork in bundle (Artwork/), cached; asset catalog would
// recompress these gradients away.
enum Artwork {
    private static var cache: [String: UIImage] = [:]
    static func image(_ name: String) -> Image {
        if let ui = cache[name] { return Image(uiImage: ui) }
        if let p = Bundle.main.path(forResource: name, ofType: "png", inDirectory: "Artwork"), let ui = UIImage(contentsOfFile: p) { cache[name] = ui; return Image(uiImage: ui) }
        if let ui = UIImage(named: name) { cache[name] = ui; return Image(uiImage: ui) }
        return Image(systemName: "photo")
    }
}

struct BgView: View {
    var name: String
    @AppStorage("bgStyle") private var bgStyle = "white"
    var body: some View {
        ZStack {
            LinearGradient(colors: Theme.bgGrad, startPoint: .top, endPoint: .bottom)
            if bgStyle == "dark" {
                GeometryReader { geo in
                    Artwork.image(name).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped().opacity(0.85)
                }
            }
        }.ignoresSafeArea()
    }
}

struct GlassCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .background(LinearGradient(colors: Theme.card, startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(Theme.line, lineWidth: 1))
            .shadow(color: Theme.shadow, radius: 14, y: 5)
    }
}

struct Orb: View {
    var seed: Int = 0
    var size: CGFloat = 50
    var busy: Bool = false
    var imageData: Optional<Data> = nil
    var body: some View {
        ZStack {
            if let d = imageData, let ui = UIImage(data: d) {
                Image(uiImage: ui).resizable().scaledToFill()
            } else {
                Artwork.image("orb-\(abs(seed) % 6 + 1)").resizable().scaledToFill()
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.42))
        .overlay(RoundedRectangle(cornerRadius: size * 0.42)
            .stroke(busy ? Theme.cyan : Theme.line, lineWidth: busy ? 2 : 1))
        .shadow(color: Theme.shadow, radius: 6, y: 3)
    }
}

struct Tag: View {
    var text: String
    var ok: Bool = true
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold))
            .foregroundColor(ok ? Theme.ok  : Theme.warn)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background((ok ? Theme.ok  : Theme.warn).opacity(0.14))
            .clipShape(Capsule())
            .overlay(Capsule().stroke((ok ? Theme.ok  : Theme.warn).opacity(0.3)))
    }
}

func sectionTitle(_ s: String) -> some View {
    Text(s).font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.muted)
        .padding(.top, 18).padding(.bottom, 10).padding(.leading, 4)
}
func emptyRow(_ s: String) -> some View {
    Text(s).font(.system(size: 14)).foregroundColor(Theme.faint)
        .frame(maxWidth: .infinity).padding(.vertical, 24)
}

struct ChatTarget: Identifiable {
    var account: RelayAccount
    var sessionId: String?
    var title: String = ""
    var id: String { account.id + "|" + (sessionId ?? "main") }
}

struct RootView: View {
    @EnvironmentObject var store: RelayStore
    @State private var tab = 0
    @State private var chatTarget: ChatTarget?
    private let tabs: [(String, String, String, String)] = [
        ("消息", "全部账号的消息都在这里", "bubble.left.fill", "bg-msg"),
        ("群聊", "多号同时回复，点成员可单 @", "person.2.fill", "bg-group"),
        ("账号", "想叠几个叠几个，不限量", "person.fill", "bg-accounts"),
        ("空间", "空间和旁聊都能在这里删", "square.grid.2x2.fill", "bg-spaces"),
        ("我的", "记忆融合不限号", "gearshape.fill", "bg-me"),
    ]
    var body: some View {
        ZStack {
            BgView(name: tabs[tab].3)
            VStack(spacing: 0) {
                header
                Group {
                    switch tab {
                    case 0: MessagesPage(chatTarget: $chatTarget)
                    case 1: GroupPage()
                    case 2: AccountsPage()
                    case 3: SpacesPage(chatTarget: $chatTarget)
                    default: MePage()
                    }
                }
                .id(tab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                tabBar
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if !store.toast.isEmpty {
                VStack {
                    Spacer()
                    Text(store.toast).font(.system(size: 14)).foregroundColor(Theme.ink)
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .background(Theme.chip)
                        .clipShape(Capsule()).overlay(Capsule().stroke(Theme.line))
                        .padding(.bottom, 86)
                }.transition(.opacity)
            }
            if !store.paired { PairView() }
        }
        .preferredColorScheme(Theme.scheme)
        .task { await store.start() }
        .fullScreenCover(item: $chatTarget) { t in ChatPage(account: t.account, sessionId: t.sessionId, title: t.title) }
    }
    private var header: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tabs[tab].0).font(.system(size: 30, weight: .heavy)).foregroundColor(Theme.ink)
                Text(tabs[tab].1).font(.system(size: 13)).foregroundColor(Theme.muted).lineLimit(1)
            }
            Spacer()
            HStack(spacing: 7) {
                Circle().fill(store.relayOK ? Theme.ok  : Theme.warn)
                    .frame(width: 8, height: 8)
                    .shadow(color: store.relayOK ? Theme.ok  : Theme.warn, radius: 5)
                Text(store.relayLabel).font(.system(size: 12)).lineLimit(1)
                    .foregroundColor(Theme.ink)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.chip)
            .clipShape(Capsule()).overlay(Capsule().stroke(Theme.line))
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 10)
    }
    private var tabBar: some View {
        GeometryReader { geo in
            let w = (geo.size.width - 12) / 5
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.grad)
                    .frame(width: w)
                    .shadow(color: Theme.cyan.opacity(0.55), radius: 12, y: 4)
                    .offset(x: 6 + w * CGFloat(tab))
                    .animation(.spring(response: 0.38, dampingFraction: 0.72), value: tab)
                HStack(spacing: 0) {
                    ForEach(0..<5, id: \.self) { i in
                        Button { withTransaction(Transaction(animation: nil)) { tab = i } } label: {
                            VStack(spacing: 2) {
                                Image(systemName: tabs[i].2).font(.system(size: 21))
                                Text(tabs[i].0).font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundColor(tab == i ? .white  : Theme.muted)
                            .frame(width: w, height: 52)
                        }
                    }
                }
                .padding(.horizontal, 6)
            }
            .frame(height: 64)
            .background(LinearGradient(colors: Theme.tabBg, startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(Theme.line))
        .shadow(color: Theme.shadow, radius: 14, y: 6)
        .onChange(of: pickerItem) { _, item in
            Task {
                guard let item, let d = try? await item.loadTransferable(type : Data.self),
                      let ui = UIImage(data: d) else { return }
                imageData = ui.jpegData(compressionQuality: 0.82)
            }
        }
    }
}

struct ApprovalCardView: View {
    @EnvironmentObject var store: RelayStore
    var card: Approval
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("批准请求 · \(accountName)").font(.system(size: 15, weight: .bold))
                .foregroundColor(Theme.ink)
            if !card.detail.isEmpty {
                Text(card.detail).font(.system(size: 13)).foregroundColor(Theme.muted).lineSpacing(4)
            }
            HStack(spacing: 10) {
                ForEach(card.options, id: \.decision) { opt in
                    let primary = opt.decision.contains("allow") || opt.decision.contains("approve")
                    Button {
                        Task { await store.decide(card, decision: opt.decision) }
                    } label: {
                        Text(opt.label).font(.system(size: 14, weight: .semibold))
                            .foregroundColor(primary ? .white  : Theme.ink)
                            .frame(maxWidth: .infinity).padding(.vertical, 11)
                            .background(primary ? AnyShapeStyle(Theme.grad)
                                                : AnyShapeStyle(Theme.chip))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(primary ? Color.clear  : Theme.line))
                    }
                }
            }
        }
        .padding(15)
        .background(LinearGradient(colors: [Theme.warn.opacity(0.14),
                                            Color(red: 0.63, green: 0.86, blue: 1).opacity(0.05)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.warn.opacity(0.4)))
        .padding(.leading, 62).padding(.vertical, 6)
    }
    private var accountName: String {
        store.accounts.first { $0.id == card.accountKey }?.displayName ?? ""
    }
}

struct ChatPage: View {
    @EnvironmentObject var store: RelayStore
    @Environment(\.dismiss) var dismiss
    var account: RelayAccount
    var sessionId: String? = nil
    var title: String = ""
    @State private var text = ""
    @State private var atBottom = true
    private var listKey: String { sessionId == nil ? account.id : account.id + "|" + sessionId! }
    var body: some View {
        ZStack {
            BgView(name: "bg-chat")
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 17, weight: .bold))
                            .foregroundColor(Theme.ink).frame(width: 40, height: 40)
                            .background(Theme.chip)
                            .clipShape(Circle())
                    }
                    Orb(seed: seed, size: 42, busy: store.replying.contains(account.id),
                        imageData: store.avatarCache[account.id])
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title.isEmpty ? account.displayName : title).font(.system(size: 17, weight: .bold))
                            .foregroundColor(Theme.ink)
                        Text(store.replying.contains(account.id) ? "正在回复…"
                             : (account.online ? "在线 · 中转常驻"  : "连接中…"))
                            .font(.system(size: 12)).foregroundColor(Theme.muted)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(store.chatMessages[listKey] ?? []) { m in
                                Bubble(msg: m, account: account).id(m.id)
                            }
                            ForEach(store.approvals.filter { $0.accountKey == account.id }) { c in
                                ApprovalCardView(card: c)
                            }
                            Color.clear.frame(height: 1).id("chat-bottom")
                                .onAppear { atBottom = true }
                                .onDisappear { atBottom = false }
                        }.padding(.horizontal, 16)
                    }
                    .onChange(of: store.chatMessages[listKey]?.count) { _, _ in
                        DispatchQueue.main.async {
                            proxy.scrollTo("chat-bottom", anchor: .bottom)
                        }
                    }
                    .onAppear {
                        proxy.scrollTo("chat-bottom", anchor: .bottom)
                    }
                }
                Composer(text: $text, placeholder: "发消息…") { img in
                    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !t.isEmpty || img != nil else { return }
                    text = ""
                    atBottom = true
                    Task { await store.sendChat(account, text: t, image: img, sessionId: sessionId) }
                }
                .padding(.horizontal, 14).padding(.bottom, 8).padding(.top, 4)
            }
        }
        .preferredColorScheme(Theme.scheme)
        .task { await store.loadChat(account, sessionId: sessionId) }
    }
    private var seed: Int { store.accounts.firstIndex { $0.id == account.id } ?? 0 }
}

struct GroupPage: View {
    @EnvironmentObject var store: RelayStore
    @State private var text = ""
    @State private var atBottom = true
    @State private var mention: RelayAccount?
    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(store.accounts.enumerated()), id: \.element.id) { i, a in
                        Button {
                            mention = (mention?.id == a.id) ? nil  : a
                            store.showToast(mention == nil ? "取消单选，群里都回复"
                                            : "已选中 \(a.displayName)，只它回复")
                        } label: {
                            HStack(spacing: 7) {
                                Orb(seed: i, size: 26, busy: store.replying.contains(a.id),
                                    imageData: store.avatarCache[a.id])
                                Text(a.displayName).font(.system(size: 13)).foregroundColor(Theme.ink)
                            }
                            .padding(.leading, 7).padding(.trailing, 13).padding(.vertical, 6)
                            .background(mention?.id == a.id
                                ? AnyShapeStyle(LinearGradient(colors : [Theme.cyan.opacity(0.4), Theme.blue.opacity(0.4)],
                                                               startPoint: .leading, endPoint: .trailing))
                                : AnyShapeStyle(Theme.chip))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(mention?.id == a.id ? Theme.cyan  : Theme.line))
                            .shadow(color: mention?.id == a.id ? Theme.cyan.opacity(0.45)  : .clear, radius: 9)
                        }
                    }
                }.padding(.horizontal, 16).padding(.bottom, 10)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if store.groupMessages.isEmpty {
                            emptyRow(store.accounts.isEmpty ? "先去「账号」页添加账号"  : "发一句话，群里全部号同时回复")
                        }
                        ForEach(store.groupMessages) { m in
                            Bubble(msg: m, account: store.accounts.first { $0.id == m.accountKey })
                                .id(m.id)
                        }
                        ForEach(store.approvals) { c in ApprovalCardView(card: c) }
                        Color.clear.frame(height: 1).id("group-bottom")
                            .onAppear { atBottom = true }
                            .onDisappear { atBottom = false }
                    }.padding(.horizontal, 16)
                }
                .onChange(of: store.groupMessages.count) { _, _ in
                    DispatchQueue.main.async {
                        proxy.scrollTo("group-bottom", anchor: .bottom)
                    }
                }
                .onAppear { proxy.scrollTo("group-bottom", anchor: .bottom) }
            }
            Composer(text: $text,
                     placeholder: mention == nil ? "发消息，群里都回复；点成员只 @ 一个…"
                                                 : "只 @ \(mention!.displayName) 回复…") { img in
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty || img != nil else { return }
                text = ""; atBottom = true
                Task { await store.sendGroup(text: t, mention: mention, image: img) }
            }
            .padding(.horizontal, 14).padding(.bottom, 8).padding(.top, 4)
        }
        .task { await store.loadGroupMessages() }
    }
}

struct AccountsPage: View {
    @EnvironmentObject var store: RelayStore
    @State private var showAdd = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                GlassCard {
                    VStack(spacing: 0) {
                        if store.accounts.isEmpty { emptyRow("还没有账号，点下面添加") }
                        ForEach(Array(store.accounts.enumerated()), id: \.element.id) { i, a in
                            if i > 0 { Divider().background(Theme.line.opacity(0.5)).padding(.leading, 78) }
                            HStack(spacing: 13) {
                                Orb(seed: i, busy: store.replying.contains(a.id),
                                    imageData: store.avatarCache[a.id])
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(a.displayName).font(.system(size: 16, weight: .semibold))
                                        .foregroundColor(Theme.ink)
                                    Text(a.email.isEmpty ? "名称头像已同步"  : a.email)
                                        .font(.system(size: 13)).foregroundColor(Theme.muted).lineLimit(1)
                                }
                                Spacer()
                                Tag(text: a.online ? "在线"  : "连接中", ok: a.online)
                                Menu {
                                    Button("重连") { Task { await store.reconnect(a) } }
                                    Button("删除账号", role: .destructive) {
                                        Task { await store.deleteAccount(a) }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis").foregroundColor(Theme.muted)
                                        .frame(width: 32, height: 40)
                                }
                            }.padding(15)
                        }
                    }
                }
                Button { showAdd = true } label: {
                    Text("＋ 添加账号（不限量）").font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.cyan).frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Theme.cyan.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                        .overlay(RoundedRectangle(cornerRadius: 24)
                            .stroke(Theme.cyan.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                }.padding(.top, 14)
                sectionTitle("连接方式")
                GlassCard {
                    VStack(spacing: 0) {
                        infoRow("中转服务器", "多号同时在线走 AWS，断线自动重连", "AWS 主力")
                        Divider().background(Theme.line.opacity(0.5)).padding(.leading, 15)
                        infoRow("登录方式", "邮箱验证码登录，不存密码", "验证码")
                        Divider().background(Theme.line.opacity(0.5)).padding(.leading, 15)
                        infoRow("兜底中转", "AWS 不通时自动切 CF", "CF 兜底")
                    }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .refreshable { await store.refreshAll() }
        .sheet(isPresented: $showAdd) { AddAccountView() }
    }
    private func infoRow(_ t: String, _ d: String, _ tag: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(t).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.ink)
                Text(d).font(.system(size: 13)).foregroundColor(Theme.muted)
            }
            Spacer(); Tag(text: tag)
        }.padding(15)
    }
}

struct AddAccountView: View {
    @EnvironmentObject var store: RelayStore
    @Environment(\.dismiss) var dismiss
    @State private var email = ""
    @State private var code = ""
    @State private var accountId = ""
    @State private var endpoint = ""
    @State private var candidates: [[String: Any]] = []
    @State private var err = ""
    @State private var busy = false
    var body: some View {
        ZStack {
            BgView(name: "bg-accounts")
            VStack(alignment: .leading, spacing: 16) {
                Text("添加账号").font(.system(size: 26, weight: .heavy)).foregroundColor(Theme.ink)
                Text("填 Muse 登录邮箱，验证码发到邮箱后填回来。不存密码。")
                    .font(.system(size: 14)).foregroundColor(Theme.muted)
                field("邮箱", $email, .emailAddress)
                if !accountId.isEmpty { field("邮箱验证码", $code, .numberPad) }
                if !err.isEmpty { Text(err).foregroundColor(Theme.danger).font(.system(size: 13)) }
                ForEach(candidates.indices, id: \.self) { i in
                    let c = candidates[i]
                    Button {
                        Task {
                            await store.selectAccount(endpoint: endpoint, accountId: accountId,
                                                      candidateId: c.str("account_id", "id"))
                            dismiss()
                        }
                    } label: {
                        Text("选择 \(c.str("name").isEmpty ? c.str("account_id", "id")  : c.str("name"))")
                            .foregroundColor(Theme.ink).frame(maxWidth: .infinity).padding(.vertical, 13)
                            .background(Theme.chip)
                            .clipShape(Capsule()).overlay(Capsule().stroke(Theme.line))
                    }
                }
                Button {
                    busy = true; err = ""
                    Task {
                        if accountId.isEmpty {
                            let r = await store.addAccount(email: email.trimmingCharacters(in: .whitespaces))
                            accountId = r.accountId; endpoint = r.endpoint; err = r.error
                            if err.isEmpty { store.showToast("验证码已发到邮箱") }
                        } else {
                            let r = await store.confirmAccount(endpoint: endpoint,
                                                               accountId: accountId, code: code)
                            candidates = r.candidates; err = r.error
                            if err.isEmpty && candidates.isEmpty { dismiss() }
                        }
                        busy = false
                    }
                } label: {
                    Text(busy ? "处理中…"  : (accountId.isEmpty ? "发送验证码"  : "确认登录"))
                        .font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 15)
                        .background(Theme.grad).clipShape(Capsule())
                }.disabled(busy)
                Spacer()
            }.padding(20)
        }
        .preferredColorScheme(Theme.scheme)
    }
    private func field(_ ph: String, _ v: Binding<String>, _ kb: UIKeyboardType) -> some View {
        TextField(ph, text: v).keyboardType(kb).autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .font(.system(size: 16)).foregroundColor(Theme.ink)
            .padding(.horizontal, 16).padding(.vertical, 15)
            .background(Theme.field)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.line))
    }
}

struct SpacesPage: View {
    @EnvironmentObject var store: RelayStore
    @Binding var chatTarget: ChatTarget?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                GlassCard {
                    VStack(spacing: 0) {
                        if store.spaces.isEmpty { emptyRow("暂无空间，建好的空间会出现在这里") }
                        ForEach(Array(store.spaces.enumerated()), id: \.element.id) { i, s in
                            if i > 0 { Divider().background(Theme.line.opacity(0.5)).padding(.leading, 78) }
                            HStack(spacing: 13) {
                                ZStack {
                                    LinearGradient(colors: [Theme.cyan.opacity(0.35), Theme.blue.opacity(0.25)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                                    Image(systemName: "square.grid.2x2")
                                        .font(.system(size: 22))
                                        .foregroundColor(Color(red: 0.65, green: 0.95, blue: 0.99))
                                }
                                .frame(width: 50, height: 50)
                                .clipShape(RoundedRectangle(cornerRadius: 17))
                                .overlay(RoundedRectangle(cornerRadius: 17).stroke(Theme.line))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(s.name.isEmpty ? "空间"  : s.name)
                                        .font(.system(size: 16, weight: .semibold)).foregroundColor(Theme.ink)
                                    if !s.desc.isEmpty {
                                        Text(s.desc).font(.system(size: 13)).foregroundColor(Theme.muted)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                deleteBtn { Task { await store.deleteSpace(s) } }
                            }.padding(14)
                        }
                    }
                }
                sectionTitle("旁聊")
                GlassCard {
                    VStack(spacing: 0) {
                        let sides = store.sessions.filter { !$0.isPrimary }
                        if sides.isEmpty { emptyRow("旁聊都删完了") }
                        ForEach(Array(sides.enumerated()), id: \.element.id) { i, s in
                            if i > 0 { Divider().background(Theme.line.opacity(0.5)).padding(.leading, 70) }
                            HStack(spacing: 13) {
                                Button {
                                    store.markRead(s)
                                    if let a = store.accounts.first(where: { $0.id == s.accountKey }) {
                                        chatTarget = ChatTarget(account: a, sessionId: s.sessionId, title: s.title)
                                    }
                                } label: {
                                    HStack(spacing: 13) {
                                        Orb(seed: i + 3, size: 42)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(s.title).font(.system(size: 15, weight: .semibold))
                                                .foregroundColor(Theme.ink).lineLimit(1)
                                            Text(store.accounts.first { $0.id == s.accountKey }?.displayName ?? "")
                                                .font(.system(size: 13)).foregroundColor(Theme.muted)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(Theme.faint)
                                    }.contentShape(Rectangle())
                                }
                                deleteBtn { Task { await store.deleteSession(s) } }
                            }.padding(14)
                        }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .refreshable { await store.refreshAll() }
        .task { await store.refreshSpaces(); await store.refreshSessions() }
    }
    private func deleteBtn(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "trash").font(.system(size: 16)).foregroundColor(Theme.danger)
                .frame(width: 40, height: 40)
                .background(Theme.danger.opacity(0.12)).clipShape(Circle())
        }
    }
}

struct MePage: View {
    @EnvironmentObject var store: RelayStore
    @State private var taskTitle = ""
    @State private var taskAccount: RelayAccount?
    @AppStorage("bgStyle") private var bgStyle = "white"
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                GlassCard {
                    HStack(spacing: 13) {
                        Orb(seed: 5)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("小木").font(.system(size: 16, weight: .semibold)).foregroundColor(Theme.ink)
                            Text("已叠 \(store.accounts.count) 个号 · \(store.memoryEnabled ? "记忆融合中"  : "记忆未融合")")
                                .font(.system(size: 13)).foregroundColor(Theme.muted)
                        }
                        Spacer()
                    }.padding(15)
                }
                sectionTitle("记忆融合（不限号）")
                GlassCard {
                    VStack(spacing: 0) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("全部账号共享一份记忆").font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(Theme.ink)
                                Text("新加的号自动加入，不用逐个设置")
                                    .font(.system(size: 13)).foregroundColor(Theme.muted)
                            }
                            Spacer()
                            Toggle("", isOn: $store.memoryEnabled).labelsHidden()
                                .tint(Theme.cyan)
                                .onChange(of: store.memoryEnabled) { _, _ in
                                    Task { await store.saveMemory() }
                                }
                        }.padding(15)
                        Divider().background(Theme.line.opacity(0.5)).padding(.leading, 15)
                        HStack(spacing: 0) {
                            ForEach(Array(store.accounts.prefix(6).enumerated()), id: \.element.id) { i, a in
                                Orb(seed: i, size: 44, imageData: store.avatarCache[a.id])
                                    .padding(.trailing, -12)
                            }
                            ZStack {
                                Circle().fill(Theme.chip)
                                Circle().stroke(Theme.cyan, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                Image(systemName: "plus").foregroundColor(Theme.cyan)
                            }.frame(width: 44, height: 44).padding(.leading, 16)
                            Text("\(store.accounts.count) 个号的记忆已融合，哪个号聊天都记得同一件事")
                                .font(.system(size: 13)).foregroundColor(Theme.muted)
                                .padding(.leading, 12)
                            Spacer()
                        }.padding(15)
                        Divider().background(Theme.line.opacity(0.5)).padding(.leading, 15)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("共享记忆内容").font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Theme.muted)
                            TextEditor(text: $store.memoryText)
                                .frame(minHeight: 84).scrollContentBackground(.hidden)
                                .font(.system(size: 14)).foregroundColor(Theme.ink)
                                .padding(10)
                                .background(Theme.field)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line))
                            Button {
                                Task { await store.saveMemory() }
                            } label: {
                                Text("保存并同步到全部号").font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.white).frame(maxWidth: .infinity)
                                    .padding(.vertical, 12).background(Theme.grad).clipShape(Capsule())
                            }
                        }.padding(15)
                    }
                }
                sectionTitle("任务")
                GlassCard {
                    VStack(spacing: 0) {
                        VStack(spacing: 10) {
                            TextField("发布任务：想让哪个号做什么…", text: $taskTitle, axis: .vertical)
                                .lineLimit(1...3).font(.system(size: 15)).foregroundColor(Theme.ink)
                                .padding(.horizontal, 14).padding(.vertical, 12)
                                .background(Theme.field)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line))
                            HStack(spacing: 8) {
                                Menu {
                                    Button("群里全部号") { taskAccount = nil }
                                    ForEach(store.accounts) { a in
                                        Button(a.displayName) { taskAccount = a }
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(taskAccount?.displayName ?? "群里全部号")
                                            .font(.system(size: 13, weight: .semibold))
                                        Image(systemName: "chevron.down").font(.system(size: 11))
                                    }
                                    .foregroundColor(Theme.ink)
                                    .padding(.horizontal, 14).padding(.vertical, 10)
                                    .background(Theme.chip)
                                    .clipShape(Capsule()).overlay(Capsule().stroke(Theme.line))
                                }
                                Spacer()
                                Button {
                                    let t = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !t.isEmpty else { return }
                                    taskTitle = ""
                                    Task { await store.publishTask(title: t, account: taskAccount) }
                                } label: {
                                    Text("发布任务").font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 20).padding(.vertical, 11)
                                        .background(Theme.grad).clipShape(Capsule())
                                        .shadow(color: Theme.cyan.opacity(0.4), radius: 9, y: 3)
                                }
                            }
                        }.padding(15)
                        if store.tasks.isEmpty {
                            Divider().background(Theme.line.opacity(0.5)).padding(.leading, 15)
                            emptyRow("暂无任务")
                        }
                        ForEach(store.tasks) { t in
                            Divider().background(Theme.line.opacity(0.5)).padding(.leading, 15)
                            HStack(spacing: 12) {
                                Image(systemName: t.status == "已完成" ? "checkmark.circle.fill"  : "clock.fill")
                                    .foregroundColor(t.status == "已完成" ? Theme.ok  : Theme.warn)
                                    .font(.system(size: 20))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(t.title).font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(Theme.ink).lineLimit(2)
                                    Text("\(t.status) · \(store.accounts.first { $0.id == t.accountKey }?.displayName ?? "群聊")")
                                        .font(.system(size: 12)).foregroundColor(Theme.muted)
                                }
                                Spacer()
                                Button { store.deleteTask(t) } label: {
                                    Image(systemName: "trash").foregroundColor(Theme.danger)
                                        .frame(width: 36, height: 36)
                                        .background(Theme.danger.opacity(0.12)).clipShape(Circle())
                                }
                            }.padding(14)
                        }
                    }
                }
                sectionTitle("设置")
                GlassCard {
                    VStack(spacing: 0) {
                        settingRow("通知", "批准卡、回复完成第一时间提醒")
                        Divider().background(Theme.line.opacity(0.5)).padding(.leading, 15)
                        VStack(alignment: .leading, spacing: 12) {
                            Text("外观主题").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.ink)
                            HStack(spacing: 10) {
                                ForEach([("white", "纯白"), ("lightblue", "浅蓝"), ("dark", "深色青蓝")], id: \.0) { opt in
                                    Button { bgStyle = opt.0 } label: {
                                        VStack(spacing: 8) {
                                            RoundedRectangle(cornerRadius: 14)
                                                .fill(opt.0 == "dark"
                                                    ? LinearGradient(colors: [Color(red:0.02,green:0.10,blue:0.20),Color(red:0.05,green:0.35,blue:0.55)], startPoint: .top, endPoint: .bottom)
                                                    : opt.0 == "lightblue"
                                                    ? LinearGradient(colors: [Color(red:0.82,green:0.91,blue:1.0),.white], startPoint: .top, endPoint: .bottom)
                                                    : LinearGradient(colors: [.white,Color(red:0.95,green:0.97,blue:1.0)], startPoint: .top, endPoint: .bottom))
                                                .frame(height: 54)
                                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(bgStyle == opt.0 ? Theme.cyan : Theme.line, lineWidth: bgStyle == opt.0 ? 2.5 : 1))
                                            Text(opt.1).font(.system(size: 13, weight: .semibold))
                                                .foregroundColor(bgStyle == opt.0 ? Theme.cyan : Theme.ink)
                                        }.frame(maxWidth: .infinity)
                                    }
                                }
                            }
                        }.padding(15)
                        Divider().background(Theme.line.opacity(0.5)).padding(.leading, 15)
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("中转").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.ink)
                                Text(store.relayLabel).font(.system(size: 13)).foregroundColor(Theme.muted)
                            }
                            Spacer()
                            Button("解除配对") { store.unpair() }
                                .font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.danger)
                        }.padding(15)
                    }
                }
                Text("叠号Muse 2.0 · AWS 中转主力，CF 兜底")
                    .font(.system(size: 12)).foregroundColor(Theme.faint)
                    .frame(maxWidth: .infinity).padding(.top, 18)
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .refreshable { await store.refreshAll() }
    }
    private func settingRow(_ t: String, _ d: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(t).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.ink)
                Text(d).font(.system(size: 13)).foregroundColor(Theme.muted)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 13)).foregroundColor(Theme.faint)
        }.padding(15)
    }
}
