import SwiftUI

// MARK: - 路线（手动选线）
//
// deadman2 播放规则（用户定）：默认起播只用第一条可用普通线；
// 其他路线（含全部 4K、TVBox 站点）只在后台探查、进选线面板，
// 用户点哪条播哪条。没有自动升档、没有迟到自动升、没有竞速抢播、
// 播失败不自动换线——失败只报错，换线由用户在面板手动选。

/// 一条可选路线：面板逐条列路线名 + 档位 + 大小。
struct RouteOption: Identifiable, Hashable {
    /// 路线 id（梯子 rung id / 橘子线路 id / "tvbox-<siteKey>" 等），面板去重用。
    let sourceID: String
    /// 路线名（只在选线面板显示，其他界面不显示源名）。
    let routeName: String
    /// 档位名（4K / 1080P / 720P / 枪版…，照实标，不宣称未验证的画质）。
    let qualityLabel: String
    let url: String
    let headers: [String: String]
    let bitrateKbps: Int?

    var id: String { sourceID + "|" + url }

    init(
        sourceID: String, routeName: String, qualityLabel: String,
        url: String, headers: [String: String] = [:], bitrateKbps: Int? = nil
    ) {
        self.sourceID = sourceID
        self.routeName = routeName
        self.qualityLabel = qualityLabel
        self.url = url
        self.headers = headers
        self.bitrateKbps = bitrateKbps
    }

    /// 梯子/橘子候选 → 路线。
    init(_ candidate: JuziResolved) {
        self.init(
            sourceID: candidate.source,
            routeName: QualityLadder.routeName(
                for: candidate.source, sourceCN: candidate.sourceCN),
            qualityLabel: candidate.qualityLabel,
            url: candidate.url,
            headers: candidate.headers)
    }

    /// 动漫共和国解析结果 → 路线。
    init(_ resolved: ResolvedURL) {
        self.init(
            sourceID: "animerep-" + resolved.name,
            routeName: resolved.routeName.isEmpty ? "动漫共和国" : resolved.routeName,
            qualityLabel: resolved.name,
            url: resolved.url,
            headers: resolved.headers,
            bitrateKbps: resolved.bitrate)
    }

    var is4K: Bool { qualityLabel.contains("4K") }
}

/// 一次点播的会话：引擎 + 当前路线 + 面板路线表。
/// 详情页建会话、给默认线解析器与面板探查器，界面只管显示与手动选。
@MainActor
final class PlaybackSession: ObservableObject {
    let engine: PlayerEngine

    @Published private(set) var title: String = ""
    @Published private(set) var episodeLabel: String = ""
    @Published private(set) var currentRoute: RouteOption?
    /// 面板路线表（探查逐条进来，只增不自动切换）。
    @Published private(set) var routes: [RouteOption] = []
    @Published private(set) var isResolvingDefault = false
    @Published private(set) var isProbing = false
    @Published private(set) var errorMessage: String?
    /// 路线大小显示文案（route id → "约 1.4 GB"），面板打开时逐条算。
    @Published private(set) var routeSizes: [String: String] = [:]
    /// 引擎状态镜像（转发 onStateChange 触发界面刷新）。
    @Published private(set) var engineTick = 0

    private var probeTask: Task<Void, Never>?
    private var generation = 0

    init(engine providedEngine: PlayerEngine? = nil) {
        let engine = providedEngine ?? PlayerEngineFactory.make()
        self.engine = engine
        engine.onStateChange = { [weak self] in
            self?.engineTick &+= 1
        }
        engine.onFailure = { [weak self] message in
            // 只报错，不自动换线：用户在选线面板手动选其他路线。
            self?.errorMessage = "当前路线播放失败：\(message)。点「选线」手动换一条路线。"
        }
    }

    /// 起播：默认线解析出来立刻播；面板探查后台跑，结果只进面板。
    /// - defaultRoute: 第一条可用普通线的解析器（不许在这里竞速 4K）。
    /// - probeRoutes: 全部路线探查器，逐条 onFound 发布，最终返回全表。
    func start(
        title: String, episodeLabel: String, startTime: Double = 0,
        defaultRoute: @escaping () async throws -> RouteOption,
        probeRoutes: @escaping (@escaping (RouteOption) -> Void) async -> [RouteOption]
    ) {
        generation += 1
        let gen = generation
        self.title = title
        self.episodeLabel = episodeLabel
        currentRoute = nil
        routes = []
        routeSizes = [:]
        errorMessage = nil
        isResolvingDefault = true
        probeTask?.cancel()
        engine.stop()

        Task { [weak self] in
            guard let self else { return }
            do {
                let route = try await defaultRoute()
                guard gen == self.generation else { return }
                self.isResolvingDefault = false
                self.addRoute(route)
                self.play(route: route, startTime: startTime)
            } catch {
                guard gen == self.generation else { return }
                self.isResolvingDefault = false
                self.errorMessage = "没有可播的路线：\(error.localizedDescription)"
                AppLog.log("[playback] default route failed title=\(title) error=\(error.localizedDescription)")
            }
        }

        isProbing = true
        probeTask = Task { [weak self] in
            let found = await probeRoutes { route in
                Task { @MainActor [weak self] in
                    guard let self, gen == self.generation else { return }
                    self.addRoute(route)
                }
            }
            guard let self, gen == self.generation else { return }
            for route in found { self.addRoute(route) }
            self.isProbing = false
            AppLog.log("[playback] probe done title=\(title) routes=\(self.routes.count)")
        }
    }

    /// 用户在面板手动选一条路线：保当前进度切换。
    func select(_ route: RouteOption) {
        guard route.id != currentRoute?.id else { return }
        let position = engine.currentTime
        AppLog.log("[playback] manual select route=\(route.routeName) quality=\(route.qualityLabel)")
        play(route: route, startTime: position > 5 ? position : 0)
    }

    func stop() {
        generation += 1
        probeTask?.cancel()
        probeTask = nil
        isProbing = false
        isResolvingDefault = false
        engine.stop()
    }

    /// 面板打开时逐条算大小（拿不到显示“—”，不编）。
    func loadRouteSizes() {
        for route in routes where routeSizes[route.id] == nil {
            routeSizes[route.id] = "计算中…"
            let id = route.id
            let url = route.url
            let bitrate = route.bitrateKbps
            let duration = engine.duration
            Task { [weak self] in
                let info = await ResourceSize.size(
                    for: url, bitrateKbps: bitrate, durationHint: duration)
                guard let self else { return }
                self.routeSizes[id] = info?.displayText ?? "—"
            }
        }
    }

    private func play(route: RouteOption, startTime: Double) {
        guard let url = Self.normalizedURL(route.url) else {
            errorMessage = "路线地址无效，点「选线」手动换一条路线。"
            return
        }
        currentRoute = route
        errorMessage = nil
        engine.load(url: url, headers: route.headers, startTime: startTime)
    }

    private func addRoute(_ route: RouteOption) {
        guard !routes.contains(where: { $0.id == route.id }) else { return }
        routes.append(route)
        // 面板排序：梯子排名在前（4K 靠前方便手动选），同排名保持探查顺序。
        routes = routes.enumerated()
            .sorted { lhs, rhs in
                let lr = QualityLadder.rank(of: lhs.element.sourceID)
                let rr = QualityLadder.rank(of: rhs.element.sourceID)
                return lr == rr ? lhs.offset < rhs.offset : lr < rr
            }
            .map(\.element)
    }

    /// 直链归一化：空格/方括号等非法字符百分号编码后再建 URL。
    static func normalizedURL(_ raw: String) -> URL? {
        if let url = URL(string: raw), url.scheme != nil { return url }
        let encoded = raw.addingPercentEncoding(
            withAllowedCharacters: .urlQueryAllowed.union(
                CharacterSet(charactersIn: ":/?#@!$&'()*+,;=%")))
        guard let encoded else { return nil }
        return URL(string: encoded)
    }
}

// MARK: - 选线面板

/// 选线面板：逐条列路线 + 档位 + 大小，用户选哪条播哪条。
/// 源名只在这里显示。探查中的路线逐条出现，不自动切换。
struct RoutePanelView: View {
    @ObservedObject var session: PlaybackSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if session.routes.isEmpty {
                    HStack(spacing: 10) {
                        if session.isProbing || session.isResolvingDefault {
                            ProgressView()
                            Text("正在探查路线…")
                                .foregroundColor(.secondary)
                        } else {
                            Text("没有探查到可用路线")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                ForEach(session.routes) { route in
                    Button {
                        session.select(route)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(route.routeName)
                                    .font(.body)
                                    .foregroundColor(.primary)
                                Text(route.qualityLabel)
                                    .font(.caption)
                                    .foregroundColor(route.is4K ? .orange : .secondary)
                            }
                            Spacer()
                            Text(session.routeSizes[route.id] ?? "—")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            if route.id == session.currentRoute?.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if session.isProbing, !session.routes.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("还在探查其他路线，探到的会继续列出来")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("选线")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { session.loadRouteSizes() }
            .onChange(of: session.routes.count) { _ in session.loadRouteSizes() }
        }
    }
}
