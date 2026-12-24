import CryptoKit
import Foundation

/// 多多影视 ZJ4K 自建真 4K（v1.0.25）：dduotv01.top 的 zijianm3u8 线。
///
/// 实测（2026-12-11，报告 ~/workspace/zhuiju-sites/sweep-20261211/REPORT-4K2K.md
/// 第 1 节）：三部片全是真 4K HEVC——《空枪》3840×1610 24fps、
/// 《南京照相馆》3840×1610 60fps、《疾风劲草》第 1 集 3840×1616 25fps
///（码率按片走，疾风只有 1.45–2.53Mbps，偏薄）。
///
/// 链路（另实现一套，不是 CMS）：搜索/详情接口 + 签名 + protobuf
/// 编解码（手写）+ POST 解码拿 m3u8 + VLC 播 AES-128 HLS。
/// 签名已攻克，不用 WASM（旧注释说 Swift 里实现 WASM 运行时不可行——
/// 现在签名公式直接复现，WASM 不需要了）：
///   sign = SHA256("finger={finger}&id=com.web.player&nonce={32 个 0}
///          &sk={sk}&time={毫秒戳}&v=1")，大写 hex；
///   finger/sk 是当前 WASM 构建里写死的常量，签名只绑时间戳、不绑
///   token/源名（2026-12-11 纯 Node 重建请求实测：POST 回
///   code=1“解码成功”，m3u8 与 WASM 路径逐字节相同；同日 03:5x
///   本机又跑通一次，公式与常量仍有效）。
/// 请求是 212 字节 protobuf：字段 1=token（明文，含 zijian_ 前缀）、
/// 2=源名（zijianm3u8）、3=时间戳毫秒（varint）、4=32 个 ASCII 0、
/// 5=签名、6=com.web.player、7=1。回包也是 protobuf：
/// 字段 1=code（varint，1=成功）、2=msg、3=m3u8 URL。
/// m3u8 是标准 AES-128 HLS（KEY URI + IV 都在 playlist 里），
/// auth_key 按整点过期——必须播前现解、不能缓存。
///
/// 风险：finger/sk 是当前 WASM 构建的常量，站方重编 WASM 就可能换掉；
/// 解码失败/没这部片都回 nil，梯子自动往下一 rung 走，不黑屏、不报错卡死。
/// BB蓝光（BBA）仍是 1920×804 不是 4K，不接。
///
/// 2026-12-22 实测：web-sign 常量已被站方轮换，旧值搜索步直接回
/// 457 INCORRECT_PASSWORD（挡在解析步、与网络无关）；新值取自站方
/// 当前公开 JS bundle（/assets/index-DKA4rxwW.js 里赋给 web-sign
/// 请求头的变量），X-Client/finger/sk 三个常量未变。只换 web-sign
/// 后《空枪》搜索→详情→decode 全通，ffprobe 验真 4K
/// （HEVC 3840×1610 24fps）。
///
/// 流活验证（2026-12-22 validateStream）：解析成功不等于能播，
/// ZJ4K 返回前必须验流：拉清单
/// 头部（Range 限量）认 #EXTM3U/<MPD，再拉首分片（m3u8 首个分片、
/// 主清单先落到子清单；mpd 推导 init/首段，推导不出只认清单不误杀），
/// 死流回 nil 并记 ladderLog 原因，竞速落到能播线。只带 iPhone UA、
/// 不加 Referer，与播放口径一致；清单 Content-Type 不可信（实测
/// 活清单标 image/png、application/x-mpeg），只认 body。
enum DduoSource {
    static let base = "https://dduotv01.top"

    /// 两个头都写死在站方 JS bundle 里，是静态常量；
    /// 缺头时所有接口回 {"code":456,"msg":"INVALID_LOGIN_USER"}，
    /// web-sign 过期（站方轮换）回 457 INCORRECT_PASSWORD
    /// （2026-12-22 实测，换当前 bundle 的值后恢复）。
    private static let webSign = "ddtvf65f3a83d8d9ad6f"
    private static let xClient = "8f3d2a1c7b6e5d4c9a0b1f2e3d4c5b6a"

    /// 签名常量（WASM 里 baked 的）：finger 与 sk。
    private static let finger = "WF-2c064bc5b3400788f31b848849bc3a60f835423ba2dfe69d7ea93974c216e4f2"
    private static let sk = "WEB-50a8e9c84a1dc05669a692ded99a2dac46527229e607a7be15db88dbc59059d1"
    private static let nonce = "00000000000000000000000000000000"
    private static let clientID = "com.web.player"
    private static let sourceName = "zijianm3u8"

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        return URLSession(configuration: config)
    }()

    struct SearchHit {
        let id: String
        let name: String
        let year: String?
    }

    struct Episode {
        let name: String
        let token: String
    }

    /// 4K 解析入口：搜索 → 详情取 zijian 组 → 该集 token → POST 解码拿 m3u8。
    /// 25 秒封顶；超时/无结果/解码失败都回 nil（梯子继续往下走）。
    /// allowCam=false（默认）时片名带枪版标记的结果不取。
    static func resolve4K(
        title: String, year: String?, partIndex: Int, allowCam: Bool = false
    ) async -> String? {
        await withTimeout(25) {
            let hits = try await search(title: title)
            guard let hit = TitleMatch.pick(
                hits, name: \.name, year: \.year, title: title, videoYear: year,
                allowCam: allowCam)
            else { throw QualityError.notFound }
            let (froms, urls) = try await detail(vodId: hit.id)
            guard let zi = froms.firstIndex(of: sourceName), zi < urls.count else {
                throw QualityError.notFound
            }
            let episodes = parseEpisodes(urls[zi])
            guard let ep = episode(episodes, partIndex: partIndex) else {
                throw QualityError.notFound
            }
            // decode 间歇性回“解码失败”（2026-12-18 实测 7 次里 1 次），
            // 重试一次，成功率明显好于直接落下一 rung。
            let playURL: String
            do {
                playURL = try await decode(token: ep.token)
            } catch {
                ladderLog("zj4k decode retry")
                try? await Task.sleep(nanoseconds: 500_000_000)
                playURL = try await decode(token: ep.token)
            }
            // 解码成功还要验流活（清单+首分片可拉）才返回，
            // 死流回 nil 落下一 rung，不占竞速名额。
            guard await validateStream(playURL, label: "zj4k") else {
                throw QualityError.notFound
            }
            return playURL
        }
    }

    /// 集号取集：单集（电影）取唯一那集；多集按位置取，越界取最后一集。
    /// 电影的两集是普通话版/粤语版，partIndex 0 取普通话版。
    private static func episode(_ episodes: [Episode], partIndex: Int) -> Episode? {
        guard !episodes.isEmpty else { return nil }
        if episodes.count == 1 { return episodes[0] }
        return episodes[min(partIndex, episodes.count - 1)]
    }

    /// GET /api.php/web/search/index?wd=&page=&limit= → {code:200, data:[...]}。
    /// 注意搜索结果在 data 数组里（不是 list）；vod_id 可能是数字。
    private static func search(title: String) async throws -> [SearchHit] {
        guard var components = URLComponents(string: base + "/api.php/web/search/index") else {
            throw QualityError.invalidResponse
        }
        components.queryItems = [
            URLQueryItem(name: "wd", value: title),
            URLQueryItem(name: "page", value: ""),
            URLQueryItem(name: "limit", value: ""),
        ]
        guard let url = components.url else { throw QualityError.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue(webSign, forHTTPHeaderField: "web-sign")
        request.setValue(xClient, forHTTPHeaderField: "X-Client")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            (top["code"] as? Int) == 200,
            let items = top["data"] as? [[String: Any]]
        else { throw QualityError.invalidResponse }
        return items.compactMap { item in
            guard let id = qualityStringValue(item["vod_id"]),
                let name = item["vod_name"] as? String, !name.isEmpty
            else { return nil }
            return SearchHit(id: id, name: name, year: qualityStringValue(item["vod_year"]))
        }
    }

    /// GET /api.php/web/vod/get_detail?vod_id= → {code:200,
    /// data:[{vod_play_from, vod_play_url}]}。返回两组平行数组：
    /// from（PAN1/zijianm3u8/NBY/qsvip/BBA 等）与 play_url 分组。
    private static func detail(vodId: String) async throws -> ([String], [String]) {
        guard var components = URLComponents(string: base + "/api.php/web/vod/get_detail") else {
            throw QualityError.invalidResponse
        }
        components.queryItems = [URLQueryItem(name: "vod_id", value: vodId)]
        guard let url = components.url else { throw QualityError.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue(webSign, forHTTPHeaderField: "web-sign")
        request.setValue(xClient, forHTTPHeaderField: "X-Client")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            (top["code"] as? Int) == 200,
            let items = top["data"] as? [[String: Any]],
            let first = items.first,
            let from = first["vod_play_from"] as? String,
            let playURL = first["vod_play_url"] as? String
        else { throw QualityError.invalidResponse }
        return (
            from.components(separatedBy: "$$$"),
            playURL.components(separatedBy: "$$$")
        )
    }

    /// zijian 组分集：每集是 `第N集$zijian_<token>`（电影是
    /// `普通话版$zijian_<token>#粤语版$zijian_<token>`）。
    private static func parseEpisodes(_ group: String) -> [Episode] {
        group.components(separatedBy: "#").compactMap { part in
            let pieces = part.split(separator: "$", maxSplits: 1, omittingEmptySubsequences: false)
            guard pieces.count == 2 else { return nil }
            let token = String(pieces[1])
            guard token.hasPrefix("zijian_") else { return nil }
            return Episode(name: String(pieces[0]), token: token)
        }
    }

    /// POST /api.php/web/decode/url（application/x-protobuf）→
    /// protobuf {code:1, msg:"解码成功", data: m3u8 URL}。
    private static func decode(token: String) async throws -> String {
        let timeMs = Int(Date().timeIntervalSince1970 * 1000)
        let body = buildDecodeRequest(token: token, timeMs: timeMs)
        guard let url = URL(string: base + "/api.php/web/decode/url") else {
            throw QualityError.invalidResponse
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
        request.setValue(webSign, forHTTPHeaderField: "web-sign")
        request.setValue(xClient, forHTTPHeaderField: "X-Client")
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            let playURL = parseDecodeResponse(data), playURL.hasPrefix("http")
        else { throw QualityError.invalidResponse }
        return playURL
    }

    /// 签名：SHA256("finger={finger}&id=com.web.player&nonce={32 个 0}
    /// &sk={sk}&time={毫秒戳}&v=1")，大写 hex。只绑时间戳，不绑 token/源名。
    private static func sign(timeMs: Int) -> String {
        let plain = "finger=\(finger)&id=\(clientID)&nonce=\(nonce)&sk=\(sk)&time=\(timeMs)&v=1"
        return SHA256.hash(data: Data(plain.utf8)).map { String(format: "%02X", $0) }.joined()
    }

    // MARK: - 流活验证

    /// 探活 UA 与橘子探活同口径；不加 Referer。
    private static let probeUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    private struct HeadFetch {
        let status: Int
        let contentType: String
        let data: Data
        let finalURL: URL
    }

    private enum HeadResult {
        case ok(HeadFetch)
        case fail(String)
    }

    /// 返回前验流活：12 秒封顶，死流记 ladderLog 原因回 false，
    /// 调用方回 nil 让竞速落到能播线。活流只多两次限量请求
    /// （清单头部 + 首分片头 1KB），不下整段。
    private static func validateStream(_ urlString: String, label: String) async -> Bool {
        let started = Date()
        let alive = await withTimeout(12) { await streamAlive(urlString, label: label) }
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        if alive == true {
            ladderLog("\(label) stream alive host=\(ladderHost(urlString)) \(ms)ms")
            return true
        }
        if alive == nil {
            ladderLog(
                "\(label) stream dead reason=validate-timeout host=\(ladderHost(urlString)) \(ms)ms")
        }
        return false
    }

    private static func streamAlive(_ urlString: String, label: String) async -> Bool {
        guard let url = probeURL(urlString) else {
            ladderLog("\(label) stream dead reason=bad-url host=\(ladderHost(urlString))")
            return false
        }
        switch await fetchHead(url, rangeEnd: 65_535, cap: 65_536) {
        case .fail(let reason):
            ladderLog("\(label) stream dead reason=manifest-\(reason) host=\(ladderHost(urlString))")
            return false
        case .ok(let head):
            guard (200..<300).contains(head.status) else {
                ladderLog(
                    "\(label) stream dead reason=manifest-http-\(head.status) host=\(ladderHost(urlString))")
                return false
            }
            var text = String(data: head.data, encoding: .utf8) ?? ""
            if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("#EXTM3U") || text.contains("#EXTINF") {
                return await hlsAlive(
                    playlist: text, baseURL: head.finalURL, label: label, depth: 0)
            }
            if text.prefix(1024).contains("<MPD") {
                return await mpdAlive(mpd: text, baseURL: head.finalURL, label: label)
            }
            // 不是清单但是直链媒体（MP4/TS 头）也算活，不误杀。
            if looksLikeDirectMedia(head.data) { return true }
            ladderLog(
                "\(label) stream dead reason=manifest-not-playlist ct=\(head.contentType) host=\(ladderHost(urlString))")
            return false
        }
    }

    /// HLS 验活：主清单先落到第一个子清单，再拉首分片头 1KB。
    /// 清单能拉不算活（2026-12-22 实测清单活、分片死），
    /// 必须分片也回 2xx 非空非错误页。
    private static func hlsAlive(
        playlist: String, baseURL: URL, label: String, depth: Int
    ) async -> Bool {
        let lines = playlist.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let firstURI = lines.first { !$0.isEmpty && !$0.hasPrefix("#") }
        if playlist.contains("#EXT-X-STREAM-INF"), depth == 0 {
            guard let firstURI, let variantURL = resolveURL(firstURI, base: baseURL) else {
                ladderLog("\(label) stream dead reason=master-no-variant host=\(baseURL.host ?? "?")")
                return false
            }
            switch await fetchHead(variantURL, rangeEnd: 65_535, cap: 65_536) {
            case .fail(let reason):
                ladderLog("\(label) stream dead reason=variant-\(reason) host=\(variantURL.host ?? "?")")
                return false
            case .ok(let head):
                guard (200..<300).contains(head.status),
                    let text = String(data: head.data, encoding: .utf8),
                    text.contains("#EXTM3U") || text.contains("#EXTINF")
                else {
                    ladderLog(
                        "\(label) stream dead reason=variant-http-\(head.status) host=\(variantURL.host ?? "?")")
                    return false
                }
                return await hlsAlive(
                    playlist: text, baseURL: head.finalURL, label: label, depth: depth + 1)
            }
        }
        // 首分片；没有分片行时退到 EXT-X-MAP 的 init 段。
        let segmentURI = firstURI
            ?? firstMatch(pattern: #"#EXT-X-MAP:[^\n]*URI="([^"]+)""#, in: playlist)
        guard let segmentURI, let segmentURL = resolveURL(segmentURI, base: baseURL) else {
            ladderLog("\(label) stream dead reason=empty-playlist host=\(baseURL.host ?? "?")")
            return false
        }
        return await probeSegment(segmentURL, label: label)
    }

    /// DASH 验活：推导 init/首段并探活；推导不出（$Time$ 模板、
    /// 清单头部截断等）只认清单本身，不误杀活流。
    private static func mpdAlive(mpd: String, baseURL: URL, label: String) async -> Bool {
        guard let segmentURL = mpdFirstSegmentURL(mpd: mpd, baseURL: baseURL) else {
            ladderLog("\(label) mpd segment underivable, manifest only host=\(baseURL.host ?? "?")")
            return true
        }
        return await probeSegment(segmentURL, label: label)
    }

    /// mpd 首段 URL：SegmentURL 直给优先；否则 SegmentTemplate 的
    /// initialization（无则 media）代入首个 Representation 的
    /// id/bandwidth 与 startNumber。还有未代入的 $…$ 回 nil。
    private static func mpdFirstSegmentURL(mpd: String, baseURL: URL) -> URL? {
        var base = baseURL
        if let baseText = firstMatch(pattern: #"<BaseURL>([^<]+)</BaseURL>"#, in: mpd)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            let resolved = resolveURL(xmlUnescape(baseText), base: baseURL)
        {
            base = resolved
        }
        if let media = firstMatch(pattern: #"<SegmentURL[^>]*\bmedia="([^"]+)""#, in: mpd) {
            return resolveURL(xmlUnescape(media), base: base)
        }
        guard let templateAttrs = firstMatch(pattern: #"<SegmentTemplate([^>]*)>"#, in: mpd),
            let template = xmlAttr("initialization", in: templateAttrs)
                ?? xmlAttr("media", in: templateAttrs)
        else { return nil }
        var segment = xmlUnescape(template)
        let representationAttrs = firstMatch(pattern: #"<Representation([^>]*)>"#, in: mpd) ?? ""
        if let id = xmlAttr("id", in: representationAttrs) {
            segment = segment.replacingOccurrences(of: "$RepresentationID$", with: id)
        }
        if let bandwidth = xmlAttr("bandwidth", in: representationAttrs) {
            segment = segment.replacingOccurrences(of: "$Bandwidth$", with: bandwidth)
        }
        let startNumber = Int(xmlAttr("startNumber", in: templateAttrs) ?? "") ?? 1
        // $Number%05d$ 式带格式代入，再代普通 $Number$。
        if let format = firstMatch(pattern: #"\$Number%0(\d+)d\$"#, in: segment),
            let width = Int(format)
        {
            let padded = String(format: "%0\(width)d", startNumber)
            segment = segment.replacingOccurrences(
                of: "$Number%0\(format)d$", with: padded)
        }
        segment = segment.replacingOccurrences(of: "$Number$", with: String(startNumber))
        segment = segment.replacingOccurrences(of: "$$", with: "$")
        guard !segment.contains("$") else { return nil }
        return resolveURL(segment, base: base)
    }

    private static func xmlAttr(_ name: String, in attrs: String) -> String? {
        firstMatch(pattern: "\\b\(name)=\"([^\"]*)\"", in: attrs)
    }

    private static func xmlUnescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }

    /// 首分片探活：Range 只取头 1KB（无 Range 拉整段会被大分片/
    /// 截断误判，2026-12-22 ZJ4K 首分片 5.5MB 实测）。2xx + 非空 +
    /// 不是 HTML/纯文本错误页才算活；AES 加密分片是任意字节，
    /// 不能按 TS 同步字节判。
    private static func probeSegment(_ url: URL, label: String) async -> Bool {
        switch await fetchHead(url, rangeEnd: 1023, cap: 1024) {
        case .fail(let reason):
            ladderLog("\(label) stream dead reason=segment-\(reason) host=\(url.host ?? "?")")
            return false
        case .ok(let head):
            guard (200..<300).contains(head.status) else {
                ladderLog(
                    "\(label) stream dead reason=segment-http-\(head.status) host=\(url.host ?? "?")")
                return false
            }
            guard !head.data.isEmpty else {
                ladderLog("\(label) stream dead reason=segment-empty host=\(url.host ?? "?")")
                return false
            }
            guard !isErrorBody(head.data, contentType: head.contentType) else {
                ladderLog(
                    "\(label) stream dead reason=segment-error-body ct=\(head.contentType) host=\(url.host ?? "?")")
                return false
            }
            return true
        }
    }

    /// 错误页识别：HTML 一律死；text/plain 且全是可打印 ASCII
    /// （如 "Payment required"）死。分片标成 text/plain 但 body
    /// 是二进制的不误杀。
    private static func isErrorBody(_ data: Data, contentType: String) -> Bool {
        let type = contentType.lowercased()
        if type.contains("text/html") { return true }
        let head = String(data: data.prefix(64), encoding: .utf8)?.lowercased() ?? ""
        if head.hasPrefix("<!doctype") || head.hasPrefix("<html") { return true }
        if type.contains("text/plain"),
            data.allSatisfy({ $0 == 0x09 || $0 == 0x0A || $0 == 0x0D || ($0 >= 0x20 && $0 <= 0x7E) })
        {
            return true
        }
        return false
    }

    private static func looksLikeDirectMedia(_ data: Data) -> Bool {
        if data.first == 0x47 { return true }  // MPEG-TS
        if data.count >= 8, data[4...7].elementsEqual(Data("ftyp".utf8)) { return true }
        if data.starts(with: Data("ID3".utf8)) { return true }
        return false
    }

    /// 限量 GET 头部：Range + 读满 cap 就停（服务端不理 Range 时
    /// 也不会把整份清单/整段下下来）。已读到数据后中途截断不判死，
    /// 头部够判断了；一字节没读到就失败才算 fail。单请求 5 秒。
    private static func fetchHead(_ url: URL, rangeEnd: Int, cap: Int) async -> HeadResult {
        var request = URLRequest(
            url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.setValue("bytes=0-\(rangeEnd)", forHTTPHeaderField: "Range")
        request.setValue(probeUserAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { return .fail("no-http") }
            var data = Data()
            data.reserveCapacity(min(cap, 65_536))
            do {
                for try await byte in bytes {
                    data.append(byte)
                    if data.count >= cap { break }
                }
            } catch {
                if data.isEmpty { return .fail(errorReason(error)) }
            }
            return .ok(
                HeadFetch(
                    status: http.statusCode,
                    contentType: http.value(forHTTPHeaderField: "Content-Type") ?? "",
                    data: data,
                    finalURL: http.url ?? url))
        } catch {
            return .fail(errorReason(error))
        }
    }

    private static func errorReason(_ error: Error) -> String {
        if error is CancellationError { return "cancelled" }
        if let urlError = error as? URLError {
            return urlError.code == .timedOut ? "timeout" : "urlerror-\(urlError.code.rawValue)"
        }
        return "error"
    }

    private static func probeURL(_ urlString: String) -> URL? {
        if let url = URL(string: urlString), url.scheme != nil, url.host != nil {
            return url
        }
        guard
            let encoded = urlString.addingPercentEncoding(
                withAllowedCharacters: .urlQueryAllowed)
        else { return nil }
        return URL(string: encoded)
    }

    private static func resolveURL(_ string: String, base: URL) -> URL? {
        if let url = URL(string: string, relativeTo: base)?.absoluteURL,
            url.scheme != nil, url.host != nil
        {
            return url
        }
        guard
            let encoded = string.addingPercentEncoding(
                withAllowedCharacters: .urlQueryAllowed)
        else { return nil }
        return URL(string: encoded, relativeTo: base)?.absoluteURL
    }

    // MARK: - protobuf（手写，请求 212 字节；只用到 varint 与 length-delimited）

    private static func varint(_ value: UInt64) -> Data {
        var v = value
        var out = Data()
        repeat {
            var b = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { b |= 0x80 }
            out.append(b)
        } while v != 0
        return out
    }

    private static func lengthField(_ number: Int, _ string: String) -> Data {
        var out = Data()
        out.append(UInt8((number << 3) | 2))
        let bytes = Data(string.utf8)
        out.append(varint(UInt64(bytes.count)))
        out.append(bytes)
        return out
    }

    private static func varintField(_ number: Int, _ value: UInt64) -> Data {
        var out = Data()
        out.append(UInt8((number << 3) | 0))
        out.append(varint(value))
        return out
    }

    /// 请求：字段 1=token、2=源名、3=时间戳毫秒、4=32 个 0、5=签名、
    /// 6=com.web.player、7=1。
    private static func buildDecodeRequest(token: String, timeMs: Int) -> Data {
        var out = Data()
        out.append(lengthField(1, token))
        out.append(lengthField(2, sourceName))
        out.append(varintField(3, UInt64(timeMs)))
        out.append(lengthField(4, nonce))
        out.append(lengthField(5, sign(timeMs: timeMs)))
        out.append(lengthField(6, clientID))
        out.append(varintField(7, 1))
        return out
    }

    /// 回包：字段 1=code（varint，1=成功）、2=msg、3=m3u8 URL。
    private static func parseDecodeResponse(_ data: Data) -> String? {
        var code: UInt64?
        var playURL: String?
        var index = data.startIndex
        func readVarint() -> UInt64? {
            var value: UInt64 = 0
            var shift: UInt64 = 0
            while index < data.endIndex {
                let byte = data[index]
                index = data.index(after: index)
                value |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return value }
                shift += 7
                if shift >= 64 { return nil }
            }
            return nil
        }
        while index < data.endIndex {
            guard let key = readVarint() else { return nil }
            let number = Int(key >> 3)
            let wire = key & 7
            switch wire {
            case 0:
                guard let value = readVarint() else { return nil }
                if number == 1 { code = value }
            case 2:
                guard let length = readVarint(),
                    length <= UInt64(data.endIndex - index)
                else { return nil }
                let end = data.index(index, offsetBy: Int(length))
                if number == 3 {
                    playURL = String(data: data[index..<end], encoding: .utf8)
                }
                index = end
            default:
                return nil
            }
        }
        guard code == 1, let url = playURL, !url.isEmpty else { return nil }
        return url
    }
}
