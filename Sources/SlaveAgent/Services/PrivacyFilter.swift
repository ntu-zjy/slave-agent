import Foundation

enum PrivacyFilter {
    static func isBlacklisted(bundleID: String?, appName: String?, blacklist: [String]) -> Bool {
        let normalized = blacklist.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }

        let bundle = bundleID?.lowercased() ?? ""
        let app = appName?.lowercased() ?? ""

        return normalized.contains { item in
            bundle.contains(item) || app.contains(item)
        }
    }

    static func redact(_ text: String, sensitiveWords: [String]) -> (text: String, touched: Bool) {
        var result = text
        var touched = false

        for rawWord in sensitiveWords {
            let word = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty else {
                continue
            }

            if result.localizedCaseInsensitiveContains(word) {
                touched = true
                result = result.replacingOccurrences(
                    of: word,
                    with: "[已脱敏]",
                    options: [.caseInsensitive, .diacriticInsensitive]
                )
            }
        }

        return (result, touched)
    }
}
