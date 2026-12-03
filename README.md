# Notarie

Notarie is a menu bar app for the Mac that records your meetings, transcribes
them on the Mac and saves each transcript as a Markdown file in a folder you
choose. It works with any call app, and no bot joins the meeting.

## What it does

- Records both sides of any call. It captures your microphone and the audio
  the Mac plays, so Teams, Zoom, Meet, FaceTime and a call in a browser tab
  all work the same way.
- Transcribes on the Mac with Whisper, running on the Apple Neural Engine.
  It detects the language and follows a meeting that switches between
  languages. Cloud transcription with your own OpenAI key is optional.
- Tells speakers apart. Your words are labelled "Me", and the other side is
  split by voice into "Them (A)", "Them (B)" and so on. Names come from the
  calendar invite and from the name tiles in the call window, or you type
  them in.
- Recognises voices from earlier meetings. Once you have named someone,
  Notarie knows their voice in later recordings and asks you to confirm the
  match. The voiceprints are encrypted and stay on your Mac.
- Asks a few minutes before a meeting with a Zoom, Meet or Teams link whether
  to record it, using whatever calendar accounts the Mac already has (Google,
  Exchange, Outlook.com, iCloud, Yahoo).
- Records meetings in a room as well, and imports iPhone Voice Memos and
  audio or video files.
- Removes the other side's voice from your microphone track when you take a
  call on the Mac's speakers.
- Keeps everything on your Mac. You don't create an account, and audio
  leaves the Mac only if you choose cloud transcription.

## Install

You need a Mac with an Apple chip (M1 or newer) running macOS 15 or later,
and about 3 GB of free space for the speech models. About This Mac in the
Apple menu shows both.

1. Download `Notarie-<version>.zip` from the
   [latest release](https://github.com/jwiderberg/notarie/releases/latest).
2. Unzip it and drag Notarie into your Applications folder.
3. Open Notarie. It has no Dock icon; look for the microphone icon in the
   menu bar.

The release is signed with a Developer ID and notarized by Apple, so it opens
without a warning. [Verify a download](#verify-a-download) shows how to check
it, and [Build from source](#build-from-source) covers building it yourself.

On first launch a setup window asks where to keep your transcripts (the
suggested folder in Documents is fine) and asks for the microphone. It then
sends you to System Settings › Privacy & Security › Screen & System Audio
Recording, where you switch Notarie on so it can record the call's audio. If
macOS offers to quit and reopen Notarie, let it. The last step offers cloud
transcription and the calendar prompt; you can skip both and turn them on
later in Settings.

### Coming from Minnas

Notarie used to be called Minnas. Quit Minnas before you open Notarie for the
first time, and Notarie moves your recordings and settings over and copies
your OpenAI key if you saved one (macOS may ask once whether Notarie can read
it). macOS doesn't carry permissions over to a new name, so setup asks for
them again. Afterwards, drag Minnas from Applications to the Trash.

## Recording a meeting

1. Join the call as usual.
2. Click the microphone icon and choose Start Recording…. Pick the meeting
   from your calendar or type a name, then click Start. The icon becomes a red
   dot with a timer and two level bars, one for your microphone and one for
   the call.
3. When the meeting is over, Option-click the red dot and choose Stop
   Recording.

Control-Option-Command-R (⌃⌥⌘R) starts a recording from any app, named after
the date and time, and stops it again. A plain click on the red dot hides the
timer and bars while you share your screen; another click brings them back.

When the recording stops, Notarie transcribes it. An hour-long meeting takes
a few minutes. The first time takes longer because the speech models are
downloaded first. The transcript appears in your folder and under Recordings
in the menu. Headphones and speakers both work.

For a meeting in a room, start a recording the same way and leave the Mac on
the table; the voices on the microphone are told apart as "Speaker (A)",
"Speaker (B)" and so on. You can also record on your iPhone with Voice Memos
and bring the memo in with Import Voice Memos…, or use Transcribe Audio
File… for a recording made anywhere else, such as a Teams or Zoom cloud
recording.

If a transcript has only your side, the permission to record the call's audio
is missing. See [Permissions](#permissions).

Tell the people in the meeting that you are recording. It's good manners,
and in many places the law requires their consent.

## Speakers and voice recognition

Your microphone and the call are recorded as separate tracks, so your own
words are always "Me". On the call's track an on-device diarization model
tells the voices apart as "Them (A)", "Them (B)" and so on. The letters are
then replaced by names from four sources:

- The calendar. In a 1:1 the other guest's name labels their side straight
  away. In a larger meeting the guests are offered as names to choose from.
- The call window. With "Read the call window for names" on (Settings ›
  Transcription), Notarie looks at the meeting window every 2 seconds while
  it records. It reads the names on the video tiles, who is highlighted as
  speaking and any live captions, and matches them to the voices. Names are
  then spelled the way the screen spells them, and caption lines the
  transcription missed are added, marked `[captions]`. Only the text is kept;
  each screenshot is discarded once it has been read. To read a different
  window, Option-click the red dot while recording and choose it under Call
  Window.
- You. Recordings › the recording › Speakers… plays a clip of each voice next
  to a name field. The suggestions are the invite's guests, the people the
  call window showed and people you have named before. With "Suggest names
  from macOS Calendar" on (Settings › Calendar), the guests of any event
  during the recording are offered too. Saving rewrites the transcript
  without transcribing again. If you re-transcribe later, a voice that speaks
  at the same times keeps its name. Transcripts made before version 0.4 need
  to be re-transcribed once before their voices can be named.
- Voice recognition. Notarie remembers the voices you name and recognises
  them in later recordings. Turn it on with "Ask about voices across
  recordings" in Settings › Transcription.

### How voice recognition works

For every voice with at least 15 seconds of speech, Notarie stores a
voiceprint: a numeric fingerprint of how the voice sounds, made on the Mac by
the same model that tells the voices apart. When a new recording has a voice
close to one it has stored, the Voices… window plays a clip of each and asks
whether they are the same person.

- Same: the name carries over to the new recording, and both transcripts are
  updated.
- Different: Notarie remembers the answer and doesn't ask about that pair
  again.
- Not Sure: it waits for another recording of either voice.

Voices can be matched before either has a name; naming one then names both.
Notarie never names a voice from a match on its own. Each match waits for
your answer, because two different people can sound alike, and the same
person sounds different on a bad line.

Voiceprints are encrypted with a key in your keychain, left out of backups
and never sent anywhere. Voiceprints are biometric data, so read
[Privacy](#privacy) before you turn this on.

## Calendars

Notarie reads the calendars that macOS already has, through Apple's
EventKit. It never signs in to Google, Microsoft or anyone else, and it never
asks for an account password. If a meeting shows up in the Calendar app,
Notarie can see it. Neither Calendar nor Outlook needs to be open.

To add an account, open System Settings › Internet Accounts › Add Account,
sign in, and leave Calendars switched on:

| Account | Choose |
| --- | --- |
| Gmail, Google Workspace | Google |
| Microsoft 365 or Exchange at work or school, Outlook.com, Hotmail | Microsoft Exchange |
| Yahoo | Yahoo! |
| iCloud | your Apple Account at the top of System Settings, then iCloud › Calendars |
| Fastmail, Nextcloud or another CalDAV service | Add Other Account › CalDAV account |

The Outlook app keeps its calendar to itself, so a work account has to be
added under Internet Accounts even if Outlook is installed. Some
organisations block Apple's Internet Accounts from connecting to Exchange or
have to approve it first. If a work account won't add, or adds without a
calendar, ask your IT department.

Then open Notarie's Settings › Calendar, choose macOS Calendar as the source,
click Grant Calendar Access and tick the calendars that hold your meetings.
Until you tick any, every calendar is read, including birthdays and holidays.
If one calendar is a copy of another, such as an Exchange calendar that
mirrors your Gmail, leave the copy unticked; a meeting found in two ticked
calendars is counted once anyway.

About five minutes before a meeting with a Zoom, Meet or Teams link, Notarie
asks whether to record it. Other events can be picked when you start a
recording from the menu. A recording started from an event takes its title
and guest list. Meetings you declined, all-day events and cancelled events
are left out, and rooms and mailing lists don't count as guests. If you are
invited at an address other than your calendar account's, set it with
`--settings set ownerEmail <address>` (see [Settings](#settings)) so a 1:1
finds the other person.

## Transcription

Notarie transcribes with [WhisperKit](https://github.com/argmaxinc/WhisperKit)
on the Apple Neural Engine. It picks each recording's language from the
languages you list in Settings › Transcription (English by default; add
Swedish or any other language you speak) and switches when the meeting
does.

When you take a call on the Mac's speakers, your microphone also picks up the
other side. Before transcribing, Notarie removes their voice from your track
with WebRTC's echo canceller, the one used in Chrome and Meet, using the
recorded call audio as the reference. It works on the saved files after the
call, never on your live microphone, and the recording itself is left
unchanged. You can turn it off in Settings › Transcription.

For a recording where accuracy matters more than privacy, you can add your
own OpenAI key in Settings › Cloud and transcribe with GPT-4o. That
recording's audio is then sent to OpenAI. Re-transcribe in the Recordings
menu runs any recording again with another model, as long as its audio is
still kept.

## Your transcripts

Each transcript is a Markdown file named `<yyyy-MM-dd HHmm> <title>.md` in the
folder you chose (Settings › General). It starts with YAML frontmatter: the
title, start and end times, the calendar event's identifier and link, the
device, the app version and the detected languages. The conversation follows
as paragraphs labelled `**Me:**`, `**Them:**` or a speaker's name.

With full meeting details on (Settings › General), a recording made from a
calendar event also gets its guests and location in the frontmatter and the
invite's notes as an "Invite notes" section. This applies to transcripts
written after you turn it on.

With "Also write a JSON file beside each transcript" on (Settings › General),
every Markdown file gets a JSON file of the same name, for scripts and other
tools. It holds the same meeting plus the timed segments (speaker, start, end,
text, language), the invite's guests with their email addresses and the
transcription engine. Turning it on writes one for every transcript still in
the outbox. The format is described at the top of
`Sources/Notarie/TranscriptJSON.swift`.

Notarie adds and updates files in that folder and never deletes anything
there. Until you choose a folder, transcripts stay in the working data; once
you choose one, every existing transcript is written out within five
minutes.

The working data lives in `~/Library/Application Support/notarie/outbox/`,
one folder per recording: the audio, `meta.json` with the recording's details
and the calendar guests, `results.json` with the transcription segments used
for naming, and a copy of the transcript. Audio is compressed after
transcription and deleted 30 days after the recording (`recordingsKeepDays`;
`0` keeps it forever). When the audio goes, the copy of a transcript that is
already in your folder goes with it.

Speech models are cached in
`~/Documents/huggingface/models/argmaxinc/whisperkit-coreml` and speaker
models in `~/Library/Application Support/FluidAudio/Models`. An OpenAI key,
if you add one, is kept in your login keychain.

## Privacy

Audio, transcripts and calendar data stay on your Mac. The only exception is
cloud transcription: when a cloud model is used for a recording, that
recording's audio goes to OpenAI with your key. "Test Key" in Settings ›
Cloud sends only the key. Notarie has no telemetry or analytics.

The models are downloaded from Hugging Face on first use
(`argmaxinc/whisperkit-coreml` and `FluidInference/speaker-diarization-coreml`).
WhisperKit also asks Hugging Face for the model's file list once per launch to
check its cache. None of these requests carry audio, transcripts or personal
data.

For a recording made from a calendar event, the guests' names and email
addresses are kept in that recording's `meta.json`. The transcript carries
the event's identifier and link, and in a 1:1 the other person's name. Guests
and the invite's notes are written into the transcript only with full meeting
details on.

"Ask about voices across recordings" is off by default and asks for
confirmation when you turn it on. While it is on, Notarie stores a voiceprint
of every voice it separates, named or not. Voiceprints are biometric data. In
many places, especially for work calls, the law requires the explicit consent
of everyone recorded, and keeping them on your Mac doesn't change that. They
are encrypted, left out of backups, never written into a transcript and never
sent anywhere. Unnamed voices are deleted at the next launch after their
recording's audio is gone. Named ones stay until you choose Forget in the
Voices window. Turning the setting off stops new voiceprints and keeps the
stored ones.

[SECURITY.md](SECURITY.md) describes the threat model.

## Permissions

Grant permissions in System Settings › Privacy & Security, then relaunch
Notarie. Settings › Permissions shows where each one stands.

| Permission | Used for | Without it |
| --- | --- | --- |
| Microphone | Your side of the meeting. | Nothing can be recorded. |
| System Audio Recording | The call's audio, through a Core Audio process tap (the default capture engine). | Your side is recorded, the other side is silent. Notarie warns when a track is silent after 15 seconds. |
| Screen Recording, only with the ScreenCaptureKit engine | The call's audio through ScreenCaptureKit instead of the tap. | The recording doesn't start. |
| Screen Recording, only with "Read the call window for names" | A screenshot of the meeting window every 2 seconds, read on the Mac. | Voices keep their letters. |
| Calendars, optional | The prompt before meetings and names from invites. | No prompts; start recordings from the menu. |
| Full Disk Access, optional | Reading the Voice Memos library. macOS never asks for it; Notarie appears switched off in the Full Disk Access list after the first import attempt. | Import Voice Memos… can't read the library. |

Both audio permissions are listed under Screen & System Audio Recording. The
process tap needs only System Audio Recording, can leave out apps you list
and doesn't trigger macOS's screen recording reminders. Switch to
ScreenCaptureKit in Settings › Transcription if the other side stays silent
even though System Audio Recording is granted. macOS can't report that grant,
so silence is the only sign.

The Mac downloads iPhone Voice Memos from iCloud only while the Voice Memos
app is running. The import window's Sync from iCloud button opens it in the
background, and the list updates as memos arrive.

## Troubleshooting

- The transcript has only your side. The call's audio permission is missing;
  see [Permissions](#permissions).
- The other side's words appear under "Me". The echo canceller found no
  consistent echo, or it is off in Settings › Transcription. Headphones avoid
  the problem.
- A track goes quiet when you plug in headphones or switch devices. Capture
  restarts by itself within a few seconds and pads the gap with silence so
  the tracks stay in sync. If a track stays dead, the menu shows a cross next
  to it and an alert appears. If it keeps happening, check the permissions or
  try the other capture engine.
- The microphone records silence. Check the input in System Settings › Sound.
  If it's your iPhone through Continuity, pick another input.
- A meeting is missing from the calendar prompt. Check that it shows in the
  Calendar app and that its calendar is ticked in Settings › Calendar.
  This lists the calendars, marks the ones Notarie reads and counts the
  meetings of the last and next 30 days, without their titles:
  `open -W -n -g --stdout /tmp/calendars.txt /Applications/Notarie.app --args --calendars 30; cat /tmp/calendars.txt`
- "Notarie is already running." Only one copy can run. Quit the first one
  from the menu bar or Activity Monitor and open it again.
- macOS asks for permissions again. A downloaded release and a source build
  are signed differently, so macOS treats them as different apps; stick with
  one. A source build made without the signing identity changes signature
  on every build; run `bash scripts/setup-signing-identity.sh` once and
  rebuild. If an old entry remains, remove it from the list in System
  Settings › Privacy & Security with the minus button.
- Logs: `/usr/bin/log show --predicate 'subsystem == "com.jwiderberg.notarie"'`.
  In zsh, plain `log` is a shell builtin, hence the full path. Only notices
  and errors are kept.

## Why I built it

I work across Teams, Zoom and Meet, and each platform's notes feature covers
only that platform and needs its own licence. Teams' intelligent recap needs
Teams Premium or a Microsoft 365 Copilot seat
([Microsoft Learn](https://learn.microsoft.com/en-us/microsoftteams/intelligent-recap-calls-meetings)).
Meet's "Take notes for me" needs a Gemini or AI Meetings add-on on the
organiser's account, so a guest gets nothing
([Google Meet help](https://support.google.com/meet/answer/14754931)).

Then there are the bots: note-taking services that join your meeting as a
participant, and other people's bots that join yours, sometimes for meetings
their owner isn't attending. In August 2025 Otter.ai was sued by a man who
had never had an Otter account; another attendee's bot had recorded him on a
Zoom call
([NPR](https://www.npr.org/2025/08/15/g-s1-83087/otter-ai-transcription-class-action-lawsuit)).
The University of Washington blocked Read AI from its Zoom and Teams because
the bot was sitting in meetings its own users had skipped
([UW-IT](https://it.uw.edu/guides/security-authentication/read-ai-deactivation/)).
Teams now puts unregistered bots in a lobby group labelled "Suspected
threats" and makes the organiser confirm each one
([SecurityWeek](https://www.securityweek.com/microsoft-adds-new-teams-controls-to-block-unauthorized-ai-bots-from-meetings/)),
and Meet tags third-party bots at the door
([UC Today](https://www.uctoday.com/security-compliance-risk/google-meet-launches-update-to-better-screen-suspicious-bots/)).

More recently there's hardware with a plan attached. AI recorders avoid the
bot by selling you a device and then charging for transcription. A Plaud
comes with 300 minutes a month; after that it's $8.33 a month for Pro or $20
for Unlimited, billed yearly, more if monthly
([Plaud pricing](https://www.plaud.ai/pages/plaud-ai-plan-pricing)). The
audio goes to their servers, and the device is mostly a key to the
subscription.

You end up with transcripts spread over several services, with no common
format and no way to move them between services, bots and hardware, which is
a pain if you work across platforms. Meanwhile all the audio already comes out
of a Mac whose Apple chip can run Whisper on its Neural Engine, and an iPhone
has good microphones, iCloud sync and the Voice Memos app.

Notarie keeps every transcript, whatever the platform, on your Mac in
Markdown, which you can open in a notes app like Obsidian or hand to an AI
assistant like Claude. With the calendar on, each file also carries the
meeting invite's details, which help when you sort transcripts and give an
AI model useful context.

## Settings

Settings are changed in the app (menu bar › Settings…). Every setting can also
be read and changed from the shell through the binary in the app bundle, which
uses the app's own settings and keychain:

```sh
NOTARIE=/Applications/Notarie.app/Contents/MacOS/notarie
$NOTARIE --settings                          # all settings, with value and source
$NOTARIE --settings set recordingsKeepDays 90
$NOTARIE --settings set openAIKey -          # "-" reads the value from stdin
$NOTARIE --settings unset recordingsKeepDays
```

An environment variable overrides a stored setting, which overrides a `.env`
file, which overrides the default. Variable names are in capitals
(`RECORDINGS_KEEP_DAYS` for `recordingsKeepDays`), and `.env.example` lists
them. `defaultModel`, `cloudTranscriptionEnabled`, `calendarSource` and
`onboardingCompleted` have no variable.

The app's own code contacts only OpenAI, at the fixed address
`https://api.openai.com`, for cloud transcription and Test Key, so there are
no server addresses to configure. The model libraries download their models
from Hugging Face.

## Build from source

Building needs Xcode 26 (Swift 6.2 or newer). The Command Line Tools alone
are enough only if they are the 26 release; `swift --version` tells you.

```sh
git clone https://github.com/jwiderberg/notarie.git
cd notarie
bash scripts/install.sh
```

Add `--dry-run` to see every step before anything changes. Other options are
`--no-identity`, `--dest <dir>` and `--no-launch`. The script:

1. Checks the macOS version (`LSMinimumSystemVersion` in `App/Info.plist`,
   currently 15.0) and that the Mac has an Apple chip.
2. Checks for Swift 6.2 or newer and tells you what to install if it's
   missing.
3. Runs `swift build -c release`. The first build downloads the dependencies.
4. Offers to create a local code-signing identity, asking
   `Create the local signing identity? [y/N]`.
5. Runs `scripts/make-app.sh` to assemble and sign `Notarie.app`.
6. Copies it to `/Applications` (or `~/Applications` if that isn't writable,
   or the folder given with `--dest`), asking before it replaces a copy.
7. Opens it, unless you passed `--no-launch`.
8. Lists the permission prompts to expect, with the text each one shows.

It never uses `sudo` and makes no network requests of its own.

macOS remembers permissions by the app's code signature. Without a stable
signature every build gets a new one, and macOS asks again after each
rebuild. The signing identity ("Notarie Dev") is a self-signed certificate and
key in your login keychain. Nobody else trusts it, and it signs only builds
made on your Mac. Say no or pass `--no-identity` if you'd rather not have it,
and expect to grant permissions again after each rebuild.

A source build and a downloaded release are signed with different
certificates, so macOS keeps separate permissions for them.

Only the latest release is published. To build an older version, run
`git checkout v<version>` before the install script.

## Verify a download

Only the attestation check needs the [GitHub CLI](https://cli.github.com);
the others are built into macOS.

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
by another workflow. Without them, the check passes for any build made by
this repository's workflows.

The attestation ties the binary to the public source. Notarization means
Apple scanned it and the signer holds a Developer ID. Whether the source is
trustworthy is for you to judge: read it, and read `Package.resolved` for the
dependencies. The release notes carry the SHA-256 and the Team ID.
[SECURITY.md](SECURITY.md#releases) describes how releases are built and what
a compromise would look like.

## Uninstall

```sh
bash scripts/uninstall.sh --dry-run   # preview
bash scripts/uninstall.sh
```

The script asks before each step, with no as the default. The steps remove
the app, the working data in Application Support (your recorded audio and the
voiceprints), the keychain items, the signing identity and the permission
grants. It stops if Notarie is running, and it never touches your
transcripts folder.

## Development

```sh
swift build                       # compile check, no bundle
bash scripts/make-app.sh          # build and assemble .build/Notarie.app
swift run notarie --cleanup-test   # transcript-cleanup self-check, no models, no permissions
swift run notarie --self-test      # delivery backoff and pruning rules
bash scripts/test.sh              # swift-testing suite, no models, no permissions
for f in scripts/*.sh; do bash -n "$f"; done   # shell syntax check, one file at a time
```

These harnesses run with `swift run notarie <flag>` and need no permissions:
`--transcribe <audio>`, `--retranscribe <slug>`, `--diarize <audio>`,
`--voice-check <audio> <audio> …`, `--probe-language <slug>`,
`--import-file <path>`, `--deliver <slug> [--run]`, `--settings` and
`--version`. `--list-memos` and `--import-memo <id>` read the Voice Memos
library, so the process running them needs Full Disk Access.

`--mic-test <seconds> <out.caf>` and `--system-test <seconds> <out.caf>` need
the microphone and recording permissions, so run them from inside the built
app (`.build/Notarie.app/Contents/MacOS/notarie`). So do `--calendars`,
`--invitees`, `--call-snapshot` and the window harnesses `--settings-window`,
`--onboarding` and `--memo-window`. The process-tap test charges its
permission to the app that launched it, so start it through LaunchServices:
`open -W -n -g --stdout /tmp/tap.log --stderr /tmp/tap.log .build/Notarie.app --args --tap-test 30 /tmp/tap.caf`.
Test any change to the capture code with a real run while you switch the
default input or output device. `CLAUDE.md` holds the engineering rules.

Continuous integration (`.github/workflows/ci.yml`) builds the package, runs
`swift test`, `--cleanup-test` and `--self-test`, and checks the shell
scripts with syntax checks and dry runs. It downloads no models and needs no
permissions. It runs on the `macos-15` image with that image's Xcode 26,
which is Swift 6.2, the oldest toolchain the package supports. Swift 6.2 is
stricter about concurrency than Xcode 26.6's Swift 6.3, so a build that
passes locally can still fail there.

`Package.resolved` is committed, so a build of a given commit uses exactly the
dependency versions it names. Update it on purpose with
`swift package update` and read the diff.

To release, bump `CFBundleShortVersionString` in `App/Info.plist`, commit,
tag that commit `v<version>` and push the tag. The release workflow
(`.github/workflows/release.yml`) builds on the same image as CI, signs with
the Developer ID certificate, notarizes and staples the app, zips it, writes
the SHA-256, attests the build's provenance and creates the GitHub release.
The five secrets it needs are loaded once with `scripts/release-secrets.sh`.
`gh workflow run release.yml -f publish=false` runs everything except the
attestation and the release, and uploads the zip as a workflow artifact.

## Licence

MIT; see `LICENSE`. The echo canceller in `Sources/CWebRTCAEC/upstream` is
WebRTC's (BSD-3-Clause with a patent grant), with parts of abseil-cpp
(Apache-2.0). Their licences are in that folder and in the app bundle under
`Contents/Resources/Licences`.

Speakers are told apart with pyannote's
[speaker-diarization-community-1](https://huggingface.co/pyannote/speaker-diarization-community-1)
models, converted to Core ML by
[FluidInference](https://huggingface.co/FluidInference/speaker-diarization-coreml)
and licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
They are downloaded on first use, not shipped with the app.
