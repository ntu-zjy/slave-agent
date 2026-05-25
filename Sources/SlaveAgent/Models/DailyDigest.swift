import Foundation

struct DigestItem: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var detail: String
    var sourceEventIDs: [UUID]

    init(id: UUID = UUID(), title: String, detail: String, sourceEventIDs: [UUID] = []) {
        self.id = id
        self.title = title
        self.detail = detail
        self.sourceEventIDs = sourceEventIDs
    }
}

struct DigestMaterials: Codable, Equatable {
    var completed: [DigestItem]
    var communications: [DigestItem]
    var investigations: [DigestItem]
    var risks: [DigestItem]
    var tomorrow: [DigestItem]

    static let empty = DigestMaterials(
        completed: [],
        communications: [],
        investigations: [],
        risks: [],
        tomorrow: []
    )
}

struct ReportDrafts: Codable, Equatable {
    var concise: String
    var normal: String
    var leadership: String
    var technical: String

    static let empty = ReportDrafts(concise: "", normal: "", leadership: "", technical: "")
}

struct StandupDraft: Codable, Equatable {
    var yesterday: [String]
    var today: [String]
    var blockers: [String]

    static let empty = StandupDraft(yesterday: [], today: [], blockers: [])
}

struct DailyDigest: Codable, Equatable {
    var date: String
    var materials: DigestMaterials
    var reports: ReportDrafts
    var standup: StandupDraft
    var followups: [DigestItem]
    var excludedSensitiveItems: [DigestItem]
    var sourceEventIDs: [UUID]

    static func empty(date: String) -> DailyDigest {
        DailyDigest(
            date: date,
            materials: .empty,
            reports: .empty,
            standup: .empty,
            followups: [],
            excludedSensitiveItems: [],
            sourceEventIDs: []
        )
    }
}
