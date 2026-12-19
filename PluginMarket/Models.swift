import Foundation
import Observation
import SwiftUI
import UIKit

struct Skill: Codable, Identifiable, Hashable {
    var name: String
    var category: String
    var description: String
    var zh: String
    var id: String { name }
    var githubURL: String { "https://github.com/aicodedecode/awesome-muse-skills/tree/main/skills/\(name)" }
    var displayDesc: String { zh.isEmpty ? description : zh }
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

/// 不锁账号：市场数据是公共的；已装/动态来自用户自己 Muse 维护的清单地址，
/// 谁装 App 就填谁自己的地址，显示各自账号的已装技能。没填就是演示数据（空已装）。
@Observable
@MainActor
final class Store {
    var skills: [Skill] = []
    var manifest: Manifest?
    var syncing = false
    var lastSync: String = ""
    var toast: String = ""
    var details: [String: String] = [:]

    static let skillsURL = URL(string: "https://raw.githubusercontent.com/Taboio/plugin-market-ios/main/data/skills.json")!
    /// 公共市场清单（分类/推荐/关键词），不含任何人账号的已装信息由本地兜底提供分类表
    static let exampleManifestURL = "https://raw.githubusercontent.com/Taboio/plugin-market-ios/main/data/manifest.json"

    var userManifestURL: String {
        get { UserDefaults.standard.string(forKey: "userManifestURL") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "userManifestURL") }
    }
    var onboarded: Bool {
        get { UserDefaults.standard.bool(forKey: "onboarded") }
        set { UserDefaults.standard.set(newValue, forKey: "onboarded") }
    }

    var installedNames: Set<String> { Set(manifest?.installed.map(\.name) ?? []) }
    var recommendedSkills: [Skill] {
        let byName = Dictionary(uniqueKeysWithValues: skills.map { ($0.name, $0) })
        return (manifest?.recommended ?? []).compactMap { byName[$0] }
    }

    func loadBundled() {
        if let url = Bundle.main.url(forResource: "skills", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([Skill].self, from: data) {
            skills = decoded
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
        // 本地缓存覆盖（上次同步到的最新版）；换了清单地址时缓存按地址隔离
        if let data = try? Data(contentsOf: cacheURL("manifest")),
           let decoded = try? JSONDecoder().decode(Manifest.self, from: data) {
            manifest = decoded
        }
        if let data = try? Data(contentsOf: cacheURL("skills")),
           let decoded = try? JSONDecoder().decode([Skill].self, from: data), !decoded.isEmpty {
            skills = decoded
        }
    }

    /// 打包时生成的离线资源（配图/图标/全文），在 Bundle 里递归找
    func resourceURL(_ name: String, _ ext: String) -> URL? {
        if let u = Bundle.main.url(forResource: name, withExtension: ext) { return u }
        if let u = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Resources") { return u }
        guard let root = Bundle.main.resourceURL,
              let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return nil }
        for case let f as URL in en where f.lastPathComponent == "\(name).\(ext)" { return f }
        return nil
    }

    private var imageCache: [String: UIImage] = [:]
    func image(_ name: String) -> UIImage? {
        if let hit = imageCache[name] { return hit }
        guard let url = resourceURL(name, "jpg"), let img = UIImage(contentsOfFile: url.path) else { return nil }
        if imageCache.count > 120 { imageCache.removeAll() }
        imageCache[name] = img
        return img
    }

    private func cacheURL(_ name: String) -> URL {
        let stable = userManifestURL.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        let key = name == "manifest" ? "manifest-\(abs(stable))" : name
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(key)-cache.json")
    }

    func refresh(announce: Bool = false) async {
        if syncing { return }
        syncing = true
        defer { syncing = false }
        let oldInstalled = installedNames
        do {
            // 市场技能数据（公共，每天从 GitHub 抓最新）
            var req2 = URLRequest(url: Self.skillsURL)
            req2.cachePolicy = .reloadIgnoringLocalCacheData
            req2.timeoutInterval = 20
            let (sData, _) = try await URLSession.shared.data(for: req2)
            let newSkills = try JSONDecoder().decode([Skill].self, from: sData)
            if !newSkills.isEmpty {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) { skills = newSkills }
                try? sData.write(to: cacheURL("skills"))
            }
            // 用户自己的清单（已装/动态）；没填地址就保持演示数据
            if let url = URL(string: userManifestURL), url.scheme?.hasPrefix("http") == true {
                var req = URLRequest(url: url)
                req.cachePolicy = .reloadIgnoringLocalCacheData
                req.timeoutInterval = 15
                let (mData, _) = try await URLSession.shared.data(for: req)
                let remote = try JSONDecoder().decode(Manifest.self, from: mData)
                // 分类/关键词/推荐以公共兜底为准补齐，避免用户清单没写全
                var merged = remote
                if merged.categories.isEmpty { merged.categories = manifest?.categories ?? [:] }
                if merged.keywords.isEmpty { merged.keywords = manifest?.keywords ?? [:] }
                if merged.recommended.isEmpty { merged.recommended = manifest?.recommended ?? [] }
                let added = Set(merged.installed.map(\.name)).subtracting(oldInstalled)
                withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) { manifest = merged }
                try? mData.write(to: cacheURL("manifest"))
                if !added.isEmpty && !oldInstalled.isEmpty {
                    showToast("已同步：新装了 \(added.count) 个技能")
                } else if announce {
                    showToast("已是最新")
                }
            } else if announce {
                showToast("市场已更新")
            }
            let fmt = DateFormatter()
            fmt.dateFormat = "HH:mm"
            lastSync = fmt.string(from: Date())
        } catch {
            if announce { showToast("同步失败，先看本地数据") }
        }
    }

    func showToast(_ text: String) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            withAnimation(.easeOut(duration: 0.3)) { if toast == text { toast = "" } }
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
