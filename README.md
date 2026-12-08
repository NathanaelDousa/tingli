# Tingli 听力

**Learn Mandarin Chinese from any YouTube or Bilibili video, or your own video files.**
A free, open-source macOS app that adds live Mandarin subtitles with pinyin,
translations and word-by-word highlighting, plus a dictionary, flashcards and an AI teacher.

*Tingli (听力, tīnglì) means "listening comprehension".*

Paste or drop a YouTube or Bilibili link, or open a video or audio file from your
Mac, and watch with automatic Mandarin subtitles and:

- word-by-word highlighting in time with the video
- pinyin colored by tone (1 red, 2 orange, 3 green, 4 blue, neutral grey)
- on-device line translations (Apple Translation)
- a real dictionary (CC-CEDICT) on every word: all readings, measure words, HSK
  level, a breakdown of each character into its parts, and animated stroke order
- known-word tracking: words you don't know yet are underlined, and each video
  shows how much of it you already know ("% known"); start from any HSK level
- flashcards from saved words (spaced repetition, SM-2), each replaying the clip
  where you heard the word; export to Anki (Study menu)
- practice modes: loop a line (L), pause after every line (P), 0.5×–1.5× speed
- shadowing (S): record yourself saying a line and see your pitch on each
  syllable drawn over the shape its tone should have
- Continue watching: the start screen lists recent videos with thumbnails and picks up where you left off (right-click a card to start over or remove it)
- Discover ("Find videos for my level"): your teacher suggests searches from your level, interests and how much you understood in recent videos; the real YouTube/Bilibili results show in the app, "Pick for me" has the teacher choose the best ones on the page, and clicking any video opens it here
- AI Teacher (sidebar → Teacher, or "Why?" under a subtitle): explains the line, answers follow-up questions, quizzes you on saved words, checks your own sentences
- a Traditional characters toggle (繁)
- keys: Space play/pause, ← / → previous/next line, R replay line

YouTube and Bilibili videos play in their official embedded players. Nothing is
downloaded. A subtitle file next to a video file (same name, .srt or .vtt) is used
automatically.

## AI Teacher

Pick who answers in Settings (⌘,) → Teacher:

- **On this Mac** (default): Apple's on-device model. Free, private, offline; needs Apple Intelligence.
- **Claude, ChatGPT, Gemini, DeepSeek**: bring your own API key. Keys live in the macOS Keychain and go only to that company. The model list is fetched live from the provider.

Every chat is saved on this Mac (`~/Library/Application Support/Tingli/Teacher Chats/`), one per video; reopening a video brings its chat back, and the clock button in the Teacher tab lists past chats. A line that was already explained (with the same style) is shown again for free instead of asking the AI again; "Ask again" gets a fresh answer.

macOS may ask once for permission to read a key from the Keychain: choose **Always Allow**. Settings → Permissions lists everything the app asks macOS for (Keychain, microphone, system audio recording, Apple Intelligence), with their status and a shortcut to change each one.

Logging in with a consumer subscription (Claude Pro, ChatGPT Plus…) isn't supported: those accounts don't allow third-party apps, and reusing their sessions can get an account banned.

### Teacher styles

A style is a personality for the teacher: eleven are built in (from a patient beginner coach to pronunciation, characters, culture, travel and business Chinese), and you can make your own (Settings → Styles). Styles are small JSON files with the `.teacher` extension, so you can share them; double-clicking one (or Study → Install Teacher Style…) shows its full instructions before installing.

```json
{
  "name": "Kung-fu master",
  "emoji": "🥋",
  "summary": "Teaches with proverbs (成语).",
  "instructions": "Speak like a calm kung-fu master. Tie each lesson to a fitting 成语…",
  "author": "you",
  "version": 1
}
```

Only `name` and `instructions` (up to 4,000 characters) are required. Installed styles live in `~/Library/Application Support/Tingli/Teacher Styles/`.

## Automatic subtitles and how they stay in sync

Subtitles are made on your Mac from the video's audio with Apple's on-device
speech recognition (SpeechAnalyzer, Mandarin model downloaded once).

1. When you open a video, a hidden second copy of the player starts playing it
   at 2x speed, ahead of you. Its sound is captured with a Core Audio process tap
   that also silences it, so you never hear it. Only that hidden player's audio
   is captured; other apps are never touched.
2. Every few milliseconds the hidden player reports its position. Each report
   pins "audio captured so far" to "video time", and every recognised character
   is converted through those pins. Words therefore get the time they are actually
   spoken in the video, through speed changes, buffering and ads.
3. Because it runs at 2x, the transcript stays ahead of you. If you catch up
   (right after opening, or after jumping somewhere new), playback pauses with
   "Subtitles are catching up…" until it is a few seconds ahead, like buffering.
4. Transcripts are saved in `~/Library/Application Support/Tingli/Transcripts`,
   so a video is only transcribed once. Jumping ahead starts listening from there.
5. If timing ever feels off for a video, nudge it with the −/+ Sync control
   (double-click to reset).

You can still use an .srt/.vtt file instead (the file icon next to "Auto subtitles").

The first time, macOS asks for permission to record audio for Tingli. Builds
are signed with a local certificate so that answer sticks across rebuilds: run
`scripts/setup_signing.sh` once on a new Mac (it keeps everything in `signing/`,
which is git-ignored, and never touches your login keychain).

## Install

Download `Tingli-<version>.dmg` from the [Releases](https://github.com/NathanaelDousa/tingli/releases)
page, open it and drag **Tingli** onto **Applications**. It needs macOS 26 or later on an
Apple silicon Mac.

Tingli isn't notarized by Apple yet, so the first launch is blocked. Open it once, then go to
**System Settings → Privacy & Security**, scroll down and click **Open Anyway**. After that it
opens normally.

## Build and run

Needs macOS 26 or later and the Xcode Command Line Tools (`xcode-select --install`);
full Xcode is not required. The free on-device AI teacher needs a Mac with Apple Intelligence.

```bash
git clone https://github.com/NathanaelDousa/tingli.git
cd tingli
scripts/setup_signing.sh   # once: a local signing certificate, so macOS remembers permissions
```

```bash
./build.sh
open build/Tingli.app
```

To package an installer, `scripts/make_dmg.sh` builds the app and writes
`build/Tingli-<version>.dmg` (the version comes from `Resources/Info.plist`).

For development, preload a video and subtitles:

```bash
open build/Tingli.app --args --video <youtube-link> --subtitles "$PWD/samples/demo.srt"
```

## Translations

Translations run on-device. The first time, macOS needs the Chinese (Simplified)
language pack: System Settings › General › Language & Region › Translation Languages.

## Layout

- `Sources/Tingli/Media.swift`: YouTube / Bilibili / file media, link parsing, the Bilibili player bridge
- `Sources/Tingli/MediaPlayer.swift`: the players (web or AVPlayer) behind one `PlayerController`
- `Sources/Tingli/Learning/`: dictionary, known words and flashcards, shadowing
- `Sources/Tingli/Learning/AI/`: AI providers, the teacher, teacher styles
- `Sources/Tingli/Views/`: subtitles and word card, stroke order, practice sheets, settings
- `data/app/`: dictionary data built by `scripts/build_data.py` (licenses in `data/LICENSES.md`)
- `Sources/Tingli/ChineseText.swift`: word segmentation, pinyin, tones, word timing
- `Sources/Tingli/Subtitles.swift`: .srt / .vtt parser (bilingual files supported)
- `Sources/Tingli/StudySession.swift`: state, sync/buffering logic, translation, saved words
- `Sources/Tingli/Transcription/`: hidden transcriber (`TranscriberHelper`), audio tap,
  audio-to-video timeline, line building and transcript cache

To test the transcriber alone: `build/Tingli.app/Contents/MacOS/Tingli --transcribe-test <link or file> [from] [rate]`
(set `TINGLI_DEBUG=1` to print captured audio levels). To measure a recording's
pitch per syllable: `... --tone-test <audio file> <chinese line>`.
- `Sources/Tingli/StudyView.swift`, `WelcomeView.swift`: the screens

Note: the project uses `LocalState` instead of SwiftUI's `@State`, because the
`@State` macro plugin ships only with full Xcode.

## Contributing

Ideas, bug reports and pull requests are welcome: open an issue first for bigger changes.
Teacher styles (`.teacher` files) are an easy way to contribute without writing Swift.

## License

Tingli's code is licensed under the [GNU General Public License v3.0](LICENSE).
The bundled dictionary and character data keep their own licenses, listed in
[data/LICENSES.md](data/LICENSES.md) (CC-CEDICT, complete-hsk-vocabulary, Make Me a Hanzi).

Tingli is not affiliated with YouTube, Bilibili, Apple, Anthropic, OpenAI, Google or DeepSeek.
Videos play in the sites' own embedded players and are never downloaded.

