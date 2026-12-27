import Foundation
import Security

/// Keeps the OpenAI key in the Mac's Keychain, the same locked place Safari keeps
/// passwords. It is never written to a file, a log or GitHub.
///
/// An "API key" works like a password for one program. Anyone who has it can spend
/// money on your account, so it needs the same care.
struct KeyKeeper {

    var service = "com.churchlh.photobooth.openai"

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "api-key"]
    }

    /// Looks for a key without opening it, so macOS has no reason to ask permission.
    var hasKey: Bool { SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess }

    func read() -> String? {
        var ask = query
        ask[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func save(_ key: String) -> Bool {
        remove()
        var item = query
        item[kSecValueData] = Data(key.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func remove() {
        SecItemDelete(query as CFDictionary)
    }
}
