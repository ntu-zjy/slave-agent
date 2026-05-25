import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var settingsStore: AppSettingsStore
    @State private var isShowingDeleteConfirmation = false

    var body: some View {
        Form {
            Section("模型") {
                TextField("Provider", text: $settingsStore.settings.provider)
                TextField("Model", text: $settingsStore.settings.model)
                TextField("Base URL（可选）", text: $settingsStore.settings.baseURL)
                SecureField("API Key", text: $settingsStore.apiKey)
            }

            Section("记录") {
                Toggle("开启键盘检测", isOn: $settingsStore.settings.enableKeyboardCapture)

                Picker("音频保留", selection: $settingsStore.settings.audioRetentionPolicy) {
                    ForEach(AudioRetentionPolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }

                HStack {
                    Text("活动采样")
                    Slider(value: $settingsStore.settings.activitySampleSeconds, in: 30...180, step: 15)
                    Text("\(Int(settingsStore.settings.activitySampleSeconds)) 秒")
                        .foregroundStyle(.secondary)
                        .frame(width: 54, alignment: .trailing)
                }

                HStack {
                    Text("录音切片")
                    Slider(value: $settingsStore.settings.audioChunkSeconds, in: 15...120, step: 15)
                    Text("\(Int(settingsStore.settings.audioChunkSeconds)) 秒")
                        .foregroundStyle(.secondary)
                        .frame(width: 54, alignment: .trailing)
                }

                HStack {
                    Text("静音阈值")
                    Slider(value: $settingsStore.settings.audioSilenceThreshold, in: 0.001...0.02, step: 0.001)
                    Text(String(format: "%.3f", settingsStore.settings.audioSilenceThreshold))
                        .foregroundStyle(.secondary)
                        .frame(width: 54, alignment: .trailing)
                }

                HStack {
                    Text("键盘分段")
                    Slider(value: $settingsStore.settings.keyboardFlushSeconds, in: 15...120, step: 15)
                    Text("\(Int(settingsStore.settings.keyboardFlushSeconds)) 秒")
                        .foregroundStyle(.secondary)
                        .frame(width: 54, alignment: .trailing)
                }
            }

            Section("本地语音转写") {
                Text("使用开源 whisper.cpp，本机离线转写；打包版优先使用 App 内置二进制和模型。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextField("转写语言，例如 zh-CN / en-US", text: $settingsStore.settings.transcriptLocale)
                TextField("whisper-cli 路径（留空自动查找）", text: $settingsStore.settings.whisperCLIPath)
                TextField("Whisper 模型路径（留空使用内置模型）", text: $settingsStore.settings.whisperModelPath)

                HStack {
                    Button {
                        appModel.revealModelsDirectory()
                    } label: {
                        Label("打开模型目录", systemImage: "folder")
                    }

                    Button {
                        if let url = URL(string: "https://formulae.brew.sh/formula/whisper-cpp") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Label("查看 whisper.cpp 安装说明", systemImage: "safari")
                    }
                }
            }

            Section("权限") {
                PermissionStatusRow(
                    title: "麦克风",
                    systemImage: "mic",
                    status: appModel.privacyPermissions.microphone,
                    requestTitle: "请求权限",
                    requestAction: {
                        appModel.requestPrivacyPermission(.microphone)
                    },
                    settingsAction: {
                        appModel.openPrivacySettings(.microphone)
                    }
                )

                PermissionStatusRow(
                    title: "输入监控",
                    systemImage: "keyboard",
                    status: appModel.privacyPermissions.inputMonitoring,
                    requestTitle: "请求权限",
                    requestAction: {
                        appModel.requestPrivacyPermission(.inputMonitoring)
                    },
                    settingsAction: {
                        appModel.openPrivacySettings(.inputMonitoring)
                    }
                )

                PermissionStatusRow(
                    title: "屏幕录制",
                    systemImage: "macwindow",
                    status: appModel.privacyPermissions.screenRecording,
                    requestTitle: "请求权限",
                    requestAction: {
                        appModel.requestPrivacyPermission(.screenRecording)
                    },
                    settingsAction: {
                        appModel.openPrivacySettings(.screenRecording)
                    }
                )

                HStack {
                    Text("授权后回到 App 会自动刷新；输入监控刚开启后如果仍启动失败，重新打开 App 即可生效。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button {
                        appModel.refreshPrivacyPermissions()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                }
            }

            Section("隐私") {
                VStack(alignment: .leading) {
                    Text("App 黑名单（每行一个 bundle id 或应用名）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: listBinding(\.appBlacklist))
                        .frame(height: 76)
                }

                VStack(alignment: .leading) {
                    Text("敏感词（每行一个，生成前会脱敏）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: listBinding(\.sensitiveWords))
                        .frame(height: 76)
                }
            }

            Section("Git 元信息") {
                VStack(alignment: .leading) {
                    Text("Repo 路径（每行一个，只读取当天 commit message 和统计）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: listBinding(\.gitRepoPaths))
                        .frame(height: 76)
                }
            }

            Section {
                HStack {
                    Button {
                        settingsStore.save()
                    } label: {
                        Label("保存设置", systemImage: "checkmark.circle")
                    }

                    Button(role: .destructive) {
                        isShowingDeleteConfirmation = true
                    } label: {
                        Label("删除今日记录", systemImage: "trash")
                    }

                    Button {
                        appModel.revealStorage()
                    } label: {
                        Label("打开本地目录", systemImage: "folder")
                    }
                }

                if let saveError = settingsStore.saveError {
                    Text(saveError)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .onDisappear {
            settingsStore.save()
        }
        .alert("删除今日记录？", isPresented: $isShowingDeleteConfirmation) {
            Button("删除", role: .destructive) {
                appModel.deleteToday()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("这会删除今天的本地事件和日报草稿。")
        }
        .onAppear {
            appModel.refreshPrivacyPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appModel.refreshPrivacyPermissions()
        }
    }

    private func listBinding(_ keyPath: WritableKeyPath<AppSettings, [String]>) -> Binding<String> {
        Binding {
            settingsStore.settings[keyPath: keyPath].joined(separator: "\n")
        } set: { value in
            settingsStore.settings[keyPath: keyPath] = value
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
    }
}

private struct PermissionStatusRow: View {
    let title: String
    let systemImage: String
    let status: PrivacyPermissionStatus
    let requestTitle: String
    let requestAction: () -> Void
    let settingsAction: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Label(title, systemImage: systemImage)
                .frame(width: 96, alignment: .leading)

            Label(status.title, systemImage: status.systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(status.tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(status.tint.opacity(0.12), in: Capsule())

            Spacer()

            Button(action: requestAction) {
                Label(requestTitle, systemImage: "hand.tap")
            }

            Button(action: settingsAction) {
                Label("系统设置", systemImage: "gearshape")
            }
        }
    }
}

private extension PrivacyPermissionStatus {
    var tint: Color {
        switch self {
        case .authorized:
            return .green
        case .notDetermined:
            return .orange
        case .denied:
            return .red
        case .restricted, .unknown:
            return .secondary
        }
    }

    var systemImage: String {
        switch self {
        case .authorized:
            return "checkmark.circle.fill"
        case .notDetermined:
            return "questionmark.circle"
        case .denied:
            return "xmark.circle.fill"
        case .restricted:
            return "lock.circle"
        case .unknown:
            return "exclamationmark.circle"
        }
    }
}
