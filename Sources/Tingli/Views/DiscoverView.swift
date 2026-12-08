import SwiftUI
import WebKit

/// The real YouTube or Bilibili search page, shown in the app. Clicking a
/// video opens it in the study player instead of on the site.
@MainActor
final class DiscoverBrowser: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler, WKUIDelegate {
    let webView: WKWebView
    @Published private(set) var isLoading = false
    var onOpenVideo: ((String) -> Void)?

    /// Catches clicks on video links (YouTube changes pages without a real
    /// navigation, so the navigation delegate alone would miss them).
    private static let clickScript = """
    document.addEventListener('click', function (e) {
      var a = e.target.closest && e.target.closest('a[href]');
      if (!a) return;
      var h = a.href;
      if (/youtube\\.com\\/watch\\?v=|youtu\\.be\\/|bilibili\\.com\\/video\\/BV/.test(h)) {
        e.preventDefault(); e.stopPropagation();
        window.webkit.messageHandlers.discover.postMessage({ open: h });
      }
    }, true);
    """

    /// Lists the videos on the page: link, title and length when shown.
    private static let listScript = """
    (function () {
      var out = [], seen = {};
      document.querySelectorAll('a[href*="/watch?v="], a[href*="/video/BV"]').forEach(function (a) {
        var h = a.href, m = h.match(/[?&]v=([\\w-]{11})/) || h.match(/\\/video\\/(BV\\w+)/);
        if (!m) return;
        var id = m[1];
        if (!seen[id]) { seen[id] = { url: h.split('&')[0], title: '', duration: null }; out.push(seen[id]); }
        var inner = a.querySelector('[title]');
        var t = (a.getAttribute('title') || (inner && inner.getAttribute('title')) || a.textContent || '').trim().replace(/\\s+/g, ' ');
        var d = (a.textContent || '').match(/\\b\\d{1,2}:\\d{2}(?::\\d{2})?\\b/);
        if (d && !seen[id].duration) seen[id].duration = d[0];
        if (t.length > seen[id].title.length && t.length < 200 && !/^[\\d:\\s.万]+$/.test(t)) seen[id].title = t;
      });
      return JSON.stringify(out.filter(function (x) { return x.title.length > 3; }).slice(0, 24));
    })();
    """

    override init() {
        let config = WKWebViewConfiguration()
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Self.clickScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController = controller
        config.mediaTypesRequiringUserActionForPlayback = .all
        webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = WebPlayerView.safariUserAgent
        super.init()
        controller.add(self, name: "discover")
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    /// The page that was open when you left Discover.
    private(set) var lastURL: URL?

    func load(_ url: URL) { webView.load(URLRequest(url: url)) }

    /// Unloads the page while you watch: a live YouTube page in the background
    /// stops the study player from drawing its video.
    func suspend() {
        if let url = webView.url, url.scheme?.hasPrefix("http") == true { lastURL = url }
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }

    func listVideos() async -> [FoundVideo] {
        guard let json = try? await webView.evaluateJavaScript(Self.listScript) as? String,
              let videos = try? JSONDecoder().decode([FoundVideo].self, from: Data(json.utf8)) else { return [] }
        return videos
    }

    // Links that would open a new tab (Bilibili does this) load here instead.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            if Media.parse(url.absoluteString) != nil { onOpenVideo?(url.absoluteString) } else { webView.load(URLRequest(url: url)) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if navigationAction.targetFrame?.isMainFrame != false, let url = navigationAction.request.url,
           navigationAction.navigationType == .linkActivated, Media.parse(url.absoluteString) != nil {
            onOpenVideo?(url.absoluteString)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { isLoading = true }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { isLoading = false }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { isLoading = false }

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body as? [String: Any]
        guard let link = body?["open"] as? String else { return }
        MainActor.assumeIsolated { onOpenVideo?(link) }
    }
}

private struct BrowserView: NSViewRepresentable {
    let browser: DiscoverBrowser
    func makeNSView(context: Context) -> WKWebView { browser.webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct DiscoverView: View {
    @EnvironmentObject var session: StudySession
    @ObservedObject var discovery: Discovery
    @ObservedObject var browser: DiscoverBrowser
    @StateObject private var searchText = LocalState<String>("")
    @StateObject private var editingInterests = LocalState<Bool>(false)

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ideasRow
            HStack(spacing: 0) {
                BrowserView(browser: browser)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(alignment: .top) {
                        if browser.isLoading { ProgressView().controlSize(.small).padding(10) }
                    }
                    .padding([.leading, .bottom], 16)
                    .padding(.trailing, 12)
                picksPanel.frame(width: 320)
            }
        }
        .onDisappear { browser.suspend() }
        .onAppear {
            browser.onOpenVideo = { link in
                if session.openVideo(link) { session.showDiscover = false }
            }
            searchText.value = discovery.query
            if let last = browser.lastURL {
                browser.load(last)
            } else if discovery.query.isEmpty {
                browser.load(discovery.source.home)
            } else {
                search(discovery.query)
            }
            if discovery.ideas.isEmpty { discovery.suggestSearches() }
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { session.showDiscover = false } label: { Label("Back", systemImage: "chevron.left") }
                .buttonStyle(PillButtonStyle())
            Text("Discover").font(.system(size: 15, weight: .semibold))

            HStack(spacing: 4) {
                ForEach(DiscoverSource.allCases) { source in
                    let selected = discovery.source == source
                    Button {
                        discovery.source = source
                        if discovery.query.isEmpty { browser.load(source.home) } else { search(discovery.query) }
                    } label: {
                        Text(source.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(selected ? Theme.textPrimary : Theme.textFaint)
                            .padding(.horizontal, 12)
                            .frame(height: 26)
                            .background(Capsule().fill(selected ? Theme.panelRaised : .clear))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(Theme.panel))

            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.textFaint)
                TextField("Search \(discovery.source.name)…", text: $searchText.value)
                    .textFieldStyle(.plain)
                    .onSubmit { search(searchText.value) }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .frame(maxWidth: 360)
            .background(Capsule().fill(Theme.panelRaised))

            Spacer()

            Button { editingInterests.value.toggle() } label: {
                Label(discovery.interests.isEmpty ? "Add interests" : "Interests", systemImage: "heart")
            }
            .buttonStyle(PillButtonStyle())
            .help("Tell the teacher what you like, for better suggestions")
            .popover(isPresented: $editingInterests.value, arrowEdge: .bottom) { interestsEditor }
        }
        .padding(.leading, 76)
        .padding(.trailing, 16)
        .frame(height: 52)
    }

    private var interestsEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What do you like watching?").font(.system(size: 14, weight: .semibold))
            TextField("e.g. cooking, travel, football, video games, history", text: $discovery.interests, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Suggest new searches") {
                    editingInterests.value = false
                    discovery.suggestSearches()
                }
                .buttonStyle(PillButtonStyle(prominent: true))
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    private var ideasRow: some View {
        HStack(spacing: 8) {
            Label("For you", systemImage: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if discovery.thinkingIdeas {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("\(discovery.providerName) is finding searches for your level…")
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textFaint)
                    } else {
                        ForEach(discovery.ideas) { idea in
                            Button { search(idea.query) } label: { Text(idea.query) }
                                .buttonStyle(PillButtonStyle(prominent: idea.query == discovery.query))
                                .help(idea.why)
                        }
                    }
                }
            }
            Button { discovery.suggestSearches() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textSecondary)
                .disabled(discovery.thinkingIdeas)
                .help("New suggestions from your teacher (\(discovery.providerName))")
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .padding(.bottom, 6)
    }

    private var picksPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Teacher's picks").font(.system(size: 14, weight: .semibold))
            Text("Your teacher reads the results on the left and picks the videos that fit your level and interests.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                Task { discovery.pick(from: await browser.listVideos()) }
            } label: {
                HStack(spacing: 6) {
                    if discovery.thinkingPicks { ProgressView().controlSize(.mini) } else { Image(systemName: "wand.and.stars") }
                    Text(discovery.thinkingPicks ? "Picking…" : "Pick for me")
                }
            }
            .buttonStyle(PillButtonStyle(prominent: true))
            .disabled(discovery.thinkingPicks)

            if let problem = discovery.problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let query = discovery.picksFor, !discovery.picks.isEmpty {
                        Text("For “\(query)”").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                    }
                    ForEach(discovery.picks) { pick in
                        Button {
                            if session.openVideo(pick.url) { session.showDiscover = false }
                        } label: { PickCard(pick: pick) }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 0)
            Text("Uses \(discovery.providerName). Change it in Settings.")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textFaint)
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.panel))
        .padding([.trailing, .bottom], 16)
    }

    private func search(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        searchText.value = query
        discovery.query = query
        discovery.restorePicks()
        browser.load(discovery.source.searchURL(query))
    }
}

private struct PickCard: View {
    let pick: VideoPick

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(pick.title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(3)
                .multilineTextAlignment(.leading)
            Text(pick.reason)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(pick.difficulty.capitalized)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(color.opacity(0.25)))
                .foregroundStyle(color)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panelRaised))
        .contentShape(Rectangle())
    }

    private var color: Color {
        switch pick.difficulty {
        case let d where d.contains("easy"): return .green
        case let d where d.contains("challeng"): return .orange
        default: return Theme.accent
        }
    }
}
