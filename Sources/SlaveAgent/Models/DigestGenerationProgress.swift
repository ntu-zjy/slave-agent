import Foundation

enum DigestGenerationPhase: Int, CaseIterable, Identifiable {
    case collecting
    case preparing
    case drafting
    case shaping
    case saving
    case finished
    case failed
    case cancelled

    var id: Int { rawValue }

    static let workflow: [DigestGenerationPhase] = [
        .collecting,
        .preparing,
        .drafting,
        .shaping,
        .saving
    ]

    var title: String {
        switch self {
        case .collecting:
            return "整理今天的素材"
        case .preparing:
            return "筛选可汇报内容"
        case .drafting:
            return "起草日报和站会稿"
        case .shaping:
            return "整理不同版本"
        case .saving:
            return "保存到本地"
        case .finished:
            return "日报已经准备好"
        case .failed:
            return "这次没生成成功"
        case .cancelled:
            return "已停止生成"
        }
    }

    var shortTitle: String {
        switch self {
        case .collecting:
            return "收集"
        case .preparing:
            return "筛选"
        case .drafting:
            return "起草"
        case .shaping:
            return "整理"
        case .saving:
            return "保存"
        case .finished:
            return "完成"
        case .failed:
            return "失败"
        case .cancelled:
            return "停止"
        }
    }

    var systemImage: String {
        switch self {
        case .collecting:
            return "tray.full"
        case .preparing:
            return "line.3.horizontal.decrease.circle"
        case .drafting:
            return "pencil.and.scribble"
        case .shaping:
            return "text.badge.checkmark"
        case .saving:
            return "square.and.arrow.down"
        case .finished:
            return "checkmark.circle.fill"
        case .failed:
            return "exclamationmark.triangle.fill"
        case .cancelled:
            return "xmark.circle.fill"
        }
    }

    var isWorking: Bool {
        Self.workflow.contains(self)
    }

    var baseProgress: Double {
        switch self {
        case .collecting:
            return 0.08
        case .preparing:
            return 0.22
        case .drafting:
            return 0.36
        case .shaping:
            return 0.76
        case .saving:
            return 0.9
        case .finished:
            return 1
        case .failed, .cancelled:
            return 0
        }
    }
}

struct DigestGenerationProgress: Equatable {
    var phase: DigestGenerationPhase
    var eventCount: Int
    var startedAt: Date
    var updatedAt: Date
    var progress: Double
    var message: String

    init(
        phase: DigestGenerationPhase,
        eventCount: Int,
        startedAt: Date = Date(),
        updatedAt: Date = Date(),
        progress: Double? = nil,
        message: String = ""
    ) {
        self.phase = phase
        self.eventCount = eventCount
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.progress = progress ?? phase.baseProgress
        self.message = message
    }

    var stepIndex: Int? {
        DigestGenerationPhase.workflow.firstIndex(of: phase)
    }

    var stepText: String {
        if let stepIndex {
            return "\(stepIndex + 1)/\(DigestGenerationPhase.workflow.count)"
        }
        return phase.shortTitle
    }

    func elapsedSeconds(at date: Date = Date()) -> Int {
        max(0, Int(date.timeIntervalSince(startedAt)))
    }

    func elapsedText(at date: Date = Date()) -> String {
        let seconds = elapsedSeconds(at: date)
        if seconds < 60 {
            return "\(seconds) 秒"
        }
        return "\(seconds / 60) 分 \(seconds % 60) 秒"
    }

    func displayProgress(at date: Date = Date()) -> Double {
        guard phase.isWorking else {
            return progress
        }

        let elapsed = Double(elapsedSeconds(at: date))
        let inferred: Double
        switch phase {
        case .collecting:
            inferred = min(0.2, progress + elapsed * 0.018)
        case .preparing:
            inferred = min(0.35, progress + elapsed * 0.012)
        case .drafting:
            inferred = min(0.74, progress + elapsed * 0.004)
        case .shaping:
            inferred = min(0.88, progress + elapsed * 0.01)
        case .saving:
            inferred = min(0.96, progress + elapsed * 0.02)
        case .finished, .failed, .cancelled:
            inferred = progress
        }
        return min(1, max(0, inferred))
    }

    func liveMessage(at date: Date = Date()) -> String {
        if !message.isEmpty {
            return message
        }

        switch phase {
        case .collecting:
            return "正在把今天的记录合到一起。"
        case .preparing:
            return "会优先保留和工作相关、适合写进日报的素材。"
        case .drafting:
            let hint = draftingHint(at: date)
            return "正在把 \(eventCount) 条素材整理成日报、站会稿和待跟进事项。\(hint)"
        case .shaping:
            return "正在生成简洁版、正常版、汇报版和技术版，方便你按场景复制。"
        case .saving:
            return "马上保存，本地草稿会保留可编辑版本。"
        case .finished:
            return "可以直接编辑，也可以复制或导出 Markdown。"
        case .failed:
            return "当前草稿没有被覆盖，可以稍后重试。"
        case .cancelled:
            return "当前草稿保持不变。"
        }
    }

    private func draftingHint(at date: Date) -> String {
        let elapsed = elapsedSeconds(at: date)
        if elapsed < 12 {
            return "这一步通常最久。"
        }

        let hints = [
            "还在写，窗口可以先切去看素材池。",
            "正在压缩重复内容，避免日报太散。",
            "正在把表达改成更适合汇报的句子。",
            "如果素材很多，多等一会是正常的。"
        ]
        return hints[(elapsed / 6) % hints.count]
    }
}
