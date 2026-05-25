import SwiftUI

private enum TimelineReadMode: String, CaseIterable, Identifiable {
    case segmented
    case latest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .segmented:
            return "分段阅读"
        case .latest:
            return "最新倒序"
        }
    }
}

struct TimelineView: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var eventStore: DailyEventStore
    @State private var readMode: TimelineReadMode = .segmented

    var body: some View {
        VStack(spacing: 0) {
            QuickCaptureView()
                .padding()

            LiveAudioStatusView()
                .padding(.horizontal)
                .padding(.bottom, 12)

            KeyboardStatusView()
                .padding(.horizontal)
                .padding(.bottom, 12)

            Divider()

            if eventStore.events.isEmpty {
                EmptyTimelineView()
            } else {
                HStack {
                    Label("上下文比较长时，建议按小时段阅读。", systemImage: "rectangle.split.3x1")
                        .foregroundStyle(.secondary)

                    Spacer()

                    Picker("阅读方式", selection: $readMode) {
                        ForEach(TimelineReadMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }
                .padding(.horizontal)
                .padding(.vertical, 10)

                Divider()

                switch readMode {
                case .segmented:
                    SegmentedTimelineView(events: eventStore.events)
                case .latest:
                    List(eventStore.events.reversed()) { event in
                        EventRowView(event: event)
                    }
                    .listStyle(.inset)
                }
            }
        }
        .navigationTitle("今日时间线")
    }
}

private struct KeyboardStatusView: View {
    @EnvironmentObject private var appModel: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Label("键盘记录", systemImage: appModel.isKeyboardCapturing ? "keyboard.badge.eye" : "keyboard")
                    .font(.headline)
                    .foregroundStyle(appModel.isKeyboardCapturing ? .blue : .primary)

                Text(appModel.keyboardCaptureMessage)
                    .foregroundStyle(.secondary)

                Spacer()

                if appModel.isKeyboardCapturing {
                    Button {
                        appModel.stopKeyboardCapture()
                    } label: {
                        Label("停止", systemImage: "stop.circle")
                    }
                } else {
                    Button {
                        appModel.startKeyboardCapture()
                    } label: {
                        Label("开启", systemImage: "keyboard")
                    }
                }
            }

            if let input = appModel.lastKeyboardInput {
                VStack(alignment: .leading, spacing: 4) {
                    Text("最近键盘输入")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(input.text)
                        .lineLimit(3)
                }
            } else {
                Text("开启后在非黑名单 App 输入内容；到达分段时间、按回车、或切换窗口时会写入时间线。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct LiveAudioStatusView: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var now = Date()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Label("语音转写", systemImage: appModel.audioCaptureState.isRecording ? "waveform.circle.fill" : "waveform.circle")
                    .font(.headline)
                    .foregroundStyle(appModel.audioCaptureState.isRecording ? .red : .primary)

                Text(appModel.audioCaptureState.message)
                    .foregroundStyle(.secondary)

                Spacer()

                if appModel.audioCaptureState.isTranscribing {
                    ProgressView()
                        .controlSize(.small)
                } else if appModel.audioCaptureState.isRecording {
                    Text("\(secondsLeft) 秒后转写")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if appModel.audioCaptureState.isRecording {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
            }

            if let transcript = appModel.lastAudioTranscript {
                VStack(alignment: .leading, spacing: 4) {
                    Text("最近语音")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(transcript.text)
                        .lineLimit(3)
                }
            } else {
                Text("当前版本是准实时：先录一个短切片，再用本地 whisper.cpp 转写，完成后自动进入时间线。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .onReceive(timer) { value in
            now = value
        }
    }

    private var progress: Double {
        guard let startedAt = appModel.audioCaptureState.chunkStartedAt,
              appModel.audioCaptureState.chunkSeconds > 0 else {
            return 0
        }
        return min(max(now.timeIntervalSince(startedAt) / appModel.audioCaptureState.chunkSeconds, 0), 1)
    }

    private var secondsLeft: Int {
        guard let startedAt = appModel.audioCaptureState.chunkStartedAt else {
            return Int(appModel.audioCaptureState.chunkSeconds)
        }
        let elapsed = now.timeIntervalSince(startedAt)
        return max(0, Int(ceil(appModel.audioCaptureState.chunkSeconds - elapsed)))
    }
}

private struct EmptyTimelineView: View {
    @EnvironmentObject private var appModel: AppModel

    var body: some View {
        ContentUnavailableView {
            Label("还没有今日素材", systemImage: "tray")
        } description: {
            Text("开工时点开始记录；模型、权限和黑名单都在设置里。")
        } actions: {
            HStack {
                Button {
                    appModel.startKeyboardCapture()
                } label: {
                    Label("开启键盘", systemImage: "keyboard")
                }
                .disabled(appModel.isKeyboardCapturing)

                Button {
                    appModel.startAudioCapture()
                } label: {
                    Label("开始语音", systemImage: "mic")
                }
                .disabled(appModel.audioCaptureState.isRecording)

                SettingsLink {
                    Label("打开设置", systemImage: "gearshape")
                }
            }
        }
    }
}

private struct QuickCaptureView: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Quick Capture", systemImage: "square.and.pencil")
                    .font(.headline)

                Spacer()

                Button {
                    appModel.addManualNote(text)
                    text = ""
                } label: {
                    Label("收进素材池", systemImage: "plus.circle")
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            TextEditor(text: $text)
                .font(.body)
                .frame(height: 88)
                .scrollContentBackground(.hidden)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct SegmentedTimelineView: View {
    let events: [WorkEvent]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(segments) { segment in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(segment.events) { event in
                                EventRowView(event: event)
                                    .padding(.vertical, 3)

                                if event.id != segment.events.last?.id {
                                    Divider()
                                }
                            }
                        }
                        .padding(.top, 8)
                    } label: {
                        HStack(spacing: 10) {
                            Label(segment.title, systemImage: "clock")
                                .font(.headline)

                            Text("\(segment.events.count) 条素材")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            if !segment.sourceSummary.isEmpty {
                                Text(segment.sourceSummary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding()
        }
    }

    private var segments: [TimelineSegment] {
        let sorted = events.sorted { $0.timestamp > $1.timestamp }
        var buckets: [String: [WorkEvent]] = [:]
        var order: [String] = []

        for event in sorted {
            let key = DateSupport.hourFormatter.string(from: event.timestamp)
            if buckets[key] == nil {
                order.append(key)
            }
            buckets[key, default: []].append(event)
        }

        return order.map { key in
            let bucketEvents = buckets[key] ?? []
            return TimelineSegment(id: key, title: key, events: bucketEvents)
        }
    }
}

private struct TimelineSegment: Identifiable {
    var id: String
    var title: String
    var events: [WorkEvent]

    var sourceSummary: String {
        let sources = events
            .map(\.source)
            .filter { !$0.isEmpty }
            .reduce(into: [String]()) { result, source in
                if !result.contains(source) {
                    result.append(source)
                }
            }
            .prefix(3)
        return sources.joined(separator: " / ")
    }
}

struct EventRowView: View {
    let event: WorkEvent

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(iconColor)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(DateSupport.timeFormatter.string(from: event.timestamp))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(event.type.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if event.sensitivity != .normal {
                        Text("已脱敏")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Text(event.text)
                    .lineLimit(4)

                if !event.source.isEmpty {
                    Text(event.source)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var icon: String {
        switch event.type {
        case .audioTranscript:
            return "waveform"
        case .activitySample:
            return "macwindow"
        case .manualNote:
            return "text.bubble"
        case .keyboardInput:
            return "keyboard"
        case .gitCommit:
            return "point.3.connected.trianglepath.dotted"
        case .marker:
            return "flag"
        }
    }

    private var iconColor: Color {
        switch event.type {
        case .audioTranscript:
            return .blue
        case .activitySample:
            return .secondary
        case .manualNote:
            return .green
        case .keyboardInput:
            return .teal
        case .gitCommit:
            return .purple
        case .marker:
            return .orange
        }
    }
}
