import SwiftUI
import UIKit

enum Tab: String, CaseIterable {
    case recommend = "推荐"
    case all = "全部"
    case imported = "导入区"
    case installed = "已装"
    case settings = "设置"
    var icon: String {
        switch self {
        case .recommend: return "star"
        case .all: return "square.grid.2x2"
        case .imported: return "tray.and.arrow.down"
        case .installed: return "checkmark.circle"
        case .settings: return "gearshape"
        }
    }
}

/// Space 版配色，深色跟随系统
struct Palette {
    var dark: Bool
    var bg: Color { dark ? .black : Color(red: 0.961, green: 0.961, blue: 0.969) }        // #f5f5f7
    var card: Color { dark ? Color(red: 0.11, green: 0.11, blue: 0.12) : .white }          // #1c1c1e
    var blue: Color { dark ? Color(red: 0.16, green: 0.59, blue: 1) : Color(red: 0, green: 0.443, blue: 0.89) } // #2997ff / #0071e3
    var getBg: Color { dark ? Color(red: 0.17, green: 0.17, blue: 0.18) : Color(red: 0.941, green: 0.941, blue: 0.961) } // #f0f0f5
    var text: Color { dark ? .white : Color(red: 0.11, green: 0.11, blue: 0.12) }
    var sub: Color { dark ? Color(red: 0.6, green: 0.6, blue: 0.62) : Color(red: 0.43, green: 0.43, blue: 0.45) }
}

struct ShareItem: Identifiable { var url: URL; var id: String { url.path } }

struct ContentView: View {
    @State private var store = Store()
    @State private var tab: Tab = .recommend
    @State private var splash = true
    @State private var showOnboarding = false
    @State private var keyboardVisible = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var pal: Palette { Palette(dark: scheme == .dark) }

    var body: some View {
        ZStack {
            pal.bg.ignoresSafeArea()
            glow
            VStack(spacing: 0) {
                if tab == .recommend { hero } else { pageHeader }
                // 单页切换，不叠四页：旧版 ZStack 叠加是重影叠字/空状态重复的来源
                currentPage
                .id(tab)
                .transaction { $0.animation = nil }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !keyboardVisible {
                VStack {
                    Spacer()
                    tabBar
                }
                .ignoresSafeArea(.keyboard, edges: .bottom)
            }
            if !store.toast.isEmpty {
                VStack {
                    Spacer()
                    Text(store.toast)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .background(Color.black.opacity(0.82), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.bottom, keyboardVisible ? 24 : 104)
                }
                .allowsHitTesting(false)
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .transition(.opacity)
            }
            if splash { splashView }
        }
        .alert("有新版本 \(store.appUpdate?.version ?? "")",
               isPresented: $store.showUpdateAlert) {
            Button("立即更新") { Task { await store.downloadUpdate() } }
            Button("稍后", role: .cancel) { store.dismissUpdate() }
        } message: {
            Text("\(store.appUpdate?.notes ?? "")\n下载后保存到「文件」，再用爱思助手签名安装（未签名 IPA 不能直接覆盖安装）。")
        }
        .sheet(item: Binding(get: { store.downloadedIPA.map { ShareItem(url: $0) } },
                             set: { if $0 == nil { store.downloadedIPA = nil } })) { item in
            ShareSheet(url: item.url)
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView(store: store, pal: pal)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillShowNotification)) { _ in keyboardVisible = true }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
        .task {
            FrameRateBooster.shared.start()
            store.loadBundled()
            await store.refresh()
            await store.refreshImported()
            await store.checkAppVersion()
            try? await Task.sleep(nanoseconds: 900_000_000)
            withAnimation(.easeOut(duration: 0.45)) { splash = false }
            if !store.onboarded { showOnboarding = true }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                await store.refresh()
            }
        }
    }

    @ViewBuilder
    private var currentPage: some View {
        switch tab {
        case .recommend: RecommendView(store: store, pal: pal) { switchTab(.all) }
        case .all: AllView(store: store, pal: pal)
        case .imported: ImportedView(store: store, pal: pal)
        case .installed: InstalledView(store: store, pal: pal)
        case .settings: SettingsView(store: store, pal: pal)
        }
    }

    private func switchTab(_ t: Tab) {
        // 切页不做位移动画：旧版 ZStack 四页叠加 + offset 过渡造成重影叠闪
        tab = t
    }

    private var pageHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(tab == .all ? "全部技能" : tab == .imported ? "导入区" : tab == .installed ? "已装技能" : "设置")
                .font(.system(size: 28, weight: .bold)).foregroundStyle(pal.text)
            if tab == .installed, store.paired {
                Text("\(store.installedCount) 个")
                    .font(.subheadline).foregroundStyle(pal.sub)
            }
            Spacer()
            Circle().fill(store.syncing ? Color.orange : Color.green).frame(width: 7, height: 7)
            Text(store.syncing ? "同步中…" : (store.lastSync.isEmpty ? "本地数据" : "已同步 \(store.lastSync)"))
                .font(.caption).foregroundStyle(pal.sub)
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 10)
    }

    private var glow: some View {
        // 径向渐变光晕代替大半径 blur（blur 每帧重算，是滚动卡顿来源）
        ZStack {
            RadialGradient(colors: [Color(red: 0.35, green: 0.55, blue: 1).opacity(pal.dark ? 0.20 : 0.22), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 420)
            RadialGradient(colors: [Color(red: 0.65, green: 0.4, blue: 1).opacity(pal.dark ? 0.16 : 0.18), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 380)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var dateEyebrow: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        return f.string(from: Date())
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(dateEyebrow).font(.caption.weight(.semibold)).foregroundStyle(pal.sub)
                Circle().fill(store.syncing ? Color.orange : Color.green).frame(width: 7, height: 7)
                Text(store.syncing ? "同步中…" : (store.lastSync.isEmpty ? "本地数据" : "已同步 \(store.lastSync)"))
                    .font(.caption).foregroundStyle(pal.sub)
                Spacer()
                Button {
                    Task { await store.refresh(announce: true) }
                } label: {
                    Image(systemName: "arrow.clockwise").font(.subheadline.weight(.semibold))
                        .foregroundStyle(pal.blue)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.5), lineWidth: 0.5))
                        .rotationEffect(.degrees(store.syncing ? 360 : 0))
                        .animation(store.syncing && !reduceMotion ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: store.syncing)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("刷新同步")
            }
            Text("给 Muse").font(.system(size: 34, weight: .bold)).foregroundStyle(pal.text)
            Text("装点新本事").font(.system(size: 34, weight: .bold)).foregroundStyle(pal.blue)
                .padding(.top, -6)
            Text("\(store.skills.count + store.imported.count) 个技能，点「获取」复制话术发给你的 Muse 就行。")
                .font(.subheadline).foregroundStyle(pal.sub)
            HStack(spacing: 8) {
                statPill("\(store.skills.count)", "原创")
                if store.importedLoaded { statPill("\(store.imported.count)", "导入") }
                statPill("\(store.manifest?.categories.count ?? 31)", "个分类")
                if store.paired {
                    statPill("\(store.installedCount)", "已装")
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 10)
    }

    private func statPill(_ value: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(value).font(.subheadline.weight(.bold)).foregroundStyle(pal.text)
            Text(label).font(.caption).foregroundStyle(pal.sub)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 0.5))
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases, id: \.self) { t in
                Button {
                    switchTab(t)
                } label: {
                    VStack(spacing: 2) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: t.icon).font(.system(size: 20, weight: .regular))
                            if t == .installed, store.paired, store.installedCount > 0 {
                                Text("\(store.installedCount)")
                                    .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Color.red, in: Capsule())
                                    .offset(x: 14, y: -7)
                            }
                        }
                        Text(t.rawValue).font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(tab == t ? pal.blue : pal.sub)
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .background {
                        if tab == t {
                            Capsule().fill(pal.blue.opacity(0.13))
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.rawValue)
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.55), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 20, y: 8)
        .padding(.horizontal, 22).padding(.bottom, 2)
        // Tab 栏下移贴近屏幕底部，留 Home 条间隙不贴死
        .offset(y: 14)
    }

    private var splashView: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0, green: 0.44, blue: 0.89), Color(red: 0.35, green: 0.34, blue: 0.84)],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: 64)).foregroundStyle(.white)
                Text("插件市场").font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
                Text("全部技能 · 实时同步").font(.subheadline).foregroundStyle(.white.opacity(0.85))
            }
        }
        .transition(.opacity)
    }
}

// MARK: - 通用卡片

/// 10 组固定配色，确定性哈希（不用每次启动都变的 hashValue）
func skillPalette(_ name: String) -> [Color] {
    let palettes: [[Color]] = [
        [Color(red: 0, green: 0.44, blue: 0.89), Color(red: 0.35, green: 0.34, blue: 0.84)],
        [Color(red: 1, green: 0.58, blue: 0), Color(red: 1, green: 0.18, blue: 0.33)],
        [Color(red: 0.2, green: 0.78, blue: 0.35), Color(red: 0, green: 0.78, blue: 0.75)],
        [Color(red: 0.35, green: 0.34, blue: 0.84), Color(red: 0, green: 0.48, blue: 1)],
        [Color(red: 1, green: 0.18, blue: 0.33), Color(red: 1, green: 0.23, blue: 0.19)],
        [Color(red: 0.69, green: 0.32, blue: 0.87), Color(red: 0.35, green: 0.34, blue: 0.84)],
        [Color(red: 0, green: 0.78, blue: 0.75), Color(red: 0.2, green: 0.78, blue: 0.35)],
        [Color(red: 1, green: 0.58, blue: 0), Color(red: 1, green: 0.8, blue: 0)],
        [Color(red: 0, green: 0.64, blue: 0.79), Color(red: 0, green: 0.44, blue: 0.89)],
        [Color(red: 0.95, green: 0.4, blue: 0.65), Color(red: 0.69, green: 0.32, blue: 0.87)],
    ]
    let h = name.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
    return palettes[abs(h) % palettes.count]
}

struct SkillIcon: View {
    var name: String
    var size: CGFloat = 58
    var store: Store

    var body: some View {
        Group {
            if let img = store.image("icon-\(name)") {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: size * 0.28)
                    .fill(LinearGradient(colors: skillPalette(name),
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(
                        Text(String(name.prefix(1)).uppercased())
                            .font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.white)
                    )
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.28))
    }
}

struct SkillRow: View {
    var skill: Skill
    var categoryName: String
    var installed: Bool
    var store: Store
    var pal: Palette
    var onGet: () -> Void
    var onTap: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            SkillIcon(name: skill.name, store: store)
            VStack(alignment: .leading, spacing: 2) {
                Text(skill.name).font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(pal.text).lineLimit(1)
                Text(categoryName).font(.system(size: 13)).foregroundStyle(pal.sub).lineLimit(1)
                Text(store.displayDescription(skill)).font(.system(size: 13.5)).foregroundStyle(pal.sub).lineLimit(2)
            }
            Spacer(minLength: 6)
            VStack(spacing: 3) {
                if installed {
                    Text("已安装").font(.caption.weight(.semibold)).foregroundStyle(pal.sub)
                        .frame(width: 72, height: 34)
                        .background(pal.getBg, in: Capsule())
                } else {
                    Button("获取") { onGet() }
                        .font(.caption.weight(.bold)).foregroundStyle(pal.blue)
                        .frame(width: 72, height: 34)
                        .background(pal.getBg, in: Capsule())
                        .contentShape(Capsule())
                        .buttonStyle(PressStyle())
                    Text("免费").font(.caption2).foregroundStyle(pal.sub)
                }
            }
        }
        .padding(14)
        .background(pal.card, in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(pal.dark ? 0.25 : 0.04), radius: 5, y: 1)
        .contentShape(RoundedRectangle(cornerRadius: 24))
        .onTapGesture { onTap() }
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// 删除确认弹窗：毛玻璃大圆角，取消/确认删除等宽对齐
struct DeleteConfirmView: View {
    var title: String
    var name: String
    var pal: Palette
    var onCancel: () -> Void
    var onConfirm: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(pal.dark ? 0.55 : 0.32).ignoresSafeArea()
                .onTapGesture { onCancel() }
            VStack(spacing: 14) {
                Image(systemName: "trash.fill")
                    .font(.system(size: 26)).foregroundStyle(.red)
                    .frame(width: 60, height: 60)
                    .background(Color.red.opacity(0.12), in: Circle())
                Text("删除这个技能？").font(.headline).foregroundStyle(pal.text)
                Text("「\(title)」\(name)\n确认后复制删除话术，粘贴发给你的 Muse 就行。")
                    .font(.subheadline).foregroundStyle(pal.sub)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("取消") { onCancel() }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(pal.text)
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .background(pal.getBg, in: Capsule())
                        .contentShape(Capsule())
                        .buttonStyle(PressStyle())
                    Button("确认删除") { onConfirm() }
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .background(Color.red, in: Capsule())
                        .contentShape(Capsule())
                        .buttonStyle(PressStyle())
                }
            }
            .padding(22)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 28).fill(pal.card)
                    LinearGradient(colors: [Color.red.opacity(pal.dark ? 0.16 : 0.08), .clear],
                                   startPoint: .top, endPoint: .center)
                        .clipShape(RoundedRectangle(cornerRadius: 28))
                }
            )
            .overlay(RoundedRectangle(cornerRadius: 28)
                .strokeBorder(pal.dark ? .white.opacity(0.14) : .black.opacity(0.06), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
            .padding(.horizontal, 36)
            .transition(.scale(scale: 0.92).combined(with: .opacity))
        }
    }
}

struct SkillSheet: View {
    var skill: Skill
    var categoryName: String
    var installed: Bool
    var store: Store
    var pal: Palette
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    private var sourceText: String {
        if skill.isImported, let src = skill.source, !src.isEmpty { return src }
        return "awesome-muse-skills"
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                // 顶部：返回 + 分类（照预览样机）
                HStack {
                    Button { dismiss() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(.subheadline.bold())
                            Text("返回").font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(pal.blue).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Text(categoryName).font(.subheadline.weight(.semibold))
                        .foregroundStyle(pal.sub).lineLimit(1)
                    Spacer()
                    Color.clear.frame(width: 52, height: 1)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 14) {
                            SkillIcon(name: skill.name, size: 76, store: store)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(skill.name).font(.title2.bold()).foregroundStyle(pal.text)
                                Text("\(categoryName) · \(sourceText)")
                                    .font(.subheadline).foregroundStyle(pal.sub).lineLimit(2)
                                if let lic = skill.license, !lic.isEmpty {
                                    Text("许可证：\(lic)").font(.caption).foregroundStyle(pal.sub)
                                }
                            }
                            Spacer()
                        }
                        if installed {
                            Button {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { confirmDelete = true }
                            } label: {
                                Text("已安装 · 删除这个技能").font(.headline).foregroundStyle(.red)
                                    .frame(maxWidth: .infinity).frame(height: 52)
                                    .background(Color.red.opacity(0.1), in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(PressStyle())
                        } else {
                            Button {
                                store.copyInstallPhrase(skill)
                                dismiss()
                            } label: {
                                Text("获取这个技能").font(.headline).foregroundStyle(.white)
                                    .frame(maxWidth: .infinity).frame(height: 52)
                                    .background(pal.blue, in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(PressStyle())
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("简介").font(.headline).foregroundStyle(pal.text)
                            Text(store.displayDescription(skill))
                                .font(.body).foregroundStyle(pal.text)
                        }
                        Divider()
                        SkillDetailContent(skill: skill, store: store, pal: pal)
                        if let url = URL(string: skill.githubURL) {
                            Link(destination: url) {
                                Text("GitHub 原文").font(.headline).foregroundStyle(pal.text)
                                    .frame(maxWidth: .infinity).frame(height: 50)
                                    .background(pal.getBg, in: Capsule())
                                    .contentShape(Capsule())
                            }
                        }
                        Color.clear.frame(height: 24)
                    }
                    .padding(.horizontal, 20).padding(.bottom, 20)
                }
            }
            if confirmDelete {
                DeleteConfirmView(title: skill.name, name: "", pal: pal,
                                  onCancel: { withAnimation { confirmDelete = false } },
                                  onConfirm: {
                                      confirmDelete = false
                                      store.copyDeletePhrase(name: skill.name, title: skill.name)
                                      dismiss()
                                  })
            }
        }
        .background(pal.bg)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}
