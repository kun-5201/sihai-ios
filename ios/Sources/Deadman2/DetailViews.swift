import SwiftUI

// MARK: - 详情页（动漫 / 影视共用播放会话）
//
// 起播规则统一：默认只播第一条可用普通线；全部路线（梯子 4K、
// 橘子各线、TVBox 站点）后台探查进选线面板，用户手动选。

/// 详情页播放区：内嵌播放器 + 全屏入口。还没点播时显示封面大图。
struct DetailPlayerArea: View {
    @ObservedObject var session: PlaybackSession
    let cover: String?
    let hasStarted: Bool
    @State private var showFullscreen = false

    var body: some View {
        Group {
            if hasStarted {
                PlayerView(session: session, onFullscreen: { showFullscreen = true })
            } else {
                CoverImage(urlString: cover, aspect: 16.0 / 9.0)
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .fullScreenCover(isPresented: $showFullscreen) {
            FullscreenPlayerView(session: session)
        }
    }
}

// MARK: - 动漫详情（动漫共和国）

struct AnimeDetailView: View {
    let video: Video
    var initialPart: String? = nil
    var resumeTime: Double = 0

    @StateObject private var session = PlaybackSession()
    @State private var detail: VideoDetail?
    @State private var selectedGroupIndex = 0
    @State private var selectedPart: String?
    @State private var hasStarted = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var recommendations: [Video] = []

    private var groups: [PlayGroup] { detail?.parts ?? [] }
    private var currentGroup: PlayGroup? {
        groups.indices.contains(selectedGroupIndex) ? groups[selectedGroupIndex] : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DetailPlayerArea(
                    session: session, cover: detail?.pic ?? video.pic,
                    hasStarted: hasStarted)
                header
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let errorMessage {
                    StateRow(text: errorMessage)
                } else {
                    episodeSection
                    if let content = stripHTMLTags(detail?.content) {
                        Text(content)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    recommendationSection
                }
            }
            .padding()
        }
        .background(Theme.background)
        .navigationTitle(video.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onDisappear { session.stop() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(detail?.name ?? video.name)
                .font(.title3)
                .fontWeight(.bold)
            Text(metaLine)
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private var metaLine: String {
        [detail?.year ?? video.year, detail?.area ?? video.area,
         detail?.type ?? video.type, detail?.continu ?? video.continu]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private var episodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if groups.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                            Button(group.play_zh ?? "线路\(index + 1)") {
                                selectedGroupIndex = index
                                selectedPart = group.part.first
                            }
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                index == selectedGroupIndex ? Theme.accent : Theme.card)
                            .foregroundColor(index == selectedGroupIndex ? .white : .primary)
                            .clipShape(Capsule())
                        }
                    }
                }
            }
            if let group = currentGroup {
                LazyVGrid(columns: episodeGridColumns, spacing: 8) {
                    ForEach(group.part, id: \.self) { part in
                        EpisodeButton(label: part, selected: part == selectedPart) {
                            play(group: group, part: part)
                        }
                    }
                }
            } else {
                StateRow(text: "暂无可播分集")
            }
        }
    }

    private var recommendationSection: some View {
        Group {
            if !recommendations.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("热门推荐").font(.headline)
                    LazyVGrid(columns: posterGridColumns, spacing: 16) {
                        ForEach(recommendations) { item in
                            NavigationLink(value: item) {
                                PosterCard(
                                    name: item.name, pic: item.pic,
                                    remark: item.continu)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func load() async {
        do {
            let data = try await APIClient.shared.videoDetail(id: video.id)
            detail = data
            if let initialPart,
               let groupIndex = data.parts?.firstIndex(where: {
                   $0.part.contains(initialPart)
               }) {
                selectedGroupIndex = groupIndex
                selectedPart = initialPart
            } else {
                selectedPart = data.parts?.first?.part.first
            }
            if let list = try? await APIClient.shared.videoList(
                channel: video.cid, limit: 9, page: 1) {
                recommendations = list.items.filter { $0.id != video.id }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
        if initialPart != nil, let group = currentGroup, let part = selectedPart {
            play(group: group, part: part, startTime: resumeTime)
        }
    }

    private func play(group: PlayGroup, part: String, startTime: Double = 0) {
        selectedPart = part
        hasStarted = true
        let vid = video.id
        let title = detail?.name ?? video.name
        let year = detail?.year ?? video.year
        let partIndex = group.part.firstIndex(of: part) ?? 0
        let sites = TVBoxStore.shared.config?.supportedSites ?? []

        LocalHistoryStore.save(LocalHistoryItem(
            vid: vid, name: title, pic: detail?.pic ?? video.pic,
            play: group.play, part: part,
            timePoint: Int(startTime), updatedAt: Date()))
        Task {
            await APIClient.shared.reportHistory(
                vid: vid, play: group.play, part: part, timePoint: Int(startTime))
        }

        session.start(
            title: title, episodeLabel: part, startTime: startTime,
            defaultRoute: {
                // 默认线：动漫共和国解析结果里第一条普通线
                // （H.264 优先、非 4K 次之），不竞速梯子。
                let sources = try await APIClient.shared.playSource(
                    vid: vid, play: group.play, part: part)
                guard let source = sources.first else {
                    throw APIError.invalidResponse
                }
                let urls = try await PlayResolver.resolve(source: source)
                let chosen = urls.first(where: { $0.isAVC })
                    ?? urls.first(where: {
                        !$0.name.localizedCaseInsensitiveContains("4K") && !$0.isHEVC
                    })
                    ?? urls.first(where: { !$0.isHEVC })
                    ?? urls.first
                guard let chosen else { throw APIError.invalidResponse }
                return RouteOption(chosen)
            },
            probeRoutes: { onFound in
                // 面板探查：动漫共和国全部档 + 梯子全部路线 + TVBox 站点。
                var routes: [RouteOption] = []
                if let sources = try? await APIClient.shared.playSource(
                    vid: vid, play: group.play, part: part),
                   let source = sources.first,
                   let urls = try? await PlayResolver.resolve(source: source) {
                    for url in urls {
                        let route = RouteOption(url)
                        routes.append(route)
                        onFound(route)
                    }
                }
                async let ladder = QualityLadder.allCandidates(
                    title: title, year: year, partIndex: partIndex,
                    directEpisodes: [], currentSourceID: nil, excluding: [],
                    onFound: { onFound(RouteOption($0)) })
                async let tvbox = TVBoxCMSClient.panelRoutes(
                    sites: sites, title: title, year: year,
                    partIndex: partIndex, onFound: onFound)
                routes += await ladder.map(RouteOption.init)
                routes += await tvbox
                return routes
            })
    }
}

// MARK: - 影视详情（橘子默认路 / CMS / TVBox 站点）

struct FilmDetailView: View {
    let video: LibreTVVideo
    /// TVBox 搜索进来的片子带站点，详情走该站；其他路为 nil。
    var tvboxSite: TVBoxSite? = nil
    var initialPart: String? = nil
    var resumeTime: Double = 0

    @StateObject private var session = PlaybackSession()
    @State private var juziDetail: JuziDetail?
    @State private var cmsDetail: LibreTVDetail?
    @State private var selectedPart: String?
    @State private var hasStarted = false
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var isJuzi: Bool { tvboxSite == nil && video.provider == .juzi }
    private var episodeNames: [String] {
        if isJuzi {
            return (juziDetail?.episodes ?? []).map { JuziSource.episodeName($0) }
        }
        return (cmsDetail?.episodes ?? []).map(\.name)
    }
    private var intro: String? {
        stripHTMLTags(isJuzi ? (juziDetail?.intro ?? juziDetail?.brief) : cmsDetail?.content)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DetailPlayerArea(
                    session: session, cover: video.pic, hasStarted: hasStarted)
                VStack(alignment: .leading, spacing: 4) {
                    Text(video.name)
                        .font(.title3)
                        .fontWeight(.bold)
                    Text(metaLine)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let errorMessage {
                    StateRow(text: errorMessage)
                } else {
                    if episodeNames.isEmpty {
                        StateRow(text: "暂无可播分集")
                    } else {
                        LazyVGrid(columns: episodeGridColumns, spacing: 8) {
                            ForEach(episodeNames, id: \.self) { part in
                                EpisodeButton(
                                    label: part, selected: part == selectedPart
                                ) {
                                    play(part: part)
                                }
                            }
                        }
                    }
                    if let intro {
                        Text(intro)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding()
        }
        .background(Theme.background)
        .navigationTitle(video.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onDisappear { session.stop() }
    }

    private var metaLine: String {
        [video.year, video.area, video.typeName, video.remarks]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private func load() async {
        do {
            if isJuzi, let dramaId = Int(video.vodId) {
                juziDetail = try await JuziSource.detail(dramaId: dramaId)
            } else if let tvboxSite {
                cmsDetail = try await TVBoxCMSClient.detail(
                    site: tvboxSite, vodId: video.vodId)
            } else {
                cmsDetail = try await LibreTVSource.detail(
                    vodId: video.vodId, source: video.source)
            }
            selectedPart = initialPart.flatMap { episodeNames.contains($0) ? $0 : nil }
                ?? episodeNames.first
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
        if initialPart != nil, let part = selectedPart, errorMessage == nil {
            play(part: part, startTime: resumeTime)
        }
    }

    private func play(part: String, startTime: Double = 0) {
        guard let partIndex = episodeNames.firstIndex(of: part) else { return }
        selectedPart = part
        hasStarted = true
        let title = video.name
        let year = video.year
        let sites = TVBoxStore.shared.config?.supportedSites ?? []

        LocalHistoryStore.save(LocalHistoryItem(
            vid: video.numericID, name: title, pic: video.pic,
            play: "", part: part,
            timePoint: Int(startTime), updatedAt: Date(),
            providerRaw: video.provider.rawValue, vodId: video.vodId,
            typeName: video.typeName, cateType: video.cateType,
            sourceName: video.source?.name,
            sourceBaseURL: video.source?.baseURL))

        if isJuzi, let detail = juziDetail {
            let episode = detail.episodes[partIndex]
            session.start(
                title: title, episodeLabel: part, startTime: startTime,
                defaultRoute: {
                    // 默认线：橘子第一条可用普通线（resolveEpisode
                    // 已是手动选线口径：非 4K 优先，4K 只进面板）。
                    guard let resolved = await JuziSource.resolveEpisode(
                        detail: detail, episode: episode)
                    else { throw JuziError.noPlayableLine }
                    return RouteOption(resolved)
                },
                probeRoutes: { onFound in
                    async let panel = QualityLadder.juziAllCandidates(
                        detail: detail, episode: episode,
                        title: title, year: year, partIndex: partIndex,
                        choice: .auto, excluding: [],
                        onFound: { onFound(RouteOption($0)) })
                    async let tvbox = TVBoxCMSClient.panelRoutes(
                        sites: sites, title: title, year: year,
                        partIndex: partIndex, onFound: onFound)
                    var routes = await panel.map(RouteOption.init)
                    routes += await tvbox
                    return routes
                })
        } else if let detail = cmsDetail {
            let episodes = detail.episodes
            let direct = episodes[partIndex]
            let currentSourceID = video.source?.id
            session.start(
                title: title, episodeLabel: part, startTime: startTime,
                defaultRoute: {
                    // 默认线：CMS 直链直接播，不探查、不竞速。
                    RouteOption(
                        sourceID: QualityLadder.cmsDirectID,
                        routeName: QualityLadder.routeName(
                            for: QualityLadder.cmsDirectID),
                        qualityLabel: "1080P", url: direct.url)
                },
                probeRoutes: { onFound in
                    async let ladder = QualityLadder.allCandidates(
                        title: title, year: year, partIndex: partIndex,
                        directEpisodes: episodes,
                        currentSourceID: currentSourceID, excluding: [],
                        onFound: { onFound(RouteOption($0)) })
                    async let tvbox = TVBoxCMSClient.panelRoutes(
                        sites: sites, title: title, year: year,
                        partIndex: partIndex, onFound: onFound)
                    var routes = await ladder.map(RouteOption.init)
                    routes += await tvbox
                    return routes
                })
        }
    }
}
