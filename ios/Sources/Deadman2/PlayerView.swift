import SwiftUI

/// 播放器界面（自设计）：画面 + 控制层。只依赖 PlaybackSession /
/// PlayerEngine 接口，不碰具体引擎。选线按钮开选线面板手动换线；
/// 播失败只在画面上报错，不自动换线。
struct PlayerView: View {
    @ObservedObject var session: PlaybackSession
    /// 全屏形态（横屏铺满，控制层同款）。
    var isFullscreen: Bool = false
    /// 点全屏键的回调（内嵌形态由详情页弹 fullScreenCover）。
    var onFullscreen: (() -> Void)?
    /// 全屏形态的退出回调。
    var onExitFullscreen: (() -> Void)?

    @State private var showControls = true
    @State private var showRoutePanel = false
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var hideTask: Task<Void, Never>?

    private var engine: PlayerEngine { session.engine }

    var body: some View {
        ZStack {
            Color.black
            PlayerSurfaceView(engine: engine)
            tapLayer
            if session.isResolvingDefault || engine.state == .loading {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.4)
            }
            if let error = session.errorMessage {
                errorOverlay(error)
            }
            if showControls {
                controlsOverlay
            }
        }
        .clipped()
        .sheet(isPresented: $showRoutePanel) {
            RoutePanelView(session: session)
        }
        .onAppear { scheduleHideControls() }
        .onDisappear { hideTask?.cancel() }
    }

    private var tapLayer: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture {
                showControls.toggle()
                if showControls { scheduleHideControls() }
            }
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title2)
                .foregroundColor(.orange)
            Text(message)
                .font(.subheadline)
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
            Button("选线") { showRoutePanel = true }
                .fontWeight(.semibold)
                .foregroundColor(.white)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(Theme.accent)
                .clipShape(Capsule())
        }
        .padding(24)
        .background(Color.black.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 32)
    }

    private var controlsOverlay: some View {
        VStack {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    if !session.title.isEmpty {
                        Text(session.title)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundColor(.white)
                            .lineLimit(1)
                    }
                    if !session.episodeLabel.isEmpty {
                        Text(session.episodeLabel)
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                }
                Spacer()
                if isFullscreen {
                    controlButton("xmark") { onExitFullscreen?() }
                }
            }
            Spacer()
            HStack(spacing: 18) {
                controlButton(engine.isPlaying ? "pause.fill" : "play.fill") {
                    if engine.isPlaying { engine.pause() } else { engine.play() }
                    scheduleHideControls()
                }
                Text(timeText(scrubbing ? scrubValue : engine.currentTime))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.white)
                Slider(
                    value: Binding(
                        get: { scrubbing ? scrubValue : engine.currentTime },
                        set: { scrubValue = $0 }),
                    in: 0...max(engine.duration, 1),
                    onEditingChanged: { editing in
                        scrubbing = editing
                        if !editing {
                            engine.seek(to: scrubValue)
                            scheduleHideControls()
                        }
                    })
                .tint(Theme.accent)
                .disabled(engine.duration <= 0)
                Text(engine.duration > 0 ? timeText(engine.duration) : "直播")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.white)
            }
            HStack(spacing: 18) {
                Button {
                    showRoutePanel = true
                } label: {
                    Label(
                        session.currentRoute.map {
                            "\($0.routeName) · \($0.qualityLabel)"
                        } ?? "选线",
                        systemImage: "list.bullet")
                    .font(.caption)
                    .foregroundColor(.white)
                    .lineLimit(1)
                }
                if session.isProbing {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.7)
                }
                Spacer()
                Menu {
                    ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0], id: \.self) { value in
                        Button {
                            engine.setRate(Float(value))
                        } label: {
                            if abs(engine.rate - Float(value)) < 0.01 {
                                Label(rateText(value), systemImage: "checkmark")
                            } else {
                                Text(rateText(value))
                            }
                        }
                    }
                } label: {
                    Text(rateText(Double(engine.rate)))
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundColor(.white)
                }
                if !isFullscreen {
                    controlButton("arrow.up.left.and.arrow.down.right") {
                        onFullscreen?()
                    }
                }
            }
        }
        .padding(12)
        .background(
            LinearGradient(
                colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.65)],
                startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false))
    }

    private func controlButton(
        _ systemName: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.title3)
                .foregroundColor(.white)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func scheduleHideControls() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if engine.isPlaying, !scrubbing { showControls = false }
            }
        }
    }

    private func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds)
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func rateText(_ value: Double) -> String {
        value == 1.0 ? "倍速" : String(format: "%.2gx", value)
    }
}

/// 全屏播放页：真转横屏，退出恢复竖屏（OrientationLock）。
struct FullscreenPlayerView: View {
    @ObservedObject var session: PlaybackSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlayerView(
            session: session, isFullscreen: true,
            onExitFullscreen: { dismiss() })
        .ignoresSafeArea()
        .background(Color.black)
        .onAppear { OrientationLock.shared.enterFullscreen() }
        .onDisappear { OrientationLock.shared.exitFullscreen() }
    }
}
