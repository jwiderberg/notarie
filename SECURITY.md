# Security

## What Notarie is, for the purpose of a threat model

Notarie is a single-user Mac app that runs under your macOS account. It can
access the microphone and call audio. Call audio uses System Audio Recording
permission by default, or Screen Recording permission if you choose Screen
Recording for the call audio. With "Read names from the call window" on, it
also uses Screen Recording permission to read the meeting
window's text during a recording. It can read your calendar and, if you allow
it, the Voice Memos library. It stores recordings and transcripts on your disk
and does not provide an account, server component or multi-user mode.

The sensitive data is meeting audio and transcripts, an OpenAI key if you add
one, and the macOS permissions granted to Notarie. Those permissions give the
app an ongoing ability to listen when it is running.

## Who the design defends against

Other software running under your account is the main case this design
addresses. Unsandboxed software running as your account may be able to read
ordinary files that your account can read. Notarie cannot protect transcripts
from software that already has that access. It does limit ordinary attempts to
borrow the app's microphone and recording permissions or read its key:

- The release uses the macOS hardened runtime, a set of protections against
  common forms of code injection and debugging. It also uses a restricted
  entitlements file. Entitlements are the system permissions requested by the
  app's signature; `App/Notarie.entitlements` requests audio input and calendar
  access for the optional calendar prompts. Together, these measures block
  ordinary attempts to inject code or attach a debugger. They do not protect
  against a compromised macOS system or an attacker with full system control.
- The local signing identity created by
  `scripts/setup-signing-identity.sh` is imported into the login keychain with
  its private key marked non-exportable. Only `/usr/bin/codesign` may use it
  without a prompt. Other software cannot extract the key directly, but
  software running as your account could ask `/usr/bin/codesign` to use it to
  re-sign a modified copy. This reduces the ways the key can be misused but
  does not rule them out; see "What we do not protect against".
- The OpenAI key is stored as a keychain item.
- A downloaded or installed build accepts only a few command-line flags
  (`--version`, `--harnesses`, `--settings`, `--cleanup-test`, `--self-test`
  and `--transcribe-file`). `--transcribe-file` turns audio files it is
  given into text on this Mac: it refuses the OpenAI model, downloads
  nothing, reads no key and writes only to its standard output. Any program
  running as you can use it, as it could run a speech model of its own. The
  developer test commands that record, capture the
  meeting window, read the calendar or Voice Memos, or call OpenAI are left
  out when the binary is compiled, so another program can't start one with
  `open Notarie.app --args …` and use Notarie's permissions without the menu
  bar showing it. `scripts/make-app.sh` refuses to sign a build that has them
  for distribution.
- A single-instance lock prevents a second copy of the app from treating a
  live recording as abandoned and deleting audio that is still being written.
- The app's requests to OpenAI use an ephemeral network session. It does not
  write a disk cache or cookies and does not follow redirects, so the key and
  uploaded audio are not left in `~/Library/Caches`.
- Titles, speaker names and file names from calendar invitations or imported
  files are cleaned before they become file names or transcript text. Silence
  added after a device change is limited in length.

Untrusted calendar invitations and media files should not be able to crash the
app, write outside its folders or inject text into your notes. Frontmatter
values are quoted so an invite title can't turn into a number, a date or a
broken field, and HTML or images in a title, the invite notes or the speech
are written so a notes app shows them as text instead of loading them. Links
stay clickable. Reports of gaps are welcome.

Network observers see only HTTPS traffic in the cases below. Server addresses
cannot be configured, and the OpenAI address is fixed.

## Network access and stored data

Notarie does not include telemetry, analytics, crash reporting or update
checks. It connects to Hugging Face for model files and to OpenAI only when you
use cloud transcription or test a key.

Hugging Face supplies the speech and speaker models when they are first used.
Each time WhisperKit loads a speech model, once per launch, it requests the
model's file list to check the cached copy. These requests do not contain
audio, transcripts or personal data.

OpenAI receives a recording's audio when you use the cloud model with your own
key. In the app, this happens only after you turn on cloud transcription. The
command-line harnesses require an explicit `--model` choice as consent. When
you press "Test Key", Notarie uses the key to request OpenAI's model list; it
does not send audio or transcript text.

Audio, transcripts and calendar data are not sent anywhere else. The names and
email addresses of calendar attendees, the location and the invitation notes
for a tagged recording are stored in that recording's `meta.json` on your Mac.
They are added to the Markdown file in your transcripts folder only when full
meeting details is on in Settings › General.

The call window is read only while a recording runs and "Read names from the
call window" is on in Settings › Speakers. Every 2 seconds the app takes a
screenshot of the meeting window alone for Zoom, Teams, Webex or Google Meet.
It reads the image on the Mac with Apple Vision and discards the image. It
keeps the names on video tiles, the highlighted speaker, caption lines and
other visible words, which can include shared content. This text is stored in
the recording's `call.jsonl` on your Mac and used to name the speakers. It is
not sent anywhere and is removed when the recording's folder is pruned.

Each transcription's segments, voices and saved names are kept in the
recording's `results.json`, with file mode 0600. It contains the same text as
the transcript and is not sent anywhere.

Voiceprints are made only when "Recognise voices from earlier recordings" is
on, and the setting is off by default. They are made only for recordings
transcribed on this Mac and for voices with at least 15 seconds of speech.
They are kept in `voices.enc` in the app's Application Support folder and
encrypted with AES-256-GCM. The random key is in the login keychain, the file
mode is 0600, and the file is excluded from backups. The file also holds the
names, links and answers, together with each recording's title and time.
Voiceprints are not logged, added to transcripts or sent anywhere. If the file
cannot be decrypted, the app reports the problem and does not replace it.
"Forget" deletes a person's voiceprints, while "Forget All Voices" deletes the
file and its key. Names already in transcripts remain. The encryption cannot
protect the data from malware that obtains the app's key from the keychain.

With "Suggest calendar guests" on, choosing a recording in the Recordings
window reads the calendar events at the time of that recording and lists their
guests. This setting is off by default. The calendar information read at this
point is not stored, logged or sent. A name you choose and save is added to the
transcript.

Notarie does not run shell commands or load plug-ins. The build also refuses
to link a prebuilt native text-processing library shipped by an earlier
dependency version; `scripts/make-app.sh` checks for it.

## What we do not protect against

- An attacker running under your account can call `codesign` with the local
  identity and produce an app that macOS treats as Notarie. Keep the identity
  only if you accept this, or build with `--no-identity` and grant permissions
  again for each build.
- Someone using your logged-in session or unlocked Mac can read recordings and
  transcripts because they are ordinary files. Use FileVault and a lock screen.
- A program running as you could keep a copy of `voices.enc` and put it back
  after you choose Forget. The file is still encrypted with the same key, so
  the forgotten voiceprints would come back. Tying the file to a version kept
  in the keychain would close this; it isn't done yet.
- Malware with root access, meaning full administrator-level control, or a
  compromised macOS system can bypass these protections.
- A transcripts folder that syncs to a cloud service or is shared exposes its
  contents according to that service's access rules.
- Audio sent for cloud transcription is handled under OpenAI's terms.
- Model downloads from Hugging Face use HTTPS but are checked only by size,
  rather than being pinned to a known hash. Someone who controls those
  repositories or your connection to them could serve a different model. The
  models are Core ML weights, which limits what a swapped model could do, but
  this has not been verified further.
- Notarie builds on WhisperKit and FluidAudio. Their versions are pinned in
  `Package.resolved`; read the dependencies you build.
- A source build is self-signed. The local identity gives macOS a stable
  signature for its permissions, but nobody else vouches for that build.
  Downloaded releases are notarized; see Releases.
- Recording laws depend on where you and the other people are. You are
  responsible for obtaining any consent the applicable rules require.

## Releases

A release is produced by `.github/workflows/release.yml` on a hosted GitHub
runner, from the commit the tag points at. The runner signs the app with a
Developer ID Application certificate, submits it to Apple's notary service,
staples the ticket, zips it, and publishes the zip, its SHA-256 and a
Sigstore-signed build-provenance attestation. Only the latest release is
kept; the workflow deletes the older ones after publishing, and their tags
stay in the repository.

What that lets you check (commands in docs/development.md under "Verify a download"):

- The SHA-256 says the file you hold is the file that was published.
- `gh attestation verify` says this exact file was produced by this
  repository's release workflow from that commit. The statement is signed by
  GitHub through Sigstore; the repository cannot forge it after the fact.
  Run it with `--source-ref refs/tags/v<version>` and `--signer-workflow
  jwiderberg/notarie/.github/workflows/release.yml`, as docs/development.md shows. That
  rules out a file built from a branch or by another workflow.
- `spctl --assess` says Apple's notary service scanned the binary and that it
  is signed by a Developer ID certificate. The Team ID is in the release notes.

Verification still depends on the source and dependency versions in the
repository and on GitHub's hosted macOS build environment.

### Release signing keys

The Developer ID certificate's private key and the notarization API key are
GitHub repository secrets that only workflow runs can read. The job that uses
them runs only for a `v*` tag, and a tag ruleset lets only the owner create
those tags, so a branch pushed by someone else never reaches the keys.
Someone who takes over the GitHub account or finds a way to run code in this
repository's Actions could still sign a build.

The attestation records the commit and workflow used to produce the build, so
verification with the options above detects a build that did not come from a
tagged commit in this repository. Apple can revoke the certificate, and every
notarized build is recorded with Apple. The local "Notarie Dev" identity used
for source builds is a separate key that never leaves your Mac.

## Reporting a vulnerability

Please report privately through a GitHub security advisory on the repository:
<https://github.com/jwiderberg/notarie/security/advisories/new>

Include what you found, how to reproduce it, and the macOS version. Please do
not open a public issue for something that exposes recordings or keys. This is
a one-person project, so expect an acknowledgement within about a week; fixes
are made on a best-effort basis and credited in the release notes unless you
prefer otherwise.

Supported version: the latest release and the `main` branch.
