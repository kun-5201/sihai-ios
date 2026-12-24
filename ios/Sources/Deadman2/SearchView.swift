import SwiftUI

/// 搜索：动漫 + 影视 + TVBox 站点三路并行，结果分区显示。
/// 源名不显示（TVBox 结果只标“更多结果”）；同名同片在影视路内去重。
struct SearchView: View {
    @State private var keyword = ""
    @State private var animeResults: [Video] = []
    @State private var filmResults: [LibreTVVideo] = []
    @State private var tvboxResults: [TVBoxVideo] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if isSearching {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if let errorMessage {
                        StateRow(text: errorMessage)
                    } else if hasSearched, animeResults.isEmpty,
                              filmResults.isEmpty, tvboxResults.isEmpty {
                        StateRow(text: "没有搜到，换个关键词试试")
                    }
                    if !animeResults.isEmpty {
                        section(title: "动漫") {
                            LazyVGrid(columns: posterGridColumns, spacing: 16) {
                                ForEach(animeResults) { video in
                                    NavigationLink(value: video) {
                                        PosterCard(
                                            name: video.name, pic: video.pic,
                                            remark: video.continu)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if !filmResults.isEmpty {
                        section(title: "影视") {
                            LazyVGrid(columns: posterGridColumns, spacing: 16) {
                                ForEach(filmResults) { video in
                                    NavigationLink(value: video) {
                                        PosterCard(
                                            name: video.name, pic: video.pic,
                                            remark: video.remarks)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if !tvboxResults.isEmpty {
                        section(title: "更多结果") {
                            LazyVGrid(columns: posterGridColumns, spacing: 16) {
                                ForEach(tvboxResults) { item in
                                    NavigationLink(value: item) {
                                        PosterCard(
                                            name: item.video.name,
                                            pic: item.video.pic,
                                            remark: item.video.remarks)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .background(Theme.background)
            .navigationTitle("搜索")
            .searchable(text: $keyword, prompt: "搜动漫、电影、电视剧…")
            .onSubmit(of: .search) { Task { await search() } }
            .navigationDestination(for: Video.self) { video in
                AnimeDetailView(video: video)
            }
            .navigationDestination(for: LibreTVVideo.self) { video in
                FilmDetailView(video: video)
            }
            .navigationDestination(for: TVBoxVideo.self) { item in
                FilmDetailView(video: item.video, tvboxSite: item.site)
            }
        }
    }

    private func section<Content: View>(
        title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
    }

    private func search() async {
        let key = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        isSearching = true
        hasSearched = true
        errorMessage = nil
        animeResults = []
        filmResults = []
        tvboxResults = []

        async let anime: [Video] = {
            (try? await APIClient.shared.search(key: key, limit: 24, page: 1))?
                .items ?? []
        }()
        async let film: [LibreTVVideo] = {
            var merged: [LibreTVVideo] = []
            if let juzi = try? await JuziSource.search(keyword: key, page: 1) {
                merged += juzi.items.map { $0.toLibreTVVideo() }
            }
            if let cms = try? await LibreTVSource.search(keyword: key, page: 1) {
                merged += cms
            }
            // 同名同年份去重，只留第一条。
            var seen = Set<String>()
            return merged.filter {
                seen.insert($0.name + "|" + ($0.year ?? "")).inserted
            }
        }()
        let sites = TVBoxStore.shared.config?.supportedSites ?? []
        async let tvbox = TVBoxCMSClient.searchAll(sites: sites, keyword: key)

        animeResults = await anime
        filmResults = await film
        tvboxResults = await tvbox
        isSearching = false
        AppLog.log("[search] key=\(key) anime=\(animeResults.count) film=\(filmResults.count) tvbox=\(tvboxResults.count)")
    }
}
