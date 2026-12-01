# StreamSpike

StreamSpike: a native macOS 14+ app in SwiftUI. It downloads a stream's chat and transcript
(YouTube, Twitch), finds chat activity spikes, and shows them next to what the streamer
said. It runs on this Mac only, with a local SwiftData database and no server.

## How it works

- `StreamSpikeKit/Ingestion/` has the `ChatSource` and `TranscriptSource` protocols, the VOD sources
  (`ChatDownloaderSource`, `YouTubeTranscriptAPISource`, `YtDlpCaptionSource`, `WhisperTranscriptSource`,
  `FallbackTranscriptSource`), and `IngestionPlanner`, which picks sources per platform and mode.
  `IngestionPlanner.plan(mode: .live)` picks the live sources (`LiveChatSources.swift`, `LiveWhisperSource.swift`):
  Twitch IRC over a WebSocket, YouTube through chat_downloader then yt-dlp's live chat, and live Whisper on
  20 s ffmpeg chunks. Kick is not supported: its recordings have no chat replay these tools can read, and its
  live chat now needs an authenticated realtime API.
  Live times count from `startedAt` (when monitoring began), so live links and exports carry no video time.
- `SpikeDetector` buckets chat (`Accumulator` adds only new messages on a live run), computes a rolling Z-score on single and paired buckets against a baseline that caps earlier spikes, and merges neighbouring flagged buckets.
  Live YouTube chat runs inside `ReconnectingChatSource` and live Whisper restarts ffmpeg itself, so a dropped connection does not end a run.
  Twitch chat (`WebSocketLoop`) reconnects after a close and after 6 minutes of silence. Twitch chat never ends by itself, so a Twitch run completes when live Whisper reports "The stream ended".
  `TranscriptPairing` attaches the T-30 s to T+15 s transcript window.
- Live spike notifications: `SpikeAnnouncer` (Kit) picks a settled spike at most once per 45 s; `SpikeNotifier.swift` rings it and a click opens it.
  Off in test and snapshot runs (`APP_STORE` set), where `SpikeNotifier.posted` only counts.
  To see the real banner on a /tmp store: `APP_STORE=/tmp/x.store APP_SEED=1 APP_NOTIFY=1 APP_NOTIFY_DEMO=1`, started with `open -n --env ...`, rings the top sample spike. Toggle: Settings > Detection > Live monitoring.
- `ProcessRunner` runs every command line tool off the main thread and kills it when the task is cancelled.
- `StreamSession` (SwiftData) stores chat, transcript, and spikes as compressed blobs (`SessionCodec`).
  A live run autosaves every 30 s: only the new chat, as a `ChatChunk`. The final save, and recovery at launch after a crash, fold the chunks back into `chatData`.
- `AppModel` (Analysis.swift) runs the pipeline; `SessionRuntime` is what the screen reads while it fills.
- `ModelDownloader` (Kit) downloads the Whisper model, checks its size and ggml header, and only then replaces the file.
  `ModelDownloadState` drives the Download Model button in Settings > Dependencies and in the missing-tools banner.
  `APP_SNAPSHOT_NO_MODEL=1 tools/snap.sh` shows the screens with the model missing.
- Tool paths and detection settings: `AppSettings`, edited in Settings (Command-Comma).
- `SELFTEST_ONLINE=<vod link> tools/selftest.sh` also runs the real installed tools on the start of one VOD.
- `SELFTEST_TWITCH_END=1` also checks that a Twitch run finishes when the audio stops (needs the network for the chat socket).

## Layout

- `Sources/StreamSpike/` the app. `App.swift` has the window, menus, and the database location.
- `Sources/StreamSpikeKit/` rules and data logic with no SwiftUI. Tests in `Tests/StreamSpikeKitTests/`.
- `Package.swift` a Swift package. There is no Xcode project.
- `build.sh` builds, signs, and installs `~/Applications/StreamSpike.app`.
- `Icon/AppIcon.icon` the app icon, an Icon Composer file (JSON plus SVG layers). `build.sh` compiles it with `tools/make_icon.sh`; `tools/icon_review.sh` renders every look into one PNG.
- `docs/` the brief, the screen index, and the user stories, when they exist.

## Build and check

- Build and install: `./build.sh`. Add `--open` to restart the app with the new build. The build shows warnings; fix them.
- Unit tests: `swift test --scratch-path ~/Library/Developer/StreamSpike/test-build`.
- Self-test (the app's real functions on a /tmp store): `tools/selftest.sh`. Exit 0 when every check passes. Add a check for every story with logic in `SelfTest.swift`.
- After every UI change, take snapshots with sample data and look at them: `tools/snap.sh`.
  It writes `/tmp/StreamSpike-shots/<page>-light.png` and `-dark.png` for every sidebar page, and `settings-<tab>-light.png` and `-dark.png` for every Settings tab, then quits. `APP_SNAPSHOT_PAGES=all,settings tools/snap.sh` limits the pages.
  For a panel, sheet, or popover, add a capture to `Snapshot.swift` like the Settings loop.
- Snapshots, seed data, and the self-test refuse to run without `APP_STORE` in /tmp.
- Never test against the real database in `~/Library/Application Support/StreamSpike/`.
- Then check the grid: `tools/grid-lint.sh` and `swift tools/check-layout.swift /tmp/StreamSpike-shots/*-layout.json`. Both print PASS.
- A change is done when the build has no errors, the grid checks pass, and you looked at the light and dark snapshots.

## Design rules

- Use Apple's controls and system styles. Only the accent color is custom: `UI/Theme.swift` (`ThemeStore.defaultID`). People change it, and light or dark mode, in Settings > Appearance.
- Views use `.tint`, `Palette.accent`, `Palette.accentText` (accent-colored text), and `Palette.onAccent` (text on an accent fill). Never hard-code colors, radii, or durations in views.
- Compare accents: add `APP_ACCENT=<id>` to the snapshot command.
- Spacing comes from `Space` in `UI/Grid.swift`, on a 4 pt grid. Mark custom pages and cards with `.gridArea` and `.gridProbe`.
- Windows open calm: `.noInitialFocus()` on every window and sheet (no focus ring or selected text on open), `.fitsContent()` on sheets and Settings tabs (no scroll bar with nothing to scroll). System scroll bars. Both in `UI/WindowBehavior.swift`.
- Settings: one tab per topic in `SettingsView.swift`, one grouped Form per tab. Add a case to `SettingsTab` for a new tab.
- Window chrome (title bar, toolbar, sidebar, menus, sheets) stays system. Buttons use system styles, like `.borderedProminent`.
- Colors: `.primary`, `.secondary`, `.tint`, and system colors. Never fixed grays or white for text.
- Every action has a menu bar item and a keyboard shortcut.
- `Label` for icon and text pairs. SF Symbols for icons.
- `ContentUnavailableView` for empty states.
- Liquid Glass belongs to floating controls only, never to content.

## Skills

The bama plugin has a skill for each step: `mac-design` (design rules),
`design-system` (accent and tokens), `layout-grid`, `ux-design`,
`swift-swiftui`, `os-integrations`, `performance`, `build-and-verify`,
`test-mac-app`, `app-icon`, `user-stories`, and `improve-loop`. Use them.

## Git

- Commit after each working change, with a message that says what the user can now do.
