import Foundation

enum YouTubeLink {
    /// Pulls the 11-character video id out of the common YouTube link shapes.
    static func videoID(from raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil { return text }
        guard let url = URL(string: text.hasPrefix("http") ? text : "https://\(text)"),
              let host = url.host?.lowercased() else { return nil }

        func valid(_ id: String?) -> String? {
            guard let id, id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil else { return nil }
            return id
        }

        if host.hasSuffix("youtu.be") {
            return valid(url.pathComponents.dropFirst().first)
        }
        guard host.contains("youtube.com") || host.contains("youtube-nocookie.com") else { return nil }
        if let v = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "v" })?.value {
            return valid(v)
        }
        let parts = url.pathComponents
        if let i = parts.firstIndex(where: { ["shorts", "embed", "live", "v"].contains($0) }), i + 1 < parts.count {
            return valid(parts[i + 1])
        }
        return nil
    }
}

