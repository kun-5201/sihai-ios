import SwiftUI

/// 直播：内置直播源 + TVBox 配置 lives 的频道表（txt/m3u），分组 + 频道列表，
/// 点频道走同一播放层（PlaybackSession + PlayerEngine）。
/// 拉不到频道时如实提示，不编频道。
struct LiveView: View {
    @StateObject private var tvbox = TVBoxStore.shared
    @StateObject private var session = PlaybackSession()
    @State private var channels: [LiveChannel] = []
    @State private var selectedChannel: LiveChannel?
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var groups: [(name: String, channels: [LiveChannel])] {
        var order: [String] = []
        var byGroup: [String: [LiveChannel]] = [:]
        for channel in channels {
            if byGroup[channel.group] == nil { order.append(channel.group) }
            byGroup[channel.group, default: []].append(channel)
        }
        return order.map { ($0, byGroup[$0] ?? []) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if selectedChannel != nil {
                PlayerView(session: session)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .background(Color.black)
            }
            content
        }
        .background(Theme.background)
        .navigationTitle("直播")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onDisappear { session.stop() }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage {
            StateRow(text: errorMessage)
            Spacer()
        } else if channels.isEmpty {
            StateRow(text: emptyText)
            Spacer()
        } else {
            List {
                ForEach(groups, id: \.name) { group in
                    Section(group.name) {
                        ForEach(group.channels) { channel in
                            Button {
                                play(channel)
                            } label: {
                                HStack {
                                    Text(channel.name)
                                        .foregroundColor(.primary)
                                    Spacer()
                                    if channel.id == selectedChannel?.id {
                                        Image(systemName: "play.circle.fill")
                                            .foregroundColor(Theme.accent)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private var emptyText: String {
        "直播频道加载失败，检查网络后重试"
    }

    private func load() async {
        await tvbox.loadIfConfigured()
        // 内置直播源 + 配置 lives 合并（按地址去重）。
        var lives = builtInLiveSources
        for source in tvbox.config?.lives ?? []
        where !lives.contains(where: { $0.url == source.url }) {
            lives.append(source)
        }
        isLoading = true
        var all: [LiveChannel] = []
        for source in lives {
            if let loaded = try? await LiveListParser.load(source: source) {
                all.append(contentsOf: loaded)
            }
        }
        channels = all
        if all.isEmpty { errorMessage = "直播频道加载失败，检查配置或网络" }
        isLoading = false
    }

    private func play(_ channel: LiveChannel) {
        selectedChannel = channel
        session.start(
            title: channel.name, episodeLabel: channel.group,
            defaultRoute: {
                RouteOption(
                    sourceID: "live", routeName: "直播",
                    qualityLabel: "直播", url: channel.url)
            },
            probeRoutes: { _ in
                [RouteOption(
                    sourceID: "live", routeName: "直播",
                    qualityLabel: "直播", url: channel.url)]
            })
    }
}
