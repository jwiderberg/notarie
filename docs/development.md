# Building and developing Notarie

## Build from source

You need Swift 6.2 or newer. It is included with Xcode 26 and with the matching
Xcode 26 Command Line Tools. Check with `swift --version`.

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

The script does not use `sudo`. It runs Swift Package Manager, which may
download dependencies during the first build.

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

The attestation identifies the repository, workflow, commit and tag used to
produce the downloaded file. It does not by itself show that the source is
safe. Notarization means Apple scanned it and the signer holds a Developer ID.
Read the source and `Package.resolved` for the dependencies. The release notes
carry the SHA-256 and the Team ID.
[SECURITY.md](../SECURITY.md#releases) describes how releases are built and what
a compromise would look like.

## Settings from the command line

The binary in the app bundle reads and changes the app's settings and keychain:

```sh
NOTARIE=/Applications/Notarie.app/Contents/MacOS/notarie
$NOTARIE --settings                          # all settings, with value and source
$NOTARIE --settings set recordingsKeepDays 90
$NOTARIE --settings set ownerEmail <address>
$NOTARIE --settings set openAIKey -          # "-" reads the value from stdin
$NOTARIE --settings unset recordingsKeepDays
```

`recordingsKeepDays` sets how many days Notarie keeps internal audio. A value
of `0` keeps it indefinitely.

An environment variable overrides a stored setting, which overrides a `.env`
file, which overrides the default. Variable names are in capitals
(`RECORDINGS_KEEP_DAYS` for `recordingsKeepDays`), and `.env.example` lists
them. `defaultModel`, `cloudTranscriptionEnabled`, `calendarSource` and
`onboardingCompleted` have no variable.

The app's own code contacts only OpenAI, at the fixed address
`https://api.openai.com`, for cloud transcription and Test Key. The model
libraries download their models from Hugging Face.

## Logs

If you are reporting a problem, run this command in Terminal to collect
Notarie's notices and errors:

```sh
/usr/bin/log show --predicate 'subsystem == "com.jwiderberg.notarie"'
```

In zsh, plain `log` is a shell builtin, so the command uses the full path.
Only notices and errors are kept.

## Development

```sh
swift build                       # compile check, no bundle
bash scripts/make-app.sh          # build and assemble .build/Notarie.app
swift run notarie --cleanup-test   # transcript-cleanup self-check, no models, no permissions
swift run notarie --self-test      # delivery backoff and pruning rules
bash scripts/test.sh              # swift-testing suite, no models, no permissions
for f in scripts/*.sh; do bash -n "$f"; done   # shell syntax check, one file at a time
```

Most of these command-line harnesses need no macOS permissions:
`--transcribe <audio>`, `--retranscribe <recording-folder>`,
`--diarize <audio>`, `--voice-check <audio> <audio> …`,
`--probe-language <recording-folder>`, `--import-file <path>`,
`--deliver <recording-folder> [--run]`, `--settings` and `--version`.
`<recording-folder>` is the recording's folder name under
`~/Library/Application Support/notarie/outbox/`, such as
`2026-12-04-1430-team-meeting`. `--list-memos` and `--import-memo <id>` are
exceptions and need Full Disk Access.

A release build, the one people download or install with `scripts/install.sh`,
accepts only `--version`, `--harnesses`, `--settings`, `--cleanup-test`,
`--self-test` and `--transcribe-file`; `--harnesses` prints whether the
others are compiled in. `--transcribe-file <audio-file>… [--model <id>]
[--language <code>|auto] [--json]` is no harness: it is how other programs
on the Mac use Notarie's speech-to-text ([guide](guide.md#transcribing-files-from-your-own-scripts)).
It only reads the files it is given, refuses the cloud model, never
downloads a model and writes nothing but its output; the contract is at the
top of `FileTranscription.swift`. `--model`, `--language` and `--json` are
accepted in a release build only beside it.
The other harnesses act with Notarie's permissions and show nothing in the
menu bar, so in an installed copy any program running as you could use them.
Build the bundle with `HARNESSES=1 bash scripts/make-app.sh` to get them in
`.build/Notarie.app`, and don't install that build. `swift run` and
`swift test` are debug builds and always have them.

`--mic-test <seconds> <out.caf>` and `--system-test <seconds> <out.caf>` need
the microphone and recording permissions, so run them from inside the built
app (`.build/Notarie.app/Contents/MacOS/notarie`). So do `--calendars`,
`--invitees`, `--call-snapshot` and the window harnesses `--settings-window`,
`--onboarding` and `--memo-window`. The system-audio test must be launched as
part of Notarie.app so macOS uses Notarie's audio permission. Run it with:
`open -W -n -g --stdout /tmp/tap.log --stderr /tmp/tap.log .build/Notarie.app --args --tap-test 30 /tmp/tap.caf`.
Test any change to the capture code with a real run while you switch the
default input or output device. `CLAUDE.md` holds the engineering rules.

### Comparing speech-to-text models

`scripts/stt-bench.py` runs several models over the same audio and reports
word and character error rates and speed. An engine is a command that prints
a transcript, listed in `scripts/stt-bench.engines.json`, so trying a new
model means adding one entry there. The script needs only Python 3.

```sh
bash scripts/stt-bench-setup.sh                            # builds and downloads the engines, about 8 GB in ~/Library/Caches/notarie-stt-bench
bash scripts/stt-bench-setup.sh tinyasr                    # one engine alone; tinyasr also needs cargo (Rust) and ffmpeg
python3 scripts/stt-bench.py engines                       # what is defined and what is missing
python3 scripts/stt-bench.py fleurs ar_eg 25 ~/stt/fleurs  # public clips with references (FLEURS), levelled with ffmpeg
python3 scripts/stt-bench.py run ~/stt/fleurs --out ~/stt/out --engines whisper-large-v3,cohere-2.0
```

A clips folder holds audio files; `<name>.txt` beside one is what was really
said and `<name>.lang` its language code. A clip without a reference is
compared with the baseline engine, which shows disagreement and not error.
Each engine's text is kept in the output folder and not run again, so a model
added later runs alone. Keep clips of real meetings and their reports outside
the repository. The Whisper engines run Notarie's own `--transcribe`, so they
include its language choice and its skipping of windows without speech.

Continuous integration (`.github/workflows/ci.yml`) builds the package, runs
`swift test`, `--cleanup-test` and `--self-test`, and checks the shell
scripts with syntax checks and dry runs. It downloads no models and needs no
permissions. CI runs on `macos-15` with that image's Xcode 26, which carries
Swift 6.2, the oldest toolchain the package supports. Swift 6.2 is stricter
about concurrency than later releases, so a build that passes locally can
still fail there; the workflow log shows the exact version.

`Package.resolved` is committed, so a build of a given commit uses exactly the
dependency versions it names. Update it on purpose with
`swift package update` and read the diff.

To release, bump `CFBundleShortVersionString` in `App/Info.plist`, commit,
tag that commit `v<version>` and push the tag. The release workflow
(`.github/workflows/release.yml`) builds on the same image as CI, signs with
the Developer ID certificate, notarizes and staples the app, zips it, writes
the SHA-256, attests the build's provenance and creates the GitHub release.
The five secrets it needs are loaded once with `scripts/release-secrets.sh`.
The build job, which holds the signing secrets, runs only for a `v*` tag, and
only the owner can create those. `gh workflow run release.yml --ref v<version>
-f publish=false` runs everything on an existing tag except the attestation
and the release, and uploads the zip as a workflow artifact.
