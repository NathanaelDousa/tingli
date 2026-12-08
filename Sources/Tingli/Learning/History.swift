import Foundation
import AVFoundation
import AppKit

/// A video you watched recently, so you can pick up where you left off.
struct RecentVideo: Codable, Identifiable, Hashable {
    var key: String              // Media.key
    var title: String
    var thumbnail: URL?
    var position: Double = 0     // seconds
    var duration: Double = 0
    var watchedAt = Date()
    /// Share of the video's words you knew (0…1), once there were enough subtitles to tell.
    var understood: Double?

    var id: String { key }
    var media: Media? { Media(key: key) }
    var progress: Double { duration > 0 ? min(1, position / duration) : 0 }

    var source: String {
        switch media {
        case .youtube: return "YouTube"
        case .bilibili: return "Bilibili"
        case .file: return "File"
        case nil: return ""
        }
    }
}

@MainActor
final class VideoHistory: ObservableObject {
    @Published private(set) var videos: [RecentVideo] = []
    private static let defaultsKey = "recentVideos"
    private static let limit = 20

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([RecentVideo].self, from: data) {
            videos = saved.filter { $0.media != nil }
        }
        // macOS may clear Caches: make thumbnails of video files again if they're gone.
        for video in videos {
            if let url = video.thumbnail, url.isFileURL, !FileManager.default.fileExists(atPath: url.path),
               let media = video.media {
                if let i = videos.firstIndex(where: { $0.key == video.key }) { videos[i].thumbnail = nil }
                Task { await fetchDetails(for: media) }
            }
        }
    }

    func position(for media: Media) -> Double? {
        videos.first { $0.key == media.key }.map(\.position)
    }

    /// Puts the video at the top of the list and fetches its title and picture.
    func opened(_ media: Media) {
        var entry = videos.first { $0.key == media.key } ?? RecentVideo(key: media.key, title: media.displayName)
        entry.watchedAt = Date()
        videos.removeAll { $0.key == media.key }
        videos.insert(entry, at: 0)
        videos = Array(videos.prefix(Self.limit))
        persist()
        if entry.thumbnail == nil || entry.title == media.displayName {
            Task { await fetchDetails(for: media) }
        }
    }

    func update(_ media: Media, position: Double, duration: Double) {
        guard let i = videos.firstIndex(where: { $0.key == media.key }) else { return }
        // Near the end counts as finished: start from the top next time.
        // (the last 15 seconds, or the last 10% of a short clip).
        let finished = duration > 0 && duration - position < min(15, duration * 0.1)
        videos[i].position = finished ? 0 : position
        if duration > 0 { videos[i].duration = duration }
        persist()
    }

    func setUnderstood(_ media: Media, _ share: Double?) {
        guard let share, let i = videos.firstIndex(where: { $0.key == media.key }),
              videos[i].understood.map({ abs($0 - share) > 0.005 }) ?? true else { return }
        videos[i].understood = share
        persist()
    }

    func remove(_ video: RecentVideo) {
        videos.removeAll { $0.key == video.key }
        persist()
    }

    func clear() {
        videos = []
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(videos) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    // MARK: Titles and thumbnails

    private func fetchDetails(for media: Media) async {
        var title: String?
        var thumbnail: URL?
        switch media {
        case .youtube(let id):
            thumbnail = URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")
            var components = URLComponents(string: "https://www.youtube.com/oembed")!
            components.queryItems = [.init(name: "url", value: "https://www.youtube.com/watch?v=\(id)"),
                                     .init(name: "format", value: "json")]
            if let json = await Self.json(components.url!) { title = json["title"] as? String }
        case .bilibili:
            return  // the player page sends these (see setDetails), as Bilibili blocks outside requests
        case .file(let url):
            thumbnail = await Self.fileThumbnail(url, name: media.cacheName)
        }
        setDetails(media, title: title, thumbnail: thumbnail)
    }

    func setDetails(_ media: Media, title: String?, thumbnail: URL?) {
        guard let i = videos.firstIndex(where: { $0.key == media.key }) else { return }
        if let title, !title.isEmpty { videos[i].title = title }
        if let thumbnail { videos[i].thumbnail = thumbnail }
        persist()
    }

    private static func json(_ url: URL) async -> [String: Any]? {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// A frame from a few seconds in, saved as a small JPEG in Caches.
    private static func fileThumbnail(_ url: URL, name: String) async -> URL? {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Tingli/Thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = folder.appendingPathComponent("\(name).jpg")
        if FileManager.default.fileExists(atPath: out.path) { return out }

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 180)
        guard let (image, _) = try? await generator.image(at: CMTime(seconds: 3, preferredTimescale: 600)) else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]),
              (try? data.write(to: out)) != nil else { return nil }
        return out
    }
}
