<p align="center">
  <img src="docs/assets/icon.png" width="128" alt="Tingli icon">
</p>

<h1 align="center">Tingli 听力</h1>

<p align="center">
  <b>Learn Mandarin from the videos you actually want to watch.</b><br>
  Live subtitles with pinyin, a dictionary on every word and an AI teacher, for YouTube, Bilibili and your own files.
</p>

<p align="center">
  <a href="https://github.com/NathanaelDousa/tingli/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/NathanaelDousa/tingli?style=flat-square&color=e8524a"></a>
  <a href="https://github.com/NathanaelDousa/tingli/releases"><img alt="Downloads" src="https://img.shields.io/github/downloads/NathanaelDousa/tingli/total?style=flat-square&color=e8524a"></a>
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-black?style=flat-square&logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI-F05138?style=flat-square&logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="License: GPL-3.0" src="https://img.shields.io/github/license/NathanaelDousa/tingli?style=flat-square&color=blue"></a>
  <a href="https://github.com/NathanaelDousa/tingli/stargazers"><img alt="Stars" src="https://img.shields.io/github/stars/NathanaelDousa/tingli?style=flat-square"></a>
</p>

<p align="center">
  <a href="https://github.com/NathanaelDousa/tingli/releases/latest"><b>Download for Mac</b></a> ·
  <a href="#features">Features</a> ·
  <a href="#ai-teacher">AI Teacher</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="#contributing">Contributing</a>
</p>

<p align="center">
  <img src="docs/assets/study.jpg" alt="Tingli playing a YouTube video with pinyin over every word, an English translation and the full transcript">
</p>

---

Tingli (听力, *tīnglì*, "listening comprehension") turns any Chinese video into a lesson. Paste a YouTube or Bilibili link, or drop in a video from your Mac, and it writes Mandarin subtitles on the fly, right on your Mac, with every word timed, colored by tone and one click away from its full dictionary entry. Free and open source. No account, no tracking, and nothing is downloaded.

## Install

1. Download **`Tingli-<version>.dmg`** from the [latest release](https://github.com/NathanaelDousa/tingli/releases/latest).
2. Open it and drag **Tingli** onto **Applications**.
3. Tingli isn't notarized by Apple yet, so the first launch is blocked: open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.

Needs macOS 26 or later on an Apple silicon Mac.

## Features

- **Subtitles for any video.** Apple's on-device speech recognition writes them as you watch, even when the video has none. Every word is highlighted in time with the speaker.
- **Pinyin in tone colors.** 1 red, 2 orange, 3 green, 4 blue, neutral grey, plus a Traditional characters toggle (繁).
- **A real dictionary on every word.** All readings, measure words and HSK level from CC-CEDICT, each character split into its parts, and animated stroke order.
- **Know what you know.** Words you haven't learned yet are underlined, and every video shows how much of it you already understand.
- **Flashcards that replay the moment.** Saved words become spaced-repetition cards (SM-2) that replay the clip where you heard them. Export to Anki.
- **Practice like a pro.** Loop a line, pause after every line, slow down to 0.5×, and shadow: record yourself and see your pitch drawn over each tone.
- **An AI teacher next to the video.** Ask "Why?" under any line. It explains grammar, answers questions, quizzes you and checks your sentences, in 11 teaching styles.
- **Videos at your level.** Discover suggests searches from your level and interests, and "Pick for me" chooses the best videos on the page.
- **Continue watching.** Pick up any video exactly where you left off.

<table>
  <tr>
    <td width="50%"><img src="docs/assets/welcome.jpg" alt="Start screen with Continue watching"></td>
    <td width="50%"><img src="docs/assets/discover.jpg" alt="Discover: AI-suggested searches and YouTube results"></td>
  </tr>
  <tr>
    <td align="center"><b>Drop in any link</b> and pick up where you left off</td>
    <td align="center"><b>Discover</b> videos that fit your level</td>
  </tr>
</table>

YouTube and Bilibili videos play in their official embedded players and are never downloaded. A subtitle file next to a video file (same name, .srt or .vtt) is used automatically.

## AI Teacher

<p align="center">
  <img src="docs/assets/teacher.jpg" alt="The AI teacher breaking down a subtitle line word by word, with grammar patterns and example sentences">
</p>

Press **Why?** under any subtitle and the teacher breaks the line down: each word with pinyin, the grammar patterns, example sentences and a tip to try yourself. Then keep the conversation going, ask for a quiz on your saved words, or have it check your own sentences.

Pick who answers in Settings (⌘,) → Teacher:

- **On this Mac** (default): Apple's on-device model. Free, private, offline; needs Apple Intelligence.
- **Claude, ChatGPT, Gemini, DeepSeek**: bring your own API key. Keys live in the macOS Keychain and go only to that company. The model list is fetched live from the provider.

Every chat is saved on this Mac (`~/Library/Application Support/Tingli/Teacher Chats/`), one per video; reopening a video brings its chat back, and the clock button in the Teacher tab lists past chats. A line that was already explained (with the same style) is shown again for free instead of asking the AI again; "Ask again" gets a fresh answer.

macOS may ask once for permission to read a key from the Keychain: choose **Always Allow**. Settings → Permissions lists everything the app asks macOS for (Keychain, microphone, system audio recording, Apple Intelligence), with their status and a shortcut to change each one.

Logging in with a consumer subscription (Claude Pro, ChatGPT Plus…) isn't supported: those accounts don't allow third-party apps, and reusing their sessions can get an account banned.

### Teacher styles

<img src="docs/assets/styles.jpg" align="right" width="320" alt="The eleven built-in teacher styles">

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

## Build from source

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
- `Sources/Tingli/StudyView.swift`, `WelcomeView.swift`: the screens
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

Note: the project uses `LocalState` instead of SwiftUI's `@State`, because the
`@State` macro plugin ships only with full Xcode.

## Contributing

Ideas, bug reports and pull requests are welcome. For bigger changes, open an [issue](https://github.com/NathanaelDousa/tingli/issues) first so we can talk it through.

No Swift needed to help: a new **teacher style** is a single `.teacher` file (see [Teacher styles](#teacher-styles)), and bug reports with a link to the video help a lot.

If Tingli helps you learn, a ⭐ helps other learners find it.

## License

Tingli's code is licensed under the [GNU General Public License v3.0](LICENSE).
The bundled dictionary and character data keep their own licenses, listed in
[data/LICENSES.md](data/LICENSES.md) (CC-CEDICT, complete-hsk-vocabulary, Make Me a Hanzi).

Tingli is not affiliated with YouTube, Bilibili, Apple, Anthropic, OpenAI, Google or DeepSeek.
Videos play in the sites' own embedded players and are never downloaded.

