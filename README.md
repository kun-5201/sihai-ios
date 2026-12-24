# deadman2

全新工程，替代 deadman（旧工程 `~/workspace/animerep-ios/` 不再打补丁）。
包名 `com.kun5201.deadman2`，显示名 deadman2，版本 1.0.0 build 1，iOS 16.2。
SwiftUI + XcodeGen，GitHub Actions（macos-26-intel）编未签名 IPA。

## 播放规则（用户定）

- **手动选路线**：默认起播只用第一条可用普通线；其他路线（含全部 4K）
  后台探查、只进选线面板，用户点哪条播哪条。
- **没有自动升档、没有迟到自动升、没有竞速抢播、播失败不自动换线**：
  失败只在画面上报错，用户在选线面板手动换。
- 选线面板逐条列路线名 + 档位 + 大小（大小现算，拿不到显示“—”）；
  源名只在选线面板显示，其他界面不显示。

## 结构

```
deadman2-ios/
├── .github/workflows/build-unsigned-ipa.yml   # CI：XcodeGen + 加密自测 + archive + 校验 + 打 IPA
├── PLAYER_SELECTION.md                        # 播放器选型报告（主任务）
├── ios/
│   ├── project.yml                            # XcodeGen 工程定义（唯一事实来源）
│   ├── CryptoTest/                            # 加密自测 fixture（CI 硬门槛）
│   └── Sources/Deadman2/
│       ├── Deadman2App.swift                  # 入口：首页/搜索/历史/我的四 tab
│       ├── HomeView.swift                     # 推荐/动漫/Netflix/电影/电视剧/韩剧/综艺；顶部静态封面每天换 4 部
│       ├── SearchView.swift                   # 动漫+影视+TVBox 三路搜索
│       ├── DetailViews.swift                  # 动漫详情 / 影视详情（橘子/CMS/TVBox 共用播放会话）
│       ├── HistoryView.swift                  # 本地历史，点按续播
│       ├── MineView.swift                     # 账号、TVBox 配置地址、直播、日志、反馈、关于
│       ├── LoginView.swift                    # 动漫共和国登录/注册
│       ├── LiveView.swift                     # 直播：分组+频道，同一播放层
│       ├── PlayerEngine.swift                 # 统一播放引擎接口 + AVPlayer 占位实现
│       ├── Playback.swift                     # RouteOption / PlaybackSession / 选线面板
│       ├── PlayerView.swift                   # 播放器界面（控制层/倍速/全屏）
│       ├── TVBoxConfig.swift                  # TVBox/FongMi 配置解析层（见下）
│       ├── SharedViews.swift / FeedbackQQ.swift
│       └── （数据层，旧工程搬入）Models / APIClient / Crypto / AnimerepSecrets /
│           Stores / AppLog / ImageCache / ResourceSize / PlayResolver /
│           QualitySources / HhkanSource / DduoSource / KankanyaSource /
│           JuziSource / LibreTVSource / OrientationLock
```

功能照 deadman：七频道、搜索、历史、动漫共和国登录/注册、我的、
软件内日志（「我的→日志」，可复制/导出/清空）、反馈 QQ 群入口
（解码二维码直跳 QQ，兜底二维码页）、顶部静态封面每天换 4 部
（日期种子，同一天固定）。界面自设计（深色、卡片网格），不照抄旧布局。
未搬：下载、弹幕、评论、收藏（骨架期先不做，需要再加）。

## 播放层与待接入点

`PlayerEngine` 协议（`PlayerEngine.swift`）是唯一播放接口，界面与
`PlaybackSession` 只依赖它：

```swift
@MainActor protocol PlayerEngine: AnyObject {
    var state: PlayerEngineState { get }       // idle/loading/playing/paused/failed/ended
    var isPlaying: Bool { get }
    var currentTime: Double { get }            // 秒
    var duration: Double { get }               // 秒，未知/直播为 0
    var rate: Float { get }
    var onStateChange: (() -> Void)? { get set }
    var onFailure: ((String) -> Void)? { get set }   // 只报错，不自动换线
    var onEnded: (() -> Void)? { get set }
    func load(url: URL, headers: [String: String], startTime: Double)
    func play(); func pause(); func seek(to: Double)
    func setRate(_: Float); func stop()
    func makeSurfaceView() -> UIView           // 引擎自己的渲染视图
}
```

当前实现 `AVPlayerEngine`（系统 AVPlayer）只是占位保证结构完整可编译：
HLS/MP4 能播，hev1 HEVC、DASH、.png 伪装 TS 分片播不了会走
`onFailure` 报错、用户手动换线。

**主任务接入具体引擎**（选型见 `PLAYER_SELECTION.md`：推荐
AVPlayer 优先 + KSPlayer KSMEPlayer 兜底，前置门未过则 MPVKit）：
实现 `PlayerEngine` 后只改 `PlayerEngineFactory.make()` 一处；
若按源形态分内核（hev1/DASH/伪装 TS 走 ffmpeg 内核、普通 HLS 走
AVPlayer），在工厂或引擎内部按 URL/路线分流，界面不用改。
接入 SPM/CocoaPods 依赖时同步改 `ios/project.yml` 与 CI
（当前无第三方依赖，CI 直接 archive `.xcodeproj`）。

路线探查（`QualitySources.swift` 的 `QualityLadder.allCandidates` /
`juziAllCandidates`）只供选线面板：并行解析全部 rung 逐条发布，
不决定自动播放。旧工程的竞速/升档入口已删除：
`raceCandidates`、`nextCMSCandidate`、`lxyyCandidate` 全部移除，
CI 校验二进制里不得出现这三个符号。

## TVBox / FongMi 配置（预留）

用户夸克分享的接口配置链接还没发，解析层先按通用格式做好，
配置地址在「我的→接口配置」填入/粘贴，**默认空、不内置任何地址**：

- 单仓 `{spider, sites, lives, parses}`；多仓 `{urls:[{name,url}]}`
  取第一仓并保留仓名；整份 base64 包装（可带 `base64://` 前缀）自动解；
  `//` 注释行容错。
- `sites`：type 0 XML CMS / type 1 JSON CMS 可用——搜索、详情、
  分集提取复用现有 CMS 逻辑（type 1 走 `LibreTVSource`，type 0
  自带 XML 解析 + 同一分集串提取）；type 3 spider jar 本机跑不了，
  标记不支持、不进搜索与面板，「我的」里如实显示数量。
- TVBox 站点进两处：搜索页“更多结果”分区（不显示站名）；
  选线面板作为可选路线逐条列出（站名只在面板显示）。
- `lives`：txt（`分组,#genre#` + `频道,地址`）/ m3u
  （`#EXTINF group-title`）两种格式解析成分组+频道，
  「我的→直播」点频道走同一播放层。
- `parses`、`spider`：只解析保留，暂不参与播放/不加载执行。

用户发链接后：填入地址即可用；若实际格式与预留不符（例如配置
需要 spider jar 才能出站、或 lives 是 type 3 形式），再按实物调整
`TVBoxConfig.swift`。

## 已知未完成

- 未编包、未真机验（编包由主任务做）：本骨架只做工程与代码，
  静态检查过括号配平与接口签名交叉核对，无 Swift 编译器实测。
- 播放引擎是 AVPlayer 占位，4K hev1/DASH/伪装 TS 播不了，
  等主任务按选型接入（见上）。
- TVBox 配置地址未填（等用户链接），解析层未用真实配置验过。
- 下载/弹幕/评论/收藏未搬；洛雪滑块验证页未搬（面板探查
  `allowSliderPrompt=false`，撞滑块该路线就不进面板）。
- 图标沿用旧工程 AppIcon，占位。
