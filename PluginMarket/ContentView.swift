import SwiftUI

enum Tab: String, CaseIterable {
    case recommend = "推荐"
    case all = "全部"
    case installed = "已装"
    case feed = "动态"
    var icon: String {
        switch self {
        case .recommend: return "sparkles"
        case .all: return "square.grid.2x2.fill"
        case .installed: return "checkmark.seal.fill"
        case .feed: return "bell.fill"
        }
    }
}

struct ContentView: View {
    @State private var store = Store()
    @State private var tab: Tab = .recommend
    @State private var splash = true
    @Namespace private var tabNS

    var body: some View {
        ZStack {
            Color(red: 0.96, green: 0.96, blue: 0.97).ignoresSafeArea()
            VStack(spacing: 0) {
                header
                ZStack {
                    page(.recommend) { RecommendView(store: store) }
                    page(.all) { AllView(store: store) }
                    page(.installed) { InstalledView(store: store) }
                    page(.feed) { FeedView(store: store) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack {
                Spacer()
                tabBar
            }
            if !store.toast.isEmpty {
                VStack {
                    Text(store.toast)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.6), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.12), radius: 14, y: 5)
                        .padding(.top, 54)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            if splash { splashView }
        }
        .task {
            store.loadBundled()
            await store.refresh()
            try? await Task.sleep(nanoseconds: 900_000_000)
            withAnimation(.easeOut(duration: 0.45)) { splash = false }
            // 停留时每 60 秒检查一次云端清单
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                await store.refresh()
            }
        }
    }

    @ViewBuilder
    private func page<Content: View>(_ t: Tab, @ViewBuilder content: () -> Content) -> some View {
        if tab == t {
            content()
                .transition(.opacity.combined(with: .offset(y: 8)))
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tab == .recommend ? "插件市场" : tab.rawValue)
                    .font(.system(size: 32, weight: .bold))
                HStack(spacing: 5) {
                    Circle().fill(store.syncing ? Color.orange : Color.green)
                        .frame(width: 7, height: 7)
                    Text(store.syncing ? "同步中…" : (store.lastSync.isEmpty ? "实时同步" : "已同步 \(store.lastSync)"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                Task { await store.refresh(announce: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.headline)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 0.5))
                    .rotationEffect(.degrees(store.syncing ? 360 : 0))
                    .animation(store.syncing ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: store.syncing)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 6)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases, id: \.self) { t in
                Button {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { tab = t }
                } label: {
                    VStack(spacing: 2) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: t.icon).font(.system(size: 19, weight: .semibold))
                            if t == .installed, let count = store.manifest?.installed.count, count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Color.red, in: Capsule())
                                    .offset(x: 14, y: -7)
                            }
                        }
                        Text(t.rawValue).font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(tab == t ? Color(red: 0, green: 0.44, blue: 0.89) : Color.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .background {
                        if tab == t {
                            Capsule().fill(.white.opacity(0.75))
                                .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
                                .matchedGeometryEffect(id: "tabPill", in: tabNS)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.65), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 20, y: 8)
        .padding(.horizontal, 22).padding(.bottom, 2)
        // 下移贴近屏幕底部：安全区约 34 + 2 - 14 ≈ 离底 22pt，留 Home 条间隙不贴死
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
                Text("901 个技能 · 实时同步").font(.subheadline).foregroundStyle(.white.opacity(0.85))
            }
        }
        .transition(.opacity)
    }
}

// MARK: - 通用卡片

struct SkillRow: View {
    var skill: Skill
    var categoryName: String
    var installed: Bool
    var onGet: () -> Void
    var onTap: () -> Void

    private var gradient: [Color] {
        let palettes: [[Color]] = [
            [.blue, .purple], [.orange, .pink], [.green, .teal], [.indigo, .blue],
            [.pink, .red], [.purple, .indigo], [.teal, .green], [.orange, .yellow]
        ]
        let idx = abs(skill.name.hashValue) % palettes.count
        return palettes[idx]
    }

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 13)
                .fill(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 50, height: 50)
                .overlay(
                    Text(String(skill.name.prefix(1)).uppercased())
                        .font(.title3.bold()).foregroundStyle(.white)
                )
            VStack(alignment: .leading, spacing: 3) {
                Text(skill.name).font(.headline).lineLimit(1)
                Text(skill.displayDesc).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text(categoryName).font(.caption2.weight(.semibold))
                    .foregroundStyle(Color(red: 0, green: 0.44, blue: 0.89))
            }
            Spacer()
            if installed {
                Text("已装").font(.caption.bold()).foregroundStyle(.green)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.green.opacity(0.12), in: Capsule())
            } else {
                Button("获取") { onGet() }
                    .font(.caption.bold())
                    .foregroundStyle(Color(red: 0, green: 0.44, blue: 0.89))
                    .padding(.horizontal, 16).padding(.vertical, 7)
                    .background(Color(red: 0, green: 0.44, blue: 0.89).opacity(0.12), in: Capsule())
                    .buttonStyle(PressStyle())
            }
        }
        .padding(13)
        .background(.white, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: 18))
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

struct SkillSheet: View {
    var skill: Skill
    var categoryName: String
    var installed: Bool
    var store: Store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(skill.name).font(.title2.bold())
                    Text(categoryName).font(.subheadline)
                        .foregroundStyle(Color(red: 0, green: 0.44, blue: 0.89))
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                }
            }
            if !skill.zh.isEmpty {
                Text(skill.zh).font(.body)
            }
            Text(skill.description).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            if installed {
                Label("已经装好了", systemImage: "checkmark.seal.fill")
                    .font(.headline).foregroundStyle(.green)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            } else {
                Button {
                    store.copyInstallPhrase(skill)
                    dismiss()
                } label: {
                    Text("获取（复制安装话术）").font(.headline).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(Color(red: 0, green: 0.44, blue: 0.89), in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(PressStyle())
            }
            if let url = URL(string: skill.githubURL) {
                Link("在 GitHub 查看", destination: url).font(.subheadline)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(22)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
