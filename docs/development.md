# Building and developing Notarie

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
[SECURITY.md](../SECURITY.md#releases) describes how releases are built and what
a compromise would look like.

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

A release build, the one people download or install with `scripts/install.sh`,
accepts only `--version`, `--settings`, `--cleanup-test` and `--self-test`.
The other harnesses act with Notarie's permissions and show nothing in the
menu bar, so in an installed copy any program running as you could use them.
Build the bundle with `HARNESSES=1 bash scripts/make-app.sh` to get them in
`.build/Notarie.app`, and don't install that build. `swift run` and
`swift test` are debug builds and always have them.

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

