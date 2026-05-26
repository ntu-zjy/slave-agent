import Foundation
import Testing
@testable import SlaveAgent

struct SlaveAgentTests {
    @Test func workEventJSONLAppendAndReload() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SlaveAgentTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let date = Date(timeIntervalSince1970: 1_767_225_600)
        let store = DailyEventStore(storageRoot: root, date: date)
        let event = WorkEvent(
            timestamp: date,
            type: .manualNote,
            source: "Test",
            text: "完成日报生成器的本地存储"
        )

        try store.append(event)
        #expect(store.events.count == 1)

        let reloaded = DailyEventStore(storageRoot: root, date: date)
        #expect(reloaded.events.count == 1)
        #expect(reloaded.events.first?.text == event.text)
        #expect(reloaded.events.first?.type == .manualNote)
    }

    @Test func sensitiveWordRedaction() {
        let result = PrivacyFilter.redact("今天和 ACME 客户对齐了报价", sensitiveWords: ["ACME", "报价"])
        #expect(result.touched)
        #expect(result.text == "今天和 [已脱敏] 客户对齐了[已脱敏]")
    }

    @Test func blacklistMatchesBundleIDOrAppName() {
        #expect(
            PrivacyFilter.isBlacklisted(
                bundleID: "com.apple.keychainaccess",
                appName: "Keychain Access",
                blacklist: ["keychain"]
            )
        )

        #expect(
            PrivacyFilter.isBlacklisted(
                bundleID: "com.example.chat",
                appName: "私人聊天",
                blacklist: ["私人"]
            )
        )

        #expect(
            !PrivacyFilter.isBlacklisted(
                bundleID: "com.microsoft.VSCode",
                appName: "Code",
                blacklist: ["Safari"]
            )
        )
    }

    @Test func digestMarkdownExport() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SlaveAgentTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = DailyEventStore(storageRoot: root)
        let digest = DailyDigest(
            date: store.activeDate,
            materials: .empty,
            reports: ReportDrafts(
                concise: "完成 MVP 骨架。",
                normal: "完成牛马 Agent MVP 骨架和本地事件流。",
                leadership: "推进日报自动化 MVP，降低重复汇报成本。",
                technical: "实现 SwiftUI macOS App 与 Python sidecar。"
            ),
            standup: StandupDraft(
                yesterday: ["完成本地存储"],
                today: ["接入 OpenHands"],
                blockers: ["等待 API Key 配置"]
            ),
            followups: [],
            excludedSensitiveItems: [],
            sourceEventIDs: []
        )

        try store.saveDigest(digest)
        let markdown = store.exportMarkdown()
        #expect(markdown.contains("完成 MVP 骨架"))
        #expect(markdown.contains("站会稿"))

        let exportURL = try store.saveMarkdownExport()
        #expect(FileManager.default.fileExists(atPath: exportURL.path))
    }

    @Test func appSettingsDecodesLegacyPayloadWithKeyboardDefaults() throws {
        let legacy = """
        {
          "provider": "openai",
          "model": "openai/gpt-4o-mini",
          "baseURL": "",
          "transcriptLocale": "zh-CN",
          "appBlacklist": [],
          "sensitiveWords": [],
          "audioRetentionPolicy": "keepFailedFor24Hours",
          "gitRepoPaths": [],
          "activitySampleSeconds": 60,
          "audioChunkSeconds": 60
        }
        """

        let settings = try DateSupport.jsonDecoder.decode(AppSettings.self, from: Data(legacy.utf8))
        #expect(settings.credentialMode == .managed)
        #expect(settings.enableKeyboardCapture)
        #expect(settings.keyboardFlushSeconds == 45)
        #expect(settings.audioSilenceThreshold == 0.003)
        #expect(settings.whisperCLIPath.isEmpty)
        #expect(settings.whisperModelPath.isEmpty)
    }

    @Test func appSettingsDefaultsUseOpenRouterManagedMode() {
        let settings = AppSettings.defaults
        #expect(settings.credentialMode == .managed)
        #expect(settings.provider == "openrouter")
        #expect(settings.model == "nvidia/nemotron-3-super-120b-a12b:free")
        #expect(settings.baseURL == "https://openrouter.ai/api/v1")
    }

    @Test func appSettingsStoreMigratesOldDefaultModel() throws {
        let suiteName = "SlaveAgentTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacy = """
        {
          "provider": "openai",
          "model": "openai/gpt-4o-mini",
          "baseURL": "",
          "transcriptLocale": "zh-CN"
        }
        """

        defaults.set(Data(legacy.utf8), forKey: "SlaveAgent.AppSettings.v1")
        let store = AppSettingsStore(defaults: defaults)
        #expect(store.settings.credentialMode == .managed)
        #expect(store.settings.provider == AppSettings.defaultProvider)
        #expect(store.settings.model == AppSettings.defaultModel)
        #expect(store.settings.baseURL == AppSettings.defaultBaseURL)
    }

    @Test func keyboardInputEventCodableRoundTrip() throws {
        let event = WorkEvent(
            type: .keyboardInput,
            source: "键盘 · Code",
            text: "实现分段阅读",
            metadata: ["bundle_id": "com.microsoft.VSCode"]
        )

        let data = try DateSupport.jsonEncoder.encode(event)
        let decoded = try DateSupport.jsonDecoder.decode(WorkEvent.self, from: data)
        #expect(decoded.type == .keyboardInput)
        #expect(decoded.text == event.text)
    }

    @Test func keyboardTextDiffAllowsSmallCommittedChineseInsertions() {
        let diff = TextDiff.between("今天完成", "今天完成权限修复")
        #expect(diff.inserted == "权限修复")
        #expect(diff.removedCount == 0)
        #expect(diff.looksLikeSingleEdit)
    }

    @Test func keyboardFallbackSuppressesRawPinyinForChineseInputSource() {
        #expect(
            KeyboardFallbackPolicy.shouldSuppressRawFallback(
                text: "zhong wen api key",
                keyCode: 6,
                isLikelyCJKInputSource: true
            )
        )
        #expect(
            !KeyboardFallbackPolicy.shouldSuppressRawFallback(
                text: "中文",
                keyCode: 6,
                isLikelyCJKInputSource: true
            )
        )
        #expect(
            !KeyboardFallbackPolicy.shouldSuppressRawFallback(
                text: "zhong wen",
                keyCode: 6,
                isLikelyCJKInputSource: false
            )
        )
        #expect(KeyboardFallbackPolicy.shouldSuppressUnverifiedFallback(text: "zhong wen", keyCode: 6))
        #expect(!KeyboardFallbackPolicy.shouldSuppressUnverifiedFallback(text: "中文", keyCode: 6))
        #expect(!KeyboardFallbackPolicy.shouldSuppressUnverifiedFallback(text: "", keyCode: 51))
        #expect(
            KeyboardFallbackPolicy.shouldSuppressCompositionDiff(
                inserted: "yi g",
                keyCode: 5,
                isLikelyCJKInputSource: true
            )
        )
        #expect(
            !KeyboardFallbackPolicy.shouldSuppressCompositionDiff(
                inserted: "一个",
                keyCode: 5,
                isLikelyCJKInputSource: true
            )
        )
        #expect(
            KeyboardFallbackPolicy.committedTextFromCompositionDiff(
                inserted: "j将 yi g一个",
                keyCode: 5,
                isLikelyCJKInputSource: true
            ) == "将一个"
        )
        #expect(
            KeyboardFallbackPolicy.committedTextFromCompositionDiff(
                inserted: "API 接口",
                keyCode: 5,
                isLikelyCJKInputSource: true
            ) == "API 接口"
        )
    }

    @Test func digestNormalizationDropsUnknownSourceIDs() throws {
        let eventID = UUID()
        let unknownID = UUID()
        let service = AgentWorkerService()
        let digest = try service.normalizeDigest(
            [
                "date": "2026-05-25",
                "materials": [
                    "completed": [
                        [
                            "id": "not-a-uuid",
                            "title": "完成打包脚本",
                            "detail": "新增自包含 release 打包流程。",
                            "sourceEventIDs": [eventID.uuidString, unknownID.uuidString]
                        ]
                    ]
                ],
                "reports": [
                    "concise": "完成打包脚本。"
                ],
                "sourceEventIDs": [eventID.uuidString, unknownID.uuidString]
            ],
            date: "2026-05-25",
            eventIDs: [eventID]
        )

        #expect(digest.materials.completed.count == 1)
        #expect(digest.materials.completed.first?.sourceEventIDs == [eventID])
        #expect(digest.sourceEventIDs == [eventID])
        #expect(digest.reports.concise == "完成打包脚本。")
    }
}
