# Notarie

Notarie is a free, open-source menu bar app. It records any online meeting
(Zoom, Teams, Meet, Webex, Slack, FaceTime or a call in a browser),
transcribes it on your Mac with Whisper, labels the speakers and saves the
transcript as a Markdown file, which can be imported into Obsidian, Claude and
other tools. The audio stays on your Mac unless you choose OpenAI transcription
for a recording.

Compared with other meeting recorders, Notarie also transcribes your iPhone
Voice Memos, reads speaker names from the call window and the calendar invite,
and keeps every transcript as a plain file on your Mac.

## Features

- Records meetings in any app without a bot joining the call, so nobody has
  to let a recorder in and the others see no extra participant
- Transcribes your iPhone Voice Memos: record a meeting or a conversation on
  your phone, and once it has synced through iCloud, pick it from a list in
  Notarie and get a transcript with the speakers told apart
- Keeps your voice and the other side's apart by recording your microphone
  and the Mac's sound on separate tracks, so what you said is always marked
  as yours, even when you talk over each other
- Transcribes on your Mac with Whisper, which works without an internet
  connection once the speech model is downloaded
- Writes each part of a meeting in the language that was spoken, so a call
  that moves between English and Swedish is not forced into one language
- Says who said what instead of "Them (A)" and "Them (B)": names come from
  the calendar invite, the call window (Zoom, Teams, Webex and Meet) or what
  you type
- Can recognise voices from earlier meetings if you turn it on, so people you
  meet often need naming only once; it asks you before it names anyone
- Offers to record when a calendar meeting with a Zoom, Meet or Teams link is
  about to start, so you don't forget to press record
- Keeps the other side's words out of your part of the transcript when you
  take a call on the Mac's speakers, where your microphone also picks them up
- Also transcribes meetings in a room, recorded on the Mac's microphone, and
  any audio or video file, such as a recording someone sent you
- Saves each transcript as a Markdown file you can search, open in any notes
  app or give to an AI tool, with the title, time and calendar link, and the
  guests, location and invite notes if you want them
- Can also save a JSON file with every line's speaker and timestamps, so your
  own scripts can pick up new transcripts, for example to send them to a notes
  system or a server of your own
- Can use OpenAI for transcription instead, with your own key and paid to
  OpenAI directly. It is off until you turn it on in Settings
- Needs no account and sends no usage data, so there is nothing to sign up
  for and nothing about how you use it leaves your Mac

## Requirements

A Mac with Apple silicon (M1 or newer), macOS 15 or later, and about 3 GB of
free space for the speech models.

## Install

1. Download `Notarie-<version>.zip` from the
   [latest release](https://github.com/jwiderberg/notarie/releases/latest).
2. Unzip it and drag Notarie into your Applications folder.
3. Open Notarie and look for the microphone icon in the menu bar.

Setup asks for a transcripts folder and the microphone, then sends you to
System Settings to allow recording the Mac's audio. The release is signed and
notarized by Apple. To check a download or build it yourself, see
[docs/development.md](docs/development.md).

## Use

Join the call, click the microphone icon and choose Start Recording…. Pick
the meeting from your calendar or type a name. To stop, Option-click the red
dot and choose Stop Recording. ⌃⌥⌘R starts and stops a recording from any
app.

When the recording stops, Notarie transcribes it. An hour-long meeting takes
a few minutes. The transcript is saved in your chosen folder. The recording
also appears under Recordings in the menu, where you can name speakers or
transcribe it again.

Tell the people in the meeting that you are recording. In many places the law
requires their consent.

## Privacy

Recording, transcription and speaker recognition run on your Mac. Audio is
sent out only if you choose cloud transcription for a recording, and then
only to OpenAI with your own key. Voiceprints for voice recognition are off
by default, encrypted and never leave the Mac. The speech models are
downloaded from Hugging Face on first use. Details are in the
[user guide](docs/guide.md#privacy) and [SECURITY.md](SECURITY.md).

## Compared with other tools

| | Bot in the call | Call apps | Transcribed | Price | Transcripts kept | iPhone Voice Memos |
| --- | --- | --- | --- | --- | --- | --- |
| Notarie | No | Any | On the Mac; OpenAI with your key if you choose | Free, open source | Markdown files in your folder | Picks them from a list and transcribes them |
| [MacWhisper](https://macwhisper.com) | No | Zoom, Teams, Webex and more | On the Mac | Free; meetings and speakers need Pro, €64 once | In the app; exports .md, .txt, .docx and more | One at a time, shared to its iPhone app |
| [Granola](https://www.granola.ai) | No | Any | In the cloud | Free with 30 days of notes; $14 a month per person | Granola's cloud | No |
| [Otter](https://otter.ai/pricing) | Yes | Zoom, Teams, Meet | In the cloud | Free 300 minutes a month; Pro $8.33 a month, billed yearly | Otter's cloud | No |
| [Read AI](https://www.read.ai/pricing) | Yes | Zoom, Teams, Meet | In the cloud | Free 5 meetings a month; Pro $15 a month, billed yearly | Read AI's cloud | No |
| Teams intelligent recap | Built in | Teams only | Microsoft's cloud | Teams Premium $10 or Copilot $30 a month per person | Microsoft 365 | No |
| Meet "Take notes for me" | Built in | Meet only | Google's cloud | Workspace Business Standard or higher, for the organiser | Google Docs | No |
| [Plaud](https://www.plaud.ai/pages/plaud-ai-plan-pricing) | No, a device | Any, it records the room | In the cloud | Device, then 300 minutes a month free; Pro $8.33 a month, billed yearly | Plaud's cloud | No |
| [Pocket](https://heypocket.com) | No, a device | Any, it records the room | In the cloud | Device, standard accuracy free; Pro $19.99 a month, billed yearly | Pocket's cloud | No |

Prices as of December 2026.

## Documentation

- [User guide](docs/guide.md): recording, speakers and voice recognition,
  calendars, transcription, your files, permissions, troubleshooting,
  settings, uninstall
- [Building and developing](docs/development.md): build from source, verify a
  download, tests and releases

## Why I built it

I work across Teams, Zoom and Meet, and each platform's notes feature covers
only that platform and needs its own licence. Teams' intelligent recap needs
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
