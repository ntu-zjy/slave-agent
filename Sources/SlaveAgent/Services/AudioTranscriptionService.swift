import AVFoundation
import Foundation

enum AudioTranscriptionError: LocalizedError {
    case microphoneDenied
    case recorderUnavailable
    case whisperCLIMissing
    case whisperModelMissing(String)
    case whisperFailed(String)
    case noTranscript

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "麦克风权限未开启。"
        case .recorderUnavailable:
            return "录音器启动失败。"
        case .whisperCLIMissing:
            return "没有找到 whisper-cli。打包版会自动内置；开发版可运行 script/install_whisper_cpp.sh 安装本地语音转写。"
        case .whisperModelMissing(let path):
            return "没有找到 Whisper 模型：\(path)。打包版会自动内置；开发版可运行 script/install_whisper_cpp.sh。"
        case .whisperFailed(let message):
            return "Whisper 转写失败：\(message)"
        case .noTranscript:
            return "这一段音频没有识别到文字。"
        }
    }
}

struct AudioCaptureState: Equatable {
    var message: String
    var chunkStartedAt: Date?
    var chunkSeconds: Double
    var isRecording: Bool
    var isTranscribing: Bool

    static let idle = AudioCaptureState(
        message: "语音未启动",
        chunkStartedAt: nil,
        chunkSeconds: 30,
        isRecording: false,
        isTranscribing: false
    )

    static func recording(startedAt: Date, chunkSeconds: Double) -> AudioCaptureState {
        AudioCaptureState(
            message: "正在录音，切片结束后本地转写",
            chunkStartedAt: startedAt,
            chunkSeconds: chunkSeconds,
            isRecording: true,
            isTranscribing: false
        )
    }

    static func paused(chunkSeconds: Double) -> AudioCaptureState {
        AudioCaptureState(
            message: "语音已暂停",
            chunkStartedAt: nil,
            chunkSeconds: chunkSeconds,
            isRecording: false,
            isTranscribing: false
        )
    }

    static func transcribing(chunkSeconds: Double) -> AudioCaptureState {
        AudioCaptureState(
            message: "正在用 whisper.cpp 转写上一段语音",
            chunkStartedAt: nil,
            chunkSeconds: chunkSeconds,
            isRecording: false,
            isTranscribing: true
        )
    }

    static func unavailable(_ message: String, chunkSeconds: Double) -> AudioCaptureState {
        AudioCaptureState(
            message: message,
            chunkStartedAt: nil,
            chunkSeconds: chunkSeconds,
            isRecording: false,
            isTranscribing: false
        )
    }
}

final class AudioTranscriptionService: NSObject {
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var activeSettings: AppSettings = .defaults
    private var eventHandler: ((WorkEvent) -> Void)?
    private var errorHandler: ((String) -> Void)?
    private var stateHandler: ((AudioCaptureState) -> Void)?
    private let storageRoot: URL
    private let transcriber = LocalWhisperTranscriber()

    private(set) var isRecording = false
    private(set) var isPaused = false

    init(storageRoot: URL) {
        self.storageRoot = storageRoot
    }

    func requestPermissions() async throws {
        let microphoneStatus = await PrivacyPermissionService.requestMicrophoneAccess()
        guard microphoneStatus.isAuthorized else {
            throw AudioTranscriptionError.microphoneDenied
        }
    }

    func start(
        settings: AppSettings,
        eventHandler: @escaping (WorkEvent) -> Void,
        errorHandler: @escaping (String) -> Void,
        stateHandler: @escaping (AudioCaptureState) -> Void
    ) throws {
        stop()
        activeSettings = settings
        self.eventHandler = eventHandler
        self.errorHandler = errorHandler
        self.stateHandler = stateHandler
        isRecording = true
        isPaused = false
        try startNewChunk()
        scheduleTimer()
    }

    func pause() {
        guard isRecording else {
            return
        }
        recorder?.pause()
        timer?.invalidate()
        timer = nil
        isPaused = true
        stateHandler?(.paused(chunkSeconds: activeSettings.audioChunkSeconds))
    }

    func resume() {
        guard isRecording, isPaused else {
            return
        }
        recorder?.record()
        isPaused = false
        stateHandler?(.recording(startedAt: Date(), chunkSeconds: activeSettings.audioChunkSeconds))
        scheduleTimer()
    }

    func stop() {
        timer?.invalidate()
        timer = nil

        guard let recorder else {
            isRecording = false
            isPaused = false
            return
        }

        let url = recorder.url
        recorder.stop()
        self.recorder = nil
        isRecording = false
        isPaused = false
        stateHandler?(.transcribing(chunkSeconds: activeSettings.audioChunkSeconds))
        transcribe(url: url, settings: activeSettings)
    }

    private func rotateChunk() {
        guard isRecording, !isPaused, let recorder else {
            return
        }

        let url = recorder.url
        recorder.stop()
        self.recorder = nil
        transcribe(url: url, settings: activeSettings)

        do {
            try startNewChunk()
            scheduleTimer()
        } catch {
            errorHandler?(error.localizedDescription)
            stop()
        }
    }

    private func startNewChunk() throws {
        let directory = storageRoot
            .appendingPathComponent("audio", isDirectory: true)
            .appendingPathComponent(DateSupport.dayString(), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fileURL = directory.appendingPathComponent("\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]

        recorder = try AVAudioRecorder(url: fileURL, settings: settings)
        recorder?.isMeteringEnabled = false
        guard recorder?.record() == true else {
            throw AudioTranscriptionError.recorderUnavailable
        }
        stateHandler?(.recording(startedAt: Date(), chunkSeconds: activeSettings.audioChunkSeconds))
    }

    private func scheduleTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(
            withTimeInterval: max(10, activeSettings.audioChunkSeconds),
            repeats: false
        ) { [weak self] _ in
            self?.rotateChunk()
        }
    }

    private func transcribe(url: URL, settings: AppSettings) {
        Task {
            do {
                let audioLevel = try AudioLevelAnalyzer.rmsAmplitude(url: url)
                guard audioLevel >= settings.audioSilenceThreshold else {
                    applyRetentionPolicy(url: url, success: true, settings: settings)
                    if !isRecording {
                        stateHandler?(.idle)
                    }
                    return
                }

                let text = try await transcriber.transcribe(url: url, settings: settings)
                let filtered = PrivacyFilter.redact(text, sensitiveWords: settings.sensitiveWords)
                let event = WorkEvent(
                    type: .audioTranscript,
                    source: "麦克风 · whisper.cpp",
                    text: filtered.text,
                    metadata: [
                        "audio_file": url.path,
                        "locale": settings.transcriptLocale,
                        "engine": "whisper.cpp"
                    ],
                    sensitivity: filtered.touched ? .redacted : .normal
                )
                eventHandler?(event)
                applyRetentionPolicy(url: url, success: true, settings: settings)
                if !isRecording {
                    stateHandler?(.idle)
                }
            } catch {
                if !isNoSpeech(error) {
                    errorHandler?(error.localizedDescription)
                }
                applyRetentionPolicy(url: url, success: isNoSpeech(error), settings: settings)
                if !isRecording {
                    stateHandler?(isNoSpeech(error) ? .idle : .unavailable(error.localizedDescription, chunkSeconds: settings.audioChunkSeconds))
                }
            }
        }
    }

    private func isNoSpeech(_ error: Error) -> Bool {
        guard let transcriptionError = error as? AudioTranscriptionError else {
            return false
        }
        if case .noTranscript = transcriptionError {
            return true
        }
        return false
    }

    private func applyRetentionPolicy(url: URL, success: Bool, settings: AppSettings) {
        switch settings.audioRetentionPolicy {
        case .deleteAfterTranscription:
            if success {
                try? FileManager.default.removeItem(at: url)
            }
        case .keepFailedFor24Hours:
            if success {
                try? FileManager.default.removeItem(at: url)
            }
            removeExpiredAudioFiles()
        case .keepAllForToday:
            break
        }
    }

    private func removeExpiredAudioFiles() {
        let audioRoot = storageRoot.appendingPathComponent("audio", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(at: audioRoot, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return
        }

        let cutoff = Date().addingTimeInterval(-24 * 60 * 60)
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                  let modified = values.contentModificationDate,
                  modified < cutoff else {
                continue
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

}

private final class LocalWhisperTranscriber {
    func transcribe(url: URL, settings: AppSettings) async throws -> String {
        let cliURL = try resolveCLI(settings.whisperCLIPath)
        let modelURL = try resolveModel(settings.whisperModelPath)
        let outputPrefix = FileManager.default.temporaryDirectory
            .appendingPathComponent("slave-whisper-\(UUID().uuidString)")
        let outputTextURL = URL(fileURLWithPath: outputPrefix.path + ".txt")

        var arguments = [
            cliURL.path,
            "-m", modelURL.path,
            "-f", url.path,
            "-nt",
            "-otxt",
            "-of", outputPrefix.path
        ]

        let language = whisperLanguage(from: settings.transcriptLocale)
        if language != "auto" {
            arguments += ["-l", language]
        }
        if language == "zh" {
            arguments += [
                "--prompt",
                "以下是普通话工作场景中的自然口述，可能包含 macOS、Codex、OpenRouter、API Key、GitHub、release、打包、权限、输入监控、语音转写等产品研发词汇。请输出简体中文。"
            ]
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                    process.arguments = arguments
                    process.environment = Self.processEnvironment()
                    if let backendDirectory = Bundle.main.resourceURL?
                        .appendingPathComponent("whisper", isDirectory: true)
                        .appendingPathComponent("bin", isDirectory: true) {
                        process.currentDirectoryURL = backendDirectory
                    }

                    let stdout = Pipe()
                    let stderr = Pipe()
                    process.standardOutput = stdout
                    process.standardError = stderr

                    try process.run()
                    process.waitUntilExit()

                    let out = String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    let err = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

                    guard process.terminationStatus == 0 else {
                        throw AudioTranscriptionError.whisperFailed(err.isEmpty ? out : err)
                    }

                    let text: String
                    if FileManager.default.fileExists(atPath: outputTextURL.path) {
                        text = try String(contentsOf: outputTextURL, encoding: .utf8)
                    } else {
                        text = out
                    }

                    try? FileManager.default.removeItem(at: outputTextURL)
                    let cleaned = Self.cleanTranscript(text)
                    guard !Self.isLikelyNoSpeech(cleaned) else {
                        throw AudioTranscriptionError.noTranscript
                    }

                    continuation.resume(returning: cleaned)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func resolveCLI(_ configuredPath: String) throws -> URL {
        if let bundled = Bundle.main.resourceURL?
            .appendingPathComponent("whisper", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("whisper-cli"),
           FileManager.default.isExecutableFile(atPath: bundled.path) {
            return bundled
        }

        let configured = expandTilde(configuredPath).trimmingCharacters(in: .whitespacesAndNewlines)
        if !configured.isEmpty, FileManager.default.isExecutableFile(atPath: configured) {
            return URL(fileURLWithPath: configured)
        }

        for path in [
            "/opt/homebrew/bin/whisper-cli",
            "/usr/local/bin/whisper-cli",
            "/opt/homebrew/bin/whisper-cpp",
            "/usr/local/bin/whisper-cpp"
        ] where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }

        throw AudioTranscriptionError.whisperCLIMissing
    }

    private func resolveModel(_ configuredPath: String) throws -> URL {
        let path = expandTilde(configuredPath).trimmingCharacters(in: .whitespacesAndNewlines)
        if !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }

        for bundledName in ["ggml-small.bin", "ggml-base.bin", "ggml-tiny.bin"] {
            if let bundled = Bundle.main.resourceURL?
                .appendingPathComponent("whisper", isDirectory: true)
                .appendingPathComponent("models", isDirectory: true)
                .appendingPathComponent(bundledName),
               FileManager.default.fileExists(atPath: bundled.path) {
                return bundled
            }
        }

        for modelName in ["ggml-small.bin", "ggml-base.bin"] {
            let appSupportModel = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first?
                .appendingPathComponent("SlaveAgent", isDirectory: true)
                .appendingPathComponent("models", isDirectory: true)
                .appendingPathComponent(modelName)
            if let appSupportModel, FileManager.default.fileExists(atPath: appSupportModel.path) {
                return appSupportModel
            }
        }

        throw AudioTranscriptionError.whisperModelMissing(path.isEmpty ? "App 内置模型或 ~/Library/Application Support/SlaveAgent/models/ggml-small.bin" : path)
    }

    private func whisperLanguage(from locale: String) -> String {
        let normalized = locale.lowercased()
        if normalized.hasPrefix("zh") {
            return "zh"
        }
        if normalized.hasPrefix("en") {
            return "en"
        }
        if normalized.hasPrefix("ja") {
            return "ja"
        }
        if normalized.hasPrefix("ko") {
            return "ko"
        }
        return "auto"
    }

    private func expandTilde(_ path: String) -> String {
        guard path.hasPrefix("~/") else {
            return path
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(String(path.dropFirst(2)))
            .path
    }

    private static func processEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let path = environment["PATH"] ?? ""
        let whisperRoot = Bundle.main.resourceURL?
            .appendingPathComponent("whisper", isDirectory: true)

        environment["PATH"] = [
            whisperRoot?
                .appendingPathComponent("bin", isDirectory: true)
                .path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            path
        ]
        .compactMap { $0 }
        .joined(separator: ":")
        return environment
    }

    private static func cleanTranscript(_ text: String) -> String {
        let lines = text
            .split(separator: "\n")
            .map { line in
                line.replacingOccurrences(
                    of: #"^\s*\[[^\]]+\]\s*"#,
                    with: "",
                    options: .regularExpression
                )
                .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }

        return Array(NSOrderedSet(array: lines).compactMap { $0 as? String })
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isLikelyNoSpeech(_ text: String) -> Bool {
        let normalized = text
            .lowercased()
            .replacingOccurrences(of: #"[[:punct:]\s]+"#, with: "", options: .regularExpression)
        guard !normalized.isEmpty else {
            return true
        }

        let noSpeechPhrases = [
            "在",
            "無法解決",
            "无法解决",
            "咱們先進去吧",
            "咱们先进去吧",
            "法定人數不足",
            "法定人数不足",
            "請不吝點贊訂閱轉發打賞支持明鏡與點點欄目",
            "请不吝点赞订阅转发打赏支持明镜与点点栏目"
        ]

        if noSpeechPhrases.contains(where: { normalized == $0 }) {
            return true
        }

        return normalized.count <= 1
    }
}

private enum AudioLevelAnalyzer {
    static func rmsAmplitude(url: URL) throws -> Double {
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat,
            frameCapacity: AVAudioFrameCount(file.length)
        ) else {
            return 0
        }

        try file.read(into: buffer)
        guard let channelData = buffer.floatChannelData else {
            return 0
        }

        let channelCount = Int(buffer.format.channelCount)
        let frameLength = Int(buffer.frameLength)
        guard channelCount > 0, frameLength > 0 else {
            return 0
        }

        var sum: Double = 0
        for channel in 0..<channelCount {
            let samples = channelData[channel]
            for frame in 0..<frameLength {
                let sample = Double(samples[frame])
                sum += sample * sample
            }
        }

        let mean = sum / Double(channelCount * frameLength)
        return sqrt(mean)
    }
}
