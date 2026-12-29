//
// Notarie entry point.
//
// With no harness flag it launches as a menubar-only AppKit app
// (AppDelegate): captures system audio (Core Audio process tap or
// ScreenCaptureKit) and mic audio (AVAudioEngine) to outbox/<slug>/,
// transcribes, and writes the transcript to the transcripts folder.
// The flags below are developer harnesses; each one exits when done.
//
// Launch the app via the .app bundle from scripts/make-app.sh — running
// this binary directly (e.g., via `swift run`) bypasses the bundle's
// Info.plist so TCC has no CFBundleIdentifier to attach grants to.
//

import AppKit
import Foundation
import ImageIO
@preconcurrency import ScreenCaptureKit

// Before anything else: a release build runs no developer harness
// (HarnessGate.swift says why).
if let flag = HarnessGate.refusedFlag(in: CommandLine.arguments) {
    FileHandle.standardError.write(Data("notarie: \(flag) is only available in a developer build (HARNESSES=1 bash scripts/make-app.sh)\n".utf8))
    exit(64)
}
if CommandLine.arguments.contains("--harnesses") {
    print(HarnessGate.statusLine)
    exit(0)
}

if CommandLine.arguments.contains("--version") {
    print("notarie \(AppInfo.version)")
    exit(0)
}

// Settings harness (no TCC):
//   notarie --settings                      every setting, value + source
//   notarie --settings set <name> <value>   (<value> "-" reads stdin,
//                                                     which keeps a secret out of
//                                                     shell history)
//   notarie --settings unset <name>
// Run from inside the bundle to reach the app's own UserDefaults domain and
// the keychain; from `swift run` it sees the CLI's domain and .env only.
if let idx = CommandLine.arguments.firstIndex(of: "--settings") {
    let args = Array(CommandLine.arguments[(idx + 1)...])
    func fail(_ message: String, code: Int32 = 2) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(code)
    }
    func key(named name: String) -> SettingKey {
        guard let key = SettingKey(rawValue: name) else {
            fail("unknown setting '\(name)'. known: \(Settings.allKeys.map(\.name).joined(separator: ", "))")
        }
        return key
    }
    func refuseSecretOutsideBundle(_ key: SettingKey) {
        if key.isSecret && !AppInfo.isRunningInBundle {
            fail("refused: " + SettingsError.keychainUnavailable(name: key.name).description, code: 1)
        }
    }

    if let migrated = Config.migrateDotEnvIntoSettingsIfNeeded() {
        print("migrated .env into settings: \(migrated.isEmpty ? "(none)" : migrated.joined(separator: ", "))")
    }

    switch args.first {
    case nil:
        print("keychain: \(AppInfo.isRunningInBundle ? "on (app bundle)" : "off (not the app bundle)")")
        let width = Settings.allKeys.map(\.name.count).max() ?? 0
        for key in Settings.allKeys {
            let source = Config.resolve(key)?.source ?? .default
            let name = key.name.padding(toLength: width, withPad: " ", startingAt: 0)
            print("\(name) = \(Config.displayValue(for: key))   [source: \(source.rawValue)]")
        }
    case "set":
        guard args.count == 3 else { fail("usage: --settings set <name> <value|->") }
        let key = key(named: args[1])
        refuseSecretOutsideBundle(key)
        var raw = args[2]
        if raw == "-" {
            raw = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        }
        do {
            try Settings.shared.setValue(fromString: raw, for: key)
        } catch {
            fail("\(error)", code: 1)
        }
        print("\(key.name) = \(key.isSecret ? "••• (set)" : Config.displayValue(for: key))   [source: \((Config.resolve(key)?.source ?? .default).rawValue)]")
    case "unset":
        guard args.count == 2 else { fail("usage: --settings unset <name>") }
        let key = key(named: args[1])
        refuseSecretOutsideBundle(key)
        do {
            try Settings.shared.reset(key)
        } catch {
            fail("\(error)", code: 1)
        }
        print("\(key.name) = \(Config.displayValue(for: key))   [source: \((Config.resolve(key)?.source ?? .default).rawValue)]")
    default:
        fail("usage: --settings [set <name> <value|-> | unset <name>]")
    }
    exit(0)
}

// Speech to text for other programs on this Mac; also in release builds
// (FileTranscription.swift has the contract).
if CommandLine.arguments.contains(FileTranscription.flag) {
    let parsed = FileTranscription.parse(Array(CommandLine.arguments.dropFirst()), storedModel: Config.get(Setting.defaultModel)) {
        var lines: [String] = []
        while let line = readLine() { lines.append(line) }
        return lines
    }
    switch parsed {
    case .failure(let error):
        FileHandle.standardError.write(Data("notarie: \(error.message)\n".utf8))
        exit(FileTranscription.Status.usage.rawValue)
    case .success(let request):
        Task {
            let status = await FileTranscription.run(request)
            exit(status.rawValue)
        }
        dispatchMain()
    }
}

// Dev smoke harness: transcribe an audio file from the shell, no menubar
// UI and no TCC (transcription needs neither). Useful for exercising an
// STT engine end-to-end, especially the cloud path.
//   notarie --transcribe <audio-file> [--model <id>]
if let idx = CommandLine.arguments.firstIndex(of: "--transcribe") {
    let args = CommandLine.arguments
    func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(2)
    }
    guard idx + 1 < args.count else {
        fail("usage: --transcribe <audio-file> [--model <id>]")
    }
    let path = args[idx + 1]
    var model = TranscriptionModel.default
    if let m = args.firstIndex(of: "--model"), m + 1 < args.count {
        guard let parsed = TranscriptionModel(rawValue: args[m + 1]) else {
            fail("unknown model '\(args[m + 1])'. known: \(TranscriptionModel.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        model = parsed
    }
    Transcriber.shared.trace = { print($0) }
    Task {
        do {
            let results = try await Transcriber.shared.transcribe(audioPath: path, model: model)
            for (ri, result) in results.enumerated() {
                print("# result \(ri): language=\(result.language) segments=\(result.segments.count)")
                for seg in result.segments {
                    let spk = seg.speaker.map { "\($0): " } ?? ""
                    print(String(format: "[%7.2f → %7.2f] %@%@", seg.start, seg.end, spk, seg.text))
                }
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("transcribe failed: \(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

// Batch re-transcribe a stored recording headlessly (no TCC needed):
//   notarie --retranscribe <slug> [--model <id>]
// Mirrors AppDelegate.startTranscription's core: transcribe both streams,
// build, and rewrite transcript.md + meta. Useful for re-processing
// recordings after a transcription fix. A cloud --model sends the audio to
// OpenAI: the flag is the consent.
if let idx = CommandLine.arguments.firstIndex(of: "--retranscribe") {
    let args = CommandLine.arguments
    guard idx + 1 < args.count else {
        FileHandle.standardError.write(Data("usage: --retranscribe <slug> [--model <id>]\n".utf8))
        exit(2)
    }
    let slug = args[idx + 1]
    var model = TranscriptionModel.default
    if let m = args.firstIndex(of: "--model") {
        // A typo (or a missing value) must not silently run a different
        // model than asked for.
        guard m + 1 < args.count, let parsed = TranscriptionModel(rawValue: args[m + 1]) else {
            let given = m + 1 < args.count ? args[m + 1] : "(none)"
            FileHandle.standardError.write(Data("unknown model \(given); known: \(TranscriptionModel.allCases.map(\.rawValue))\n".utf8))
            exit(2)
        }
        model = parsed
    }
    let slot = Outbox.slot(forDir: Outbox.rootURL.appendingPathComponent(slug, isDirectory: true))
    Transcriber.shared.trace = { print($0) }
    Task {
        do {
            // Same transcribe → build → persist core as the menubar flow
            // (TranscriptionJob), minus delivery/compress — a CLI
            // re-transcribe deliberately writes outbox files only.
            let output = try await TranscriptionJob.run(slot: slot, model: model)
            print("re-transcribed \(slug): \(output.segments.count) segments, languages \(output.languages.map(\.code))")
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("retranscribe failed: \(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

// Dev harness: capture system audio for N seconds, killing the stream the
// way the OS would at the midpoint (no request flag), so the watchdog has
// to notice and re-create it. Play something (afplay) meanwhile to have
// signal on both sides of the restart. Needs the configured engine's TCC
// grant (Screen Recording for sck, System Audio Recording for taps) → run
// the binary from inside the built .app bundle:
//   .build/Notarie.app/Contents/MacOS/notarie --system-test <seconds> <output.caf>
if let idx = CommandLine.arguments.firstIndex(of: "--system-test") {
    let args = CommandLine.arguments
    guard idx + 2 < args.count, let seconds = Int(args[idx + 1]) else {
        FileHandle.standardError.write(Data("usage: --system-test <seconds> <output.caf>\n".utf8))
        exit(2)
    }
    let url = URL(fileURLWithPath: args[idx + 2])
    Task { @MainActor in
        // The configured engine (SYSTEM_AUDIO_ENGINE=sck|taps).
        let cap = SystemAudioEngines.make(outputURL: url)
        do {
            try await cap.start()
        } catch {
            print("system audio start failed: \(error)")
            exit(1)
        }
        let t0 = Date()
        var lastPrinted = -1
        var killed = false
        while Date().timeIntervalSince(t0) < Double(seconds) {
            cap.checkHealth()
            let elapsed = Int(Date().timeIntervalSince(t0))
            if !killed, elapsed >= seconds / 2 {
                killed = true
                print("--- simulating stream death")
                await cap.simulateStreamDeath()
            }
            if elapsed != lastPrinted {
                lastPrinted = elapsed
                let ago = cap.lastBufferAt.map { Date().timeIntervalSince($0) } ?? -1
                print(String(format: "%3ds peak=%.3f buffers=%llu restarts=%d stalled=%@ lastBuffer=%.2fs ago padded=%.2f",
                             elapsed, cap.snapshotPeak(), cap.buffersDelivered, cap.restartCount,
                             cap.stalledSince == nil ? "no" : "yes", ago, cap.paddedSecondsTotal))
                fflush(stdout)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        await cap.stop()
        print("done: restarts=\(cap.restartCount) padded=\(cap.paddedSecondsTotal) file=\(url.path)")
        exit(0)
    }
    dispatchMain()
}

// Dev harness for the Core Audio process-tap engine, whatever
// SYSTEM_AUDIO_ENGINE says: capture N seconds, kill the tap's IO at the
// midpoint (the watchdog must rebuild it), print health once a second and
// permissionSuspect at the end, plus the live tap / aggregate-device counts
// before and after (a leak shows as a non-zero "after"). Switch the default
// output mid-run to exercise the device-change rebuild. Needs the System
// Audio Recording grant, which TCC charges to the RESPONSIBLE process: run
// straight from a terminal, the prompt and grant go to the terminal app.
// Launch through LaunchServices so they go to Notarie:
//   open -W -n -g --stdout /tmp/tap.log --stderr /tmp/tap.log .build/Notarie.app --args --tap-test <seconds> <output.caf>
if let idx = CommandLine.arguments.firstIndex(of: "--tap-test") {
    let args = CommandLine.arguments
    guard idx + 2 < args.count, let seconds = Int(args[idx + 1]) else {
        FileHandle.standardError.write(Data("usage: --tap-test <seconds> <output.caf>\n".utf8))
        exit(2)
    }
    let url = URL(fileURLWithPath: args[idx + 2])
    Task { @MainActor in
        let before = SystemAudioTapCapture.liveObjectCounts()
        print("before: taps=\(before.taps) aggregates=\(before.aggregates)")
        let cap = SystemAudioTapCapture(outputURL: url)
        // Printed with the time so a TAP_TEST_FAIL_RESTARTS=1 run can show
        // it fires exactly once (and nothing restarts after it).
        let tapT0 = Date()
        cap.onUnexpectedStop = {
            print(String(format: "--- onUnexpectedStop fired at %.1fs", Date().timeIntervalSince(tapT0)))
            fflush(stdout)
        }
        do {
            try await cap.start()
        } catch {
            print("tap start failed: \(error)")
            exit(1)
        }
        let running = SystemAudioTapCapture.liveObjectCounts()
        print("running: taps=\(running.taps) aggregates=\(running.aggregates)")
        let t0 = Date()
        var lastPrinted = -1
        var killed = false
        while Date().timeIntervalSince(t0) < Double(seconds) {
            cap.checkHealth()
            let elapsed = Int(Date().timeIntervalSince(t0))
            if !killed, elapsed >= seconds / 2 {
                killed = true
                print("--- simulating tap death")
                await cap.simulateStreamDeath()
            }
            if elapsed != lastPrinted {
                lastPrinted = elapsed
                let ago = cap.lastBufferAt.map { Date().timeIntervalSince($0) } ?? -1
                let live = SystemAudioTapCapture.liveObjectCounts()
                print(String(format: "%3ds peak=%.3f buffers=%llu restarts=%d stalled=%@ lastBuffer=%.2fs ago padded=%.2f dropped=%llu suspect=%@ taps=%d aggregates=%d",
                             elapsed, cap.snapshotPeak(), cap.buffersDelivered, cap.restartCount,
                             cap.stalledSince == nil ? "no" : "yes", ago, cap.paddedSecondsTotal,
                             cap.buffersDropped, cap.permissionSuspect ? "yes" : "no", live.taps, live.aggregates))
                fflush(stdout)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        await cap.stop()
        // The HAL client's object lists update asynchronously after a
        // destroy; give them a moment before counting.
        try? await Task.sleep(for: .seconds(1))
        let after = SystemAudioTapCapture.liveObjectCounts()
        print("after: taps=\(after.taps) aggregates=\(after.aggregates)")
        print("done: restarts=\(cap.restartCount) padded=\(cap.paddedSecondsTotal) dropped=\(cap.buffersDropped) hasSignal=\(cap.hasSignal) permissionSuspect=\(cap.permissionSuspect) file=\(url.path)")
        exit(0)
    }
    dispatchMain()
}

// Dev harness: record the mic for N seconds to a file, printing health
// once a second, so the route-change restart can be exercised by switching
// the default output device mid-run (which stops AVAudioEngine). Needs mic
// TCC → run the binary from inside the built .app bundle:
//   .build/Notarie.app/Contents/MacOS/notarie --mic-test <seconds> <output.caf>
if let idx = CommandLine.arguments.firstIndex(of: "--mic-test") {
    let args = CommandLine.arguments
    guard idx + 2 < args.count, let seconds = Int(args[idx + 1]) else {
        FileHandle.standardError.write(Data("usage: --mic-test <seconds> <output.caf>\n".utf8))
        exit(2)
    }
    let url = URL(fileURLWithPath: args[idx + 2])
    Task { @MainActor in
        let mic = MicCapture(outputURL: url)
        do {
            try await mic.start()
        } catch {
            print("mic start failed: \(error)")
            exit(1)
        }
        let t0 = Date()
        var lastPrinted = -1
        while Date().timeIntervalSince(t0) < Double(seconds) {
            mic.checkHealth()
            let elapsed = Int(Date().timeIntervalSince(t0))
            if elapsed != lastPrinted {
                lastPrinted = elapsed
                let ago = mic.lastBufferAt.map { Date().timeIntervalSince($0) } ?? -1
                print(String(format: "%3ds peak=%.3f restarts=%d stalled=%@ lastBuffer=%.2fs ago output=%@",
                             elapsed, mic.snapshotPeak(), mic.restartCount,
                             mic.stalledSince == nil ? "no" : "yes", ago,
                             AudioRoute.defaultOutputIsBuiltInSpeakers() ? "speakers" : "other"))
                fflush(stdout)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        mic.stop()
        // Read after stop(), as capture_health does.
        print("done: restarts=\(mic.restartCount) captured=\(String(format: "%.1f", mic.secondsCaptured))s padded=\(mic.paddedSecondsTotal) file=\(url.path)")
        exit(0)
    }
    dispatchMain()
}

// Language-detection probe over a stored recording, per stream, without
// transcribing: prints the per-window detections, the per-stream votes and the
// combined decision under the current LanguagePolicy. For calibrating
// STT_LANGUAGE_MARGIN against recordings that were pinned wrongly.
//   notarie --probe-language <slug> [--model <id>]
if let idx = CommandLine.arguments.firstIndex(of: "--probe-language") {
    let args = CommandLine.arguments
    guard idx + 1 < args.count else {
        FileHandle.standardError.write(Data("usage: --probe-language <slug> [--model <id>]\n".utf8))
        exit(2)
    }
    let slug = args[idx + 1]
    var model = TranscriptionModel.default
    if let m = args.firstIndex(of: "--model"), m + 1 < args.count, let parsed = TranscriptionModel(rawValue: args[m + 1]) {
        model = parsed
    }
    let slot = Outbox.slot(forDir: Outbox.rootURL.appendingPathComponent(slug, isDirectory: true))
    Transcriber.shared.trace = { print($0) }
    Task {
        do {
            let meta = try Outbox.readMeta(from: slot.metaURL)
            let policy = LanguagePolicy.current(attendees: meta.attendees)
            print("# \(slug): \(meta.title) — candidates \(policy.candidates) margin \(policy.margin)")
            let streams = meta.isSingleStream ? [slot.systemAudioReadURL] : [slot.micAudioReadURL, slot.systemAudioReadURL]
            for url in streams where FileManager.default.fileExists(atPath: url.path) {
                print("## \(url.lastPathComponent)")
                let (_, scores) = try await Transcriber.shared.detectLanguageScores(audioPath: url.path, candidates: policy.candidates, model: model)
                let line = scores.sorted { $0.key < $1.key }.map { "\($0.key)=\(String(format: "%.3f", $0.value))" }.joined(separator: " ")
                print("stream votes: \(line) → \(policy.winner(scores) ?? "?")")
            }
            let combined = try await Transcriber.shared.resolveLanguage(forStreams: streams, model: model, policy: policy)
            print("decision: \(combined ?? "?")")
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("probe failed: \(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

// Voice Memos harnesses (no TCC needed — the library is a plain folder):
//   notarie --list-memos [N]
//   notarie --import-memo <unique-id> [--title "<title>"] [--model <id>]
// --import-memo mirrors the menubar import minus delivery: slot + audio +
// meta, then a local STT pass (or Apple's transcript, when
// VOICE_MEMO_TRANSCRIPT=apple and the memo has one). Prints the slug.
if let idx = CommandLine.arguments.firstIndex(of: "--list-memos") {
    let args = CommandLine.arguments
    let limit = idx + 1 < args.count ? Int(args[idx + 1]) ?? 20 : 20
    do {
        let f = ISO8601DateFormatter()
        for memo in try VoiceMemoLibrary.list(limit: limit) {
            let mins = Int(memo.duration / 60), secs = Int(memo.duration) % 60
            print("\(memo.id)  \(f.string(from: memo.recordedAt))  \(String(format: "%3d:%02d", mins, secs))  \(memo.isDownloaded ? "local " : "cloud ")  \(memo.fileURL.pathExtension)  \(memo.displayTitle)")
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("list-memos failed: \(error)\n".utf8))
        exit(1)
    }
}

if let idx = CommandLine.arguments.firstIndex(of: "--import-memo") {
    let args = CommandLine.arguments
    guard idx + 1 < args.count else {
        FileHandle.standardError.write(Data("usage: --import-memo <unique-id> [--title \"<title>\"] [--model <id>]\n".utf8))
        exit(2)
    }
    let id = args[idx + 1]
    var title = ""
    if let t = args.firstIndex(of: "--title"), t + 1 < args.count { title = args[t + 1] }
    var model = TranscriptionModel.default
    if let m = args.firstIndex(of: "--model"), m + 1 < args.count, let parsed = TranscriptionModel(rawValue: args[m + 1]) {
        model = parsed
    }
    Task {
        do {
            guard let memo = try VoiceMemoLibrary.memo(withID: id) else {
                FileHandle.standardError.write(Data("no voice memo with id \(id) (see --list-memos)\n".utf8))
                exit(1)
            }
            let result = try await VoiceMemoImporter.prepare(memo: memo, title: title)
            if result.usedAppleTranscript {
                print("imported \(result.slot.slug) using Apple's transcript")
            } else {
                print("imported \(result.slot.slug); no Apple transcript — transcribing with \(model.rawValue)…")
                let output = try await TranscriptionJob.run(slot: result.slot, model: model)
                print("transcribed: \(output.segments.count) segments, languages \(output.languages.map(\.code))")
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("import-memo failed: \(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

// File import harness (no TCC needed):
//   notarie --import-file <path> [--title "<title>"] [--model <id>]
// Mirrors "Transcribe Audio File…" minus delivery: slot + m4a + meta, then
// the STT pass (with diarization). Prints the slug and the speakers found.
if let idx = CommandLine.arguments.firstIndex(of: "--import-file") {
    let args = CommandLine.arguments
    guard idx + 1 < args.count else {
        FileHandle.standardError.write(Data("usage: --import-file <path> [--title \"<title>\"] [--model <id>]\n".utf8))
        exit(2)
    }
    let fileURL = URL(fileURLWithPath: args[idx + 1])
    var title = ""
    if let t = args.firstIndex(of: "--title"), t + 1 < args.count { title = args[t + 1] }
    var model = TranscriptionModel.default
    if let m = args.firstIndex(of: "--model"), m + 1 < args.count, let parsed = TranscriptionModel(rawValue: args[m + 1]) {
        model = parsed
    }
    Transcriber.shared.trace = { print($0) }
    Task {
        do {
            let result = try await AudioFileImporter.prepare(
                fileURL: fileURL, title: title, startedAt: AudioFileImporter.defaultStartedAt(for: fileURL)
            )
            print("imported \(result.slot.slug); transcribing with \(model.rawValue)…")
            let output = try await TranscriptionJob.run(slot: result.slot, model: model)
            let speakers = Set(output.segments.map(\.speaker)).sorted()
            print("transcribed: \(output.segments.count) segments, languages \(output.languages.map(\.code)), speakers \(speakers)")
            print("transcript: \(result.slot.transcriptURL.path)")
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("import-file failed: \(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

// Delivery harness (no TCC needed):
//   notarie --deliver <slug> [--run]
// Without --run, prints the plan: the active sinks, which apply to this
// recording, which are pending and due, and the folder sink's target path.
// With --run, makes one attempt per pending sink (ignoring the backoff
// wait, like the menu's Retry Delivery) and prints each outcome.
if let idx = CommandLine.arguments.firstIndex(of: "--deliver") {
    let args = CommandLine.arguments
    guard idx + 1 < args.count, !args[idx + 1].hasPrefix("--") else {
        FileHandle.standardError.write(Data("usage: --deliver <slug> [--run]\n".utf8))
        exit(2)
    }
    let slug = args[idx + 1]
    let run = args.contains("--run")
    let slot = Outbox.slot(forDir: Outbox.rootURL.appendingPathComponent(slug, isDirectory: true))
    let meta: RecordingMeta
    do {
        meta = try Outbox.readMeta(from: slot.metaURL)
    } catch {
        FileHandle.standardError.write(Data("deliver: can't read meta for \(slug): \(error)\n".utf8))
        exit(1)
    }
    let sinks = SinkDispatcher.activeSinks()
    print("recording: \(slug) — \"\(meta.title)\"")
    print("ready: \(SinkDispatcher.isReady(slot)) (a current transcript.md)")
    print("folder: \(Config.transcriptsFolderURL()?.path ?? "(off)")")
    if sinks.isEmpty { print("no active sinks") }
    for sink in sinks {
        var line = "  \(sink.id) (\(sink.displayName)): "
        if !sink.applies(to: meta) {
            line += "not applicable"
        } else if sink.isDelivered(meta) {
            let location = sink.location(meta)
            line += "delivered\(location.map { " → \($0)" } ?? "")"
        } else {
            let attempt = sink.attempt(meta)
            line += "pending, \(SinkDispatcher.isDue(sink, meta: meta) ? "due" : "not due") (attempts \(attempt.attempt_count))"
            if let folderSink = sink as? MarkdownFolderSink {
                line += " → \(folderSink.plannedDestination(slot: slot, meta: meta).path)"
            }
        }
        print(line)
    }
    guard run else { exit(0) }
    Task {
        let outcomes = await SinkDispatcher.deliverPending(slot: slot, ignoringSchedule: true)
        if outcomes.isEmpty { print("nothing pending") }
        for outcome in outcomes {
            switch outcome.result {
            case .success(let delivery):
                print("  \(outcome.sinkID): delivered\(delivery.location.map { " → \($0)" } ?? "")")
            case .failure(let error):
                print("  \(outcome.sinkID): FAILED: \(error)")
            }
        }
        exit(outcomes.allSatisfy(\.succeeded) ? 0 : 1)
    }
    dispatchMain()
}

// Settings / setup window harness: the windows alone, without AppDelegate —
// so no instance lock (it runs next to the real menubar app), no recording,
// no calendar poll. Quits when the window closes.
//   notarie --settings-window [general|transcription|speakers|calendar|cloud|permissions]
//                    [--test-key] [--grant-calendar] [--snapshot <dir>]
//   notarie --onboarding [1-4] [--snapshot <dir>]
// --test-key presses Test Key and prints only the HTTP status; --grant-calendar
// presses Grant Calendar Access (the macOS prompt is the user's to answer).
// --snapshot renders every tab / step to <dir>/t3-*.png and quits: a layout
// check that needs no Screen Recording grant. Prints "window <number>" for
// `screencapture -l`. Run from inside the bundle for the keychain and TCC.
if CommandLine.arguments.contains("--settings-window") || CommandLine.arguments.contains("--onboarding") {
    let args = CommandLine.arguments
    func value(after flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count, !args[i + 1].hasPrefix("--") else { return nil }
        return args[i + 1]
    }
    func say(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
    func render(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview ?? window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        say("snapshot \(url.path)")
    }

    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let snapshotDir = value(after: "--snapshot").map { URL(fileURLWithPath: $0, isDirectory: true) }
    var retained: [NSWindowController] = []

    let onboardingOnly = args.contains("--onboarding") && !args.contains("--settings-window")
    if onboardingOnly {
        let controller = OnboardingWindowController { exit(0) }
        retained.append(controller)
        controller.show(step: (Int(value(after: "--onboarding") ?? "1") ?? 1) - 1)
        controller.showWindow(nil)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard let window = controller.window else { return }
            say("window \(window.windowNumber)")
            if let snapshotDir {
                for step in 0..<OnboardingWindowController.stepCount {
                    controller.show(step: step)
                    render(window, to: snapshotDir.appendingPathComponent("t3-onboarding-\(step + 1).png"))
                }
                exit(0)
            }
        }
    } else {
        let controller = SettingsWindowController(
            onRunSetup: {
                let setup = OnboardingWindowController {}
                retained.append(setup)
                setup.showWindow(nil)
            },
            updater: Updater(),
            onClose: { exit(0) }
        )
        retained.append(controller)
        // --tall: a window high enough to show the groups a page scrolls to.
        if args.contains("--tall"), let window = controller.window {
            window.setContentSize(NSSize(width: window.frame.width, height: 1_000))
        }
        let tab = value(after: "--settings-window").flatMap(SettingsWindowController.Tab.init(rawValue:)) ?? .general
        controller.select(tab)
        controller.showWindow(nil)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard let window = controller.window else { return }
            say("window \(window.windowNumber)")
            if let snapshotDir {
                for tab in SettingsWindowController.Tab.allCases {
                    controller.select(tab)
                    render(window, to: snapshotDir.appendingPathComponent("t3-settings-\(tab.rawValue).png"))
                }
                exit(0)
            }
            if args.contains("--test-key") {
                controller.select(.cloud)
                controller.testKeyClicked()
                while controller.lastKeyTestStatus == nil { try? await Task.sleep(for: .milliseconds(100)) }
                say("test-key: HTTP \(controller.lastKeyTestStatus.flatMap { $0 }.map(String.init) ?? "no response")")
            }
            if args.contains("--grant-calendar") {
                controller.select(.calendar)
                controller.grantCalendarAccess()
                say("grant-calendar: requested (status before: \(EventKitCalendar.describe(EventKitCalendar.authorizationStatus)))")
            }
        }
    }
    NSApp.activate(ignoringOtherApps: true)
    app.run()
    exit(0)
}

// Voice Memos picker harness:
//   notarie --memo-window
// Opens the Import Voice Memos picker on its own (no lock, no outbox) so
// the live-refresh behaviour can be watched beside a running app: prints
// "window <number>", then "picked <n>" or "closed" and exits. Reads the
// library, so it needs Full Disk Access (inherited from the terminal).
if CommandLine.arguments.contains("--memo-window") {
    func say(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    var retained: [NSWindowController] = []
    let controller = VoiceMemoImportWindowController(
        onImport: { picked in say("picked \(picked.count)"); exit(0) },
        onClose: { say("closed"); exit(0) }
    )
    retained.append(controller)
    controller.showWindow(nil)
    controller.window?.makeKeyAndOrderFront(nil)
    Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(800))
        if let window = controller.window { say("window \(window.windowNumber)") }
    }
    NSApp.activate(ignoringOtherApps: true)
    app.run()
    exit(0)
}

// Transcript text-cleanup harness (no models needed):
//   notarie --cleanup-test
// Runs the hallucination filter and text normaliser over a fixed set of
// lines Whisper has produced on silence or shouting, and over lines that
// must survive, and exits non-zero if any lands on the wrong side.
if CommandLine.arguments.contains("--cleanup-test") {
    // The lines live in TranscriptBuilderFixtures, shared with the
    // swift-testing suite.
    let mustDrop = TranscriptBuilderFixtures.mustDrop
    let mustKeep = TranscriptBuilderFixtures.mustKeep
    let cleaned = TranscriptBuilderFixtures.cleaned
    var failed = false
    for line in mustDrop where !TranscriptBuilder.isKnownHallucination(line) {
        print("KEPT  (should drop): \(line)"); failed = true
    }
    for line in mustKeep where TranscriptBuilder.isKnownHallucination(line) {
        print("DROPPED (should keep): \(line)"); failed = true
    }
    for item in cleaned {
        let got = TranscriptBuilder.cleanText(item.input, language: item.language)
        if got != item.expected { print("CLEAN mismatch: \(item.input) → \(got) (expected \(item.expected))"); failed = true }
    }
    print(failed ? "cleanup-test FAILED" : "cleanup-test OK (\(mustDrop.count) dropped, \(mustKeep.count) kept, \(cleaned.count) cleaned)")
    exit(failed ? 1 : 0)
}

// The calendars macOS Calendar has (Calendar grant: bundle, `open -n`):
//   notarie --calendars [days]
// Account, name and event counts over the days before and after now; no
// event titles or guests.
if let idx = CommandLine.arguments.firstIndex(of: "--calendars") {
    let days = (idx + 1 < CommandLine.arguments.count ? Double(CommandLine.arguments[idx + 1]) : nil) ?? 30
    print("calendar access: \(EventKitCalendar.describe(EventKitCalendar.authorizationStatus))")
    for line in EventKitCalendar.overview(from: Date().addingTimeInterval(-days * 86_400), to: Date().addingTimeInterval(days * 86_400)) {
        print(line)
    }
    let span = days * 86_400, owner = Config.ownerEmail()
    func read() -> (events: [UpcomingEvent], copies: Int) {
        EventKitCalendar.chosenMeetings(from: Date().addingTimeInterval(-span), to: Date().addingTimeInterval(span))
    }
    let found = read()
    let ids = found.events.compactMap(\.calendar_event_id)
    let guests = found.events.compactMap(\.attendees)
    print("chosen: \(found.events.count) meetings (\(found.events.filter { $0.start > Date() }.count) ahead), \(found.copies) copies left out, \(found.events.filter { $0.conferencing != nil }.count) with a link")
    print("with guests: \(guests.count), you among them: \(guests.filter { g in g.contains { $0.email == owner } }.count), 1:1 with a name: \(guests.filter { TranscriptBuilder.soleOtherAttendeeName($0) != nil }.count)")
    print("ids: \(Set(ids).count) different of \(ids.count), the same on a second read: \(read().events.compactMap(\.calendar_event_id) == ids)")
    exit(0)
}

// Calendar invitees for the newest recordings (Calendar grant: run from the
// bundle with `open -n`, and turn suggestInvitees on):
//   notarie --invitees [count]
// Prints how many events and names each recording gets, never the names.
if let idx = CommandLine.arguments.firstIndex(of: "--invitees") {
    let count = (idx + 1 < CommandLine.arguments.count ? Int(CommandLine.arguments[idx + 1]) : nil) ?? 10
    print("calendar access: \(EventKitCalendar.describe(EventKitCalendar.authorizationStatus)), setting: \(Config.suggestInvitees() ? "on" : "off")")
    for slot in Outbox.listSlots(limit: count) {
        guard let meta = try? Outbox.readMeta(from: slot.metaURL) else { continue }
        let end = meta.ended_at ?? meta.started_at
        let during = EventKitCalendar.invites(from: meta.started_at, to: end)
        let matched = AppDelegate.invites(for: meta)
        let names = SpeakerSuggestions.names(meta: meta, invites: matched, call: nil, people: [], owner: Config.ownerEmail())
        print("\(slot.slug.prefix(15)): \(during.count) event(s) then, \(matched.count) matched with \(matched.reduce(0) { $0 + $1.attendees.count }) guest(s), \(names.count) name(s)")
    }
    exit(0)
}

// Voices harnesses (no TCC, no Keychain; nothing is stored):
//   notarie --voice-check <audio file> <audio file> …
// The voices the diarizer finds in each file and how alike they are across
// files, then what the app would ask.
//   notarie --voice-windows [--snapshot <dir>]
// The Voices and Recordings windows on invented data.
if let idx = CommandLine.arguments.firstIndex(of: "--voice-check") {
    let paths = Array(CommandLine.arguments[(idx + 1)...])
    guard paths.count >= 2 else {
        FileHandle.standardError.write(Data("usage: --voice-check <audio file> <audio file> …\n".utf8))
        exit(2)
    }
    Task {
        do {
            var data = VoiceData()
            var names: [UUID: String] = [:]
            for (i, path) in paths.enumerated() {
                let found = try await Diarizer.shared.diarize(audioPath: path)
                for voice in found.voices {
                    print("file \(i + 1) voice \(voice.speaker): \(Int(voice.seconds))s, \(voice.embedding.count) dims\(voice.seconds < VoiceData.minSeconds ? " (too short to compare)" : "")")
                    guard voice.seconds >= VoiceData.minSeconds else { continue }
                    let sample = VoiceSample(
                        slug: "\(i)", generation: UUID(), key: SpeakerKey.system(voice.speaker), title: "", startedAt: Date(),
                        model: Diarizer.voiceModel, seconds: voice.seconds, embedding: voice.embedding, onMic: false,
                        clipStart: voice.clipStart, clipEnd: voice.clipEnd)
                    names[sample.id] = "\(i + 1)\(voice.speaker)"
                    data.samples.append(sample)
                }
            }
            for (i, a) in data.samples.enumerated() {
                for b in data.samples[(i + 1)...] where a.slug != b.slug {
                    print("\(names[a.id] ?? "")–\(names[b.id] ?? ""): " + (VoiceData.similarity(a, b).map { String(format: "%.2f", $0) } ?? "-"))
                }
            }
            let asked = data.questions()
            print("would ask: " + (asked.isEmpty ? "nothing" : asked.map { "\(names[$0.a.id] ?? "")=\(names[$0.b.id] ?? "")?" }.joined(separator: " ")))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("voice check failed: \(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

if CommandLine.arguments.contains("--voice-windows") {
    let args = CommandLine.arguments
    let snapshotDir = args.firstIndex(of: "--snapshot").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1], isDirectory: true) : nil }
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("voice-windows-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let secret = Data((0..<32).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
    let store = VoiceStore(url: dir.appendingPathComponent("voices.enc"), key: VoiceKey(get: { secret }, set: { _ in }, delete: {}))
    try store.update { data in
        func sample(_ title: String, _ x: Float, _ seconds: Double, _ suggested: String? = nil) -> VoiceSample {
            let length = (1 + x * x).squareRoot()
            return VoiceSample(slug: "demo-\(title)", generation: UUID(), key: "system:A", title: title,
                               startedAt: Date(), model: "demo", seconds: seconds, embedding: [1 / length, x / length], onMic: false,
                               clipStart: 0, clipEnd: 5, suggestedName: suggested)
        }
        let anna = sample("Weekly planning", -2, 600), again = sample("Budget review", -2.1, 300)
        data.samples = [anna, again, sample("Product sync", 0.1, 900, "Robert Andersson"),
                        sample("Design review", 0.3, 45), sample("Standup", 0.2, 130)]
        data.assign(anna.id, name: "Anna Berg")
        data.assign(again.id, name: "Anna Berg")
    }
    let voices = VoicesWindowController(store: store, canPlay: { false }, apply: { body in
        do { try store.update(body); return true } catch { return false }
    }, onClose: {})
    let meta = RecordingMeta(title: "Product sync", started_at: Date(), device: "demo", client_version: "0")
    let results = SlotResults(mic: [], system: [STTResult(segments: [
        STTSegment(start: 0, end: 400, text: "", speaker: "A"), STTSegment(start: 400, end: 430, text: "", speaker: "B"),
    ], language: "en")], roomOnMic: false, names: ["system:A": "Anna Berg"])
    let voiceList = results.voices(meta)
    let hour: Double = 3600
    func recording(_ slug: String, _ title: String, hoursAgo: Double, minutes: Double, _ state: RecordingItem.State, _ status: String) -> RecordingItem {
        var item = RecordingItem(slug: slug, title: title, startedAt: Date().addingTimeInterval(-hoursAgo * hour),
                                 seconds: minutes * 60, state: state, status: status, model: "Large v3")
        item.hasTranscript = state != .recorded && state != .transcribing
        item.hasAudio = true
        item.canName = item.hasTranscript
        item.canSaveAgain = state == .failed || state == .waiting
        return item
    }
    let recordings = RecordingsWindowController(actions: RecordingsActions(
        list: { [
            recording("a", "Product sync", hoursAgo: 1, minutes: 32, .saved, "saved"),
            recording("b", "Interview, senior designer", hoursAgo: 3, minutes: 61, .transcribing, "transcribing"),
            recording("c", "Customer call", hoursAgo: 26, minutes: 48, .saved, "saved"),
            recording("d", "Weekly planning", hoursAgo: 24 * 12, minutes: 25, .saved, "saved"),
            recording("e", "Budget review with a rather long title that will not fit in the list", hoursAgo: 24 * 20, minutes: 40, .failed, "couldn't be saved to Notes"),
        ] },
        speakers: { _ in RecordingSpeakers(generation: results.generation, voices: voiceList,
                                           suggestions: ["Anna Berg", "Robert Andersson", "Sam Lee", "Christina Lindqvist", "Mohammed Al Farsi"], events: ["Product sync"]) },
        models: { _ in (TranscriptionModel.allCases.filter { $0.engine == .whisperKit }, .largeV3) },
        openTranscript: { print("open \($0)") },
        showInFinder: { print("finder \($0 ?? "all")") },
        transcribeAgain: { slug, model, language in print("transcribe \(slug) \(model.rawValue) \(language)") },
        saveAgain: { print("save again \($0)") },
        saveNames: { slug, changes, _ in print("save \(slug) \(changes)"); return true },
        canPlay: { false }), onClose: {})
    let speakers = recordings
    voices.showWindow(nil)
    speakers.showWindow(nil)
    Task { @MainActor in
        guard let snapshotDir else { return }
        try? FileManager.default.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
        try? await Task.sleep(for: .milliseconds(500))
        for (name, window) in [("voices", voices.window), ("recordings", speakers.window)] {
            guard let view = window?.contentView?.superview else { continue }
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: snapshotDir.appendingPathComponent("\(name).png"))
        }
        try? FileManager.default.removeItem(at: dir)
        exit(0)
    }
    app.run()
    exit(0)
}

// Made-up line check (no TCC needed, nothing stored):
//   notarie --hallucination-check <audio file> [--language <code>]
// Transcribes the file like the app (the languages in Settings, or the
// pin), diarizes it for where people speak, and prints one row per line:
// the share of the line the diarizer heard speech in, Whisper's mean
// log-probability, compression ratio and no-speech probability, words per
// second of speech, and whether today's filters already drop it.
if let idx = CommandLine.arguments.firstIndex(of: "--hallucination-check") {
    let args = CommandLine.arguments
    guard idx + 1 < args.count else {
        FileHandle.standardError.write(Data("usage: --hallucination-check <audio file> [--language <code>]\n".utf8))
        exit(2)
    }
    let path = args[idx + 1]
    let language = args.firstIndex(of: "--language").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    final class Box: @unchecked Sendable { var scores: [Transcriber.SegmentScores] = []; let lock = NSLock() }
    let box = Box()
    Transcriber.shared.segmentScores = { s in box.lock.lock(); box.scores.append(s); box.lock.unlock() }
    Transcriber.shared.trace = { FileHandle.standardError.write(Data("\($0)\n".utf8)) }
    Task {
        do {
            let results = try await Transcriber.shared.transcribe(audioPath: path, language: language)
            let found = try await Diarizer.shared.diarize(audioPath: path)
            let turns = found.turns
            func overlap(_ a: Float, _ b: Float) -> Float {
                guard b > a else { return 0 }
                return MadeUpLines.speechSeconds(from: a, to: b, in: turns) / (b - a)
            }
            print("start\tend\tspeech\tlogprob\tcompr\tnospeech\twps\tfilter\tlang\ttext")
            var previous: [String] = []
            var dropped = 0
            for result in results {
                for seg in result.segments {
                    let text = TranscriptBuilder.stripWhisperTokens(seg.text).trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty { continue }
                    let cleaned = TranscriptBuilder.cleanText(seg.text, language: result.language)
                    let madeUp = cleaned.isEmpty ? nil : MadeUpLines.reason(for: seg, language: result.language, speech: turns, previous: previous)
                    if !cleaned.isEmpty { previous.append(MadeUpLines.normalized(cleaned)) }
                    if madeUp != nil { dropped += 1 }
                    let score = box.scores.last { $0.start == seg.start && $0.end == seg.end && $0.text == seg.text }
                    let speech = overlap(seg.start, seg.end)
                    let speechSeconds = max(0.1, speech * (seg.end - seg.start))
                    let words = Float(text.split(whereSeparator: \.isWhitespace).count)
                    let filter = madeUp.map { "DROP \($0.rawValue)" }
                        ?? (TranscriptBuilder.isKnownHallucination(seg.text) ? "stock"
                        : TranscriptBuilder.isRepetitionLoop(seg.text) ? "loop" : "-")
                    print(String(format: "%.1f\t%.1f\t%.2f\t%.2f\t%.2f\t%.2f\t%.1f\t", seg.start, seg.end, speech,
                                 score?.avgLogprob ?? .nan, score?.compressionRatio ?? .nan, score?.noSpeechProb ?? .nan,
                                 words / speechSeconds) + "\(filter)\t\(result.language)\t\(text.replacingOccurrences(of: "\n", with: " "))")
                }
            }
            FileHandle.standardError.write(Data("made-up lines the app would drop: \(dropped)\n".utf8))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("hallucination check failed: \(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

// Diarization harness (no TCC needed):
//   notarie --diarize <audio file>
// Prints every speaker turn and the timing, for checking the diarizer on a
// known recording before trusting its letters in a transcript.
if let idx = CommandLine.arguments.firstIndex(of: "--diarize") {
    let args = CommandLine.arguments
    guard idx + 1 < args.count else {
        FileHandle.standardError.write(Data("usage: --diarize <audio file>\n".utf8))
        exit(2)
    }
    let path = args[idx + 1]
    Transcriber.shared.trace = { print($0) }
    Task {
        do {
            let started = Date()
            let found = try await Diarizer.shared.diarize(audioPath: path) { f in
                FileHandle.standardError.write(Data("\rdiarizing… \(Int(f * 100))%".utf8))
            }
            FileHandle.standardError.write(Data("\n".utf8))
            guard let turns = found.labels else {
                print("one speaker (no labels would be applied); \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
                exit(0)
            }
            for t in turns {
                print(String(format: "%7.1f – %7.1f  %@", t.start, t.end, t.speaker))
            }
            var perSpeaker: [String: Float] = [:]
            for t in turns { perSpeaker[t.speaker, default: 0] += t.end - t.start }
            print("speech per speaker: " + perSpeaker.sorted { $0.key < $1.key }.map { "\($0.key)=\(Int($0.value))s" }.joined(separator: " "))
            print("total \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("diarize failed: \(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

// The call window, read once or for a while (Screen Recording grant:
// run from the bundle with `open -n`, or from a terminal that has it).
//   --call-snapshot [--title <text>] [--watch <seconds> <dir>] [--save <dir>] [--lines]
//   --call-snapshot --image <file> [--lines]     analyse a saved screenshot
// --title takes any window whose title contains the text (a recorded call
// playing in a browser, say). --watch appends one frame per 2 s to
// <dir>/call.jsonl. --save also writes each screenshot as a PNG (harness
// only; the app never keeps pictures).
if CommandLine.arguments.contains("--call-snapshot") {
    let args = CommandLine.arguments
    func value(after flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    let showLines = args.contains("--lines")
    func report(_ frame: CallFrame, lines: [OCRLine]?, seconds: Double) {
        if showLines, let lines {
            for l in lines { print(String(format: "  %5.0f,%5.0f %4.0fx%-3.0f %.2f  %@", l.x, l.y, l.width, l.height, l.confidence, l.text)) }
        }
        print("[\(frame.app)] \(String(format: "%.2f", seconds))s participants=\(frame.participants) me=\(frame.me ?? "-") active=\(frame.active)")
        for c in frame.captions { print("  caption \(c.speaker ?? "?"): \(c.text)") }
        if !frame.words.isEmpty { print("  words: \(frame.words.prefix(30).joined(separator: ", "))") }
    }
    func analyze(_ image: CGImage, app: String) throws -> (CallFrame, [OCRLine], Double) {
        let started = Date()
        let lines = try CallFrameReader.recognize(image)
        let frame = CallFrameAnalyzer.analyze(lines: lines, width: Double(image.width), height: Double(image.height),
                                              app: app, host: Double(mach_absolute_time()) / HostClock.ticksPerSecond,
                                              wall: Date(), sample: CallFrameReader.sampler(image))
        return (frame, lines, Date().timeIntervalSince(started))
    }
    if let path = value(after: "--image") {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            FileHandle.standardError.write(Data("can't read \(path)\n".utf8)); exit(1)
        }
        do {
            let (frame, lines, seconds) = try analyze(image, app: "Image")
            if args.contains("--debug") {
                let sample = CallFrameReader.sampler(image)
                for l in lines where CallFrameAnalyzer.nameLabel(l.text) != nil {
                    let st = CallFrameAnalyzer.backdropStats(l, sample: sample)
                    let hue = CallFrameAnalyzer.highlightHue(near: l, sample: sample)
                    print(String(format: "  %-22@ conf=%.2f light=%.2f rest=%.2f hue=%@ h=%.0f", l.text, l.confidence, st.lightShare, st.restMean, hue.map(String.init) ?? "-", l.height))
                }
            }
            report(frame, lines: lines, seconds: seconds)
            exit(0)
        } catch { FileHandle.standardError.write(Data("ocr failed: \(error)\n".utf8)); exit(1) }
    }
    let titleOverride = value(after: "--title")
    let saveDir = value(after: "--save").map { URL(fileURLWithPath: $0, isDirectory: true) }
    var watchSeconds: Double?
    var watchDir: URL?
    if let i = args.firstIndex(of: "--watch"), i + 2 < args.count, let s = Double(args[i + 1]) {
        watchSeconds = s
        watchDir = URL(fileURLWithPath: args[i + 2], isDirectory: true)
    }
    // ScreenCaptureKit's screenshot needs the window server connection an
    // app has; a bare process must set it up first.
    _ = NSApplication.shared
    Task {
        do {
            if args.contains("--list") {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
                let rows = content.windows.filter { $0.windowLayer == 0 && $0.frame.width >= 320 }.map {
                    "\($0.owningApplication?.bundleIdentifier ?? "?") onScreen=\($0.isOnScreen) \(Int($0.frame.width))x\(Int($0.frame.height)) \"\($0.title ?? "nil")\""
                }
                rows.forEach { print($0) }
                exit(0)
            }
            let search = try await CallWindowLocator.search(titleOverride: titleOverride)
            guard let choice = search.choice else {
                print("no call window found")
                search.rejected.forEach { print("  not a call window: \($0)") }
                print("  playing audio: \(search.playing.joined(separator: ", "))")
                exit(3)
            }
            print("window: \(choice.app) · \(choice.bundleID) · \"\(choice.title)\" · \(Int(choice.window.frame.width))x\(Int(choice.window.frame.height)) pt")
            if let saveDir { try FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true) }
            var logHandle: FileHandle?
            if let watchDir {
                try FileManager.default.createDirectory(at: watchDir, withIntermediateDirectories: true)
                let url = watchDir.appendingPathComponent(CallFrameLog.fileName)
                if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
                logHandle = try FileHandle(forWritingTo: url)
                try logHandle?.seekToEnd()
            }
            let end = Date().addingTimeInterval(watchSeconds ?? 0)
            var n = 0
            repeat {
                let tick = Date()
                let captureStart = Date()
                let image = try await CallWindowLocator.capture(choice)
                let captureSeconds = Date().timeIntervalSince(captureStart)
                let (frame, lines, seconds) = try analyze(image, app: choice.app)
                n += 1
                print("frame \(n): \(image.width)x\(image.height) px, capture \(String(format: "%.2f", captureSeconds))s")
                report(frame, lines: lines, seconds: seconds)
                if let saveDir, let dest = CGImageDestinationCreateWithURL(
                    saveDir.appendingPathComponent(String(format: "frame-%04d.png", n)) as CFURL, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, image, nil)
                    CGImageDestinationFinalize(dest)
                }
                try logHandle?.write(contentsOf: CallFrameLog.encode(frame))
                let wait = 2 - Date().timeIntervalSince(tick)
                if watchSeconds != nil, wait > 0 { try await Task.sleep(for: .seconds(wait)) }
            } while watchSeconds != nil && Date() < end
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("call snapshot failed: \(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

// The whole call-window chain on a call playing on this Mac, minus the mic:
// records the system audio (configured engine) and reads the call window
// for <seconds>, then transcribes, diarizes, builds the evidence and prints
// the evidence and the transcript. Needs Screen Recording (and System Audio
// Recording for taps): run from the bundle with `open -n`.
//   --call-test <seconds> <dir> [--title <text>] [--model <id>]
// --call-test-replay <dir> [--model <id>] [--drop <start> <end>] redoes the
// analysis on what a run left in <dir> (system.caf, call.jsonl, start.json);
// --drop removes the transcript's segments in that span first.
if let idx = CommandLine.arguments.firstIndex(where: { $0 == "--call-test" || $0 == "--call-test-replay" }) {
    let args = CommandLine.arguments
    let replay = args[idx] == "--call-test-replay"
    func value(after flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    let seconds = replay ? 0 : (idx + 1 < args.count ? Double(args[idx + 1]) : nil) ?? -1
    let dirArg = replay ? (idx + 1 < args.count ? args[idx + 1] : nil) : (idx + 2 < args.count ? args[idx + 2] : nil)
    guard let dirArg, seconds >= 0 else {
        FileHandle.standardError.write(Data("usage: --call-test <seconds> <dir> [--title <text>] [--model <id>] | --call-test-replay <dir>\n".utf8))
        exit(2)
    }
    let dir = URL(fileURLWithPath: dirArg, isDirectory: true)
    let model = value(after: "--model").flatMap(TranscriptionModel.init(rawValue:)) ?? .default
    let audioURL = dir.appendingPathComponent("system.caf")
    let framesURL = dir.appendingPathComponent(CallFrameLog.fileName)
    let startURL = dir.appendingPathComponent("start.json")
    _ = NSApplication.shared
    Task { @MainActor in
        do {
            if !replay {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let cap = SystemAudioEngines.make(outputURL: audioURL)
                try await cap.start()
                let observer = CallObserver(url: framesURL, titleOverride: value(after: "--title"))
                observer.start()
                let t0 = Date()
                // --pick <title>: halfway, pick the window whose title
                // contains it (the menu's Call Window list), and at three
                // quarters "Don't Read a Window", printing what is read.
                let pick = value(after: "--pick")
                var phase = 0
                func report(_ what: String) {
                    let s = observer.snapshot
                    let reading = s.candidates.first(where: { $0.id == s.reading })?.label() ?? "nothing"
                    print("\(what): \(s.selection), reading \(reading), frames \(CallFrameLog.read(framesURL).count), \(s.candidates.count) windows listed")
                }
                while Date().timeIntervalSince(t0) < seconds {
                    cap.checkHealth()
                    try? await Task.sleep(for: .milliseconds(200))
                    let elapsed = Date().timeIntervalSince(t0)
                    if let pick, phase == 0, elapsed >= seconds / 2 {
                        phase = 1
                        report("before pick")
                        if let match = observer.snapshot.candidates.first(where: { $0.title.localizedCaseInsensitiveContains(pick) }) {
                            observer.select(.window(match.id))
                        } else {
                            print("no listed window contains \"\(pick)\"")
                        }
                    } else if pick != nil, phase == 1, elapsed >= seconds / 2 + 4 {
                        phase = 2
                        report("after pick")
                    } else if pick != nil, phase == 2, elapsed >= seconds * 3 / 4 {
                        phase = 3
                        observer.select(.none)
                        try? await Task.sleep(for: .seconds(3))
                        report("after none")
                    }
                }
                if pick != nil { report("end") }
                await observer.stop()
                await cap.stop()
                // The system file's start is the timeline here (no mic).
                let start = ["system_start_host": cap.fileStartHostSeconds ?? 0, "wall": t0.timeIntervalSince1970]
                try JSONSerialization.data(withJSONObject: start).write(to: startURL)
                print("recorded \(Int(seconds))s; frames: \(CallFrameLog.read(framesURL).count)")
            }
            let start = (try JSONSerialization.jsonObject(with: Data(contentsOf: startURL))) as? [String: Double] ?? [:]
            let frames = CallFrameLog.read(framesURL)
            var results = try await Transcriber.shared.transcribe(audioPath: audioURL.path, model: model)
            if let turns = try await Diarizer.shared.diarize(audioPath: audioURL.path).labels {
                results = Diarizer.label(results, with: turns)
            }
            // --drop <start> <end>: remove the transcript's segments in that
            // span, as if transcription had missed them, to see the caption
            // fill put the words back.
            if let i = args.firstIndex(of: "--drop"), i + 2 < args.count,
               let from = Float(args[i + 1]), let to = Float(args[i + 2]) {
                results = results.map { r in
                    STTResult(segments: r.segments.filter { $0.end <= from || $0.start >= to }, language: r.language)
                }
                print("dropped the transcript between \(from)s and \(to)s")
            }
            let times = CallEvidenceBuilder.frameTimes(frames, micStartHost: start["system_start_host"],
                                                       startedAt: Date(timeIntervalSince1970: start["wall"] ?? 0))
            let evidence = CallEvidenceBuilder.build(frames: frames, times: times, systemOffset: 0,
                                                     mic: [], system: results.flatMap(\.segments))
            print("frames=\(frames.count) me=\(evidence.me ?? "-") others=\(evidence.others)")
            print("voices: " + evidence.voiceNames.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
            print("corrections: \(evidence.corrections)")
            print("caption fills: \(evidence.captionFills.count)")
            var meta = RecordingMeta(title: "Call test", started_at: Date(timeIntervalSince1970: start["wall"] ?? 0),
                                     device: "mac", client_version: AppInfo.version)
            meta.attendees = nil
            let output = TranscriptBuilder.build(meta: meta, micResults: [], systemResults: results, call: evidence)
            print(output.markdown)
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("call test failed: \(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

// Dev: detect the language of an audio file (one WhisperKit pass), to
// verify the detect-once path. notarie --detect-lang <audio-file>
if let idx = CommandLine.arguments.firstIndex(of: "--detect-lang") {
    let args = CommandLine.arguments
    guard idx + 1 < args.count else {
        FileHandle.standardError.write(Data("usage: --detect-lang <audio-file>\n".utf8))
        exit(2)
    }
    let path = args[idx + 1]
    Task {
        do {
            let candidates = Config.sttCandidateLanguages()
            let (lang, scores) = try await Transcriber.shared.detectLanguageScores(audioPath: path, candidates: candidates)
            let breakdown = scores.sorted { $0.value > $1.value }.map { "\($0.key)=\(String(format: "%.2f", $0.value))" }.joined(separator: " ")
            print("dominant language (\(candidates.joined(separator: "/"))): \(lang ?? "n/a")  [\(breakdown)]")
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("detect-lang failed: \(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

// Records the mic and the configured system engine together, started in
// the order RecordingSession uses, into <dir>/mic.caf and <dir>/system.caf
// (no outbox slot), then prints the recorded system start offset and runs
// the echo canceller with it. Needs TCC: run it inside the bundle, via
// `open` for a real system-audio signal (see --system-test).
//   notarie --pair-test <seconds> <dir>
if let idx = CommandLine.arguments.firstIndex(of: "--pair-test") {
    let args = CommandLine.arguments
    guard idx + 2 < args.count, let seconds = Int(args[idx + 1]) else {
        FileHandle.standardError.write(Data("usage: --pair-test <seconds> <dir>\n".utf8))
        exit(2)
    }
    let dir = URL(fileURLWithPath: args[idx + 2])
    Task { @MainActor in
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let micURL = dir.appendingPathComponent("mic.caf"), systemURL = dir.appendingPathComponent("system.caf")
        let systemAudio = SystemAudioEngines.make(outputURL: systemURL)
        let mic = MicCapture(outputURL: micURL)
        do {
            try await mic.start()
            try await systemAudio.start()
        } catch {
            print("start failed: \(error)")
            exit(1)
        }
        let t0 = Date()
        while Date().timeIntervalSince(t0) < Double(seconds) {
            mic.checkHealth()
            systemAudio.checkHealth()
            try? await Task.sleep(for: .milliseconds(100))
        }
        await systemAudio.stop()
        mic.stop()
        let offset = CaptureHealth.startOffset(mic: mic.fileStartHostSeconds, system: systemAudio.fileStartHostSeconds)
        print(String(format: "engine=%@ mic start=%@ system start=%@ offset=%@",
                     Config.systemAudioEngine().rawValue,
                     mic.fileStartHostSeconds.map { String(format: "%.3f", $0) } ?? "nil",
                     systemAudio.fileStartHostSeconds.map { String(format: "%.3f", $0) } ?? "nil",
                     offset.map { String(format: "%.3f s", $0) } ?? "nil"))
        for (label, known) in [("with offset", offset), ("wide search", nil)] {
            let out = dir.appendingPathComponent("clean-\(known == nil ? "wide" : "offset").caf")
            do {
                switch try EchoCanceller.cancel(mic: micURL, reference: systemURL, output: out, startOffset: known) {
                case .noEcho: print("\(label): no echo")
                case .cancelled(let a, let reduction):
                    print(String(format: "%@: echo lag %.3f s (offset + %.0f ms), drift %.1f ppm, %d/%d/%d blocks, mic energy -%.1f dB",
                                 label, a.delaySeconds, (a.delaySeconds - (offset ?? 0)) * 1000, a.driftPPM,
                                 a.agreeingBlocks, a.confidentBlocks, a.eligibleBlocks, reduction))
                }
            } catch {
                print("\(label): failed: \(error)")
            }
        }
        exit(0)
    }
    dispatchMain()
}

// Echo-cancel a mic track against a system track, as transcription does
// (no TCC): prints the measured echo delay and the energy removed, and
// writes the cleaned 16 kHz mic to <out.caf>. No echo found → no file.
//   notarie --echo-cancel <mic-audio> <system-audio> <out.caf>
if let idx = CommandLine.arguments.firstIndex(of: "--echo-cancel") {
    let args = CommandLine.arguments
    guard idx + 3 < args.count else {
        FileHandle.standardError.write(Data("usage: --echo-cancel <mic-audio> <system-audio> <out.caf>\n".utf8))
        exit(2)
    }
    let mic = URL(fileURLWithPath: args[idx + 1])
    let system = URL(fileURLWithPath: args[idx + 2])
    let out = URL(fileURLWithPath: args[idx + 3])
    let started = Date()
    do {
        switch try EchoCanceller.cancel(mic: mic, reference: system, output: out) {
        case .noEcho:
            print("no echo of the system track in the mic track; nothing written")
        case .cancelled(let alignment, let reduction):
            print(String(format: "echo delay %.3f s, drift %.1f ppm (%d of %d confident blocks on the line, %d with sound), mic energy -%.1f dB, %.1f s, wrote %@",
                         alignment.delaySeconds, alignment.driftPPM, alignment.agreeingBlocks, alignment.confidentBlocks,
                         alignment.eligibleBlocks, reduction, Date().timeIntervalSince(started), out.path))
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("echo-cancel failed: \(error)\n".utf8))
        exit(1)
    }
}

// Dev: report the mic/system envelope correlation for a stored recording,
// to calibrate the duplicate-stream threshold (mr#10).
//   notarie --dup-check <slug>
// --update-check [--download <dir>]: what the updater would do, without
// installing anything. Prints the latest release and whether it is newer;
// with --download also fetches it into <dir>, unpacks it and checks its
// signature against the team of the app given by --like <app> (the running
// binary has no team in a debug build).
// --update-verify <app> <version> --like <app>: the signature check alone.
if CommandLine.arguments.contains("--update-check") || CommandLine.arguments.contains("--update-verify") {
    let args = CommandLine.arguments
    func value(_ flag: String) -> String? {
        args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    }
    let like = value("--like").map { URL(fileURLWithPath: $0) }
    let team = like.flatMap { AppUpdate.team(ofAppAt: $0) }
    func check(_ app: URL, _ version: String) {
        guard let team else { print("no --like app with a signing team: signature not checked"); return }
        do {
            try AppUpdate.verify(appAt: app, version: version, bundleID: "com.jwiderberg.notarie", team: team)
            print("verified: \(app.lastPathComponent) is a notarized Notarie \(version) from team \(team)")
        } catch {
            print("REFUSED: \(error)")
        }
    }
    if let idx = args.firstIndex(of: "--update-verify"), idx + 2 < args.count {
        check(URL(fileURLWithPath: args[idx + 1]), args[idx + 2])
        exit(0)
    }
    Task {
        do {
            let release = try await AppUpdate.latest()
            print("latest release: \(release.version) (sha256 \(release.sha256.map { String($0.prefix(12)) + "…" } ?? "not listed")); this build: \(AppInfo.version); newer: \(AppUpdate.isNewer(release.version, than: AppInfo.version))")
            print("can replace itself: \(AppUpdate.obstacle(bundle: Bundle.main.bundleURL, team: AppUpdate.team(ofAppAt: Bundle.main.bundleURL)) ?? "yes")")
            if let dir = value("--download") {
                let folder = URL(fileURLWithPath: dir, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let zip = try await AppUpdate.download(release, into: folder)
                print("downloaded \(zip.lastPathComponent)")
                let app = try AppUpdate.unpack(zip, into: folder.appendingPathComponent("unpacked", isDirectory: true))
                check(app, release.version)
            }
            exit(0)
        } catch {
            print("failed: \(error)")
            exit(1)
        }
    }
    dispatchMain()
}

// --clip-check <slug>: for each voice of a recording, the clip the play
// button used to play (the start of its longest segment) and the one it
// plays now, with the seconds of speech in each. Prints numbers only.
if let idx = CommandLine.arguments.firstIndex(of: "--clip-check") {
    let args = CommandLine.arguments
    guard idx + 1 < args.count else {
        FileHandle.standardError.write(Data("usage: --clip-check <slug>\n".utf8))
        exit(2)
    }
    let slot = Outbox.slot(forDir: Outbox.rootURL.appendingPathComponent(args[idx + 1], isDirectory: true))
    guard let meta = try? Outbox.readMeta(from: slot.metaURL), let results = try? SlotResults.read(slot) else {
        FileHandle.standardError.write(Data("no meta.json or results.json for that slug\n".utf8))
        exit(1)
    }
    func speechSeconds(_ url: URL, _ place: VoiceClip.Place) -> Double {
        guard let file = try? AVAudioFile(forReading: url) else { return 0 }
        return Double(VoiceClip.speech(VoiceClip.levels(of: file, in: place)).filter { $0 }.count) * VoiceClip.frameSeconds
    }
    for voice in results.voices(meta) {
        let url = SpeakerKey.isMic(voice.key) ? slot.micAudioReadURL : slot.systemAudioReadURL
        let segments = (SpeakerKey.isMic(voice.key) ? results.mic : results.system).flatMap(\.segments)
        let id = voice.key.split(separator: ":", omittingEmptySubsequences: false).dropFirst().first.map(String.init) ?? ""
        let own = segments.filter { ($0.speaker ?? "") == id }
        let longest = own.max { $0.end - $0.start < $1.end - $1.start }
        let old = longest.map { VoiceClip.Place(start: Double($0.start), end: Double(min($0.end, $0.start + 8))) }
        let started = Date()
        let new = VoiceClip.choose(url: url, places: voice.places)
        let took = Date().timeIntervalSince(started)
        let oldText = old.map { String(format: "%6.1f–%6.1f speech %.1f s", $0.start, $0.end, speechSeconds(url, $0)) } ?? "none"
        let newText = new.map { String(format: "%6.1f–%6.1f speech %.1f s", $0.start, $0.end, speechSeconds(url, $0)) } ?? "nothing found, the old clip is kept"
        print("\(voice.key.padding(toLength: 9, withPad: " ", startingAt: 0)) before: \(oldText)   now: \(newText)   (\(String(format: "%.2f", took)) s to choose)")
    }
    exit(0)
}

if let idx = CommandLine.arguments.firstIndex(of: "--dup-check") {
    let args = CommandLine.arguments
    guard idx + 1 < args.count else {
        FileHandle.standardError.write(Data("usage: --dup-check <slug>\n".utf8))
        exit(2)
    }
    let slot = Outbox.slot(forDir: Outbox.rootURL.appendingPathComponent(args[idx + 1], isDirectory: true))
    if let corr = AudioDuplication.envelopeCorrelation(slot.micAudioReadURL, slot.systemAudioReadURL) {
        print(String(format: "mic/system envelope correlation: %.3f", corr))
    } else {
        print("envelope correlation: n/a (unreadable or silent stream)")
    }
    exit(0)
}

// Dev check: capture ~6s of system audio and report the peak level, to
// verify ScreenCaptureKit is actually delivering audio (not silence).
// Needs Screen Recording TCC, so run the .app's binary, not `swift run`:
//   .build/Notarie.app/Contents/MacOS/notarie --audio-test
if CommandLine.arguments.contains("--audio-test") {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("notarie-audio-test.caf")
    let capture = SystemAudioCapture(outputURL: url)
    Task {
        do {
            try await capture.start()
            print("Capturing 6s of system audio — play something now…")
            var maxPeak: Float = 0
            for _ in 0..<60 {
                try await Task.sleep(nanoseconds: 100_000_000)
                maxPeak = max(maxPeak, capture.snapshotPeak())
            }
            await capture.stop()
            try? FileManager.default.removeItem(at: url)
            let verdict = maxPeak > 0.001 ? "AUDIO PRESENT ✅" : "SILENT ❌"
            let line = String(format: "max system-audio peak over 6s: %.4f — %@", maxPeak, verdict)
            print(line)
            // Also write to a fixed path so a bundle launch (open -n, no
            // attached terminal) can report its result.
            try? line.write(toFile: "/tmp/notarie-audio-test-result.txt", atomically: true, encoding: .utf8)
            exit(maxPeak > 0.001 ? 0 : 1)
        } catch {
            let msg = "audio-test failed: \(error)"
            FileHandle.standardError.write(Data((msg + "\n").utf8))
            try? msg.write(toFile: "/tmp/notarie-audio-test-result.txt", atomically: true, encoding: .utf8)
            exit(2)
        }
    }
    dispatchMain()
}

// Dev smoke: pure-logic assertions for RetrySchedule (the delivery
// backoff) and the pruning rule. Runs without TCC and without XCTest —
// exits 0 on success, 1 on assertion failure with a message pointing at
// the failing block. Run with: `swift run notarie --self-test`.
if CommandLine.arguments.contains("--self-test") {
    var failed = 0
    func check(_ ok: Bool, _ name: String) {
        if !ok {
            FileHandle.standardError.write(Data("FAIL: \(name)\n".utf8))
            failed += 1
        } else {
            print("ok: \(name)")
        }
    }

    // ─────── RetrySchedule (mr#3) ───────

    // First attempt is always due.
    check(
        RetrySchedule.isDue(attemptCount: 0, lastAttemptAt: nil, now: Date()),
        "retry: never-tried is due"
    )
    // Attempt count 1 needs a 5-minute gap.
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let oneMinAgo = now.addingTimeInterval(-60)
    let sixMinAgo = now.addingTimeInterval(-6 * 60)
    check(
        !RetrySchedule.isDue(attemptCount: 1, lastAttemptAt: oneMinAgo, now: now),
        "retry: 1 min after 1st failure is NOT due"
    )
    check(
        RetrySchedule.isDue(attemptCount: 1, lastAttemptAt: sixMinAgo, now: now),
        "retry: 6 min after 1st failure IS due"
    )
    // Exponential growth.
    let nineMinAgo = now.addingTimeInterval(-9 * 60)
    check(
        !RetrySchedule.isDue(attemptCount: 2, lastAttemptAt: nineMinAgo, now: now),
        "retry: 9 min after 2nd failure is NOT due (needs 10)"
    )
    let elevenMinAgo = now.addingTimeInterval(-11 * 60)
    check(
        RetrySchedule.isDue(attemptCount: 2, lastAttemptAt: elevenMinAgo, now: now),
        "retry: 11 min after 2nd failure IS due"
    )
    // After many failures, capped at 60 min.
    let fiftyNineMinAgo = now.addingTimeInterval(-59 * 60)
    let sixtyOneMinAgo = now.addingTimeInterval(-61 * 60)
    check(
        !RetrySchedule.isDue(attemptCount: 99, lastAttemptAt: fiftyNineMinAgo, now: now),
        "retry: 59 min after 99 failures NOT due (cap is 60)"
    )
    check(
        RetrySchedule.isDue(attemptCount: 99, lastAttemptAt: sixtyOneMinAgo, now: now),
        "retry: 61 min after 99 failures IS due (cap holds)"
    )

    // ─────── Pruning (Outbox.pruneAction) ───────

    let folderSink = MarkdownFolderSink(folder: URL(fileURLWithPath: "/tmp/notarie-self-test", isDirectory: true))
    var untranscribed = RecordingMeta(title: "t", started_at: now, device: AppInfo.device, client_version: AppInfo.version)
    untranscribed.ended_at = now.addingTimeInterval(60)
    var transcribed = untranscribed
    transcribed.transcription = TranscriptionProvenance(engine: "whisperkit", model: "large-v3", transcribed_at: now)
    var delivered = transcribed
    delivered.recordDelivery(SinkDelivery(delivered_at: now, location: "/tmp/notarie-self-test/t.md"), for: MarkdownFolderSink.sinkID)
    check(
        Outbox.pruneAction(meta: untranscribed, hasTranscript: false, activeSinks: []) == .keep,
        "prune: untranscribed slot keeps its audio"
    )
    check(
        Outbox.pruneAction(meta: transcribed, hasTranscript: true, activeSinks: [folderSink]) == .keep,
        "prune: transcript still owed to the folder is kept whole"
    )
    check(
        Outbox.pruneAction(meta: transcribed, hasTranscript: true, activeSinks: []) == .audioOnly,
        "prune: no folder chosen → audio goes, transcript stays"
    )
    check(
        Outbox.pruneAction(meta: delivered, hasTranscript: true, activeSinks: [folderSink]) == .wholeSlot,
        "prune: delivered to the folder → whole slot goes"
    )

    // ─────── Voice Memos transcript parser ───────

    let negativeAttributeIndex = Data(#"""
        {
          "attributedString": {
            "runs": ["Hello", -1, " world.", 0],
            "attributeTable": [{"timeRange": [0.0, 1.0]}]
          },
          "locale": {"identifier": "en_US"}
        }
        """#.utf8)
    do {
        let parsed = try VoiceMemoLibrary.parseAppleTranscript(negativeAttributeIndex)
        check(
            parsed.segments.first?.text == "Hello world.",
            "voice memo: negative attribute index is ignored"
        )
    } catch {
        check(false, "voice memo: negative attribute index is ignored (\(error))")
    }

    if failed > 0 {
        FileHandle.standardError.write(Data("\nSELF-TEST FAILED (\(failed) assertion(s))\n".utf8))
        exit(1)
    }
    print("\nSELF-TEST OK")
    exit(0)
}

// Dev smoke: print upcoming events from the macOS Calendar (EventKit).
//   notarie --calendar [within_minutes]
// Needs the Calendars grant, which belongs to the app bundle: run the
// binary inside the built .app (.build/Notarie.app/Contents/MacOS/notarie).
// Without the grant it prints the authorization status and exits 1.
if let idx = CommandLine.arguments.firstIndex(of: "--calendar") {
    let args = CommandLine.arguments
    let within = (idx + 1 < args.count ? Int(args[idx + 1]) : nil) ?? 60
    Task { @MainActor in
        do {
            let events = try await EventKitCalendar.upcoming(withinMinutes: within)
            print("upcoming (\(events.count)) within \(within)m:")
            for e in events {
                let mins = Int(e.start.timeIntervalSinceNow / 60)
                print("  +\(mins)m  \(e.title ?? "(untitled)")  id=\(e.calendar_event_id ?? "-")  conf=\(e.conferencing ?? "-")  attendees=\(e.attendees?.count ?? 0)")
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("calendar failed: \(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
