import SwiftUI
import AppKit

struct WelcomeView: View {
    @EnvironmentObject var session: StudySession
    @ObservedObject var history: VideoHistory
    @StateObject private var link = LocalState<String>("")
    @StateObject private var isTargeted = LocalState<Bool>(false)
    @StateObject private var invalid = LocalState<Bool>(false)
    @FocusState private var fieldFocused: Bool

    var body: some View {
        let compact = !history.videos.isEmpty
        VStack(spacing: compact ? 20 : 28) {
            Spacer()

            VStack(spacing: 10) {
                Text("字")
                    .font(.system(size: 64, weight: .bold))
                    .foregroundStyle(Theme.accent)
                Text("Learn Mandarin from any video")
                    .font(.system(size: 30, weight: .semibold))
                Text("Drop in a YouTube or Bilibili link, or a video file. Watch with pinyin, translations and word-by-word highlighting.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.textSecondary)
            }

            dropZone

            HStack(spacing: 10) {
                TextField("Paste a YouTube or Bilibili link…", text: $link.value)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($fieldFocused)
                    .onSubmit(open)
                    .padding(.horizontal, 14)
                    .frame(height: 42)
                    .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(invalid.value ? Theme.accent : .clear))

                Button(action: open) {
                    Text("Watch")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 90, height: 42)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .disabled(link.value.isEmpty)
            }
            .frame(width: 560)

            Text(invalid.value ? "That doesn't look like a YouTube or Bilibili link, or a video file." : " ")
                .font(.system(size: 13))
                .foregroundStyle(Theme.accent)

            HStack(spacing: 18) {
                Button { session.showDiscover = true } label: {
                    Label("Find videos for my level", systemImage: "sparkles")
                }
                .buttonStyle(PillButtonStyle(prominent: true))
                Button("Open a video file from this Mac…") { VideoFilePicker.present(for: session) }
                    .buttonStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
            }

            if compact {
                RecentVideosRow(history: history)
                    .padding(.top, 8)
            }

            Spacer()
        }
        .padding(40)
        .onAppear(perform: pickUpClipboard)
    }

    private var dropZone: some View {
        RoundedRectangle(cornerRadius: 18)
            .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .foregroundStyle(isTargeted.value ? Theme.accent : Theme.textFaint)
            .background(RoundedRectangle(cornerRadius: 18).fill(isTargeted.value ? Theme.accent.opacity(0.08) : Theme.panel))
            .frame(width: 560, height: history.videos.isEmpty ? 200 : 130)
            .overlay {
                VStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 34, weight: .light))
                    Text("Drop a link or a video file here")
                        .font(.system(size: 16, weight: .medium))
                    Text("Drag a link from your browser's address bar, or a file from Finder")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                }
                .foregroundStyle(isTargeted.value ? Theme.accent : Theme.textPrimary)
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                return attempt(url.isFileURL ? url.path : url.absoluteString)
            } isTargeted: { isTargeted.value = $0 }
            .animation(.easeOut(duration: 0.15), value: isTargeted.value)
    }

    private func open() { attempt(link.value) }

    @discardableResult
    private func attempt(_ text: String) -> Bool {
        let ok = session.openVideo(text)
        invalid.value = !ok
        return ok
    }

    /// If a video link is already on the clipboard, put it in the field.
    private func pickUpClipboard() {
        if let text = NSPasteboard.general.string(forType: .string), text.count < 300,
           text.lowercased().contains("youtu") || text.lowercased().contains("bilibili") || text.lowercased().contains("b23.tv"),
           Media.parse(text) != nil || BilibiliLink.isShortLink(text) {
            link.value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

// MARK: - Recently watched

struct RecentVideosRow: View {
    @EnvironmentObject var session: StudySession
    @ObservedObject var history: VideoHistory

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Continue watching").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Clear") { history.clear() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textFaint)
                    .help("Forget all recently watched videos")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(history.videos) { video in
                        RecentVideoCard(video: video)
                            .onTapGesture { if let media = video.media { session.open(media) } }
                            .contextMenu {
                                Button("Start from the beginning") {
                                    if let media = video.media { session.open(media, at: 0) }
                                }
                                Button("Remove from history") { history.remove(video) }
                            }
                    }
                }
                .padding(.bottom, 4)
            }
        }
        .frame(maxWidth: 900)
    }
}

private struct RecentVideoCard: View {
    let video: RecentVideo
    @StateObject private var hovering = LocalState<Bool>(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                thumbnail
                    .frame(width: 176, height: 99)
                    .clipped()
                if video.progress > 0 {
                    GeometryReader { geo in
                        Rectangle().fill(Theme.accent)
                            .frame(width: geo.size.width * video.progress, height: 3)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
            .frame(width: 176, height: 99)
            .background(Theme.panelRaised)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(hovering.value ? Theme.accent : .clear, lineWidth: 2))

            Text(video.title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2, reservesSpace: true)
                .frame(width: 176, alignment: .leading)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textFaint)
        }
        .contentShape(Rectangle())
        .onHover { hovering.value = $0 }
        .help(video.title)
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let url = video.thumbnail {
            AsyncImage(url: url) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: { placeholder }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        Image(systemName: video.media?.isFile == true ? "film" : "play.rectangle")
            .font(.system(size: 26, weight: .light))
            .foregroundStyle(Theme.textFaint)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var subtitle: String {
        var parts = [video.source]
        if video.position > 5 { parts.append("at \(video.position.timestamp)") }
        parts.append(video.watchedAt.formatted(.relative(presentation: .named)))
        return parts.joined(separator: " · ")
    }
}
