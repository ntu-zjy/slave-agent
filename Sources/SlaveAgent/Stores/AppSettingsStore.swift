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
            settings = decoded
        } else {
            settings = .defaults
        }

        apiKey = KeychainService.loadAPIKey()
    }

    func save() {
        do {
            let data = try DateSupport.jsonEncoder.encode(settings)
            defaults.set(data, forKey: key)
            try KeychainService.saveAPIKey(apiKey)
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
}
