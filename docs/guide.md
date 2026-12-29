# Notarie user guide

## Setup

On first launch a setup window asks where to keep your transcripts (the
suggested folder, Notarie Transcripts in your home folder, is fine) and asks
for the microphone. It then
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
2. Click the Notarie icon (a small sheet of paper) in the menu bar and choose Start Recording…. Pick the meeting
   from your calendar or type a name, then click Start. The icon becomes a red
   dot with a timer and two level bars, one for your microphone and one for
   the call.
3. When the meeting is over, Option-click the red dot and choose Stop
   Recording.

Control-Option-Command-R (⌃⌥⌘R) starts a recording from any app, named after
the date and time, and stops it again. A plain click on the red dot hides the
timer and bars while you share your screen; another click brings them back.

<p align="center"><img src="images/menu.png" width="280" alt="Notarie's menu: Start Recording, Quick Recording, the three most recent recordings, Show All Recordings, Import Voice Memos, Transcribe Audio File, Settings and Quit"><br><sub><em>The menu, from the Notarie icon in the menu bar</em></sub></p>

When the recording stops, Notarie transcribes it. An hour-long meeting takes
a few minutes. The first time takes longer because the speech models are
downloaded first. The transcript is saved in your chosen folder. The recording
appears under Recent in the menu. Headphones and speakers both work.

For a meeting in a room, start a recording the same way and leave the Mac on
the table; the voices on the microphone are told apart as "Speaker (A)",
"Speaker (B)" and so on. You can also record on your iPhone with Voice Memos
and bring the memo in with Import Voice Memos…, or use Transcribe Audio
File… for a recording made anywhere else, such as a Teams or Zoom cloud
recording.

If a transcript has only your side, the permission to record the call's audio
is missing. See [Permissions](#permissions).

Tell the people in the meeting that you are recording. In many places the
law requires their consent.

## Speakers and voice recognition

Your microphone and the call are recorded as separate tracks, so your own
words are always "Me". On the call track, a model running on your Mac
separates the other voices and labels them "Them (A)", "Them (B)" and so on.
The letters are then replaced by names from four sources:

- The calendar. In a 1:1 the other guest's name labels their side straight
  away. In a larger meeting the guests are offered as names to choose from.
- The call window. With "Read names from the call window" on (Settings ›
  Speakers), Notarie looks at the meeting window every 2 seconds while
  it records. It reads the names on the video tiles, who is highlighted as
  speaking and any live captions, and matches them to the voices. Names are
  then spelled the way the screen spells them, and caption lines the
  transcription missed are added, marked `[captions]`. Only the text is kept;
  each screenshot is discarded once it has been read. To read a different
  window, Option-click the red dot while recording and choose it under Call
  Window.
- You. Click a recording in the menu, or Show All Recordings…, to open the
  Recordings window. It lists each voice of the chosen recording with a clip
  to play and a name field. The suggestions are the invite's guests, the
  people the call window showed and people you have named before. With
  "Suggest calendar guests" on (Settings › Speakers), the guests of any event
  during the recording are offered too. Saving rewrites the transcript
  without transcribing again. If you use Transcribe Again later, a voice that
  speaks at the same times keeps its name. Transcripts made before version 0.4
  need Transcribe Again before their voices can be named.

  <p align="center"><img src="images/recordings.png" width="720" alt="The Recordings window: recordings listed by day on the left; on the right the chosen recording with its actions and its speakers, each with a play button and a name field"><br><sub><em>The Recordings window, with a recording and its speakers</em></sub></p>

- Voice recognition. Notarie remembers the voices you name and recognises
  them in later recordings. Turn it on with "Recognise voices from earlier
  recordings" in Settings › Speakers.

<p align="center"><img src="images/voices.png" width="560" alt="The Voices window: two clips to compare with the question whether they are the same person, the answers Not Sure, Different People and Same Person, and the list of people below"><br><sub><em>The Voices window, asking whether two voices are the same person</em></sub></p>

### How voice recognition works

For every voice with at least 15 seconds of speech, Notarie stores an encrypted
numeric fingerprint of how the voice sounds. The same model that separates the
voices makes it on your Mac. When a new recording has a voice close to one it
has stored, the Voices… window plays a clip of each and asks whether they are
the same person.

- Same: the name carries over to the new recording, and both transcripts are
  updated.
- Different: Notarie remembers the answer and doesn't ask about that pair
  again.
- Not Sure: it waits for another recording of either voice.

Voices can be matched before either has a name; naming one then names both.
Notarie never names a voice on its own, because two people can sound alike
and the same person sounds different on a bad line.

Voiceprints are encrypted with a key in your keychain, left out of backups
and never sent anywhere. Voiceprints are biometric data, so read
[Privacy](#privacy) before you turn this on.

## Calendars

Notarie reads the accounts already available to the macOS Calendar app. It
never signs in to Google, Microsoft or anyone else, and it never asks for an
account password. If a meeting shows up in the Calendar app, Notarie can see
it. Neither Calendar nor Outlook needs to be open.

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

Two minutes before a meeting with a Zoom, Meet or Teams link, Notarie
asks whether to record it. Settings › Calendar › Offer changes how long
before. Other events can be picked when you start a
recording from the menu. A recording started from an event takes its title
and guest list. Meetings you declined, all-day events and cancelled events
are left out, and rooms and mailing lists don't count as guests. If you are
invited at an address other than your calendar account's, set the owner email
from the command line so a 1:1 finds the other person. See
[Settings from the command line](development.md#settings-from-the-command-line).

## Transcription

Notarie transcribes with [WhisperKit](https://github.com/argmaxinc/WhisperKit)
on the Apple Neural Engine. It picks each recording's language from the
languages you list in Settings › Transcription (English by default; add
Swedish or any other language you speak) and switches when the meeting
does.

When you take a call on the Mac's speakers, your microphone also picks up the
other side. Before transcribing, Notarie removes their voice from your track
with WebRTC's echo canceller, using the recorded call audio as the
reference. This happens after the call, and the recording itself is left
unchanged. You can turn it off in Settings › Transcription.

You can add an OpenAI key in Settings › Cloud. If you choose "OpenAI (cloud,
tells speakers apart)", that recording's audio is sent to OpenAI. To change
models, or to use one language for a recording, open the recording in the
Recordings window and choose Transcribe Again…, as long as its audio is still
kept.

<p align="center"><img src="images/transcribe-again.png" width="450" alt="The Transcribe Again sheet over the Recordings window, with a model menu and a language menu"><br><sub><em>The Transcribe Again sheet in the Recordings window</em></sub></p>

## Your transcripts

Each transcript is a Markdown file named `<yyyy-MM-dd HHmm> <title>.md` in the
folder you chose (Settings › General). At the top is a block of structured
meeting information, including the title, times, calendar link, device, app
version and detected languages. The conversation follows as paragraphs
labelled `**Me:**`, `**Them:**` or a speaker's name.

With full meeting details on (Settings › General), a recording made from a
calendar event also gets its guests and location in the frontmatter and the
invite's notes as an "Invite notes" section. This applies to transcripts
written after you turn it on.

With "Also write a JSON file beside each transcript" on (Settings › General),
every Markdown file gets a JSON file of the same name, for scripts and other
tools. It holds the same meeting plus the timed segments (speaker, start, end,
text, language), the invite's guests with their email addresses and the
transcription method. Turning it on writes one for every transcript still in
Notarie's internal recording data. The format is described at the top of
`Sources/Notarie/TranscriptJSON.swift`.

If a script or background job (launchd, cron) is going to read the
transcripts, keep the folder out of Documents, Desktop, Downloads and iCloud
Drive. macOS blocks background jobs from those folders without asking, and
the job sees an empty folder. The suggested folder in your home folder has
no such limit. Apps you open yourself, such as Obsidian or Claude, can ask
for access and are not affected.

Notarie adds and updates files in that folder and never deletes anything
there. Until you choose a folder, transcripts stay in the working data; once
you choose one, every existing transcript is written out within five
minutes. The same happens when you choose a different folder: the
transcripts Notarie still has are written into the new one, and the files
in the old folder are left where they are.

The working data lives in `~/Library/Application Support/notarie/`, with one
internal folder per recording. It includes the audio, `meta.json` with the
recording details and calendar guests, `results.json` with the transcription
segments used for naming, and an internal copy of the transcript. Audio is
compressed after transcription. By default, Notarie keeps the internal audio
for 30 days. After a transcript has been written to your chosen folder, the
corresponding internal recording folder is removed when that period ends.
Notarie does this clean-up when it starts, so an app left running for weeks
removes nothing until it is next opened. A recording that has not been
transcribed, or whose transcript has not reached your folder yet, is kept
whatever its age. The transcript in your chosen folder is never deleted.

Speech models are cached in
`~/Documents/huggingface/models/argmaxinc/whisperkit-coreml` and speaker
models in `~/Library/Application Support/FluidAudio/Models`. An OpenAI key,
if you add one, is kept in your login keychain.

## How Notarie fits your workflow

Notarie stops at the transcript. It does not summarise meetings, list action
items or keep your notes. Those are left to the tools you already use, which
read the Markdown files in your transcripts folder. Below are two examples,
Obsidian for keeping and finding meetings, and Claude Cowork for working
with what was said. They work well together.

### Obsidian

1. In Obsidian, create a folder in your vault for meetings, for example
   `Meetings`.
2. In Notarie, open Settings › General, click Choose… next to Transcripts
   folder and pick that folder.
3. Existing transcripts are written there within five minutes. New ones
   appear when a recording has been transcribed.

Obsidian shows the block at the top of each file as properties: `title`,
`started_at`, `ended_at` and `calendar_event_url`, plus `attendees` and
`location` with full meeting details on (Settings › General). You can search
by them, sort the folder by them, or list meetings in a table. With the
Dataview community plugin, for example:

````
```dataview
TABLE started_at AS "Started", attendees AS "Guests"
FROM "Meetings"
SORT started_at DESC
```
````

To connect a meeting to the rest of your notes, link to the transcript from a
daily note or project note, for example `[[2026-12-04 1400 Weekly sync]]`.

Keep your own notes in a separate note that links to the transcript, not in
the transcript file. Notarie writes the transcript again when you name
speakers or transcribe it again, and anything you typed into that file would
be lost. Notarie never deletes files in the folder, and leaves files it did
not write alone, so a `Summaries` or `Notes` folder next to the transcripts
is safe.

### Claude Cowork

Cowork is a mode in the Claude desktop app where Claude can read and write
files in a folder you choose.

1. Open the Claude desktop app and start a Cowork task.
2. Choose your transcripts folder (or the Obsidian vault that holds it) as
   the folder Claude works in.
3. If macOS asks whether Claude may open your Documents folder, allow it.
   Without that, Claude cannot read transcripts saved in Documents.

Then ask in plain words. Some prompts that work well with transcripts:

After a meeting:

- "Summarise today's meeting with Anna in five bullet points and list what
  I agreed to do, with deadlines if any were mentioned."
- "Write a short follow-up email to the guests of yesterday's planning
  meeting with the decisions and next steps."
- "What questions did the customer ask in this morning's call that we did
  not answer?"

Across meetings:

- "What have we decided about the budget in the meetings this month? Quote
  who said it and link to the transcript."
- "List every action item assigned to me in the last two weeks that does not
  appear as done in a later meeting."
- "How has the launch date changed across the weekly syncs since October?"

Before a meeting:

- "I'm meeting Lars tomorrow. Summarise what we discussed in our last three
  meetings and what I promised him."
- "Prepare an agenda for Thursday's steering group from the open points in
  the last two steering group transcripts."

Speaker labels help. Name the speakers in Notarie (the Recordings
window) before you ask about who said what; otherwise Claude
sees "Them (A)" and "Them (B)".

### Ongoing use

For a summary of every meeting without asking each time, set up a scheduled
task in Cowork. An example to run every weekday at 18:00:

> Read the transcripts in this folder that started today. For each one,
> write a note in the Summaries folder with the same file name, containing a
> link to the transcript, a five-line summary, the decisions, and the action
> items with who owns them. Then add today's open action items to
> Summaries/Open actions.md, and remove items that a meeting today marked as
> done.

And a weekly one, for Friday afternoons:

> Read this week's summaries in the Summaries folder and write
> Summaries/Week <week number>.md with the main decisions, the open action
> items by owner, and anything that came up in more than one meeting.

A scheduled task that uses a folder on your Mac runs only while the Mac is
awake and the Claude app is open. If the transcripts folder is inside your
Obsidian vault, the summaries Claude writes show up in Obsidian too, next to
the transcripts.

Other tools work the same way: anything that can read a folder of Markdown
files can use your transcripts. For your own scripts, the JSON file beside
each transcript (see [Your transcripts](#your-transcripts)) has each line's
speaker and times.

### Transcribing files from your own scripts

The installed app can turn audio files into text for another program on
your Mac, such as a script that archives voice notes:

```sh
/Applications/Notarie.app/Contents/MacOS/notarie --transcribe-file note.opus
```

It prints the text and leaves nothing in Notarie: no recording, no
transcript file, nothing in the menu or the Recordings window. It runs on
your Mac only and never uses OpenAI.

- Give it several files, or `-` to read file names from standard input, and
  the model is loaded once for all of them. Loading takes about ten seconds.
- `--json` prints one line of JSON per file, with the text, the language,
  the length and each line's times.
- `--model large-v3_turbo` chooses a model; without it the one in Settings
  is used. The model must already be downloaded, which happens the first
  time the app transcribes with it.
- `--language sv` fixes the language. `--language auto` detects it among the
  languages in Settings › Transcription; audio in another language comes
  out wrong, so add the languages you need there, or set `STT_LANGUAGES`
  (for example `STT_LANGUAGES=en,sv,ar`) for the call.
- While Notarie is recording or transcribing a meeting it does nothing and
  exits with status 75, so the script can try again later. A running app
  older than this command is not noticed.

Exit status: 0 when every file was transcribed, 64 wrong usage, 65 not an
audio file, 66 file missing or unreadable, 69 model not downloaded, 70
transcription failed, 75 busy. One bad file does not stop the others.

## Privacy

Audio, transcripts and calendar data stay on your Mac. The only exception is
cloud transcription: when a cloud model is used for a recording, that
recording's audio goes to OpenAI with your key. "Test Key" in Settings ›
Cloud uses the key to request OpenAI's model list. It does not send audio or
transcript text. Notarie has no telemetry or analytics. It asks GitHub for
new releases only when you turn that on or press Check Now (see [Updates](#updates)).

The models are downloaded from Hugging Face on first use
(`argmaxinc/whisperkit-coreml` and `FluidInference/speaker-diarization-coreml`).
Once a speech model is complete on disk it is loaded from there, and Notarie
transcribes with no network connection. None of these requests carry audio,
transcripts or personal data.

For a recording made from a calendar event, the guests' names and email
addresses are kept in that recording's `meta.json`. The transcript carries
the event's identifier and link, and in a 1:1 the other person's name. Guests
and the invite's notes are written into the transcript only with full meeting
details on.

"Recognise voices from earlier recordings" is off by default and asks for
confirmation when you turn it on. While it is on, Notarie stores a voiceprint
of every voice it separates, named or not. Voiceprints are biometric data.
Recording and biometric-data laws vary by location and workplace. Check the
rules that apply to everyone in the meeting before enabling voice recognition.
The voiceprints are encrypted, left out of backups, never written into a
transcript and never sent anywhere. Unnamed voices are deleted at the next
launch after their recording's audio is gone. Named ones stay until you choose
Forget in the Voices… window. Turning the setting off stops new voiceprints
and keeps the stored ones.

For how Notarie protects your data, see [SECURITY.md](../SECURITY.md).

## Permissions

Grant permissions in System Settings › Privacy & Security, then relaunch
Notarie. Settings › Permissions shows where each one stands.

| Permission | Used for | Without it |
| --- | --- | --- |
| Microphone | Your side of the meeting. | Nothing can be recorded. |
| System Audio Recording | The call's audio when "Record the call with" is System Audio Recording, the default. | Your side is recorded, the other side is silent. Notarie warns when the call is silent 15 seconds into a recording, until it has recorded call audio once. After that a silent call is taken as nobody speaking yet, and there is no warning. |
| Screen Recording, only when "Record the call with" is Screen Recording | The call's audio. | The recording doesn't start. |
| Screen Recording, only with "Read names from the call window" | A screenshot of the meeting window every 2 seconds, read on the Mac. | Voices keep their letters. |
| Calendars, optional | The prompt before meetings and names from invites. | No prompts; start recordings from the menu. |
| Full Disk Access, optional | Reading the Voice Memos library. Choose Import Voice Memos… once so Notarie appears in the Full Disk Access list. Then turn it on in System Settings and relaunch Notarie. | Import Voice Memos… can't read the library. |

Both audio permissions are listed under Screen & System Audio Recording. The
default method needs System Audio Recording permission, can leave out apps you
list and does not trigger screen recording reminders. If it records silence
despite that permission, choose "Screen Recording" under Settings › Transcription › Call
audio. That method needs
Screen Recording permission. macOS can't report the System Audio Recording
grant, so silence is the only sign that it is missing.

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
  try the other Call audio choice.
- The microphone records silence. Check the input in System Settings › Sound.
  If it's your iPhone through Continuity, pick another input.
- A meeting is missing from the calendar prompt. Check that it shows in the
  Calendar app and that its calendar is ticked in Settings › Calendar.
- "Notarie is already running." Only one copy can run. Quit the first one
  from the menu bar or Activity Monitor and open it again.
- macOS asks for permissions again. A downloaded release and a source build
  are signed differently, so macOS treats them as different apps; stick with
  one. A source build made without the signing identity changes signature
  on every build; run `bash scripts/setup-signing-identity.sh` once and
  rebuild. If an old entry remains, remove it from the list in System
  Settings › Privacy & Security with the minus button.
- If you are reporting a problem, see [Logs](development.md#logs) for the
  command that collects Notarie's notices and errors.

## Settings

<p align="center"><img src="images/settings.png" width="540" alt="The Settings window on its Transcription tab: model, language, your languages, Voice Memos and the call audio settings"><br><sub><em>Settings, on the Transcription tab</em></sub></p>

Settings are changed in the app (menu bar › Settings…). Developers can also
change them from Terminal; see [Settings from the command line](development.md#settings-from-the-command-line).

## Updates

Notarie does not look for updates unless you ask it to. In Settings ›
General, under Updates, press Check Now to ask once, or turn on "Check for
updates" to have it ask GitHub once a day.

When a newer release exists, Settings and the menu show "Update to Notarie
…". Click it and Notarie downloads the release, checks that it is signed by
the same developer and notarized by Apple, replaces itself and reopens.
Your recordings, transcripts, settings, voices and permissions stay as they
are. It never updates on its own, and it won't while it is recording or
transcribing.

A copy you built from source doesn't update itself; build it again. If
Notarie says it can't change the folder it is in, download the new version
from the [releases page](https://github.com/jwiderberg/notarie/releases/latest)
and replace the app by hand.

## Uninstall

If you downloaded the release:

1. Quit Notarie from its menu bar icon.
2. Open Applications in Finder and drag Notarie to the Trash.
3. To remove its recordings, internal transcript copies and stored voice data,
   delete `~/Library/Application Support/notarie`.
4. To remove downloaded models, delete
   `~/Documents/huggingface/models/argmaxinc/whisperkit-coreml` and
   `~/Library/Application Support/FluidAudio/Models`.
5. Open Keychain Access, search for `com.jwiderberg.notarie`, and delete the
   items whose account names are `OPENAI_API_KEY` and `VOICES_KEY`.
6. To reset Notarie's macOS permissions, open Terminal and run
   `tccutil reset All com.jwiderberg.notarie`.

These steps do not remove your chosen transcripts folder. Delete it separately
if you no longer want those files.

If you built Notarie from source, run these commands from the repository
folder:

```sh
bash scripts/uninstall.sh --dry-run   # preview
bash scripts/uninstall.sh
```

The script asks before each step, with no as the default. It can remove the
app, its working data, the keychain items, the local signing identity and the
permission grants. It stops if Notarie is running and does not touch your
chosen transcripts folder.
