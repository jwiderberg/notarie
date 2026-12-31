//
// The transcribe → build → persist core, shared by the menubar flow
// (AppDelegate.startTranscription) and the --retranscribe CLI harness so the
// two can't drift.
//
// Reads a slot's meta + audio, resolves ONE language over both streams (so
// mic and system never disagree), transcribes each stream, builds the
// transcript, and writes transcript.md, then every registered sink's
// artifacts (TranscriptSink.writeArtifacts), then meta.json (in that order —
// see finish). It does
// NOT deliver or compress — the caller owns those side effects (the UI path
// delivers + compresses; the CLI path deliberately does neither).
//
// Progress: `onProgress` reports a 0…1 fraction for the whole job — mic
// spans 0–50% and system 50–100%, or mic spans the full 0–100% when the
// system stream is a near-duplicate of the mic and skipped.
//

import Foundation
import os.log

private let jobLog = Logger(subsystem: "com.jwiderberg.notarie", category: "TranscriptionJob")

enum TranscriptionJob {
    enum JobError: Error, CustomStringConvertible {
        case noAudio(String)
        case cloudRefusedForLocalOnly(String)
        case badSegmentTimes(index: Int, start: Float, end: Float)
        case noResults(String)
        var description: String {
            switch self {
            case .noAudio(let slug):
                return "no audio to transcribe for \(slug): neither stream file exists"
            case .cloudRefusedForLocalOnly(let model):
                return "refused: this recording is local-only and \(model) runs in the cloud. Pass --force-cloud (CLI) to send it anyway."
            case .badSegmentTimes(let index, let start, let end):
                return "transcript segment \(index) has bad times (start \(start), end \(end)); nothing was written"
            case .noResults(let slug):
                return "\(slug) was transcribed before speaker renaming existed. Re-transcribe it to rename its speakers."
            }
        }
    }

    /// `language` is a choice for this job alone (nil: the setting).
    @discardableResult
    static func run(
        slot: OutboxSlot,
        model: TranscriptionModel = .default,
        language: LanguageChoice? = nil,
        allowCloudForLocalOnly: Bool = false,
        voices: VoiceStore? = nil,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> TranscriptBuilder.Output {
        guard let language else {
            return try await runJob(slot: slot, model: model, allowCloudForLocalOnly: allowCloudForLocalOnly,
                                    voices: voices, onProgress: onProgress)
        }
        return try await JobLanguage.$choice.withValue(language) {
            try await runJob(slot: slot, model: model, allowCloudForLocalOnly: allowCloudForLocalOnly,
                             voices: voices, onProgress: onProgress)
        }
    }

    private static func runJob(
        slot: OutboxSlot,
        model: TranscriptionModel,
        allowCloudForLocalOnly: Bool,
        voices: VoiceStore?,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> TranscriptBuilder.Output {
        // Reload meta from disk so the call is decoupled from any in-memory
        // RecordingSession state (which stop() may have cleared).
        let meta = try Outbox.readMeta(from: slot.metaURL)
        // The 🔒 local-only promise is enforced here, not only in the menu:
        // every path that transcribes (menu, CLI, recovery) goes through run.
        if meta.local_only == true, model.engine == .openAI, !allowCloudForLocalOnly {
            throw JobError.cloudRefusedForLocalOnly(model.rawValue)
        }

        // Local engines don't separate speakers; the "Them" stream (or a
        // single-stream import, where everyone is in one file) gets a
        // diarization pass that stamps each segment with a speaker letter.
        // Skipped in a 1:1 — the stream IS the other attendee by name.
        let diarize = Config.diarizationEnabled() && model.engine == .whisperKit
            && (meta.isSingleStream || TranscriptBuilder.soleOtherAttendeeName(meta.attendees) == nil)
        // Voices are only read from a recording that may be compared with
        // others: the setting is on, and it isn't a local-only one. In a 1:1
        // the diarizer then runs for the voice alone.
        let collect = voices != nil && Config.recognizeVoices() && meta.local_only != true
            && Config.diarizationEnabled() && model.engine == .whisperKit
        let collecting = collect ? voices?.consent() : nil
        var heard: Diarization?
        // Progress budget: the diarization pass is fast next to STT, so it
        // takes the last tenth when it runs.
        // (An in-room meeting may diarize the mic instead, so the share is
        // kept whenever the local diarizer can run.)
        let sttShare = Config.diarizationEnabled() && model.engine == .whisperKit ? 0.9 : 1.0

        // An imported voice memo or file is a single stream stored in the
        // system slot (there is no "mic" side — everyone is in it). Skip
        // the two-stream dance and transcribe just that file.
        if meta.isSingleStream {
            let audio = slot.systemAudioReadURL
            let policy = LanguagePolicy.current(attendees: meta.attendees)
            let start = (try? await Transcriber.shared.resolveLanguage(forStreams: [audio], model: model, policy: policy)) ?? nil
            var results = try await Transcriber.shared.transcribe(
                audioPath: audio.path, model: model, language: Config.sttLanguage(),
                startLanguage: start, policy: policy,
                onProgress: onProgress.map { cb in { @Sendable f in cb(f * sttShare) } }
            )
            if diarize {
                heard = await diarizeAudio(audio, onProgress: onProgress.map { cb in { @Sendable f in cb(sttShare + f * (1 - sttShare)) } })
                results = dropMadeUpLines(results, heard: heard, stream: "file", slug: slot.slug)
                if let labels = heard?.labels { results = Diarizer.label(results, with: labels) }
            }
            let output = try finish(
                slot: slot, meta: meta, micResults: [], systemResults: results,
                provenance: TranscriptionProvenance(engine: model.engine.rawValue, model: model.rawValue, transcribed_at: Date())
            )
            keepVoices(heard, consent: collecting, labelled: heard?.labels != nil, onMic: false, slot: slot, in: voices)
            return output
        }

        // When the mic and system streams are near-duplicates (recording on
        // speakers — the mic caught everything), skip the redundant system
        // pass: halves the work and avoids duplicated Me/Them turns.
        let micAudio = slot.micAudioReadURL
        let systemAudio = slot.systemAudioReadURL
        let fm = FileManager.default
        let hasMic = fm.fileExists(atPath: micAudio.path)
        let hasSystem = fm.fileExists(atPath: systemAudio.path)
        let duplicate = hasMic && hasSystem
            && AudioDuplication.systemDuplicatesMic(mic: micAudio, system: systemAudio)

        // On speakers the mic also hears the other side; the transcriber
        // reads an echo-cancelled copy of the mic (temporary, the recording
        // is untouched). A failure here transcribes the raw mic instead of
        // failing the job. See EchoCanceller.
        let cancelEcho = hasMic && hasSystem && !duplicate && Config.echoCancellationEnabled()
        let echoShare = cancelEcho ? 0.05 : 0
        let progress: (@Sendable (Double) -> Void)? = onProgress.map { cb in { @Sendable f in cb(echoShare + f * (1 - echoShare)) } }
        var micForSTT = micAudio
        var cleanedMic: URL?
        defer { if let cleanedMic { try? fm.removeItem(at: cleanedMic) } }
        if cancelEcho {
            let out = fm.temporaryDirectory.appendingPathComponent("\(slot.slug)-mic-echo-cancelled-\(UUID().uuidString).caf")
            let echoProgress: (@Sendable (Double) -> Void)? = onProgress.map { cb in { @Sendable f in cb(f * echoShare) } }
            // Detached so the CPU-bound pass leaves the cooperative pool's
            // other work alone; cancelling the job cancels it too.
            let pass = Task.detached(priority: .utility) {
                try EchoCanceller.cancel(mic: micAudio, reference: systemAudio, output: out,
                                         startOffset: meta.capture_health?.system_start_offset_seconds,
                                         onProgress: echoProgress)
            }
            do {
                let outcome = try await withTaskCancellationHandler {
                    try await pass.value
                } onCancel: {
                    pass.cancel()
                }
                if case .cancelled = outcome {
                    micForSTT = out
                    cleanedMic = out
                }
            } catch is CancellationError {
                try? fm.removeItem(at: out)
                throw CancellationError()
            } catch {
                try? fm.removeItem(at: out)
                jobLog.error("\(slot.slug, privacy: .public): echo cancellation failed, transcribing the raw mic: \(LogSafe.code(error), privacy: .public) \(String(describing: error), privacy: .private)")
            }
        }

        var streams: [URL] = []
        if hasMic { streams.append(micForSTT) }
        if hasSystem && !duplicate { streams.append(systemAudio) }
        // Neither file: fail instead of writing an empty transcript over a
        // good one (reachable via --retranscribe on a slot whose audio was
        // pruned). One file: transcribe it, and say so in the log so a
        // one-sided transcript is explainable.
        guard !streams.isEmpty else { throw JobError.noAudio(slot.slug) }
        if hasMic != hasSystem {
            jobLog.notice("\(slot.slug, privacy: .public): only the \(hasMic ? "mic" : "system", privacy: .public) stream exists; transcribing that one")
        }
        // One dominant language across both streams is the STARTING point;
        // each stream then re-checks per chunk (a Swedish stretch inside an
        // English meeting, or vice versa). An explicit pin skips all that.
        let pinned = Config.sttLanguage()
        let policy = LanguagePolicy.current(attendees: meta.attendees)
        let start = (try? await Transcriber.shared.resolveLanguage(forStreams: streams, model: model, policy: policy)) ?? nil

        var micResults: [STTResult] = hasMic ? try await Transcriber.shared.transcribe(
            audioPath: micForSTT.path, model: model, language: pinned, startLanguage: start, policy: policy,
            onProgress: progress.map { cb in
                { @Sendable f in cb(hasSystem && !duplicate ? f * 0.5 * sttShare : f) }
            }
        ) : []
        var systemResults: [STTResult] = !hasSystem || duplicate ? [] : try await Transcriber.shared.transcribe(
            audioPath: systemAudio.path, model: model, language: pinned, startLanguage: start, policy: policy,
            onProgress: progress.map { cb in
                { @Sendable f in cb(hasMic ? (0.5 + f * 0.5) * sttShare : f * sttShare) }
            }
        )
        // An in-room meeting: the system track was captured fine but carried
        // no remote speech, so everyone in the room is on the mic. Then the
        // mic is diarized instead of the system track and its voices are
        // labelled like an import's; with one voice it stays "Me". The cloud
        // model diarizes every stream itself.
        let systemHealthy = hasSystem && meta.capture_health?.system_writer_failed != true
        let roomOnMic = hasMic && systemHealthy && !duplicate && TranscriptBuilder.hasNoRemoteSpeech(systemResults)
        let diarizeProgress = progress.map { cb in { @Sendable (f: Double) in cb(sttShare + f * (1 - sttShare)) } }
        if roomOnMic {
            if Config.diarizationEnabled(), model.engine == .whisperKit, !micResults.isEmpty {
                heard = await diarizeAudio(micForSTT, onProgress: diarizeProgress)
                micResults = dropMadeUpLines(micResults, heard: heard, stream: "mic", slug: slot.slug)
                if let labels = heard?.labels { micResults = Diarizer.label(micResults, with: labels) }
            }
        } else if (diarize || collect) && !duplicate && !systemResults.isEmpty {
            heard = await diarizeAudio(systemAudio, onProgress: diarizeProgress)
            systemResults = dropMadeUpLines(systemResults, heard: heard, stream: "system", slug: slot.slug)
            if diarize, let labels = heard?.labels { systemResults = Diarizer.label(systemResults, with: labels) }
        }
        let labelled = (roomOnMic || diarize) && heard?.labels != nil
        if roomOnMic {
            jobLog.notice("\(slot.slug, privacy: .public): no speech on the system track; the mic's voices are separated as an in-room meeting")
        }
        // What the call window showed (names on the tiles, the highlighted
        // speaker, captions), when the recording read it.
        let call = roomOnMic ? nil : CallEvidenceBuilder.evidence(slot: slot, meta: meta, micResults: micResults, systemResults: systemResults)
        if let call {
            jobLog.notice("\(slot.slug, privacy: .public): call window: \(call.others.count, privacy: .public) other participant(s), \(call.voiceNames.count, privacy: .public) voice(s) named, \(call.corrections.count, privacy: .public) spelling fix(es), \(call.captionFills.count, privacy: .public) caption fill(s)")
        }

        let output = try finish(
            slot: slot, meta: meta, micResults: micResults, systemResults: systemResults,
            provenance: TranscriptionProvenance(engine: model.engine.rawValue, model: model.rawValue, transcribed_at: Date()),
            roomOnMic: roomOnMic, call: call
        )
        keepVoices(heard, consent: collecting, labelled: labelled, onMic: roomOnMic, slot: slot, in: voices)
        return output
    }

    /// Stores the voices of a finished transcription, and moves the ones
    /// stored earlier for this recording to its new keys (which must happen
    /// with the setting off too). No new voice is stored when the setting
    /// was turned off or anyone was forgotten since the job began (`consent`
    /// nil or outdated). Best-effort: the transcript is written.
    private static func keepVoices(_ heard: Diarization?, consent: VoiceStore.Consent?, labelled: Bool, onMic: Bool,
                                   slot: OutboxSlot, in store: VoiceStore?) {
        guard let store, consent != nil || store.exists else { return }
        do {
            guard let results = try SlotResults.read(slot) else { return }
            let meta = try Outbox.readMeta(from: slot.metaURL)
            let wanted = consent != nil && Config.recognizeVoices() && meta.local_only != true
            let new = wanted ? heard.map { samples($0, labelled: labelled, onMic: onMic, results: results, meta: meta, slug: slot.slug) } ?? [] : []
            try store.transcribed(slug: slot.slug, results: results, new: new, consent: consent)
        } catch {
            jobLog.error("\(slot.slug, privacy: .public): couldn't store its voices: \(LogSafe.code(error), privacy: .public) \(String(describing: error), privacy: .private)")
        }
    }

    /// The share of an unlettered stream's speech one voice must have for
    /// the stream to count as that voice.
    static let soleVoiceShare = 0.9

    /// One sample for each voice that can be named in the transcript and
    /// spoke long enough to compare.
    static func samples(_ heard: Diarization, labelled: Bool, onMic: Bool,
                        results: SlotResults, meta: RecordingMeta, slug: String) -> [VoiceSample] {
        let total = heard.voices.reduce(0) { $0 + $1.seconds }
        let known = Dictionary(uniqueKeysWithValues: results.voices(meta).map { ($0.key, $0) })
        return heard.voices.compactMap { voice in
            guard voice.seconds >= VoiceData.minSeconds, !voice.embedding.isEmpty,
                  labelled || voice.seconds >= total * soleVoiceShare else { return nil }
            let id = labelled ? voice.speaker : nil
            let key = onMic ? SpeakerKey.mic(id) : SpeakerKey.system(id)
            guard let shown = known[key] else { return nil }
            return VoiceSample(
                slug: slug, generation: results.generation, key: key, title: meta.title, startedAt: meta.started_at,
                model: Diarizer.voiceModel, seconds: voice.seconds, embedding: voice.embedding, onMic: onMic,
                clipStart: voice.clipStart, clipEnd: voice.clipEnd, suggestedName: shown.suggestedName)
        }
    }

    /// Best-effort: a diarization failure (models not downloadable, odd
    /// file) must never cost the transcript, so it logs and returns the
    /// nil; the segments then stay unlabelled.
    /// `MadeUpLines` against the speech the diarizer heard in this stream.
    /// Only ever called after a local (WhisperKit) diarization pass.
    private static func dropMadeUpLines(_ results: [STTResult], heard: Diarization?, stream: String, slug: String) -> [STTResult] {
        // A diarization that heard nobody still judges (only repeats go);
        // a failed one (nil) leaves the stream alone.
        guard let turns = heard?.turns else { return results }
        let filtered = MadeUpLines.filter(results, speech: turns)
        if filtered.dropped > 0 {
            jobLog.notice("\(slug, privacy: .public): dropped \(filtered.dropped, privacy: .public) made-up line(s) from the \(stream, privacy: .public) stream")
        }
        return filtered.results
    }

    private static func diarizeAudio(_ audio: URL, onProgress: (@Sendable (Double) -> Void)?) async -> Diarization? {
        do {
            return try await Diarizer.shared.diarize(audioPath: audio.path, onProgress: onProgress)
        } catch {
            Transcriber.shared.trace?("diarize failed: \(error)")
            jobLog.error("diarization failed for \(audio.lastPathComponent, privacy: .public): \(LogSafe.code(error), privacy: .public) \(String(describing: error), privacy: .private); transcript left unlabelled")
            return nil
        }
    }

    /// The build → persist half, shared with the Voice Memos import, which
    /// already has STT results (Apple's embedded transcript) and only needs
    /// transcript.md, the sinks' artifacts and meta.json written.
    @discardableResult
    static func finish(
        slot: OutboxSlot,
        meta: RecordingMeta,
        micResults: [STTResult],
        systemResults: [STTResult],
        provenance: TranscriptionProvenance,
        roomOnMic: Bool = false,
        call: CallEvidence? = nil
    ) throws -> TranscriptBuilder.Output {
        try resultsLock.withLock {
            var results = SlotResults(mic: micResults, system: systemResults, roomOnMic: roomOnMic, call: call)
            results.provenance = provenance
            results.lettersRestart = provenance.engine == TranscriptionModel.Engine.openAI.rawValue
                && max(micResults.count, systemResults.count) > 1
            if results.lettersRestart {
                // The call window's name for a letter would go to everyone
                // who has that letter in some part. Captions carry their own.
                results.call?.voiceNames = call?.voiceNames.filter { $0.key.hasPrefix(CallEvidenceBuilder.captionSpeakerPrefix) } ?? [:]
            }
            do {
                if let old = try SlotResults.read(slot) { results.carryNames(from: old, meta: meta) }
            } catch {
                jobLog.error("\(slot.slug, privacy: .public): can't read the previous results, speaker names are not carried over and the file is set aside: \(LogSafe.code(error), privacy: .public) \(String(describing: error), privacy: .private)")
                try SlotResults.setAside(slot)
            }
            return try write(slot: slot, meta: meta, results: results, newTranscription: true)
        }
    }

    /// Gives voices a name (nil takes it away) and rebuilds the transcript
    /// from results.json; every sink delivers it again. false when nothing
    /// changed. With `generation`, changes nothing when the recording has
    /// been transcribed again since: the keys mean other voices now. With
    /// `followingCarried` too, names move once to the voices' new keys.
    @discardableResult
    static func rename(slot: OutboxSlot, changes: [String: String?], generation: UUID? = nil,
                       followingCarried: Bool = false) throws -> Bool {
        try resultsLock.withLock {
            guard var results = try SlotResults.read(slot) else { throw JobError.noResults(slot.slug) }
            var changes = changes
            if let generation, generation != results.generation {
                guard followingCarried, generation == results.previousGeneration, let carried = results.carried else { return false }
                var moved: [String: String?] = [:]
                for (key, name) in changes { if let now = carried[key] { moved.updateValue(name, forKey: now) } }
                changes = moved
            }
            let before = results.names
            for (key, name) in changes { results.names[key] = SpeakerName.clean(name) }
            let meta = try Outbox.readMeta(from: slot.metaURL)
            // An earlier write that failed halfway is finished even when
            // the names are already these.
            guard results.names != before || meta.pending_revision != nil else { return false }
            results.revision = UUID()
            try write(slot: slot, meta: meta, results: results, newTranscription: false)
            return true
        }
    }

    /// At launch: finishes a write that stopped halfway (a crash, a full
    /// disk), so no changed transcript stays marked as delivered.
    static func finishInterruptedWrite(slot: OutboxSlot) throws {
        try resultsLock.withLock {
            let meta = try Outbox.readMeta(from: slot.metaURL)
            guard let pending = meta.pending_revision else { return }
            if let results = try SlotResults.read(slot), results.revision == pending {
                try write(slot: slot, meta: meta, results: results, newTranscription: true)
            } else {
                // It stopped before it changed anything.
                try Outbox.mutateMeta(slot) { $0.pending_revision = nil }
            }
        }
    }

    /// Serialises every read-modify-write of results.json, so a rename while
    /// the recording is transcribed again isn't lost. Taken before the meta
    /// lock, never inside it.
    private static let resultsLock = NSLock()

    /// `newTranscription` false: the same transcription with other names.
    @discardableResult
    private static func write(
        slot: OutboxSlot,
        meta: RecordingMeta,
        results: SlotResults,
        newTranscription: Bool
    ) throws -> TranscriptBuilder.Output {
        // Imports and slots made by older code may carry an un-normalised
        // title; the transcript's heading, frontmatter and the folder file
        // name all come from it, so bound it here too.
        var meta = meta
        meta.title = Outbox.normalizeTitle(meta.title)
        let output = TranscriptBuilder.build(meta: meta, micResults: results.mic, systemResults: results.system,
                                             roomOnMic: results.roomOnMic, call: results.call, names: results.names)
        // Segment sanity check before anything is written: a NaN, negative or
        // reversed timestamp means the engine returned garbage, and a
        // transcript ordered by it would be nonsense. The audio stays, so
        // the recording can be re-transcribed.
        try checkSegments(output.segments)
        // ORDERING INVARIANT (SinkDispatcher relies on it): transcript.md and
        // every sink's artifacts are written FIRST, meta.json — which resets
        // every sink's delivery to pending — LAST. Written the other way
        // round, a retry tick (or `--deliver`) landing between the meta write
        // and an artifact write saw "pending" and delivered the PREVIOUS
        // artifact as if it were this generation, then marked it delivered.
        // Now a tick in
        // that window sees the old meta: either still delivered (nothing
        // sent), or pending and sending the new files, recorded against the
        // old generation and so re-sent once the reset lands. The stamp is
        // taken before any file is written, so every mtime is ≥ it; the
        // dispatcher refuses a required file older than the stamp.
        let writtenAt = Date()

        // Everything this generation changes in meta, applied twice: to a
        // projection for the sinks' artifacts now, and under the meta lock
        // at the end to whatever is on disk then (so a field another path
        // wrote during a long transcription — a delivery, a retag — survives).
        func apply(_ m: inout RecordingMeta) {
            m.title = meta.title
            // Keep the prior pass's languages if this engine reported none
            // (e.g. a cloud diarize rerun over a local transcript).
            if !output.languages.isEmpty { m.languages_detected = output.languages }
            if newTranscription {
                m.transcription = results.provenance ?? m.transcription
                m.transcription_failures = nil
            }
            m.transcript_revision = results.revision
            m.pending_revision = nil
            m.transcript_written_at = writtenAt
            // New transcript content supersedes every prior delivery: each
            // sink re-delivers, and the folder sink overwrites its old file
            // via the location resetDeliveries keeps in previous_locations.
            m.resetDeliveries()
        }
        var projected = (try? Outbox.readMeta(from: slot.metaURL)) ?? meta
        apply(&projected)

        try Outbox.mutateMeta(slot, ifUnreadable: meta) { $0.pending_revision = results.revision }
        // Before the transcript, so that whatever an interrupted write left
        // changed can be rebuilt from it.
        try results.write(to: slot)
        try output.markdown.write(to: slot.transcriptURL, atomically: true, encoding: .utf8)
        // Every sink the build registers, configured or not (the Markdown
        // folder writes nothing here: it copies transcript.md at delivery).
        for sink in BuildFlavor.sinks {
            try sink.writeArtifacts(slot: slot, meta: projected, output: output)
        }
        // Last. `meta` (as the job began) stands in only if meta.json has
        // become unreadable.
        try Outbox.mutateMeta(slot, ifUnreadable: meta, apply)
        return output
    }

    /// Every segment must have finite, non-negative times with end ≥ start.
    static func checkSegments(_ segments: [TranscriptSegment]) throws {
        for (i, s) in segments.enumerated() {
            guard s.start.isFinite, s.end.isFinite, s.start >= 0, s.end >= s.start else {
                throw JobError.badSegmentTimes(index: i, start: s.start, end: s.end)
            }
        }
    }
}
