import Foundation
import Security

enum KeychainService {
    private static let primaryService = "app.niuma.agent"
    private static let legacyServices = ["SlaveAgent"]
    private static let account = "llm-api-key"
    private static var readableServices: [String] {
        [primaryService] + legacyServices
    }

    static func loadAPIKey() -> String {
        for service in readableServices {
            var query = keychainQuery(service: service)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne

            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecSuccess, let data = item as? Data {
                return String(data: data, encoding: .utf8) ?? ""
            }
        }

        return LocalSecretStore.loadAPIKey()
    }

    static func saveAPIKey(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            deleteAllMatches()
            try? LocalSecretStore.deleteAPIKey()
            return
        }

        let data = Data(value.utf8)

        do {
            try updateExistingAPIKey(data) ?? addAPIKey(data)
            try? LocalSecretStore.deleteAPIKey()
        } catch {
            try LocalSecretStore.saveAPIKey(trimmed)
        }
    }

    private static func updateExistingAPIKey(_ data: Data) throws -> Void? {
        let update: [String: Any] = [
            kSecValueData as String: data
        ]

        let status = SecItemUpdate(keychainQuery(service: primaryService) as CFDictionary, update as CFDictionary)
        if status == errSecSuccess {
            return ()
        }
        if status != errSecItemNotFound {
            throw saveError(status)
        }

        return nil
    }

    private static func keychainQuery(service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private static func addAPIKey(_ data: Data) throws {
        var create = keychainQuery(service: primaryService)
        create[kSecValueData as String] = data
        create[kSecAttrLabel as String] = "牛马 Agent 账号密钥"

        let status = SecItemAdd(create as CFDictionary, nil)
        if status == errSecSuccess {
            return
        }

        if status == errSecDuplicateItem {
            SecItemDelete(keychainQuery(service: primaryService) as CFDictionary)
            let retryStatus = SecItemAdd(create as CFDictionary, nil)
            if retryStatus == errSecSuccess {
                return
            }
            throw saveError(retryStatus)
        }

        throw saveError(status)
    }

    private static func deleteAllMatches() {
        for service in readableServices {
            var deleteQuery = keychainQuery(service: service)
            deleteQuery[kSecMatchLimit as String] = kSecMatchLimitAll
            SecItemDelete(deleteQuery as CFDictionary)
        }
    }

    private static func saveError(_ status: OSStatus) -> NSError {
        NSError(
            domain: NSOSStatusErrorDomain,
            code: Int(status),
            userInfo: [
                NSLocalizedDescriptionKey: "账号密钥没有保存成功。请切换到默认额度，或重新打开 App 后再试一次。"
            ]
        )
    }
}

private enum LocalSecretStore {
    private static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SlaveAgent", isDirectory: true)
            .appendingPathComponent("secrets", isDirectory: true)
    }

    private static var apiKeyURL: URL {
        directory.appendingPathComponent("api-key", isDirectory: false)
    }

    static func loadAPIKey() -> String {
        guard let data = try? Data(contentsOf: apiKeyURL) else {
            return ""
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func saveAPIKey(_ value: String) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: 0o700)]
        )
        let data = Data(value.utf8)
        try data.write(to: apiKeyURL, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: 0o600)],
            ofItemAtPath: apiKeyURL.path
        )
    }

    static func deleteAPIKey() throws {
        guard FileManager.default.fileExists(atPath: apiKeyURL.path) else {
            return
        }
        try FileManager.default.removeItem(at: apiKeyURL)
    }
}
