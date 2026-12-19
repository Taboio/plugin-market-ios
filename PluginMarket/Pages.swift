import SwiftUI

struct RecommendView: View {
    var store: Store
    @State private var selected: Skill?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                hero
                HStack {
                    Text("为你推荐").font(.title3.bold())
                    Spacer()
                    Text("\(store.recommendedSkills.count) 个").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.top, 4)
                ForEach(Array(store.recommendedSkills.enumerated()), id: \.element.id) { i, skill in
                    SkillRow(skill: skill,
                             categoryName: store.manifest?.categories[skill.category] ?? skill.category,
                             installed: store.installedNames.contains(skill.name),
                             onGet: { store.copyInstallPhrase(skill) },
                             onTap: { selected = skill })
                        .transition(.opacity.combined(with: .offset(y: 12)))
                        .animation(.spring(response: 0.5, dampingFraction: 0.85).delay(Double(min(i, 10)) * 0.04), value: store.recommendedSkills.count)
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
                       store: store)
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("awesome-muse-skills").font(.caption.bold()).foregroundStyle(.white.opacity(0.85))
            Text("\(store.skills.count) 个技能").font(.system(size: 30, weight: .bold)).foregroundStyle(.white)
            Text("31 个中文分类 · 已装 \(store.manifest?.installed.count ?? 0) 个 · 点获取复制话术发给雷军")
                .font(.subheadline).foregroundStyle(.white.opacity(0.9))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(
            LinearGradient(colors: [Color(red: 0, green: 0.44, blue: 0.89), Color(red: 0.35, green: 0.34, blue: 0.84)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 24)
        )
        .shadow(color: Color(red: 0, green: 0.44, blue: 0.89).opacity(0.35), radius: 16, y: 8)
    }
}

struct AllView: View {
    var store: Store
    @State private var query = ""
    @State private var category = ""
    @State private var page = 0
    @State private var selected: Skill?
    private let pageSize = 20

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
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜技能，中文也行，比如：视频", text: $query)
                    .autocorrectionDisabled()
                    .onChange(of: query) { page = 0 }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(.white, in: RoundedRectangle(cornerRadius: 14))
            .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(title: "全部 \(store.skills.count)", active: category.isEmpty) {
                        category = ""; page = 0
                    }
                    ForEach(categoryList, id: \.0) { item in
                        chip(title: "\(item.1) \(item.2)", active: category == item.0) {
                            category = item.0; page = 0
                        }
                    }
                }
                .padding(.horizontal, 16)
            }

            Text("共 \(filtered.count) 个").font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)

            if filtered.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.largeTitle).foregroundStyle(.secondary)
                    Text("没找到，换个词试试").foregroundStyle(.secondary)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(pageItems) { skill in
                            SkillRow(skill: skill,
                                     categoryName: store.manifest?.categories[skill.category] ?? skill.category,
                                     installed: store.installedNames.contains(skill.name),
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
                       store: store)
        }
    }

    private func chip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.caption.weight(.semibold))
                .foregroundStyle(active ? .white : .primary)
                .padding(.horizontal, 13).padding(.vertical, 8)
                .background(active ? Color(red: 0, green: 0.44, blue: 0.89) : .white, in: Capsule())
                .shadow(color: .black.opacity(0.05), radius: 5, y: 2)
        }
        .buttonStyle(PressStyle())
    }

    private var pager: some View {
        HStack(spacing: 16) {
            Button("上一页") { withAnimation { page = max(0, page - 1) } }
                .disabled(page <= 0)
            Text("\(min(page, pageCount - 1) + 1) / \(pageCount)").font(.subheadline.bold())
            Button("下一页") { withAnimation { page = min(pageCount - 1, page + 1) } }
                .disabled(page >= pageCount - 1)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.vertical, 8)
    }
}

struct InstalledView: View {
    var store: Store

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                HStack(spacing: 6) {
                    Circle().fill(Color.green).frame(width: 8, height: 8)
                    Text("实时同步中 · 雷军装了新技能，这里自动更新")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                if let installed = store.manifest?.installed, !installed.isEmpty {
                    ForEach(installed) { item in
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 13)
                                .fill(LinearGradient(colors: [.green, .teal], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 50, height: 50)
                                .overlay(Image(systemName: "checkmark").font(.headline.bold()).foregroundStyle(.white))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.headline)
                                Text(item.name).font(.caption2).foregroundStyle(.secondary)
                                Text(item.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer()
                        }
                        .padding(13)
                        .background(.white, in: RoundedRectangle(cornerRadius: 18))
                        .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
                        .transition(.asymmetric(
                            insertion: .move(edge: .top).combined(with: .opacity),
                            removal: .opacity))
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "tray").font(.largeTitle).foregroundStyle(.secondary)
                        Text("还没装技能").foregroundStyle(.secondary)
                    }
                    .padding(.top, 80)
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, 16)
            .animation(.spring(response: 0.55, dampingFraction: 0.85), value: store.manifest?.installed.count ?? 0)
        }
        .refreshable { await store.refresh(announce: true) }
    }
}

struct FeedView: View {
    var store: Store

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(store.manifest?.pages ?? []) { page in
                    VStack(alignment: .leading, spacing: 8) {
                        Label(page.title, systemImage: "megaphone.fill")
                            .font(.headline)
                            .foregroundStyle(Color(red: 0, green: 0.44, blue: 0.89))
                        Text(page.body).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(.white, in: RoundedRectangle(cornerRadius: 18))
                    .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
                }
                Text("安装记录").font(.title3.bold()).padding(.top, 4)
                ForEach(store.manifest?.feed ?? []) { item in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 0) {
                            Circle().fill(Color(red: 0, green: 0.44, blue: 0.89)).frame(width: 10, height: 10)
                            Rectangle().fill(Color.gray.opacity(0.25)).frame(width: 2).frame(maxHeight: .infinity)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.date).font(.caption).foregroundStyle(.secondary)
                            Text(item.title).font(.headline)
                            Text(item.body).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.bottom, 14)
                        Spacer()
                    }
                }
                if (store.manifest?.feed ?? []).isEmpty {
                    Text("暂无动态").foregroundStyle(.secondary).padding(.top, 40)
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, 16)
        }
        .refreshable { await store.refresh(announce: true) }
    }
}
