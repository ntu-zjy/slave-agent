import SwiftUI

struct GenerateDigestButton: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var eventStore: DailyEventStore

    var title = "生成日报"
    var systemImage = "doc.badge.plus"
    var isProminent = false
    var afterGenerate: () -> Void = {}

    var body: some View {
        Group {
            if isProminent {
                button.buttonStyle(.borderedProminent)
            } else {
                button.buttonStyle(.bordered)
            }
        }
        .disabled(appModel.isGenerating || eventStore.events.isEmpty)
        .help(helpText)
    }

    private var button: some View {
        Button {
            appModel.generateDigest()
            afterGenerate()
        } label: {
            Label(buttonTitle, systemImage: appModel.isGenerating ? "hourglass" : systemImage)
        }
    }

    private var buttonTitle: String {
        guard appModel.isGenerating else {
            return title
        }

        if let progress = appModel.generationProgress, progress.phase.isWorking {
            return progress.phase.title
        }
        return "正在生成"
    }

    private var helpText: String {
        if eventStore.events.isEmpty {
            return "先记录或收集素材，再生成日报。"
        }
        if let progress = appModel.generationProgress {
            return progress.liveMessage()
        }
        return "整理今天的素材，生成日报、站会稿和待跟进事项。"
    }
}
