import SwiftUI

struct GuideView: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var eventStore: DailyEventStore
    @Binding var selection: MainSelection

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("下班前 3 分钟，把今天能写的事捞出来")
                        .font(.largeTitle.weight(.semibold))
                    Text("先选择生成方式并打开权限，开工时点开始记录。语音、键盘片段、前台窗口、Quick Capture 和 Git 提交会进入本地素材池。")
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    SettingsLink {
                        Label("设置生成与隐私", systemImage: "gearshape")
                    }

                    Button {
                        selection = .timeline
                    } label: {
                        Label("打开时间线", systemImage: "clock")
                    }

                    GenerateDigestButton(title: "生成日报", isProminent: true) {
                        selection = .reports
                    }

                    Button {
                        appModel.startKeyboardCapture()
                    } label: {
                        Label("开启键盘记录", systemImage: "keyboard")
                    }
                    .disabled(appModel.isKeyboardCapturing)

                    Button {
                        appModel.startAudioCapture()
                    } label: {
                        Label("开始语音记录", systemImage: "mic")
                    }
                    .disabled(appModel.audioCaptureState.isRecording)
                }

                DigestGenerationProgressView()

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                    GuideCard(
                        title: "1. 选择生成方式",
                        systemImage: "key",
                        detail: "可以直接使用默认额度，也可以接入自己的生成账号。"
                    )

                    GuideCard(
                        title: "2. 打开权限",
                        systemImage: "hand.raised",
                        detail: "麦克风用于录音，输入监控用于键盘片段，屏幕录制只用于窗口标题。"
                    )

                    GuideCard(
                        title: "3. 本机语音转文字",
                        systemImage: "waveform",
                        detail: "打包版已内置离线转写能力，用户无需安装额外环境。"
                    )

                    GuideCard(
                        title: "4. 白天记录",
                        systemImage: "record.circle",
                        detail: "开始后可随时暂停。黑名单 App 和敏感词会先在本地过滤。"
                    )

                    GuideCard(
                        title: "5. 生成日报",
                        systemImage: "doc.badge.plus",
                        detail: "下班后生成素材池、日报、站会稿和待跟进事项。"
                    )
                }

                VStack(alignment: .leading, spacing: 10) {
                    Label("今日状态", systemImage: appModel.recordingState.systemImage)
                        .font(.headline)

                    HStack(spacing: 16) {
                        StatusMetric(title: "记录状态", value: appModel.recordingState.title)
                        StatusMetric(title: "今日素材", value: "\(eventStore.events.count) 条")
                        StatusMetric(title: "日报草稿", value: eventStore.digest == nil ? "未生成" : "已生成")
                    }
                }
                .padding()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
            .padding()
            .frame(maxWidth: 920, alignment: .leading)
        }
        .navigationTitle("使用指引")
    }
}

private struct GuideCard: View {
    let title: String
    let systemImage: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.headline)
            Text(detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct StatusMetric: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
