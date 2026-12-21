import Foundation
import Security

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
    (try? JSONSerialization.jsonObject(with : data)) as? [String : Any] ?? [:]
}
func jsonData(_ obj: Any) -> Data {
    (try? JSONSerialization.data(withJSONObject : obj)) ?? Data("{}".utf8)
}
extension Dictionary where Key == String, Value == Any {
    func str(_ keys: String...) -> String {
        for k in keys { if let v = self[k] as? String, !v.isEmpty { return v } }
        return ""
    }
    func dict(_ key: String) -> [String: Any] { self[key] as? [String : Any] ?? [:] }
    func arr(_ key: String) -> [[String: Any]] { self[key] as? [[String : Any]] ?? [] }
    func num(_ key: String) -> Double {
        if let v = self[key] as? Double { return v }
        if let v = self[key] as? Int { return Double(v) }
        if let v = self[key] as? String { return Double(v) ?? 0 }
        return 0
    }
    func bool(_ key: String) -> Bool {
        if let v = self[key] as? Bool { return v }
        if let v = self[key] as? Int { return v != 0 }
        return false
    }
}

struct RelayAccount: Identifiable, Equatable {
    var id: String          // endpoint|accountId
    var accountId: String
    var endpoint: String    // aws / cf
    var name: String
    var email: String
    var status: String
    var avatarRelayPath: String
    var themeColor: String
    var displayName: String { name.isEmpty ? email  : name }
    var online: Bool { status == "connected" || status == "logged_in" || status == "subscribed" }
}

struct Msg: Identifiable, Equatable {
    var id: String
    var role: String        // user / assistant
    var text: String
    var accountKey: String  // 归属账号（群聊）
    var sessionId: String
    var mediaPaths: [String] = []
    var options: [String] = [] // 选项按钮（create_options）
    var time: Date = Date()
    var done: Bool = true
    var seq: Int = 0 // 同时间戳时的稳定排序键（服务端返回顺序）
}

struct SessionInfo: Identifiable, Equatable {
    var id: String          // accountKey|sessionId
    var accountKey: String
    var sessionId: String
    var title: String
    var isPrimary: Bool
    var unread: Int
    var serverUnread: Int = 0
}

struct Approval: Identifiable, Equatable {
    var id: String          // accountKey|approvalId
    var accountKey: String
    var approvalId: String
    var title: String
    var detail: String
    var options: [(decision: String, label: String)] = []
    static func == (a: Approval, b: Approval) -> Bool { a.id == b.id && a.title == b.title }
}

struct TaskItem: Identifiable, Equatable, Codable {
    var id: String
    var title: String
    var status: String      // 进行中 / 已完成 / 失败
    var accountKey: String
    var time: Date = Date()
}

struct SpaceItem: Identifiable, Equatable {
    var id: String
    var serverId: String = ""
    var name: String
    var desc: String
    var endpoint: String
    var url: String = ""
    var assetId: String = ""
    var accountKey: String = ""
    var sessionId: String = ""
    var status: String = ""
}
