import SwiftUI

struct RecommendView: View {
    var store: Store
    var pal: Palette
    var goAll: () -> Void
    @State private var selected: Skill?
    @State private var showHowTo = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                featured
                HStack {
                    Text("为你推荐").font(.title3.bold()).foregroundStyle(pal.text)
                    Spacer()
                    Text("\(store.recommendedSkills.count) 个").font(.caption).foregroundStyle(pal.sub)
                }
                .padding(.top, 2)
                ForEach(store.recommendedSkills) { skill in
                    SkillRow(skill: skill,
                             categoryName: store.categoryName(skill.category),
                             installed: store.isInstalled(skill),
                             store: store, pal: pal,
                             onGet: { store.copyInstallPhrase(skill) },
                             onTap: { selected = skill })
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await store.refresh(announce: true) }
        .sheet(item: $selected) { skill in
            SkillSheet(skill: skill,
                       categoryName: store.categoryName(skill.category),
                       installed: store.isInstalled(skill),
                       store: store, pal: pal)
        }
        .sheet(isPresented: $showHowTo) {
            HowToSheet(store: store, pal: pal)
        }
    }

    private var featured: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("精选").font(.caption.bold()).foregroundStyle(.white.opacity(0.85))
            Text("\(store.skills.count) 个技能").font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
            Text("31 个中文分类 · 中文搜索 · 每天自动更新")
                .font(.subheadline).foregroundStyle(.white.opacity(0.9))
            HStack(spacing: 10) {
                Button { goAll() } label: {
                    Text("逛全部 \(store.skills.count) 个技能").font(.subheadline.weight(.bold))
                        .foregroundStyle(Color(red: 0.1, green: 0.15, blue: 0.6))
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(.white, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                Button { showHowTo = true } label: {
                    Text("使用方法").font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(.white.opacity(0.22), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.5), lineWidth: 0.5))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(
            LinearGradient(colors: [Color(red: 0.23, green: 0.17, blue: 0.84),
                                    Color(red: 0, green: 0.44, blue: 0.89),
                                    Color(red: 0, green: 0.64, blue: 0.78)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 28)
        )
        .shadow(color: Color(red: 0, green: 0.44, blue: 0.89).opacity(0.35), radius: 16, y: 8)
    }
}

struct AllView: View {
    var store: Store
    var pal: Palette
    @State private var query = ""
    @State private var category = ""
    @State private var page = 0
    @State private var selected: Skill?
    @FocusState private var searchFocused: Bool
    private let pageSize = 24

    private var categoryList: [(String, String, Int)] {
        let counts = Dictionary(grouping: store.skills, by: \.category).mapValues(\.count)
        return counts.map { (key, count) in
            (key, store.categoryName(key), count)
        }.sorted { $0.2 > $1.2 }
    }

    private var filtered: [Skill] {
        var list = store.skills
        if !category.isEmpty { list = list.filter { $0.category == category } }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            let mapped = store.manifest?.keywords[q] ?? ""
            list = list.filter { skill in
                let hay = "\(skill.name) \(skill.description) \(skill.zh) \(store.categoryName(skill.category))".lowercased()
                if hay.contains(q) { return true }
                if !mapped.isEmpty {
                    return mapped.split(separator: " ").contains { hay.contains($0.lowercased()) }
                }
                return false
            }
        }
        return list
    }

    private var pageCount: Int { max(1, Int(ceil(Double(filtered.count) / Double(pageSize)))) }
    private var pageItems: [Skill] {
        let start = min(page, pageCount - 1) * pageSize
        return Array(filtered.dropFirst(start).prefix(pageSize))
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(pal.sub)
                TextField("搜索技能", text: $query)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .onSubmit { searchFocused = false }
                    .autocorrectionDisabled()
                    .foregroundStyle(pal.text)
                    .onChange(of: query) { page = 0 }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(pal.sub)
                    }
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 48)
            .background(pal.getBg, in: Capsule())
            .padding(.horizontal, 16)

            // 分类横向胶囊按键：选中后还能点别的分类，整块可点
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    categoryChip(title: "全部", count: store.skills.count, slug: "")
                    ForEach(categoryList, id: \.0) { item in
                        categoryChip(title: item.1, count: item.2, slug: item.0)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }
            HStack {
                Text(category.isEmpty ? "全部分类" : store.categoryName(category))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(pal.text)
                Spacer()
                Text("共 \(filtered.count) 个技能，第 \(min(page, pageCount - 1) + 1)/\(pageCount) 页")
                    .font(.caption).foregroundStyle(pal.sub)
            }
            .padding(.horizontal, 16)

            if filtered.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.largeTitle).foregroundStyle(pal.sub)
                    Text("没找到，换个词试试").foregroundStyle(pal.sub)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(pageItems) { skill in
                            SkillRow(skill: skill,
                                     categoryName: store.categoryName(skill.category),
                                     installed: store.isInstalled(skill),
                                     store: store, pal: pal,
                                     onGet: { store.copyInstallPhrase(skill) },
                                     onTap: { selected = skill })
                        }
                        pager
                        Color.clear.frame(height: 96)
                    }
                    .padding(.horizontal, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await store.refresh(announce: true) }
            }
        }
        .transaction { $0.animation = nil }
        .animation(nil, value: category)
        .animation(nil, value: page)
        .animation(nil, value: query)
        .sheet(item: $selected) { skill in
            SkillSheet(skill: skill,
                       categoryName: store.categoryName(skill.category),
                       installed: store.isInstalled(skill),
                       store: store, pal: pal)
        }
    }

    private func categoryChip(title: String, count: Int, slug: String) -> some View {
        let selectedChip = category == slug
        return Button {
            searchFocused = false
            var t = Transaction(); t.animation = nil
            withTransaction(t) { category = slug; page = 0 }
        } label: {
            HStack(spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold))
                Text("\(count)")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(selectedChip ? Color.white.opacity(0.25) : pal.getBg,
                                in: Capsule())
            }
            .foregroundStyle(selectedChip ? .white : pal.text)
            .padding(.horizontal, 14).frame(height: 38)
            .background(selectedChip ? pal.blue : pal.card, in: Capsule())
            .overlay(Capsule().strokeBorder(
                selectedChip ? Color.clear : (pal.dark ? .white.opacity(0.14) : .black.opacity(0.06)),
                lineWidth: 0.5))
            .shadow(color: .black.opacity(selectedChip ? 0.12 : 0.04), radius: 5, y: 2)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)分类，\(count)个技能")
    }

    private var pager: some View {
        HStack(spacing: 18) {
            Button("上一页") { page = max(0, page - 1) }
                .contentShape(Capsule())
                .disabled(page <= 0)
                .opacity(page <= 0 ? 0.35 : 1)
            Text("\(min(page, pageCount - 1) + 1) / \(pageCount)").font(.subheadline.bold())
                .foregroundStyle(pal.text)
            Button("下一页") { page = min(pageCount - 1, page + 1) }
                .contentShape(Capsule())
                .disabled(page >= pageCount - 1)
                .opacity(page >= pageCount - 1 ? 0.35 : 1)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(pal.blue)
        .padding(.horizontal, 22).padding(.vertical, 11)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 0.5))
    }
}

struct InstalledView: View {
    var store: Store
    var pal: Palette
    @State private var deleting: InstalledSkill?

    var body: some View {
        ZStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    if store.paired {
                        HStack(spacing: 6) {
                            Circle().fill(Color.green).frame(width: 8, height: 8)
                            Text("已连上你的 Muse · 装了新技能这里自动更新")
                                .font(.caption).foregroundStyle(pal.sub)
                            Spacer()
                        }
                    }
                    // 公告（原动态页并入已装顶部）
                    ForEach(store.paired ? (store.manifest?.pages ?? []) : []) { page in
                        VStack(alignment: .leading, spacing: 6) {
                            Label(page.title, systemImage: "megaphone")
                                .font(.headline).foregroundStyle(pal.blue)
                            Text(page.body).font(.subheadline).foregroundStyle(pal.sub)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(pal.card, in: RoundedRectangle(cornerRadius: 24))
                        .shadow(color: .black.opacity(pal.dark ? 0.3 : 0.05), radius: 8, y: 2)
                    }
                    if store.paired, let installed = store.manifest?.installed, !installed.isEmpty {
                        ForEach(installed) { item in installedRow(item) }
                    } else if !store.paired {
                        VStack(spacing: 12) {
                            Image(systemName: "link").font(.largeTitle).foregroundStyle(pal.sub)
                            Text("还没连上你的 Muse").font(.headline).foregroundStyle(pal.text)
                            Text("填入配对码后，这里才显示你 Muse 账号装了多少个技能。\n去「怎么装」页连上，配对码找你的 Muse 要。")
                                .font(.subheadline).foregroundStyle(pal.sub)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 60)
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "tray").font(.largeTitle).foregroundStyle(pal.sub)
                            Text("还没装技能").foregroundStyle(pal.sub)
                            Text("去「推荐」或「全部」点获取，复制话术发给你的 Muse。")
                                .font(.caption).foregroundStyle(pal.sub)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 60)
                    }
                    if store.paired, let feed = store.manifest?.feed, !feed.isEmpty {
                        Text("安装记录").font(.title3.bold()).foregroundStyle(pal.text)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                        ForEach(feed) { item in
                            HStack(alignment: .top, spacing: 12) {
                                VStack(spacing: 0) {
                                    Circle().fill(pal.blue).frame(width: 10, height: 10)
                                    Rectangle().fill(Color.gray.opacity(0.25)).frame(width: 2)
                                        .frame(maxHeight: .infinity)
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.date).font(.caption).foregroundStyle(pal.sub)
                                    Text(item.title).font(.headline).foregroundStyle(pal.text)
                                    Text(item.body).font(.subheadline).foregroundStyle(pal.sub)
                                }
                                .padding(.bottom, 14)
                                Spacer()
                            }
                        }
                    }
                    Color.clear.frame(height: 96)
                }
                .padding(.horizontal, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await store.refresh(announce: true) }

            if let item = deleting {
                DeleteConfirmView(title: item.title, name: item.name, pal: pal,
                                  onCancel: { withAnimation { deleting = nil } },
                                  onConfirm: {
                                      deleting = nil
                                      store.copyDeletePhrase(name: item.name, title: item.title)
                                  })
            }
        }
    }

    private func installedRow(_ item: InstalledSkill) -> some View {
        HStack(spacing: 12) {
            SkillIcon(name: item.name, store: store)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(pal.text).lineLimit(1)
                Text(item.name).font(.system(size: 13)).foregroundStyle(pal.sub).lineLimit(1)
                Text(item.description).font(.system(size: 13.5)).foregroundStyle(pal.sub).lineLimit(2)
            }
            Spacer(minLength: 6)
            // 已安装与删除等宽同高、右边缘对齐
            VStack(spacing: 8) {
                Text("已安装").font(.caption.weight(.semibold)).foregroundStyle(pal.sub)
                    .frame(width: 88, height: 44)
                    .background(pal.getBg, in: Capsule())
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { deleting = item }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "trash").font(.caption.weight(.bold))
                        Text("删除").font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.red)
                    .frame(width: 88, height: 44)
                    .background(Color.red.opacity(0.1), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("删除 \(item.title)")
            }
        }
        .padding(14)
        .background(pal.card, in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(pal.dark ? 0.3 : 0.05), radius: 8, y: 2)
    }
}

struct HowToSheet: View {
    var store: Store
    var pal: Palette
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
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
                Text("使用方法").font(.headline).foregroundStyle(pal.text)
                Spacer()
                Color.clear.frame(width: 52, height: 1)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            HowToView(store: store, pal: pal)
        }
        .background(pal.bg)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

struct HowToView: View {
    var store: Store
    var pal: Palette
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                step(1, "挑技能", "在「推荐」或「全部」里逛，中文搜索也行，比如搜「视频」。")
                step(2, "点获取", "点技能卡上的「获取」，安装话术自动复制好。")
                step(3, "发给你的 Muse", "把话术粘贴发给你的 Muse，他先看内容、用中文讲清，你点头他再装。")
                step(4, "已装自动更新", "装好后「已装」列表自动同步，不用重装 App。不要的技能在已装里点删除，复制话术发给 Muse。")

                ConnectCard(store: store, pal: pal)

                Text("市场数据每天自动从 GitHub 抓最新，App 打开就是新的。")
                    .font(.caption).foregroundStyle(pal.sub)
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, 16)
        }
        .refreshable { await store.refresh(announce: true) }
    }

    private func step(_ n: Int, _ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.headline.bold()).foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(pal.blue, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(pal.text)
                Text(body).font(.subheadline).foregroundStyle(pal.sub)
            }
            Spacer()
        }
        .padding(16)
        .background(pal.card, in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(pal.dark ? 0.3 : 0.05), radius: 8, y: 2)
    }
}

/// 连接卡：配对码说明、生成话术复制、填码配对、解除配对
struct ConnectCard: View {
    var store: Store
    var pal: Palette
    @State private var codeText = ""
    @State private var pairing = false
    @State private var confirmUnpair = false
    @FocusState private var codeFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("连上你自己的 Muse").font(.headline).foregroundStyle(pal.text)
            if store.paired {
                HStack(spacing: 8) {
                    Circle().fill(Color.green).frame(width: 8, height: 8)
                    Text("已配对 · 配对码 \(store.pairCode)").font(.subheadline.weight(.semibold)).foregroundStyle(pal.text)
                }
                Text("已装列表显示你 Muse 账号的技能，装/删自动同步。配对一直保存在 App 里，杀后台重开不用再填。")
                    .font(.subheadline).foregroundStyle(pal.sub)
                Button { confirmUnpair = true } label: {
                    Text("解除配对").font(.subheadline.weight(.semibold)).foregroundStyle(.red)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(Color.red.opacity(0.1), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
            } else {
                Text("这个 App 不锁账号：谁装就连谁自己的 Muse，填入配对码后才显示你账号装了多少个技能。")
                    .font(.subheadline).foregroundStyle(pal.sub)
                Text("配对码怎么来：点下面按钮复制话术，粘贴发给你的 Muse，他会生成一个 8 位配对码给你，填进来就行。")
                    .font(.subheadline).foregroundStyle(pal.sub)
                Button {
                    store.copyPairPhrase()
                } label: {
                    Label("复制话术，找 Muse 要配对码", systemImage: "doc.on.doc")
                        .font(.subheadline.weight(.bold)).foregroundStyle(pal.blue)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(pal.getBg, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                TextField("填入 8 位配对码", text: $codeText)
                    .focused($codeFocused)
                    .submitLabel(.done)
                    .onSubmit { codeFocused = false }
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                    .font(.headline.monospaced())
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).frame(height: 50)
                    .background(pal.getBg, in: Capsule())
                Button(pairing ? "连接中…" : "配对并同步") {
                    codeFocused = false
                    pairing = true
                    Task {
                        _ = await store.pair(code: codeText)
                        pairing = false
                    }
                }
                .font(.headline).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 50)
                .background(pal.blue, in: Capsule())
                .contentShape(Capsule())
                .buttonStyle(PressStyle())
                .disabled(pairing || codeText.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(codeText.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
                Text("配对后一直保存在 App 里，不用每次重填；想断开随时在这一页解除配对。")
                    .font(.caption).foregroundStyle(pal.sub)
            }
        }
        .padding(16)
        .background(pal.card, in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(pal.dark ? 0.3 : 0.05), radius: 8, y: 2)
        .confirmationDialog("解除配对？", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("解除配对", role: .destructive) { store.unpair() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("解除后已装列表不再显示，重新填配对码可再连上。")
        }
    }
}

struct OnboardingView: View {
    var store: Store
    var pal: Palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: 44)).foregroundStyle(pal.blue)
                Text("连上你自己的 Muse").font(.title2.bold()).foregroundStyle(pal.text)
                Text("谁装就连谁自己的 Muse。填入配对码后，已装页才显示你账号装了多少个技能；不填也能先逛市场。")
                    .font(.subheadline).foregroundStyle(pal.sub)
                ConnectCard(store: store, pal: pal)
                Button("先逛逛，稍后再连") {
                    store.onboarded = true
                    dismiss()
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(pal.text)
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(pal.getBg, in: Capsule())
                .contentShape(Capsule())
                .buttonStyle(PressStyle())
            }
            .padding(24)
        }
        .background(pal.bg)
        .onChange(of: store.paired) { _, paired in if paired { dismiss() } }
    }
}

// MARK: - 导入区（2560 云端拉取，不塞包）

struct ImportedView: View {
    var store: Store
    var pal: Palette
    @State private var query = ""
    @State private var group = ""
    @State private var page = 0
    @State private var selected: Skill?
    @FocusState private var searchFocused: Bool
    private let pageSize = 24

    private var groupList: [(String, Int)] {
        let counts = Dictionary(grouping: store.imported) {
            store.importedCategoryName($0.category)
        }.mapValues(\.count)
        return counts.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }
    }
    private var filtered: [Skill] {
        var list = store.imported
        if !group.isEmpty {
            list = list.filter { store.importedCategoryName($0.category) == group }
        }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            list = list.filter {
                "\($0.name) \($0.description) \(store.importedDescZh[$0.id] ?? "") \(store.importedCategoryName($0.category)) \($0.source ?? "")"
                    .lowercased().contains(q)
            }
        }
        return list
    }
    private var pageCount: Int { max(1, Int(ceil(Double(filtered.count) / Double(pageSize)))) }
    private var pageItems: [Skill] {
        let start = min(page, pageCount - 1) * pageSize
        return Array(filtered.dropFirst(start).prefix(pageSize))
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(pal.sub)
                TextField("搜索导入技能", text: $query)
                    .focused($searchFocused).submitLabel(.search)
                    .onSubmit { searchFocused = false }
                    .autocorrectionDisabled().foregroundStyle(pal.text)
                    .onChange(of: query) { page = 0 }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(pal.sub)
                    }
                }
            }
            .padding(.horizontal, 16).frame(height: 48)
            .background(pal.getBg, in: Capsule()).padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(title: "全部", count: store.imported.count, value: "")
                    ForEach(groupList, id: \.0) { item in
                        chip(title: item.0, count: item.1, value: item.0)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 2)
            }
            HStack {
                Text(group.isEmpty ? "全部分类" : group)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(pal.text)
                Spacer()
                Text(store.importedLoading ? "拉取中…" :
                     "共 \(filtered.count) 个，第 \(min(page, pageCount - 1) + 1)/\(pageCount) 页")
                    .font(.caption).foregroundStyle(pal.sub)
            }
            .padding(.horizontal, 16)

            if store.imported.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    if store.importedLoading { ProgressView() }
                    Text(store.importedLoading ? "正在拉取导入区…" : "导入区还没拉到，下拉刷新试试")
                        .foregroundStyle(pal.sub)
                }
                Spacer()
            } else if filtered.isEmpty {
                Spacer()
                Text("没找到，换个词试试").foregroundStyle(pal.sub)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(pageItems) { skill in
                            SkillRow(skill: skill,
                                     categoryName: store.importedCategoryName(skill.category),
                                     installed: store.isInstalled(skill),
                                     store: store, pal: pal,
                                     onGet: { store.copyInstallPhrase(skill) },
                                     onTap: { selected = skill })
                        }
                        pager
                        Color.clear.frame(height: 96)
                    }
                    .padding(.horizontal, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await store.refreshImported() }
            }
        }
        .transaction { $0.animation = nil }
        .animation(nil, value: group)
        .animation(nil, value: page)
        .animation(nil, value: query)
        .task {
            if !store.importedLoaded { await store.refreshImported() }
            await store.fetchImportedDescZh(for: pageItems)
        }
        .onChange(of: pageItems.map(\.id)) { _, _ in
            Task { await store.fetchImportedDescZh(for: pageItems) }
        }
        .sheet(item: $selected) { skill in
            SkillSheet(skill: skill,
                       categoryName: store.importedCategoryName(skill.category),
                       installed: store.isInstalled(skill),
                       store: store, pal: pal)
        }
    }

    private func chip(title: String, count: Int, value: String) -> some View {
        let sel = group == value
        return Button {
            searchFocused = false
            var t = Transaction(); t.animation = nil
            withTransaction(t) { group = value; page = 0 }
        } label: {
            HStack(spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold))
                Text("\(count)").font(.caption2.weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(sel ? Color.white.opacity(0.25) : pal.getBg, in: Capsule())
            }
            .foregroundStyle(sel ? .white : pal.text)
            .padding(.horizontal, 14).frame(height: 38)
            .background(sel ? pal.blue : pal.card, in: Capsule())
            .overlay(Capsule().strokeBorder(
                sel ? Color.clear : (pal.dark ? .white.opacity(0.14) : .black.opacity(0.06)),
                lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)分类，\(count)个技能")
    }

    private var pager: some View {
        HStack(spacing: 18) {
            Button("上一页") { page = max(0, page - 1) }
                .disabled(page <= 0).opacity(page <= 0 ? 0.35 : 1)
            Text("\(min(page, pageCount - 1) + 1) / \(pageCount)")
                .font(.subheadline.bold()).foregroundStyle(pal.text)
            Button("下一页") { page = min(pageCount - 1, page + 1) }
                .disabled(page >= pageCount - 1).opacity(page >= pageCount - 1 ? 0.35 : 1)
        }
        .font(.subheadline.weight(.semibold)).foregroundStyle(pal.blue)
        .padding(.horizontal, 22).padding(.vertical, 11)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 0.5))
    }
}

// MARK: - 设置（苹果风列表；怎么装与连接也放这里，Tab 不挤）

struct SettingsView: View {
    var store: Store
    var pal: Palette
    @State private var checking = false

    private let repoURL = "https://github.com/Taboio/plugin-market-ios"
    private let upstreamURL = "https://github.com/aicodedecode/awesome-muse-skills"

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                section("软件") {
                    row(icon: "info.circle", title: "当前版本",
                        value: "\(store.currentVersion) (build \(store.currentBuild))")
                    divider
                    Button {
                        checking = true
                        Task { await store.checkAppVersion(manual: true); checking = false }
                    } label: {
                        HStack(spacing: 12) {
                            iconBadge("arrow.down.circle")
                            Text(checking ? "检查中…" : "检查更新").foregroundStyle(pal.text)
                            Spacer()
                            if let u = store.appUpdate {
                                Text("有新版 \(u.version)").font(.subheadline)
                                    .foregroundStyle(.red)
                            }
                            Image(systemName: "chevron.right").font(.caption.bold())
                                .foregroundStyle(pal.sub)
                        }
                        .padding(.vertical, 4).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if let u = store.appUpdate {
                        divider
                        Text("新版 \(u.version)：\(u.notes)\n下载后保存到「文件」，再用爱思助手签名安装（未签名 IPA 不能直接覆盖安装）。")
                            .font(.caption).foregroundStyle(pal.sub)
                        Button(store.downloadingUpdate ? "下载中…" : "立即下载新版 IPA") {
                            Task { await store.downloadUpdate() }
                        }
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(pal.blue, in: Capsule()).contentShape(Capsule())
                        .buttonStyle(PressStyle()).disabled(store.downloadingUpdate)
                    }
                }

                section("数据") {
                    row(icon: "square.grid.2x2", title: "原创技能", value: "\(store.skills.count) 个")
                    divider
                    row(icon: "tray.and.arrow.down", title: "导入区技能",
                        value: store.importedLoaded ? "\(store.imported.count) 个" : "打开导入区拉取")
                    divider
                    row(icon: "checkmark.circle", title: "已装技能",
                        value: store.paired ? "\(store.installedCount) 个" : "未配对")
                    divider
                    linkRow(icon: "link", title: "数据来源", value: "awesome-muse-skills",
                            url: upstreamURL)
                }

                section("仓库") {
                    linkRow(icon: "chevron.left.forwardslash.chevron.right",
                            title: "GitHub 仓库", value: "Taboio/plugin-market-ios", url: repoURL)
                    divider
                    Button {
                        store.copyText(repoURL, toast: "仓库地址已复制")
                    } label: {
                        HStack(spacing: 12) {
                            iconBadge("doc.on.doc")
                            Text("复制仓库地址").foregroundStyle(pal.text)
                            Spacer()
                        }
                        .padding(.vertical, 4).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Text("怎么装").font(.headline).foregroundStyle(pal.text)
                step(1, "挑技能", "在「推荐」「全部」或「导入区」里逛，中文搜索也行。")
                step(2, "点获取", "点技能卡上的「获取」，安装话术自动复制好。")
                step(3, "发给你的 Muse", "把话术粘贴发给你的 Muse，他先看内容、用中文讲清，你点头他再装。")
                step(4, "已装自动更新", "装好后「已装」自动同步。不要的技能在已装里点删除。")

                ConnectCard(store: store, pal: pal)

                section("关于") {
                    row(icon: "puzzlepiece.extension", title: "插件市场",
                        value: "给 Muse 装点新本事")
                    divider
                    Text("市场数据每天自动从 GitHub 上游抓最新；导入区云端拉取不占包体积。谁装就连谁自己的 Muse，不锁账号。")
                        .font(.caption).foregroundStyle(pal.sub)
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, 16)
        }
        .refreshable { await store.refresh(announce: true) }
    }

    private func section<Content: View>(_ title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(pal.text)
            VStack(alignment: .leading, spacing: 10) { content() }
                .padding(16)
                .background(pal.card, in: RoundedRectangle(cornerRadius: 24))
                .shadow(color: .black.opacity(pal.dark ? 0.3 : 0.05), radius: 8, y: 2)
        }
    }
    private var divider: some View { Divider().padding(.leading, 44) }
    private func iconBadge(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white).frame(width: 32, height: 32)
            .background(pal.blue, in: RoundedRectangle(cornerRadius: 8))
    }
    private func row(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 12) {
            iconBadge(icon)
            Text(title).foregroundStyle(pal.text)
            Spacer()
            Text(value).font(.subheadline).foregroundStyle(pal.sub).lineLimit(1)
        }
        .padding(.vertical, 4)
    }
    private func linkRow(icon: String, title: String, value: String, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack(spacing: 12) {
                iconBadge(icon)
                Text(title).foregroundStyle(pal.text)
                Spacer()
                Text(value).font(.subheadline).foregroundStyle(pal.sub).lineLimit(1)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(pal.sub)
            }
            .padding(.vertical, 4).contentShape(Rectangle())
        }
    }
    private func step(_ n: Int, _ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.headline.bold()).foregroundStyle(.white)
                .frame(width: 32, height: 32).background(pal.blue, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(pal.text)
                Text(body).font(.subheadline).foregroundStyle(pal.sub)
            }
            Spacer()
        }
        .padding(16)
        .background(pal.card, in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(pal.dark ? 0.3 : 0.05), radius: 8, y: 2)
    }
}

/// 下载好的 IPA 分享保存（存到「文件」）
struct ShareSheet: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
