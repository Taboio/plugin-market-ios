import Foundation
import Observation
import SwiftUI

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

@Observable
@MainActor
final class Store {
    var skills: [Skill] = []
    var manifest: Manifest?
    var syncing = false
    var lastSync: String = ""
    var toast: String = ""

    static let manifestURL = URL(string: "https://raw.githubusercontent.com/Taboio/plugin-market-ios/main/data/manifest.json")!
    static let skillsURL = URL(string: "https://raw.githubusercontent.com/Taboio/plugin-market-ios/main/data/skills.json")!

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
        // 本地缓存覆盖（上次同步到的最新版）
        if let data = try? Data(contentsOf: cacheURL("manifest")),
           let decoded = try? JSONDecoder().decode(Manifest.self, from: data) {
            manifest = decoded
        }
        if let data = try? Data(contentsOf: cacheURL("skills")),
           let decoded = try? JSONDecoder().decode([Skill].self, from: data), !decoded.isEmpty {
            skills = decoded
        }
    }

    private func cacheURL(_ name: String) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(name)-cache.json")
    }

    func refresh(announce: Bool = false) async {
        if syncing { return }
        syncing = true
        defer { syncing = false }
        let oldInstalled = installedNames
        do {
            var req = URLRequest(url: Self.manifestURL)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 15
            let (mData, _) = try await URLSession.shared.data(for: req)
            let newManifest = try JSONDecoder().decode(Manifest.self, from: mData)
            var req2 = URLRequest(url: Self.skillsURL)
            req2.cachePolicy = .reloadIgnoringLocalCacheData
            req2.timeoutInterval = 20
            let (sData, _) = try await URLSession.shared.data(for: req2)
            let newSkills = try JSONDecoder().decode([Skill].self, from: sData)
            let added = Set(newManifest.installed.map(\.name)).subtracting(oldInstalled)
            withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) {
                manifest = newManifest
                if !newSkills.isEmpty { skills = newSkills }
            }
            try? mData.write(to: cacheURL("manifest"))
            try? sData.write(to: cacheURL("skills"))
            let fmt = DateFormatter()
            fmt.dateFormat = "HH:mm"
            lastSync = fmt.string(from: Date())
            if !added.isEmpty && !oldInstalled.isEmpty {
                showToast("已同步：新装了 \(added.count) 个技能")
            } else if announce {
                showToast("已是最新")
            }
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
        showToast("已复制，发给雷军就行")
    }
}
