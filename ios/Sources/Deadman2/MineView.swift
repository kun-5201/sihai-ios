import SwiftUI

/// 我的：账号（动漫共和国登录）、TVBox 配置地址、直播、日志、反馈、关于。
struct MineView: View {
    @StateObject private var api = APIClient.shared
    @StateObject private var tvbox = TVBoxStore.shared
    @State private var showLogin = false
    @State private var showFeedback = false
    @State private var configAddress = ""

    var body: some View {
        NavigationStack {
            List {
                accountSection
                tvboxSection
                Section {
                    NavigationLink {
                        LiveView()
                    } label: {
                        Label("直播", systemImage: "tv")
                    }
                    NavigationLink {
                        AppLogView()
                    } label: {
                        Label("日志", systemImage: "doc.text")
                    }
                    Button {
                        if !FeedbackQQ.tryOpenJoin() { showFeedback = true }
                    } label: {
                        Label("反馈（QQ 群）", systemImage: "person.2")
                            .foregroundColor(.primary)
                    }
                }
                Section("关于") {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text(versionText)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("我的")
            .sheet(isPresented: $showLogin) { LoginView() }
            .sheet(isPresented: $showFeedback) { FeedbackQRView() }
            .onAppear {
                configAddress = tvbox.address
                Task { await tvbox.loadIfConfigured() }
            }
        }
    }

    private var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"]
            as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    private var accountSection: some View {
        Section {
            if api.isLoggedIn, let user = api.currentUser {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 44))
                        .foregroundColor(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(user.displayName).font(.headline)
                        if let email = user.email, !email.isEmpty {
                            Text(email)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        } else if let phone = user.phone, !phone.isEmpty {
                            Text(phone)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                Button("退出登录", role: .destructive) { api.logout() }
            } else {
                Button {
                    showLogin = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 44))
                            .foregroundColor(.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("未登录").font(.headline)
                            Text("登录动漫共和国账号，历史同步到服务端")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .foregroundColor(.primary)
                }
            }
        }
    }

    /// TVBox 配置：地址可填入/粘贴，默认空。加载后显示站点/直播数，
    /// type 3 spider 站点本机不支持，如实标数量不编结果。
    private var tvboxSection: some View {
        Section("接口配置（TVBox）") {
            TextField("粘贴配置地址（单仓/多仓）", text: $configAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.subheadline)
            HStack {
                Button {
                    tvbox.address = configAddress
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    Task { await tvbox.reload() }
                } label: {
                    if tvbox.isLoading {
                        ProgressView()
                    } else {
                        Text("加载配置")
                    }
                }
                .disabled(tvbox.isLoading)
                Spacer()
                if !tvbox.address.isEmpty {
                    Button("清除", role: .destructive) {
                        tvbox.clear()
                        configAddress = ""
                    }
                }
            }
            if let error = tvbox.loadError {
                Text(error)
                    .font(.caption)
                    .foregroundColor(.red)
            } else if let config = tvbox.config {
                Text(configSummary(config))
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else if tvbox.address.isEmpty {
                Text("还没填配置地址，填了之后站点会进搜索与选线面板，直播源进直播页。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private func configSummary(_ config: TVBoxConfigData) -> String {
        var parts = [
            "站点 \(config.sites.count) 个（可用 \(config.supportedSites.count) 个）",
            "直播源 \(config.lives.count) 个",
            "解析 \(config.parses.count) 个",
        ]
        if config.unsupportedSiteCount > 0 {
            parts.append("spider 站点 \(config.unsupportedSiteCount) 个本机不支持")
        }
        if config.warehouses.count > 1 {
            parts.append("多仓共 \(config.warehouses.count) 仓，当前第一仓")
        }
        return parts.joined(separator: " · ")
    }
}
