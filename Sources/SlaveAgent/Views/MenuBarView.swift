import SwiftUI

struct MenuBarView: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var eventStore: DailyEventStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(appModel.recordingState.title)
                .font(.headline)

            Text("\(eventStore.events.count) 条今日素材")
                .foregroundStyle(.secondary)

            Divider()

            if appModel.isKeyboardCapturing {
                Button {
                    appModel.stopKeyboardCapture()
                } label: {
                    Label("停止键盘记录", systemImage: "keyboard.badge.eye")
                }
            } else {
                Button {
                    appModel.startKeyboardCapture()
                } label: {
                    Label("开启键盘记录", systemImage: "keyboard")
                }
            }

            if appModel.audioCaptureState.isRecording {
                Button {
                    appModel.stopAudioCapture()
                } label: {
                    Label("停止语音记录", systemImage: "mic.slash")
                }
            } else {
                Button {
                    appModel.startAudioCapture()
                } label: {
                    Label("开始语音记录", systemImage: "mic")
                }
            }

            Button {
                appModel.generateDigest()
                openWindow(id: "main")
            } label: {
                Label("生成日报", systemImage: "doc.badge.plus")
            }
            .disabled(appModel.isGenerating)

            Divider()

            Button {
                openWindow(id: "main")
            } label: {
                Label("打开今日时间线", systemImage: "list.bullet.rectangle")
            }

            SettingsLink {
                Label("设置", systemImage: "gearshape")
            }
        }
        .padding(.vertical, 6)
    }
}
