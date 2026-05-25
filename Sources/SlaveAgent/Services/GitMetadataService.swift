import Foundation

enum GitMetadataService {
    static func eventsForToday(repoPaths: [String], date: String = DateSupport.dayString()) -> [WorkEvent] {
        repoPaths.flatMap { repoPath in
            commitsForToday(repoPath: repoPath, date: date)
        }
    }

    private static func commitsForToday(repoPath: String, date: String) -> [WorkEvent] {
        let trimmed = repoPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return []
        }

        let output = runGit(arguments: [
            "-C", trimmed,
            "log",
            "--since=\(date) 00:00",
            "--pretty=format:%H%x1f%ad%x1f%s",
            "--date=iso",
            "--no-merges",
            "-20"
        ])

        guard !output.isEmpty else {
            return []
        }

        return output
            .split(separator: "\n")
            .compactMap { line in
                let parts = line.split(separator: "\u{1f}", omittingEmptySubsequences: false)
                guard parts.count >= 3 else {
                    return nil
                }

                let hash = String(parts[0])
                let dateText = String(parts[1])
                let subject = String(parts[2])
                let shortstat = runGit(arguments: ["-C", trimmed, "show", "--shortstat", "--format=", hash])
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                return WorkEvent(
                    type: .gitCommit,
                    source: URL(fileURLWithPath: trimmed).lastPathComponent,
                    text: shortstat.isEmpty ? "提交：\(subject)" : "提交：\(subject)（\(shortstat)）",
                    metadata: [
                        "repo_path": trimmed,
                        "commit": hash,
                        "commit_date": dateText,
                        "shortstat": shortstat
                    ]
                )
            }
    }

    private static func runGit(arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["git"] + arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return ""
        }

        guard process.terminationStatus == 0 else {
            return ""
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
