# Notarie user guide

How to set up and use Notarie, with the details the [README](../README.md)
leaves out.

## Setup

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

[SECURITY.md](../SECURITY.md) describes the threat model.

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

