import SwiftUI

/// 历史：本地历史（未登录也记）+ 登录后服务端历史合并显示本地优先。
/// 点按回对应详情续播到记的集数与位置。
struct HistoryView: View {
    @State private var items: [LocalHistoryItem] = []
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    StateRow(text: "暂无观看历史")
                } else {
                    List {
                        ForEach(items, id: \.historyKey) { item in
                            NavigationLink {
                                destination(for: item)
                            } label: {
                                HStack(spacing: 12) {
                                    CoverImage(urlString: item.pic, aspect: 3.0 / 4.0)
                                        .frame(width: 48, height: 64)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.name)
                                            .font(.subheadline)
                                            .lineLimit(1)
                                        Text("\(item.part) · \(dateText(item.updatedAt))")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                        .onDelete { offsets in
                            for index in offsets {
                                LocalHistoryStore.delete(items[index])
                            }
                            items = LocalHistoryStore.load()
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .background(Theme.background)
            .navigationTitle("历史")
            .toolbar {
                if !items.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("清空", role: .destructive) {
                            showClearConfirm = true
                        }
                    }
                }
            }
            .confirmationDialog(
                "清空全部观看历史？", isPresented: $showClearConfirm,
                titleVisibility: .visible
            ) {
                Button("清空", role: .destructive) {
                    LocalHistoryStore.clear()
                    items = []
                }
                Button("取消", role: .cancel) {}
            }
            .onAppear { items = LocalHistoryStore.load() }
        }
    }

    @ViewBuilder
    private func destination(for item: LocalHistoryItem) -> some View {
        if item.isLibreTV, let vodId = item.vodId {
            FilmDetailView(
                video: LibreTVVideo(
                    vodId: vodId, name: item.name, pic: item.pic,
                    typeName: item.typeName,
                    provider: LibreTVProvider(
                        rawValue: item.providerRaw ?? "cms") ?? .cms,
                    cateType: item.cateType,
                    source: item.sourceBaseURL.map {
                        LibreTVSourceInfo(
                            id: item.sourceName ?? "history",
                            name: item.sourceName ?? "",
                            baseURL: $0)
                    }),
                initialPart: item.part,
                resumeTime: Double(item.timePoint))
        } else {
            AnimeDetailView(
                video: Video(
                    id: item.vid, cid: nil, name: item.name, ename: nil,
                    area: nil, year: nil, continu: nil, total: nil,
                    isend: nil, pic: item.pic, type: nil, content: nil,
                    actor: nil, director: nil, hits: nil, updated_at: nil,
                    ischarge: nil, gold: nil),
                initialPart: item.part,
                resumeTime: Double(item.timePoint))
        }
    }

    private func dateText(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        return fmt.string(from: date)
    }
}
