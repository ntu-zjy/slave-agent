import Foundation

enum AudioRetentionPolicy: String, Codable, CaseIterable, Identifiable {
    case deleteAfterTranscription
    case keepFailedFor24Hours
    case keepAllForToday

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deleteAfterTranscription:
            return "转写成功后删除音频"
        case .keepFailedFor24Hours:
            return "失败音频保留 24 小时"
        case .keepAllForToday:
            return "保留当天全部音频"
        }
    }
}

enum ModelCredentialMode: String, Codable, CaseIterable, Identifiable {
    case managed
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .managed:
            return "默认额度"
        case .custom:
            return "自带 API Key"
        }
    }
}

struct AppSettings: Codable, Equatable {
    static let defaultProvider = "openrouter"
    static let defaultModel = "nvidia/nemotron-3-super-120b-a12b:free"
    static let defaultBaseURL = "https://openrouter.ai/api/v1"

    var credentialMode: ModelCredentialMode
    var provider: String
    var model: String
    var baseURL: String
    var transcriptLocale: String
    var whisperCLIPath: String
    var whisperModelPath: String
    var enableKeyboardCapture: Bool
    var appBlacklist: [String]
    var sensitiveWords: [String]
    var audioRetentionPolicy: AudioRetentionPolicy
    var gitRepoPaths: [String]
    var activitySampleSeconds: Double
    var audioChunkSeconds: Double
    var audioSilenceThreshold: Double
    var keyboardFlushSeconds: Double

    static let defaults = AppSettings()

    init(
        credentialMode: ModelCredentialMode = .managed,
        provider: String = AppSettings.defaultProvider,
        model: String = AppSettings.defaultModel,
        baseURL: String = AppSettings.defaultBaseURL,
        transcriptLocale: String = "zh-CN",
        whisperCLIPath: String = "",
        whisperModelPath: String = "",
        enableKeyboardCapture: Bool = true,
        appBlacklist: [String] = [
            "com.apple.keychainaccess",
            "com.apple.systempreferences"
        ],
        sensitiveWords: [String] = [],
        audioRetentionPolicy: AudioRetentionPolicy = .keepFailedFor24Hours,
        gitRepoPaths: [String] = [],
        activitySampleSeconds: Double = 60,
        audioChunkSeconds: Double = 30,
        audioSilenceThreshold: Double = 0.003,
        keyboardFlushSeconds: Double = 45
    ) {
        self.credentialMode = credentialMode
        self.provider = provider
        self.model = model
        self.baseURL = baseURL
        self.transcriptLocale = transcriptLocale
        self.whisperCLIPath = whisperCLIPath
        self.whisperModelPath = whisperModelPath
        self.enableKeyboardCapture = enableKeyboardCapture
        self.appBlacklist = appBlacklist
        self.sensitiveWords = sensitiveWords
        self.audioRetentionPolicy = audioRetentionPolicy
        self.gitRepoPaths = gitRepoPaths
        self.activitySampleSeconds = activitySampleSeconds
        self.audioChunkSeconds = audioChunkSeconds
        self.audioSilenceThreshold = audioSilenceThreshold
        self.keyboardFlushSeconds = keyboardFlushSeconds
    }

    enum CodingKeys: String, CodingKey {
        case credentialMode
        case provider
        case model
        case baseURL
        case transcriptLocale
        case whisperCLIPath
        case whisperModelPath
        case enableKeyboardCapture
        case appBlacklist
        case sensitiveWords
        case audioRetentionPolicy
        case gitRepoPaths
        case activitySampleSeconds
        case audioChunkSeconds
        case audioSilenceThreshold
        case keyboardFlushSeconds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AppSettings.defaults

        credentialMode = try container.decodeIfPresent(ModelCredentialMode.self, forKey: .credentialMode) ?? fallback.credentialMode
        provider = try container.decodeIfPresent(String.self, forKey: .provider) ?? fallback.provider
        model = try container.decodeIfPresent(String.self, forKey: .model) ?? fallback.model
        baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL) ?? fallback.baseURL
        transcriptLocale = try container.decodeIfPresent(String.self, forKey: .transcriptLocale) ?? fallback.transcriptLocale
        whisperCLIPath = try container.decodeIfPresent(String.self, forKey: .whisperCLIPath) ?? fallback.whisperCLIPath
        whisperModelPath = try container.decodeIfPresent(String.self, forKey: .whisperModelPath) ?? fallback.whisperModelPath
        enableKeyboardCapture = try container.decodeIfPresent(Bool.self, forKey: .enableKeyboardCapture) ?? fallback.enableKeyboardCapture
        appBlacklist = try container.decodeIfPresent([String].self, forKey: .appBlacklist) ?? fallback.appBlacklist
        sensitiveWords = try container.decodeIfPresent([String].self, forKey: .sensitiveWords) ?? fallback.sensitiveWords
        audioRetentionPolicy = try container.decodeIfPresent(AudioRetentionPolicy.self, forKey: .audioRetentionPolicy) ?? fallback.audioRetentionPolicy
        gitRepoPaths = try container.decodeIfPresent([String].self, forKey: .gitRepoPaths) ?? fallback.gitRepoPaths
        activitySampleSeconds = try container.decodeIfPresent(Double.self, forKey: .activitySampleSeconds) ?? fallback.activitySampleSeconds
        audioChunkSeconds = try container.decodeIfPresent(Double.self, forKey: .audioChunkSeconds) ?? fallback.audioChunkSeconds
        audioSilenceThreshold = try container.decodeIfPresent(Double.self, forKey: .audioSilenceThreshold) ?? fallback.audioSilenceThreshold
        keyboardFlushSeconds = try container.decodeIfPresent(Double.self, forKey: .keyboardFlushSeconds) ?? fallback.keyboardFlushSeconds
    }
}
