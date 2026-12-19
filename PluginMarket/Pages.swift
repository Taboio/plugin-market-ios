import SwiftUI

struct RecommendView: View {
    var store: Store
    var pal: Palette
    var goAll: () -> Void
    @State private var selected: Skill?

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
                ForEach(Array(store.recommendedSkills.enumerated()), id: \.element.id) { i, skill in
                    SkillRow(skill: skill,
                             categoryName: store.manifest?.categories[skill.category] ?? skill.category,
                             installed: store.installedNames.contains(skill.name),
                             store: store, pal: pal,
                             onGet: { store.copyInstallPhrase(skill) },
                             onTap: { selected = skill })
                        .transition(.opacity.combined(with: .offset(y: 12)))
                        .animation(.spring(response: 0.5, dampingFraction: 0.85).delay(Double(min(i, 10)) * 0.04),
                                   value: store.recommendedSkills.count)
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, 16)
        }
        .refreshable { await store.refresh(announce: true) }
        .sheet(item: $selected) { skill in
            SkillSheet(skill: skill,
                       categoryName: store.manifest?.categories[skill.category] ?? skill.category,
                       installed: store.installedNames.contains(skill.name),
                       store: store, pal: pal)
        }
    }

    private var featured: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("精选").font(.caption.bold()).foregroundStyle(.white.opacity(0.85))
            Text("901 个技能").font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
            Text("31 个中文分类 · 中文搜索 · 每天自动更新")
                .font(.subheadline).foregroundStyle(.white.opacity(0.9))
            Button {
                goAll()
            } label: {
                Text("逛全部 901 个技能").font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(red: 0.1, green: 0.15, blue: 0.6))
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(PressStyle())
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
    private let pageSize = 24

    private var categoryList: [(String, String, Int)] {
        let counts = Dictionary(grouping: store.skills, by: \.category).mapValues(\.count)
        return counts.map { (key, count) in
            (key, store.manifest?.categories[key] ?? key, count)
        }.sorted { $0.2 > $1.2 }
    }

    private var filtered: [Skill] {
        var list = store.skills
        if !category.isEmpty { list = list.filter { $0.category == category } }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            let mapped = store.manifest?.keywords[q] ?? ""
            list = list.filter { skill in
                let hay = "\(skill.name) \(skill.description) \(skill.zh) \(store.manifest?.categories[skill.category] ?? "")".lowercased()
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

            HStack(spacing: 10) {
                Menu {
                    Button("全部分类（\(store.skills.count)个）") { category = ""; page = 0 }
                    ForEach(categoryList, id: \.0) { item in
                        Button("\(item.1)（\(item.2)个）") { category = item.0; page = 0 }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(category.isEmpty ? "全部分类（\(store.skills.count)个）"
                             : "\(store.manifest?.categories[category] ?? category)")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(pal.text)
                        Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(pal.sub)
                    }
                    .padding(.horizontal, 14).frame(height: 38)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 0.5))
                }
                Spacer()
                Text("共 \(filtered.count) 个技能，第 \(min(page, pageCount - 1) + 1)/\(pageCount) 页")
                    .font(.caption).foregroundStyle(pal.sub)
            }
            .padding(.horizontal, 16)

            if !category.isEmpty, let img = store.image("cat-\(category)") {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(height: 96).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .padding(.horizontal, 16)
            }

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
                                     categoryName: store.manifest?.categories[skill.category] ?? skill.category,
                                     installed: store.installedNames.contains(skill.name),
                                     store: store, pal: pal,
                                     onGet: { store.copyInstallPhrase(skill) },
                                     onTap: { selected = skill })
                        }
                        pager
                        Color.clear.frame(height: 96)
                    }
                    .padding(.horizontal, 16)
                }
                .refreshable { await store.refresh(announce: true) }
            }
        }
        .sheet(item: $selected) { skill in
            SkillSheet(skill: skill,
                       categoryName: store.manifest?.categories[skill.category] ?? skill.category,
                       installed: store.installedNames.contains(skill.name),
                       store: store, pal: pal)
        }
    }

    private var pager: some View {
        HStack(spacing: 18) {
            Button("上一页") { withAnimation { page = max(0, page - 1) } }
                .disabled(page <= 0)
                .opacity(page <= 0 ? 0.35 : 1)
            Text("\(min(page, pageCount - 1) + 1) / \(pageCount)").font(.subheadline.bold())
                .foregroundStyle(pal.text)
            Button("下一页") { withAnimation { page = min(pageCount - 1, page + 1) } }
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
                    HStack(spacing: 6) {
                        Circle().fill(Color.green).frame(width: 8, height: 8)
                        Text(store.userManifestURL.isEmpty
                             ? "演示数据 · 在「怎么装」里连上你自己的 Muse"
                             : "实时同步中 · 你的 Muse 装了新技能，这里自动更新")
                            .font(.caption).foregroundStyle(pal.sub)
                        Spacer()
                    }
                    // 公告（原动态页并入已装顶部）
                    ForEach(store.manifest?.pages ?? []) { page in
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
                    if let installed = store.manifest?.installed, !installed.isEmpty {
                        ForEach(installed) { item in
                            installedRow(item)
                                .transition(.asymmetric(
                                    insertion: .move(edge: .top).combined(with: .opacity),
                                    removal: .opacity))
                        }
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
                    if let feed = store.manifest?.feed, !feed.isEmpty {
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
                .animation(.spring(response: 0.55, dampingFraction: 0.85),
                           value: store.manifest?.installed.count ?? 0)
            }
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

struct HowToView: View {
    var store: Store
    var pal: Palette
    @State private var urlText = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                step(1, "挑技能", "在「推荐」或「全部」里逛，中文搜索也行，比如搜「视频」。")
                step(2, "点获取", "点技能卡上的「获取」，安装话术自动复制好。")
                step(3, "发给你的 Muse", "把话术粘贴发给你的 Muse，他先看内容、用中文讲清，你点头他再装。")
                step(4, "已装自动更新", "装好后「已装」列表自动同步，不用重装 App。不要的技能在已装里点删除，复制话术发给 Muse。")

                VStack(alignment: .leading, spacing: 10) {
                    Text("连上你自己的 Muse").font(.headline).foregroundStyle(pal.text)
                    Text("这个 App 不锁账号：谁装就连谁自己的 Muse。把你 Muse 给的清单地址粘贴进来，已装列表就显示你自己账号装的技能。")
                        .font(.subheadline).foregroundStyle(pal.sub)
                    TextField("清单地址（https://…/manifest.json）", text: $urlText)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.footnote)
                        .padding(.horizontal, 14).frame(height: 46)
                        .background(pal.getBg, in: Capsule())
                    HStack(spacing: 10) {
                        Button("保存并同步") {
                            store.userManifestURL = urlText.trimmingCharacters(in: .whitespaces)
                            store.onboarded = true
                            Task { await store.refresh(announce: true) }
                        }
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(pal.blue, in: Capsule())
                        .buttonStyle(PressStyle())
                        Button("用示例看看") {
                            urlText = Store.exampleManifestURL
                            store.userManifestURL = Store.exampleManifestURL
                            store.onboarded = true
                            Task { await store.refresh(announce: true) }
                        }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(pal.text)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(pal.getBg, in: Capsule())
                        .buttonStyle(PressStyle())
                    }
                    if !store.userManifestURL.isEmpty {
                        Button("断开，回到演示数据") {
                            store.userManifestURL = ""
                            urlText = ""
                            store.loadBundled()
                            store.showToast("已回到演示数据")
                        }
                        .font(.caption.weight(.semibold)).foregroundStyle(.red)
                    }
                }
                .padding(16)
                .background(pal.card, in: RoundedRectangle(cornerRadius: 24))
                .shadow(color: .black.opacity(pal.dark ? 0.3 : 0.05), radius: 8, y: 2)

                Text("市场数据每天自动从 GitHub 抓最新，App 打开就是新的。")
                    .font(.caption).foregroundStyle(pal.sub)
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, 16)
        }
        .onAppear { urlText = store.userManifestURL }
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

struct OnboardingView: View {
    var store: Store
    var pal: Palette
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.system(size: 44)).foregroundStyle(pal.blue)
            Text("连上你自己的 Muse").font(.title2.bold()).foregroundStyle(pal.text)
            Text("这个 App 不锁账号：谁装就连谁自己的 Muse，已装列表显示各自账号装的技能。把你的 Muse 给的清单地址粘贴进来，或者先用示例/演示逛逛。")
                .font(.subheadline).foregroundStyle(pal.sub)
            TextField("清单地址（https://…/manifest.json）", text: $urlText)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .font(.footnote)
                .padding(.horizontal, 14).frame(height: 48)
                .background(pal.getBg, in: Capsule())
            Button("保存并同步") {
                store.userManifestURL = urlText.trimmingCharacters(in: .whitespaces)
                store.onboarded = true
                dismiss()
                Task { await store.refresh(announce: true) }
            }
            .font(.headline).foregroundStyle(.white)
            .frame(maxWidth: .infinity).frame(height: 50)
            .background(pal.blue, in: Capsule())
            .buttonStyle(PressStyle())
            HStack(spacing: 10) {
                Button("用示例看看") {
                    store.userManifestURL = Store.exampleManifestURL
                    store.onboarded = true
                    dismiss()
                    Task { await store.refresh(announce: true) }
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(pal.text)
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(pal.getBg, in: Capsule())
                .buttonStyle(PressStyle())
                Button("先逛演示") {
                    store.userManifestURL = ""
                    store.onboarded = true
                    dismiss()
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(pal.text)
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(pal.getBg, in: Capsule())
                .buttonStyle(PressStyle())
            }
            Spacer()
        }
        .padding(24)
        .background(pal.bg)
    }
}
