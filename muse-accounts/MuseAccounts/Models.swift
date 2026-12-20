import Foundation
import Security

struct ProxyConfig: Codable, Equatable {
    var type: String = "none" // none / http / socks5
    var host: String = ""
    var port: Int = 0
    var username: String = ""
    var password: String = ""
}

struct Account: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var email: String = ""
    var displayName: String = ""      // Muse 名称（/identity 同步）
    var avatarPath: String = ""       // 本地缓存头像文件名
    var themeColor: String = ""
    var cookies: [String: String] = [:]
    var vmId: String = ""
    var groupSessionId: String = ""   // 群聊专用旁聊
    var proxy: ProxyConfig = ProxyConfig()
    var name: String { displayName.isEmpty ? email : displayName }
}

struct ChatSessionInfo: Identifiable, Equatable {
    var id: String
    var title: String
    var isPrimary: Bool
    var unread: Int
}

struct ChatMessage: Identifiable, Equatable {
    var id: String = UUID().uuidString
    var role: String // user / assistant / system
    var text: String = ""
    var accountId: String = "" // 群聊归属
    var time: Date = Date()
    var imageData: Data?
    var fileName: String = ""
    var fileData: Data?
    var done: Bool = true
    var commentary: Bool = false
}

struct ApprovalCard: Identifiable, Equatable {
    var id: String
    var accountId: String
    var title: String
    var detail: String
    var options: [(decision: String, label: String)] = []
    var rawJSON: String = ""
    static func == (a: ApprovalCard, b: ApprovalCard) -> Bool {
        a.id == b.id && a.accountId == b.accountId && a.title == b.title
    }
}

enum Keychain {
    static func save(_ key: String, _ data: Data) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
        var add = q
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
    static func load(_ key: String) -> Data? {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrAccount as String: key]
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }
    static func delete(_ key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
    }
}

func jsonObject(_ data: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
}
func jsonData(_ obj: Any) -> Data {
    (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
}
extension Dictionary where Key == String, Value == Any {
    func str(_ keys: String...) -> String {
        for k in keys { if let v = self[k] as? String, !v.isEmpty { return v } }
        return ""
    }
    func dict(_ key: String) -> [String: Any] { self[key] as? [String: Any] ?? [:] }
    func arr(_ key: String) -> [[String: Any]] { self[key] as? [[String: Any]] ?? [] }
}
