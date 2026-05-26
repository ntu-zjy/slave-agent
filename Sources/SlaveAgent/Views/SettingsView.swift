import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var settingsStore: AppSettingsStore
    @State private var isShowingDeleteConfirmation = false
    @State private var saveConfirmation: String?

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("生成方式", selection: $settingsStore.settings.credentialMode) {
                        ForEach(ModelCredentialMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField("服务商", text: $settingsStore.settings.provider)
                    TextField("生成模型", text: $settingsStore.settings.model)

                    if settingsStore.settings.credentialMode == .custom {
                        TextField("服务地址", text: $settingsStore.settings.baseURL)
                        SecureField("账号密钥", text: $settingsStore.apiKey)
                    } else {
                        HStack {
                            Text("账号密钥")
                            Spacer()
                            Text(ManagedAIConfiguration.isConfigured ? "使用默认额度" : "默认额度未配置")
                                .foregroundStyle(ManagedAIConfiguration.isConfigured ? Color.secondary : Color.orange)
                        }
                    }
                }
            } header: {
                Text("生成")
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
                Text("语音会在本机离线转成文字；打包版优先使用内置组件。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextField("转写语言，例如 zh-CN / en-US", text: $settingsStore.settings.transcriptLocale)
                TextField("转写程序路径（留空自动查找）", text: $settingsStore.settings.whisperCLIPath)
                TextField("语音模型路径（留空使用内置模型）", text: $settingsStore.settings.whisperModelPath)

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
                        Label("查看离线转写安装说明", systemImage: "safari")
                    }
                }
            }

            Section("权限") {
                Text("键盘记录需要输入监控和辅助功能两项权限；第二项用于读取输入法提交后的中文。打开后请退出并重新打开 App。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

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
                    title: "辅助功能",
                    systemImage: "text.cursor",
                    status: appModel.privacyPermissions.accessibility,
                    requestTitle: "请求权限",
                    requestAction: {
                        appModel.requestPrivacyPermission(.accessibility)
                    },
                    settingsAction: {
                        appModel.openPrivacySettings(.accessibility)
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
                    Text("如果系统设置里已经打开但这里仍显示未开启，请关闭该开关再打开一次，然后从“应用程序”重新启动 App。")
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
                    Text("应用黑名单（每行一个应用名或 bundle id）")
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
                    Text("项目目录（每行一个，只读取当天提交说明和统计）")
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
                        saveConfirmation = settingsStore.saveError == nil ? "设置已保存。" : nil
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
                } else if let saveConfirmation {
                    Text(saveConfirmation)
                        .foregroundStyle(.secondary)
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

            Button(action: primaryAction) {
                Label(primaryActionTitle, systemImage: primaryActionImage)
            }
            .disabled(status.isAuthorized)

            Button(action: settingsAction) {
                Label("系统设置", systemImage: "gearshape")
            }
        }
    }

    private var primaryActionTitle: String {
        switch status {
        case .authorized:
            return "已完成"
        case .denied, .restricted:
            return "打开设置"
        default:
            return requestTitle
        }
    }

    private var primaryActionImage: String {
        status.isAuthorized ? "checkmark.circle" : "hand.tap"
    }

    private func primaryAction() {
        requestAction()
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
