import Combine
import Foundation

final class DailyEventStore: ObservableObject {
    @Published private(set) var events: [WorkEvent] = []
    @Published private(set) var digest: DailyDigest?
    @Published private(set) var activeDate: String

    let storageRoot: URL
    private let fileManager: FileManager

    init(
        storageRoot: URL = DailyEventStore.defaultStorageRoot(),
        fileManager: FileManager = .default,
        date: Date = Date()
    ) {
        self.storageRoot = storageRoot
        self.fileManager = fileManager
        self.activeDate = DateSupport.dayString(for: date)
        load(date: activeDate)
    }

    static func defaultStorageRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("SlaveAgent", isDirectory: true)
    }

    func dayDirectory(for date: String? = nil) -> URL {
        storageRoot
            .appendingPathComponent("days", isDirectory: true)
            .appendingPathComponent(date ?? activeDate, isDirectory: true)
    }

    func eventsURL(for date: String? = nil) -> URL {
        dayDirectory(for: date).appendingPathComponent("events.jsonl")
    }

    func digestURL(for date: String? = nil) -> URL {
        dayDirectory(for: date).appendingPathComponent("digest.json")
    }

    func load(date: String) {
        activeDate = date
        events = loadEvents(date: date)
        digest = loadDigest(date: date)
    }

    func refreshToday() {
        let today = DateSupport.dayString()
        if today != activeDate {
            load(date: today)
        } else {
            events = loadEvents(date: activeDate)
            digest = loadDigest(date: activeDate)
        }
    }

    func append(_ event: WorkEvent) throws {
        try ensureDayDirectory()
        var storedEvent = event
        storedEvent.excluded = storedEvent.excluded || storedEvent.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let data = try DateSupport.jsonEncoder.encode(storedEvent)
        let line = data + Data("\n".utf8)
        let url = eventsURL()

        if !fileManager.fileExists(atPath: url.path) {
            fileManager.createFile(atPath: url.path, contents: nil)
        }

        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
        try handle.close()
        events.append(storedEvent)
    }

    func saveDigest(_ newDigest: DailyDigest) throws {
        try ensureDayDirectory()
        let data = try DateSupport.jsonEncoder.encode(newDigest)
        try data.write(to: digestURL(), options: [.atomic])
        digest = newDigest
    }

    func deleteToday() throws {
        let directory = dayDirectory()
        if fileManager.fileExists(atPath: directory.path) {
            try fileManager.removeItem(at: directory)
        }
        events = []
        digest = nil
    }

    func exportMarkdown() -> String {
        guard let digest else {
            return "# \(activeDate) 日报\n\n暂无日报内容。"
        }

        return """
        # \(digest.date) 日报

        ## 简洁版
        \(digest.reports.concise)

        ## 正常版
        \(digest.reports.normal)

        ## 给领导看的版
        \(digest.reports.leadership)

        ## 技术细节版
        \(digest.reports.technical)

        ## 站会稿
        昨天：\(digest.standup.yesterday.joined(separator: "；"))
        今天：\(digest.standup.today.joined(separator: "；"))
        Blocker：\(digest.standup.blockers.joined(separator: "；"))
        """
    }

    func saveMarkdownExport() throws -> URL {
        try ensureDayDirectory()
        let url = dayDirectory().appendingPathComponent("report.md")
        try Data(exportMarkdown().utf8).write(to: url, options: [.atomic])
        return url
    }

    private func loadEvents(date: String) -> [WorkEvent] {
        let url = eventsURL(for: date)
        guard let data = try? Data(contentsOf: url),
              let contents = String(data: data, encoding: .utf8) else {
            return []
        }

        return contents
            .split(separator: "\n")
            .compactMap { line in
                guard let lineData = String(line).data(using: .utf8) else {
                    return nil
                }
                return try? DateSupport.jsonDecoder.decode(WorkEvent.self, from: lineData)
            }
            .sorted { $0.timestamp < $1.timestamp }
    }

    private func loadDigest(date: String) -> DailyDigest? {
        let url = digestURL(for: date)
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? DateSupport.jsonDecoder.decode(DailyDigest.self, from: data)
    }

    private func ensureDayDirectory() throws {
        try fileManager.createDirectory(at: dayDirectory(), withIntermediateDirectories: true)
    }
}

private extension Data {
    static func + (left: Data, right: Data) -> Data {
        var data = Data()
        data.append(left)
        data.append(right)
        return data
    }
}
