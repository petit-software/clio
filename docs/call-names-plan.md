# Names from the call window

Plan for naming a meeting's voices from the meeting app itself, read
through the macOS Accessibility API, instead of guessing from the
transcript. Written 2 Dec 2026, after the Tuesday pin-up came out with both
voices under the wrong names.

Every step says whether it changes what the user sees.

## Why

The calendar says who was invited. It cannot say who joined, or which voice
is whose. On 1 Dec the model named one voice Alessandro — a name that voice
said of somebody else — and the other Jessica, who was away. The transcript
rules added since (`SpeakerRoster.spokenOf`, `bySpeech`) make a wrong guess
less likely; they do not make a name certain.

The meeting app knows both things, and shows them.

## What other tools found

Read from their source, not tested here. All small projects.

| App | What is read | Found by |
|---|---|---|
| Zoom, desktop | Each video tile's accessibility description: `Gui Lima, Computer audio unmuted, Video on, active speaker` — the last part only while that person talks | Nutola, Ayrvo, cora, independently |
| Zoom, participants panel | An outline of rows, `Alice Smith (Host, me)`; only while the panel is open | transcribeer |
| Google Meet, in a browser | No text. A CSS class on the speaker's tile, read through the tree and matched to the nearest name by position; the class names are obfuscated and change with Meet's builds | thread, wisprnote |
| Teams | Disputed: thread reads style classes on the active tile; wisprnote says there is no speaking signal and deduces the speaker only when one person is unmuted | thread, wisprnote |

What they paid to learn:

- Dump a real call first, write the parser against the dump. memoe and cora
  each shipped a parser written from a guess that never matched a call.
- Zoom's window leaves the tree when minimized or on another Space. Keep
  the last roster; do not blank it (Nutola).
- Every attribute read is a round trip to the other app. Nutola polls every
  400 ms and skips the walk when the tree has not changed.
- The strings are English. A Zoom in another language will not match.
- cora had to set `AXEnhancedUserInterface` on Zoom before the speaking
  marker showed. That changes the other app's behaviour, so Clio does not
  set it unless the probe shows nothing without it.

Sources: Nutola/Nutola, d4rk413x21/Ayrvo, mkdsrt10/cora-ai-meeting-notes,
moshebe/transcribeer, memoe-app/memoe, salesforce-misc/thread,
migavel508/wisprnote-AI (AGPL — facts only, no code), BroToolbox/BroScribe,
envisioning/starlings-source.

## Steps

### 1. Probe — UI change: no

`open -n -W --env CLIO_CALL_DUMP=120 --stderr /tmp/call.txt /Applications/Clio.app; cat /tmp/call.txt`: the call app's
accessibility tree, sampled once a second, every node whose text changed
written to a file. Run on a real Zoom call, with someone else talking.
A dump with the names changed is checked in as a test fixture.

**Gate.** If the dump does not show `active speaker` on the tiles of the
Zoom installed here, the plan changes at this point.

### 2. Parser — UI change: no

`ClioCore/CallWindow`: tile descriptions and panel rows into a name, mute
state, "this is me" and "is speaking". Pure, tested on the strings above
and then on the fixture.

### 3. Reader — UI change: no

`ClioCore/CallWindowReader`: while a meeting records and its call app is
Zoom, poll off the main thread and keep, on the meeting's clock, who is in
the call and who was marked speaking when. Uses the Accessibility
permission Clio has for dictation; without it, nothing is read and nothing
is asked.

### 4. Who came — UI change: no (optional part: yes)

Those read from the call replace the invitation as the people a voice can
be (`joined:` in the file's front matter). Someone invited and away is no
longer a candidate; names are the call's display names, not an address's
first word.

Optional, **UI change: yes**: the participants menu under a meeting's title
shows who joined rather than who was invited. Not started.

### 5. Voices from the speaker timeline — UI change: no

At stop, each voice the diarizer found gets the name the call marked as
speaking through most of that voice's lines. Before the transcript rules
and before the model, which stay as the fallback. Still a guess in the
file: one misreading must not teach the voice store a wrong name.

### 6. Setting and wording — UI change: yes

- A toggle in Settings ▸ Meetings, "Read names from the call window", on by
  default, and its entry in Settings' search.
- Text only: the Accessibility permission's explanation says it is for the
  shortcut and pasting. It has to say names are read from the call window
  too. So does the README's promise.

### 7. Names while the meeting runs — UI change: yes. Later.

"Others" lines named as they arrive, not at stop. No new control, but the
live transcript behaves differently and a line needs a name before it has
a voice.

### 8. Google Meet and Slack huddles — UI change: no (the toggle's text only)

Brought forward on 2 Dec: Zoom alone is not where the calls are. A call
that is a web page says who speaks in no words; the page puts a class on
the speaker's tile, and a browser's accessibility tree carries the page's
classes (`AXDOMClassList`). `WebCallText` takes a tile for a participant,
the text at its bottom-left corner for their name, and a speaking mark
inside it for who speaks.

- Google Meet, in Chrome, Arc, Edge, Brave, Vivaldi and Safari: speaking
  `kssMZb` (thread and wisprnote agree), tile `oZRSLe` (wisprnote).
- Slack huddles, in Slack: `p-huddle_peer_tile__overlay--active_speaker`,
  `p-huddle_peer_tile` (wisprnote).

Meet's classes are artefacts of Google's build and will change. Each is
replaced with `defaults write com.bartbak.clio CallWindow.meet.speaking
-array …` (and `.tile`), no release needed.

A Chromium browser builds its tree only for something that asks.
`AXManualAccessibility` is set on the browser while a meeting records;
`AXEnhancedUserInterface`, which the other tools set and which changes how
windows behave, only by the probe when told. Whether the first is enough
is the first thing the probe has to say.

    open -n -W --env CLIO_CALL_APP=meet --env CLIO_CALL_DUMP=120 --stderr /tmp/call.txt /Applications/Clio.app; cat /tmp/call.txt

### 8½. Teams — UI change: no. Later.

Behind a probe of its own: thread reads style classes on the active tile,
wisprnote says Teams marks nobody as speaking. Not started.

### 9. Developer aids — UI change: no (optional part: yes)

A report of what the reader saw in a meeting, as a command.

Optional, **UI change: yes, developer builds only**: a "Dump call window"
button in Settings ▸ Developer. Not started.

## Decisions taken

- A name read from the call is a guess until the user confirms it.
- `AXEnhancedUserInterface` is not set on another app by default.
- Zoom, Google Meet and Slack. Teams waits for a probe.

## Open

- Which language Zoom is set to here. Not English: step 2 needs those
  strings from the dump.
- Whether the optional parts of 4 and 9, and step 7, are wanted.

## Status

2 Dec 2026. Everything written; nothing here has read a real call.

| Step | State | UI change |
|---|---|---|
| 1 Probe | written; reaches the app through `open`; not yet run on a call | no |
| 2 Parser | written against the strings other tools report; no fixture yet | no |
| 3 Reader | written; never seen a call | no |
| 4 Who came | written; tested on values | no |
| 4 optional: participants menu | written: "3 on the call", and the menu lists them over those invited; saved meetings only — a live one shows who was invited until it stops | yes |
| 5 Timeline | written; tested on values and through a session | no |
| 6 Setting and wording | toggle, its search entry, Settings' and the onboarding card's permission text, the README | yes |
| 7 Names while the meeting runs | written: a line of the call is headed with who was marked speaking through it as it arrives; with no speaker models installed that is how it stays, with them the diarizer's voices take over at stop | yes |
| 8 Meet and Slack | written from other tools' class names; never seen a call | text only |
| 8½ Teams | not started: the two tools that read it contradict each other, and a wrong marker would put wrong names on lines | — |
| 9 Developer aids | the command, and Settings ▸ Developer ▸ Call window: Zoom, Google Meet, Slack — a minute's dump, shown in the Finder | yes, developer builds |
