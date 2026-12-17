# Working on Clio

Orientation for picking this up cold. [`README.md`](README.md) says what Clio
is and how to build it; this says how it fits together, what has been proven
versus merely written, and which mistakes have already been made so they are
not made twice.

Source, releases and the Sparkle feed all live in one public repo:
`petit-software/clio`. The feed is `docs/appcast.xml`, served by GitHub Pages at
`https://petit-software.github.io/clio/appcast.xml`.

## The loop

One dictation, end to end, with the file that owns each step.

| | | |
|---|---|---|
| 1 | key down, 180 ms hold threshold | `ClioCore/HotkeyManager` |
| 2 | pill appears — **before** anything slow | `ClioUI/AppCoordinator.beginRecording` |
| 3 | microphone starts, off the main actor (60 ms built-in, ~470 ms a USB display) | `ClioCore/AudioRecorder`, `InputCapture` |
| 4 | key up → stop, samples returned | `AudioRecorder.stop` |
| 5 | silence trimmed off both ends | `ClioCore/VoiceActivityTrimmer` |
| 6 | Whisper on the Neural Engine | `ClioCore/WhisperKitEngine` |
| 7 | replacements, capitalisation | `ClioCore/TranscriptFormatter` |
| 8 | clipboard + synthesized ⌘V | `ClioCore/TextInjector` |

Every state is cancellable. Esc, or clicking the pill, at any point.

## The meeting

One meeting, end to end.

| | | |
|---|---|---|
| 1 | started from the menu (named after the calendar's current event), from the offer when a call app opens its mic, or from the same card when the calendar says a call is starting | `ClioUI/AppCoordinator+Meetings`, `ClioCore/CallDetection` |
| 2 | calendar asked for the first time a meeting starts, never at launch | `ClioCore/MeetingCalendar` (EventKit) |
| 3 | mic streams through `AudioRecorder.onSamples` ("Me"); system audio through a process tap ("Others") | `AudioRecorder`, `ClioCore/SystemAudioCapture` |
| 4 | each stream cut at its pauses, chunks ≤ 25 s, stamped with when they were said | `ClioCore/SpeechSegmenter`, `MeetingSession.StreamFeed` |
| 5 | transcribed one at a time behind any dictation | `ClioCore/TranscriptionQueue` |
| 6 | added in time order, echo of the call in the mic dropped, Markdown rewritten | `ClioCore/MeetingRecord` |
| 6½ | stop, with the speaker models installed: the call's side, written to a temporary file as it arrived, is diarized; each of the others' lines goes to the voice that spoke most of it ("Speaker 1", "Speaker 2"); a summary model names the voices the conversation names; the file is deleted | `ClioCore/SpeakerDiarization` (`StreamRecording`, `SpeakerAssignment`), `SpeakerDiarizer`, `SpeakerNamer`, `MeetingSession.identifyVoices` |
| 6⅝ | the invitation holds the voices to itself: more voices than people invited and a small one that sounds like another is folded into it; a guess is never the name of whoever records, nor of anyone uninvited while the count allows; the last voice is the last person | `ClioCore/SpeakerRoster`, `Diarization.folded`, `SpeakerNamer.settle` |
| 6⅝½ | while the meeting recorded, the call's window was read through Accessibility — Zoom's every 400 ms by what its tiles say, a Google Meet page or a Slack huddle once a second by the classes on its tiles: who is on the call, who it marks as speaking. At stop those who came stand in for those invited (`joined:` in the file), and a voice whose lines one person was marked as speaking through is theirs, before any rule or model | `ClioCore/CallWindow` (`CallSource`, `ZoomWindowText`, `WebCallText`, `CallLog`, `CallObservation`), `CallWindowReader` (`CallWindowWatcher`), `AppCoordinator.watchCallWindow` |
| 6⅝¾ | with Settings ▸ Meetings ▸ "Read who is on the call from pictures of its window" on, and Screen Recording granted: whenever Zoom, Slack or a browser comes to the front, a moment after and every half minute while it stays, its call window is pictured and the picture read for the names of those invited (`seen:` in the file); never kept | `ClioCore/CallScreen`, `CallScreenReader` (`CallScreenWatcher`), `AppCoordinator.watchCallScreen` |
| 6¾ | each voice's print is compared with those of earlier meetings: one they are sure of is named from them alone, the rest go to the model as evidence; then the prints are kept, under the names they ended with | `ClioCore/VoiceMemory` (`VoiceprintMatcher`), `ClioUI/AppCoordinator+Voices` |
| 6⅞ | where Settings ▸ Meetings keeps audio: both sides encoded to AAC beside the notes (`Name.me.m4a`, `Name.others.m4a`), on the meeting's clock, renamed and trashed with the Markdown; played from the meeting's page | `ClioCore/MeetingAudio`, `ClioUI/UI/MeetingPlayer` |
| 7 | stop: drain, then a summary — by Apple's on-device model (macOS 26), or by a downloaded GGUF run by llama.cpp, whichever Settings ▸ Model names; any saved meeting can be summarized again from its ⋯ menu | `MeetingSession.stop`, `ClioCore/MeetingSummarizer`, `LocalSummaryModel`, `ClioUI/AppCoordinator+Summaries` |
| 7¼ | the summary begins with Participants: those who said yes to the invitation, as the calendar has it when the meeting stops, each marked on the call or not seen where the window was read or pictured | `MeetingSummarizer.participants`, `withParticipants`, `MeetingRecord.takeAnswers` |
| 7½ | a saved meeting with a transcript has a bubble beside search: a chat about it, answered by the summary model from the transcript, notes and summary; a rounded panel down the page's right, closed by its ✕, the bubble or Esc; kept until quit, never written to the file | `ClioCore/MeetingChat`, `ClioUI/AppCoordinator+Chat`, `ClioUI/UI/MeetingChatPanel` |
| 8 | the call app lets go of the mic for 30 s → a card says the call seems to have ended and counts fifteen seconds down; Keep Recording, or the meeting stops itself | `CallWatch`, `AppCoordinator.offerToKeepRecording` |
| 9 | the folder is the library: every file read back, watched, searchable, edited in place | `ClioCore/MeetingLibrary`, `ClioUI/UI/LibraryView` |
| 9½ | a recording made elsewhere, dropped on the window or chosen from File ▸ Import Recording… (the menu bar Clio has while its window is open; the status menu only shows one running, and stops it), is put through a session of its own — the file as the call's side, a clock that runs as fast as it is read — and comes out a meeting like any other | `ClioCore/MeetingImport`, `ClioUI/AppCoordinator+Import` |
| 9¾ | with Settings ▸ Meetings ▸ Other apps on: an MCP server on 127.0.0.1 answers three read-only tools — find meetings, read one, read its transcript; and `clio://` links open a meeting, a search, or start notes | `ClioCore/MCPServer` (`MCPProtocol`), `MeetingTools` (`AppLink`), `ClioUI/AppCoordinator+Sharing` |
| 10 | the sidebar is a day: its calendar events with their notes — the ones that name the event, by its id or the server's name for it, then the ones called what it is called, then the ones begun while it was on; a note's ⋯ gives it to an event by hand — then other notes, then dictations, then the events hidden from the day, closed; a meeting on several calendars is one row; search spans every day | `ClioCore/DayAgenda`, `MeetingCalendar.events(on:)`, `CommandPalette` (`EventPick`) |

## The day

The day view: a card with the day's events. It was an app of its own
(DayView, a menu bar item and nothing else) and is here whole, less its
onboarding window and its menu bar icon.

| | | |
|---|---|---|
| 1 | asked for from the status menu (Show Day View, and Hide while it is up) or Settings' Preview; shows itself at launch and when the Mac wakes — after the unlock, where the wake lands on the lock screen — and some minutes before a meeting, where Settings ▸ Day View says so; both off until turned on | `ClioUI/AppCoordinator+DayView`, `ClioUI/UI/WakeObserver`, `ClioCore/DayView` (`DayReminder`) |
| 2 | the day read from the calendar: declined and cancelled events left out, a meeting that sits in two calendars shown once, all-day ones first, a link from the event, its location or its notes | `MeetingCalendar.dayEvents(on:)`, `DayEvents` |
| 3 | a non-activating panel on the screen the pointer is on, centred or in a corner: all-day events as chips, the rest as a list or a timeline of the whole day with the hour it is now in the middle, overlaps side by side | `ClioUI/UI/DayPanelController`, `DayPanelView`, `DayTimeline`, `DayScrollView`, `DayEventColumns` |
| 4 | counts down — a ring or a line round its edge — and goes; the count holds while the pointer is over it; Esc or ✕ closes it | `DayPanelController` |

Its settings are fields of `Settings` like any others (`dayView…`). The tab's
Developer section — made-up events, a made-up time — is
`AppCoordinator.dayDeveloper`, in memory only, shown and honoured only where
`isDeveloperBuild` is true.

The library window is Clio's one real window: meetings down the side (the
live one first, then Today, Yesterday, months), dictations under them —
whatever Settings ▸ history keeps, nothing more — and the picked one as a
document. Clio has a Dock icon only while it is open.

## Three targets, and why

- **`ClioCore`** — no SwiftUI. Everything with real logic, so it is testable
  without standing up an app. All 348 tests live here.
- **`ClioUI`** — every view, plus `AppCoordinator`. A **library**, not part of
  the executable, because Xcode renders `#Preview` dependably in a library and
  flakily in an executable. That is the only reason it exists.
- **`Clio`** — `@main` and the app delegate. Nothing else.

## Commands

```sh
swift build
swift test                                  # 348 tests, 44 suites, no network (one of them over HTTP, on the loopback address)
./scripts/build-app.sh                      # Clio.app, Developer ID signed
./scripts/release.sh                        # notarized, stapled DMG in dist/
./scripts/generate-appcast.sh               # signs it, writes dist/appcast.xml
./scripts/generate-cask.sh                  # the Homebrew cask for that DMG, into Casks/ — this repo is its own tap
xcodegen generate && open Clio.xcodeproj    # Xcode: run, debug, profile, ⌘U
```

The Xcode project is generated from `project.yml` and not tracked. It is
`build-app.sh` expressed as a target — same plist, entitlements, icon script
and embedded Sparkle — signed with the Apple Development identity so
Accessibility stays granted across builds, and with `get-task-allow` injected
in Debug so the debugger can attach under the hardened runtime.

Gated suites and tools, all off by default:

```sh
CLIO_INTEGRATION=1 swift test --filter Integration        # downloads ~81 MB
CLIO_INTEGRATION=1 CLIO_INTEGRATION_MODEL=<catalog id> swift test --filter "Integration|LongAudio"   # prove a model before offering it
CLIO_INTEGRATION=1 swift test --filter StartupLatency     # where start() spends time
CLIO_INTEGRATION=1 swift test --filter DictationLatency   # from the key let go to the words: the load, the first transcription, later ones, one after idling (CLIO_LATENCY_IDLE=420 for seven minutes), language given or detected; downloads nothing
CLIO_INTEGRATION=1 swift test --filter SanitizerIntegration   # what the installed speech model says after three seconds of silence, segment by segment; downloads nothing
CLIO_INTEGRATION=1 swift test --filter ModelResidency     # load, use and free the installed speech model and GGUF: does the memory come back; downloads nothing
CLIO_INTEGRATION=1 CLIO_SUMMARY_MODEL=~/Library/Application\ Support/com.bartbak.clio/models/<id>/<file>.gguf swift test --filter SummaryModelIntegration   # a GGUF through llama.cpp: a prompt, then a whole meeting; downloads nothing
CLIO_INTEGRATION=1 swift test --filter ParakeetIntegration   # both Parakeets, downloaded as the app does it, on macOS's own voice: a sentence, 17 s in sentences, silence, German; the first run downloads 950 MB into /tmp
CLIO_INTEGRATION=1 CLIO_CHAT_FILE="$HOME/Documents/Clio Meetings/<file>.md" CLIO_CHAT_ASK="what must I do|what is 3Bin" swift test --filter ChatIntegration   # a chat about that file by the installed summary model: each question after the ones before, the answers printed; reads only
CLIO_INTEGRATION=1 swift test --filter SpeakerIntegration   # the real speaker models on macOS's own voices: turns told apart, then a whole call through a session, Whisper and a summary model; the first run downloads 17 MB into /tmp
CLIO_SPEAKER_MINUTES=60 CLIO_INTEGRATION=1 swift test --filter aLongCall   # an hour of call through the diarizer alone: the time and the memory
CLIO_LONG_MEETING=60 swift test --filter LongMeeting      # an hour of meeting through a real session and an installed model; downloads nothing
CLIO_OVERLAY_DUMP=/tmp/x swift run Clio                   # every pill state to PNG
CLIO_OVERLAY_SHOW=recording swift run Clio                # the real panel, on screen
CLIO_OVERLAY_DARK=1 CLIO_OVERLAY_SHOW=transcribing swift run Clio
CLIO_OVERLAY_SIZE=extraLarge CLIO_OVERLAY_SHOW=recording swift run Clio      # the Settings ▸ Size choices
CLIO_OVERLAY_SHOW=sequence CLIO_OVERLAY_POSITION=bottomLeft swift run Clio   # a whole dictation, looping
CLIO_ICON_DUMP=/tmp/icons swift test --filter IconDumpTests
CLIO_INTRO_SHOW=1 swift run Clio                          # the intro card, alone, on screen
CLIO_INTRO_SHOW=setup swift run Clio                      # straight to its setup step
CLIO_INTRO_SHOW=downloading swift run Clio                # setup mid-download, simulated (also: waiting — all granted, model still coming)
CLIO_METER_DUMP=/tmp/meter CLIO_METER_VOICE=voice.wav swift test --filter MeterDumpTests  # the meter's bars for a recording: filmstrip, traces, numbers
CLIO_RECORDER_STRESS=40 Clio.app/Contents/MacOS/Clio      # start/stop 40 times in a hurry on each built-in and USB input, then listen to it, then switch between them; from the bundle, not swift run
CLIO_RECORDER_STRESS_ALL=1 CLIO_RECORDER_STRESS=40 Clio.app/Contents/MacOS/Clio   # the same, on Bluetooth headsets and iPhones too — ask whoever is wearing them first
CLIO_SETTINGS_SHOW=1 swift run Clio                       # the Settings window, alone
CLIO_PREVIEW=countdown swift run Clio                     # one of Settings ▸ Developer's previews, without the click: dictation, nothing, error, call, calendar, countdown, welcome, setup, day
CLIO_MENU_SHOW=1 swift run Clio                           # the app, with its menu bar menu open; no intro, so Clio stays inactive as it is for a user
CLIO_SETTINGS_TAB=meetings CLIO_SETTINGS_SHOW=1 swift run Clio   # Settings on a given tab
CLIO_SETTINGS_SEARCH=sum CLIO_SETTINGS_SHOW=1 swift run Clio     # …with that typed in the sidebar's search
CLIO_SETTINGS_HEIGHT=1000 CLIO_MEMORY_GB=8 CLIO_SETTINGS_TAB=model CLIO_SETTINGS_SHOW=1 swift run Clio   # …tall enough to show the whole tab (nothing there can scroll it), as an 8 GB Mac would list the models
CLIO_SETTINGS_PROMPT=1 CLIO_SETTINGS_HEIGHT=760 CLIO_SETTINGS_TAB=meetings CLIO_SETTINGS_SHOW=1 swift run Clio   # …with the summary's instructions open (=chat: the chat's)
CLIO_MEETING_SHOW=recording swift run Clio                # the meeting window, simulated: recording, silent, refused, finishing, finished
CLIO_MEETING_PANE=transcript CLIO_MEETING_SHOW=recording swift run Clio   # …on a given pane
CLIO_OFFER_SHOW=1 swift run Clio                          # the "Take notes for …?" card
CLIO_DAY_TIME=13:30 CLIO_DAY_SHOW=1 swift run Clio        # the day view's card on a made-up day, until closed; CLIO_DAY_TIMED / CLIO_DAY_ALLDAY how many events (0 and 0: the empty day), CLIO_DAY_LAYOUT=list, CLIO_DAY_POSITION=topRight, CLIO_DAY_COUNTDOWN=border with CLIO_DAY_SECONDS=8 to watch it count
CLIO_DAY_OFFER=calendar CLIO_DAY_POSITION=topRight CLIO_DAY_SHOW=1 swift run Clio   # …and a meeting card a moment later (calendar, call, countdown), where it goes against the day view
CLIO_DAY_POSITION=bottomRight CLIO_DAY_SHOW=call swift run Clio   # the card for a call that is starting, alone: it brings the day up under it, and both go after its 45 s
CLIO_SETTINGS_HEIGHT=1150 CLIO_SETTINGS_TAB=dayview CLIO_SETTINGS_SHOW=1 swift run Clio   # Settings ▸ Day View, Developer section and all
CLIO_TYPE=$'## Agenda\n- [ ] item' CLIO_LIBRARY_SHOW=live .build/debug/Clio   # types into the notes editor in the real window and reports how it laid out
CLIO_UNDO=late CLIO_TYPE="hello" CLIO_MEETING_PANE=notes CLIO_LIBRARY_SHOW=1 .build/debug/Clio   # …then ⌘Z as the keyboard sends it, after the save (=now: at once); says how long the text was each side
CLIO_PLAY=5 CLIO_MEETING_PANE=transcript CLIO_LIBRARY_SHOW=1 .build/debug/Clio   # presses Play on the sample meeting that has audio and says each second where it has got to
CLIO_MARKDOWN_CHECK=1 .build/debug/Clio                  # every notes-editing rule through a real text view; exits non-zero on a failure
CLIO_OVERLAY_LIGHT=1 …                                    # any tool above, forced light (CLIO_OVERLAY_DARK forces dark)
CLIO_LIBRARY_SHOW=1 swift run Clio                        # the library window on sample meetings in a temp folder; =live adds a recording, =dictation picks one, =event the call to come, =empty nothing
CLIO_PALETTE_SHOW=pricing CLIO_LIBRARY_SHOW=1 swift run Clio   # the search palette open, with that typed (=1 for empty)
CLIO_TOAST_SHOW=undo CLIO_LIBRARY_SHOW=1 swift run Clio    # the window's toast, kept up a minute: =undo the one with Undo, =click presses that Undo and exits 0 if it was heard, anything else "Summary copied"
CLIO_CHAT_SHOW=sample CLIO_LIBRARY_SHOW=1 swift run Clio   # the chat about a meeting, open as its sidebar: =sample a made-up exchange, =long one long enough to scroll, =1 empty, anything else asked of the model Settings names and the answer printed; with CLIO_LIBRARY_WIDTH=800 the window widens itself for the sidebar
CLIO_ASSIGN_SHOW=1 CLIO_LIBRARY_SHOW=1 swift run Clio      # the ⋯'s Add to Calendar Event…: the palette on the day's events; =lunch gives the notes to the event with that in its name and prints the file's event lines
CLIO_HIDDEN_SHOW=1 CLIO_LIBRARY_SHOW=1 swift run Clio      # …with the sidebar's Hidden section open: the sample day has one hidden event, and one meeting on two calendars
CLIO_SIDEBAR_HIDE=1 CLIO_LIBRARY_SHOW=empty swift run Clio  # …with the sidebar hidden: the empty page has Take Notes then; =later hides it after two seconds, animated as its button does, =twice shows it again after, =drag drags its edge to the window's side
CLIO_LIBRARY_HEIGHT=460 CLIO_LIBRARY_SHOW=1 swift run Clio   # …in a short window, so the sidebar scrolls under its foot
CLIO_LIBRARY_WIDTH=1240 CLIO_LIBRARY_SHOW=1 swift run Clio  # …wide, so the page takes its wide margins (the breakpoint is 800 pt of page)
CLIO_SCROLLER_SHOW=1 CLIO_LIBRARY_HEIGHT=460 CLIO_LIBRARY_SHOW=1 swift run Clio   # the sidebar scrolled a little, its scroll bar kept on screen
CLIO_REFRESH_SHOW=1 CLIO_LIBRARY_SHOW=1 swift run Clio     # the sidebar's Refresh kept on screen: it shows only under the pointer
CLIO_MEETING_PANE=transcript CLIO_SCROLLER_SHOW=1 CLIO_LIBRARY_WIDTH=1100 CLIO_LIBRARY_SHOW=1 swift run Clio   # a long page scrolled under the toolbar, for its fade
CLIO_SYSTEM_AUDIO_FLIP_RATE=1 CLIO_SYSTEM_AUDIO_TEST=8 Clio.app/Contents/MacOS/Clio   # flips the output's rate mid-capture (and back): the tap must rebuild and keep hearing
CLIO_SYSTEM_AUDIO_TEST=7 CLIO_SYSTEM_AUDIO_OUT=/tmp/t.wav Clio.app/Contents/MacOS/Clio   # the tap, while something plays; from the bundle
CLIO_SYSTEM_AUDIO_PROBE=1 Clio.app/Contents/MacOS/Clio    # is a tap allowed to hear? plays the inaudible tone and listens for it; exits 0 when allowed
CLIO_VOICEPRINT_REPORT=1 Clio.app/Contents/MacOS/Clio     # the distances between the voices kept: same person, different people — what the matcher's thresholds should sit between; reads the store, changes nothing
open -n -W --env CLIO_CALENDAR_REPORT=1 --stderr /tmp/cal.txt "$PWD/Clio.app"; cat /tmp/cal.txt   # today's calendar as the call watch reads it: each event, your answer to it, its link, and whether a card would announce it; through `open`, because run from a shell the calendar permission asked about is the terminal's
CLIO_MEETING_TEST=24 Clio.app/Contents/MacOS/Clio         # a real meeting, into a temp folder, Markdown printed; play `say` meanwhile
CLIO_SUMMARIZE="$HOME/Documents/Clio Meetings/<file>.md" Clio.app/Contents/MacOS/Clio   # Summarize Again on that file with the model Settings names; writes into it, prints the summary
open -n -W --env CLIO_CALL_DUMP=120 --stderr /tmp/call.txt /Applications/Clio.app; cat /tmp/call.txt          # during a Zoom call: its window's accessibility tree once a second for two minutes, every element whose text changed, to /tmp/clio-call-dump.txt (CLIO_CALL_DUMP_OUT), and who was read as on the call and as speaking; `--env CLIO_CALL_APP=meet` (or `slack`) for a call that is a web page; through `open`, because run from a shell the Accessibility permission asked about is the terminal's; CLIO_CALL_ENHANCED=1 sets AXEnhancedUserInterface on Zoom first
open -n -W --env CLIO_CALL_SCREEN=1 --stderr /tmp/screen.txt /Applications/Clio.app; cat /tmp/screen.txt   # during a call: every window of Zoom, Slack and each browser, whether its title is taken for a call, and every line of text a picture of it is read as; =“Ana Ruiz, Tom” also says which of those names were found; through `open`, for the Screen Recording permission
CLIO_NAME_VOICES="$HOME/Documents/Clio Meetings/<file>.md" Clio.app/Contents/MacOS/Clio   # that file's voices named again from its transcript: what the model is shown, and the names; reads only, unless CLIO_NAME_VOICES_WRITE=1
```

`CLIO_METER_DUMP` exists because the meter was twice shipped without being
watched. `say -o v.aiff "…" && afconvert -f WAVE -d LEI16@48000 v.aiff v.wav`
makes a sample; judge the bars on the trace (do they pin, do they all move
alike) before judging them on screen.

`CLIO_OVERLAY_SHOW` exists because glass samples what is behind the window, and
`ImageRenderer` has nothing behind it — it draws glass flat. Anything about the
pill's *surface* has to be judged on screen. Anything about its *layout* is
fine in the PNG dump.

`sequence` is how the transitions are judged: a still of any state says
nothing about how it arrived. To look at it frame by frame, capture the screen
in a loop with `screencapture -R` while it runs and tile the frames.

`swift run` has no bundle, so it cannot request the microphone — TCC kills a
process that asks without a usage description, silently. `requestMicrophone`
checks for one first, so the intro tool's setup step offers System Settings
there instead of a button that would end the process. Use `build-app.sh` for
anything touching permissions.

## Releasing

Scripted, but the order matters:

1. Bump `CFBundleShortVersionString` in `Resources/Info.plist`, commit, push.
2. `scripts/release.sh` — refuses a dirty tree, builds, notarizes the app AND
   the DMG, staples both.
3. `scripts/generate-appcast.sh`
4. `gh release create vX.Y dist/Clio-X.Y.dmg --repo petit-software/clio`
5. **Then** `cp dist/appcast.xml docs/appcast.xml`, commit, push.

6. `scripts/generate-cask.sh`, then commit and push `Casks/clio.rb` with
   the appcast. This repository is its own Homebrew tap (`Casks/` at its
   root), so the cask is live when it is on `main` — after the release
   exists, for the appcast's reason.

Step 5 last of those that are served, always. An appcast naming a download that does not exist yet turns
every running copy's update check into a failure.

`CFBundleVersion` is the git commit count, stamped by `release.sh`. Sparkle
compares that, not the version string. GitHub Pages caches the feed for ten
minutes, so a check right after publishing will still be told it is up to date
— this is almost certainly what makes a fresh release look broken.

## Traps

Each of these cost real time. The reasoning sits in the code at each fix; this
is the index.

**Capture does not go through `AVAudioEngine`, and must not go back.**
`InputCapture` opens the AUHAL unit directly with its output half switched
off. The engine was behind every capture failure this app has had, and they
were all the same fact seen from different sides: its input node and output
node are one unit, so a recording depended on the *output* device.

- A microphone at one sample rate and headphones at another would not start:
  -10868, "Audio engine failed to start". It is the mismatch that fails, never
  a particular rate, so plugging in headphones broke a microphone that worked
  a second earlier.
- Headphones changing format while a recording ran — a Bluetooth headset going
  into call mode because *any* app opened its microphone — raised an
  NSException in `AVAudioEngineGraph::InputAvailable`, on the engine's own IO
  thread, with nothing of ours on the stack to catch it. Four crash reports in
  ten minutes from the sweep on a built-in and a USB microphone, while
  dictation was being used in another copy of the app on AirPods. One of them
  was heap corruption instead.
- It caches formats, so an engine kept between recordings went stale when the
  hardware changed in between, and one pointed at a microphone stayed on it
  when asked to follow the system default again — a start that succeeded, on
  the wrong device.

With the output off, none of that can happen: no output device is opened,
every call returns a status, and a capture is made for one recording and
thrown away. `ObjCException` is still in the tree and nothing in the app calls
it any more.

**The capture's render callback is a function at file scope**, for the reason
the event tap's is, below. It runs on the IO thread and does three things:
render, copy into a ring, signal. A worker thread turns the ring into blocks
of 1024 frames — the size `MeterAnalyzer` is written for, whatever size the
hardware delivers in — and everything that allocates happens there.

**A capture cannot follow its device to a new format.** The unit does not
resample input, so the format asked of it is the device's own rate, and when
that moves (or the device goes away) the capture is replaced, not adjusted:
`AudioRecorder.deviceChanged`. Opening some devices makes them announce a
change that changed nothing, so the capture is asked `isStillValid` first —
restarting on every notification cost the first words of a recording.

**A start that does not throw is not a recording.** The stress pass only ever
asked whether `start` threw, and the documentation said it checked that
buffers arrived. The sweep now listens to each microphone and counts them,
and the recorder does the same while it runs: four seconds with nothing
delivered and the capture is rebuilt once, then reported.

**Nothing opens a Bluetooth headset or an iPhone without being asked.**
`AudioTransport.opensQuietly` is the rule: built-in and USB only. Opening a
headset's microphone drops it into call mode, and opening an iPhone's makes
the phone connect and say so — the sweep did both, forty times each, to
someone who was working. The sweep skips them unless `CLIO_RECORDER_STRESS_ALL`
is set, and the level in Settings shows a button for them instead of
listening.

**Never write the event tap callback as a closure inside `HotkeyManager`.** The
manager is `@MainActor`, so a closure literal inherits main-actor isolation; as
a C function pointer it cannot hop, and the runtime check fires on the tap
thread and kills the process on the first keystroke. File-scope function only.
This shipped once.

**The overlay must never take focus.** `.nonactivatingPanel`, shown with
`orderFrontRegardless()`. If it becomes key the frontmost app changes and the
paste lands in the wrong window.

**The panel draws no window shadow.** `hasShadow` is false deliberately. macOS
caches a window's shadow from its content; the pill is translucent and resizes
per state, so the cache went stale and drew a hard outline around a pill that
was no longer that size.

**Adding a field to `Settings` used to wipe every install.** Swift's synthesized
decoder throws on a missing key even when the property has a default. `Settings`
decodes field by field with fallbacks — keep it that way, and add new fields to
`init(from:)`.

**Do not use SwiftPM's `Bundle.module`.** Its accessor looks for the bundle at
the root of the `.app`, falls back to a path hardcoded to the machine that
compiled it, then calls `fatalError`. `models.json` is a plain `Bundle.main`
resource with a compiled-in fallback.

**"Keep model in memory" read nothing for eleven releases.** The toggle
was in the first commit and the value was stored, and no code consulted it:
the speech model stayed loaded from the first dictation to quit either way,
and a summary model let itself go after two minutes either way.
`AppCoordinator+Residency` honours it now — off, the speech model is freed
after each dictation and after a meeting stops, and a summary model five
seconds after its last request — and `ModelResidency` measures what freeing
gives back. Activity Monitor understates a loaded speech model: the Neural
Engine's share of a CoreML model is charged to the system's `aned`, so
large-v3 turbo adds only 201 MB to Clio's own row. A setting nobody has
measured is a toggle that may do nothing.

**Three kinds of model share one folder, and must never be confused.**
`models/<id>/` holds WhisperKit folders (`.mlmodelc` inside), summary
models (one `.gguf` inside) and the speaker models (`speaker_segmenter/`
and two more, each compiled model three folders down);
`InstalledModel.kind` is read from the folder's contents and every fallback
that reaches for "the first installed model" filters by it — `LongMeeting`
did not, and once a GGUF was the largest thing installed it "transcribed"
an hour in two seconds, to nothing — — `AppCoordinator.activeModel` once did not, and a GGUF
offered to WhisperKit is a dictation that fails. A single-file model is
listed from its repo's root (`CatalogModel.fileName`, `repoPath`) and still
installed as a folder, so discovery, size, delete and the shared-cache rule
are the same code for both.

**A model from elsewhere is a symbolic link, never a copy.** "Add a Model
You Have…" in Settings ▸ Model links a WhisperKit folder, or a GGUF inside a
folder of its own, into `models/` (`ModelManager.link`), so discovery,
selection, size and the rows see it like any download. `isDescendant`
resolves the parent and not the last component for this reason: resolving
the link would put the model outside our folder and hide Delete, when
deleting it removes the link and nothing else. A linked WhisperKit folder
without a `tokenizer/` beside it makes WhisperKit reach for the network on
first load — the same trap as the shared cache.

**Two engines run speech models, and the folder says which.** NVIDIA's
Parakeet TDT (0.6B v3, 25 European languages; v2, English) is run by
FluidAudio, not WhisperKit (`ParakeetEngine`). Both are compiled Core ML
at the top of a folder, so both are `.speech`; a Parakeet folder is the
one with `parakeet_vocab.json` in it, and v3 the one with
`JointDecisionv3.mlmodelc` (`SpeechFamily`). `SpeechEngine` is what the
app holds: it gives a model to one engine and lets the other go. The
tests and tools that make a `WhisperKitEngine` of their own still do, so
with a Parakeet selected they would be handed a model it cannot load.
FluidAudio is taken with `traits: []` — the reason `Package.swift` asks
for tools 6.2 — which leaves out its text-to-speech, its diarizer, a
prebuilt framework and a resource bundle, which is `Bundle.module`. It is
loaded with `AsrModels.loadLocal`: the library's other loaders download
what is missing. Each repo's root holds several builds of the model, so
the catalog names the five entries to take (`CatalogModel.files`).
Parakeet takes no prompt and does not translate: the vocabulary and
"Translate to English" do nothing while one is selected, and nothing in
Settings says so but the model's note. Its text is not put through
`TranscriptSanitizer` — given three seconds of silence both wrote
nothing — and its timed words are cut into sentences at full stops for
`Transcript.segments`; v2 ran three sentences together with commas, so a
line two people share may divide less finely than Whisper's.

**llama.cpp is a binary target, not MLX.** MLX Swift compiles its Metal
shaders only under Xcode, and `swift build` is how this app is built and
tested. llama.cpp's own release ships an XCFramework; `Package.swift` pins
one build by URL and checksum, and `build-app.sh` embeds the framework
beside Sparkle, thinned to arm64 and re-signed — its release signature is
ad-hoc and would fail notarization. `LocalSummaryModel` runs on a dispatch
queue of its own (an actor with a `DispatchSerialQueue` executor): a summary
is tens of seconds of synchronous C calls, which the cooperative pool must
not host. The weights are loaded once; the context is made per request, to
fit the prompt counted in real tokens plus room for the answer, in steps of
2k, under a ceiling. The KV cache is what a context costs — 143 KB a token
on Qwen3 4B: 0.7 GB at 4k, 1.6 at 10k, 3.1 at 20k, 4.5 at 30k
(`ModelResidency`, contextCost) — so the ceiling is the lower of two limits:
by the Mac (8k on 8 GB, 16k to 16 GB, 32k above) and by the model, weights
and cache together under half the memory. The cache per token is estimated
from the weights' size, calibrated on that one model; a 12B model's has not
been measured. A piece is still cut at three characters a token — a
transcript's timestamps tokenize at about 3.5 — so one in a language that
tokenizes worse than English still fits.

**Those invited are in the summary's prompt, with a warning.** Given the
list alone, Qwen3 4B worked out who "Others" must be by elimination and
wrote "release notes to be written by Tom" — Tom was invited and never
named. `MeetingSummarizer.attribution` follows the list and says it is for
spelling names only; `SummaryModelIntegration` fails if Tom comes back.

**The summary's serif is not in the repository.** Settings ▸ Meetings ▸
Summaries ▸ Font offers Timeless Text (timeless.co): its licence allows
embedding in an app and forbids a public repository, which this one is. The
two weights used — Light for the text, Medium for headings and bold — sit in
`Resources/Fonts/`, ignored by git, and `build-app.sh` bundles them when
they are there and warns when they are not; `MarkdownStyle.hasTimeless`
registers them for the process, and without them the option is New York. A
release made from a fresh clone ships without the font unless the files are
put back first. It has no italic: `MarkdownStyle.apply` slants it, and
makes bold from Medium itself — the font manager finds neither.

**Settings is a sidebar, and its window is told its toolbar is unified.**
The panes are rows down a sidebar (`SettingsPane`, `SettingsSidebar`): a
coloured tile with the pane's glyph in white, the one showing on a grey
ground, Developer last, under a rule, and only where
`isDeveloperBuild` is true. Rows are buttons, not
a `List`, so the ground is the grey drawn and not the accent a list picks.
Beside it the pane under its name, and back and forward through the panes
visited — one toolbar item holding both, so one capsule of glass
(a `ControlGroup` showed only the first). A `Settings` scene's window has
the tab bar's toolbar style — the title alone on a line, the items under
it — and `windowToolbarStyle(.unified)` on the scene changed nothing
(captured identical); `UnifiedToolbar` sets `toolbarStyle` on the window.
The window keeps its traffic lights. For one release (1.20) they were
hidden and a ✕ on a disc of glass stood in their place, and it closed
nothing: drawn over the sidebar's top safe area, and then as a view added
to the title bar's own, every click at that spot went to `NSToolbarView`,
which is above both. Only looked at before it shipped; the click sent
in-app that found it out was written after.
Over the rows a search field (⌘F), a flat grey capsule — no glass; it
had it briefly: while something is typed, the options
it finds stand in the panes' place, each opening the pane it is on; Return
opens the first, Esc clears. What it finds is `SettingsOption.all`, a list
written by hand — an option's label and a few other words for it — and
nothing checks it against the panes: an option added or renamed in
`SettingsView` has to be added or renamed there. It opens the pane and
does not scroll to the option or mark it.
Looked at through `CLIO_SETTINGS_SHOW`, light and dark, and with
`CLIO_SETTINGS_SEARCH`; no row, arrow or result has been clicked, and
nothing typed in the field — nothing here can.

**A `DisclosureGroup` in a grouped Settings form shows nothing.** It drew
its label, left room under it, and never its content. The summary's
instructions are plain rows of the section with an Edit… button.

**The tokenizer ships beside each model.** WhisperKit's CoreML folders carry no
`tokenizer.json`, so without this the first transcription quietly reaches for
the network — breaking the only promise the app makes.

**`withoutTimestamps` must stay false.** Whisper seeks between its 30-second
windows using the timestamps it emits. Suppressing them silently drops
everything after the first window: measured 154 characters against 993 on the
same minute of speech.

**The binary must say which SDK it was built with.** SwiftPM links against
the installed SDK but writes the deployment target (14.0) into
`LC_BUILD_VERSION` as the SDK version, and macOS reads that number to decide
whether an app was built for the current design: below 26 it draws every
system control the old way — no Liquid Glass toolbar, sidebar, search field,
button or segmented control — while explicit `glassEffect` calls still work,
which is why the pill looked right and nothing else did. `declare-sdk.sh`
writes the real version; `build-app.sh` runs it before signing. For the
`swift run` tools: `scripts/declare-sdk.sh .build/debug/Clio --sign-ad-hoc`
after building, then run `.build/debug/Clio` directly. Check with
`otool -l <binary> | grep -A5 LC_BUILD_VERSION`.

**The library's toolbar: the sidebar button, Record, the document's name.**
The window keeps an `NSToolbar` with SwiftUI's toolbars and title bridged in.
The sidebar button is Clio's, a toolbar item on the sidebar column with the
system's removed (`.toolbar(removing: .sidebarToggle)`): SwiftUI hosts the
system's as a view of its own, so setting its `NSToolbarItem.image` changes
nothing. It is beside the traffic lights whether the sidebar shows or not,
with Record (`record.svg`, what Take Notes does) at the sidebar's trailing
edge; SwiftUI moves Record beside it when the sidebar hides. `navigationSplitViewColumnWidth` must come after the toolbar
modifiers on the column, or it is not read and the sidebar opens at 209. The document's name and date are a toolbar item of Clio's
own (`DocumentTitle`, at `.navigation`, its glass hidden): the window's title
is hidden because, bridged, it could not take a menu — `toolbarTitleMenu`
drew nothing — and the chevron for who was invited has to follow the name.
Search is pushed to the trailing edge by a flexible space
(`SearchToolbarItem`); a placement alone lands beside the title.
Nothing else goes in it: the sidebar's day sits at its head — the date
("18 Nov"), "Today" / "Yesterday" / "Tomorrow" over it in a line that is
there whether or not the day has a name, so nothing moves (`dayHeader`),
and on the date's line, at the sidebar's right edge, the arrows to the days either side, bare chevrons
shown only while the pointer is over the sidebar, with the list fading out
under it as it does over the foot; nothing along either foot is glass.
Take Notes was at the sidebar's foot until Record came to its head. Take Notes is a capsule as
wide as its words with four points more at its sides than above and below
(`TakeNotesButtonStyle`), and a document's controls along its own bottom
(`DocumentBar`), floating over the page. An event's page — a call with no
notes yet — has its name breaking at 320 points, the date under it, how
long and who on the line after, and two buttons padded like the sidebar's:
Write Notes, which makes the event a note with nothing recorded
(`MeetingRecord.notes(for:)`), and Take Notes, grey, or lime
with a black label when the sidebar is hidden. A note with no
transcript has Record in the middle of its bar: the recording is started
into those notes (`MeetingSession.adopt`), one file, not a second meeting. The button was drawn by hand as an overlay for one
commit; laid out past the title bar's safe area it sat wrong and looked it.

**Refresh asks the servers; it does not only read again.** An event added
elsewhere a moment ago is on the calendar's server and not yet in the Mac's
store, so reading the store again shows nothing new and the app looked as
if it needed relaunching. The sidebar's foot has Refresh, at its right
edge (`RefreshButton`, ⌘R), shown as the day's arrows are, only while the
pointer is over the sidebar: `MeetingCalendar.synchronize` calls
`refreshSourcesIfNecessary` and reads at once, what the servers send
arrives as a store change and is read then, and the meetings folder is
scanned again (`AppCoordinator.refreshLibrary`). `refresh` also starts
listening to the store whenever access is there — access granted in System
Settings, not by Clio's prompt, was not listened to until the next launch.
Its glyph is drawn in code from `refresh.svg`'s numbers (`SVGPath` reads no
arcs) and made one outline, since even-odd cut holes where its strokes
cross. Not seen: a real event arriving after a press — the button has been
looked at held on screen and nothing here can click it.

**`scrollIndicators(.hidden)` does nothing on it either.** A `List` on macOS
is an `NSTableView` in its own scroll view, and the modifier never reaches
the scroller. `ThinScrollers`, in the list's background, walks up to the
scroll view and swaps in `ThinScroller`: a 7-point line at 22% of the text
colour, no track, on the sidebar and every page alike. It fades itself: an
overlay scroller fades by drawing its knob at a falling alpha, which a
custom `drawKnob` never sees, so the bar stayed on screen from the launch
flash onward whatever the pointer did. Now it starts at alpha 0 and a
tracking area on the installer view — the list's or page's own size; a
page's scroll view runs under the sidebar on macOS 26 and spans the window
— fades it in while the pointer is over it and out when it leaves. A subclass must say `isCompatibleWithOverlayScrollers`
or the bar comes back legacy and always visible. `CLIO_SCROLLER_SHOW`
keeps it on screen; nothing else makes an overlay scroller sit still.

**The toolbar has no backdrop of its own; each page fades under it.** The
band AppKit draws under a window's `NSToolbar` is blur with a hard edge, and
nothing softens it: `scrollEdgeEffectStyle(.soft)` and `scrollEdgeEffectHidden`
on the page changed nothing (captured identical), and AppKit's own
`NSScrollEdgeEffectStyle` (26.1) is offered only to accessory view
controllers. So the title bar is transparent (`titlebarAppearsTransparent`)
and every page draws `pageTopFade` — the same `EdgeFade` as the sidebar's
foot: the window's own colour, from clear to solid, and no material — a
material is never clear, and over an empty page it drew a grey band
(#F8F8F8 on white) where nothing was fading. A page without it puts the
title on the text.

**A fade over a top edge is there only once something has scrolled.**
The sidebar's under the date and every page's under the toolbar lay over
the first rows and lines with the list at its top. `ThinScrollers` already
finds the scroll view; it now listens to its clip view and says how far it
is from the top, 0 to 1 over 24 points (`thinScrollers(onScroll:)`), and
the fades are drawn at that — `pageTopFade` brings the page's scroller
with it for this. Said a turn of the run loop later: the clip also moves
inside SwiftUI's own updates, and state set during one is dropped — the
first capture of a scrolled page had no fade at all. At rest the clip's
origin is minus its top inset (52 on a page, 106 on the sidebar).

**The same meeting on two calendars is one row, and the day is where that
is decided.** `DayAgenda.make` merges events with one name (trimmed, case
ignored) and the same start and end — the copy with a link leads, then the
one with more people — before notes are matched, so notes naming either
copy are the row's. The row's icon is a gradient through each calendar's
colour. On by default (Settings ▸ Meetings, `mergesSameEvents`); a row's
menu and its page's ⋯ take one apart, remembered by name
(`unmergedEvents`), so a weekly meeting stays apart, and the same menu on
either copy merges them again. Hide from Calendar puts an event under
Hidden, the sidebar's last section, closed at every launch; it is
remembered by the server's name for it less its `/RID=…`
(`DayAgenda.hideKey`), so a repeating event is hidden every time — that
Google's key ends so is from one report, and other servers' have not been
looked at: there, hiding hides whatever shares the key. A hidden event's
notes are matched to it and then let go, under Notes — never out of sight,
and never handed to the event beside it. Only the library's day is
changed: the day view's card, the menu and the call cards show a hidden
event as before.

**A meeting with a summary has Clio's mark for its icon.** The menu bar's,
from the same numbers (`WaveformIcon.outline`), in its calendar's colour,
in the sidebar and the palette; without one it is the calendar
(`MeetingFile.hasSummary`). Search is as far from the window's right edge
as from its top, 8.5, measured (`SearchToolbarItem.inset`).

**The window's glyphs are SVGs, not symbols.** `LibraryIcon` draws them
from Resources/Icon/Library — copy, ⋯, sidebar, chevrons, the rows'
calendar and transcript, the notes' to-dos — as `SettingsIcon` does for the
Settings tabs. Menus keep their SF Symbols.

**A live meeting's recorder is the pill, at the foot of its page.**
`MeetingPill` is the dictation pill's surface, dot, meter and ring, light
in light mode and black in the dark as a dictation's is, 37 points high, with the
time and a stop (⌘.), centred over the `DocumentBar` —
laid over it, not inside its `GlassGroup`: inside, its surface and
everything on it were blended into the group's glass and all but vanished.
The meter reads `MeetingSession.micLevel`/`micBands`.

**An event's id does not outlive a calendar sync.** Notes were tied to
their event by `calendarItemIdentifier` alone, which a sync from scratch
replaces — a repeating Google event had a new one two hours after notes
were taken for it — and notes that carried a dead id were then kept out of the match by
time and title, which took only notes with no id at all: they sat under
Notes, beside an event of the same name. A file now carries the server's
name for the event too (`event-key:`, `calendarItemExternalIdentifier`),
and `DayAgenda` goes id, key, same title anywhere in the day, then time —
with whatever is still unclaimed, stale id or none. Giving notes to an
event by hand (`releaseNotes`) takes the event's name off any others that
had it: an event has one set of notes, and the first two passes would
otherwise show the older.

**The library window's smallest size is said in SwiftUI.** `minSize` on
the window read back as zero a moment after it was set: the hosting view
sets the window's from what its content needs. So the content has a
`frame(minWidth: 780, minHeight: 440)`, and the window reads back 780 —
the 680 that was on the window before was never held.

**Nothing in the library window has the keyboard until Tab.** Left to
itself the first control that can take focus does, and when the sidebar
is hidden what had it goes and the next takes it: Take Notes, ringed, one
press of Space from recording — a tool run did start a meeting that way,
into the real folder. `LibraryWindowController.dropFocus` clears the first
responder when the window opens and when the sidebar is toggled, never
from a text view. The empty page's Take Notes, shown only with the
sidebar hidden, keeps its room and is disabled and clear otherwise, so
the page does not move and the button cannot be focused unseen.

**Search is a palette, not a field.** `CommandPalette`, over the whole
library window: ⌘F or the magnifier top right (`SearchToolbarItem`, on
every page). The sidebar is a day and has no search. A document's ⋯ is
along its foot, beside Copy; the toolbar holds the title and search only.

**A menu says what it did, top right, for five seconds.** A menu closes
and leaves nothing to show it worked, so the library window has a toast
(`AppCoordinator+Toast`, `LibraryToastView`): a filled symbol, what was
copied or removed, and one way out — ✕ for a copy, Undo for a dictation
removed or a meeting moved to the Trash. Undo takes the files back out of
the Trash to where they were (`MeetingLibrary.restore`, from what `trash`
returns) and overwrites nothing. A trashed meeting's voices are forgotten
only when the toast goes without Undo (`settle`) — at once they could not
come back with it. The participants' menu copies with a toast too — one
address or all of them — and is handed the means by the line that shows it
(`DocumentSubtitle`, from `\.copyWithToast`): a menu's content is built
only when it opens. It is in the toolbar's own row — laid over the top
safe area, on the row's centre line, over the document's name and ten
points clear of the search button — with the window's colour under its
glass, since glass alone let the date show through. A click there reaches
it and not the title bar (`CLIO_TOAST_SHOW=click`). The foot's own Copy has no toast: its glyph shrinks
and fades out as a filled check in a circle grows in where it was, in Take
Notes' lime with the check black, and they change back the same way a
moment later (`CopyButton`, `CLIO_COPY_SHOW` to see it held) — the eye is
already on it.

**Discard Progress takes notes back to the event, and the session must
stop writing.** A document's ⋯ has it for notes taken for a calendar event,
the live meeting's ⋯ always; both ask first. The file and its audio go to
the Trash, the event is picked again with no notes, and the toast has Undo
(`AppCoordinator.discardProgress`, `discardMeeting`). A meeting being
recorded is stopped as `abandon` stops it — nothing more transcribed, no
audio kept, no summary — and then `MeetingSession.discard` makes `save` do
nothing: the page saves its notes a beat after the last key and a chunk
lands when the model is done with it, and either would write the file
back. Notes a recording was started into (`meetingNotesBefore`) are
written again as they were before Record.

**A chat is one prompt per question.** The summary models answer a
prompt and remember nothing, so `MeetingChat` sends the meeting again
with every question — details, notes, summary, transcript, the turns
before, the question last. A transcript that does not fit beside the rest
(Apple's model, or a long call) is read a piece at a time first, each
piece asked only what it has for the question ("NONE" when nothing), and
the answer written from that: a question about an hour on Apple's model
is a dozen requests. The answer arrives whole; nothing streams. The chat
is kept by the meeting's start (`AppCoordinator.chats`), so a rename
keeps it, and it is gone at quit. The bubble is in search's toolbar item
(`SearchToolbarItem(chat:)`), and the toast moves left of it
(`chatOfferedFor`).

**The chat reads a long transcript for the question, and was reading it
blind.** Asked "what bart must do" about an hour and fifty minutes, it
answered with the summary's two next steps; asked "what is 3Bin" — a
word from its own answer — "This information is not in the provided
text." Three causes, each fixed. The pieces' reader was never told who
asks, so it looked for a Bart in the third person among lines marked
"Me" (`extractInstructions(user:)`). A word nothing defines is NONE in
every piece, so the two lines that use it never reached the answer:
`lines(of:mentioning:)` finds the lines with the question's rarer words
by looking, with the line either side, and they go in whatever the
pieces said. And the instructions asked for no more sentences than
needed and a plain "not in it": they now ask for everything from
summary, notes and transcript together, say the transcript mishears
words, and keep "not covered" for when nothing touches the question.
`ChatIntegration` asks a real file: the same two questions on Gemma 3
12B came back as eight things to do, and where 3Bin comes up and what
is said of it — though not that it is "freebie" misheard, which the
instructions suggest and it did not take. 18 s each.

**The chat docks, and the window makes the room.** Docked, the chat is a
column of the document itself (`MeetingDocumentView.document`, 320 points):
a panel with rounded corners (18, and 14 on the two beside the window's
own), in the window's colour a shade off and with no shadow — the text's
colour is darker than the window in the dark, and a shadow is cut off by
the window's edge — 8 points in from the window's top, right and
bottom, up beside the toolbar's row — whose chat and search buttons are
then not toolbar items but the page's own, laid over its top trailing
corner (the toolbar's trailing edge is over the chat), the toast standing
clear of both. The page is held to 400 beside it — its foot's controls ran into one
another narrower. A smallest size said in SwiftUI (`LibraryRoot`, wider
while `chatDocked` — by the sidebar as wide as it is, not at its
narrowest: a window dragged narrower does not narrow the sidebar, and
the columns went off both edges again) stops a drag but does not move a window already
narrower: the three columns were laid out centred and ran off both edges.
`LibraryWindowController.makeRoom` widens the window, to the right and then
to the left, by the sidebar's measured width (`librarySidebarWidth`) — its
place in the window is wrong while the columns overflow, and widening by
that stopped 95 points short. The window goes back when the chat closes,
only if nobody moved or sized it since. The toolbar's title is no
longer `fixedSize`: `CappedWidth` gives it what it asks for up to the room
the page says there is (`titleWidth`) — it ran on over the chat — and the
date ends in an ellipsis past that. A floating card, dragged about, was
written with the panel and taken out again the same day: one place for it.

**The chat is told who is asking, after its instructions.** The name the
invitation marks as the user's (`isMe`), else the Mac account's
(`NSFullUserName`), in a paragraph after the instructions
(`MeetingChat.instructions(custom:user:)`) — after, so the user's own
instructions (Settings ▸ Meetings ▸ Chat, `Settings.chatPrompt`, empty
for Clio's) cannot leave it out. `PromptEditor` is the one editor for
this and the summary's.

**The chat's two rules are there only over something.** The line under
its head shows while the conversation runs on above it, the one over the
field while it runs on below (`MeetingChatPanel.edges`, from where the
content is in the scroll view); neither on the empty panel. No hairline
round the panel and no model's name in the head; its ✕ closes it, as the
bubble does, and Esc.

**A transcript's time has no underline.** Where audio was kept, a play
button shows beside the time while the pointer is over it (`PlayableTime`),
its room always there so the line does not shift.

**One chevron.** `Chevron` is the grey mark on everything that
opens or steps — the pane pull-down, the participants, the day arrows — at
38% of the ink, as the pill's microphone chevron is. Draw no other. The
day arrows alone change it (`DayArrowButtonStyle`): the ink itself under
the pointer, and nine tenths the size while held down.

**Every page has the window's colour behind it, said.** The split view's
detail column has a background of its own, the window's in light and a
lighter grey in the dark (37 against 30), and the fades at a page's top
and foot — the window's colour — were dark bands on it: beside the docked
chat, a band under the panel that read as its shadow. `LibraryView` gives
the detail `windowBackgroundColor`. Found by sampling pixels of a capture;
by eye it was a shadow.

**The line between the sidebar and the page is the sidebar's.** A point
wide, in the system's separator colour (stronger ones were tried and taken
back), an overlay on the sidebar's own trailing edge, top to bottom of the
window, taking no clicks. It used to be laid over the whole split view at
an edge measured from the sidebar, and was left on the page when the
sidebar closed — by its button, which 1.25 patched, and then by dragging
it shut, which took another path. Do not draw it from a measurement again.
Captured open, hidden, shown again and dragged shut (`CLIO_SIDEBAR_HIDE`),
in light only.

**A page's margins have one breakpoint.** Past 800 points of page,
`PageMargins` adds three more of each: 12 → 48 under the toolbar, 28 → 112
at the sides. Narrower, nothing is added, so the panes' own paddings are
still the whole story. `CLIO_LIBRARY_WIDTH` shows either side of it.

**`scrollEdgeEffectStyle` does nothing on the sidebar's `List`.** Rows
scrolled straight through the foot's controls, and under the search field,
with `.soft` set on the list for either edge. The foot and the head draw
their own fade (`EdgeFade`) behind the inset. `CLIO_LIBRARY_HEIGHT` makes a window short enough to see it.

**System audio is a process tap, not ScreenCaptureKit.** ScreenCaptureKit
records a display to get at its sound, so it needs Screen Recording; a tap
needs only system-audio recording (`NSAudioCaptureUsageDescription`). The tap
is wired into a private aggregate device clocked by the current output, as
Apple's recipe does it, so when the output changes the capture is rebuilt
(`SystemAudioRecorder.outputDeviceChanged`).

**The tap sends nothing while nothing plays.** Measured: 0 s of samples in a
silent 10 s, and as long as the speech when `say` ran. A stream's sample count
is not its clock, so `StreamFeed` compares it with the wall clock and tells
the segmenter about any gap (`SpeechSegmenter.skip`) — without that, every
quiet stretch pulled the next "Others" line earlier. A refused permission
does not throw either; it is silence, which is why the window's warning is
worded "if others are talking".

**Silence from the call is looked into, not guessed at.** After twenty
seconds of nothing a meeting runs `SystemAudioProbe` once: a 150 Hz tone at
−74 dBFS to the default output, and a second tap that takes in Clio's own
process and nothing else. The meeting's tap cannot do it — it leaves Clio's
own sound out on purpose. The tone coming back means the call is only
quiet, and nothing is said; exact zeros means refused, and the window says
so; a probe that could not run leaves the old "if others are talking".
Clio has no process object in the HAL until it has made a sound, so the
tap is opened after `play`, with retries.

**A sentence over a stretch with no sound in it was not said.**
`TranscriptSanitizer` drops a segment that starts past the end of the
audio, cuts one that runs past it, drops a last single word the model was
unsure of — and, the rule that matters, drops a segment with next to no
sound under it (`Sound`: 20 ms frames, a frame counting at a twenty-fifth
of the loudest). The first three are Biscotti's and did not catch what
Whisper actually does: given three seconds of silence after speech,
large-v3 wrote "Thank you." at 0.80, starting where the speech stopped.
The fourth does, and loses nothing said (`SanitizerIntegration`, the
scripted calls, five minutes of `LongMeeting`). The probabilities come
from each segment's token log-probabilities, so word timestamps and their
second pass stay off.

**The speaker models must never be given digital silence.** The recording
of the call is exact zeros wherever the tap sent nothing: before its first
sound, and through every stretch nothing played. A turn that followed forty
seconds of zeros came back as a different person from the same voice's
later turns — as far from them as from the other speaker (0.86 against
0.89) — and the last turns of a recording split off the same way.
`SpeakerDiarizer.removeDigitalSilence` puts noise at −70 dBFS in place of
every zero and fills the end out to a whole 30-second window; with it, 48
turns of two voices all land on the right one, with any lead of silence.
Why it works is a guess (features normalised per window); that it does is
measured, in `SpeakerIntegration`.

**The call's audio exists only until the voices are told apart.**
`StreamRecording` is written only when a diarizer is set, into a folder in
the temporary directory named for the process, and deleted at the end of
`identifyVoices` whatever happened, on `abandon`, and on a failed start.
At launch every folder whose process is gone is removed — by process, so a
second copy of Clio (any tool here) never deletes the recording of a
meeting the first is in. Time in the file is time in the meeting: the
stream's late start and the tap's gaps are written as silence by
`StreamFeed`, which is how a span becomes a line's voice with no mapping.

**Telling an hour of call apart holds it all in memory.** SpeakerKit takes
one array. Measured: an hour in 18 s, 1.3 GB at its peak, and about 270 MB
that is not given back until quit (the same after a second run, so kept,
not leaked). One copy of the samples, changed in place; a second cost
another 230 MB an hour.

**A line two people share is divided where the speech model's pieces
change hands.** A chunk is cut at pauses, so two people who do not pause
between them are one chunk, one transcription, one line. Whisper writes a
chunk in segments — a sentence or so, each timed — and those come for
free: `Transcript.segments`, kept on the line as `pieces` while the
meeting is in memory, never in the file. `SpeakerAssignment.split` gives
each piece to whoever is heard in it and makes a line of each run; a run
under a second stays with the turn before it. No word timestamps, so no
second pass. A turn that changes hands mid-sentence still goes whole to
one of them.

**A voice is a number on the line, not a kind of speaker.** `MeetingLine.voice`
beside `speaker`, so "Me"/"Others" and everything that tests them is as it
was. The name is in the front matter (`speaker-2: Tom`, or
`speaker-2-guess:` when a model gave it) and at the head of each line; a
name reads back to its number through the front matter. A guess never
replaces a name the user gave, and a name may not be "Me", "Others" or
"Speaker 3" — they would read back as something else.

**A model reading for names takes any name it meets.** On a call of
three — the one recording, Claire and Lukasz, all invited by address
alone — Gemma heard "…, Bart?" and named Lukasz's voice Bart, who was
"Me"; a few of Claire's short answers the diarizer had set apart became a
third voice, named Thomas after a child somebody mentioned; and the
invitation was never in the prompt, because a name with an @ in it was
left out. `SpeakerRoster` reads an address as a name
(`MeetingAttendee.personName`), knows who records (`isMe`, from EventKit's
`isCurrentUser`, `(me)` in the file) and `settle` holds every guess to
it. `Diarization.folded` gives a small extra voice back only when it said
under a quarter of the least voice kept and its print is within 0.60 of
one — a number between two others, not a measurement. A calendar that
does not say who records switches off the elimination and cannot rule
their name out.

**A voice is nobody it speaks of, and that is read before any model is
asked.** On a design call of three — four invited, Jessica away — Gemma 3
12B named the first voice Alessandro, though it said "Alessandro's family
and part of my family", and the second Jessica, of whom the first said
"I'll talk to Jessica when she gets back". `SpeakerRoster.spokenOf` reads
the whole transcript for who each voice names — not after "I'm" or "is",
and not inside quotation marks: G quoted a neighbour's "Hey, G, are you
okay?" — and `bySpeech` gives a voice left with one person invited that
person, before the model is asked, under whose name it then stands in the
prompt. Shown the same evidence as a sentence, the model still gave G's
name to the other voice; so the rule goes first and a guess never undoes
it. It needs no more voices than people invited, as the other rules do,
and it is still a guess in the file. A long transcript (over 8,000
characters, with an invitation) is given to the model as its start and
then only the lines that name someone invited, with the line either side
(`SpeakerNamer.evidence`): given all 58,000 characters it misread a
hand-over three times said. `CLIO_NAME_VOICES` runs it on a file.

**A name on the call may have pronouns after it, and a voice may say its
own name.** On a call of three Zoom had "Claire (she/her)": three words,
where the invitation's address gives "Claire Rumore", so the summary said
she was not seen on a call she was on. `SpeakerRoster.withoutPronouns`
takes them off, in `tokens` too, for files already written. And her voice
stayed "Speaker 1" beside Lukasz, whom the window named: "How are you
doing Claire? I'm good" was two people on one line, and "a subscription to
Claire" was Clarity, misheard, so `spokenOf` ruled her out as herself —
and the last voice could not be the last person. Where the window showed
who came (`SpeakerRoster.came`) and every other voice stands already, that
rule no longer asks what the voice says. Tried on a copy of that file with
Lukasz's name confirmed; not on a live call. Why the window did not name
her voice itself is not known: nothing of what it marked is kept.

**Names from the call's window are written from other tools' reports, not
from a call.** `ZoomWindowText` parses "Name, Computer audio unmuted, Video
on, active speaker" on a tile and "Name (Host, me)" in the participants
panel because three open-source tools report the first and one the second
(docs/call-names-plan.md). Clio has not read a call yet: `CLIO_CALL_DUMP`
is the instrument, and its output from a real call is what the parser's
tests should be rewritten against. One real call's file has corrected it
twice since: "Name, No audio connected" is a state like the others, on a
tile and on a row, and a row with "!" or "?" in it is something said in
the chat, not someone. The same file had two people who were on no such
call, from a chat list under another outline; nothing tells those from
participants yet. The strings are English; a Zoom in
another language matches nothing, and the meeting is then named as before.
While the meeting runs, each line of the call is headed with who was
marked speaking through it (`MeetingSession.nameAsItArrives`), on voice
numbers of the call's own; when it stops and the speaker models are
installed those are taken back and the diarizer's voices named from the
timeline instead — a name typed over a live one meanwhile follows the
person to their new number. Without the models the live names are the
names. Settings ▸ Developer ▸ Call window dumps a minute of a call that is
on. The participants line of a saved meeting counts who was on the call,
where that was read.
A call that is a web page — Google Meet, a Slack huddle — is read by
classes instead (`WebCallText`): `kssMZb` on Meet's speaking tile is what
two tools report, and Google's builds will change it; `defaults write
com.bartbak.clio CallWindow.meet.speaking -array …` replaces it without a
release. `AXManualAccessibility` is set on a browser while a meeting
records, so that it builds a tree at all.
`AXEnhancedUserInterface` is not set on anything — one tool needed it to
see who speaks in Zoom, every tool sets it on browsers, and it changes how
the other app's windows behave — unless the probe is told to. A look that finds no window changes nothing: Zoom's window
leaves the tree when minimized or on another Space, and nobody left the
call because of it. Names from the call are guesses in the file, like a
model's, so that one misreading does not teach the voice store a name.

**The summary's Participants are written by the code, not the model.**
The instructions ask for the section and the prompt carries the list
(`participantsHeading`), and that was not enough: told to copy two lines
as they were, Gemma 3 12B wrote eight — everyone the transcript mentions,
"Ajin" and "Magent" among them, words it had misheard. `withParticipants`
takes out whatever the model put under that heading and heads the summary
with the list itself, so the user's own instructions cannot lose it
either. Only people the invitation has are ever listed: those who
accepted, whoever records, and anyone else invited who was seen on the
call. What the window was read as showing has had "Jessica Thornhill, No
audio connected" and "ok, ready!" among its names, and two people from a
chat. A file whose invitation has no answers — every one written before
this, and a calendar that gives none — says nobody "had not accepted";
Summarize Again reads the answers from the calendar again
(`AppCoordinator.event(of:)`), and so does a meeting when it stops.

**A picture of the call finds only people who were invited.**
`CallScreen.seen` searches the text of a picture for each invited name
and nothing else, so no misreading can add a participant. It needs Screen
Recording — the permission the process tap was chosen to avoid — and is
off until turned on; nothing asks for the permission but the toggle. Not
every window is pictured: Slack's own lists everyone the user writes to,
Zoom's has its chats, a browser may show the calendar event and all its
guests, and those are all people invited. `CallScreen.isCall` goes by the
window's title — "Meeting" or "Webinar" for Zoom, "Huddle" for Slack,
"Meet", "Zoom", "Huddle", "Teams", "Webex" or "Whereby" as a word for a
browser — and those titles are from memory, not from a call: a call whose
window is called something else is never pictured, and
`CLIO_CALL_SCREEN` prints every title with the verdict. Someone whose
name on the call is not the invitation's ("aesign", for Alessandro) is
not found. `seen` is beside `joined`, not in it: `joined` is who a voice
can be, and a picture shows who is in view.

**A meeting begun before its call has to go on looking for it.** The call
was looked for once, as the notes started; "Join & Take Notes" starts them
before the call app has the microphone. On 16 Dec 2026 Clio began at
19:59:35, Zoom took the microphone at 19:59:46 and let go at 20:47:39, and
the notes ran until 22:32 (macOS's own log, ControlCenter's "Active
activity attributions"). `CallWatch.joined` is asked on every check while
a meeting has no call to follow; after Keep Recording too, so a call
rejoined is followed again. Tested as a decision, not watched on a call.

**The recorder's name is written in before the model reads.** Told who
"Me" was, Gemma 3 12B still gave what he said of his own computer to the
one he said it to; `MeetingSummarizer.transcript(of:)` replaces the label,
and every piece carries the meeting, its day and who takes the notes. A
heading over six bullets goes back to be shortened, alone.
Tried and taken out (16 Dec 2026): decisions and next steps found in a
pass of their own, each with a quotation looked up in the transcript. It
stopped invented owners, and still reported as decided what one person had
told of another company, missed half the real tasks, and doubled the time.
That words were said is not that anyone agreed to them. And no example
with a name in it goes in a prompt: "Ana, by Friday" came out in a summary.

**A long transcript is summarized a piece at a time even when it fits.**
The same call, 55,000 characters inside Gemma's 32k context, given whole:
a third of the summary was the birthdays of the first ten minutes and the
half hour somebody presented in was one line. `MeetingSummarizer.wholeLimit`
(12,000 characters) is the most given in one request; past it the pieces
are reduced to bullets first — 140 s for that call where one request was
41. The instructions leave small talk out, hold the headings to eight,
and say who "Me" is when the invitation does: bullets say "Me will apply
this", and so did the summary made of them.

**The matcher's thresholds are Biscotti's, not Clio's.** Accept under
0.50, probable under 0.30, sure under 0.20 with three meetings, two of them
confirmed, and nobody else near — calibrated by its author on real meetings
with the same embedder and SpeakerKit release (same person mostly under
0.32, the closest two different people 0.62). Clio's only numbers are
synthetic voices: 0.05–0.11 for one voice across four recordings, 0.85–0.94
between two. `CLIO_VOICEPRINT_REPORT` prints the same two lists from the
real store; move the thresholds on that, not on the test.

**Voiceprints are keyed by a meeting's start, and marked with their model.**
The start is in the front matter and survives a rename; the file name does
not. The mark is the embedder's name, version and variant
(`SpeakerModels.embeddingSpace`): a later macOS that makes SpeakerKit pick
another variant makes vectors that mean something else, and two spaces are
never compared — those voices are simply not recognised until named again.
A voiceprint also carries the address the invitation had for its name,
when it had exactly one: names seen with one address are one person
("Ana R." and "Ana Ruiz"), and someone invited by an address is invited
whatever the calendar calls them. The store is one JSON file in
Application Support, never the meetings folder, which people sync. `VoiceMemory.defaultFile` is the real one even
from `swift run` and the tests' own process: every test passes a file of
its own.

**A summary model left loaded aborts the process at exit.** llama.cpp frees
its Metal device from a static destructor and asserts that nothing is
still allocated on it (`ggml_metal_rsets_free`, `[rsets->data count] == 0`):
quitting within two minutes of a summary was a SIGABRT and a crash report,
and so was every run of `CLIO_SUMMARIZE`, which calls `exit` with the model
it just used. `unloadSummaryModelsBeforeQuitting` frees them first — from
`applicationShouldTerminate`, and before `exit` in the tools. Reproduced
and fixed on the tool (exit 134, then 0, twice); the quit itself goes
through the same function and has not been watched. A plain unload is
enough: an autorelease pool and a pause were tried and were not needed.

**Kept audio belongs to the Markdown file.** Named after it, so
`MeetingMarkdown.write` moves it when a title changes the file's name and
`MeetingLibrary.trash` takes it to the Trash too. Only files named
`*.me.m4a` / `*.others.m4a` are ever deleted by the thirty-day sweep — a
recording of the user's own in the same folder is not Clio's to remove.
With the setting off nothing of the microphone is written anywhere, and
the microphone's side is silence while a dictation is being made, as it is
in the transcript. A meeting abandoned at quit keeps no audio.

**An import is a meeting with a fast clock.** `MeetingImport` drives a real
`MeetingSession` — the file as its system audio, a source that never
speaks as its microphone, `now` advanced by exactly the audio pushed — so
there is one path from audio to Markdown, not two. It pushes ten seconds
at a time and waits while more than two chunks are untranscribed: the
chunks waiting are audio in memory. The whole file is decoded into memory
first, as the diarizer will want it anyway.

**The MCP server speaks to this Mac and to nothing else.** Bound to
127.0.0.1 (`requiredLocalEndpoint`), so no other machine can connect; and
a request whose `Origin` is not this Mac is refused, so a page open in a
browser cannot have the browser ask for it — the check the protocol asks
of a local server. It answers `POST /mcp` with JSON and has no stream to
open: 405 for GET, 202 for a notification. Every tool reads; an id is a
file's name in the meetings folder and is refused if it is a path. Off by
default, because it is the one way anything Clio wrote is read by
something that is not Clio — the README's promise is worded for it.

**A line's time is a comment in the notes, not something beside them.**
`<!--12:40-->` at the end of the line it was written on. In the text, so
it survives every edit, undo and reload with the line it belongs to, and
is nothing at all in any other Markdown reader. `MarkdownStyle` never
shows the comment's own marks, on the caret's line or off it; the time
between them is drawn small. Stamped on Return, with when the line was
begun (`insertText` remembers), only while a meeting records. Taken out
wherever notes are read as words: the summary's prompt, the sidebar's
preview, Copy, the MCP tools.

**Every popup can be shown on request.** Settings ▸ Developer —
the onboarding card at either step, the dictation pill through a whole
dictation, nothing heard and an error, and the three meeting cards — each
the real view, with nothing behind it (`AppCoordinator+Previews`,
`previewPill`). The section is in debug builds and in builds whose
`CFBundleVersion` is still 1, which is every `build-app.sh` build and no
release: `release.sh` stamps the commit count. A new popup belongs there
the day it is written; the ones that existed before it were only ever seen
by arranging a call.

**The day view's panel is the pill's rules over again.** Non-activating,
`orderFrontRegardless`, never key unless clicked (then Esc closes it), no
window shadow — the card draws its own inside a 64-point clear margin, so
the corner inset is 14 less that margin. The hosting view resizes the
window after SwiftUI lays out a change, and AppKit grows a window downward
from its top-left: in a bottom corner that ran off the screen, so every
resize puts the panel back against its corner (`reanchor`).

**The meeting cards go where the day view goes.** Call detected, call
starting and call ended used to sit top right whatever was there. They are
placed and animated by the day view's own rules now (`DayPanelPlacement`):
Settings ▸ Day View's position, the screen the pointer is on, 14 points in,
growing out of that corner and leaving the same way, one window level above
the day view so a card in its corner covers it. Call starting is
`prominent`: drawn at 1.05 (`MeetingOfferController.prominentScale`), over
the middle of the day view's card — which it brings up with it and holds
(`AppCoordinator.holdDayForCall`, `DayPanelController.hold`): the day's own
countdown and the pointer are ignored while the card is up, and when the
card goes, by a button or its 45 seconds, a day it brought up goes with it
and one that was there already carries on counting. Whether Settings shows
the day on wake or before meetings has no say in it; without calendar
access, or the day to show, the card comes alone.

**Both panels refuse `constrainFrameRect`.** AppKit keeps a window's top
out from under the menu bar and counts the clear room for the shadow as
window, so in a top corner the day view's card sat 50 points lower than it
was put — 64 from the menu bar, not 14, as it had in DayView all along.
Measured with the window list, which is how it was found: the card's own
position cannot be read off a screenshot of glass.

**`MeetingCalendar.onChange` has one listener, and it is the day view.**
It runs after every `refresh` — and the call watch refreshes every dozen
checks, the status menu each time it opens — so what hangs off it has to be
cheap and safe to repeat: re-reading a panel that is up, and working out
the next reminder again, which cancels the last.

**Day View is off until turned on.** DayView the app showed the day on
every wake by default, because that was all it did. In Clio that would be
a card nobody asked for, on every wake, for everyone who had already
granted the calendar for meetings — so `dayViewOnWake` starts false, and
nothing was carried over from DayView's own preferences
(`com.bartbak.dayview`).

**"No speech detected", with the pill's bars moving.** The trimmer's
threshold is a fixed loudness — −31 dBFS at the slider's middle — and the
pill's meter is not: it moves to a voice at any level. A voice into a
display's microphone from across a desk peaks under that threshold, and
the whole dictation was thrown away as silence while the bars danced. The
slider now says where a clip is cut when something reaches its threshold;
a clip in which nothing does is trimmed against its own loudest tenth of
a second, and is nothing only when that is under −48 dBFS
(`VoiceActivityTrimmer.faintestSpeech`). Reasoned from the numbers and
tested on tones; the recording that failed was not kept, so that its
loudest moment was between the two is the explanation, not a measurement.

**A dictation that took two seconds was waiting, not transcribing.**
Measured on large-v3 turbo (`DictationLatency`): 0.6–0.8 s from the audio
to the words whether one second was said or six, the same after seven
minutes idle, 65 ms of it detecting the language; a load is a second when
the system has the model's compiled form — and a minute the first time a
process ever loads it. What made "sometimes two seconds" was around that:
the model was loaded at the first key press after every launch, never
before; and during a meeting — one ran six hours unnoticed — the words
waited behind whichever chunk the engine had just begun, up to 25 seconds
of talk. Now the model is loaded at launch where Settings keeps it
(`warmSpeechModel`), and no meeting chunk is started from key down until
the words are pasted (`TranscriptionQueue.dictationInProgress`, driven by
the dictation's state): one already running finishes while the user is
still speaking. Every dictation's time is written part by part to Console
and Settings ▸ Developer (`noteTiming`): mic stop, trim, waited, load,
transcribe, paste — the next slow one says which.

**One WhisperKit pipeline, two callers.** The engine is an actor, but actors
re-enter at every `await` and `transcribe` awaits throughout: a dictation
during a meeting would have run on the pipeline alongside a chunk. Everything
goes through `TranscriptionQueue`, dictation first. Loading too — switching
models mid-chunk pulls the model out from under it.

**Meeting files start with front matter** (`clio`, `start`, `end`, `link`).
The library reads meetings back from the folder, and the human date line is
in the user's locale — parsing it back would break the first time someone
changed their region. The front matter is what is read; the rest is for
people.

**The tap is rebuilt when its clock moves, not only when the default output
changes.** AirPods go into call mode — a new sample rate on the same device —
the moment a call app opens their microphone. `SystemAudioRecorder` listens
on the output device itself, and acts on another queue, because removing a
listener from inside its own callback can deadlock.

**Markdown is rendered, not shown — but never rewritten.** The notes editor
keeps the Markdown in its text (the file, Copy and undo all see it) and hides
the syntax at the glyph level: `MarkdownStyle` marks `#`, `**`, backticks,
link brackets and fences with an attribute, and `MarkdownTextView`, as the
layout manager's delegate, gives those characters null glyphs. Bullets and
checkboxes keep their characters for the room they take, coloured clear, and
are drawn over (`drawDecorations`). The line with the caret shows its syntax
so it can be edited; a read-only editor — summaries, dictations — shows none.
`layoutManager` is touched, so this is TextKit 1; a TextKit 2 rewrite would
have to find another way to hide characters.

**⌘Z in the notes is the editor's own to take.** The editor has an undo
manager of its own (the window's replayed other notes' edits into this
one), and the Edit menu's Undo is SwiftUI's and asks the window's: the
key did nothing, with every edit waiting in the editor's.
`performKeyEquivalent` takes ⌘Z and ⇧⌘Z while the editor has the
keyboard. The editing check calls `undo()` directly and could not see
it; `CLIO_UNDO` sends the key. The menu item itself is still the
window's.

**A list item's second line hangs under its first word.** `headIndent`
on the item's paragraph, as wide as the room its marker takes
(`MarkdownStyle`, `.listMarker`). And a to-do's leading "- " is not hidden
as other syntax is but set at a hundredth of a point and clear: with
nothing but null glyphs at its start, a paragraph's *first* line took the
head indent too, and every to-do moved in by its own hang.

**Never size the notes editor by resizing its own text container.** SwiftUI
asks a representable for its size at several widths — a near-zero one for the
minimum among them — and whichever came last was the width the text was then
laid out at: typing filled a column a point wide, the editor grew, and
nothing could be read. `height(forWidth:)` measures a copy with a layout
manager of its own; the real container only follows the view. The editing
check could not see it — its text view is not inside SwiftUI. `CLIO_TYPE`
types into the real one, in the real window.

**A deadline is a race, not a task group.** Quitting waits for the meeting
for at most ten seconds; written as a task group, the group waited for the
stop that had lost anyway.

**Meetings stream; they do not buffer.** A meeting starts its `AudioRecorder`
with `maxSeconds: 0` and takes samples from `onSamples`. The dictation buffer
is preallocated for the whole recording, which for a two-hour call is half a
gigabyte.

**Microphones are stored by CoreAudio UID, never `AudioDeviceID`.** The numeric
id is reassigned on replug.

**Never measure the pill on the hosting view that is on screen.** Forcing the
visible `NSHostingView` through `layoutSubtreeIfNeeded` / `fittingSize` runs
its layout at the new state's final values and throws away the layout
animation in flight — the capsule snapped to its new width while only the
label crossfaded, for as long as the overlay existed. `OverlayController`
measures a second hosting view that is never shown, bound to a model of its
own so a state can be measured before the visible pill is told about it.
The window itself is never animated either: it grows before the pill does
and shrinks after, and the pill holds to its anchored edge in between —
except during the entrance, when it is centred so the capsule can open from
its middle (`isSettled` is what switches it over; it flips off screen,
never on).

**Fit the window, commit that, THEN change the state.** For a centred
position the window moves by half the growth to stay centred on the pill it
is about to hold. Done in the same update as the state change, SwiftUI saw a
pill whose origin in the window had not changed and grew it from its left
edge while the window jumped left: a lurch, then one-sided growth. `apply`
sets the frame first and forces one layout pass at the *old* state — the one
time forcing the visible view is right, because nothing is animating yet —
and only then writes the state. The centring frame in `OverlayView` sits
inside the state animation for the same reason: outside it, the placement
snapped and only the width eased.

**Idle is never drawn.** The pill fades out saying whatever it said last and
the model is reset off screen. Drawing idle at once shrank the capsule to
nothing while it faded and clipped the last word.

**`injecting` looks exactly like `transcribing` in the pill.** The paste
takes about 150 ms, and a "Pasting" label for that long read as a flicker
between "Transcribing" and "Copied", never as a word. The menu bar still says
"Pasting…".

**The intro card casts its own shadow; its window casts none.** The card
arrives scaling from 0.92 and fading in, and the window's shadow was taken
from it part-way: a smaller, greyer copy of the card stuck off one corner,
its edge a second outline inside the real one. `IntroSurface` draws the
shadow under the card and cut out of it, so it moves with the card, and
the window is `shadowMargin` larger all round to hold it. The same reason
the pill's panel has no shadow, met a second time. The meeting cards —
call detected, call starting, call ended — are done the same way
(`OfferSurface`), so every card has one hairline and one shadow.

**The intro's main button is not `.glassProminent`.** Given a label that
sets its own height, that style drew a rounded rectangle whatever border shape
it was told, and AppKit's blue focus ring with it, which
`.focusEffectDisabled` does not reach. `IntroProminentButtonStyle` is an ink
capsule with glass over it, and the card draws its own ring — 2pt, 4pt out —
on whichever of its buttons has focus. The main button takes focus whenever a
step appears; the ✕ only when tabbed to.

**The overlay tool modes do not start Sparkle.** From a bare `swift run`
binary its first-launch permission alert is modal, blocks the main actor, and
with it every timed step the `sequence` tool takes.

**The app icon must be re-fitted, not shipped as exported.** Icon Composer's iOS
exports fill the canvas because iOS masks icons itself; macOS does not, and
expects the body inset on the 824/1024 grid. `make-icon-master.swift` does that
and `make-iconset.sh` builds the `.icns` — a full-bleed export renders oversized
beside every other app.

**`grep -q` in a `pipefail` pipeline is a race.** grep exits on first match,
the producer dies of SIGPIPE, and the pipeline reports failure — but only when
the producer is slower. This made releasing fail at random. Capture output
first, then match.

**Sign every Mach-O inside Sparkle, not just the bundles.** It ships a bare
`Autoupdate` executable alongside `Updater.app` and two XPC services. Missing it
fails notarization, not the build.

## What is proven, and what is not

Verified by something repeatable:

- transcription, end to end, against the real model (`Integration`)
- long recordings are not truncated (`LongAudio`, 60s, three windows)
- every built-in and USB microphone starts, delivers buffers at the pace the
  meter expects, and is the one that was asked for after switching between
  them — the sweep, 40 cycles, run four times over without a failure
- the update chain: signature verifies against the file GitHub serves, and a
  tampered copy is rejected
- a quarantined download passes Gatekeeper
- startup latency, measured per phase
- a dictation's latency on the installed model (`DictationLatency`):
  0.6–0.8 s, no worse after seven minutes idle; and meeting chunks holding
  for a dictation, on a scripted engine (`MeetingTests`)
- freeing a model gives the memory back (`ModelResidency`): large-v3 turbo
  adds 201 MB to the process and 42 MB of that stays behind; Qwen3 4B adds
  1.3 GB and 1 MB stays; a load after a free works, three seconds for turbo
- the summarizer on a scripted model: one request when the transcript fits,
  pieces then bullets when it does not, the notes leading the last prompt, a
  model's thinking cut out of the answer (`SummaryModelTests`); the catalog's
  summary models, their discovery, download and deletion, and models linked
  from elsewhere — a folder, a GGUF, Delete leaving the original (`ModelTests`)
- system audio through the process tap, on built-in speakers
  (`CLIO_SYSTEM_AUDIO_TEST`), and a whole meeting — both streams, the queue,
  WhisperKit, the Markdown and an Apple Intelligence summary
  (`CLIO_MEETING_TEST`, `say` through the speakers)
- an hour of meeting through a real session and the real model
  (`LongMeeting`): large-v3 turbo transcribes it in about two minutes, both
  sides, and resident memory goes from 55 MB to a 161 MB peak — under the
  test's limit, but not flat, and not yet explained
- the tap is allowed to hear, on this Mac with the permission granted:
  the probe's tone comes back in about half a second (`CLIO_SYSTEM_AUDIO_PROBE`)
- a summary by a downloaded model (`SummaryModelIntegration`, Qwen3 4B): a
  short meeting in 0.8 s in a 4k context under a 32k ceiling, a title from
  the summary, the user's own instructions followed in place of Clio's
- Settings ▸ Model as an 8 GB Mac lists it — Qwen3 4B recommended, Gemma 3
  12B dimmed with no download and the reason — and the summary's
  instructions open in Settings ▸ Meetings: looked at, not clicked
- the speaker models (`SpeakerIntegration`): downloaded through
  `ModelManager` (17 MB), loaded from Clio's folder with `download: false`,
  two of macOS's voices told apart turn by turn on the meeting's clock; and
  a whole call — a real session, Whisper, the models, Qwen3 4B — written
  out as Me / Daniel / Karen: one said her name, one was asked by name and
  answered; with the two invited, as Daniel Lee and Karen Holt, and a third
  invitee who never spoke given to nobody. No audio left behind
- a voice named in three meetings is recognised in a fourth, from other
  words, and the other voice is not taken for it (`SpeakerIntegration`,
  `voicesAcrossMeetings`) — on the real models, with synthetic voices
- a recording of two voices, imported through Whisper, the speaker models
  and Gemma 3 12B: 34 s in 8 s, both named from how they greet each other,
  summarized (`SpeakerIntegration`, `anImportedRecording`)
- Gemma 3 12B writes summaries (`SummaryModelIntegration`): 2.7 s for a
  short meeting, a title, the user's instructions followed, and a point
  that is only in the notes ("where do we park monday?") given a heading
  of its own
- the MCP server over real HTTP on the loopback address (`MCPTests`): a
  question answered, a page elsewhere refused, only `POST /mcp` heard
- a question and its answer said without a pause, transcribed as one line,
  come out as a line each on the right voices (`aSharedLine`)
- a chat about a meeting (`MeetingChatTests`, on a scripted model): one
  request when the transcript fits, pieces then an answer when it does
  not, the newest turns kept; and in the real window on the sample
  meeting with Gemma 3 12B (`CLIO_CHAT_SHOW`): a question answered in
  2 s, the summary reworded as a message
- both Parakeets (`ParakeetIntegration`): downloaded through
  `ModelManager` — five entries each, 483 and 464 MB — loaded from that
  folder through `SpeechEngine`, on macOS's own voice: a sentence in
  about 40 ms, 17 s in 140 ms (v3) and 75 ms (v2), silence as nothing,
  German written as German by v3; a load is 11 s the first time a model
  is ever loaded and a tenth of a second after
- a meeting's vocabulary as Whisper's prompt does not empty the transcript
  (`SanitizerIntegration`)
- segmenting, echo removal, the queue's order, calendar matching, call
  detection decisions, a whole session on fake sources (drain on stop,
  wall-clock gaps, the mic muted while dictating, the summary), the Markdown
  round trip and the library's scan, search, edits and grouping:
  `MeetingTests`

Not verified, and worth knowing:

- **`InputCapture` on a Bluetooth headset, on an iPhone, and following the
  system default when it is one of those.** The sweep leaves them out unless
  told otherwise, and it has not been told otherwise since the capture was
  rewritten. AirPods as the default input is how this app is actually used.
- **the level in Settings ▸ Audio, on screen.** It builds and the monitor
  behind it is the recorder the sweep exercises, but nobody has watched the
  bar move, or confirmed the microphone is let go when the window closes.
  The mark for where speech begins moves with the Sensitivity slider
  (seen); the bar lighting grey short of it and in the accent past it has
  not been, for the same reason — `swift run` cannot open a microphone.
- **a dictation during a real meeting, timed.** The hold is tested on a
  scripted engine; nobody has dictated into a meeting that is recording
  and read the timing line. Nor has the model loading at launch been
  watched — the line's "load 0" on the first dictation after a launch is
  what would show it. The model is not loaded again after a wake; whether
  sleep costs the first dictation anything is not known.
- **paste-back into other apps.** §5.7 asks for Terminal, Safari, Slack and a
  full-screen app. Nobody has done it. It is the highest-consequence untested
  path in the app.
- **Sparkle actually installing an update.** Every link has been checked
  individually; the whole chain has never been watched run.
- **a first click on the offer card.** It accepts first mouse and may become
  key, which is the documented fix; a click sent inside the app cannot tell
  that from the old panel, and a click posted system-wide would move the
  user's pointer, so nobody has clicked it for real.
- **meetings on a real call.** The tap has heard `say`, not Zoom or a browser
  call; the offer and the auto-stop have only been tested as decisions, not
  watched against an app opening and closing its microphone; and the tap has
  not been run with headphones or AirPods as the output. A rate change on the
  built-in speakers rebuilds it and keeps hearing (`CLIO_SYSTEM_AUDIO_FLIP_RATE`);
  a Bluetooth device has not been tried.
- **the calendar prompt and EventKit reading real events.** Matching is
  tested on values; nobody has granted access and seen a meeting named.
- **a refused system-audio permission.** Assumed to deliver silence, as it
  does for a tap with nothing playing; not seen. The probe's "refused" rests
  on the same assumption: turn System Audio Recording off for Clio and run
  `CLIO_SYSTEM_AUDIO_PROBE` — it should say refused. Nobody has listened
  for the tone either; it is meant to be inaudible at any volume.
- **the held-microphone rule against a real call app.** A call is offered
  after two checks on the microphone; that Zoom or Teams opening it for a
  moment at launch is what the first check lands on is the reason, not
  something watched.
- **the call's window, at all.** Everything in `CallWindow` is tested on
  strings other tools report and on made-up looks; the reader has never
  been pointed at a call. Not known: whether the Zoom installed here says
  "active speaker" on a tile, with or without `AXEnhancedUserInterface`;
  what a look costs on a large call (bounded at 2,500 elements and 0.35 s);
  what the tree is while sharing a screen, in speaker view, or with the
  window on another Space; whether a browser shows a page's classes with
  `AXManualAccessibility` alone, whether Meet's and Slack's classes are
  still the ones written here, and whether 8,000 elements in 0.8 s reaches
  the tiles of a large Meet call; whether Zoom's display names match the
  invitation's well enough to find who records when the panel is closed.
  The Settings toggle has been looked at in the tool, where Clio has no
  permission; not in the installed app, and not switched.
- **a picture of a call, at all.** `CallScreen` is tested on lines of
  text written by hand; `CallScreenReader` has never been run — not the
  capture, not Vision on a gallery of tiles, not the watcher against an
  app coming to the front. Not known: what the call windows of Zoom, a
  Slack huddle and Meet are titled here, whether names on small tiles
  are read at 2,560 pixels, what a picture and its reading cost, and
  whether macOS asks again every month for the permission. The toggle
  has not been looked at or switched. Nor has the calendar's answer been
  seen arriving: `accepted` is EventKit's `participantStatus`, and
  Summarize Again from the tool has no calendar — the summary of a real
  meeting came out with Participants at its head (Gemma 3 12B, 124 s),
  from what the window had been read as, with nobody marked accepted.
- **voices on a real call.** Everything above is synthetic voices, clean
  and far apart (0.85 and more between them). People on one call, on one
  codec, some of them on a speakerphone in one room, are the real test and
  nobody has run it. A turn that changes hands inside one of Whisper's
  own segments still goes whole to one of them.
- **the invitation's rules on a real call.** `settle` and `folded` are
  tested on values, and the scripted calls still come out right with the
  new prompt (`SpeakerIntegration`, Gemma 3 12B). The call they were
  written for cannot be run again — its audio was deleted, as it should
  be — so whether its third voice was within 0.60 of Claire's is not
  known, nor whether EventKit marks the user on that calendar.
- **recognising a real person.** The thresholds are borrowed and the only
  voices tried are synthetic. Whether a colleague on AirPods one day and a
  laptop the next is one voice, and whether two colleagues are two, is
  what `CLIO_VOICEPRINT_REPORT` is for once there are named meetings.
- **short meetings split a voice.** Two five-second turns by one voice
  came back as two speakers, 0.52 apart: too far to merge without merging
  different people. Seen once, in a 22-second test call; not on longer ones.
- **the voice controls in Settings ▸ Model ▸ Speakers**, and trashing a
  meeting taking its voices: written, tested underneath (`VoiceMemory`),
  not clicked.
- **naming a voice, by clicking.** The transcript with one voice named and
  one a number, and the Speakers row in Settings ▸ Model, have been looked
  at (`CLIO_MEETING_PANE=transcript CLIO_LIBRARY_SHOW=1`). The popover a
  click on a name opens has not: nothing here can click it.
- **a summary after a voice is renamed.** It still says the old name;
  Summarize Again fixes it, and nothing does it for you.
- **Gemma 3 12B's memory.** It writes summaries (above); what its context
  really costs has not been measured — the ceiling for it is an estimate
  scaled from Qwen3 4B, which is no longer installed on the Mac this is
  developed on.
- **an MCP client.** The server is tested with URLSession. No app that
  speaks the protocol — Claude, LM Studio — has been pointed at it, and
  the Settings toggle has not been turned on in the app.
- **`clio://` links.** Parsed and built in tests; the scheme is in the
  Info.plist, and nothing has been opened with `open clio://…` — it needs
  an installed build.
- **the card when a calendar call starts, and the countdown before a
  meeting stops itself.** Decided in tests (`CallWatch.starting`); neither
  has been seen, and the countdown changes what happened before: the
  meeting stopped at once.
- **the Homebrew cask.** `Casks/clio.rb`, written and syntax-checked; not
  run through `brew audit`, and nobody has run `brew tap petit-software/clio
  https://github.com/petit-software/clio` against it — it is not on `main`
  yet.
- **a note's time, written in a real meeting.** The editing check stamps
  lines and finds a click; nobody has typed notes during a recording and
  then clicked a time to hear it.
- **playing kept audio, on a real meeting.** Play pressed in the real
  window on the sample meeting (`CLIO_PLAY`): the time advances and the
  process tap hears its tone. Not heard: a recorded meeting, both sides
  in step, a click on a time, or the player on the page of a meeting
  that has just stopped — that one is written and has no tool. The files
  are written and are the right length (`MeetingTests`, keepsAudio).
- **an import from the app.** The importer is proven underneath; the menu
  item, the drop on the window, the progress row in the sidebar and
  Stop Importing have not been used.
- **the thirty-day sweep on real files**, and audio kept across a real
  meeting with a real microphone.
- **Parakeet in the app.** Proven underneath only. Nobody has seen its
  rows in Settings ▸ Model, downloaded one from there, dictated with it,
  or run a meeting on it. Its memory has not been measured
  (`ModelResidency` loads Whisper), nor a real voice, a long recording,
  or one linked from elsewhere.
- **an 8 GB Mac.** The speech model is freed before a downloaded summary
  model loads there (`makeRoomForSummary`), and the ceiling is 8k; both are
  decisions tested on numbers, on a 64 GB machine.
- **the summary's instructions, typed into.** The editor opens and shows
  Clio's own; nobody has typed in it, pressed Reset, or run a summary from
  the app with changed ones — only through the test.
- **a meeting renamed by the model, in the app.** The session renames the
  record and its file (`MeetingTests`); the library window following a file
  that changes name under it at the end of a meeting has not been watched.
- **the server's name for an event, over time.** That the id changes is
  seen: notes taken at 17:03 for a repeating Google Calendar event hold
  one id, and `CLIO_CALENDAR_REPORT`, which now prints each event's id
  and key, gave the same event another two hours later. The key
  (`…@google.com/RID=…`, one per occurrence) is assumed to stay; nobody
  has watched it across a sync, and other calendar servers have not been
  looked at. The picker has been opened and has moved notes on the sample
  library (`CLIO_ASSIGN_SHOW`); the menu item has not been clicked, nor
  used on a real calendar.
- **merging and hiding, by hand and on a real calendar.** The agenda is
  tested on values; the merged row's gradient, the Hidden section open
  and closed, and the fades at rest and scrolled have been looked at on
  the sample day. Nobody has clicked the Hidden title, picked Unmerge,
  Merge, Hide or Show from a menu, pressed a toast's Undo for them, or
  switched the Settings toggle — nothing here can — and no real calendar
  with a meeting on two accounts has been shown.
- **focus in the library window, by hand.** A still of the window shows
  no ring; nobody has pressed Tab in it, toggled the sidebar and looked,
  or dragged the window down to its 780 points.
- **the day view, anywhere but a made-up day.** The card has been looked at
  on sample events (`CLIO_DAY_SHOW`, timeline, top right) and the tab in
  the Settings window; its decisions are tested on values (`DayViewTests`).
  Not seen: a real calendar's day, the card on wake or after an unlock,
  the card before a real meeting, the count holding under the pointer, a
  click on an event's link, the list layout and the border countdown, the
  menu item, and every control in the tab — nothing here can click them.
  The meeting cards in the day view's place have been measured (same
  corner, call starting centred on the day's card at 1.05, the day coming
  up with it and both gone at 45 s — by the window list) and looked at
  still; their entrance and exit have not been watched frame by frame, nor
  any of it on a second screen.
  The made-up time reads a minute early (13:29 for 13:30), as it did in
  DayView.
- **the toast, the Copy check and the play button, by clicking.** Both
  toasts and the hover's play button have been looked at in the real
  window (`CLIO_TOAST_SHOW`), and Undo hears a click sent inside the app;
  trash-and-restore and a dictation put back
  are tested underneath. Nobody has picked Copy from a ⋯ or an address from the participants' menu, pressed Undo,
  watched five seconds run out, or pressed the foot's Copy and seen the
  check — nothing here can click them.
- **Discard Progress, by hand.** The session writing nothing after it is
  tested (`MeetingTests`); the menu items, the two confirmations, the
  event picked again afterwards, Undo, and a recording discarded while a
  real microphone runs have not been clicked or watched.
- **the chat, by hand.** The panel has been looked at, the title cut short
  beside it and the window widening itself from 800 points, and a question
  asked through the tool; its ✕ and the window going back when the chat
  closes have not been tried. Asked "What is my name?" through
  the tool, Gemma 3 12B answered with the Mac account's; the chat's
  instructions have been looked at open in Settings and not typed into; nobody has clicked the bubble, typed in the
  field, pressed Stop, Clear or an answer's Copy, or asked a second
  question that leans on the first. Apple's model has not been asked
  anything, nor a transcript long enough to go piece by piece on a real
  model.
- **the UI has no tests.** `ClioUI` is a library the test target could import,
  but nothing does yet. Previews cover the states; no assertions do.

## Open

- `scripts/release.sh` falls back to a keychain profile named `scribe-notary`,
  left from before the rename. notarytool credentials cannot be renamed without
  the App Store Connect key.
- The overlay's level meter and the menu bar mark are drawn separately and do
  not share code, though they share a design — and their
  readings: the mark's four bars move to the meter's bands (the dot's left
  out), eased six tenths of the way each thirtieth of a second, which is
  the pill's 0.12 s. Before, the mark moved all four to one level, in eight
  steps, on another envelope, and read as the slower meter. Not watched
  side by side: nothing here can open a microphone.
- `HotkeyTests`' "Push to talk ends on the release of the chord that started
  it" counts ten milliseconds against sixty on the main actor and fails about
  half the time in a full `swift test`. It passes alone, every time.
  "Push to talk with a three-key chord ends when any one key is let go" is
  its sibling and fails the same way, less often.
