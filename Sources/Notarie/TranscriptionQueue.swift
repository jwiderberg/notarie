//
// The app's transcription queue: one job at a time, in the order they were
// asked for, and what the menu and the Recordings window show about it
// (the job running, its progress, the ones waiting).
//
// Transcription never blocks recording: back-to-back meetings mean the next
// recording starts while the previous one is still being transcribed, so a
// job can wait a long time. Two things are decided here because of that:
//
//   - The model is resolved when the job is queued, so a settings change
//     while it waits doesn't switch engines under it.
//   - With one exception, decided when the job starts: a cloud model runs
//     only while cloud transcription is still on and has a key, else the
//     local default (`TranscriptionModel.whenRun`). Turning cloud
//     transcription off must keep the audio of every waiting job on the Mac.
//   - A job resumed at launch asks for the model it was queued with before
//     the app quit (`resumeModel`), never for a cloud default chosen since.
//
// The queue knows nothing about the outbox, AppKit or the engines: what a
// job does (transcribe, deliver, compress, report a failure) is `work`, and
// the app is told about changes through `changed` and `progressed`. The
// launch-time choice of what to resume is `resumable`, a pure function.
//

import Foundation

@MainActor
final class TranscriptionQueue {
    struct Job: Sendable {
        let slot: OutboxSlot
        let title: String
        let model: TranscriptionModel
        let language: LanguageChoice?
    }

    /// The model for a job queued without one.
    var defaultModel: () -> TranscriptionModel = { Config.defaultModel() }
    /// Asked when a job starts, not when it is queued.
    var cloudAvailable: () -> Bool = { Config.cloudTranscriptionAvailable() }
    /// A job was queued, with the model it will ask for. Told before the
    /// job can run, so the choice outlives the process.
    var queued: (Job) -> Void = { _ in }
    /// Counts the attempt before the job runs, so one that takes the
    /// process down counts too.
    var countAttempt: (OutboxSlot) -> Void = { _ in }
    /// A queued cloud job is about to run on this Mac instead.
    var fellBackToLocal: (Job) -> Void = { _ in }
    /// The job itself. It reports failures on its own; the queue goes on to
    /// the next job either way.
    var work: (Job, _ progress: @escaping @Sendable (Double) -> Void) async -> Void = { _, _ in }
    /// The running job or the waiting list changed.
    var changed: () -> Void = {}
    /// The running job's percentage changed.
    var progressed: () -> Void = {}

    /// The job being transcribed now.
    private(set) var running: Job?
    /// Its progress, 0–100.
    private(set) var progressPct = 0
    /// The recordings waiting behind it, in order.
    private(set) var queuedSlugs: [String] = []

    private var chain: Task<Void, Never>?
    private var newestTitle: String?

    var isTranscribing: Bool { running != nil }
    /// A job is running or waiting.
    var isBusy: Bool { running != nil || chain != nil }
    /// What to name in the "a transcription is running" quit alert.
    var titleForQuit: String? { running?.title ?? newestTitle }

    /// Queues a job without waiting for it.
    func start(slot: OutboxSlot, title: String, model: TranscriptionModel? = nil, language: LanguageChoice? = nil) {
        Task { @MainActor in
            await run(slot: slot, title: title, model: model, language: language)
        }
    }

    /// Queues a job behind whatever is already there and returns when THIS
    /// job is done, so callers that process several recordings (the Voice
    /// Memos import) can await each.
    func run(slot: OutboxSlot, title: String, model: TranscriptionModel? = nil, language: LanguageChoice? = nil) async {
        newestTitle = title
        let queued = Job(slot: slot, title: title, model: model ?? defaultModel(), language: language)
        self.queued(queued)
        let previous = chain
        if previous != nil {
            queuedSlugs.append(slot.slug)
            changed()
        }
        let job = Task { @MainActor in
            await previous?.value
            if previous != nil, let index = queuedSlugs.firstIndex(of: slot.slug) {
                queuedSlugs.remove(at: index)
            }
            await perform(queued)
        }
        chain = job
        await job.value
        if chain == job {
            chain = nil
            newestTitle = nil
            // The app's "busy" state (ActivityLock) includes the chain.
            changed()
        }
    }

    /// One job. Only ever called from the chain, so it never overlaps
    /// another.
    private func perform(_ queued: Job) async {
        let model = queued.model.whenRun(cloudAvailable: cloudAvailable())
        let job = Job(slot: queued.slot, title: queued.title, model: model, language: queued.language)
        if model != queued.model { fellBackToLocal(job) }
        running = job
        progressPct = 0
        changed()
        countAttempt(job.slot)
        await work(job) { [weak self] fraction in
            Task { @MainActor in self?.report(fraction) }
        }
        running = nil
        progressPct = 0
        changed()
    }

    /// Progress of the running job. Only tells the app when the whole
    /// percentage changes, so the frequent callback doesn't thrash the UI.
    private func report(_ fraction: Double) {
        let pct = max(0, min(100, Int(fraction * 100)))
        guard pct != progressPct, running != nil else { return }
        progressPct = pct
        progressed()
    }

    // MARK: What to resume at launch

    /// A finished recording as launch sees it.
    struct Leftover: Sendable {
        let slug: String
        let startedAt: Date
        let ended: Bool
        /// A transcription was recorded in meta, or a transcript file exists.
        let transcribed: Bool
        /// The audio a transcription would read is there.
        let hasAudio: Bool
        let failures: Int

        init(slug: String, startedAt: Date, ended: Bool, transcribed: Bool, hasAudio: Bool, failures: Int) {
            self.slug = slug
            self.startedAt = startedAt
            self.ended = ended
            self.transcribed = transcribed
            self.hasAudio = hasAudio
            self.failures = failures
        }
    }

    static let maxAttempts = 3

    /// The model a recording resumed at launch is queued with. `queued` is
    /// what its job asked for before the app quit (meta's `queued_model`):
    /// that model again. Nothing recorded (a recording cut off before it
    /// was ever queued, or one from an older version) or a name this
    /// version doesn't know: the default, but never a cloud one, because
    /// nobody chose the cloud for this recording.
    static func resumeModel(queued: String?, defaultModel: TranscriptionModel) -> TranscriptionModel {
        if let queued, let model = TranscriptionModel(rawValue: queued) { return model }
        return defaultModel.engine == .openAI ? .default : defaultModel
    }

    /// The recordings that reached a clean stop but never got a transcript
    /// (the app quit during transcription, or the job failed), oldest
    /// first, split into the ones to queue and the ones given up on after
    /// `maxAttempts` attempts. Never the live recording, never one launch
    /// recovery just queued.
    static func resumable(_ leftovers: [Leftover], live: String?, excluding: Set<String>) -> (queue: [String], givenUp: [String]) {
        let candidates = leftovers
            .filter { $0.slug != live && !excluding.contains($0.slug) && $0.ended && !$0.transcribed && $0.hasAudio }
            .sorted { $0.startedAt != $1.startedAt ? $0.startedAt < $1.startedAt : $0.slug < $1.slug }
        return (candidates.filter { $0.failures < maxAttempts }.map(\.slug),
                candidates.filter { $0.failures >= maxAttempts }.map(\.slug))
    }
}
