import SwiftUI

/// 首页：推荐 / 动漫 / Netflix / 电影 / 电视剧 / 韩剧 / 综艺 七个频道。
/// 推荐页顶部静态封面每天换 4 部（日期种子，同一天固定）+ 各动漫
/// 频道分区；其他频道是分页网格。源名不显示。
struct HomeView: View {
    enum ChannelTab: String, CaseIterable, Identifiable {
        case recommend = "推荐"
        case anime = "动漫"
        case netflix = "Netflix"
        case movie = "电影"
        case tv = "电视剧"
        case korean = "韩剧"
        case variety = "综艺"
        var id: String { rawValue }

        var filmCategory: LibreTVCategory? {
            switch self {
            case .netflix: return .netflix
            case .movie: return .movie
            case .tv: return .tv
            case .korean: return .korean
            case .variety: return .variety
            case .recommend, .anime: return nil
            }
        }
    }

    @State private var tab: ChannelTab = .recommend
    @State private var dailyCovers: [LibreTVVideo] = []
    @State private var coverSelection = 0
    @State private var sections: [(channel: Channel, videos: [Video])] = []
    @State private var animeItems: [Video] = []
    @State private var filmItems: [LibreTVVideo] = []
    @State private var page = 1
    @State private var serverPage = 1
    @State private var hasMore = true
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                channelBar
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if tab == .recommend {
                            dailyCoverCarousel
                            recommendSections
                        } else if tab == .anime {
                            animeGrid
                        } else {
                            filmGrid
                        }
                        if isLoading {
                            ProgressView().frame(maxWidth: .infinity)
                        } else if let errorMessage {
                            StateRow(text: errorMessage)
                        }
                    }
                    .padding()
                }
            }
            .background(Theme.background)
            .navigationTitle("deadman2")
            .navigationDestination(for: Video.self) { video in
                AnimeDetailView(video: video)
            }
            .navigationDestination(for: LibreTVVideo.self) { video in
                FilmDetailView(video: video)
            }
            .task {
                await loadDailyCovers()
                await loadRecommend()
            }
            .onChange(of: tab) { _ in
                Task { await reloadTab() }
            }
        }
    }

    private var channelBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ChannelTab.allCases) { item in
                    Button(item.rawValue) { tab = item }
                        .font(.subheadline)
                        .fontWeight(tab == item ? .bold : .regular)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(tab == item ? Theme.accent : Theme.card)
                        .foregroundColor(tab == item ? .white : .primary)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
        }
    }

    // MARK: 推荐

    private var dailyCoverCarousel: some View {
        Group {
            if dailyCovers.isEmpty {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Theme.card)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
            } else {
                TabView(selection: $coverSelection) {
                    ForEach(Array(dailyCovers.enumerated()), id: \.element.id) { index, video in
                        NavigationLink(value: video) {
                            ZStack(alignment: .bottomLeading) {
                                CoverImage(urlString: video.pic, aspect: 16.0 / 9.0)
                                LinearGradient(
                                    colors: [.clear, .black.opacity(0.65)],
                                    startPoint: .center, endPoint: .bottom)
                                Text(video.name)
                                    .font(.headline)
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                    .padding(14)
                            }
                        }
                        .buttonStyle(.plain)
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var recommendSections: some View {
        ForEach(sections, id: \.channel.id) { section in
            VStack(alignment: .leading, spacing: 10) {
                Text("推荐·\(section.channel.name)")
                    .font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(section.videos) { video in
                            NavigationLink(value: video) {
                                PosterCard(
                                    name: video.name, pic: video.pic,
                                    remark: video.continu)
                                .frame(width: 104)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: 网格

    private var animeGrid: some View {
        LazyVGrid(columns: posterGridColumns, spacing: 16) {
            ForEach(animeItems) { video in
                NavigationLink(value: video) {
                    PosterCard(name: video.name, pic: video.pic, remark: video.continu)
                }
                .buttonStyle(.plain)
                .onAppear {
                    if video.id == animeItems.last?.id { Task { await loadMore() } }
                }
            }
        }
    }

    private var filmGrid: some View {
        LazyVGrid(columns: posterGridColumns, spacing: 16) {
            ForEach(filmItems) { video in
                NavigationLink(value: video) {
                    PosterCard(name: video.name, pic: video.pic, remark: video.remarks)
                }
                .buttonStyle(.plain)
                .onAppear {
                    if video.id == filmItems.last?.id { Task { await loadMore() } }
                }
            }
        }
    }

    // MARK: 数据

    private func reloadTab() async {
        errorMessage = nil
        page = 1
        serverPage = 1
        hasMore = true
        switch tab {
        case .recommend:
            if sections.isEmpty { await loadRecommend() }
        case .anime:
            animeItems = []
            await loadAnime(page: 1)
        default:
            filmItems = []
            await loadFilm(page: 1)
        }
    }

    private func loadMore() async {
        guard hasMore, !isLoading else { return }
        switch tab {
        case .anime: await loadAnime(page: page + 1)
        case .recommend: break
        default: await loadFilm(page: page + 1)
        }
    }

    private func loadRecommend() async {
        isLoading = true
        var channels = (try? await APIClient.shared.channels()) ?? []
        if channels.isEmpty {
            channels = [
                Channel(id: 20, name: "日漫", types: nil, years: nil,
                        areas: nil, oid: nil, pid: nil),
                Channel(id: 21, name: "国漫", types: nil, years: nil,
                        areas: nil, oid: nil, pid: nil),
            ]
        }
        var loaded: [(channel: Channel, videos: [Video])] = []
        for channel in channels {
            if let data = try? await APIClient.shared.videoList(
                channel: channel.id, sort: "hits", limit: 10, page: 1),
               !data.items.isEmpty {
                loaded.append((channel, data.items))
            }
        }
        sections = loaded
        if loaded.isEmpty { errorMessage = "推荐加载失败，检查网络后重试" }
        isLoading = false
    }

    private func loadAnime(page target: Int) async {
        isLoading = true
        do {
            let data = try await APIClient.shared.videoList(
                channel: nil, limit: 24, page: target)
            if target == 1 {
                animeItems = data.items
            } else {
                var seen = Set(animeItems.map(\.id))
                animeItems.append(contentsOf: data.items.filter {
                    seen.insert($0.id).inserted
                })
            }
            page = target
            hasMore = animeItems.count < data.total && !data.items.isEmpty
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    /// 影视频道：默认 CMS 路；存过 juzi 偏好且非韩剧/综艺时走橘子路
    /// （韩剧/综艺橘子没有分类字段，只走 CMS，不拿电视剧冒充）。
    private func loadFilm(page target: Int) async {
        guard let category = tab.filmCategory else { return }
        isLoading = true
        do {
            let provider = LibreTVProvider(
                rawValue: UserDefaults.standard.string(
                    forKey: "limi.libretv.provider") ?? "cms") ?? .cms
            let list: [LibreTVVideo]
            if provider == .juzi, category != .korean, category != .variety {
                if category == .netflix {
                    let result = try await JuziSource.netflixVideos(
                        page: target == 1 ? 1 : serverPage)
                    list = result.items.map { $0.toLibreTVVideo() }
                    hasMore = result.hasMore
                    if result.hasMore { serverPage += 1 }
                } else {
                    let (found, next) = try await JuziSource.categoryVideos(
                        for: category, startingAt: target == 1 ? 1 : serverPage)
                    serverPage = next
                    list = found.map { $0.toLibreTVVideo() }
                    hasMore = !list.isEmpty
                }
            } else {
                list = try await LibreTVSource.categoryVideos(
                    for: category, page: target)
                hasMore = !list.isEmpty
            }
            if target == 1 {
                filmItems = list
            } else {
                var seen = Set(filmItems.map(\.id))
                filmItems.append(contentsOf: list.filter {
                    seen.insert($0.id).inserted
                })
            }
            page = target
            if list.isEmpty { hasMore = false }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    /// 顶部静态封面：每天随机 4 部电影，日期种子洗牌，同一天固定、
    /// 跨天自动换新；选中 id 缓存当天，列表顺序微变也不换片。
    private func loadDailyCovers() async {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        let today = fmt.string(from: Date())
        let seed = today.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) }
        let poolPage = abs(seed) % 8 + 1
        var pool = (try? await LibreTVSource.categoryVideos(
            for: .movie, page: poolPage)) ?? []
        if pool.count < 4, poolPage != 1 {
            pool = (try? await LibreTVSource.categoryVideos(
                for: .movie, page: 1)) ?? pool
        }
        pool = pool.filter { !($0.pic ?? "").isEmpty }
        guard !pool.isEmpty else { return }
        let defaults = UserDefaults.standard
        if defaults.string(forKey: "deadman2.dailyCoverDate") == today,
           let ids = defaults.stringArray(forKey: "deadman2.dailyCoverIDs"),
           ids.count == 4 {
            let byID = Dictionary(pool.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let cached = ids.compactMap { byID[$0] }
            if cached.count == 4 {
                dailyCovers = cached
                return
            }
        }
        var state = UInt64(abs(seed)) &+ 0x9E3779B97F4A7C15
        var shuffled = pool
        if shuffled.count > 1 {
            for i in stride(from: shuffled.count - 1, through: 1, by: -1) {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let j = Int((state >> 33) % UInt64(i + 1))
                shuffled.swapAt(i, j)
            }
        }
        dailyCovers = Array(shuffled.prefix(4))
        defaults.set(today, forKey: "deadman2.dailyCoverDate")
        defaults.set(dailyCovers.map(\.id), forKey: "deadman2.dailyCoverIDs")
        AppLog.log("[home] daily covers date=\(today) count=\(dailyCovers.count)")
    }
}
