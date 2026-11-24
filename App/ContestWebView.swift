import SwiftUI
import WebKit

struct PlatformLoginView: View {
    @Environment(\.dismiss) private var dismiss
    let registration: PlatformRegistration

    var body: some View {
        NavigationStack {
            PlatformBrowser(registration: registration, url: registration.platform.loginURL,
                            onNowCoderLogin: { dismiss() })
                .navigationTitle("登录" + registration.platform.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
        }
        .presentationDetents([.large])
    }
}

struct ContestWebDetail: View {
    let registration: PlatformRegistration
    let url: URL
    let refresh: () async -> Void
    @State private var showRegistration = false

    private var registrationURL: URL? {
        guard registration.platform == .codeforces, let slug = registration.platform.contestSlug(for: url),
              let id = Int(slug), id > 0 else { return nil }
        return registration.platform.registrationOrigin.appending(path: "contestRegistration/\(id)")
    }

    var body: some View {
        PlatformBrowser(registration: registration, url: showRegistration ? (registrationURL ?? url) : url)
            .navigationTitle(registration.platform.name + "比赛详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                if registrationURL != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("报名页") { showRegistration = true }
                            .disabled(showRegistration)
                    }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Link("在浏览器打开", destination: showRegistration ? (registrationURL ?? url) : url)
                }
            }
            .onDisappear { Task { await refresh() } }
    }
}

private struct PlatformBrowser: UIViewRepresentable {
    let registration: PlatformRegistration
    let url: URL
    var onNowCoderLogin: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(platform: registration.platform, onNowCoderLogin: onNowCoderLogin)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = registration.websiteDataStore
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.lastRequestedURL != url else { return }
        context.coordinator.lastRequestedURL = url
        webView.load(URLRequest(url: url))
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let platform: Platform
        let onNowCoderLogin: (() -> Void)?
        var lastRequestedURL: URL?

        init(platform: Platform, onNowCoderLogin: (() -> Void)?) {
            self.platform = platform
            self.onNowCoderLogin = onNowCoderLogin
        }

        func webView(
            _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url, url.scheme == "https", let host = url.host,
                  url.user == nil, url.password == nil, url.port == nil else { return .cancel }
            let domain: String
            switch platform {
            case .nowcoder: domain = "nowcoder.com"
            case .luogu: domain = "luogu.com.cn"
            default: domain = platform.registrationOrigin.host ?? ""
            }
            let signInProviders = ["github.com", "graph.qq.com", "xui.ptlogin2.qq.com",
                                   "open.weixin.qq.com", "api.weibo.com", "passport.weibo.com",
                                   "accounts.google.com", "appleid.apple.com"]
            return host == domain || host.hasSuffix("." + domain) || signInProviders.contains(host)
                ? .allow : .cancel
        }

        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let onNowCoderLogin, platform == .nowcoder,
                  webView.url?.host == platform.registrationOrigin.host else { return }
            Task {
                if (try? await webView.evaluateJavaScript("window.isLogin === true")) as? Bool == true {
                    onNowCoderLogin()
                }
            }
        }
    }
}
