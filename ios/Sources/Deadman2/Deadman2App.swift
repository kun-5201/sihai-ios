import SwiftUI

/// 全屏真转方向：平时竖屏，全屏播放时横屏（见 OrientationLock）。
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationLock.shared.mask
    }
}

@main
struct Deadman2App: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            TabView {
                HomeView()
                    .tabItem { Label("首页", systemImage: "house") }
                SearchView()
                    .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                HistoryView()
                    .tabItem { Label("历史", systemImage: "clock") }
                MineView()
                    .tabItem { Label("我的", systemImage: "person") }
            }
            .preferredColorScheme(.dark)
            .task {
                PerfWatchdog.start()
                AppLog.log(
                    "启动 deadman2 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")")
                await APIClient.shared.validateTokenIfNeeded()
                await TVBoxStore.shared.loadIfConfigured()
            }
        }
    }
}
