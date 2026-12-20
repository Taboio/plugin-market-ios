import Foundation
import Observation
import SwiftUI
import UIKit
import ImageIO

struct Skill: Codable, Identifiable, Hashable {
    var name: String
    var category: String
    var description: String
    var zh: String
    var path: String?
    var githubUrl: String?
    var source: String?
    var license: String?
    var author: String?
    enum CodingKeys: String, CodingKey {
        case name, category, description, zh, path, source, license, author
        case githubUrl = "github_url"
    }
    init(name: String, category: String, description: String, zh: String) {
        self.name = name; self.category = category; self.description = description; self.zh = zh
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        zh = try c.decodeIfPresent(String.self, forKey: .zh) ?? ""
        path = try c.decodeIfPresent(String.self, forKey: .path)
        githubUrl = try c.decodeIfPresent(String.self, forKey: .githubUrl)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        license = try c.decodeIfPresent(String.self, forKey: .license)
        author = try c.decodeIfPresent(String.self, forKey: .author)
    }
    /// 导入区同名技能有 100+ 个，唯一键必须用 path，不能只用 name（否则列表叠字错位）
    var id: String { path ?? name }
    var isImported: Bool { (path ?? "").hasPrefix("skills-imported/") }
    var githubURL: String {
        githubUrl ?? "https://github.com/aicodedecode/awesome-muse-skills/tree/main/skills/\(name)"
    }
    var displayDesc: String { description }
}

struct AppVersionInfo: Codable, Equatable {
    var ok: Bool
    var version: String
    var notes: String
    var size: Int?
    var downloadUrl: String
    var updatedAt: String?
}

struct InstalledSkill: Codable, Identifiable, Hashable {
    var name: String
    var title: String
    var description: String
    var id: String { name }
}

struct FeedItem: Codable, Identifiable, Hashable {
    var id: String
    var date: String
    var title: String
    var body: String
}

struct PageItem: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var body: String
}

struct SyncResponse: Codable {
    var ok: Bool
    var version: Int?
    var updatedAt: String?
    var installed: [InstalledSkill]
    var feed: [FeedItem]
    var pages: [PageItem]
}

struct Manifest: Codable {
    var version: Int
    var updatedAt: String
    var categories: [String: String]
    var keywords: [String: String]
    var recommended: [String]
    var installed: [InstalledSkill]
    var pages: [PageItem]
    var feed: [FeedItem]
}

/// 不锁账号：市场数据公共；已装/动态来自配对码对应的 Muse 账号。
/// 未配对时不显示任何已装数量/列表，填码验证成功后才显示。
@Observable
@MainActor
final class Store {
    var skills: [Skill] = []
    var imported: [Skill] = []
    var importedLoading = false
    var importedLoaded = false
    /// 导入区简介中文缓存（id=path），服务端批量翻译后落盘
    var importedDescZh: [String: String] = [:]
    var appUpdate: AppVersionInfo?
    var showUpdateAlert = false
    var downloadingUpdate = false
    var downloadedIPA: URL?
    var manifest: Manifest?
    var syncing = false
    var lastSync: String = ""
    var toast: String = ""
    var details: [String: String] = [:]
    /// 预翻译中文全文（包内 details-zh.json + API 拉取缓存），中文系统详情优先显示
    var detailsZh: [String: String] = [:]
    /// 包内中文简介底表：缓存/上游 zh 为空时永远用它补齐，防列表简介变英文
    @ObservationIgnored private var bundledZh: [String: String] = [:]
    /// API 拉到的中文全文（单独落盘缓存，不重复存包内那份）
    @ObservationIgnored private var fetchedDetailsZh: [String: String] = [:]

    /// 市场数据走公共上游仓库，不依赖任何个人仓库，谁装都一样
    static let importedURL = URL(string: "https://raw.githubusercontent.com/aicodedecode/awesome-muse-skills/main/skills-imported.json")!
    static let skillsURL = URL(string: "https://raw.githubusercontent.com/aicodedecode/awesome-muse-skills/main/skills.json")!
    /// 配对 API 是公共服务：每人一个配对码，只连自己的 Muse，不带任何人账号数据
    static let apiBase = "https://plugin-market-api.xiaomu-link.workers.dev"

    /// 配对码持久保存：杀后台/重开不用重填，用户可在 App 里解除配对。
    /// 用存储属性（@Observable 才能通知界面刷新），didSet 落盘。
    var pairCode: String = UserDefaults.standard.string(forKey: "pairCode") ?? "" {
        didSet { UserDefaults.standard.set(pairCode, forKey: "pairCode") }
    }
    var paired: Bool { !pairCode.isEmpty }
    var onboarded: Bool = UserDefaults.standard.bool(forKey: "onboarded") {
        didSet { UserDefaults.standard.set(onboarded, forKey: "onboarded") }
    }

    /// 已装匹配统一规范化：大小写、下划线/连字符差异都不影响状态显示
    static func normalizeName(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "_", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var installedNames: Set<String> {
        Set((manifest?.installed ?? []).map { Self.normalizeName($0.name) })
    }
    func isInstalled(_ skill: Skill) -> Bool {
        paired && installedNames.contains(Self.normalizeName(skill.name))
    }
    var installedCount: Int { paired ? (manifest?.installed.count ?? 0) : 0 }

    /// 按手机系统语言显示：中文系统用中文简介/分类名，其他语言用原文
    var systemLanguage: String {
        Locale.preferredLanguages.first ?? Locale.current.identifier
    }
    var prefersChinese: Bool { systemLanguage.lowercased().hasPrefix("zh") }
    /// 旧版设备端翻译缓存（只读兼容已存的简介/分类名，不再新增、不再调系统翻译）
    var translatedText: [String: String] =
        UserDefaults.standard.dictionary(forKey: "translatedText") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(translatedText, forKey: "translatedText") }
    }
    func displayDescription(_ skill: Skill) -> String {
        if prefersChinese {
            if !skill.zh.isEmpty { return skill.zh }
            if let t = translatedText["desc:\(skill.name)"], !t.isEmpty { return t }
            if let t = importedDescZh[skill.id], !t.isEmpty { return t }
            if skill.description.isEmpty { return "暂无简介，点开看完整功能。" }
        }
        return skill.description
    }
    /// 导入区分类管理：上游 30 个碎分类归并成 16 组，中文名固定，计数按组算
    static let importedCategoryGroups: [String: String] = [
        "ai-agents": "AI 智能体", "design": "设计", "data": "数据",
        "business": "商业", "writing": "写作", "web-dev": "网页开发",
        "media": "媒体", "productivity": "效率", "security": "安全",
        "mobile": "移动开发", "marketing": "营销", "devops": "运维部署",
        "testing": "测试", "unit-testing": "测试", "e2e-testing": "测试",
        "mobile-testing": "测试", "cloud-testing": "测试", "test-automation": "测试",
        "dev-tools": "开发工具", "frontend": "开发工具", "backend": "开发工具",
        "development": "开发工具", "framework": "开发工具", "tech": "开发工具",
        "engineering / code quality": "开发工具",
        "general": "其他", "workflow-bundle": "其他",
        "granular-workflow-bundle": "其他",
    ]
    func importedCategoryName(_ slug: String) -> String {
        if prefersChinese { return Self.importedCategoryGroups[slug] ?? "其他" }
        return slug
    }
    func categoryName(_ slug: String) -> String {
        if prefersChinese {
            if let zh = manifest?.categories[slug], zh != slug { return zh }
            if let t = translatedText["cat:\(slug)"], !t.isEmpty { return t }
        }
        return slug.split(separator: "-").map { String($0).capitalized }.joined(separator: " ")
    }
    var recommendedSkills: [Skill] {
        let byName = Dictionary(uniqueKeysWithValues: skills.map { ($0.name, $0) })
        return (manifest?.recommended ?? []).compactMap { byName[$0] }
    }

    func loadBundled() {
        if let url = Bundle.main.url(forResource: "skills", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([Skill].self, from: data) {
            skills = decoded
            bundledZh = Dictionary(uniqueKeysWithValues:
                decoded.filter { !$0.zh.isEmpty }.map { ($0.name, $0.zh) })
        }
        if let url = Bundle.main.url(forResource: "manifest", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(Manifest.self, from: data) {
            manifest = decoded
        }
        if let url = resourceURL("details", "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            details = decoded
        }
        // 预翻译中文全文：包内 details-zh 分片作底，API 拉取缓存覆盖补齐
        for part in 0..<8 {
            if let url = resourceURL("details-zh-\(part)", "json"),
               let data = try? Data(contentsOf: url),
               let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
                for (k, v) in decoded { detailsZh[k] = v }
            }
        }
        if let data = try? Data(contentsOf: cacheURL("details-zh")),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            fetchedDetailsZh = decoded
            for (k, v) in decoded where !v.isEmpty { detailsZh[k] = v }
        }
        // 已配对才恢复该账号的已装缓存；未配对保持空已装，不预显
        if paired, let data = try? Data(contentsOf: cacheURL("manifest")),
           let decoded = try? JSONDecoder().decode(Manifest.self, from: data) {
            manifest = decoded
        }
        if let data = try? Data(contentsOf: cacheURL("details")),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            for (k, v) in decoded where details[k] == nil { details[k] = v }
        }
        if let data = try? Data(contentsOf: cacheURL("imported")),
           let decoded = try? JSONDecoder().decode([Skill].self, from: data), !decoded.isEmpty {
            imported = decoded; importedLoaded = true
        }
        if let data = try? Data(contentsOf: cacheURL("imported-desc-zh")),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            importedDescZh = decoded
        }
        if let data = try? Data(contentsOf: cacheURL("skills")),
           let decoded = try? JSONDecoder().decode([Skill].self, from: data), !decoded.isEmpty {
            // 旧缓存可能 zh 全空（被上游原文污染）：用包内 zh 补齐后显示，并回写含 zh 的合并版
            let merged = withBundledZh(decoded)
            skills = merged
            if merged != decoded, let encoded = try? JSONEncoder().encode(merged) {
                try? encoded.write(to: cacheURL("skills"))
            }
        }
    }

    /// zh 为空的技能用包内中文简介补齐（包内永远作底，不覆盖已有 zh）
    private func withBundledZh(_ list: [Skill]) -> [Skill] {
        guard !bundledZh.isEmpty else { return list }
        return list.map { skill in
            var skill = skill
            if skill.zh.isEmpty { skill.zh = bundledZh[skill.name] ?? "" }
            return skill
        }
    }

    /// 资源索引只建一次。旧版每次找图都递归枚举整个 Bundle（900+ 文件），是卡顿主因之一。
    @ObservationIgnored private lazy var resourceIndex: [String: URL] = {
        var index: [String: URL] = [:]
        if let root = Bundle.main.resourceURL,
           let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let f as URL in en { index[f.lastPathComponent] = f }
        }
        return index
    }()
    func resourceURL(_ name: String, _ ext: String) -> URL? {
        resourceIndex["\(name).\(ext)"] ?? Bundle.main.url(forResource: name, withExtension: ext)
    }

    @ObservationIgnored private let imageCache = NSCache<NSString, UIImage>()
    func image(_ name: String) -> UIImage? {
        if let hit = imageCache.object(forKey: name as NSString) { return hit }
        guard let url = resourceURL(name, "jpg") else { return nil }
        // 降采样解码：图标按 174px、横幅按 900px，避免全尺寸大图进内存拖慢滚动
        let maxPx: CGFloat = name.hasPrefix("icon-") ? 174 : 900
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPx,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let img = UIImage(cgImage: cg)
        imageCache.setObject(img, forKey: name as NSString)
        return img
    }

    private func cacheURL(_ name: String) -> URL {
        let stable = pairCode.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        let key = name == "manifest" ? "manifest-\(abs(stable))" : name
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(key)-cache.json")
    }

    /// 市场与账号分开同步、互不拖累：旧版串行先拉 GitHub 市场数据，
    /// 一失败就整段抛错报「同步失败」，账号数据根本没机会拉。
    func refresh(announce: Bool = false) async {
        if syncing { return }
        syncing = true
        defer { syncing = false }
        async let marketOK = refreshMarket()
        async let accountResult = refreshAccount()
        let (mOK, aResult) = await (marketOK, accountResult)
        let fmt = DateFormatter(); fmt.dateFormat = "HH:mm"
        if mOK || aResult == .ok { lastSync = fmt.string(from: Date()) }
        guard announce else {
            if case .added(let n) = aResult, n > 0 { showToast("已同步：新装了 \(n) 个技能") }
            return
        }
        switch aResult {
        case .added(let n) where n > 0: showToast("已同步：新装了 \(n) 个技能")
        case .added, .ok: showToast("已是最新")
        case .badCode: showToast("配对码不对，检查一下再填")
        // 同步失败静默用本地数据，不弹 Toast 挡内容；顶部状态如实显示上次同步时间
        case .failed, .unpaired: break
        }
    }

    private enum AccountResult: Equatable { case unpaired, ok, added(Int), badCode, failed }

    private func refreshMarket() async -> Bool {
        for attempt in 0..<2 {
            if await refreshMarketOnce() { return true }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 1_000_000_000) }
        }
        return false
    }
    private func refreshMarketOnce() async -> Bool {
        do {
            var req = URLRequest(url: Self.skillsURL)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 30
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return false }
            let newSkills = try JSONDecoder().decode([Skill].self, from: data)
            guard !newSkills.isEmpty else { return false }
            // zh 合并：上游自带优先；为空时先用当前列表已有的，再用包内底表补齐，
            // 不能只靠当前 skills（它可能已被旧缓存污染成 zh 全空）
            var zhMap: [String: String] = [:]
            for skill in skills where !skill.zh.isEmpty { zhMap[skill.name] = skill.zh }
            for (name, zh) in bundledZh where zhMap[name] == nil { zhMap[name] = zh }
            let merged = newSkills.map { skill -> Skill in
                var skill = skill
                if skill.zh.isEmpty { skill.zh = zhMap[skill.name] ?? "" }
                return skill
            }
            if merged != skills { skills = merged }   // 不加动画，避免列表重影
            // 缓存合并后的数据（含中文简介），旧版缓存上游原文会把 zh 冲掉
            if let encoded = try? JSONEncoder().encode(merged) {
                try? encoded.write(to: cacheURL("skills"))
            }
            return true
        } catch { return false }
    }

    private func refreshAccount() async -> AccountResult {
        guard paired else { return .unpaired }
        let oldInstalled = installedNames
        do {
            let encoded = pairCode.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? pairCode
            guard let url = URL(string: "\(Self.apiBase)/api/sync?code=\(encoded)") else { return .failed }
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 25
            let (data, resp) = try await URLSession.shared.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if status == 400 || status == 404 { return .badCode }
            guard status == 200 else { return .failed }
            let sync = try JSONDecoder().decode(SyncResponse.self, from: data)
            guard sync.ok else { return .badCode }
            var merged = manifest ?? Manifest(version: 1, updatedAt: "", categories: [:], keywords: [:],
                                              recommended: [], installed: [], pages: [], feed: [])
            var seenInstalled = Set<String>()
            merged.installed = sync.installed.filter {
                seenInstalled.insert(Self.normalizeName($0.name)).inserted
            }
            var seenFeed = Set<String>()
            merged.feed = sync.feed.filter { seenFeed.insert($0.id).inserted }
            merged.pages = sync.pages
            if let u = sync.updatedAt { merged.updatedAt = u }
            manifest = merged   // 不加动画，避免卡片叠闪
            if let encodedData = try? JSONEncoder().encode(merged) {
                try? encodedData.write(to: cacheURL("manifest"))
            }
            let added = Set(merged.installed.map { Self.normalizeName($0.name) }).subtracting(oldInstalled)
            return added.isEmpty || oldInstalled.isEmpty ? .ok : .added(added.count)
        } catch { return .failed }
    }

    /// 填配对码：先验证，成功才保存（持久化，杀后台不用重填）
    func pair(code raw: String) async -> Bool {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count >= 6 else { showToast("配对码不对，检查一下再填"); return false }
        let previous = pairCode
        pairCode = code
        let result = await refreshAccount()
        var pairOK = result == .ok
        if case .added = result { pairOK = true }
        if pairOK {
            onboarded = true
            showToast("已连上你的 Muse")
            return true
        }
        pairCode = previous
        showToast(result == .badCode ? "配对码不对，检查一下再填" : "连不上，检查网络再试")
        return false
    }

    /// 解除配对：清码、清已装缓存，回到未配对（不显示已装）
    func unpair() {
        try? FileManager.default.removeItem(at: cacheURL("manifest"))
        pairCode = ""
        manifest?.installed = []
        manifest?.feed = []
        manifest?.pages = []
        showToast("已解除配对")
    }

    /// 技能完整内容：优先离线包（901 全文），新抓的技能实时从 GitHub 拉全文并缓存，
    /// 每天同步进来的新技能打开详情也是完整内容，不用等重新打包。
    func detailText(for skill: Skill) async -> String {
        if let full = details[skill.id], full.count > 200 { return full }
        // 先走配对 API 的全文缓存接口，失败再直连 GitHub 原文
        let encoded = skill.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? skill.name
        let pathQ = skill.path.map { "&path=" + ($0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0) } ?? ""
        let rawPath = skill.path ?? "skills/\(skill.name)"
        let candidates = [
            "\(Self.apiBase)/api/skill?name=\(encoded)\(pathQ)",
            "https://raw.githubusercontent.com/aicodedecode/awesome-muse-skills/main/\(rawPath)/SKILL.md",
        ]
        for urlString in candidates {
            guard let url = URL(string: urlString) else { continue }
            var req = URLRequest(url: url)
            req.setValue("PluginMarket-iOS", forHTTPHeaderField: "User-Agent")
            req.timeoutInterval = 15
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200 {
                var text = String(data: data, encoding: .utf8) ?? ""
                if urlString.contains("/api/skill"),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let inner = obj["text"] as? String {
                    text = inner
                }
                if text.count > 200 {
                details[skill.id] = text
                let cache = details.filter { $0.value.count > 200 }
                if let encoded = try? JSONEncoder().encode(cache) {
                    try? encoded.write(to: cacheURL("details"))
                }
                    return text
                }
            }
        }
        return details[skill.id] ?? skill.description
    }

    /// 新技能中文全文：向 API 要预翻译（lang=zh），成功缓存 detailsZh 并落盘；
    /// 失败/无中文静默返回 nil，详情显示原文。绝不调系统翻译、不弹窗。
    func fetchDetailZh(for skill: Skill) async -> String? {
        if let zh = detailsZh[skill.id], !zh.isEmpty { return zh }
        let encoded = skill.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? skill.name
        let pathQ = skill.path.map { "&path=" + ($0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0) } ?? ""
        guard let url = URL(string: "\(Self.apiBase)/api/skill?name=\(encoded)&lang=zh\(pathQ)") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("PluginMarket-iOS", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = obj["text"] as? String, !text.isEmpty else { return nil }
        if let ok = obj["ok"] as? Bool, !ok { return nil }
        // 确认真是中文全文才缓存，避免把英文回退当译文存下
        guard text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) else { return nil }
        detailsZh[skill.id] = text
        fetchedDetailsZh[skill.id] = text
        if let cacheData = try? JSONEncoder().encode(fetchedDetailsZh) {
            try? cacheData.write(to: cacheURL("details-zh"))
        }
        return text
    }


    /// 导入区索引云端拉取+缓存，不塞包；打开导入区/刷新时拉最新
    func refreshImported() async {
        if importedLoading { return }
        importedLoading = true
        defer { importedLoading = false }
        var req = URLRequest(url: Self.importedURL)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 20
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode([Skill].self, from: data),
              !decoded.isEmpty else { return }
        if decoded != imported { imported = decoded }
        importedLoaded = true
        try? data.write(to: cacheURL("imported"))
    }

    /// 当前页导入技能简介批量译中文（服务端缓存），拿到后列表自动变中文
    func fetchImportedDescZh(for items: [Skill]) async {
        guard prefersChinese else { return }
        let missing = items.filter { importedDescZh[$0.id] == nil && !$0.description.isEmpty }
        guard !missing.isEmpty else { return }
        guard let url = URL(string: "\(Self.apiBase)/api/translate") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 30
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["texts": missing.map(\.description)])
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let texts = obj["texts"] as? [String], texts.count == missing.count else { return }
        var changed = false
        for (skill, zh) in zip(missing, texts) where !zh.isEmpty {
            importedDescZh[skill.id] = zh; changed = true
        }
        if changed, let encoded = try? JSONEncoder().encode(importedDescZh) {
            try? encoded.write(to: cacheURL("imported-desc-zh"))
        }
    }

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.4.0"
    }
    var currentBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "6"
    }
    static func versionNewer(_ remote: String, than local: String) -> Bool {
        let r = remote.split(separator: ".").map { Int($0) ?? 0 }
        let l = local.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(r.count, l.count) {
            let a = i < r.count ? r[i] : 0
            let b = i < l.count ? l[i] : 0
            if a != b { return a > b }
        }
        return false
    }

    /// 后台检查更新：打开 App/回前台/设置页手动点都走这里
    func checkAppVersion(manual: Bool = false) async {
        guard let url = URL(string: "\(Self.apiBase)/api/app-version") else { return }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 12
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let info = try? JSONDecoder().decode(AppVersionInfo.self, from: data), info.ok else {
            if manual { showToast("检查更新失败，稍后再试") }
            return
        }
        if Self.versionNewer(info.version, than: currentVersion) {
            appUpdate = info
            let dismissed = UserDefaults.standard.string(forKey: "dismissedUpdate") ?? ""
            if manual || dismissed != info.version { showUpdateAlert = true }
        } else {
            appUpdate = nil
            if manual { showToast("已是最新版本 \(currentVersion)") }
        }
    }
    func dismissUpdate() {
        if let v = appUpdate?.version {
            UserDefaults.standard.set(v, forKey: "dismissedUpdate")
        }
        showUpdateAlert = false
    }
    /// 下载新版 IPA 到本机，再分享保存到「文件」；未签名 IPA 不能直接覆盖安装
    func downloadUpdate() async {
        guard let info = appUpdate, let url = URL(string: info.downloadUrl) else { return }
        downloadingUpdate = true
        defer { downloadingUpdate = false }
        do {
            let (tmp, resp) = try await URLSession.shared.download(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                showToast("下载失败，稍后再试"); return
            }
            let dest = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PluginMarket-\(info.version)-unsigned.ipa")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            downloadedIPA = dest
            showToast("已下载，保存后用爱思助手签名安装")
        } catch { showToast("下载失败，稍后再试") }
    }
    func copyText(_ text: String, toast: String) {
        UIPasteboard.general.string = text
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast(toast)
    }

    func copyPairPhrase() {
        let phrase = "帮我生成插件市场配对码：调用 POST \(Self.apiBase)/api/pair 创建配对，把我的已装技能和安装记录同步上去（PUT /api/sync 带写入令牌），然后把 8 位配对码发给我。以后我装/删技能时也同步更新这个接口。"
        UIPasteboard.general.string = phrase
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast("已复制，粘贴发给你的 Muse")
    }

    @ObservationIgnored private var toastToken = 0
    @ObservationIgnored private var lastToastText = ""
    @ObservationIgnored private var lastToastAt = Date.distantPast
    func showToast(_ text: String) {
        // 去重：同一句话 8 秒内只弹一次，杜绝「市场已更新」反复弹
        let now = Date()
        if text == lastToastText, now.timeIntervalSince(lastToastAt) < 8 { return }
        lastToastText = text; lastToastAt = now
        toastToken += 1
        let token = toastToken
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toastToken == token {
                withAnimation(.easeOut(duration: 0.3)) { toast = "" }
            }
        }
    }

    func copyInstallPhrase(_ skill: Skill) {
        let phrase = "帮我安装 awesome-muse-skills 里的「\(skill.name)」技能（\(skill.githubURL)）。装之前先看一遍它的内容，用中文跟我讲清它是干嘛的，我点头你再装。"
        UIPasteboard.general.string = phrase
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast("已复制，粘贴发给 Muse 就行")
    }

    func copyDeletePhrase(name: String, title: String) {
        let phrase = "帮我删除「\(name)」技能，删掉后更新插件市场已装列表。"
        UIPasteboard.general.string = phrase
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        showToast("已复制，粘贴发给 Muse 删除")
    }
}

/// 刷新率自适应：对标每个手机，ProMotion 跑满 120，60Hz 机型流畅 60，不写死
final class FrameRateBooster {
    static let shared = FrameRateBooster()
    private var link: CADisplayLink?
    func start() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }
    @objc private func tick() {}
}
