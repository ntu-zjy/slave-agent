import SwiftUI

struct MaterialsView: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var eventStore: DailyEventStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                DigestGenerationProgressView()

                if let digest = eventStore.digest {
                    HStack {
                        Label("素材池", systemImage: "tray.full")
                            .font(.headline)

                        Spacer()

                        GenerateDigestButton(title: "重新整理")
                    }

                    DigestSectionView(title: "今日完成", systemImage: "checkmark.circle", items: digest.materials.completed)
                    DigestSectionView(title: "沟通对齐", systemImage: "bubble.left.and.bubble.right", items: digest.materials.communications)
                    DigestSectionView(title: "问题排查", systemImage: "stethoscope", items: digest.materials.investigations)
                    DigestSectionView(title: "风险与阻塞", systemImage: "exclamationmark.triangle", items: digest.materials.risks)
                    DigestSectionView(title: "明日计划", systemImage: "calendar.badge.clock", items: digest.materials.tomorrow)
                    DigestSectionView(title: "待跟进", systemImage: "arrow.triangle.2.circlepath", items: digest.followups)
                    DigestSectionView(title: "疑似敏感内容", systemImage: "lock.shield", items: digest.excludedSensitiveItems)
                } else {
                    ContentUnavailableView {
                        Label("还没有素材池", systemImage: "tray.full")
                    } description: {
                        Text(appModel.isGenerating ? "正在整理，完成后会自动出现在这里。" : "先记录一些素材，然后生成日报。")
                    } actions: {
                        GenerateDigestButton(title: "整理素材池", isProminent: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 360)
                }
            }
            .padding()
        }
        .navigationTitle("日报素材池")
    }
}

private struct DigestSectionView: View {
    @EnvironmentObject private var eventStore: DailyEventStore

    let title: String
    let systemImage: String
    let items: [DigestItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.headline)

            if items.isEmpty {
                Text("暂无")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            } else {
                ForEach(items) { item in
                    SourceLinkedItemView(item: item)
                }
            }
        }
    }
}

struct SourceLinkedItemView: View {
    @EnvironmentObject private var eventStore: DailyEventStore
    let item: DigestItem

    var body: some View {
        DisclosureGroup {
            let sources = eventStore.events.filter { item.sourceEventIDs.contains($0.id) }
            if sources.isEmpty {
                Text("没有关联到具体来源。")
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(sources) { event in
                        EventRowView(event: event)
                            .padding(.vertical, 2)
                    }
                }
                .padding(.top, 6)
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.body.weight(.medium))

                if !item.detail.isEmpty {
                    Text(item.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }

                Text("\(item.sourceEventIDs.count) 条来源")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}
