<img src="docs/clio-icon.png" width="96" alt="Clio">

# Clio

Native macOS dictation. Hold a key, speak, and the text lands in whatever app
you were typing in. Entirely offline — Whisper runs on this Mac, and nothing
leaves it.

A menu bar app: no Dock icon, no window. Hold the shortcut, a small pill shows
the level while you talk, and on release the transcript is pasted into the
frontmost app. Models are downloaded once and run on the Apple Neural Engine.

It also takes meeting notes. Start them from the menu — named after the
calendar event that is on — or accept the offer Clio makes when a call app
opens its microphone. Your microphone is "Me" and the call's audio is
"Others", transcribed as the meeting goes into one Markdown file per meeting
in `~/Documents/Clio Meetings`, with your own notes and a summary written on
this Mac — by Apple Intelligence on macOS 26, or by a larger model downloaded
once in Settings ▸ Model, which also summarizes any earlier meeting again.
"Open Clio…" in the menu shows them all — searchable, editable, with recent
dictations alongside.

And it shows the day: a card with today's calendar, as a list or a timeline,
from "Show Day View" in the menu — and, where Settings ▸ Day View says so,
when the Mac starts or wakes and a few minutes before each meeting.

With the speaker models installed (Settings ▸ Model ▸ Speakers, 17 MB), the
others on a call are told apart — "Speaker 1", "Speaker 2" — and named where
the conversation or an earlier meeting says who they are; click a name in a
transcript to set it yourself. Two things are kept for that, and both stay
on this Mac. The call's audio is written to a temporary file and deleted the
moment the meeting ends — unless Settings ▸ Meetings ▸ Keep meeting audio
says otherwise, in which case both sides are kept beside the notes as two
audio files, for good or for thirty days, and play from the meeting's page. A voiceprint of each speaker — a list of numbers
that describes a voice, which is biometric data — is kept in Clio's own
folder in Application Support, never beside the notes, so that a voice named
once is recognised next time. Trashing a meeting removes its voiceprints;
Settings ▸ Model ▸ Speakers turns the remembering off and forgets them all.

In a Zoom call, a Google Meet call in a browser or a Slack huddle, Clio also
reads the names the call's own window shows — who is on the call, and who it
marks as speaking — through the Accessibility permission it has for
dictation, so a voice gets the name the call gave it. It reads those names
and nothing else: the screen is not recorded, nothing in the call is clicked
or changed, and what is read stays on this Mac. Settings ▸ Meetings ▸
Read names from the call window turns it off.

A recording made somewhere else becomes a meeting too: drop it on Clio's
window, or choose File ▸ Import Recording… while it is open.

Nothing Clio writes is read by anything but Clio — unless you turn on
Settings ▸ Meetings ▸ Other apps. That starts a Model Context Protocol
server on this Mac's loopback address, which an app you give the address to
(Claude, LM Studio) can ask to search your meetings and read their notes,
summaries and transcripts. It cannot change, delete or record anything, and
nothing off this Mac can reach it; what that app does with what it reads is
up to that app. `clio://meeting?id=…`, `clio://search?q=…` and
`clio://notes` open a meeting, a search, or start taking notes.

Requires macOS 14+. Design notes in
[`docs/native-mac-dictation-spec.md`](docs/native-mac-dictation-spec.md);
[`AGENTS.md`](AGENTS.md) is the orientation for working on it — how the pieces
fit, what is proven and what is not, and the mistakes already made.

## Status

Working end to end, signed, notarized and updating itself through Sparkle.

| | |
|---|---|
| Dictation | hotkey → record → transcribe → paste, with silence trimming |
| Models | catalog, download, SHA-256 verified, shared-cache discovery |
| Input | microphone picker, live device list, Bluetooth warning |
| Meetings | mic + system audio (process tap), calendar (EventKit), live transcript, Markdown, on-device summary (Apple Intelligence or a downloaded GGUF via llama.cpp) |
| Day View | today's events on a floating card: list or timeline, a countdown, on wake and before meetings |
| Distribution | Developer ID signed, notarized, stapled DMG, Sparkle updates |

## Install with Homebrew

```sh
brew tap petit-software/clio https://github.com/petit-software/clio
brew install --cask clio
```

The cask is `Casks/clio.rb` in this repository, which is its own tap; the
address is needed because the repository is not named `homebrew-…`. It
installs the same notarized DMG as the release page, and Clio updates
itself from then on.

## Build

```sh
swift build              # library + executable
swift test               # 218 tests, no network
./scripts/build-app.sh   # Clio.app, signed with your Developer ID
open Clio.app
```

`swift run` has no bundle, so it cannot request the microphone — use
`build-app.sh` for anything touching permissions.

To work in Xcode, generate the project (it is not tracked) and open it:

```sh
xcodegen generate     # brew install xcodegen
open Clio.xcodeproj
```

The `Clio` scheme runs a signed, debuggable bundle and ⌘U runs the package's
tests. `project.yml` says how it mirrors `build-app.sh`.

Two suites are off by default because they are slow or need hardware:

```sh
CLIO_INTEGRATION=1 swift test --filter Integration    # downloads ~81 MB
CLIO_ICON_DUMP=/tmp/icons swift test --filter IconDumpTests
```

The integration suite is the only thing that proves the ASR path actually
works: it installs the tiny model, speaks a sentence through `say`, transcribes
it, and asserts the words come back. Run it when touching the engine.

## Releasing

```sh
scripts/release.sh            # signed, notarized, stapled DMG in dist/
scripts/generate-appcast.sh   # signs it, writes dist/appcast.xml
```

Then create the GitHub release, attach the DMG, and **only then** copy
`dist/appcast.xml` to `docs/appcast.xml` and push. An appcast pointing at a
download that does not exist yet turns every running copy's update check into a
failure.

Updates are offered, never applied silently — Clio is held open by a global
event tap and may be mid-dictation.

## iOS

The iPhone app lives in its own repository beside this one, `clio-ios`: the
same offline promise, as a recorder with a local transcriber. Start at its
`docs/plan.md`.

## Layout

Three targets. `ClioCore` is everything that is not SwiftUI, so the parts with
real logic are testable without standing up an app. `ClioUI` is every view —
a library rather than part of the executable, because Xcode renders `#Preview`
dependably in a library and flakily in an executable. `Clio` is a shim owning
`@main` and nothing else.

```
Clio/
  ClioApp                     @main, app delegate

ClioUI/
  AppCoordinator              wiring
  UpdateManager               Sparkle
  UI/                         menu bar, overlay, settings, onboarding
  UI/PreviewSupport           simulated dependencies for #Preview (DEBUG only)
  UI/OverlayDump              renders every overlay state to PNG (DEBUG only)

ClioCore/
  Settings, SettingsStore     one Codable struct, one JSON file
  Hotkey, HotkeyManager       CGEventTap, push-to-talk and toggle
  PermissionsCoordinator      mic + Accessibility, polled
  AudioDevices, …Monitor      CoreAudio enumeration, live device list
  AudioRecorder, InputCapture the microphone, opened directly → 16 kHz mono Float32
  InputLevelMonitor           the level in Settings, outside a dictation
  VoiceActivityTrimmer        cuts silence off both ends
  ModelCatalog, …Manager      install, discover, delete, verify
  TranscriptionEngine         the protocol, plus a stub for tests
  WhisperKitEngine            CoreML on the Neural Engine
  TranscriptFormatter         replacements, capitalization, prompt
  TextInjector                clipboard + synthesized ⌘V, with restore
  WaveformIcon                the menu bar mark, in three poses
  RecordingProgress           elapsed, remaining, and the cap
  DictationState              the state machine
```

Previews cover Settings, the overlay and onboarding, in states that are
awkward to reach in a running app — nothing granted, a microphone unplugged,
every overlay state. They run on simulated dependencies that read no TCC state,
touch no audio hardware and scan no disk, so a preview shows what it claims
regardless of the machine rendering it. Open `Package.swift` in Xcode.

To check the overlay without Xcode:

```sh
CLIO_OVERLAY_DUMP=/tmp/overlay swift run Clio
```

## Things that will bite you

Each of these cost real time. The reasoning lives in the code next to the fix.

**The overlay must never take focus.** It is a `.nonactivatingPanel` shown with
`orderFrontRegardless()`. If it becomes key, the frontmost app changes and the
paste lands in the wrong window.

**Never write the event tap callback as a closure inside `HotkeyManager`.** The
manager is `@MainActor`, so a closure literal there inherits main-actor
isolation; as a C function pointer it cannot hop, and the runtime isolation
check fires on the tap thread and kills the process on the first keystroke. It
must be a file-scope function. Never do work in the callback either — macOS
disables slow taps.

**Adding a field to `Settings` used to wipe every existing install.** Swift's
synthesized decoder throws on a missing key even when the property has a
default. `Settings` now decodes field by field with fallbacks; keep it that
way.

**Do not use SwiftPM's `Bundle.module`.** Its accessor looks for the resource
bundle at the root of the `.app`, then falls back to a build path hardcoded to
the machine that compiled it, then calls `fatalError`. That is a build that
works locally and crashes everywhere else. `models.json` is a plain
`Bundle.main` resource with a compiled-in fallback.

**The tokenizer is installed alongside each model.** WhisperKit's CoreML
folders carry no `tokenizer.json`, so without this the first transcription
quietly reaches for the network — breaking the one promise the app makes.

**Microphones are stored by CoreAudio UID, never `AudioDeviceID`.** The numeric
id is reassigned on replug, so persisting it points at a different microphone
later.

**Trimming silence is a quality fix, not a speed one.** Whisper pads to
30-second windows, so trimming below that changes nothing — measured, ~47 ms
either way. What it fixes is Whisper inventing text over silence, which would
otherwise be pasted into your document.

**Bluetooth microphones degrade playback.** Recording switches the headset into
call mode. Surfaced in the picker; not fixable.

**Not App Store distributable.** A session-level event tap and synthetic
keystrokes are incompatible with the App Sandbox. Direct download and Sparkle
only.
