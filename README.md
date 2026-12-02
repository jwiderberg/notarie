# Notarie

Notarie is a Mac menubar app that records your meetings, transcribes them on
the Mac itself, works out who said what, and drops the result as a Markdown
file into a folder you pick.

## Getting started

You need a Mac with an Apple chip (M1 or newer) running macOS 15 or later.
To check, open the Apple menu and choose About This Mac: "Chip" should say
Apple M-something, and "macOS" should show 15 or higher. You also need about
3 GB of free space for the speech models.

To install it:

1. Open the [latest release](https://github.com/jwiderberg/notarie/releases/latest)
   and download the file named `Notarie-<version>.zip`.
2. Double-click the downloaded file to unzip it, then drag Notarie into your
   Applications folder.
3. Open Notarie from Applications. It doesn't appear in the Dock; look for a
   small microphone icon in the menu bar at the top right of the screen.

The first time it opens, a setup window walks you through four steps. It asks
where to keep your transcripts (the suggested folder in Documents is fine),
asks for access to the microphone, and sends you to System Settings to allow
recording the audio from the call. In System Settings, find Notarie under
Privacy & Security › Screen & System Audio Recording and switch it on. If
macOS asks to quit and reopen Notarie, let it. The last step offers two
extras, cloud transcription and a calendar reminder; you can skip both.

Notarie used to be called Minnas. If you used Minnas, quit it before you open
Notarie for the first time. Notarie then moves your recordings and settings
over, and copies your OpenAI key if you saved one (macOS may ask once whether
Notarie can read it). macOS doesn't carry the microphone and audio permissions
over to a new name, so setup asks for them again. When it's done, drag
Minnas from Applications to the Trash.

To record a meeting:

1. Join the call as you normally would, in Teams, Zoom, Meet or anything
   else.
2. Click the microphone icon in the menu bar and choose Start Recording….
   Pick the meeting or type a name, then click Start. The icon turns into a
   red dot with a timer while it records.
3. When the meeting is over, hold down the Option key, click the red dot and
   choose Stop Recording.

There's a quicker way too: press Control-Option-Command-R (⌃⌥⌘R) in any app
to start a recording named after the date and time, and press it again to
stop. While recording, a plain click on the red dot hides the timer and the
level bars, for when you share your screen; click it again to bring them
back.

Notarie then turns the recording into text on your Mac. That takes a few
minutes for an hour-long meeting; the very first time it takes longer,
because it downloads the speech models first. The transcript shows up as a
file in the folder you chose, and you can also open it from the icon's
Recordings menu. Your words are labelled "Me" and everyone else's "Them".
Headphones or speakers both work.

For a meeting in a room with no call, start a recording the same way and
keep the Mac on the table. You can also record on your iPhone with the Voice
Memos app and bring it in afterwards with Import Voice Memos… in the menu
(it needs one more permission, explained under
[First run and permissions](#first-run-and-permissions)).

If the transcript only has your side and nothing from the others, the
permission to record the call's audio is missing. Check it in System
Settings as described above and try again.

Always tell people in the meeting that you're recording it. It's just good
manners and in many places the law requires their consent.

## Who said what

A transcript is only half useful if it says "Them" for everyone, so Notarie
puts names on the voices, and everything it needs for that happens on the
Mac.

Your microphone and the call's audio are recorded separately, so your own
words are always "Me". The other side is split by voice with an on-device
diarization model into "Them (A)", "Them (B)" and so on. Those letters then
get names from whatever is at hand:

- The calendar. In a 1:1 the other guest's name is used straight away, and
  for a bigger meeting the guests are offered as names to pick.
- The call window, if you turn on "Read the call window for names". Notarie
  reads the names on the Zoom, Teams or Meet tiles, who is highlighted while
  speaking and the live captions, and matches them to the voices.
- You. Recordings › the recording › Speakers… plays a clip of each voice
  next to a name field with suggestions. Saving rewrites the transcript
  without transcribing it again, and delivers it again.
- Earlier recordings, if you turn on "Ask about voices across recordings".
  Notarie keeps an encrypted voiceprint for each voice and, when a new one
  sounds like someone you have heard before, asks under Voices… whether they
  are the same person, with a clip of each. Answer Same and the name you gave
  before carries over; answer Different and it won't ask about that pair
  again.

Nothing is named on a guess. A name comes from the calendar, the screen or
your own answer, and the voiceprints never leave the Mac. How each part works
is under How it works, and what is stored is under Privacy.

## Background

I work across many platforms: Teams, Zoom, Meet... Each platform's own notes
feature covers that platform only and needs its own licence: Teams'
intelligent recap wants Teams Premium or a Microsoft 365 Copilot seat
([Microsoft Learn](https://learn.microsoft.com/en-us/microsoftteams/intelligent-recap-calls-meetings)),
Meet's "Take notes for me" wants a Gemini or AI Meetings add-on on the
organiser's account, so a guest gets nothing
([Google Meet help](https://support.google.com/meet/answer/14754931)).

Then there's the bots in calls, with note-taking services joining the
meeting as a participant, and other people's bots joining yours (sometimes
for meetings their owner isn't attending).

In August 2025 Otter.ai was sued by a man who had never had an Otter
account; another attendee's bot had recorded him on a Zoom call
([NPR](https://www.npr.org/2025/08/15/g-s1-83087/otter-ai-transcription-class-action-lawsuit)).
The University of Washington blocked Read AI from its Zoom and Teams because
the bot was sitting in meetings its own users had skipped
([UW-IT](https://it.uw.edu/guides/security-authentication/read-ai-deactivation/)).
Teams now puts unregistered bots in a lobby bucket labelled "Suspected
threats" and makes the organiser confirm each one
([SecurityWeek](https://www.securityweek.com/microsoft-adds-new-teams-controls-to-block-unauthorized-ai-bots-from-meetings/)),
and Meet tags third-party bots at the door
([UC Today](https://www.uctoday.com/security-compliance-risk/google-meet-launches-update-to-better-screen-suspicious-bots/)).

More recently there's hardware with a plan attached. The AI recorders avoid
the bot by selling you a device, then charge for the transcription. A Plaud
comes with 300 minutes a month; after that it's $8.33 a month for Pro or $20
for Unlimited, billed yearly, more if monthly
([Plaud pricing](https://www.plaud.ai/pages/plaud-ai-plan-pricing)).
The audio goes to their servers and, like Whoop, the device is just a key to
the subscription.

Either way, you're likely to end up with a multitude of services holding
your transcripts, offering no integration or standard formats (at best
tedious manual workarounds) across services, bots and hardware. Which all
sucks if you, like me, work across many platforms.

At the same time, all the audio is already coming out of your MacBook with
Apple silicon, which runs Whisper on its own Neural Engine. And your
iPhone has excellent microphones, ample storage with iCloud sync, and the
Voice Memos app.

Notarie came about as a solution to cut through the platform lock-in
nonsense, reuse your phone as the hardware for physical meetings, and keep
all your transcriptions, regardless of platform, local and in an open format
(Markdown) you can import into a note organiser like Obsidian, an LLM
workspace like Claude Cowork, etc. The Markdown file carries metadata from
the meeting invite (if you enabled the EventKit integration), which helps
when organising and gives LLMs useful context.

## How it works

- Notarie captures the audio your Mac plays and the audio your microphone
  hears, so Zoom, Teams, Meet, FaceTime and a browser tab all look the same
  to it.
- Transcription runs on the Apple Neural Engine with
  [WhisperKit](https://github.com/argmaxinc/WhisperKit). Speakers are told
  apart on the device too, with an on-device diarization model from
  [FluidAudio](https://github.com/FluidInference/FluidAudio).
- Your microphone and the other participants are recorded and transcribed as
  separate tracks, so the transcript always knows which side is "Me" and
  which is "Them". When several people speak on the far side it's split
  further into "Them (A)", "Them (B)" and so on. A meeting held in the room,
  with no call, has everyone on the microphone; then the microphone's voices
  are split into "Speaker (A)", "Speaker (B)" instead.
- With "Read the call window for names" on (Settings › Transcription), the
  recorder also reads the meeting window while it records: the names on the
  video tiles, who is highlighted as speaking, and live captions if they are
  turned on. Afterwards "Them (A)" becomes the person's name, the other
  person in a 1:1 call is named even without a calendar invite, names are
  spelled the way the screen spells them, and a caption line the
  transcription missed is added, marked `[captions]`. It needs the Screen
  Recording permission. Only the text is kept, on your Mac; the screenshots
  are thrown away as soon as they are read. The meeting window is picked
  automatically; to read another one, Option-click the menu bar item while
  recording and choose it under Call Window.
- To give "Them (A)" a name, open the menu › Recordings › the recording ›
  Speakers…. Each voice has a clip to play and a name field. Its list
  offers the calendar invite's attendees (when the recording is linked to
  an event), the people the call window showed and people you named before;
  you choose who is who. With "Suggest names from macOS Calendar" on
  (Settings › Calendar, `SUGGEST_INVITEES`, off by default), it also offers
  the guests of the events in the Mac's Calendar app at the time of the
  recording, linked or not; those are only shown, never stored or sent.
  Saving rewrites
  the transcript from the kept segments (`results.json` in the recording's
  folder), without transcribing again, and delivers it again. A
  re-transcription keeps the name of a voice that speaks at the same times.
  A transcript made before this existed has to be re-transcribed first.
- Under Settings › Calendar you choose which of the Mac's calendars Notarie
  reads (all of them until you choose). A meeting in two of them counts
  once, and ones you declined are left out.
- With "Ask about voices across recordings" on (Settings › Transcription,
  `RECOGNIZE_VOICES`, off by default), the app compares the voices of
  different recordings and asks, under the menu's Voices…, whether two of
  them are the same person: Same, Different or Not Sure, with a clip of
  each. Two voices can be linked before either has a name; naming one names
  both, in their transcripts too. Nothing is linked or named without your
  answer, and "Different" is remembered. It keeps a voiceprint of each
  speaker with at least 15 seconds of speech, so read Privacy first.
- When the call plays on the Mac's speakers, your microphone hears the other
  side too. Before transcribing, the recorder removes their voice from your
  track with WebRTC's echo canceller (the one in Chrome and Meet), using the
  recorded system audio as the reference. It runs on the saved files after
  the call, so nothing touches your microphone while you talk, and the
  recording itself is kept as it was. Turn it off under Settings ›
  Transcription.
- Each meeting becomes a Markdown file in a folder of your choice. A notes
  vault, a synced folder, wherever.
- While WhisperKit provides excellent, fast transcription in many languages,
  sometimes GPT-4o can provide better accuracy. If you don't mind that one
  recording's audio is uploaded, you can add your own OpenAI key and
  transcribe in the cloud.
- A calendar prompt a few minutes before any meeting that has an online
  meeting link. It uses Apple's EventKit, so whatever calendar accounts the
  Mac already has will work. Off until you turn it on; see Calendars below.
- Import of iPhone Voice Memos synced through iCloud. The list updates as
  memos arrive. The Mac only receives them while Voice Memos is running, so
  the import window's "Sync from iCloud" button opens it in the background.
  There's also "Transcribe Audio File…" for a recording made somewhere else.
- The language is detected per recording from the languages you list
  (English by default; add Swedish, or whatever else you speak, in
  Settings), and it switches mid-meeting when the language does.
- While recording, the menu bar shows a red dot, the time and two level
  bars (microphone, then system audio). A click on the dot hides the time
  and bars, for screen sharing, and another brings them back; Option-click
  (or Control-click) opens the menu. ⌃⌥⌘R from any app starts a recording
  named after the date and time ("Recording 2026-11-17 13:05") and stops it
  again.

## Calendars

Notarie reads the calendars macOS already has, through Apple's EventKit. It
never signs in to Google, Microsoft or anyone else and never asks for an
account password. If a meeting shows up in the Calendar app, Notarie can see
it. Neither the Calendar app nor Outlook has to be open.

To get an account's calendar onto the Mac, open System Settings › Internet
Accounts › Add Account, sign in and leave Calendars switched on for it:

- Gmail and Google Workspace: Google.
- Microsoft 365 and Exchange (work or school), and personal Outlook.com or
  Hotmail accounts: Microsoft Exchange.
- Yahoo: Yahoo!.
- iCloud: your Apple Account at the top of System Settings, under iCloud ›
  Calendars.
- Any other provider that offers CalDAV (Fastmail, Nextcloud and so on):
  Add Other Account › CalDAV account. Calendars you subscribed to by URL
  appear too, but they rarely carry guests or meeting links.

The Outlook app for Mac keeps its own copy of your calendar and doesn't share
it with other apps, so having Outlook installed is not enough; add the same
account under Internet Accounts as well. Some organisations block Apple's
Internet Accounts from connecting to Exchange or need to approve it first. If
a work account won't add, or adds but shows no calendar, that's a setting for
your IT department and nothing Notarie can work around.

Then, in Notarie's Settings › Calendar:

1. Choose macOS Calendar as the source and press Grant Calendar Access.
2. Tick the calendars that hold your meetings. Until you tick any, every
   calendar is read, including birthdays, holidays and shared family
   calendars, which then crowd the meeting picker. When one account already
   copies another (an Exchange calendar that mirrors your Gmail, say), leave
   the copy unticked. A meeting found in two ticked calendars counts once
   anyway, with the fuller guest list.

What it does with the events:

- About five minutes before a meeting with a Zoom, Google Meet or Microsoft
  Teams link (in the event's URL, location or notes), it asks whether to
  record. Other events can still be picked when you start a recording from
  the menu.
- A recording started from an event gets its title, and its guests are used
  to name the other person in a 1:1 and to offer names in Speakers…. Rooms
  and mailing lists don't count as guests. Set your own address with
  `--settings set ownerEmail you@example.com` if you are invited at an
  address other than your calendar account's.
- Meetings you declined are left out. All-day events and cancelled ones are
  ignored.
- The calendar is read on the Mac and nothing from it is sent anywhere. What
  goes into the Markdown file is in Privacy below.

If a meeting is missing, check that it appears in the Calendar app and that
its calendar is ticked. `notarie --calendars 30`, run from the app bundle
with `open -W -n -g … --args --calendars 30` (it needs the Calendars grant),
lists every calendar, marks the ones read and counts the meetings of the
last and next 30 days with guests and links, without showing their titles.

## Requirements

- macOS 15 or newer on Apple silicon.
- Xcode 26 (Swift 6.2 or newer) to build. The Command Line Tools on their
  own are enough only if they're the 26 release. `swift --version` tells you.
- About 3 GB of free disk for the speech models, plus room for your audio.

## Install

### Download

The [latest release](https://github.com/jwiderberg/notarie/releases/latest)
carries a `Notarie-<version>.zip` that GitHub Actions built from the tagged commit,
signed with a Developer ID certificate and notarized by Apple, so it opens
without a Gatekeeper warning. Unzip it, move Notarie.app to /Applications,
open it. [Verify a download](#verify-a-download) explains how to check what
you got. Only the latest release is kept. To build an older version from
source, run `git checkout v<version>` before the install script (see below).

### Build from source

To build from source:

```sh
git clone https://github.com/jwiderberg/notarie.git
cd notarie
bash scripts/install.sh
```

Add `--dry-run` first if you want to see every step before anything changes.
Other flags: `--no-identity`, `--dest <dir>`, `--no-launch`.

What the script does, in order:

1. Checks the macOS version (against `LSMinimumSystemVersion` in
   `App/Info.plist`, currently 15.0) and that this is Apple silicon.
2. Checks that Swift 6.2 or newer is installed, and tells you what to install
   if not.
3. Runs `swift build -c release`. The first build downloads dependencies
   through SwiftPM.
4. Offers to create a local code-signing identity (see below), asking
   `Create the local signing identity? [y/N]`.
5. Runs `scripts/make-app.sh` to assemble and sign `Notarie.app`.
6. Copies it to `/Applications` (or `~/Applications` if that isn't writable,
   or wherever you said with `--dest`). It asks before replacing an existing
   copy.
7. Launches it, unless you passed `--no-launch`.
8. Prints the permission prompts to expect, quoting the explanation each one
   shows (the usage strings in `App/Info.plist`).

It never uses `sudo` and makes no network requests of its own.

About the signing identity: macOS remembers your microphone and recording
permissions by the app's code signature. A build without a stable signature
gets a new one each time, so macOS asks you again after every rebuild, which
gets old fast. The identity ("Notarie Dev") is a single self-signed
certificate and key in your login keychain. Nobody else trusts it and it
only signs builds made on this Mac. Say no, or pass `--no-identity`, if
you'd rather not have it, and expect to re-grant permissions after each
rebuild.

A source build and a downloaded release are signed by different
certificates, so macOS keeps separate permission grants for them. Pick one.
If you switch, you'll be granting again.

### Verify a download

Each check proves one thing. Only the attestation check needs the
[GitHub CLI](https://cli.github.com); the others are built into macOS.

```sh
shasum -a 256 -c Notarie-<version>.zip.sha256         # the file is intact
gh attestation verify Notarie-<version>.zip --repo jwiderberg/notarie \
     --source-ref refs/tags/v<version> \
     --signer-workflow jwiderberg/notarie/.github/workflows/release.yml
     # this exact file was produced by this repository's release workflow
     # from the tagged commit (a Sigstore-signed statement from GitHub)
spctl --assess --type execute -vv Notarie.app          # "accepted source=Notarized Developer ID"
codesign -dvv Notarie.app 2>&1 | grep TeamIdentifier   # the Team ID shown in the release notes
```

`--source-ref` and `--signer-workflow` rule out a file built from a branch or
by some other workflow. Without them the check passes for any build this
repository's workflows made.

The attestation ties the binary to public source. Notarization says Apple
scanned it and that the signer holds a Developer ID. Judging the source
itself is on you: read it, and read `Package.resolved` for what it pulls
in. The release notes carry the SHA-256 and the Team ID.
[SECURITY.md](SECURITY.md#releases) describes how releases are built and what
a compromise would look like.

## Uninstall

```sh
bash scripts/uninstall.sh --dry-run   # preview
bash scripts/uninstall.sh
```

It asks before each step, and the default is no: removing the app, deleting
the working data in Application Support (your recorded audio), deleting the
keychain item, deleting the signing identity, and resetting the permission
grants. It stops if Notarie is running, so quit it first. It never touches your
transcripts folder.

## First run and permissions

Notarie lives in the menu bar and has no Dock icon. On first launch a setup
window asks where transcripts should go (it suggests
`~/Documents/Notarie Transcripts`), walks through the microphone and
system-audio permissions, and offers the optional extras (an OpenAI key, the
calendar). The table below is every permission it can ask for.

| Permission | Why | When it is asked | Without it |
| --- | --- | --- | --- |
| Microphone | Your side of the meeting. | During setup, or the first time you start a recording. | Nothing can be recorded. |
| System Audio Recording (the default capture engine) | The other participants' side, through a Core Audio process tap. Audio only. | The first time you start a recording. | Your microphone is still captured, but the other side is empty (the tap delivers silence). The app warns when a track is silent after 15 seconds. |
| Screen Recording (only if you switch to the ScreenCaptureKit engine) | The same, through ScreenCaptureKit, which macOS files under Screen & System Audio Recording. Audio only; the screen is captured only by the call-window option below. | The first recording after you switch. | The recording does not start and the app says "Couldn't start recording." Only the default engine carries on with your microphone and an empty other side. The app also alerts if the stream cannot be restarted. |
| Screen Recording (optional, for "Read the call window for names") | A screenshot of the meeting window every 2 seconds while recording, read on the Mac for names, the active speaker and captions. Only the text is kept. | The first recording after you turn the option on. | Speakers keep their letters ("Them (A)"). |
| Calendars (optional) | Prompt you before meetings and name the other person in a 1:1. | When you choose "macOS Calendar" as the calendar source and press Grant Calendar Access (setup, or Settings > Calendar). | No prompts. You start recordings from the menu. |
| Full Disk Access (optional) | Read iPhone memos in the Voice Memos library. macOS never prompts for it. | The app appears, switched off, under System Settings > Privacy & Security > Full Disk Access after the first import attempt. | "Import Voice Memos" cannot read the library. Recording and file import are unaffected. |

Grant them in System Settings > Privacy & Security, then relaunch the app.
The two audio permissions are both listed under Screen & System Audio
Recording. Settings > Permissions shows where each one stands.

On the choice of capture engine: the default (`systemAudioEngine` = `taps`)
is a Core Audio process tap. It needs only the System Audio Recording
permission, can exclude apps you list by process, and doesn't set off the
"is recording your screen" reminders macOS shows for screen capture.
ScreenCaptureKit (`sck`) is the alternative, chosen in Settings >
Transcription. Switch to it if the other side keeps coming out silent with
the tap even though System Audio Recording is granted (macOS has no way to
report that grant, so a silent tap is the only symptom you'll get), or if
you've already granted Screen Recording and would rather keep using that.
It needs Screen Recording.

## Where files live

- Transcripts. The Markdown files go to the folder you choose in setup or in
  Settings > General (setting `transcriptsFolderPath`), named
  `<yyyy-MM-dd HHmm> <title>.md`. Each file starts with YAML frontmatter:
  the title, start and end time, the calendar event's identifier and link
  when the recording was tagged with one, the device, the app version and
  the languages detected. Then the title as a heading and the conversation
  as paragraphs labelled `**Me:**` and `**Them:**` (the other person's name
  in a 1:1, `Them (A)`, `Them (B)` when several people speak). Attendee
  names and email addresses stay in `meta.json` in the working data and are
  not written to the Markdown file, unless you turn on full meeting details
  under Settings › General (`markdownFullMeetingDetails`). Then a recording
  tagged with a calendar event also gets its attendees and location in the
  frontmatter, and the invite's notes as an "Invite notes" section above the
  conversation. It applies to transcripts written after you turn it on. Notarie adds and
  updates files there and never deletes anything in that folder; `scripts/uninstall.sh` leaves
  it alone too. Until you've chosen a folder, transcripts stay in
  the working data below; once you choose one, every existing transcript is
  written out within five minutes.
- Working data. Audio, the per-recording metadata (`meta.json`) and a local
  copy of each transcript live in
  `~/Library/Application Support/notarie/outbox/`, one folder per recording.
- Retention. Recorded audio is deleted at the next launch after it is 30 days
  old by default (`recordingsKeepDays`; `0` keeps it forever), counted from
  when the recording arrived. Until then you can re-transcribe it with
  another model. Transcripts in your transcripts folder are never touched.
  When the audio goes, the outbox copy of a transcript that's already in your
  folder goes with it; a transcript that never reached a folder (because none
  was chosen) stays in the outbox. A recording whose transcript is still
  waiting to be written to the folder is kept whole. Raw captures are
  compressed to AAC after transcription.
- Models. Speech models are cached under
  `~/Documents/huggingface/models/argmaxinc/whisperkit-coreml`, speaker
  models under `~/Library/Application Support/FluidAudio/Models`.
- Secrets. An OpenAI key, if you add one, is stored in your login keychain.

## Settings

Change settings in the app (menu bar > Settings…). Every setting is also
reachable from the shell through the binary inside the app bundle, which
reads the app's own settings and keychain:

```sh
NOTARIE=/Applications/Notarie.app/Contents/MacOS/notarie
$NOTARIE --settings                          # all settings, with value and source
$NOTARIE --settings set recordingsKeepDays 90
$NOTARIE --settings set openAIKey -          # "-" reads the value from stdin
$NOTARIE --settings unset recordingsKeepDays
```

An environment variable wins over a stored setting, which wins over a `.env`
file, which wins over the default. The variable names are in capitals
(`RECORDINGS_KEEP_DAYS` for `recordingsKeepDays`) and `.env.example` lists
them. `defaultModel`, `cloudTranscriptionEnabled`, `calendarSource` and
`onboardingCompleted` have no variable.

The app's own code talks to one network endpoint, OpenAI's, fixed to
`https://api.openai.com`, so there are no server addresses to configure. It
is used for cloud transcription and for "Test Key", both with your own key;
see Privacy below. The model libraries download their models from Hugging
Face.

## Privacy

- Audio and transcripts stay on your Mac. No audio, transcripts or personal
  data are sent anywhere unless you turn on cloud transcription (Settings >
  Cloud, with your own key) and a cloud model is used for a recording, either
  as the default model or picked in Re-transcribe. Then that recording's audio
  goes to OpenAI. "Test Key" in Settings > Cloud sends only the key, to
  OpenAI's model list.
- There's no telemetry, no analytics, and no account to create.
- The first time you use a model it's downloaded from Hugging Face:
  `argmaxinc/whisperkit-coreml` for speech recognition and
  `FluidInference/speaker-diarization-coreml` for speaker separation. The
  speaker models are loaded from disk after that. The speech library
  (WhisperKit) also asks Hugging Face for the model's file list each time it
  loads a model, once per app launch, to check the cached files and fetch
  any that are missing. None of these requests carry audio, transcripts or
  personal data.
- The calendar is read on the Mac through EventKit and isn't sent anywhere.
  For a recording tagged with a calendar event, the attendees' names and
  email addresses are stored in that recording's `meta.json` in the working
  data. The transcript's frontmatter carries the event's identifier and
  link, and in a 1:1 the other attendee's name labels their side of the
  conversation.
- "Ask about voices across recordings" is off by default and asks for
  confirmation in Settings when you turn it on. While it is on, the app
  stores a voiceprint of each speaker it separates on this Mac, named or
  not. Voiceprints are biometric data; in many places, above all for work
  calls, you need the explicit consent of everyone recorded, and keeping
  them on your Mac doesn't replace it. They are encrypted, left out of
  backups and never put in a transcript or sent anywhere. Voices you haven't
  named are deleted at the next launch after their recording's audio is
  gone; named ones stay until you choose Forget in the Voices window.
  Turning the setting off stops new ones and keeps the stored ones.
- Recording other people may be regulated where you live. Tell participants
  when the law, or ordinary manners, calls for it.

See [SECURITY.md](SECURITY.md) for the threat model.

## Troubleshooting

- The other side's words show up under "Me". The echo canceller found no
  consistent echo, or it is switched off (Settings › Transcription). The
  log line "echo cancelled" or "no echo of the system track" says which;
  headphones avoid the problem altogether.
- The other side is silent, or a track goes quiet after you plug in
  headphones. Switching output or input devices mid-call restarts the
  capture. Both tracks recover within a few seconds and the gap is padded
  with silence so they stay in sync. If a track stays dead, the menu shows a
  cross next to it and an alert appears. If it keeps failing, check the
  audio permissions above, or try the other capture engine.
- "Notarie is already running." Only one copy may run, because a second one
  would treat the live recording as interrupted. Find the first copy in the
  menu bar, or quit it from Activity Monitor, and launch again.
- Asked for permission again after switching between a download and a source
  build. They're signed by different certificates and macOS treats them as
  different apps for permissions. Stick with one.
- Asked for permission again after a rebuild. You built without the signing
  identity, so the signature changed. Run
  `bash scripts/setup-signing-identity.sh` once and rebuild. If a stale entry
  remains, remove the app from the list in System Settings > Privacy &
  Security with the minus button and grant it on the next launch.
- The microphone records pure silence. Check the default input in System
  Settings > Sound. If it's your iPhone through Continuity, pick another
  input.
- Logs: `/usr/bin/log show --predicate 'subsystem == "com.jwiderberg.notarie"'`
  (the `CFBundleIdentifier` from `App/Info.plist`). In zsh, plain `log` is a
  shell builtin, hence the full path. Only notices and errors are kept.

## Development

```sh
swift build                       # compile check, no bundle
bash scripts/make-app.sh          # build and assemble .build/Notarie.app
swift run notarie --cleanup-test   # transcript-cleanup self-check, no models, no permissions
swift run notarie --self-test      # delivery backoff and pruning rules
bash scripts/test.sh              # swift-testing suite, no models, no permissions
for f in scripts/*.sh; do bash -n "$f"; done   # shell syntax check, one file at a time
```

The command-line harnesses run with `swift run notarie <flag>` and need no
permissions: `--transcribe <audio>`, `--retranscribe <slug>`, `--diarize
<audio>`, `--probe-language <slug>`, `--import-file <path>`, `--deliver
<slug> [--run]`, `--settings`, `--version`. `--list-memos` and
`--import-memo <id>` read the Voice Memos library, so the process needs Full
Disk Access (your terminal's, or the app's when run from the bundle).

The capture harnesses `--mic-test <seconds> <out.caf>` and `--system-test
<seconds> <out.caf>` need the microphone and recording grants, so run them
from inside the built app (`.build/Notarie.app/Contents/MacOS/notarie`). The
same goes for `--calendar` (Calendars grant) and the `--settings-window`,
`--onboarding` and `--memo-window` window harnesses. The process-tap test
charges its grant to whichever app launched it, so start it through
LaunchServices:
`open -W -n -g --stdout /tmp/tap.log --stderr /tmp/tap.log .build/Notarie.app --args --tap-test 30 /tmp/tap.caf`.
Test any change to the capture code with a real run while you switch the
default input or output device. `CLAUDE.md` holds the engineering rules.

Continuous integration (`.github/workflows/ci.yml`) builds the package, runs
`swift test`, `--cleanup-test` and `--self-test`, and checks the shell
scripts (syntax and dry runs). It downloads no models and needs no
permissions. It runs on the `macos-15` image and selects that image's Xcode
26 install, failing if there is none. That is Swift 6.2, the oldest toolchain
the package supports and stricter about concurrency than Xcode 26.6's Swift
6.3, so a build that passes locally on a newer Xcode can still fail there.

`Package.resolved` is committed: a build of a given commit uses exactly the
dependency versions it names. Update it on purpose with
`swift package update`, and read the diff.

Releases (`.github/workflows/release.yml`): bump `CFBundleShortVersionString`
in `App/Info.plist`, commit, tag that commit `v<version>` and push the tag.
The workflow builds on the same image as CI, signs with the Developer ID
certificate, notarizes and staples, zips, writes the SHA-256, attests the
build's provenance and creates the GitHub release with verification
instructions. The five secrets it needs are loaded once with
`scripts/release-secrets.sh`. `gh workflow run release.yml -f publish=false`
runs everything except the attestation and the release itself and uploads the
zip as a workflow artifact.

## Licence

MIT. See `LICENSE`. The echo canceller in `Sources/CWebRTCAEC/upstream` is
WebRTC's (BSD-3-Clause with a patent grant) with parts of abseil-cpp
(Apache-2.0); their licences are in that folder and in the app bundle under
`Contents/Resources/Licences`.

Speakers are told apart with pyannote's
[speaker-diarization-community-1](https://huggingface.co/pyannote/speaker-diarization-community-1)
models, converted to Core ML by
[FluidInference](https://huggingface.co/FluidInference/speaker-diarization-coreml)
and licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
They are downloaded on first use, not shipped with the app.
