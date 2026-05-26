import AppKit
import SwiftUI

private enum ReportTemplate: String, CaseIterable, Identifiable {
    case concise
    case normal
    case leadership
    case technical

    var id: String { rawValue }

    var title: String {
        switch self {
        case .concise:
            return "简洁版"
        case .normal:
            return "正常版"
        case .leadership:
            return "给领导看的版"
        case .technical:
            return "技术细节版"
        }
    }
}

struct ReportsView: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var eventStore: DailyEventStore

    @State private var selectedTemplate: ReportTemplate = .normal
    @State private var reports = ReportDrafts.empty

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                DigestGenerationProgressView()

                if eventStore.digest == nil {
                    emptyState
                } else {
                    reportEditor
                    standupSection
                    followupSection
                }
            }
            .padding()
        }
        .navigationTitle("日报与站会稿")
        .onAppear(perform: loadDigest)
        .onDisappear(perform: persistReports)
        .onChange(of: eventStore.digest) { _, _ in
            loadDigest()
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("还没有日报草稿", systemImage: "doc.text")
        } description: {
            Text(appModel.isGenerating ? "正在生成，完成后会自动出现在这里。" : "生成后可以在这里编辑和复制。")
        } actions: {
            GenerateDigestButton(title: "生成日报", isProminent: true)
        }
        .frame(maxWidth: .infinity, minHeight: 360)
    }

    private var reportEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("日报草稿", systemImage: "doc.text")
                    .font(.headline)

                Spacer()

                GenerateDigestButton(title: "重新生成")

                Picker("模板", selection: $selectedTemplate) {
                    ForEach(ReportTemplate.allCases) { template in
                        Text(template.title).tag(template)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 520)
            }

            TextEditor(text: currentReportBinding)
                .font(.body)
                .frame(minHeight: 220)
                .scrollContentBackground(.hidden)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Button {
                    copy(currentReportBinding.wrappedValue)
                } label: {
                    Label("复制当前版本", systemImage: "doc.on.doc")
                }

                Button {
                    persistReports()
                    appModel.copyMarkdownToPasteboard()
                } label: {
                    Label("复制完整 Markdown", systemImage: "square.and.arrow.up")
                }

                Button {
                    persistReports()
                    appModel.saveMarkdownFile()
                } label: {
                    Label("保存 Markdown", systemImage: "square.and.arrow.down")
                }

                Button {
                    appModel.revealStorage()
                } label: {
                    Label("打开本地文件", systemImage: "folder")
                }
            }
        }
    }

    private var standupSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("站会稿", systemImage: "person.2.wave.2")
                .font(.headline)

            if let digest = eventStore.digest {
                VStack(alignment: .leading, spacing: 12) {
                    StandupColumnView(title: "昨天完成", items: digest.standup.yesterday)
                    StandupColumnView(title: "今天计划", items: digest.standup.today)
                    StandupColumnView(title: "阻塞事项", items: digest.standup.blockers)
                }
                .padding()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var followupSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("待跟进事项", systemImage: "arrow.triangle.2.circlepath")
                .font(.headline)

            if let digest = eventStore.digest, !digest.followups.isEmpty {
                ForEach(digest.followups) { item in
                    SourceLinkedItemView(item: item)
                }
            } else {
                Text("暂无")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var currentReportBinding: Binding<String> {
        Binding {
            switch selectedTemplate {
            case .concise:
                return reports.concise
            case .normal:
                return reports.normal
            case .leadership:
                return reports.leadership
            case .technical:
                return reports.technical
            }
        } set: { newValue in
            switch selectedTemplate {
            case .concise:
                reports.concise = newValue
            case .normal:
                reports.normal = newValue
            case .leadership:
                reports.leadership = newValue
            case .technical:
                reports.technical = newValue
            }
        }
    }

    private func loadDigest() {
        reports = eventStore.digest?.reports ?? .empty
    }

    private func persistReports() {
        guard var digest = eventStore.digest, digest.reports != reports else {
            return
        }

        digest.reports = reports
        do {
            try eventStore.saveDigest(digest)
        } catch {
            appModel.statusMessage = "保存日报编辑失败：\(error.localizedDescription)"
        }
    }

    private func copy(_ text: String) {
        persistReports()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        appModel.statusMessage = "当前版本已复制。"
    }
}

private struct StandupColumnView: View {
    let title: String
    let items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))

            if items.isEmpty {
                Text("暂无")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items, id: \.self) { item in
                    Label(item, systemImage: "smallcircle.filled.circle")
                        .labelStyle(.titleOnly)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
