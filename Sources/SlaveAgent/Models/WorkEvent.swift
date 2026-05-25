import Foundation

enum WorkEventType: String, Codable, CaseIterable, Identifiable {
    case audioTranscript = "audio_transcript"
    case activitySample = "activity_sample"
    case manualNote = "manual_note"
    case keyboardInput = "keyboard_input"
    case gitCommit = "git_commit"
    case marker

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .audioTranscript:
            return "语音转写"
        case .activitySample:
            return "工作活动"
        case .manualNote:
            return "手动记录"
        case .keyboardInput:
            return "键盘输入"
        case .gitCommit:
            return "Git 提交"
        case .marker:
            return "重点标记"
        }
    }
}

enum SensitivityLevel: String, Codable, CaseIterable {
    case normal
    case sensitive
    case redacted
}

struct WorkEvent: Codable, Identifiable, Equatable {
    var id: UUID
    var timestamp: Date
    var type: WorkEventType
    var source: String
    var text: String
    var metadata: [String: String]
    var sensitivity: SensitivityLevel
    var excluded: Bool

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        type: WorkEventType,
        source: String,
        text: String,
        metadata: [String: String] = [:],
        sensitivity: SensitivityLevel = .normal,
        excluded: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.type = type
        self.source = source
        self.text = text
        self.metadata = metadata
        self.sensitivity = sensitivity
        self.excluded = excluded
    }
}
