import Foundation
import CryptoKit

/// Something to watch: a YouTube video, a Bilibili video, or a file on this Mac.
enum Media: Hashable {
    case youtube(String)
    case bilibili(bvid: String, page: Int)
    case file(URL)

    static let videoFileExtensions: Set<String> = ["mp4", "m4v", "mov", "mp3", "m4a", "wav", "aac", "aiff", "caf"]

    /// Recognises a YouTube or Bilibili link, or a media file path/URL.
    static func parse(_ raw: String) -> Media? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: text), url.isFileURL { return fileMedia(url) }
        if text.hasPrefix("/"), FileManager.default.fileExists(atPath: text) { return fileMedia(URL(fileURLWithPath: text)) }
        if let id = YouTubeLink.videoID(from: text) { return .youtube(id) }
        if let bili = BilibiliLink.parse(text) { return bili }
        return nil
    }

    private static func fileMedia(_ url: URL) -> Media? {
        videoFileExtensions.contains(url.pathExtension.lowercased()) ? .file(url) : nil
    }

    /// A stable, reversible string for this media (saved words, cache).
    /// YouTube keeps the bare id so earlier caches and saved words still match.
    var key: String {
        switch self {
        case .youtube(let id): return id
        case .bilibili(let bvid, let page): return "bili:\(bvid):\(page)"
        case .file(let url): return "file:\(url.path)"
        }
    }

    init?(key: String) {
        if key.hasPrefix("file:") {
            self = .file(URL(fileURLWithPath: String(key.dropFirst(5))))
        } else if key.hasPrefix("bili:") {
            let parts = key.split(separator: ":")
            guard parts.count == 3, let page = Int(parts[2]) else { return nil }
            self = .bilibili(bvid: String(parts[1]), page: page)
        } else if !key.isEmpty {
            self = .youtube(key)
        } else {
            return nil
        }
    }

    /// File name for the transcript cache.
    var cacheName: String {
        switch self {
        case .youtube(let id): return id
        case .bilibili(let bvid, let page): return "bili-\(bvid)-\(page)"
        case .file(let url):
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let digest = SHA256.hash(data: Data("\(url.path)|\(size)".utf8))
            return "file-" + digest.prefix(10).map { String(format: "%02x", $0) }.joined()
        }
    }

    var isFile: Bool { if case .file = self { return true } else { return false } }

    var displayName: String {
        switch self {
        case .youtube: return "YouTube"
        case .bilibili(let bvid, _): return bvid
        case .file(let url): return url.deletingPathExtension().lastPathComponent
        }
    }

    /// Arguments that tell the transcriber helper what to play.
    var helperArguments: [String] {
        switch self {
        case .youtube(let id): return ["--transcribe", id, "--source", "youtube"]
        case .bilibili(let bvid, let page): return ["--transcribe", "\(bvid):\(page)", "--source", "bilibili"]
        case .file(let url): return ["--transcribe", url.path, "--source", "file"]
        }
    }
}

enum BilibiliLink {
    /// bilibili.com/video/BV…(?p=2), m.bilibili.com, or a bare BV id.
    static func parse(_ text: String) -> Media? {
        guard let range = text.range(of: "BV[0-9A-Za-z]{10}", options: .regularExpression) else { return nil }
        let lower = text.lowercased()
        guard lower.contains("bilibili") || text.hasPrefix("BV") else { return nil }
        let bvid = String(text[range])
        var page = 1
        if let comps = URLComponents(string: text), let p = comps.queryItems?.first(where: { $0.name == "p" })?.value,
           let n = Int(p), n > 0 {
            page = n
        }
        return .bilibili(bvid: bvid, page: page)
    }

    static func isShortLink(_ text: String) -> Bool {
        text.lowercased().contains("b23.tv/")
    }

    /// b23.tv short links redirect to the full video page.
    static func resolveShortLink(_ text: String) async -> Media? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed.hasPrefix("http") ? trimmed : "https://\(trimmed)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let final = response.url?.absoluteString else { return nil }
        return parse(final)
    }

    /// The official embeddable player page.
    static func playerURL(bvid: String, page: Int, start: Double = 0) -> URL {
        var c = URLComponents(string: "https://player.bilibili.com/player.html")!
        c.queryItems = [
            .init(name: "bvid", value: bvid), .init(name: "page", value: String(page)),
            .init(name: "autoplay", value: "0"), .init(name: "danmaku", value: "0"),
            .init(name: "high_quality", value: "1"), .init(name: "t", value: String(Int(start))),
        ]
        return c.url!
    }

    /// Injected into the Bilibili player page: exposes the page's <video> through
    /// a small object named `tp` with the same methods as YouTube's player, and
    /// reports time and state the same way.
    static let bridgeScript = """
    (function () {
      if (window.tp) return;
      function post(m) { try { window.webkit.messageHandlers.player.postMessage(m); } catch (e) {} }
      var v = null, readySent = false;
      function state() { if (!v) return -1; if (v.ended) return 0; if (v.paused) return 2; if (v.readyState < 3) return 3; return 1; }
      window.tp = {
        playVideo: function () { if (v) { var p = v.play(); if (p && p.catch) p.catch(function () {}); } },
        pauseVideo: function () { if (v) v.pause(); },
        seekTo: function (t) { if (v) v.currentTime = t; },
        setPlaybackRate: function (r) { if (v) v.playbackRate = r; },
        getPlaybackRate: function () { return v ? v.playbackRate : 1; },
        getCurrentTime: function () { return v ? v.currentTime : 0; },
        getDuration: function () { return v ? v.duration : 0; },
        getPlayerState: state,
        setVolume: function (x) { if (v) v.volume = Math.max(0, Math.min(1, x / 100)); },
        unMute: function () { if (v) v.muted = false; },
        mute: function () { if (v) v.muted = true; }
      };
      function ready() {
        if (readySent || !v) return;
        readySent = true;
        post({ type: 'ready', duration: v.duration || 0 });
        meta();
      }
      // The video's title and cover, for the recently-watched list. Asked from
      // inside the page, because Bilibili refuses requests from outside a browser.
      function meta() {
        var q = new URLSearchParams(location.search), bvid = q.get('bvid');
        function fromPage() {
          var el = document.querySelector('[class*="top-title"], [class*="video-title"]');
          var t = el && el.textContent.trim();
          if (t) post({ type: 'meta', title: t });
        }
        if (!bvid) return fromPage();
        fetch('https://api.bilibili.com/x/web-interface/view?bvid=' + encodeURIComponent(bvid), { credentials: 'include' })
          .then(function (r) { return r.json(); })
          .then(function (j) {
            var d = j && j.data;
            if (!d) return fromPage();
            var page = parseInt(q.get('page') || '1', 10), title = d.title;
            if (page > 1 && d.pages && d.pages[page - 1]) title += ' · P' + page + ' ' + d.pages[page - 1].part;
            post({ type: 'meta', title: title, thumbnail: d.pic || '' });
          })
          .catch(fromPage);
      }
      function attach() {
        var nv = document.querySelector('video');
        if (!nv || nv === v) return;
        v = nv;
        ['play', 'playing', 'pause', 'ended', 'waiting'].forEach(function (name) {
          v.addEventListener(name, function () { post({ type: 'state', state: state() }); });
        });
        v.addEventListener('error', function () { post({ type: 'error', code: -1 }); });
        if (v.readyState >= 1) ready(); else v.addEventListener('loadedmetadata', ready);
      }
      setInterval(function () {
        attach();
        if (v) post({ type: 'time', t: v.currentTime, d: v.duration || 0, state: state(), rate: v.playbackRate });
      }, 50);
    })();
    """
}
