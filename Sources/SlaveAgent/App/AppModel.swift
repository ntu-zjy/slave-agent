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
    @Published var generationProgress: DigestGenerationProgress?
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
    private var generationTask: Task<Void, Never>?
    private var clearGenerationProgressTask: Task<Void, Never>?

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

        guard privacyPermissions.inputMonitoring.isAuthorized else {
            requestPrivacyPermission(.inputMonitoring)
            keyboardCaptureMessage = "请先在系统设置里打开输入监控，然后退出并重新打开 App。"
            statusMessage = "已打开输入监控设置。请打开“牛马 Agent”的开关；如果已经打开，请先关闭再打开。"
            updateRecordingState()
            return
        }

        guard privacyPermissions.accessibility.isAuthorized else {
            requestPrivacyPermission(.accessibility)
            keyboardCaptureMessage = "还需要打开辅助功能，中文输入才会按提交后的文字记录。"
            statusMessage = "已打开辅助功能设置。请打开“牛马 Agent”的开关，然后重新打开 App。"
            updateRecordingState()
            return
        }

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

        clearGenerationProgressTask?.cancel()
        settingsStore.save()
        collectGitMetadata()
        eventStore.refreshToday()

        let currentEventCount = eventStore.events.count
        guard currentEventCount > 0 else {
            generationError = "先记录一些素材，再生成日报。"
            statusMessage = generationError ?? "先记录一些素材。"
            return
        }

        isGenerating = true
        generationError = nil
        generationProgress = DigestGenerationProgress(
            phase: .collecting,
            eventCount: currentEventCount,
            message: "正在把今天的语音、键盘片段、窗口记录和手动笔记合到一起。"
        )
        statusMessage = "正在整理今天的素材..."

        generationTask = Task { [weak self] in
            guard let self else {
                return
            }

            do {
                try Task.checkCancellation()
                let digest = try await agentWorker.generateDigest(
                    date: eventStore.activeDate,
                    inputURL: eventStore.eventsURL(),
                    outputURL: eventStore.digestURL(),
                    settings: settingsStore.settings,
                    apiKey: settingsStore.apiKey,
                    progress: { [weak self] milestone in
                        self?.applyGenerationMilestone(milestone)
                    }
                )
                try Task.checkCancellation()
                updateGenerationProgress(
                    phase: .saving,
                    progress: 0.94,
                    message: "草稿已经写好，正在放进今天的日报页。"
                )
                try eventStore.saveDigest(digest)
                updateGenerationProgress(
                    phase: .finished,
                    progress: 1,
                    message: "日报、站会稿和待跟进事项都准备好了，可以继续编辑。"
                )
                statusMessage = "日报草稿已生成，可以继续编辑。"
                scheduleGenerationProgressClear()
            } catch {
                if isGenerationCancellation(error) {
                    generationError = nil
                    updateGenerationProgress(
                        phase: .cancelled,
                        progress: generationProgress?.displayProgress() ?? 0,
                        message: "已停止生成，当前草稿没有被覆盖。"
                    )
                    statusMessage = "已停止生成。"
                    scheduleGenerationProgressClear(after: 2.5)
                } else {
                    let friendlyMessage = friendlyGenerationError(error)
                    generationError = friendlyMessage
                    updateGenerationProgress(
                        phase: .failed,
                        progress: generationProgress?.displayProgress() ?? 0,
                        message: friendlyMessage
                    )
                    statusMessage = friendlyMessage
                }
            }

            isGenerating = false
            generationTask = nil
        }
    }

    func cancelDigestGeneration() {
        guard isGenerating else {
            return
        }

        statusMessage = "正在停止生成..."
        updateGenerationProgress(
            phase: generationProgress?.phase ?? .drafting,
            progress: generationProgress?.displayProgress() ?? 0,
            message: "正在停止，当前草稿不会被覆盖。"
        )
        generationTask?.cancel()
    }

    private func applyGenerationMilestone(_ milestone: DigestGenerationMilestone) {
        switch milestone {
        case .loadedEvents(let count):
            updateGenerationProgress(
                phase: .preparing,
                eventCount: count,
                progress: 0.24,
                message: "已找到 \(count) 条素材，正在保留适合写进日报的部分。"
            )
            statusMessage = "已找到 \(count) 条素材，正在筛选..."
        case .startedDrafting:
            updateGenerationProgress(
                phase: .drafting,
                progress: 0.38,
                message: ""
            )
            statusMessage = "正在起草日报和站会稿..."
        case .receivedDraft:
            updateGenerationProgress(
                phase: .shaping,
                progress: 0.78,
                message: "草稿已经返回，正在拆成日报、站会稿和待跟进事项。"
            )
            statusMessage = "草稿已返回，正在整理版本..."
        case .normalizedDraft:
            updateGenerationProgress(
                phase: .saving,
                progress: 0.9,
                message: "正在检查格式并保存到今天的本地草稿。"
            )
            statusMessage = "正在保存日报草稿..."
        case .savedDraft:
            updateGenerationProgress(
                phase: .saving,
                progress: 0.95,
                message: "快好了，正在刷新页面。"
            )
        }
    }

    private func updateGenerationProgress(
        phase: DigestGenerationPhase,
        eventCount: Int? = nil,
        progress: Double? = nil,
        message: String
    ) {
        let now = Date()
        generationProgress = DigestGenerationProgress(
            phase: phase,
            eventCount: eventCount ?? generationProgress?.eventCount ?? eventStore.events.count,
            startedAt: generationProgress?.startedAt ?? now,
            updatedAt: now,
            progress: progress,
            message: message
        )
    }

    private func scheduleGenerationProgressClear(after seconds: Double = 4) {
        clearGenerationProgressTask?.cancel()
        clearGenerationProgressTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if Task.isCancelled {
                return
            }

            await MainActor.run {
                guard let self, !self.isGenerating else {
                    return
                }
                self.generationProgress = nil
                self.clearGenerationProgressTask = nil
            }
        }
    }

    private func friendlyGenerationError(_ error: Error) -> String {
        if let workerError = error as? AgentWorkerError {
            switch workerError {
            case .apiKeyMissing:
                return "还没有填写自己的生成账号密钥。请到设置里补上，或切回默认额度。"
            case .managedServiceMissing:
                return "默认额度暂时还没接好。可以先到设置里切换成“自带 API Key”。"
            case .requestFailed:
                return "生成服务暂时没有成功返回，可能是网络拥堵或额度繁忙。稍后重试通常就好。"
            case .invalidResponse:
                return "这次返回的内容不完整，当前草稿没有被覆盖。请重试一次。"
            case .unsupportedProvider:
                return "当前生成配置不可用。请到设置里换一个可用的生成方式。"
            }
        }

        if error is URLError {
            return "网络连接不稳定，生成没有完成。请检查网络后重试。"
        }

        return "生成时遇到问题，当前草稿没有被覆盖。请稍后重试。"
    }

    private func isGenerationCancellation(_ error: Error) -> Bool {
        if error is CancellationError {
            return true
        }

        if let urlError = error as? URLError, urlError.code == .cancelled {
            return true
        }

        return false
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
                    statusMessage = "已打开麦克风设置。请允许“牛马 Agent”使用麦克风。"
                    openPrivacySettings(.microphone)
                } else {
                    statusMessage = "麦克风已授权。"
                }
            }
        case .screenRecording:
            var snapshot = privacyPermissions
            snapshot.screenRecording = PrivacyPermissionService.requestScreenRecordingAccess()
            privacyPermissions = snapshot
            if !snapshot.screenRecording.isAuthorized {
                statusMessage = "已打开屏幕录制设置。请打开“牛马 Agent”的开关。"
                openPrivacySettings(.screenRecording)
            } else {
                statusMessage = "屏幕录制已授权。"
            }
        case .inputMonitoring:
            var snapshot = privacyPermissions
            snapshot.inputMonitoring = PrivacyPermissionService.requestInputMonitoringAccess()
            privacyPermissions = snapshot
            if !snapshot.inputMonitoring.isAuthorized {
                statusMessage = "已打开输入监控设置。请打开“牛马 Agent”的开关；如果已经打开，请先关闭再打开。"
                openPrivacySettings(.inputMonitoring)
            } else {
                statusMessage = "输入监控已授权。"
            }
        case .accessibility:
            var snapshot = privacyPermissions
            snapshot.accessibility = PrivacyPermissionService.requestAccessibilityAccess()
            privacyPermissions = snapshot
            if !snapshot.accessibility.isAuthorized {
                statusMessage = "已打开辅助功能设置。请打开“牛马 Agent”的开关，然后重新打开 App。"
                openPrivacySettings(.accessibility)
            } else {
                statusMessage = "辅助功能已授权。"
            }
        }
        schedulePrivacyRefresh()
    }

    func refreshPrivacyPermissions() {
        privacyPermissions = PrivacyPermissionService.currentSnapshot()
    }

    private func schedulePrivacyRefresh() {
        Task { [weak self] in
            for seconds in [1.0, 3.0, 8.0, 15.0, 30.0] {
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
    case accessibility

    var urlString: String {
        switch self {
        case .microphone:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .screenRecording:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .inputMonitoring:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        case .accessibility:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        }
    }
}
