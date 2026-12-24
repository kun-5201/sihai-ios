import AVFoundation
import SwiftUI
import UIKit

// MARK: - 统一播放引擎接口（deadman2 播放层）
//
// 具体引擎由主任务按选型接入（VLC / KSPlayer / mpv 等），界面与
// PlaybackSession 只依赖这个协议，不直接碰任何引擎类型。
// 混合实现 HybridPlayerEngine：AVPlayer 优先（CMS HLS），
// MPVKit 兜底（hev1 4K/伪装分片/DASH/带 Cookie 清单）。
// 播失败只报错，由用户在选线面板手动换线——不自动换线、不自动升档。
//
// 接入新引擎时：实现本协议 + 在 PlayerEngineFactory.make() 换掉
// 返回的实例即可，界面/选线/历史代码不用改。

/// 播放状态（界面据此显示转圈/播放键/报错）。
enum PlayerEngineState: Equatable {
    case idle
    case loading
    case playing
    case paused
    case failed(String)
    case ended
}

@MainActor
protocol PlayerEngine: AnyObject {
    /// 当前状态。
    var state: PlayerEngineState { get }
    var isPlaying: Bool { get }
    /// 当前进度（秒）。直播为 0。
    var currentTime: Double { get }
    /// 总时长（秒）。未知/直播为 0。
    var duration: Double { get }
    /// 当前倍速。
    var rate: Float { get }

    /// 状态/进度变化回调（主线程）。界面刷新靠它，不轮询。
    var onStateChange: (() -> Void)? { get set }
    /// 播放失败回调（主线程），参数是可直接显示的错误文案。
    /// 只报错，不自动换线——换线由用户在选线面板手动选。
    var onFailure: ((String) -> Void)? { get set }
    /// 播完回调（主线程）。
    var onEnded: (() -> Void)? { get set }

    /// 加载并起播一条地址。headers 是直链需要的请求头
    /// （Referer/User-Agent 等，解析层给的原样带上）。
    /// startTime > 0 时从该位置起播（历史续播/手动换线保进度）。
    func load(url: URL, headers: [String: String], startTime: Double)
    func play()
    func pause()
    /// 跳到指定秒数。
    func seek(to seconds: Double)
    /// 设置倍速（0.5–3.0，引擎自行钳制到支持范围）。
    func setRate(_ rate: Float)
    /// 停止并释放当前媒体（离开详情页/切集前调）。
    func stop()

    /// 引擎自己的渲染视图（每次调用返回新视图，可同时挂内嵌与全屏两处）。
    func makeSurfaceView() -> UIView
}

/// 引擎工厂：主任务选型后只改这里。
enum PlayerEngineFactory {
    @MainActor
    static func make() -> PlayerEngine {
        HybridPlayerEngine()
    }
}

// MARK: - AVPlayer 实现

@MainActor
final class AVPlayerEngine: NSObject, PlayerEngine {
    private(set) var state: PlayerEngineState = .idle {
        didSet { onStateChange?() }
    }
    private(set) var currentTime: Double = 0 {
        didSet { onStateChange?() }
    }
    private(set) var duration: Double = 0
    private(set) var rate: Float = 1.0

    var onStateChange: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var onEnded: (() -> Void)?

    var isPlaying: Bool { state == .playing }

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var pendingStartTime: Double = 0
    private var wantPlay = false

    override init() {
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: interval, queue: .main
        ) { [weak self] time in
            guard let self else { return }
            MainActor.assumeIsolated {
                self.currentTime = time.seconds.isFinite ? time.seconds : 0
                if let item = self.player.currentItem {
                    let total = item.duration.seconds
                    self.duration = total.isFinite ? total : 0
                }
            }
        }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
    }

    func load(url: URL, headers: [String: String], startTime: Double) {
        state = .loading
        currentTime = 0
        duration = 0
        pendingStartTime = max(0, startTime)
        wantPlay = true

        var options: [String: Any] = [:]
        if !headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)

        statusObservation?.invalidate()
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard let self else { return }
            MainActor.assumeIsolated {
                switch item.status {
                case .readyToPlay:
                    if self.pendingStartTime > 1 {
                        let target = CMTime(
                            seconds: self.pendingStartTime, preferredTimescale: 600)
                        self.pendingStartTime = 0
                        self.player.seek(to: target) { _ in
                            MainActor.assumeIsolated {
                                if self.wantPlay { self.player.play() }
                            }
                        }
                    } else if self.wantPlay {
                        self.player.play()
                    }
                    if self.wantPlay { self.state = .playing }
                case .failed:
                    let message = item.error?.localizedDescription ?? "播放失败"
                    self.state = .failed(message)
                    AppLog.log("[player] avplayer failed host=\(url.host ?? "?") error=\(message)")
                    self.onFailure?(message)
                default:
                    break
                }
            }
        }

        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            MainActor.assumeIsolated {
                self.state = .ended
                self.onEnded?()
            }
        }
        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { [weak self] note in
            guard let self else { return }
            let message = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey]
                as? Error)?.localizedDescription ?? "播放中断"
            MainActor.assumeIsolated {
                self.state = .failed(message)
                self.onFailure?(message)
            }
        }

        player.replaceCurrentItem(with: item)
        if rate != 1.0 { player.rate = rate }
        AppLog.log("[player] load host=\(url.host ?? "?") start=\(Int(startTime))")
    }

    func play() {
        wantPlay = true
        player.play()
        if state != .loading { state = .playing }
    }

    func pause() {
        wantPlay = false
        player.pause()
        if state == .playing { state = .paused }
    }

    func seek(to seconds: Double) {
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = max(0, seconds)
    }

    func setRate(_ newRate: Float) {
        rate = min(max(newRate, 0.5), 3.0)
        if isPlaying || wantPlay { player.rate = rate }
        onStateChange?()
    }

    func stop() {
        wantPlay = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        statusObservation?.invalidate()
        statusObservation = nil
        state = .idle
        currentTime = 0
        duration = 0
    }

    func makeSurfaceView() -> UIView {
        let view = AVPlayerSurfaceView()
        view.playerLayer.player = player
        return view
    }
}

/// AVPlayer 渲染视图：layer 随 bounds 走，画面等比填满（黑边由引擎处理）。
final class AVPlayerSurfaceView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        playerLayer.videoGravity = .resizeAspect
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// 把引擎渲染视图挂进 SwiftUI。
struct PlayerSurfaceView: UIViewRepresentable {
    let engine: PlayerEngine

    func makeUIView(context: Context) -> UIView {
        MainActor.assumeIsolated { engine.makeSurfaceView() }
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

// MARK: - MPVKit 引擎（libmpv，LGPL 产品）
//
// hev1 4K / .png 伪装分片 / DASH / 带 Cookie 清单走这里：ffmpeg
// 自行 demux 不看 hev1 tag，参数集重组 hvcc 后喂 VideoToolbox
// 硬解（hwdec=videotoolbox-copy，零拷贝 interop 对 10-bit 会黑屏，
// 见 PLAYER_SELECTION.md）；渲染 vo=gpu-next + MoltenVK，wid 绑
// CAMetalLayer（MPVKit Demo 同款）。headers 经 http-header-fields
// 在 ffmpeg 层全程带（含 HLS 分片）。

import Libmpv
import QuartzCore

/// MoltenVK 会把 drawableSize 设成 1x1 强制完成呈现，导致闪烁/
/// 卡在 1x1；忽略过小尺寸（MPVKit Demo 的 MetalLayer 同款处理）。
final class MPVMetalLayer: CAMetalLayer {
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
                super.drawableSize = newValue
            }
        }
    }
}

/// mpv 渲染视图：metalLayer 是引擎共用的一层，哪个视图最新
/// 上窗/布局就把层挂到哪个视图（内嵌与全屏切换靠这个搬层）。
final class MPVSurfaceView: UIView {
    weak var engine: MPVEngine?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { engine?.attachSurface(to: self) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if window != nil { engine?.attachSurface(to: self) }
        engine?.layoutSurface(in: self)
    }
}

@MainActor
final class MPVEngine: NSObject, PlayerEngine {
    private(set) var state: PlayerEngineState = .idle {
        didSet { onStateChange?() }
    }
    private(set) var currentTime: Double = 0 {
        didSet { onStateChange?() }
    }
    private(set) var duration: Double = 0
    private(set) var rate: Float = 1.0

    var onStateChange: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var onEnded: (() -> Void)?

    var isPlaying: Bool { state == .playing }

    private var mpv: OpaquePointer?
    private let metalLayer = MPVMetalLayer()
    private weak var surfaceView: MPVSurfaceView?
    private let eventQueue = DispatchQueue(label: "sihai.mpv.events", qos: .userInitiated)
    private var pendingStartTime: Double = 0
    private var wantPlay = false
    private var loadGeneration = 0

    override init() {
        super.init()
        metalLayer.contentsScale = UIScreen.main.nativeScale
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = UIColor.black.cgColor
        NotificationCenter.default.addObserver(
            self, selector: #selector(enterBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(enterForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let mpv {
            mpv_set_wakeup_callback(mpv, nil, nil)
            mpv_terminate_destroy(mpv)
        }
    }

    // 进后台关视频轨防回前台黑屏，音频继续（后台模式 audio）。
    @objc private func enterBackground() {
        if let mpv { mpv_set_option_string(mpv, "vid", "no") }
    }

    @objc private func enterForeground() {
        if let mpv { mpv_set_option_string(mpv, "vid", "auto") }
    }

    func attachSurface(to view: MPVSurfaceView) {
        guard surfaceView !== view else { return }
        surfaceView = view
        metalLayer.removeFromSuperlayer()
        view.layer.addSublayer(metalLayer)
        layoutSurface(in: view)
    }

    func layoutSurface(in view: MPVSurfaceView) {
        guard surfaceView === view else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = view.bounds
        CATransaction.commit()
    }

    private func ensureMPV() -> OpaquePointer? {
        if let mpv { return mpv }
        guard let handle = mpv_create() else {
            AppLog.log("[player] mpv_create failed")
            return nil
        }
        mpv = handle
        mpv_request_log_messages(handle, "warn")
        var layer = metalLayer
        mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &layer)
        mpv_set_option_string(handle, "vo", "gpu-next")
        mpv_set_option_string(handle, "gpu-api", "vulkan")
        mpv_set_option_string(handle, "gpu-context", "moltenvk")
        mpv_set_option_string(handle, "hwdec", "videotoolbox-copy")
        mpv_set_option_string(handle, "video-rotate", "no")
        mpv_set_option_string(handle, "keep-open", "no")
        mpv_set_option_string(handle, "cache", "yes")
        mpv_set_option_string(handle, "demuxer-max-bytes", "150MiB")
        mpv_set_option_string(handle, "subs-match-os-language", "yes")
        mpv_set_option_string(handle, "subs-fallback", "yes")
        let status = mpv_initialize(handle)
        if status < 0 {
            AppLog.log("[player] mpv_initialize failed status=\(status)")
            mpv_terminate_destroy(handle)
            mpv = nil
            return nil
        }
        mpv_observe_property(handle, 0, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 0, "duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 0, "pause", MPV_FORMAT_FLAG)
        mpv_observe_property(handle, 0, "paused-for-cache", MPV_FORMAT_FLAG)
        mpv_set_wakeup_callback(handle, { ctx in
            guard let ctx else { return }
            let engine = Unmanaged<MPVEngine>.fromOpaque(ctx).takeUnretainedValue()
            engine.readEvents()
        }, Unmanaged.passUnretained(self).toOpaque())
        AppLog.log("[player] mpv initialized hwdec=videotoolbox-copy vo=gpu-next")
        return handle
    }

    func load(url: URL, headers: [String: String], startTime: Double) {
        loadGeneration += 1
        state = .loading
        currentTime = 0
        duration = 0
        pendingStartTime = max(0, startTime)
        wantPlay = true
        guard let handle = ensureMPV() else {
            let message = "mpv 引擎初始化失败"
            state = .failed(message)
            onFailure?(message)
            return
        }
        applyHeaders(headers, to: handle)
        setFlag("pause", false, on: handle)
        if rate != 1.0 { setDouble("speed", Double(rate), on: handle) }
        command("loadfile", args: [url.absoluteString, "replace"], on: handle)
        AppLog.log("[player] mpv load host=\(url.host ?? "?") start=\(Int(startTime)) headers=\(headers.keys.sorted().joined(separator: ","))")
    }

    /// UA/Referer 走 mpv 专用选项，其余（含 Cookie）进
    /// http-header-fields 节点数组，避免逗号转义问题；每次
    /// load 全量重置，上一条线的头不串到下一条。
    private func applyHeaders(_ headers: [String: String], to handle: OpaquePointer) {
        var rest: [String] = []
        var userAgent = ""
        var referrer = ""
        for (key, value) in headers {
            switch key.lowercased() {
            case "user-agent": userAgent = value
            case "referer", "referrer": referrer = value
            default: rest.append("\(key): \(value)")
            }
        }
        mpv_set_property_string(handle, "user-agent", userAgent)
        mpv_set_property_string(handle, "referrer", referrer)
        setStringList("http-header-fields", rest, on: handle)
    }

    private func setStringList(_ name: String, _ values: [String], on handle: OpaquePointer) {
        let nodes = UnsafeMutablePointer<mpv_node>.allocate(capacity: max(values.count, 1))
        defer { nodes.deallocate() }
        for (index, value) in values.enumerated() {
            nodes[index].format = MPV_FORMAT_STRING
            nodes[index].u.string = strdup(value)
        }
        defer {
            for index in values.indices { free(nodes[index].u.string) }
        }
        var list = mpv_node_list()
        list.num = Int32(values.count)
        list.values = nodes
        list.keys = nil
        var node = mpv_node()
        node.format = MPV_FORMAT_NODE_ARRAY
        withUnsafeMutablePointer(to: &list) { listPtr in
            node.u.list = listPtr
            _ = mpv_set_property(handle, name, MPV_FORMAT_NODE, &node)
        }
    }

    func play() {
        wantPlay = true
        if let mpv { setFlag("pause", false, on: mpv) }
        if state != .loading { state = .playing }
    }

    func pause() {
        wantPlay = false
        if let mpv { setFlag("pause", true, on: mpv) }
        if state == .playing { state = .paused }
    }

    func seek(to seconds: Double) {
        currentTime = max(0, seconds)
        if let mpv {
            command("seek", args: [String(max(0, seconds)), "absolute"], on: mpv)
        }
    }

    func setRate(_ newRate: Float) {
        rate = min(max(newRate, 0.5), 3.0)
        if let mpv { setDouble("speed", Double(rate), on: mpv) }
        onStateChange?()
    }

    func stop() {
        loadGeneration += 1
        wantPlay = false
        if let mpv { command("stop", args: [], on: mpv) }
        state = .idle
        currentTime = 0
        duration = 0
    }

    func makeSurfaceView() -> UIView {
        let view = MPVSurfaceView()
        view.engine = self
        return view
    }

    private func setFlag(_ name: String, _ flag: Bool, on handle: OpaquePointer) {
        var data: Int32 = flag ? 1 : 0
        mpv_set_property(handle, name, MPV_FORMAT_FLAG, &data)
    }

    private func setDouble(_ name: String, _ value: Double, on handle: OpaquePointer) {
        var data = value
        mpv_set_property(handle, name, MPV_FORMAT_DOUBLE, &data)
    }

    private func command(_ name: String, args: [String], on handle: OpaquePointer) {
        var cargs: [UnsafePointer<CChar>?] = ([name] + args).map {
            UnsafePointer<CChar>(strdup($0))
        }
        cargs.append(nil)
        defer {
            for ptr in cargs where ptr != nil {
                free(UnsafeMutablePointer(mutating: ptr!))
            }
        }
        let status = mpv_command(handle, &cargs)
        if status < 0 {
            AppLog.log("[player] mpv command \(name) failed status=\(status)")
        }
    }

    private nonisolated func readEvents() {
        eventQueue.async { [weak self] in
            guard let self else { return }
            Task { @MainActor in self.drainEvents() }
        }
    }

    private func drainEvents() {
        guard let handle = mpv else { return }
        while true {
            guard let event = mpv_wait_event(handle, 0) else { break }
            let eventID = event.pointee.event_id
            if eventID == MPV_EVENT_NONE { break }
            switch eventID {
            case MPV_EVENT_PROPERTY_CHANGE:
                handlePropertyChange(event.pointee.data)
            case MPV_EVENT_FILE_LOADED:
                if pendingStartTime > 1 {
                    let target = pendingStartTime
                    pendingStartTime = 0
                    command("seek", args: [String(target), "absolute"], on: handle)
                }
                if wantPlay { state = .playing }
                AppLog.log("[player] mpv file loaded duration=\(Int(duration))")
            case MPV_EVENT_END_FILE:
                handleEndFile(event.pointee.data)
            case MPV_EVENT_LOG_MESSAGE:
                if let msg = UnsafeMutablePointer<mpv_event_log_message>(
                    OpaquePointer(event.pointee.data)) {
                    let prefix = msg.pointee.prefix.map { String(cString: $0) } ?? "mpv"
                    let text = msg.pointee.text.map { String(cString: $0) } ?? ""
                    AppLog.log("[mpv] \(prefix): \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
                }
            default:
                break
            }
        }
    }

    private func handlePropertyChange(_ data: UnsafeMutableRawPointer?) {
        guard let data,
              let property = UnsafePointer<mpv_event_property>(OpaquePointer(data))?.pointee,
              let namePtr = property.name
        else { return }
        let name = String(cString: namePtr)
        switch name {
        case "time-pos":
            if let ptr = property.data {
                let value = UnsafePointer<Double>(OpaquePointer(ptr)).pointee
                if value.isFinite { currentTime = value }
            }
        case "duration":
            if let ptr = property.data {
                let value = UnsafePointer<Double>(OpaquePointer(ptr)).pointee
                duration = value.isFinite ? value : 0
            }
        case "pause":
            if let ptr = property.data {
                let paused = UnsafePointer<Int32>(OpaquePointer(ptr)).pointee != 0
                if paused, state == .playing { state = .paused }
                if !paused, state == .paused || state == .loading { state = .playing }
            }
        case "paused-for-cache":
            if let ptr = property.data {
                let buffering = UnsafePointer<Int32>(OpaquePointer(ptr)).pointee != 0
                if buffering, state == .playing { state = .loading }
                if !buffering, state == .loading, wantPlay { state = .playing }
            }
        default:
            break
        }
    }

    private func handleEndFile(_ data: UnsafeMutableRawPointer?) {
        guard let data,
              let end = UnsafePointer<mpv_event_end_file>(OpaquePointer(data))?.pointee
        else { return }
        switch end.reason {
        case MPV_END_FILE_REASON_EOF:
            state = .ended
            onEnded?()
        case MPV_END_FILE_REASON_ERROR:
            let detail = String(cString: mpv_error_string(end.error))
            let message = "mpv 播放失败（\(detail)）"
            state = .failed(message)
            AppLog.log("[player] mpv end-file error=\(detail)")
            onFailure?(message)
        default:
            break
        }
    }
}

// MARK: - 混合引擎（AVPlayer 优先 + MPVKit 兜底）
//
// 路由按源形态：DASH/mkv 等 AVPlayer 不支持的容器、带 Cookie 的
// 清单（789）、带解析 headers 的线（橘子伪装分片）、已知 4K CDN
// （洛雪 QQ/B站）直接 mpv；其余（CMS HLS、动漫共和国、直播）
// AVPlayer 优先，失败时同地址切 mpv 重试一次——这是同路线换
// 内核，不是换路线，手动选线规则不变。

@MainActor
final class HybridPlayerEngine: NSObject, PlayerEngine {
    private let avEngine = AVPlayerEngine()
    private var mpvEngine: MPVEngine?
    private var active: PlayerEngine
    private var lastLoad: (url: URL, headers: [String: String], startTime: Double)?
    private var triedMPVForCurrentLoad = false
    private var containers: [WeakHybridSurface] = []

    var onStateChange: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var onEnded: (() -> Void)?

    var state: PlayerEngineState { active.state }
    var isPlaying: Bool { active.isPlaying }
    var currentTime: Double { active.currentTime }
    var duration: Double { active.duration }
    var rate: Float { active.rate }

    override init() {
        active = avEngine
        super.init()
        wire(avEngine)
    }

    private func wire(_ engine: PlayerEngine) {
        engine.onStateChange = { [weak self] in
            guard let self, self.active === engine else { return }
            self.onStateChange?()
        }
        engine.onFailure = { [weak self] message in
            guard let self, self.active === engine else { return }
            // AVPlayer 播不了（hev1/伪装分片等）：同地址切 mpv。
            if engine === self.avEngine, !self.triedMPVForCurrentLoad,
               let last = self.lastLoad {
                AppLog.log("[player] avplayer failed, fallback to mpv host=\(last.url.host ?? "?")")
                self.triedMPVForCurrentLoad = true
                let position = max(self.avEngine.currentTime, last.startTime)
                self.activateMPV()
                self.active.load(url: last.url, headers: last.headers, startTime: position)
                return
            }
            self.onFailure?(message)
        }
        engine.onEnded = { [weak self] in
            guard let self, self.active === engine else { return }
            self.onEnded?()
        }
    }

    private func activateMPV() {
        if mpvEngine == nil {
            let engine = MPVEngine()
            engine.setRate(active.rate)
            wire(engine)
            mpvEngine = engine
        }
        active = mpvEngine!
        refreshSurfaces()
    }

    private func activateAV() {
        active = avEngine
        refreshSurfaces()
    }

    static func prefersMPV(url: URL, headers: [String: String]) -> Bool {
        let path = url.path.lowercased()
        if path.hasSuffix(".mpd") || path.hasSuffix(".mkv")
            || path.hasSuffix(".avi") || path.hasSuffix(".flv") {
            return true
        }
        if headers.keys.contains(where: { $0.lowercased() == "cookie" }) {
            return true
        }
        // 带解析 headers 的线（橘子等伪装分片）：AVPlayer 对分片
        // 请求不保证带头，直接 mpv。
        if !headers.isEmpty { return true }
        let host = (url.host ?? "").lowercased()
        let mpvHosts = ["tv.lxyy.club", "apdcdn", "tc.qq.com", "bilivideo", "newxfyun"]
        return mpvHosts.contains { host.contains($0) }
    }

    func load(url: URL, headers: [String: String], startTime: Double) {
        lastLoad = (url, headers, startTime)
        triedMPVForCurrentLoad = false
        if Self.prefersMPV(url: url, headers: headers) {
            triedMPVForCurrentLoad = true
            if active !== mpvEngine { activateMPV() }
            AppLog.log("[player] route engine=mpv host=\(url.host ?? "?")")
        } else {
            if active !== avEngine { activateAV() }
            AppLog.log("[player] route engine=avplayer host=\(url.host ?? "?")")
        }
        active.load(url: url, headers: headers, startTime: startTime)
    }

    func play() { active.play() }
    func pause() { active.pause() }
    func seek(to seconds: Double) { active.seek(to: seconds) }

    func setRate(_ rate: Float) {
        avEngine.setRate(rate)
        mpvEngine?.setRate(rate)
        onStateChange?()
    }

    func stop() {
        avEngine.stop()
        mpvEngine?.stop()
        lastLoad = nil
    }

    func makeSurfaceView() -> UIView {
        let container = HybridSurfaceView()
        container.show(active.makeSurfaceView())
        containers.removeAll { $0.view == nil }
        containers.append(WeakHybridSurface(view: container))
        return container
    }

    private func refreshSurfaces() {
        containers.removeAll { $0.view == nil }
        for box in containers {
            box.view?.show(active.makeSurfaceView())
        }
        onStateChange?()
    }
}

private struct WeakHybridSurface {
    weak var view: HybridSurfaceView?
}

/// 混合引擎渲染容器：内核切换时换子视图（界面无感）。
final class HybridSurfaceView: UIView {
    private var current: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ view: UIView) {
        current?.removeFromSuperview()
        current = view
        view.frame = bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(view)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        current?.frame = bounds
    }
}
