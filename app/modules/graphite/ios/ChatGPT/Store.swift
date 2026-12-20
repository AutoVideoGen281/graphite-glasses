import Foundation
import Security

protocol Store: Sendable {
    func read(_ name: String) -> Data?
    func write(_ name: String, _ data: Data?)
}

/// The iPhone's Keychain. It stays on this phone and can be read while the phone is locked,
/// because the glasses must be able to ask then.
struct KeychainStore: Store {
    private func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "graphite.chatgpt", kSecAttrAccount: name]
    }

    func read(_ name: String) -> Data? {
        var out: CFTypeRef?
        let q = query(name).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    func write(_ name: String, _ data: Data?) {
        guard let data else { SecItemDelete(query(name) as CFDictionary); return }
        let new: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(query(name) as CFDictionary, new as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query(name).merging(new) { $1 } as CFDictionary, nil)
        }
    }
}
