import SwiftUI
import UIKit
import WebKit

/// 洛雪 gate 手动滑块验证协调器：自动解失败且调用方允许弹窗时，
/// 弹 WKWebView 打开洛雪站让用户手动滑；滑过后站方种的 72h
/// cookie（mv_res_*）从 WK cookie 库抄到共享库，ensureAccess
/// 再确认一次。取消/超时回 false，梯子落回其他线，不卡死。
@MainActor
final class LxyyGateCoordinator: NSObject, ObservableObject {
    static let shared = LxyyGateCoordinator()

    private var continuation: CheckedContinuation<Bool, Never>?
    private var presented: UIViewController?
    private var pollTask: Task<Void, Never>?
    private var inFlightKey: String?

    private override init() { super.init() }

    func requestVerification(key: String) async -> Bool {
        if continuation != nil {
            AppLog.log("[lxyy] gate verification already in flight key=\(inFlightKey ?? "?")")
            return false
        }
        inFlightKey = key
        AppLog.log("[lxyy] gate manual verification prompt key=\(key)")
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            present()
            pollTask = Task { [weak self] in
                // 最多等 3 分钟，期间每秒查 WK cookie 库。
                for _ in 0..<180 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard let self, !Task.isCancelled else { return }
                    if await self.copyGateCookiesIfPresent() {
                        self.finish(true)
                        return
                    }
                }
                self?.finish(false)
            }
        }
    }

    private func present() {
        guard let top = Self.topViewController() else {
            finish(false)
            return
        }
        let webView = WKWebView(frame: .zero)
        webView.customUserAgent =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        if let url = URL(string: LxyySource.base + "/") {
            webView.load(URLRequest(url: url))
        }
        let host = UIViewController()
        host.view.backgroundColor = .systemBackground
        host.view.addSubview(webView)
        webView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: host.view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: host.view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
        ])
        let nav = UINavigationController(rootViewController: host)
        host.title = "完成验证"
        host.navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .cancel, target: self, action: #selector(cancelTapped))
        nav.modalPresentationStyle = .pageSheet
        nav.isModalInPresentation = true
        presented = nav
        top.present(nav, animated: true)
    }

    @objc private func cancelTapped() {
        finish(false)
    }

    private func copyGateCookiesIfPresent() async -> Bool {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        let gate = cookies.filter {
            $0.name.hasPrefix("mv_res_")
                && ($0.expiresDate == nil || $0.expiresDate! > Date())
        }
        guard !gate.isEmpty else { return false }
        for cookie in gate {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
        AppLog.log("[lxyy] gate cookie copied count=\(gate.count)")
        return true
    }

    private func finish(_ result: Bool) {
        pollTask?.cancel()
        pollTask = nil
        presented?.dismiss(animated: true)
        presented = nil
        inFlightKey = nil
        let continuation = self.continuation
        self.continuation = nil
        continuation?.resume(returning: result)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow }
            ?? scenes.flatMap(\.windows).first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}
