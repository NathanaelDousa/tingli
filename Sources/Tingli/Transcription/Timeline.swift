import Foundation

/// Maps "audio time" (seconds of audio captured so far) to "video time"
/// (the position in the YouTube video), so that every recognised word gets the
/// exact moment it is spoken in the video.
///
/// The player reports its position many times a second. Each report is stored
/// as an anchor: (audio captured so far, video position). A word's audio time
/// is converted by interpolating between the two anchors around it. This stays
/// right through playback-speed changes, buffering stalls and seeks, because
/// every stretch between two anchors is measured rather than assumed.
struct AudioVideoTimeline {
    struct Anchor { var audio: Double; var video: Double }
    private(set) var anchors: [Anchor] = []
    /// The playback rate the hidden player runs at (2× = twice as fast).
    let rate: Double

    init(rate: Double) { self.rate = rate }

    mutating func add(audio: Double, video: Double) {
        if let last = anchors.last, audio <= last.audio { return }
        anchors.append(Anchor(audio: audio, video: video))
    }

    /// The video time for a moment in the captured audio, or nil when the video
    /// wasn't playing normally then (buffering, an ad, a jump).
    func videoTime(atAudio t: Double) -> Double? {
        guard anchors.count >= 2 else { return nil }
        // Binary search for the last anchor at or before t.
        var low = 0, high = anchors.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if anchors[mid].audio <= t { low = mid } else { high = mid - 1 }
        }
        if t < anchors[0].audio { return nil }
        if low == anchors.count - 1 {
            // Past the newest anchor: extrapolate a short way at the playback rate.
            let a = anchors[low]
            guard t - a.audio < 1.0 else { return nil }
            return a.video + (t - a.audio) * rate
        }
        let a = anchors[low], b = anchors[low + 1]
        let audioSpan = b.audio - a.audio
        let videoSpan = b.video - a.video
        guard audioSpan > 0 else { return a.video }
        // A healthy stretch moves at roughly the playback rate. A stall (≈0) or
        // a jump (seek) means the audio there doesn't line up with the video.
        let speed = videoSpan / audioSpan
        guard speed > rate * 0.5, speed < rate * 1.6 else { return nil }
        return a.video + (t - a.audio) * speed
    }

    /// Drop anchors older than needed, keeping memory flat on long videos.
    mutating func trim(before audio: Double) {
        guard let index = anchors.firstIndex(where: { $0.audio >= audio }), index > 1 else { return }
        anchors.removeFirst(index - 1)
    }
}
