import Foundation
import Security

struct RefreshKeychain {
    private let service: String

    init(service: String = "dev.betterspot.player.spotify") {
        self.service = service
    }

    func read(clientID: String) throws -> String? {
        var query = itemQuery(clientID: clientID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8) else {
            throw KeychainFailure.read
        }
        return token
    }

    func save(_ token: String, clientID: String) throws {
        let query = itemQuery(clientID: clientID)
        let attributes = [kSecValueData as String: Data(token.utf8)] as CFDictionary
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes)

        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else { throw KeychainFailure.save }

        var newItem = query
        newItem[kSecValueData as String] = Data(token.utf8)
        let addStatus = SecItemAdd(newItem as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw KeychainFailure.save }
    }

    func remove(clientID: String) throws {
        let status = SecItemDelete(itemQuery(clientID: clientID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainFailure.remove
        }
    }

    private func itemQuery(clientID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: clientID
        ]
    }
}

private enum KeychainFailure: LocalizedError {
    case read
    case save
    case remove

    var errorDescription: String? {
        switch self {
        case .read: return "Could not read the saved Spotify sign-in from Keychain."
        case .save: return "Could not save the Spotify sign-in to Keychain."
        case .remove: return "Could not remove the saved Spotify sign-in from Keychain."
        }
    }
}
