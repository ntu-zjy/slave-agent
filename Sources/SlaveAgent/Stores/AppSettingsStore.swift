import Combine
import Foundation

final class AppSettingsStore: ObservableObject {
    @Published var settings: AppSettings
    @Published var apiKey: String
    @Published var saveError: String?

    private let defaults: UserDefaults
    private let key = "SlaveAgent.AppSettings.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let data = defaults.data(forKey: key),
           let decoded = try? DateSupport.jsonDecoder.decode(AppSettings.self, from: data) {
            settings = Self.migratedSettings(decoded, from: data)
        } else {
            settings = .defaults
        }

        apiKey = KeychainService.loadAPIKey()
    }

    func save() {
        do {
            let data = try DateSupport.jsonEncoder.encode(settings)
            defaults.set(data, forKey: key)
            if settings.credentialMode == .custom {
                try KeychainService.saveAPIKey(apiKey)
            }
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

    func resetPrivacyRules() {
        settings.appBlacklist = AppSettings.defaults.appBlacklist
        settings.sensitiveWords = []
        save()
    }

    private static func migratedSettings(_ settings: AppSettings, from data: Data) -> AppSettings {
        var migrated = settings
        let storedObject = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let hadCredentialMode = storedObject?["credentialMode"] != nil

        if !hadCredentialMode,
           migrated.provider == "openai",
           migrated.model == "openai/gpt-4o-mini",
           migrated.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            migrated.provider = AppSettings.defaultProvider
            migrated.model = AppSettings.defaultModel
            migrated.baseURL = AppSettings.defaultBaseURL
        }

        return migrated
    }
}
