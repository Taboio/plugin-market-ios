import SwiftUI
import UIKit
import WebKit

/// 群聊网页容器。
/// - 用默认 websiteDataStore，localStorage / Cookie 持久保存，关掉 App 再开还在。
/// - 网页里的图片上传（input type=file）走系统相册/拍照选择，权限文案在 Info.plist。
/// - 下拉刷新。
struct WebView: UIViewRepresentable {
    let url: URL
    let reloadToken: Int
    @Binding var isLoading: Bool
    @Binding var loadError: String?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground
        webView.scrollView.alwaysBounceVertical = true

        let refreshControl = UIRefreshControl()
        refreshControl.tintColor = UIColor(red: 0.027, green: 0.757, blue: 0.376, alpha: 1)
        refreshControl.addTarget(context.coordinator,
                                 action: #selector(Coordinator.pullToRefresh),
                                 for: .valueChanged)
        webView.scrollView.refreshControl = refreshControl

        context.coordinator.webView = webView
        context.coordinator.loadedURLString = url.absoluteString
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.loadedURLString != url.absoluteString {
            context.coordinator.loadedURLString = url.absoluteString
            context.coordinator.lastReloadToken = reloadToken
            webView.load(URLRequest(url: url))
        } else if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            webView.reload()
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: WebView
        weak var webView: WKWebView?
        var loadedURLString: String?
        var lastReloadToken: Int

        init(_ parent: WebView) {
            self.parent = parent
            self.lastReloadToken = parent.reloadToken
        }

        @objc func pullToRefresh() {
            webView?.reload()
        }

        private func setLoading(_ value: Bool) {
            DispatchQueue.main.async { [weak self] in
                self?.parent.isLoading = value
            }
        }

        private func setError(_ value: String?) {
            DispatchQueue.main.async { [weak self] in
                self?.parent.loadError = value
            }
        }

        private func finishLoading() {
            setLoading(false)
            webView?.scrollView.refreshControl?.endRefreshing()
        }

        // MARK: WKNavigationDelegate

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let target = navigationAction.request.url,
                  let scheme = target.scheme?.lowercased() else {
                decisionHandler(.allow)
                return
            }
            if ["http", "https", "about", "data", "blob", "file"].contains(scheme) {
                decisionHandler(.allow)
            } else {
                // tel: / mailto: 这类交给系统打开，不在网页里硬跳。
                UIApplication.shared.open(target)
                decisionHandler(.cancel)
            }
        }

        func webView(_ webView: WKWebView,
                     didStartProvisionalNavigation navigation: WKNavigation!) {
            setLoading(true)
            setError(nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            finishLoading()
            setError(nil)
        }

        func webView(_ webView: WKWebView,
                     didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            finishLoading()
            report(error)
        }

        func webView(_ webView: WKWebView,
                     didFail navigation: WKNavigation!,
                     withError error: Error) {
            finishLoading()
            report(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.reload()
        }

        private func report(_ error: Error) {
            let nsError = error as NSError
            // 主动取消（比如点了别的链接）不算失败，不弹错误卡。
            guard nsError.code != NSURLErrorCancelled else { return }
            setError(error.localizedDescription)
        }

        // MARK: WKUIDelegate

        /// target="_blank" 的链接在同一个网页里打开，不丢页面。
        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil,
               let target = navigationAction.request.url {
                webView.load(URLRequest(url: target))
            }
            return nil
        }

        func webView(_ webView: WKWebView,
                     runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping () -> Void) {
            guard let presenter = topViewController(of: webView) else {
                completionHandler()
                return
            }
            let alert = UIAlertController(title: "叠号群聊",
                                          message: message,
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "知道了", style: .default) { _ in
                completionHandler()
            })
            presenter.present(alert, animated: true)
        }

        func webView(_ webView: WKWebView,
                     runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (Bool) -> Void) {
            guard let presenter = topViewController(of: webView) else {
                completionHandler(false)
                return
            }
            let alert = UIAlertController(title: "叠号群聊",
                                          message: message,
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in
                completionHandler(false)
            })
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in
                completionHandler(true)
            })
            presenter.present(alert, animated: true)
        }

        func webView(_ webView: WKWebView,
                     runJavaScriptTextInputPanelWithPrompt prompt: String,
                     defaultText: String?,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (String?) -> Void) {
            guard let presenter = topViewController(of: webView) else {
                completionHandler(nil)
                return
            }
            let alert = UIAlertController(title: "叠号群聊",
                                          message: prompt,
                                          preferredStyle: .alert)
            alert.addTextField { field in
                field.text = defaultText
            }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in
                completionHandler(nil)
            })
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in
                completionHandler(alert.textFields?.first?.text)
            })
            presenter.present(alert, animated: true)
        }

        private func topViewController(of webView: WKWebView) -> UIViewController? {
            var controller = webView.window?.rootViewController
            while let presented = controller?.presentedViewController {
                controller = presented
            }
            return controller
        }
    }
}
