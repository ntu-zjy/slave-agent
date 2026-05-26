import SwiftUI

struct DigestGenerationProgressView: View {
    @EnvironmentObject private var appModel: AppModel

    var body: some View {
        if let progress = appModel.generationProgress {
            SwiftUI.TimelineView(.periodic(from: progress.startedAt, by: 1)) { context in
                VStack(alignment: .leading, spacing: 12) {
                    header(progress: progress, date: context.date)

                    if progress.phase.isWorking || progress.phase == .finished {
                        ProgressView(value: progress.displayProgress(at: context.date))
                            .progressViewStyle(.linear)
                            .tint(tint(for: progress.phase))

                        stepRow(progress: progress)
                    }
                }
                .padding()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(.quaternary, lineWidth: 1)
                }
            }
        }
    }

    private func header(progress: DigestGenerationProgress, date: Date) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: progress.phase.systemImage)
                .font(.title3)
                .foregroundStyle(tint(for: progress.phase))
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(progress.phase.title)
                        .font(.headline)

                    Text(progress.stepText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Text(progress.liveMessage(at: date))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 8) {
                Label(progress.elapsedText(at: date), systemImage: "timer")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                actionButton(for: progress.phase)
            }
        }
    }

    @ViewBuilder
    private func actionButton(for phase: DigestGenerationPhase) -> some View {
        if appModel.isGenerating {
            Button {
                appModel.cancelDigestGeneration()
            } label: {
                Label("停止", systemImage: "xmark.circle")
            }
            .controlSize(.small)
        } else if phase == .failed {
            Button {
                appModel.generateDigest()
            } label: {
                Label("重试", systemImage: "arrow.clockwise")
            }
            .controlSize(.small)
        }
    }

    private func stepRow(progress: DigestGenerationProgress) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ForEach(DigestGenerationPhase.workflow) { phase in
                    Label(phase.shortTitle, systemImage: stepImage(for: phase, progress: progress))
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(stepTint(for: phase, progress: progress))

                    if phase != DigestGenerationPhase.workflow[DigestGenerationPhase.workflow.count - 1] {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .font(.caption)

            Text("\(progress.stepText) · \(progress.phase.shortTitle)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func stepImage(for phase: DigestGenerationPhase, progress: DigestGenerationProgress) -> String {
        guard let currentIndex = progress.stepIndex,
              let phaseIndex = DigestGenerationPhase.workflow.firstIndex(of: phase) else {
            return phase.systemImage
        }

        if phaseIndex < currentIndex || progress.phase == .finished {
            return "checkmark.circle.fill"
        }
        if phaseIndex == currentIndex {
            return "circle.inset.filled"
        }
        return "circle"
    }

    private func stepTint(for phase: DigestGenerationPhase, progress: DigestGenerationProgress) -> Color {
        guard let currentIndex = progress.stepIndex,
              let phaseIndex = DigestGenerationPhase.workflow.firstIndex(of: phase) else {
            return .secondary
        }

        if phaseIndex <= currentIndex || progress.phase == .finished {
            return tint(for: progress.phase)
        }
        return .secondary
    }

    private func tint(for phase: DigestGenerationPhase) -> Color {
        switch phase {
        case .finished:
            return .green
        case .failed:
            return .red
        case .cancelled:
            return .secondary
        case .collecting, .preparing, .drafting, .shaping, .saving:
            return .accentColor
        }
    }
}
