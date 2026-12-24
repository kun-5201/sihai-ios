# deadman2 播放器选型报告

日期：2026-12-25。范围：只做选型，不含 App 代码。真机项一律标「未真机验」，本文结论来自官方仓库/README/Package.swift 与公开 issue/文档核查，未在 iPhone 上实测任何候选。

## 背景与判据

deadman 现用 MobileVLCKit，4K 真机播不了/卡（`avcodec-hw=any` 后仍如此，疑硬解拒收落软解、4K HEVC 软解性能不够）。已知源形态：

- 洛雪 QQ 4K HEVC：样本 tag `hev1`，AVFoundation 拒收；
- 橘子 4K：HLS 分片 `.png` 伪装 TS；
- CMS 直链：HLS；
- CO4K：DASH mpd（流已死，不作为选型硬指标，但 DASH 能力仍计分）。

判据优先级：hev1 能否走 VideoToolbox 硬解 > .png 伪装 TS 嗅探 > HLS/DASH > 自定义 headers > 倍速/画中画 > 体积 > 维护/许可证。

## 关键机理：ffmpeg 系喂 VT 是否绕开 hev1 拒收

**能绕开，机理明确（未真机验）。** `hev1`/`hvc1` 只是 MP4 sample entry 的 FourCC，区别在参数集（VPS/SPS/PPS）放样本描述还是带内；AVFoundation 要求 `hvc1`、见 `hev1` 直接拒轨。ffmpeg 系（KSPlayer KSMEPlayer、mpv）自己 demux，不看 sample entry tag，从 extradata/带内提取参数集，`libavcodec/videotoolbox.c` 用 `ff_videotoolbox_hvcc_extradata_create()` 重组 hvcc，并以 `kCMVideoCodecType_HEVC = 'hvc1'` 建 `CMVideoFormatDescription` 再开 VTDecompressionSession——VT 从头到尾没见过 `hev1`。所以洛雪 QQ 4K 在 ffmpeg+VT 路径上理论上可硬解，前提是 profile/level/位深在设备 VT 能力内（10-bit Main10 需较新芯片，未真机验）。

同理 `.png` 伪装 TS：ffmpeg/mpv/VLC 的 demuxer 按内容 probe（sync byte 等），不看扩展名；AVPlayer 按 playlist 声明与 MIME/扩展名走，伪装分片大概率失败（未真机验）。

## 对比表

| 项 | AVPlayer | KSPlayer（KSMEPlayer） | MPVKit（libmpv） | MobileVLCKit |
|---|---|---|---|---|
| 接入 | 系统框架，零依赖 | SPM `.package(url:"https://github.com/kingslay/KSPlayer.git", .branch("main"))`；CocoaPods 需 git 源 + FFmpegKit/Libass 三 pod。SPI 最新版 5.6.2（约 2 个月前），main 持续更新，依赖 FFmpegKit from 9.0.2 | SPM `https://github.com/mpvkit/MPVKit.git`，分 MPVKit(LGPL)/MPVKit-GPL 两档；徽章 mpv v0.42.0 / ffmpeg n9.1 | CocoaPods `pod 'MobileVLCKit'`，现行 3.7.5（多处在用）；SPM 为 videolan/vlckit git 包（VLCKit 4 二进制巨大，见体积） |
| 体积增量 | 0 | 大：FFmpegKit 多个 xcframework，仓库约 102MB 量级；IPA 增量未实测，估 30–60MB（未真机验/未实测） | 大：libmpv+ffmpeg+libplacebo/MoltenVK 等一串 xcframework，IPA 增量未实测（未真机验） | 已知：deadman v1.0.41 全包 20.23MB 中 VLC 占 16.83MB；iOS-only pod 下载约 233MB，VLCKit 4 跨平台二进制约 865–922MB（下载体积，非 IPA 增量） |
| HLS | ✅ 原生最佳 | ✅ KSAVPlayer 原生 + KSMEPlayer ffmpeg hls demuxer 双路 | ✅ ffmpeg hls demuxer | ✅ |
| DASH mpd | ❌ 不支持（需自研转 HLS） | ✅ ffmpeg dash demuxer（免费版 demuxer 集合受限，见许可证；未真机验） | ✅ ffmpeg dash demuxer | ✅ |
| HEVC 4K | ✅ hvc1 时硬解流畅 | ✅ 宣称 4K/HDR10，`hardwareDecode` 默认开 | ✅ hwdec=videotoolbox(-copy) | ⚠️ 现状即播不了/卡 |
| hev1 走 VT 硬解 | ❌ 拒收（黑屏/报错） | ✅ 机理上绕开（见上，未真机验） | ✅ 同 ffmpeg 机理（未真机验） | ⚠️ 自有 demux 不拒 tag，但现机表现即硬解没生效/卡，原因未定位 |
| .png 伪装 TS | ❌ 大概率失败（未真机验） | ✅ ffmpeg 按内容 probe（未真机验） | ✅ 同左（未真机验） | ✅ 按内容 probe（deadman 现状能播橘子线） |
| 自定义 headers | ⚠️ `AVURLAssetHTTPHeaderFieldsKey`（非公开 API 文档键），且对 HLS 分片请求不保证全带 | ✅ `options.appendHeader(["Referer":...])`，同时写 AVURLAsset 与 ffmpeg formatContextOptions headers，两条内核都带 | ✅ mpv 选项 `http-header-fields` / `user-agent` / `referrer`，ffmpeg 层全带 | ❌ 3.x 无通用 http-header 选项（字符串表核查无此项，传了被静默丢弃）；只有 `--http-user-agent`、`--http-referrer` |
| 倍速 | ✅ `player.rate` | ✅ `startPlayRate` + 运行时 rate | ✅ `speed` 属性 | ✅ `rate` |
| 画中画 | ✅ 系统 PiP 原生 | ✅ 宣称 PiP（字幕进 PiP 为付费 LGPL 功能）；应用内小窗为付费功能 | ❌ 无现成 PiP，须自研（AVSampleBufferDisplayLayer 转发或 vo=avfoundation 的 fork），工作量大 | ⚠️ 无系统 PiP 现成支持，须自研转发 |
| 维护状态 | Apple 系统 | 活跃：1.7k star，main 近 10 天有更新，853 commits；但核心模块已转二进制分发 | 作者明说「只适合学习 libmpv，不会频繁维护，生产建议 AetherEngine」；Metal 支持是未合并 patch（mpv PR #7857） | VideoLAN 官方，3.7.x 持续发版；但 iOS 硬解/headers 短板多年未补 |
| 许可证 | 系统 | 默认 GPL-3.0（分发须开源自有代码）；付费 LGPL：个人源码授权最低 $15/月、二进制授权最低 $5/月+首付 $50（issue #731）。**且 GPL 版 KSPlayer 模块为动态二进制、README 明示仅 macOS/iSimulator/tvOS，iOS 真机 slice 是否在免费包内未确认——接入前必须先验 xcframework 切片** | LGPL-3.0（GPL 档多 samba）；可闭源分发（守 LGPL 动态链接/可替换要求） | LGPL-2.1+，可闭源分发 |

## 重点验证

### KSPlayer MEPlayer/KSMEPlayer 硬解路径

- 双内核：KSAVPlayer（AVFoundation）+ KSMEPlayer（ffmpeg 自研解码/渲染），`KSOptions.secondPlayerType = KSMEPlayer.self` 设兜底内核，README 宣称不支持格式可无缝切换（付费 ProAVPlayer 语境，未真机验）。
- 硬解：`KSOptions.hardwareDecode` 静态默认 `true`；FFmpegDecode 设 `get_format` 回调选 VideoToolbox 像素格式并建 VT 硬件设备上下文，即上文 ffmpeg VT 机理，hev1 不进 VT（未真机验）。
- headers：`appendHeader` 双写 avOptions 与 formatContextOptions，HLS 分片也带（未真机验）。
- 风险一（最大）：免费 GPL 包的 KSPlayer 核心是二进制 xcframework，README 表格写 GPL 版仅 macOS/iSimulator/tvOS——若 iOS arm64 真机 slice 不在免费包里，真机根本链不上，须付费 LGPL 或找旧版源码 fork。**这是接入前第一个要验的点，验不过推荐自动降级到 MPVKit。**
- 风险二：GPL-3.0 分发义务。deadman2 若只走 kun 软件源侧载分发，严格说仍是分发；是否接受 GPL 开源义务或付费 LGPL，需用户拍板，本文不代决。
- 风险三：免费版 demuxer/decoder 集合受限（「KSMEPlayer supports all demuxing and decoding formats」列在 LGPL 版），HLS/DASH/HEVC 属主流格式、大概率在免费集合内，未真机验。

### MPVKit hwdec=videotoolbox iOS 实际表现与已知 issue

- hev1 机理同 ffmpeg，可绕开（未真机验）；headers/倍速/DASH/伪装 TS 全满足。
- 已知坑：`hwdec=videotoolbox` 零拷贝帧经 VT→Vulkan(MoltenVK) interop（`hwdec_vt_pl.m`）只接受部分 CVPixelBuffer 格式，10-bit/HDR HEVC 会失败/黑屏；公开项目实测改 `hwdec=videotoolbox-copy`（硬解+回拷普通帧）绕开，代价是 4K 回拷带宽与功耗（未真机验）。OpenGL 路径同理有 P010 蓝屏已知问题（mpv#7846）。
- PiP 无现成方案，自研成本最高；渲染层（Metal patch 未官方合并）与生命周期全要自己扛。
- 维护：作者自述不频繁维护、生产慎用。LGPL 是其相对 KSPlayer 的最大优势。

### MobileVLCKit 为何出局

现状 4K 播不了/卡未定位到可修参数；通用 headers 在 3.x 不存在（只有 UA/Referer），对需 Referer+Cookie/自定义头的源是硬伤；无系统 PiP。保留它只剩「已接入、橘子线能播」一个理由，不足以带进新软件。

### AVPlayer 定位

CMS HLS（H.264/hvc1）用它零体积、硬解、PiP、功耗全最优；hev1、DASH、伪装 TS 三项硬伤决定它不能单选。

## 推荐

**混合：AVPlayer 系统优先 + KSPlayer KSMEPlayer 兜底，单包只带一个第三方内核（KSPlayer），MobileVLCKit 不进 deadman2。**

路由规则（按源形态，不按失败重试猜）：

1. CMS 直链 HLS 且非 hev1/非伪装分片 → KSAVPlayer/AVPlayer（其实 KSPlayer 内置 KSAVPlayer，可只用 KSPlayer 一套 UI 与状态机，`secondPlayerType=KSMEPlayer` 自动兜底；是否信任其自动切换未真机验，稳妥做法是按源类型显式选内核）；
2. 洛雪 QQ 4K（hev1）、橘子 4K（.png 分片）、CO4K 类 DASH → 直接 KSMEPlayer，`hardwareDecode=true`；
3. KSMEPlayer 失败再落 AVPlayer 试一次（反向兜底，防 ffmpeg demuxer 个别源翻车）。

前置门（任一不过，兜底内核换 MPVKit，路由不变）：

- 验免费包 `Sources/KSPlayer.xcframework` 是否含 ios-arm64 真机 slice；
- 用户对 GPL-3.0 / 付费 LGPL（最低 $15/月源码或 $5/月+$50 二进制）拍板。

换 MPVKit 时的代价须知：PiP 自研、`hwdec=videotoolbox-copy` 起步、渲染与生命周期自扛、维护靠自己。

## 接入要点（KSPlayer 路线）

依赖声明（SPM，官方 README 写法；正式接入建议钉 tag 5.6.2 而非 branch main，防上游突变——钉版后 FFmpegKit 依赖版本以该 tag 的 Package.swift 为准，未实测）：

```swift
dependencies: [
    .package(url: "https://github.com/kingslay/KSPlayer.git", .branch("main"))
]
// target 依赖产品：KSPlayer + KSPlayerUI（UI 可不用，自研 UI 只引 KSPlayer）
```

关键配置：

```swift
import KSPlayer
KSOptions.hardwareDecode = true            // 默认即 true，显式写死防上游改默认
KSOptions.secondPlayerType = KSMEPlayer.self
let options = KSOptions()
options.appendHeader(["Referer": "...", "User-Agent": "..."])  // 双内核都带
options.startPlayRate = 1.0
// 资源：KSPlayerResource / KSPlayerResourceDefinition(url:definition:options:)
```

- 日志：接入时把内核选择、hardwareDecode 实际生效与否、首帧耗时写进 App 内日志（用户长期规则：所有软件加软件内日志），真机验 4K 时靠日志判硬解是否真生效，不靠肉眼猜。
- Info.plist：PiP 需后台模式 audio + `canStartPictureInPictureAutomaticallyFromInline`（KSOptions 有此项，默认 true）。
- 体积：接入后实测 IPA 增量再决定是否裁 FFmpegKit 子库；本文 30–60MB 为估计，未实测。

MPVKit 备选接入要点（仅当前置门不过时启用）：SPM 引 `https://github.com/mpvkit/MPVKit.git` 选 LGPL 档；`hwdec=videotoolbox-copy`、`vo=gpu-next`、`gpu-context=moltenvk`、`http-header-fields=...`、`speed` 倍速；PiP 自研转发层单独立项评估。

## 未真机验清单（接入后第一轮真机验）

1. KSPlayer 免费包 iOS arm64 slice 存在且能链、能签、能上 kun 源；
2. 洛雪 QQ 4K hev1 在 KSMEPlayer 下硬解生效（日志/功耗/帧率判据）且不卡；
3. 橘子 4K .png 分片在 KSMEPlayer 下正常起播与 seek；
4. CMS HLS 在 KSAVPlayer 下 headers（Referer/UA）分片全带；
5. DASH mpd（找一条活流）KSMEPlayer 起播；
6. 倍速 0.5–3x、PiP 进出、切后台续播；
7. IPA 体积增量实测。

## 来源

- KSPlayer 仓库与 README（双内核、GPL/LGPL 表格、SPM 写法、appendHeader、PiP/4K 宣称）：https://github.com/kingslay/KSPlayer
- KSPlayer Package.swift（二进制 target、FFmpegKit from 9.0.2、iOS 13+）：https://github.com/kingslay/KSPlayer/blob/main/Package.swift
- KSPlayer LGPL 授权方案 issue #731（价格与条款）：https://github.com/kingslay/KSPlayer/issues/731
- KSPlayer Swift Package Index（最新版 5.6.2）：https://swiftpackageindex.com/kingslay/KSPlayer
- MPVKit 仓库（SPM、LGPL/GPL 双档、维护声明、Metal patch）：https://github.com/mpvkit/MPVKit
- ffmpeg videotoolbox.c（hvcc extradata 重组、kCMVideoCodecType_HEVC='hvc1'）：https://ffmpeg.org/doxygen/9.1/videotoolbox_8c.html
- hev1/hvc1 机理与 AVFoundation 拒收：https://www.ffmpeg-micro.com/blog/your-hevc-mp4-won-t-play-on-apple-the-ffmpeg-hvc1-tag-fix
- mpv iOS 10-bit VT 零拷贝 interop 失败与 videotoolbox-copy 绕法（公开项目 bug 记录）：https://git.narl.io/nvrl/proton-stream/raw/branch/main/docs/BUGS.md
- VLCKit 许可证与 CocoaPods 接入：https://github.com/videolan/vlckit ；3.x 无通用 http-header 选项核查：https://github.com/likhithkrishna1103-tech/skystream/blob/HEAD/packages/vlc_player/FORK.md
- MobileVLCKit 3.7.5 与体积数据（233MB iOS-only / 922MB 跨平台下载体积）：https://git.opnkty.uk/kitty/spotube/commits/branch/master?page=3
