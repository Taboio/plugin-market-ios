import Foundation
import SwiftUI
import PhotosUI
import UIKit
import AVKit
import AVFoundation

// UI 照二版预览（深色青蓝液态玻璃）：四栏（消息/群聊/账号/我的，空间页已删）、Tab 贴最底、输入框紧贴 Tab 上方 8pt。
enum Theme {
    static var style: String { UserDefaults.standard.string(forKey: "bgStyle") ?? "white" }
    static var isDark: Bool { style == "dark" }
    static var isWeChat: Bool { style == "wechat" }
    static let wxGreen = Color(red:0.027,green:0.757,blue:0.376) // #07C160
    static let wxOwnBubble = Color(red:0.584,green:0.925,blue:0.412) // #95EC69
    static let wxBg = Color(red:0.929,green:0.929,blue:0.929) // #EDEDED
    static let wxBar = Color(red:0.969,green:0.969,blue:0.969) // #F7F7F7
    static var isWhite: Bool { !isDark }
    static var scheme: ColorScheme { isDark ? .dark : .light }
    static var bg: Color { isWeChat ? wxBg : style == "dark" ? Color(red:0.02,green:0.04,blue:0.08) : style == "lightblue" ? Color(red:0.90,green:0.95,blue:1.0) : .white }
    static var bgGrad: [Color] { isWeChat ? [wxBg, wxBg] : style == "dark" ? [Color(red:0.02,green:0.05,blue:0.10),Color(red:0.01,green:0.02,blue:0.05)] : style == "lightblue" ? [Color(red:0.82,green:0.91,blue:1.0),Color(red:0.95,green:0.98,blue:1.0)] : [.white,Color(red:0.96,green:0.98,blue:1.0)] }
    static var ink: Color { isWeChat ? Color(red:0.10,green:0.10,blue:0.10) : isDark ? Color(red:0.92,green:0.96,blue:1.0) : Color(red:0.07,green:0.11,blue:0.20) }
    static var muted: Color { isWeChat ? Color(red:0.53,green:0.53,blue:0.53) : isDark ? Color(red:0.56,green:0.70,blue:0.80) : Color(red:0.36,green:0.45,blue:0.57) }
    static var faint: Color { isWeChat ? Color(red:0.70,green:0.70,blue:0.70) : isDark ? Color(red:0.36,green:0.49,blue:0.58) : Color(red:0.55,green:0.63,blue:0.73) }
    static var cyan: Color { isWeChat ? wxGreen : Color(red:0.05,green:0.65,blue:0.85) }
    static var blue: Color { isWeChat ? wxGreen : Color(red:0.15,green:0.42,blue:0.95) }
    static var ok: Color { isWeChat ? wxGreen : Color(red:0.05,green:0.65,blue:0.42) }
    static let warn = Color(red:0.85,green:0.55,blue:0.05)
    static let danger = Color(red:0.90,green:0.25,blue:0.35)
    static var line: Color { isWeChat ? Color.black.opacity(0.08) : isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.09) }
    static var card: [Color] { isWeChat ? [.white, .white] : isDark ? [Color.white.opacity(0.10),Color.white.opacity(0.04)] : [.white.opacity(0.92),Color(red:0.97,green:0.99,blue:1.0).opacity(0.85)] }
    static var field: Color { isWeChat ? .white : isDark ? Color.black.opacity(0.35) : Color(red:0.94,green:0.96,blue:0.99) }
    static var chip: Color { isWeChat ? wxBar : isDark ? Color.white.opacity(0.10) : Color(red:0.92,green:0.95,blue:1.0) }
    static var bubble: [Color] { isWeChat ? [.white, .white] : isDark ? [Color.white.opacity(0.13),Color.white.opacity(0.05)] : [.white,Color(red:0.95,green:0.98,blue:1.0)] }
    static var tabBg: [Color] { isWeChat ? [wxBar, wxBar] : isDark ? [Color.white.opacity(0.14),Color.white.opacity(0.06)] : [.white.opacity(0.95),Color(red:0.94,green:0.97,blue:1.0).opacity(0.92)] }
    static var shadow: Color { isWeChat ? .clear : isDark ? .black.opacity(0.45) : .black.opacity(0.10) }
    static var grad: LinearGradient { LinearGradient(colors:[cyan,blue],startPoint:.topLeading,endPoint:.bottomTrailing) }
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
            .clipShape(RoundedRectangle(cornerRadius: Theme.isWeChat ? 8 : 24))
            .overlay(RoundedRectangle(cornerRadius: Theme.isWeChat ? 8 : 24).stroke(Theme.line, lineWidth: 1))
            .shadow(color: Theme.shadow, radius: 14, y: 5)
    }
}

enum DecodedImageCache {
    static let cache = NSCache<NSString, UIImage>()
    static func image(data: Data, key: String) -> UIImage? {
        if let hit = cache.object(forKey: key as NSString) { return hit }
        guard let ui = UIImage(data: data) else { return nil }
        cache.setObject(ui, forKey: key as NSString)
        return ui
    }
}

struct Orb: View {
    var seed: Int = 0
    var size: CGFloat = 50
    var busy: Bool = false
    var imageData: Optional<Data> = nil
    var body: some View {
        ZStack {
            if let d = imageData, let ui = DecodedImageCache.image(data: d, key: "orb-\(seed)-\(d.count)") {
                Image(uiImage: ui).resizable().scaledToFill()
            } else {
                Artwork.image("orb-\(abs(seed) % 6 + 1)").resizable().scaledToFill()
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Theme.isWeChat ? size * 0.14 : size * 0.42))
        .overlay(RoundedRectangle(cornerRadius: Theme.isWeChat ? size * 0.14 : size * 0.42)
            .stroke(busy ? Theme.cyan : Theme.line, lineWidth: busy ? 2 : 1))
        .shadow(color: Theme.isWeChat ? .clear : Theme.shadow, radius: 6, y: 3)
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
    @AppStorage("bgStyle") private var bgStyle = "white"
    @State private var tab = 0
    @State private var chatTarget: ChatTarget?
    @State private var hiddenApprovalId = ""
    private let tabs: [(String, String, String, String)] = [
        ("消息", "全部账号的消息都在这里", "bubble.left.fill", "bg-msg"),
        ("群聊", "多号同时回复，点成员可单 @", "person.2.fill", "bg-group"),
        ("账号", "想叠几个叠几个，不限量", "person.fill", "bg-accounts"),
        ("我的", "记忆融合不限号", "gearshape.fill", "bg-me"),
    ]
    var body: some View {
        ZStack {
            BgView(name: tabs[tab].3)
                .id(tabs[tab].3)
                .transaction { $0.animation = nil }
            VStack(spacing: 0) {
                header
                Group {
                    switch tab {
                    case 0: MessagesPage(chatTarget: $chatTarget)
                    case 1: GroupPage()
                    case 2: AccountsPage()
                    default: MePage()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transaction { $0.animation = nil }
                tabBar
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(.container, edges: .bottom)
                        if !store.toast.isEmpty {
                VStack {
                    Spacer()
                    Text(store.toast).font(.system(size: 14)).foregroundColor(Theme.ink)
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .background(Theme.chip)
                        .clipShape(Capsule()).overlay(Capsule().stroke(Theme.line))
                        .padding(.bottom, 80)
                }.transition(.opacity)
            }
            if store.paired, let card = store.approvals.first(where: { $0.id != hiddenApprovalId }) {
                ZStack {
                    Color.black.opacity(0.45).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ApprovalCardView(card: card, modal: true)
                        Button("稍后处理") { hiddenApprovalId = card.id }
                            .font(.system(size: 13)).foregroundColor(Theme.muted)
                    }
                    .padding(.horizontal, 18)
                }
                .transition(.opacity)
                .zIndex(10)
            }
            if !store.paired { PairView() }
        }
        .preferredColorScheme(Theme.scheme)
        .task {
            await store.start()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if store.paired { await store.refreshApprovals() }
            }
        }
        .fullScreenCover(item: $chatTarget) { t in ChatPage(account: t.account, sessionId: t.sessionId, title: t.title) }
    }
    private var header: some View {
        if Theme.isWeChat {
            return AnyView(ZStack {
                Text(tabs[tab].0).font(.system(size: 17, weight: .semibold)).foregroundColor(Theme.ink)
                HStack {
                    Spacer()
                    HStack(spacing: 5) {
                        Circle().fill(store.relayOK ? Theme.ok : Theme.warn).frame(width: 7, height: 7)
                        Text(store.relayLabel).font(.system(size: 11)).lineLimit(1).foregroundColor(Theme.muted)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
            .background(Theme.wxBg)
            .overlay(alignment: .bottom) { Divider().background(Theme.line) })
        }
        return AnyView(HStack(alignment: .bottom, spacing: 12) {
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
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 10))
    }
    private var tabBar: some View {
        if Theme.isWeChat {
            return AnyView(HStack(spacing: 0) {
                ForEach(0..<tabs.count, id: \.self) { i in
                    Button { withTransaction(Transaction(animation: nil)) { tab = i } } label: {
                        VStack(spacing: 2) {
                            Image(systemName: tabs[i].2).font(.system(size: 22))
                            Text(tabs[i].0).font(.system(size: 10.5))
                        }
                        .foregroundColor(tab == i ? Theme.wxGreen : Color(red:0.53,green:0.53,blue:0.53))
                        .frame(maxWidth: .infinity).frame(height: 52)
                    }
                }
            }
            .padding(.horizontal, 8).padding(.bottom, 8)
            .background(Theme.wxBar)
            .overlay(alignment: .top) { Divider().background(Theme.line) })
        }
        return AnyView(GeometryReader { geo in
            let w = (geo.size.width - 12) / CGFloat(tabs.count)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.grad)
                    .frame(width: w, height: 52)
                    .shadow(color: Theme.cyan.opacity(0.55), radius: 12, y: 4)
                    .offset(x: 6 + w * CGFloat(tab))
                    .animation(.spring(response: 0.38, dampingFraction: 0.72), value: tab)
                HStack(spacing: 0) {
                    ForEach(0..<tabs.count, id: \.self) { i in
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
            .frame(height: 60)
            .background(
                ZStack {
                    Capsule().fill(Theme.bg.opacity(0.94))
                    Capsule().fill(LinearGradient(colors: Theme.tabBg, startPoint: .topLeading, endPoint: .bottomTrailing))
                })
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Theme.line))
            .shadow(color: Theme.shadow, radius: 16, y: 6)
        }
        .frame(height: 60)
        .padding(.horizontal, 14)
        .padding(.bottom, 8))
    }
}

struct PairView: View {
    @EnvironmentObject var store: RelayStore
    @State private var code = ""
    @State private var busy = false
    @State private var err = ""
    var body: some View {
        ZStack {
            BgView(name: "bg-me")
            VStack(spacing: 18) {
                Orb(seed: 0, size: 92, busy: true)
                Text("叠号Muse").font(.system(size: 30, weight: .heavy)).foregroundColor(Theme.ink)
                Text("输入配对码，连接中转服务器\n多号同时在线，记忆融合不限号")
                    .multilineTextAlignment(.center).foregroundColor(Theme.muted)
                    .font(.system(size: 14)).lineSpacing(5)
                TextField("6 位配对码", text: $code)
                    .keyboardType(.numberPad).multilineTextAlignment(.center)
                    .font(.system(size: 26, weight: .bold)).foregroundColor(Theme.ink)
                    .padding(.vertical, 16)
                    .background(Theme.field)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.line))
                    .padding(.horizontal, 44)
                if !err.isEmpty { Text(err).foregroundColor(Theme.danger).font(.system(size: 13)) }
                Button {
                    busy = true; err = ""
                    Task {
                        let ok = await store.pair(code: code.trimmingCharacters(in: .whitespaces))
                        busy = false
                        if !ok { err = "配对码不对，或中转连不上" }
                    }
                } label: {
                    Text(busy ? "连接中…"  : "连接中转").font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white).frame(maxWidth: .infinity).padding(.vertical, 15)
                        .background(Theme.grad).clipShape(Capsule())
                        .shadow(color: Theme.cyan.opacity(0.45), radius: 12, y: 5)
                }
                .padding(.horizontal, 44).disabled(busy || code.count < 4)
            }
        }
    }
}

struct MessagesPage: View {
    @EnvironmentObject var store: RelayStore
    @Binding var chatTarget: ChatTarget?
    @State private var confirmClear = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                accountsCard
                sectionTitle("旁聊")
                sidesCard
                clearButton
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .refreshable { await store.refreshAll() }
        .task { await store.refreshSessions() }
        .confirmationDialog("清理全部消息？", isPresented: $confirmClear) {
            Button("清理", role: .destructive) { Task { await store.clearMessages() } }
            Button("取消", role: .cancel) {}
        }
    }
    private var accountsCard: some View {
        GlassCard {
            VStack(spacing: 0) {
                if store.accounts.isEmpty { emptyRow("还没有账号，去「账号」页添加") }
                ForEach(Array(store.accounts.enumerated()), id: \.element.id) { i, a in
                    accountRow(i, a)
                }
            }
        }
    }
    @ViewBuilder private func accountRow(_ i: Int, _ a: RelayAccount) -> some View {
        if i > 0 { Divider().background(Theme.line.opacity(0.5)).padding(.leading, 78) }
        Button { chatTarget = ChatTarget(account: a) } label: {
            HStack(spacing: 13) {
                Orb(seed: i, busy: store.replying.contains(a.id),
                    imageData: store.avatarCache[a.id])
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(a.displayName).font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Theme.ink)
                        Tag(text: a.online ? "在线" : "连接中", ok: a.online)
                    }
                    Text(lastText(a)).font(.system(size: 13))
                        .foregroundColor(Theme.muted).lineLimit(1)
                }
                Spacer()
                Text("中转")
                    .font(.system(size: 12)).foregroundColor(Theme.faint)
            }
            .padding(15).contentShape(Rectangle())
        }
    }
    private var sidesCard: some View {
        GlassCard {
            VStack(spacing: 0) {
                let sides = store.sessions.filter { !$0.isPrimary }
                if sides.isEmpty { emptyRow("暂无旁聊") }
                ForEach(Array(sides.enumerated()), id: \.element.id) { i, s in
                    sideRow(i, s)
                }
            }
        }
    }
    @ViewBuilder private func sideRow(_ i: Int, _ s: SessionInfo) -> some View {
        if i > 0 { Divider().background(Theme.line.opacity(0.5)).padding(.leading, 70) }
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
            if s.unread > 0 {
                Text("\(s.unread)").font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(Theme.grad).clipShape(Capsule())
            }
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.faint)
        }.padding(14).contentShape(Rectangle())
        }
    }
    private var clearButton: some View {
        Button(role: .destructive) { confirmClear = true } label: {
            Text("清理全部消息").font(.system(size: 15, weight: .semibold))
                .foregroundColor(Theme.danger).frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Theme.danger.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 24))
                .overlay(RoundedRectangle(cornerRadius: 24).stroke(Theme.danger.opacity(0.35)))
        }.padding(.top, 16)
    }
    private func lastText(_ a: RelayAccount) -> String {
        RelayStore.normalizeText(store.chatMessages[a.id]?.last?.text ?? "").isEmpty ? (a.online ? "名称头像已同步" : "正在连接中转…") : RelayStore.normalizeText(store.chatMessages[a.id]?.last?.text ?? "")
    }
}

struct Bubble: View {
    @EnvironmentObject var store: RelayStore
    var msg: Msg
    var account: RelayAccount?
    var showName: Bool = true
    var onOption: ((String) -> Void)? = nil
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if msg.role == "user" { Spacer(minLength: 40) }
            if msg.role != "user" {
                if Theme.isWeChat {
                    Orb(seed: seed, size: 40, busy: !msg.done,
                        imageData: account.flatMap { store.avatarCache[$0.id] })
                } else {
                    VStack(spacing: 4) {
                        Orb(seed: seed, size: 42, busy: !msg.done,
                            imageData: account.flatMap { store.avatarCache[$0.id] })
                        Text(account?.displayName ?? "").font(.system(size : 11))
                            .foregroundColor(Theme.muted).lineLimit(1)
                    }.frame(width: 52)
                }
            }
            VStack(alignment: msg.role == "user" ? .trailing  : .leading, spacing: Theme.isWeChat ? 4 : 8) {
                if Theme.isWeChat && msg.role != "user" && showName {
                    Text(account?.displayName ?? "").font(.system(size: 12))
                        .foregroundColor(Color(red:0.62,green:0.62,blue:0.62)).lineLimit(1)
                }
                if !msg.text.isEmpty {
                    Text(msg.text).font(.system(size: Theme.isWeChat ? 16 : 15)).lineSpacing(4)
                        .foregroundColor(Theme.isWeChat ? Theme.ink : (msg.role == "user" ? .white : Theme.ink))
                        .padding(.horizontal, Theme.isWeChat ? 12 : 15).padding(.vertical, Theme.isWeChat ? 9 : 12)
                        .background(Theme.isWeChat
                            ? AnyShapeStyle(msg.role == "user" ? Theme.wxOwnBubble : Color.white)
                            : (msg.role == "user"
                            ? AnyShapeStyle(LinearGradient(colors : [Color(red: 0.06, green: 0.65, blue: 0.91),
                                                                    Color(red: 0.15, green: 0.39, blue: 0.92)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing))
                            : AnyShapeStyle(LinearGradient(colors: Theme.bubble, startPoint: .topLeading, endPoint: .bottomTrailing))))
                        .clipShape(RoundedRectangle(cornerRadius: Theme.isWeChat ? 6 : 22))
                        .overlay(RoundedRectangle(cornerRadius: Theme.isWeChat ? 6 : 22)
                            .stroke(msg.role == "user" ? Color.clear  : Theme.line))
                        .shadow(color: Theme.isWeChat ? .clear : (msg.role == "user" ? Theme.blue.opacity(0.4) : .clear), radius: 13, y: 5)
                }
                if msg.role != "user" && !msg.options.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(msg.options, id: \.self) { opt in
                            Button { onOption?(opt) } label: {
                                Text(opt).font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(Theme.cyan)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 15).padding(.vertical, 12)
                                    .background(Theme.chip)
                                    .clipShape(RoundedRectangle(cornerRadius: 18))
                                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.line))
                            }
                        }
                    }
                }
                ForEach(msg.mediaPaths, id: \.self) { path in
                    MediaImage(accountKey: msg.accountKey, path: path)
                }
                if !msg.done && msg.text.isEmpty {
                    TypingDots().padding(.horizontal, 15).padding(.vertical, 12)
                        .background(Theme.chip)
                        .clipShape(RoundedRectangle(cornerRadius: 22))
                }
            }
            if msg.role != "user" { Spacer(minLength: 40) }
            if msg.role == "user" {
                if Theme.isWeChat {
                    Orb(seed: 5, size: 40)
                } else {
                    VStack(spacing: 4) {
                        Orb(seed: 5, size: 42)
                        Text("小木").font(.system(size: 11)).foregroundColor(Theme.muted)
                    }.frame(width: 52)
                }
            }
        }
        .padding(.vertical, Theme.isWeChat ? 6 : 7)
    }
    private var seed: Int { store.accounts.firstIndex { $0.id == msg.accountKey } ?? 0 }
}

struct TypingDots: View {
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().fill(Theme.cyan).frame(width: 7, height: 7)
            }
        }
    }
}

struct MediaImage: View {
    @EnvironmentObject var store: RelayStore
    var accountKey: String
    var path: String
    @State private var full = false
    @State private var player: AVPlayer?
    @State private var decoded: UIImage?
    @State private var failed = false
    @State private var attempt = 0
    private var isVideo: Bool {
        let l = path.lowercased()
        return l.contains(".mp4") || l.contains(".mov") || l.contains(".m4v")
    }
    var body: some View {
        Group {
            if isVideo {
                if let player {
                    VideoPlayer(player: player)
                        .frame(width: 260, height: 170)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .overlay(alignment: .topTrailing) {
                            Button { full = true } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                                    .frame(width: 32, height: 32)
                                    .background(Color.black.opacity(0.45)).clipShape(Circle())
                            }.padding(8)
                        }
                        .fullScreenCover(isPresented: $full) {
                            ZStack {
                                Color.black.ignoresSafeArea()
                                VideoPlayer(player: player).ignoresSafeArea()
                            }
                        }
                } else {
                    placeholder("视频加载中…")
                }
            } else if let ui = decoded {
                let ratio = max(ui.size.width, 1) / max(ui.size.height, 1)
                let w = min(260, 320 * ratio)
                let h = w / ratio
                Image(uiImage: ui).resizable().aspectRatio(contentMode: .fit)
                    .frame(width: w, height: h)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .onTapGesture { full = true }
                    .fullScreenCover(isPresented: $full) {
                        ZStack {
                            Color.black.ignoresSafeArea()
                            Image(uiImage: ui).resizable().scaledToFit()
                        }.onTapGesture { full = false }
                    }
            } else if failed {
                Button { failed = false; attempt += 1 } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "photo.badge.exclamationmark").font(.system(size: 22))
                        Text("图片没加载出来，点我重试").font(.system(size: 13))
                    }
                    .foregroundColor(Theme.muted)
                    .frame(width: 240, height: 160)
                    .background(Theme.chip)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                }
            } else {
                placeholder("图片加载中…")
            }
        }
        .task(id: attempt) {
            if isVideo {
                if player == nil, let item = store.mediaPlayerItem(accountKey: accountKey, path: path) {
                    player = AVPlayer(playerItem: item)
                }
            } else {
                if let d = store.mediaCache[accountKey + "|" + path] {
                    decoded = DecodedImageCache.image(data: d, key: accountKey + "|" + path)
                }
                if decoded == nil {
                    let ok = await store.loadMedia(accountKey: accountKey, path: path)
                    if let d = store.mediaCache[accountKey + "|" + path] {
                        decoded = DecodedImageCache.image(data: d, key: accountKey + "|" + path)
                    }
                    if !ok && decoded == nil { failed = true }
                }
            }
        }
        .onDisappear { player?.pause() }
    }
    private func placeholder(_ t: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().tint(Theme.cyan)
            Text(t).font(.system(size: 13)).foregroundColor(Theme.muted)
        }
        .frame(width: 240, height: 160)
        .background(Theme.chip)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

struct Composer: View {
    @Binding var text: String
    var placeholder: String
    var onSend: (Data?) -> Void
    @State private var pickerItem: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var voiceMode = false
    var body: some View {
        if Theme.isWeChat { return AnyView(wechatComposer) }
        return AnyView(HStack(spacing: 7) {
            PhotosPicker(selection: $pickerItem, matching: .images) {
                Image(systemName: imageData == nil ? "plus"  : "photo.fill")
                    .font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    .frame(width: 42, height: 42).background(Theme.grad).clipShape(Circle())
                    .shadow(color: Theme.cyan.opacity(0.45), radius: 9, y: 3)
            }
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...4).font(.system(size: 15)).foregroundColor(Theme.ink)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(Theme.field)
                .clipShape(RoundedRectangle(cornerRadius: 21))
            Button {
                let img = imageData; imageData = nil; pickerItem = nil
                onSend(img)
            } label: {
                Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white).frame(width: 42, height: 42)
                    .background(Theme.grad).clipShape(Circle())
                    .shadow(color: Theme.cyan.opacity(0.45), radius: 9, y: 3)
            }
        }
        .padding(7)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 28).fill(Theme.bg.opacity(0.94))
                RoundedRectangle(cornerRadius: 28).fill(LinearGradient(colors: Theme.tabBg, startPoint: .topLeading, endPoint: .bottomTrailing))
            })
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(Theme.line))
        .shadow(color: Theme.shadow, radius: 14, y: 6)
        .onChange(of: pickerItem) { _, item in
            Task {
                guard let item, let d = try? await item.loadTransferable(type : Data.self),
                      let ui = UIImage(data: d) else { return }
                imageData = ui.jpegData(compressionQuality: 0.82)
            }
        })
    }
    private var wechatComposer: some View {
        HStack(spacing: 10) {
            Button { voiceMode.toggle() } label: {
                Image(systemName: voiceMode ? "keyboard" : "waveform.circle")
                    .font(.system(size: 30, weight: .light)).foregroundColor(Color(red:0.25,green:0.25,blue:0.25))
            }
            if voiceMode {
                Text("按住 说话").font(.system(size: 16, weight: .semibold)).foregroundColor(Theme.ink)
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background(Color.white).clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line))
            } else {
                TextField(placeholder, text: $text, axis: .vertical)
                    .lineLimit(1...4).font(.system(size: 16)).foregroundColor(Theme.ink)
                    .padding(.horizontal, 10).padding(.vertical, 9)
                    .background(Color.white).clipShape(RoundedRectangle(cornerRadius: 6))
            }
            Button { text += "🙂" } label: {
                Image(systemName: "face.smiling").font(.system(size: 30, weight: .light))
                    .foregroundColor(Color(red:0.25,green:0.25,blue:0.25))
            }
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || imageData != nil {
                Button {
                    let img = imageData; imageData = nil; pickerItem = nil
                    onSend(img)
                } label: {
                    Text("发送").font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Theme.wxGreen).clipShape(RoundedRectangle(cornerRadius: 6))
                }
            } else {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Image(systemName: "plus.circle").font(.system(size: 30, weight: .light))
                        .foregroundColor(Color(red:0.25,green:0.25,blue:0.25))
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Theme.wxBar)
        .overlay(alignment: .top) { Divider().background(Theme.line) }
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
    var modal: Bool = false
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
        .padding(.leading, modal ? 0 : 62).padding(.vertical, 6)
    }
    private var accountName: String {
        store.accounts.first { $0.id == card.accountKey }?.displayName ?? ""
    }
}

struct ChatPage: View {
    @EnvironmentObject var store: RelayStore
    @AppStorage("bgStyle") private var bgStyle = "white"
    @Environment(\.dismiss) var dismiss
    var account: RelayAccount
    var sessionId: String? = nil
    var title: String = ""
    @State private var text = ""
    @State private var atBottom = true
    @State private var visibleCount = 60
    private var listKey: String { sessionId == nil ? account.id : account.id + "|" + sessionId! }
    private var allMessages: [Msg] { store.chatMessages[listKey] ?? [] }
    private var shownMessages: [Msg] { Array(allMessages.suffix(visibleCount)) }
    var body: some View {
        ZStack {
            BgView(name: "bg-chat")
            VStack(spacing: 0) {
                if Theme.isWeChat {
                    ZStack {
                        VStack(spacing: 1) {
                            Text(title.isEmpty ? account.displayName : RelayStore.chineseName(title, fallback: account.displayName))
                                .font(.system(size: 17, weight: .semibold)).foregroundColor(Theme.ink).lineLimit(1)
                            if store.replying.contains(account.id) {
                                Text("对方正在输入…").font(.system(size: 11)).foregroundColor(Theme.muted)
                            }
                        }
                        HStack {
                            Button { dismiss() } label: {
                                Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold))
                                    .foregroundColor(Theme.ink).frame(width: 36, height: 36)
                            }
                            Spacer()
                            Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
                                .foregroundColor(Theme.ink).frame(width: 36, height: 36)
                        }
                    }
                    .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 10)
                    .background(Theme.wxBg)
                    .overlay(alignment: .bottom) { Divider().background(Theme.line) }
                } else {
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
                        Text(title.isEmpty ? account.displayName : RelayStore.chineseName(title, fallback: account.displayName)).font(.system(size: 17, weight: .bold))
                            .foregroundColor(Theme.ink)
                        Text(store.replying.contains(account.id) ? "正在回复…"
                             : (account.online ? "在线 · 中转常驻"  : "连接中…"))
                            .font(.system(size: 12)).foregroundColor(Theme.muted)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            if allMessages.count > visibleCount || (store.chatHasMore[listKey] ?? false) {
                                Button("查看更早消息") {
                                    if allMessages.count > visibleCount {
                                        visibleCount += 60
                                    } else {
                                        visibleCount += 60
                                        Task { await store.loadOlderChat(account, sessionId: sessionId) }
                                    }
                                }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Theme.cyan)
                                .padding(.vertical, 10)
                            }
                            ForEach(shownMessages) { m in
                                Bubble(msg: m, account: account, showName: false) { opt in
                                    atBottom = true
                                    Task { await store.sendChat(account, text: opt, image: nil, sessionId: sessionId) }
                                }.id(m.id)
                            }
                            ForEach(store.approvals.filter { $0.accountKey == account.id }) { c in
                                ApprovalCardView(card: c)
                            }
                            Color.clear.frame(height: 1).id("chat-bottom")
                                .onAppear { atBottom = true }
                                .onDisappear { atBottom = false }
                        }.padding(.horizontal, 16)
                    }
                    .onChange(of: (store.chatMessages[listKey]?.count ?? 0) * 100000
                        + (store.chatMessages[listKey]?.last?.text.count ?? 0)) { _, _ in
                        let last = store.chatMessages[listKey]?.last
                        guard atBottom || last?.role == "user" else { return }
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
                .padding(.horizontal, Theme.isWeChat ? 0 : 14).padding(.bottom, Theme.isWeChat ? 0 : 8).padding(.top, Theme.isWeChat ? 0 : 4)
            }
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .preferredColorScheme(Theme.scheme)
        .task {
            store.activeChat = (account, sessionId)
            await store.loadChat(account, sessionId: sessionId)
        }
        .onDisappear { store.activeChat = nil }
    }
    private var seed: Int { store.accounts.firstIndex { $0.id == account.id } ?? 0 }
}

struct GroupPage: View {
    @EnvironmentObject var store: RelayStore
    @State private var text = ""
    @State private var atBottom = true
    @State private var mention: RelayAccount?
    @State private var visibleCount = 60
    private var shownMessages: [Msg] { Array(store.groupMessages.suffix(visibleCount)) }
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
            .background(Theme.bg)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if store.groupMessages.isEmpty {
                            emptyRow(store.accounts.isEmpty ? "先去「账号」页添加账号"  : "发一句话，群里全部号同时回复")
                        }
                        if !store.groupMessages.isEmpty && (store.groupMessages.count > visibleCount || store.groupHasMore) {
                            Button("查看更早消息") {
                                if store.groupMessages.count > visibleCount {
                                    visibleCount += 60
                                } else {
                                    visibleCount += 60
                                    Task { await store.loadOlderGroupMessages() }
                                }
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.cyan)
                            .padding(.vertical, 10)
                        }
                        ForEach(shownMessages) { m in
                            Bubble(msg: m, account: store.accounts.first { $0.id == m.accountKey }) { opt in
                                atBottom = true
                                Task { await store.sendGroup(text: opt, mention: mention, image: nil) }
                            }
                                .id(m.id)
                        }
                        ForEach(store.approvals) { c in ApprovalCardView(card: c) }
                        Color.clear.frame(height: 1).id("group-bottom")
                            .onAppear { atBottom = true }
                            .onDisappear { atBottom = false }
                    }.padding(.horizontal, 16)
                }
                .onChange(of: store.groupMessages.count * 100000
                    + (store.groupMessages.last?.text.count ?? 0)) { _, _ in
                    guard atBottom || store.groupMessages.last?.role == "user" else { return }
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
            .padding(.horizontal, Theme.isWeChat ? 0 : 14).padding(.bottom, Theme.isWeChat ? 0 : 8).padding(.top, Theme.isWeChat ? 0 : 4)
        }
        .task { await store.loadGroupMessages(forceHistorySync: true) }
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
                        infoRow("中转服务器", "全部账号走中转，断线自动重连", "已连接")
                        Divider().background(Theme.line.opacity(0.5)).padding(.leading, 15)
                        infoRow("登录方式", "邮箱验证码登录，不存密码", "验证码")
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
                        Text("选择 \(RelayStore.chineseName(c.str("name"), fallback: "这个账号"))")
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
                                        .background(Theme.isWeChat ? AnyShapeStyle(Color(red:0.98,green:0.32,blue:0.32)) : AnyShapeStyle(Theme.grad)).clipShape(Capsule())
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
                        settingRow("刷新率", "自适应屏幕最高 \(UIScreen.main.maximumFramesPerSecond)Hz")
                        Divider().background(Theme.line.opacity(0.5)).padding(.leading, 15)
                        settingRow("通知", "批准卡、回复完成第一时间提醒")
                        Divider().background(Theme.line.opacity(0.5)).padding(.leading, 15)
                        VStack(alignment: .leading, spacing: 12) {
                            Text("外观主题").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.ink)
                            HStack(spacing: 10) {
                                ForEach([("white", "纯白"), ("lightblue", "浅蓝"), ("dark", "深色青蓝"), ("wechat", "微信")], id: \.0) { opt in
                                    Button { bgStyle = opt.0 } label: {
                                        VStack(spacing: 8) {
                                            RoundedRectangle(cornerRadius: 14)
                                                .fill(opt.0 == "dark"
                                                    ? LinearGradient(colors: [Color(red:0.02,green:0.10,blue:0.20),Color(red:0.05,green:0.35,blue:0.55)], startPoint: .top, endPoint: .bottom)
                                                    : opt.0 == "wechat"
                                                    ? LinearGradient(colors: [Color(red:0.93,green:0.93,blue:0.93),Color(red:0.58,green:0.93,blue:0.41)], startPoint: .top, endPoint: .bottom)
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
                Text("叠号Muse 2.2.8")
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
