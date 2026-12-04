# Notarie

Record and transcribe your meetings on your Mac. No bots join the call.

Notarie is a free, open-source menu bar app. It records any online meeting
(Zoom, Teams, Meet, Webex, Slack, FaceTime or a call in a browser),
transcribes it locally with Whisper, labels the speakers and saves the
transcript as a Markdown file in a folder you choose. The audio stays on your
Mac.

## Features

- Record meetings in any app, with no bot joining
- Records your microphone and the Mac's audio as separate tracks
- Local transcription with Whisper on the Apple Neural Engine
- Multilingual: follows a meeting that switches language
- Speaker recognition: you are "Me", the others "Them (A)", "Them (B)"
- Speaker names from the calendar invite, the call window or typed in
- Optional voice recognition across meetings, confirmed by you each time
- Offers to record when a calendar meeting with a Zoom, Meet or Teams link starts
- Echo removal when you take a call on the Mac's speakers
- In-room meetings, iPhone Voice Memos, and audio or video files
- Transcripts as Markdown with the meeting details, optionally also JSON
- Optional cloud transcription with your own OpenAI key
- No account, no subscription, no telemetry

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
a few minutes. The transcript lands in your folder and under Recordings in
the menu, where you can also name the speakers and transcribe again.

Tell the people in the meeting that you are recording. In many places the law
requires their consent.

## Privacy

Recording, transcription and speaker recognition run on your Mac. Audio is
sent out only if you choose cloud transcription for a recording, and then
only to OpenAI with your own key. Voiceprints for voice recognition are off
by default, encrypted and never leave the Mac. The speech models are
downloaded from Hugging Face on first use. Details are in the
[user guide](docs/guide.md#privacy) and [SECURITY.md](SECURITY.md).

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
