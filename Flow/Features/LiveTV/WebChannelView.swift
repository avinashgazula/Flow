import SwiftUI
import FlowKit
#if !os(tvOS)
import WebKit
#endif

/// A channel that is only a web page, open inside Marquee on iPhone, iPad and Mac. The page gets a browser of its own that knows
/// nothing of Marquee: no cookies or sign-ins from before, none kept after, and nowhere to go but its own site. Apple TV has no
/// browser, so it hands the page to a phone.
struct WebChannelView: View {
    let channel: Channel
    /// nil for the moment it takes to find out.
    let page: URL?
    let canZap: Bool
    let previous: () -> Void
    let next: () -> Void
    let close: () -> Void

    #if os(tvOS)
    private enum Choice: Hashable { case next, close }
    @FocusState private var focus: Choice?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            HStack(spacing: Theme.Space.xl * 2) {
                if let page, let code = QRCode.image(for: page.absoluteString) {
                    code.interpolation(.none).resizable().scaledToFit()
                        .frame(width: 340, height: 340)
                        .padding(Theme.Space.m)
                        .background(.white, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    Text(channel.name).font(Theme.Typeface.title).lineLimit(2)
                    Text("This channel is a web page, and Apple TV can't open those. Scan the code to watch it on your phone or tablet.")
                        .font(Theme.Typeface.reading)
                        .foregroundStyle(Theme.Palette.textSecondary)
                    Text(page?.host ?? "").font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.textTertiary)
                    HStack(spacing: Theme.Space.s) {
                        if canZap {
                            Button("Next Channel", action: next).buttonStyle(PlayerActionStyle(prominent: true)).focused($focus, equals: .next)
                        }
                        Button("Close", action: close).buttonStyle(PlayerActionStyle(prominent: !canZap)).focused($focus, equals: .close)
                    }
                    .padding(.top, Theme.Space.s)
                }
                .frame(maxWidth: 760, alignment: .leading)
            }
        }
        .defaultFocus($focus, canZap ? .next : .close)
        // The player this takes the place of had focus, and took it along.
        .task { focus = canZap ? .next : .close }
        .onExitCommand(perform: close)
    }
    #else
    @Environment(\.openURL) private var openURL
    @State private var state: WebPage.LoadState = .loading
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.s) {
                CircleButton(systemImage: "xmark", label: "Close", action: close)
                Text(channel.name).font(Theme.Typeface.headline).foregroundStyle(Theme.Palette.fg).lineLimit(1)
                Spacer(minLength: Theme.Space.s)
                if canZap {
                    CircleButton(systemImage: "chevron.up", label: "Previous Channel", action: previous)
                    CircleButton(systemImage: "chevron.down", label: "Next Channel", action: next)
                }
                CircleButton(systemImage: "safari", label: "Open in Browser") { page.map { openURL($0) } }
                    .disabled(page == nil)
            }
            .padding(.horizontal, Theme.Space.m)
            .padding(.vertical, Theme.Space.xs)
            ZStack {
                Color.black
                if let page {
                    WebPage(page: page, state: $state) { openURL($0) }
                        .id("\(page.absoluteString)-\(attempt)")
                }
                if state == .loading { ProgressView().controlSize(.large).tint(Theme.Palette.spot).allowsHitTesting(false) }
                if state == .failed { failed }
            }
        }
        .background(Color.black.ignoresSafeArea())
        // The next channel starts afresh, whatever became of this one.
        .onChange(of: page) { state = .loading }
    }

    private var failed: some View {
        VStack(spacing: Theme.Space.m) {
            Text("This Page Didn't Open").font(Theme.Typeface.title).multilineTextAlignment(.center)
            Text("\(page?.host ?? "Its site") may be down, or may not allow being opened inside another app. Try it in your browser.")
                .font(Theme.Typeface.body)
                .foregroundStyle(Theme.Palette.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            HStack(spacing: Theme.Space.s) {
                Button("Open in Browser") { page.map { openURL($0) } }.buttonStyle(PlayerActionStyle(prominent: true))
                Button("Try Again") { state = .loading; attempt += 1 }.buttonStyle(PlayerActionStyle())
            }
        }
        .padding(Theme.Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
    }
    #endif
}

#if !os(tvOS)
/// The page itself.
private struct WebPage {
    enum LoadState { case loading, open, failed }

    let page: URL
    @Binding var state: LoadState
    let openInBrowser: (URL) -> Void

    @MainActor func makeView(_ coordinator: Coordinator) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        settings.preferences.javaScriptCanOpenWindowsAutomatically = false
        settings.preferences.isElementFullscreenEnabled = true
        #if os(iOS)
        settings.allowsInlineMediaPlayback = true
        #endif
        let view = WKWebView(frame: .zero, configuration: settings)
        view.navigationDelegate = coordinator
        view.uiDelegate = coordinator
        #if os(iOS)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.backgroundColor = .black
        #endif
        view.load(URLRequest(url: page, timeoutInterval: 20))
        return view
    }

    @MainActor static func takeDown(_ view: WKWebView) {
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.pauseAllMediaPlayback()
        // Its sound can outlast the view otherwise.
        view.loadHTMLString("", baseURL: nil)
    }

    @MainActor func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let parent: WebPage
        private var hasOpened = false

        init(_ parent: WebPage) { self.parent = parent }

        private func decide(_ url: URL, in view: WKWebView, isMainFrame: Bool, wasTapped: Bool) -> WebChannelRules.Decision {
            WebChannelRules.decide(url, site: hasOpened ? view.url ?? parent.page : parent.page, isMainFrame: isMainFrame, wasTapped: wasTapped, hasOpened: hasOpened)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, !action.shouldPerformDownload else { return .cancel }
            // A link for a new window has no frame yet; `createWebViewWith` decides about it.
            guard let frame = action.targetFrame else { return .allow }
            switch decide(url, in: webView, isMainFrame: frame.isMainFrame, wasTapped: action.navigationType == .linkActivated) {
            case .open: return .allow
            case .browser: parent.openInBrowser(url); return .cancel
            case .refuse: return .cancel
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            if response.isForMainFrame, let status = (response.response as? HTTPURLResponse)?.statusCode, status >= 400, !hasOpened { parent.state = .failed }
            // What can't be shown would be a download.
            return response.canShowMIMEType ? .allow : .cancel
        }

        /// Marquee never answers a page that asks for a name and password: none it has are this page's to know.
        func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust ? (.performDefaultHandling, nil) : (.rejectProtectionSpace, nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            hasOpened = true
            if parent.state == .loading { parent.state = .open }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { parent.state = .failed }

        private func failed(_ error: Error) {
            // One page giving way to the next, or a step refused above, isn't a failure once something is up.
            let code = (error as NSError).code
            if hasOpened || code == NSURLErrorCancelled { return }
            parent.state = .failed
        }

        /// A page opens no windows of its own. A link meant for one opens here when it is the same site's, or in the browser.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard action.navigationType == .linkActivated, let url = action.request.url else { return nil }
            switch decide(url, in: webView, isMainFrame: true, wasTapped: true) {
            case .open: webView.load(URLRequest(url: url))
            case .browser: parent.openInBrowser(url)
            case .refuse: break
            }
            return nil
        }

        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) { decisionHandler(.deny) }
    }
}

#if os(iOS)
extension WebPage: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeView(context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) {}
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) { takeDown(view) }
}
#else
extension WebPage: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeView(context.coordinator) }
    func updateNSView(_ view: WKWebView, context: Context) {}
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) { takeDown(view) }
}
#endif
#endif
