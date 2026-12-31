# Notarie

<p>
  <a href="https://github.com/jwiderberg/notarie/releases/latest"><img src="https://img.shields.io/github/v/release/jwiderberg/notarie?style=flat-square&label=release&color=171717" alt="Latest release"></a>
  <a href="#install"><img src="https://img.shields.io/badge/macOS-15+-171717?style=flat-square&logo=apple&logoColor=white" alt="macOS 15 or later"></a>
  <a href="docs/development.md"><img src="https://img.shields.io/badge/Swift-6.2-171717?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.2"></a>
  <a href="#transcription"><img src="https://img.shields.io/badge/transcribes-on_your_Mac-171717?style=flat-square" alt="Transcribes on your Mac"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-171717?style=flat-square" alt="MIT license"></a>
</p>

<p align="center"><img src="docs/images/hero.png" width="860" alt="Notarie: every meeting becomes a plain Markdown file on your Mac, with the speakers named. Beside it, a transcript file called 2026-12-17 1400 Weekly planning.md with lines from Me, Anna Berg and Sam Lee."></p>

Notarie is a free, open-source menu bar app. It records any online meeting
(Zoom, Teams, Meet, Webex, Slack, FaceTime or a call in a browser),
transcribes it on your Mac with Whisper, labels the speakers and saves the
transcript as a Markdown file, which can be imported into Obsidian, Claude and
other tools. The audio stays on your Mac unless you choose OpenAI transcription
for a recording.

Notarie also transcribes your iPhone Voice Memos, reads speaker names from the
call window and the calendar invite, and keeps every transcript as a plain file
on your Mac.

## Features

### Recording

- Records meetings in any app. No bot joins the call.
- Records your microphone and the Mac's sound separately, so your words are
  marked as yours even when you talk at the same time.
- Offers to record when a calendar meeting with a Zoom, Meet or Teams link is
  about to start.
- Also records meetings in a room on the Mac's microphone.

### Transcription

- Transcribes on your Mac with Whisper. No internet needed once the speech
  model is downloaded.
- Handles calls that switch between languages, such as English and Swedish.
- Removes the other side's voice from your part when you use the Mac's
  speakers instead of headphones.
- Can use OpenAI instead, with your own key. Off until you turn it on.

### Speakers

- Labels who said what.
- Takes names from the calendar invite, the call window (Zoom, Teams, Webex
  and Meet) or what you type.
- Can recognise voices from earlier meetings if you turn it on. It asks
  before naming anyone.

### Voice Memos and files

- Transcribes iPhone Voice Memos. Once a memo has synced through iCloud, pick
  it from a list in Notarie.
- Transcribes audio and video files that macOS can read.

### Transcripts

- Saves each transcript as a Markdown file you can open in any notes app or
  give to an AI tool.
- Includes the title, time and calendar link, and optionally the guests,
  location and invite notes.
- Can also save a JSON file with each line's speaker and timestamps, for your
  own scripts.

## Requirements

A Mac with Apple silicon (M1 or newer), macOS 15 or later, and about 3 GB of
free space for the speech models.

## Install

1. Download `Notarie-<version>.zip` from the
   [latest release](https://github.com/jwiderberg/notarie/releases/latest).
2. Unzip it and drag Notarie into your Applications folder.
3. Open Notarie and look for its icon, a small sheet of paper, in the menu bar.

Setup asks for a transcripts folder and the microphone, then sends you to
System Settings to allow recording the Mac's audio. The release is signed and
notarized by Apple. To check a download or build it yourself, see
[docs/development.md](docs/development.md).

To update, turn on "Check for updates" in Settings › General, or press Check
Now there. When a newer release exists, Notarie offers to install it and
reopens. Your recordings, settings and permissions are kept.

## Use

Join the call, click the Notarie icon in the menu bar and choose Start Recording…. Pick
the meeting from your calendar or type a name. To stop, Option-click the red
dot and choose Stop Recording. ⌃⌥⌘R starts and stops a recording from any
app.

<p align="center"><img src="docs/images/menu.png" width="280" alt="Notarie's menu: Start Recording, Quick Recording, the three most recent recordings, Show All Recordings, Import Voice Memos, Transcribe Audio File, Settings and Quit"><br><sub><em>The menu, from the Notarie icon in the menu bar</em></sub></p>

When the recording stops, Notarie transcribes it. An hour-long meeting takes
a few minutes. The transcript is saved in your chosen folder. The recording
also appears under Recent in the menu. Click it to open the Recordings
window, where you can name speakers or transcribe it again.

<p align="center"><img src="docs/images/recordings.png" width="720" alt="The Recordings window: recordings listed by day on the left; on the right the chosen recording with Open Transcript, Transcribe Again and Show in Finder, and its speakers with a play button and a name field each"><br><sub><em>The Recordings window, with a recording and its speakers</em></sub></p>

Tell the people in the meeting that you are recording. In many places the law
requires their consent.

## How Notarie fits your workflow

Notarie stops at the transcript. Summaries, action items and your own notes
are left to the tools you already use, which read the Markdown files in your
transcripts folder.

### Obsidian

Choose a folder inside your vault as the transcripts folder, for example
`Meetings` (Settings › General › Choose…). New transcripts appear in
Obsidian as soon as they are written. The title, date and calendar link at
the top of each file show as properties, so you can search and sort meetings
by them and link to a meeting from a daily or project note.

Keep your own notes in a separate note that links to the transcript. Notarie
writes the transcript again when you name speakers or transcribe it again,
and edits made in that file would be lost.

### Claude Cowork

In the Claude desktop app, start a Cowork task and choose the transcripts
folder as the folder Claude works in. macOS may ask whether Claude can open
your Documents folder. Then ask in plain words, for example:

- "Summarise today's meeting with Anna and list the agreed actions."
- "What was decided about the budget in the meetings this month?"
- "Write a follow-up email from yesterday's planning meeting."

For ongoing use, set up a scheduled task in Cowork, for example every
weekday at 18:00: read today's transcripts, write a summary of each into a
`Summaries` folder and list the open action items. A scheduled task that
uses a folder on your Mac runs only while the Mac is awake and the Claude
app is open.

If the transcripts folder is in your Obsidian vault, Claude's summaries show
up in Obsidian too. The [user guide](docs/guide.md#how-notarie-fits-your-workflow)
has more example prompts.

## Privacy

Recording, transcription and speaker recognition run on your Mac. Audio is
sent out only if you choose cloud transcription for a recording, and then
only to OpenAI with your own key. Voiceprints for voice recognition are off
by default, encrypted and never leave the Mac. The speech models are
downloaded from Hugging Face on first use. Checking for updates is off by
default. Details are in the
[user guide](docs/guide.md#privacy) and [SECURITY.md](SECURITY.md).

## Compared with other tools

| | Bot in the call | Call apps | Transcribed | Price | Transcripts kept | iPhone Voice Memos |
| --- | --- | --- | --- | --- | --- | --- |
| Notarie | No | Any | On the Mac; OpenAI with your key if you choose | Free, open source | Markdown files in your folder | Picks them from a list and transcribes them |
| [MacWhisper](https://macwhisper.com) | No | Zoom, Teams, Webex and more | On the Mac | Free; meetings and speakers need Pro, €64 once | In the app; exports .md, .txt, .docx and more | One at a time, shared to its iPhone app |
| [Granola](https://www.granola.ai) | No | Any | In the cloud | Free with 30 days of notes; $14 a month per person | Granola's cloud | No |
| [ElevenAI](https://elevenlabs.io/elevenai) | No | Any | In the cloud | Free during the early-access beta (Mac); later price not announced | On your Mac; ElevenLabs' cloud when shared | No |
| [Otter](https://otter.ai/pricing) | Yes | Zoom, Teams, Meet | In the cloud | Free 300 minutes a month; Pro $8.33 a month, billed yearly | Otter's cloud | No |
| [Read AI](https://www.read.ai/pricing) | Yes | Zoom, Teams, Meet | In the cloud | Free 5 meetings a month; Pro $15 a month, billed yearly | Read AI's cloud | No |
| Teams intelligent recap | Built in | Teams only | Microsoft's cloud | Teams Premium $10 or Copilot $30 a month per person | Microsoft 365 | No |
| Meet "Take notes for me" | Built in | Meet only | Google's cloud | Workspace Business Standard or higher, for the organiser | Google Docs | No |
| [Plaud](https://www.plaud.ai/pages/plaud-ai-plan-pricing) | No, a device | Any, it records the room | In the cloud | Device, then 300 minutes a month free; Pro $8.33 a month, billed yearly | Plaud's cloud | No |
| [Pocket](https://heypocket.com) | No, a device | Any, it records the room | In the cloud | Device, standard accuracy free; Pro $19.99 a month, billed yearly | Pocket's cloud | No |

Prices as of December 2026.

## Speech models compared

Notarie transcribes with Whisper Large v3. It was measured against other
models that run on a Mac, on the same clips: 25 read sentences each in English,
Arabic and Swedish from the public [FLEURS](https://huggingface.co/datasets/google/fleurs)
set. The figure is the word error rate, the share of words that came out
wrong, so lower is better.

| Model | Size on disk | Languages | English | Arabic | Swedish | Speed |
| --- | --- | --- | --- | --- | --- | --- |
| [Whisper Large v3](https://huggingface.co/argmaxinc/whisperkit-coreml) through WhisperKit (what Notarie uses) | 2.9 GB | 100 | 6.3 % | 8.6 % | 11.1 % | 3× |
| [Whisper Large v3 Turbo](https://huggingface.co/argmaxinc/whisperkit-coreml) through WhisperKit (can be chosen in Settings) | 3.0 GB | 100 | 5.2 % | 9.4 % | 12.2 % | 2× |
| [Cohere Transcribe 2.0](https://huggingface.co/FluidInference/cohere-transcribe-2.0-coreml) | 4.6 GB | 14 | 4.1 % | 2.4 % | no Swedish | 16× |
| [Cohere Transcribe 2.0 Nano](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml) | 1.5 GB | 14 | 5.0 % | 3.4 % | no Swedish | 48× |
| [Parakeet TDT v3](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) | 470 MB | 25 | 5.0 % | no Arabic | 17.3 % | 43× |
| [tinyasr](https://github.com/dkaraush/tinyasr) | 37 to 48 MB per language group | 75 | 8.1 % | 5.2 % | 16.9 % | 61× |

Speed is how many times faster than the recording a 15-minute meeting was
transcribed on a MacBook Pro with an M3 Max, loading the model included.
Measured in December 2026.

Read sentences are easier than meetings. On two real meeting recordings,
which have no reference text to score against, tinyasr wrote about a third of
the words Whisper wrote and left whole minutes empty. It also takes one
language per recording, while Notarie's Whisper setup follows a call that
switches language. Parakeet kept up with Whisper's word count on the English
meeting, but it has no Arabic and is weaker in Swedish. The Cohere models
have no Swedish. That is why Notarie stays on Whisper for now.

The comparison can be repeated and extended with `scripts/stt-bench.py`,
described in [Building and developing](docs/development.md).

## Documentation

- [User guide](docs/guide.md): recording, speakers and voice recognition,
  calendars, transcription, your files, using transcripts with Obsidian and
  Claude, permissions, troubleshooting, settings, uninstall
- [Building and developing](docs/development.md): build from source, verify a
  download, tests and releases

## Why it was built

Teams, Zoom and Meet each have a notes feature, and each covers only its own
platform and needs its own licence. Teams' intelligent recap needs
Teams Premium or a Microsoft 365 Copilot seat
([Microsoft Learn](https://learn.microsoft.com/en-us/microsoftteams/intelligent-recap-calls-meetings)).
Meet's "Take notes for me" needs Workspace Business Standard or higher on the
organiser's account, so a guest gets nothing
([Google Meet help](https://support.google.com/meet/answer/14754931)).

Then there are the bots: note-taking services that join your meeting as a
participant, and other people's bots that join yours, sometimes for meetings
their owner isn't attending. The University of Washington blocked Read AI from
its Zoom and Teams because the bot was sitting in meetings its own users had skipped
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
([Plaud pricing](https://www.plaud.ai/pages/plaud-ai-plan-pricing)). A
Pocket transcribes without a plan at standard accuracy; the highest accuracy
and speaker names cost $19.99 a month, billed yearly
([Pocket](https://heypocket.com)). Either way the audio goes to their
servers, and the device is mostly a key to the subscription.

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
