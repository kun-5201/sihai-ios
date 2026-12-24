import Foundation

// MARK: - TVBox / FongMi 配置解析层（预留接入）
//
// 用户夸克分享里的「接口配置地址」还没发链接，先按 TVBox/FongMi
// 通用配置格式把解析层做好：
// - 单仓：{ spider, sites: [...], lives: [...], parses: [...] }
// - 多仓：{ urls: [{ name, url }, ...] }，取第一仓并保留仓名列表
// - base64 包装：整份配置 base64（可带 base64:// 前缀）自动解
// - sites: type 0 = XML CMS，type 1 = JSON CMS（都可搜索/详情/播放，
//   复用现有 CMS 逻辑）；type 3 = spider jar，本机跑不了，标记不支持，
//   不进搜索与选线面板（不编假结果）。
// - lives: [{ name, url, type }]，url 指向 txt/m3u 直播列表，
//   解析成分组+频道，点播走同一播放层。
// - parses: [{ name, url, type }]，只解析保留，暂不参与播放。
// 配置地址在「我的」里填入/粘贴，默认填已验活的 OK 线路配置；
// 直播另有 3 条内置源（builtInLiveSources），不依赖配置。

/// TVBox 站点（sites 一条）。
struct TVBoxSite: Identifiable, Hashable {
    let key: String
    let name: String
    /// 0 XML CMS / 1 JSON CMS / 3 spider jar（不支持）。
    let type: Int
    let api: String
    let searchable: Bool
    let quickSearch: Bool

    var id: String { key }
    /// 本机能直接用的 CMS 站点。
    var isSupportedCMS: Bool { (type == 0 || type == 1) && api.hasPrefix("http") }
    /// 转现有 CMS 源信息（type 1 复用 LibreTVSource 搜索/详情）。
    var cmsSource: LibreTVSourceInfo {
        LibreTVSourceInfo(id: "tvbox-" + key, name: name, baseURL: api)
    }
}

/// TVBox 直播源（lives 一条）：url 是 txt/m3u 列表地址。
struct TVBoxLiveSource: Identifiable, Hashable {
    let name: String
    let url: String
    let type: Int?
    var id: String { name + "|" + url }
}

/// 内置直播源（2026-12-25 复测列表+频道样本活，见 QUARK_RETEST.md
/// 第六节）：不填配置也能看直播；配置 lives 与之合并去重。
let builtInLiveSources: [TVBoxLiveSource] = [
    TVBoxLiveSource(name: "zbds", url: "https://live.zbds.top/tv/iptv4.txt", type: 0),
    TVBoxLiveSource(
        name: "Kimentanm",
        url: "https://ghproxy.net/https://raw.githubusercontent.com/Kimentanm/aptv/master/m3u/iptv.m3u",
        type: 0),
    TVBoxLiveSource(
        name: "24live",
        url: "https://urlzf.zone.id/iptv-api/output/user_result.m3u", type: 0),
]

/// TVBox 解析接口（parses 一条）：只保留，暂不参与播放。
struct TVBoxParse: Identifiable, Hashable {
    let name: String
    let url: String
    let type: Int?
    var id: String { name + "|" + url }
}

/// 一份解析好的 TVBox 配置。
struct TVBoxConfigData {
    var sites: [TVBoxSite] = []
    var lives: [TVBoxLiveSource] = []
    var parses: [TVBoxParse] = []
    /// spider jar 地址：只记录，本机不加载执行。
    var spider: String?
    /// 多仓时全部仓（名字+地址），当前加载的是第一仓。
    var warehouses: [(name: String, url: String)] = []

    var supportedSites: [TVBoxSite] { sites.filter(\.isSupportedCMS) }
    var unsupportedSiteCount: Int { sites.count - supportedSites.count }
}

enum TVBoxError: LocalizedError {
    case emptyAddress
    case fetchFailed(String)
    case invalidConfig

    var errorDescription: String? {
        switch self {
        case .emptyAddress: return "还没填配置地址"
        case .fetchFailed(let message): return "配置拉取失败：\(message)"
        case .invalidConfig: return "配置格式无法识别（不是 TVBox 单仓/多仓 JSON）"
        }
    }
}

// MARK: - 配置拉取与解析

enum TVBoxConfigLoader {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    /// 拉配置并解析。address 可以是单仓或多仓地址。
    static func load(address: String) async throws -> TVBoxConfigData {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TVBoxError.emptyAddress }
        let text = try await fetchText(trimmed)
        let json = try decodeConfigJSON(text)

        // 多仓：{ urls: [{name, url}] } → 拉第一仓，仓名列表保留。
        if let urls = json["urls"] as? [[String: Any]], !urls.isEmpty {
            let warehouses: [(name: String, url: String)] = urls.compactMap { item in
                guard let url = item["url"] as? String, !url.isEmpty else { return nil }
                return (name: (item["name"] as? String) ?? url, url: url)
            }
            guard let first = warehouses.first else { throw TVBoxError.invalidConfig }
            var data = try await load(address: first.url)
            data.warehouses = warehouses
            AppLog.log("[tvbox] multi-warehouse count=\(warehouses.count) loaded=\(first.name)")
            return data
        }

        var data = TVBoxConfigData()
        data.spider = json["spider"] as? String
        data.sites = (json["sites"] as? [[String: Any]] ?? []).compactMap(parseSite)
        data.lives = (json["lives"] as? [[String: Any]] ?? []).compactMap { item in
            guard let url = item["url"] as? String, url.hasPrefix("http") else { return nil }
            return TVBoxLiveSource(
                name: (item["name"] as? String) ?? "直播",
                url: url,
                type: intValue(item["type"]))
        }
        data.parses = (json["parses"] as? [[String: Any]] ?? []).compactMap { item in
            guard let url = item["url"] as? String, !url.isEmpty else { return nil }
            return TVBoxParse(
                name: (item["name"] as? String) ?? "解析",
                url: url,
                type: intValue(item["type"]))
        }
        AppLog.log("[tvbox] config sites=\(data.sites.count) supported=\(data.supportedSites.count) lives=\(data.lives.count) parses=\(data.parses.count) spider=\(data.spider != nil)")
        return data
    }

    private static func parseSite(_ item: [String: Any]) -> TVBoxSite? {
        guard let key = item["key"] as? String, !key.isEmpty,
              let api = item["api"] as? String, !api.isEmpty
        else { return nil }
        return TVBoxSite(
            key: key,
            name: (item["name"] as? String) ?? key,
            type: intValue(item["type"]) ?? 1,
            api: api,
            searchable: (intValue(item["searchable"]) ?? 1) != 0,
            quickSearch: (intValue(item["quickSearch"]) ?? 0) != 0)
    }

    /// 配置文本 → JSON 对象：直 JSON / base64 包装 / 带注释行都容错。
    static func decodeConfigJSON(_ rawText: String) throws -> [String: Any] {
        var text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("base64://") {
            text = String(text.dropFirst("base64://".count))
        }
        if !text.hasPrefix("{") {
            // 整份 base64：去掉空白后解码。
            let compact = text.filter { !$0.isWhitespace }
            if let data = Data(base64Encoded: compact),
               let decoded = String(data: data, encoding: .utf8) {
                text = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        // 去掉 // 注释行（部分配置带注释，标准 JSON 解析会失败）。
        let cleaned = text
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        guard let data = cleaned.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any]
        else { throw TVBoxError.invalidConfig }
        return dict
    }

    static func fetchText(_ address: String) async throws -> String {
        guard let url = URL(string: address) else {
            throw TVBoxError.fetchFailed("地址无效")
        }
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                throw TVBoxError.fetchFailed("HTTP \(http.statusCode)")
            }
            guard let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .gbkFallback)
            else { throw TVBoxError.fetchFailed("内容不是文本") }
            return text
        } catch let error as TVBoxError {
            throw error
        } catch {
            throw TVBoxError.fetchFailed(error.localizedDescription)
        }
    }

    static func intValue(_ value: Any?) -> Int? {
        switch value {
        case let n as NSNumber: return n.intValue
        case let s as String: return Int(s)
        default: return nil
        }
    }
}

private extension String.Encoding {
    /// 部分直播 txt 是 GBK 编码的兜底。
    static var gbkFallback: String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    }
}

// MARK: - 配置存储（「我的」里填地址）

@MainActor
final class TVBoxStore: ObservableObject {
    static let shared = TVBoxStore()

    @Published private(set) var config: TVBoxConfigData?
    @Published private(set) var isLoading = false
    @Published private(set) var loadError: String?

    private let addressKey = "deadman2.tvbox.configURL"

    /// 默认配置：OK 线路（2026-12-25 上海复测可拉、含 15 个 type1
    /// CMS 站 + lives，见 QUARK_RETEST.md）。用户改过/清空后以存的为准。
    static let defaultAddress = "https://raw.liucn.cc/box/m.json"

    var address: String {
        get { UserDefaults.standard.string(forKey: addressKey) ?? Self.defaultAddress }
        set { UserDefaults.standard.set(newValue, forKey: addressKey) }
    }

    private init() {}

    /// 有已存地址就加载（启动/进「我的」时调；没填什么都不做）。
    func loadIfConfigured() async {
        guard config == nil, !address.isEmpty else { return }
        await reload()
    }

    func reload() async {
        let target = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            config = nil
            loadError = nil
            return
        }
        isLoading = true
        loadError = nil
        do {
            config = try await TVBoxConfigLoader.load(address: target)
        } catch {
            loadError = error.localizedDescription
            AppLog.log("[tvbox] load failed error=\(error.localizedDescription)")
        }
        isLoading = false
    }

    func clear() {
        address = ""
        config = nil
        loadError = nil
    }
}

// MARK: - CMS 站点搜索/详情（type 0 XML / type 1 JSON）

/// TVBox 搜索结果一条：片子 + 来自哪个站点（内部流转，界面不显示站名，
/// 选线面板例外）。
struct TVBoxVideo: Identifiable, Hashable {
    let site: TVBoxSite
    let video: LibreTVVideo
    var id: String { site.key + "|" + video.vodId }
}

enum TVBoxCMSClient {
    /// 单站搜索。type 1 复用现有 CMS 逻辑；type 0 走 XML 解析。
    static func search(site: TVBoxSite, keyword: String) async throws -> [TVBoxVideo] {
        switch site.type {
        case 1:
            let list = try await LibreTVSource.search(
                keyword: keyword, page: 1, source: site.cmsSource)
            return list.map { TVBoxVideo(site: site, video: $0) }
        case 0:
            let list = try await xmlSearch(site: site, keyword: keyword)
            return list.map { TVBoxVideo(site: site, video: $0) }
        default:
            return []
        }
    }

    /// 全部可搜索站点并行搜索（每站 8 秒封顶，失败的站跳过不拖垮整页）。
    static func searchAll(
        sites: [TVBoxSite], keyword: String
    ) async -> [TVBoxVideo] {
        let targets = sites.filter { $0.isSupportedCMS && $0.searchable }
        guard !targets.isEmpty else { return [] }
        return await withTaskGroup(of: [TVBoxVideo].self) { group in
            for site in targets {
                group.addTask {
                    await withTimeout(8) {
                        try await search(site: site, keyword: keyword)
                    } ?? []
                }
            }
            var all: [TVBoxVideo] = []
            for await batch in group { all.append(contentsOf: batch) }
            return all
        }
    }

    /// 单站详情（分集直链）。
    static func detail(site: TVBoxSite, vodId: String) async throws -> LibreTVDetail {
        switch site.type {
        case 1:
            return try await LibreTVSource.detail(vodId: vodId, source: site.cmsSource)
        case 0:
            return try await xmlDetail(site: site, vodId: vodId)
        default:
            throw LibreTVError.noEpisodes
        }
    }

    /// 选线面板用：全部 TVBox 站点按片名找同一集，逐条作为可选路线。
    /// 只进面板，不参与默认起播。标题精确匹配优先（TitleMatch），
    /// 集号按位置取；枪版不进。
    static func panelRoutes(
        sites: [TVBoxSite], title: String, year: String?, partIndex: Int,
        onFound: @escaping (RouteOption) -> Void
    ) async -> [RouteOption] {
        let targets = sites.filter { $0.isSupportedCMS && $0.searchable }
        guard !targets.isEmpty else { return [] }
        return await withTaskGroup(of: RouteOption?.self) { group in
            for site in targets {
                group.addTask {
                    guard let hit = await withTimeout(10, {
                        try await search(site: site, keyword: title)
                    }), let picked = TitleMatch.pick(
                        hit, name: { $0.video.name }, year: { $0.video.year },
                        title: title, videoYear: year,
                        remarks: { $0.video.remarks }),
                        !CamFilter.isCam(picked.video.name),
                        let detail = await withTimeout(10, {
                            try await detail(site: site, vodId: picked.video.vodId)
                        }), partIndex < detail.episodes.count
                    else { return nil }
                    let episode = detail.episodes[partIndex]
                    guard !CamFilter.isCam(episode.name) else { return nil }
                    let route = RouteOption(
                        sourceID: "tvbox-" + site.key,
                        routeName: site.name,
                        qualityLabel: "1080P",
                        url: episode.url)
                    onFound(route)
                    return route
                }
            }
            var routes: [RouteOption] = []
            for await route in group {
                if let route { routes.append(route) }
            }
            return routes
        }
    }

    // MARK: type 0 XML CMS

    private static func xmlURL(site: TVBoxSite, query: [String: String]) -> URL? {
        guard var components = URLComponents(string: site.api) else { return nil }
        var items = components.queryItems ?? []
        for (key, value) in query {
            items.append(URLQueryItem(name: key, value: value))
        }
        components.queryItems = items
        return components.url
    }

    private static func xmlSearch(site: TVBoxSite, keyword: String) async throws -> [LibreTVVideo] {
        guard let url = xmlURL(site: site, query: ["ac": "videolist", "wd": keyword, "pg": "1"])
        else { throw LibreTVError.invalidResponse }
        let text = try await TVBoxConfigLoader.fetchText(url.absoluteString)
        return XMLCMSParser.parseList(text, site: site)
    }

    private static func xmlDetail(site: TVBoxSite, vodId: String) async throws -> LibreTVDetail {
        guard let url = xmlURL(site: site, query: ["ac": "videolist", "ids": vodId])
        else { throw LibreTVError.invalidResponse }
        let text = try await TVBoxConfigLoader.fetchText(url.absoluteString)
        guard let detail = XMLCMSParser.parseDetail(text, site: site),
              !detail.episodes.isEmpty
        else { throw LibreTVError.noEpisodes }
        return detail
    }
}

/// type 0 XML CMS 响应解析：<rss><list><video><id/><name/><pic/>…
/// <dl><dd flag="...">集名$地址#集名$地址</dd></dl></video></list></rss>。
/// 分集串复用 LibreTVSource.extractEpisodes（同一格式）。
final class XMLCMSParser: NSObject, XMLParserDelegate {
    private var videos: [[String: String]] = []
    private var current: [String: String]?
    private var currentElement = ""
    private var buffer = ""
    private var ddFlag = ""

    static func parseList(_ xml: String, site: TVBoxSite) -> [LibreTVVideo] {
        parse(xml).compactMap { fields in
            guard let id = fields["id"], !id.isEmpty,
                  let name = fields["name"], !name.isEmpty
            else { return nil }
            return LibreTVVideo(
                vodId: id, name: name,
                pic: fields["pic"], year: fields["year"],
                area: fields["area"], typeName: fields["type"],
                remarks: fields["note"], source: site.cmsSource)
        }
    }

    static func parseDetail(_ xml: String, site: TVBoxSite) -> LibreTVDetail? {
        guard let fields = parse(xml).first else { return nil }
        let video = LibreTVVideo(
            vodId: fields["id"] ?? "", name: fields["name"] ?? "",
            pic: fields["pic"], year: fields["year"], area: fields["area"],
            typeName: fields["type"], remarks: fields["note"],
            source: site.cmsSource)
        var episodes: [LibreTVEpisode] = []
        // 多条线路 dd：优先含 m3u8 的那条（extractEpisodes 内部同规则）。
        let playURLs = fields
            .filter { $0.key.hasPrefix("dd:") }
            .sorted { $0.key < $1.key }
            .map(\.value)
        for playURL in playURLs {
            let found = LibreTVSource.extractEpisodes(from: playURL)
            if found.contains(where: { $0.url.contains(".m3u8") }) {
                episodes = found
                break
            }
            if episodes.isEmpty { episodes = found }
        }
        return LibreTVDetail(video: video, content: fields["des"], episodes: episodes)
    }

    private static func parse(_ xml: String) -> [[String: String]] {
        guard let data = xml.data(using: .utf8) else { return [] }
        let parser = XMLCMSParser()
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = parser
        _ = xmlParser.parse()
        return parser.videos
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String,
        namespaceURI: String?, qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        currentElement = elementName
        buffer = ""
        if elementName == "video" { current = [:] }
        if elementName == "dd" { ddFlag = attributeDict["flag"] ?? "" }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(
        _ parser: XMLParser, didEndElement elementName: String,
        namespaceURI: String?, qualifiedName qName: String?
    ) {
        let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if elementName == "video", let current {
            videos.append(current)
            self.current = nil
        } else if current != nil, !value.isEmpty {
            if elementName == "dd" {
                current?["dd:" + ddFlag] = value
            } else {
                current?[elementName] = value
            }
        }
        buffer = ""
    }
}

// MARK: - 直播列表（txt / m3u）

/// 直播频道一条。
struct LiveChannel: Identifiable, Hashable {
    let group: String
    let name: String
    let url: String
    var id: String { group + "|" + name + "|" + url }
}

enum LiveListParser {
    /// 拉一个直播源的频道表（txt 或 m3u，按内容识别）。
    static func load(source: TVBoxLiveSource) async throws -> [LiveChannel] {
        let text = try await TVBoxConfigLoader.fetchText(source.url)
        let channels = parse(text)
        AppLog.log("[tvbox] live source=\(source.name) channels=\(channels.count)")
        return channels
    }

    static func parse(_ text: String) -> [LiveChannel] {
        if text.contains("#EXTM3U") || text.contains("#EXTINF") {
            return parseM3U(text)
        }
        return parseTXT(text)
    }

    /// txt 格式：分组名,#genre# 换组；频道名,地址（地址可多条 # 分隔，取第一条）。
    static func parseTXT(_ text: String) -> [LiveChannel] {
        var channels: [LiveChannel] = []
        var group = "直播"
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.contains("#genre#") {
                group = line.components(separatedBy: ",").first?
                    .trimmingCharacters(in: .whitespaces) ?? group
                continue
            }
            let parts = line.components(separatedBy: ",")
            guard parts.count >= 2 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            let url = parts[1]
                .components(separatedBy: "#").first?
                .trimmingCharacters(in: .whitespaces) ?? ""
            guard !name.isEmpty, url.hasPrefix("http") else { continue }
            channels.append(LiveChannel(group: group, name: name, url: url))
        }
        return channels
    }

    /// m3u 格式：#EXTINF:-1 group-title="分组",频道名，下一行地址。
    static func parseM3U(_ text: String) -> [LiveChannel] {
        var channels: [LiveChannel] = []
        var pendingName: String?
        var pendingGroup = "直播"
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXTINF") {
                pendingName = line.components(separatedBy: ",").last?
                    .trimmingCharacters(in: .whitespaces)
                if let range = line.range(of: "group-title=\"") {
                    let rest = line[range.upperBound...]
                    if let end = rest.firstIndex(of: "\"") {
                        pendingGroup = String(rest[..<end])
                    }
                }
            } else if line.hasPrefix("http"), let name = pendingName, !name.isEmpty {
                channels.append(LiveChannel(group: pendingGroup, name: name, url: line))
                pendingName = nil
            }
        }
        return channels
    }
}
