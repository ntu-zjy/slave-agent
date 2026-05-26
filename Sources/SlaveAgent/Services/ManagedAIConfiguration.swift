import Foundation

enum ManagedAIConfiguration {
    static var baseURL: String {
        if let bundled = Bundle.main.object(forInfoDictionaryKey: "NiumaManagedAIBaseURL") as? String,
           !bundled.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return bundled.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let environment = ProcessInfo.processInfo.environment["NIUMA_MANAGED_AI_BASE_URL"] ?? ""
        return environment.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var isConfigured: Bool {
        !baseURL.isEmpty
    }
}
