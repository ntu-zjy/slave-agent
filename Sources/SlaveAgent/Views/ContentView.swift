import AppKit
import SwiftUI

enum MainSelection: String, CaseIterable, Identifiable {
    case guide
    case timeline
    case materials
    case reports

    var id: String { rawValue }

    var title: String {
        switch self {
        case .guide:
            return "使用指引"
        case .timeline:
            return "今日时间线"
        case .materials:
            return "日报素材池"
        case .reports:
            return "日报与站会稿"
        }
    }

    var icon: String {
        switch self {
        case .guide:
            return "book"
        case .timeline:
            return "clock"
        case .materials:
            return "tray.full"
        case .reports:
            return "doc.text"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var eventStore: DailyEventStore
    @State private var selection: MainSelection = .guide

    var body: some View {
        NavigationSplitView {
            List(MainSelection.allCases, selection: $selection) { item in
                Label(item.title, systemImage: item.icon)
                    .tag(item)
            }
            .navigationTitle("牛马 Agent")
        } detail: {
            Group {
                switch selection {
                case .guide:
                    GuideView(selection: $selection)
                case .timeline:
                    TimelineView()
                case .materials:
                    MaterialsView()
                case .reports:
                    ReportsView()
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    recordingButtons

                    SettingsLink {
                        Label("设置", systemImage: "gearshape")
                    }

                    GenerateDigestButton(title: "生成日报") {
                        selection = .reports
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                StatusBarView()
            }
        }
        .onAppear {
            appModel.refreshPrivacyPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appModel.refreshPrivacyPermissions()
        }
    }

    @ViewBuilder
    private var recordingButtons: some View {
        if appModel.isKeyboardCapturing {
            Button {
                appModel.stopKeyboardCapture()
            } label: {
                Label("停止键盘", systemImage: "keyboard.badge.eye")
            }
        } else {
            Button {
                appModel.startKeyboardCapture()
            } label: {
                Label("开启键盘", systemImage: "keyboard")
            }
        }

        if appModel.audioCaptureState.isRecording {
            Button {
                appModel.stopAudioCapture()
            } label: {
                Label("停止语音", systemImage: "mic.slash")
            }
        } else {
            Button {
                appModel.startAudioCapture()
            } label: {
                Label("开始语音", systemImage: "mic")
            }
        }
    }
}

private struct StatusBarView: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var eventStore: DailyEventStore

    var body: some View {
        HStack(spacing: 12) {
            Label(appModel.recordingState.title, systemImage: appModel.recordingState.systemImage)
                .foregroundStyle(appModel.recordingState == .recording ? .red : .secondary)

            Divider()
                .frame(height: 16)

            Text("\(eventStore.events.count) 条素材")
                .foregroundStyle(.secondary)

            if let progress = appModel.generationProgress {
                SwiftUI.TimelineView(.periodic(from: progress.startedAt, by: 1)) { context in
                    HStack(spacing: 8) {
                        Text(progress.phase.title)
                            .lineLimit(1)
                        if progress.phase.isWorking || progress.phase == .finished {
                            ProgressView(value: progress.displayProgress(at: context.date))
                                .progressViewStyle(.linear)
                                .frame(width: 120)
                        }
                        Text(progress.elapsedText(at: context.date))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            } else {
                Text(appModel.statusMessage)
                    .lineLimit(1)
            }

            Spacer()
        }
        .font(.caption)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
