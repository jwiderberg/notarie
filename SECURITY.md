# Security

## What Notarie can access

Notarie is a Mac app for one person. It runs under your macOS account and has
no account system, no server and no multi-user mode. Recordings and
transcripts are files on your disk.

It can use the microphone and record the audio your Mac plays. Call audio
needs the System Audio Recording permission, or Screen Recording if you pick
that engine in Settings. With "Read names from the call window" on, it also
uses Screen Recording to read the text in the meeting window while a recording
runs. It can read your calendar and, if you allow it, the Voice Memos library.

What needs protecting is the meeting audio, the transcripts, your OpenAI key
if you add one, and the permissions themselves. An app that holds them can
listen whenever it runs.

## What it protects against

The design is mostly about other software running under your account. Such
software can usually read any file your account can read, and Notarie cannot
keep transcripts from it. What Notarie does is make it harder for another
program to use Notarie's microphone and recording permissions or to read its
key.

- Releases are signed with the macOS hardened runtime, which blocks the usual
  ways of injecting code into an app or attaching a debugger to it. The
  entitlements in `App/Notarie.entitlements` ask only for audio input and for
  calendar access. None of this helps against a compromised macOS or an
  attacker who controls the whole system.
- `scripts/setup-signing-identity.sh` creates the local signing identity with
  a private key that cannot be exported and that only `/usr/bin/codesign` may
  use without a prompt. Other software cannot take the key. It can still ask
  `codesign` to sign a modified copy of the app with it, as described under
  "What it does not protect against".
- The OpenAI key is a keychain item.
- An installed build accepts only these command-line flags: `--version`,
  `--harnesses`, `--settings`, `--cleanup-test`, `--self-test` and
  `--transcribe-file`. The developer commands that record, capture the meeting
  window, read the calendar or Voice Memos, or call OpenAI are not compiled
  into it. Another program therefore cannot run
  `open Notarie.app --args …` to use Notarie's permissions while nothing shows
  in the menu bar. `scripts/make-app.sh` refuses to sign a build that contains
  those commands for distribution.
- `--transcribe-file` turns the audio files it is given into text on this Mac.
  It refuses the OpenAI model, downloads nothing, reads no key and writes only
  to standard output. Any program running as you can use it, but that program
  could as well run a speech model of its own.
- Only one copy of the app can run at a time. A second copy would treat a
  recording in progress as abandoned and delete audio that is still being
  written.
- Requests to OpenAI use a network session that keeps no disk cache and no
  cookies and does not follow redirects, so the key and the uploaded audio
  are not left in `~/Library/Caches`.
- Titles, speaker names and file names that come from calendar invitations or
  imported files are cleaned before they are used as file names or written
  into a transcript. The silence added after a device change has a maximum
  length.

A calendar invitation or a media file from someone else should not be able to
crash the app, write outside its folders or put markup into your notes.
Frontmatter values are quoted, so an invite title cannot be read as a number,
a date or a broken field. HTML and images in a title, in the invite notes or
in the speech are written so that a notes app shows them as text and loads
nothing. Links stay clickable. If you find a gap here, please report it.

Someone watching the network sees HTTPS traffic to the two services below and
nothing else. The server addresses are fixed in the code and cannot be
changed in settings.

## Network access and stored data

Notarie has no telemetry, analytics or crash reporting. It connects to
Hugging Face for model files, to OpenAI when you use cloud transcription or
test a key, and to GitHub when you let it check for updates.

Checking for updates is off by default. With "Check for updates" on in
Settings › General, Notarie asks GitHub once a day for this repository's
latest release, and once whenever you press Check Now. The request carries
no version number and no identifier. GitHub sees the address it comes from
and the client name "Notarie".

An update is installed only after you click to install it, and never while a
recording or a transcription is running. Notarie downloads the release's zip
from GitHub, compares it with the SHA-256 the release lists and unpacks it.
Before anything is replaced, the unpacked app must be Notarie, signed with a
Developer ID of the same team as the copy you are running, notarized by
Apple, and a newer version. A file that fails any of these is discarded and
the installed app is left as it was. This check does not depend on GitHub or
the network being honest. It does depend on the Developer ID key, as
described under Releases. Only the app itself is replaced. Recordings,
settings, voiceprints, keys and permissions are not touched. A copy built
from source has no Developer ID to compare with and does not update itself.

The speech and speaker models are downloaded from Hugging Face the first time
they are used. A speech model that is complete on disk is loaded from there
and nothing is asked of the network. Only a model that is missing files, such
as one whose download was interrupted, makes Notarie contact Hugging Face
again. These requests carry no audio, transcripts or personal data.

OpenAI receives a recording's audio when you transcribe it with the cloud
model and your own key. The app does this only after you turn on cloud
transcription. The setting is checked again when each transcription starts,
so one that was waiting its turn when you turned it off is transcribed on the
Mac. A recording whose transcription was interrupted or failed is picked up
at the next launch with the model it was queued with. Making OpenAI the
default afterwards does not send it there. A transcription already being sent is finished. The developer commands do it only when `--model` names the
cloud model. "Test Key" asks OpenAI for its model list with your key and
sends no audio or text.

Audio, transcripts and calendar data go nowhere else. For a recording tagged
with a calendar event, the attendees' names and email addresses, the location
and the invitation notes are stored in that recording's `meta.json` on your
Mac. They are added to the Markdown file in your transcripts folder only when
full meeting details is on in Settings › General.

The call window is read only during a recording and only with "Read names
from the call window" on in Settings › Speakers. Every 2 seconds the app
looks for the meeting window of Zoom, Teams, Webex or Google Meet,
screenshots that window and no other, reads the text with Apple Vision on the
Mac and discards the image. A browser window counts only while the meeting's
tab is in front, and this is checked before every screenshot. If you pick a
window yourself in the menu, that window is read and no other. If it closes,
nothing is read until you pick again or go back to Automatic. A browser window
you picked is read only while its title is the one it had when you picked it.
That is a comparison of titles: another tab with the same title would be read
too. It keeps the names on the video tiles, which tile is highlighted, the
caption lines and other visible words, which can include shared content. This
text is stored in the recording's `call.jsonl`, is used to name the speakers,
is not sent anywhere and is removed when the recording's folder is pruned.

Each transcription's segments, voices and saved names are kept in the
recording's `results.json` with file mode 0600. It holds the same text as the
transcript and is not sent anywhere.

Voiceprints are made only with "Recognise voices from earlier recordings" on,
which is off by default. They are made only for recordings transcribed on
this Mac and for voices with at least 15 seconds of speech. They are stored
in `voices.enc` in the app's Application Support folder, encrypted with
AES-256-GCM under a random key kept in the login keychain. The file has mode
0600 and is excluded from backups. It also holds the names, links and answers
you gave, and each recording's title and time. Voiceprints are not logged,
written into transcripts or sent anywhere. If the file cannot be decrypted,
the app says so and leaves it as it is. "Forget" deletes one person's
voiceprints. "Forget All Voices" deletes the file and its key. Names already
written into transcripts stay there. The encryption does not help against
malware that gets the key out of the keychain.

With "Suggest calendar guests" on, which is off by default, choosing a
recording in the Recordings window reads the calendar events from the time of
that recording and lists their guests. What is read then is not stored,
logged or sent. A name you pick and save is written into the transcript.

Notarie writes to the macOS system log. Those lines include meeting titles,
the names of imported files and the recording folder names made from them,
so that a problem can be traced to a recording. Of an error, its kind and code
are written, such as `NSCocoaErrorDomain 513`. Transcript text, window
titles, file paths and the text of errors are not readable there. The log can be
read by administrator accounts on the Mac and is part of a sysdiagnose, so
look through one before you send it to anyone.

Notarie runs no shell commands and loads no plug-ins. The one program it
starts is macOS's own `/usr/bin/ditto`, to unpack an update you asked for. `scripts/make-app.sh`
also refuses to build an app that links the prebuilt native text-processing
library an earlier version of a dependency shipped.

## What it does not protect against

- A program running under your account can call `codesign` with the local
  identity and produce an app that macOS takes for Notarie. If you do not
  accept that, build with `--no-identity` and grant the permissions again
  after each build.
- Anyone using your logged-in session or your unlocked Mac can read the
  recordings and transcripts, since they are ordinary files. Use FileVault
  and a lock screen.
- A program running as you could copy `voices.enc` and put the copy back
  after you choose Forget. The key is the same, so the forgotten voiceprints
  would be back. Keeping a version number for the file in the keychain would
  prevent this and is not done yet.
- Malware with root access, or a compromised macOS, gets past all of the
  above.
- If your transcripts folder syncs to a cloud service or is shared, that
  service's access rules decide who can read it.
- Audio sent for cloud transcription is handled under OpenAI's terms.
- Model downloads from Hugging Face use HTTPS and are checked by size only,
  not against a known hash. Someone who controls those repositories or your
  connection to them could serve a different model. The models are Core ML
  weights, which limits what a swapped model could do, but this has not
  been verified further.
- Notarie depends on WhisperKit and FluidAudio, at the versions pinned in
  `Package.resolved`. Read the dependencies you build.
- A source build is self-signed. The local identity gives macOS a stable
  signature to attach the permissions to, but nobody else vouches for that
  build. Downloaded releases are notarized, as described under Releases.
- Recording laws depend on where you and the other people are. Getting any
  consent those laws require is up to you.

## Releases

`.github/workflows/release.yml` builds a release on a GitHub-hosted runner
from the commit the tag points at. It signs the app with a Developer ID
Application certificate, has Apple notarize it, staples the ticket and zips
the app. It publishes the zip, its SHA-256 and a build-provenance attestation
signed through Sigstore. Only the latest release is kept. The workflow
deletes the older ones after publishing, and their tags stay in the
repository.

You can check three things about a download. The commands are in
docs/development.md under "Verify a download".

- The SHA-256 shows that your file is the one that was published.
- `gh attestation verify` shows that the file was built by this repository's
  release workflow from that commit. GitHub signs the statement through
  Sigstore, and the repository cannot forge one afterwards. Run it with
  `--source-ref refs/tags/v<version>` and
  `--signer-workflow jwiderberg/notarie/.github/workflows/release.yml` so that
  a file built from a branch or by another workflow fails.
- `spctl --assess` shows that Apple's notary service scanned the binary and
  that a Developer ID certificate signed it. The Team ID is in the release
  notes.

These checks still rely on the source and the dependency versions in the
repository and on GitHub's macOS build environment.

### Release signing keys

The Developer ID private key and the notarization API key are GitHub
repository secrets, readable only by workflow runs. The job that uses them
runs only for a `v*` tag, and a tag ruleset lets only the owner create such
tags, so a branch pushed by someone else never reaches the keys. Someone who
takes over the GitHub account, or finds a way to run code in this
repository's Actions, could still sign a build.

The attestation records the commit and the workflow that produced a build.
Verifying with the options above therefore catches a build that did not come
from a tagged commit in this repository. Apple can revoke the certificate and
keeps a record of every notarized build. The local "Notarie Dev" identity for
source builds is a separate key that never leaves your Mac.

## Reporting a vulnerability

Please report privately through a GitHub security advisory:
<https://github.com/jwiderberg/notarie/security/advisories/new>

Say what you found, how to reproduce it and which macOS version you use.
Please do not open a public issue for anything that exposes recordings or
keys. Notarie has one maintainer, so allow about a week for a reply. What can
be fixed is fixed, and the reporter is credited in the release notes unless
you would prefer not to be named.

Supported versions are the latest release and the `main` branch.
