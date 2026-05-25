import AppKit
import Combine
import Foundation

enum RecordingState: String {
    case stopped
    case recording
    case paused

    var title: String {
        switch self {
        case .stopped:
            return "未记录"
        case .recording:
            return "记录中"
        case .paused:
            return "已暂停"
        }
    }

    var systemImage: String {
        switch self {
        case .stopped:
            return "briefcase"
        case .recording:
            return "record.circle.fill"
        case .paused:
            return "pause.circle.fill"
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    let settingsStore: AppSettingsStore
    let eventStore: DailyEventStore

    @Published var recordingState: RecordingState = .stopped
    @Published var statusMessage = "准备开工。"
    @Published var generationError: String?
    @Published var isGenerating = false
    @Published var audioCaptureState: AudioCaptureState = .idle
    @Published var lastAudioTranscript: WorkEvent?
    @Published var isKeyboardCapturing = false
    @Published var keyboardCaptureMessage = "键盘未启动"
    @Published var lastKeyboardInput: WorkEvent?
    @Published var privacyPermissions: PrivacyPermissionSnapshot = .unknown

    private let activityMonitor = ActivityMonitorService()
    private let keyboardMonitor = KeyboardMonitorService()
    private let agentWorker = AgentWorkerService()
    private let audioService: AudioTranscriptionService

    init(
        settingsStore: AppSettingsStore = AppSettingsStore(),
        eventStore: DailyEventStore = DailyEventStore()
    ) {
        self.settingsStore = settingsStore
        self.eventStore = eventStore
        self.audioService = AudioTranscriptionService(storageRoot: eventStore.storageRoot)
        refreshPrivacyPermissions()
    }

    func startRecording() {
        startKeyboardCapture()
        startAudioCapture()
    }

    func startKeyboardCapture() {
        guard !isKeyboardCapturing else {
            return
        }

        settingsStore.save()
        eventStore.refreshToday()
        refreshPrivacyPermissions()
        startActivityIfNeeded()

        let started = keyboardMonitor.start(
            settingsProvider: { [weak self] in self?.settingsStore.settings ?? .defaults },
            eventHandler: { [weak self] event in
                Task { @MainActor in
                    self?.appendKeyboardEvent(event)
                }
            },
            errorHandler: { [weak self] message in
                Task { @MainActor in
                    self?.keyboardCaptureMessage = message
                    self?.statusMessage = message
                }
            }
        )

        if started {
            isKeyboardCapturing = true
            keyboardCaptureMessage = "键盘记录中，输入会按段写入时间线。"
            appendEvent(WorkEvent(type: .marker, source: "系统", text: "开始键盘记录"))
            statusMessage = "键盘记录已开启。"
            refreshPrivacyPermissions()
        } else {
            refreshPrivacyPermissions()
            stopActivityIfIdle()
        }

        updateRecordingState()
    }

    func stopKeyboardCapture() {
        guard isKeyboardCapturing else {
            return
        }

        keyboardMonitor.stop()
        isKeyboardCapturing = false
        keyboardCaptureMessage = "键盘未启动"
        appendEvent(WorkEvent(type: .marker, source: "系统", text: "结束键盘记录"))
        statusMessage = "键盘记录已停止。"
        stopActivityIfIdle()
        updateRecordingState()
    }

    func startAudioCapture() {
        guard !audioService.isRecording else {
            return
        }

        settingsStore.save()
        eventStore.refreshToday()
        refreshPrivacyPermissions()
        startActivityIfNeeded()
        statusMessage = "正在启动语音记录..."

        Task {
            do {
                try await audioService.requestPermissions()
                refreshPrivacyPermissions()
                try audioService.start(
                    settings: settingsStore.settings,
                    eventHandler: { [weak self] event in
                        Task { @MainActor in
                            self?.appendAudioEvent(event)
                        }
                    },
                    errorHandler: { [weak self] message in
                        Task { @MainActor in
                            self?.statusMessage = message
                        }
                    },
                    stateHandler: { [weak self] state in
                        Task { @MainActor in
                            self?.audioCaptureState = state
                        }
                    }
                )
                appendEvent(WorkEvent(type: .marker, source: "系统", text: "开始语音记录"))
                statusMessage = "语音记录已开启。"
                updateRecordingState()
            } catch {
                refreshPrivacyPermissions()
                statusMessage = "语音未启动：\(error.localizedDescription)"
                audioCaptureState = .unavailable(error.localizedDescription, chunkSeconds: settingsStore.settings.audioChunkSeconds)
                stopActivityIfIdle()
                updateRecordingState()
            }
        }
    }

    func stopAudioCapture() {
        guard audioService.isRecording else {
            return
        }

        audioService.stop()
        appendEvent(WorkEvent(type: .marker, source: "系统", text: "结束语音记录"))
        statusMessage = "语音记录已停止，最后一段会继续转写。"
        stopActivityIfIdle()
        updateRecordingState()
    }

    private func startActivityIfNeeded() {
        guard !activityMonitor.isRunning else {
            return
        }
        activityMonitor.start(
            interval: settingsStore.settings.activitySampleSeconds,
            settingsProvider: { [weak self] in self?.settingsStore.settings ?? .defaults },
            eventHandler: { [weak self] event in
                Task { @MainActor in
                    self?.appendEvent(event)
                }
            }
        )
    }

    private func stopActivityIfIdle() {
        if !audioService.isRecording && !isKeyboardCapturing {
            activityMonitor.stop()
        }
    }

    func pauseRecording() {
        guard recordingState == .recording else {
            return
        }
        audioService.pause()
        activityMonitor.stop()
        keyboardMonitor.pause()
        if audioService.isRecording {
            audioCaptureState = .paused(chunkSeconds: settingsStore.settings.audioChunkSeconds)
        }
        keyboardCaptureMessage = isKeyboardCapturing ? "键盘已暂停" : keyboardCaptureMessage
        recordingState = .paused
        appendEvent(WorkEvent(type: .marker, source: "系统", text: "暂停工作记录"))
        statusMessage = "已暂停，私事就让它留在私事里。"
    }

    func resumeRecording() {
        guard recordingState == .paused else {
            return
        }
        audioService.resume()
        if audioService.isRecording {
            audioCaptureState = .recording(startedAt: Date(), chunkSeconds: settingsStore.settings.audioChunkSeconds)
        }
        startActivityIfNeeded()
        keyboardMonitor.resume()
        keyboardCaptureMessage = isKeyboardCapturing ? "键盘记录中，输入会按段写入时间线。" : keyboardCaptureMessage
        recordingState = .recording
        appendEvent(WorkEvent(type: .marker, source: "系统", text: "继续工作记录"))
        statusMessage = "继续记录。"
    }

    func stopRecording() {
        guard recordingState != .stopped else {
            return
        }
        let hadAudio = audioService.isRecording
        audioService.stop()
        activityMonitor.stop()
        keyboardMonitor.stop()
        isKeyboardCapturing = false
        keyboardCaptureMessage = "键盘未启动"
        audioCaptureState = hadAudio ? .transcribing(chunkSeconds: settingsStore.settings.audioChunkSeconds) : .idle
        collectGitMetadata()
        recordingState = .stopped
        appendEvent(WorkEvent(type: .marker, source: "系统", text: "结束工作记录"))
        statusMessage = "今天的素材已经收好，可以生成日报。"
    }

    func addManualNote(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return
        }

        let filtered = PrivacyFilter.redact(trimmed, sensitiveWords: settingsStore.settings.sensitiveWords)
        appendEvent(
            WorkEvent(
                type: .manualNote,
                source: "Quick Capture",
                text: filtered.text,
                sensitivity: filtered.touched ? .redacted : .normal
            )
        )
    }

    func collectGitMetadata() {
        let existingCommits = Set(eventStore.events.compactMap { $0.metadata["commit"] })
        let gitEvents = GitMetadataService.eventsForToday(repoPaths: settingsStore.settings.gitRepoPaths)
            .filter { event in
                guard let commit = event.metadata["commit"] else {
                    return true
                }
                return !existingCommits.contains(commit)
            }

        for event in gitEvents {
            appendEvent(event)
        }

        if !gitEvents.isEmpty {
            statusMessage = "已同步 \(gitEvents.count) 条 Git 提交。"
        }
    }

    func generateDigest() {
        guard !isGenerating else {
            return
        }

        settingsStore.save()
        collectGitMetadata()
        eventStore.refreshToday()

        isGenerating = true
        generationError = nil
        statusMessage = "正在把今天能写的事捞出来..."

        Task {
            do {
                let digest = try await agentWorker.generateDigest(
                    date: eventStore.activeDate,
                    inputURL: eventStore.eventsURL(),
                    outputURL: eventStore.digestURL(),
                    settings: settingsStore.settings,
                    apiKey: settingsStore.apiKey
                )
                try eventStore.saveDigest(digest)
                statusMessage = "日报草稿生成好了。"
            } catch {
                generationError = error.localizedDescription
                statusMessage = "生成失败：\(error.localizedDescription)"
            }

            isGenerating = false
        }
    }

    func deleteToday() {
        stopRecording()
        do {
            try eventStore.deleteToday()
            statusMessage = "今天的本地记录已删除。"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func copyMarkdownToPasteboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(eventStore.exportMarkdown(), forType: .string)
        statusMessage = "Markdown 已复制。"
    }

    func saveMarkdownFile() {
        do {
            let url = try eventStore.saveMarkdownExport()
            statusMessage = "Markdown 已保存：\(url.lastPathComponent)"
        } catch {
            statusMessage = "保存 Markdown 失败：\(error.localizedDescription)"
        }
    }

    func revealStorage() {
        NSWorkspace.shared.activateFileViewerSelecting([eventStore.dayDirectory()])
    }

    func revealModelsDirectory() {
        let directory = eventStore.storageRoot.appendingPathComponent("models", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([directory])
    }

    func openPrivacySettings(_ pane: PrivacyPane) {
        guard let url = URL(string: pane.urlString) else {
            return
        }
        NSWorkspace.shared.open(url)
        schedulePrivacyRefresh()
    }

    func requestPrivacyPermission(_ pane: PrivacyPane) {
        switch pane {
        case .microphone:
            Task {
                let status = await PrivacyPermissionService.requestMicrophoneAccess()
                var snapshot = privacyPermissions
                snapshot.microphone = status
                privacyPermissions = snapshot
                if !status.isAuthorized {
                    openPrivacySettings(.microphone)
                }
            }
        case .screenRecording:
            var snapshot = privacyPermissions
            snapshot.screenRecording = PrivacyPermissionService.requestScreenRecordingAccess()
            privacyPermissions = snapshot
            if !snapshot.screenRecording.isAuthorized {
                openPrivacySettings(.screenRecording)
            }
        case .inputMonitoring:
            var snapshot = privacyPermissions
            snapshot.inputMonitoring = PrivacyPermissionService.requestInputMonitoringAccess()
            privacyPermissions = snapshot
            if !snapshot.inputMonitoring.isAuthorized {
                openPrivacySettings(.inputMonitoring)
            }
        }
        schedulePrivacyRefresh()
    }

    func refreshPrivacyPermissions() {
        privacyPermissions = PrivacyPermissionService.currentSnapshot()
    }

    private func schedulePrivacyRefresh() {
        Task { [weak self] in
            for seconds in [1.0, 3.0, 8.0] {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                self?.refreshPrivacyPermissions()
            }
        }
    }

    private func appendEvent(_ event: WorkEvent) {
        do {
            try eventStore.append(event)
        } catch {
            statusMessage = "写入本地事件失败：\(error.localizedDescription)"
        }
    }

    private func appendAudioEvent(_ event: WorkEvent) {
        appendEvent(event)
        if event.type == .audioTranscript {
            lastAudioTranscript = event
            statusMessage = "已转写一段语音。"
        }
    }

    private func appendKeyboardEvent(_ event: WorkEvent) {
        appendEvent(event)
        if event.type == .keyboardInput {
            lastKeyboardInput = event
            keyboardCaptureMessage = "已记录一段键盘输入。"
            statusMessage = "已记录一段键盘输入。"
        }
    }

    private func updateRecordingState() {
        recordingState = (audioService.isRecording || isKeyboardCapturing) ? .recording : .stopped
    }
}

enum PrivacyPane {
    case microphone
    case screenRecording
    case inputMonitoring

    var urlString: String {
        switch self {
        case .microphone:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .screenRecording:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .inputMonitoring:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        }
    }
}
