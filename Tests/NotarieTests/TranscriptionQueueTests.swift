import Foundation
import Testing
@testable import Notarie

@MainActor
@Suite struct TranscriptionQueueTests {
    /// What the jobs did, and a gate per job so a test decides when each ends.
    @MainActor final class Bench {
        var started: [(slug: String, model: TranscriptionModel)] = []
        var counted: [String] = []
        var fellBack: [String] = []
        var recorded: [(slug: String, model: TranscriptionModel, startedBefore: Int)] = []
        var changes = 0
        var gates: [String: CheckedContinuation<Void, Never>] = [:]
        var cloud = true

        func queue() -> TranscriptionQueue {
            let queue = TranscriptionQueue()
            queue.defaultModel = { .turbo }
            queue.cloudAvailable = { self.cloud }
            queue.countAttempt = { self.counted.append($0.slug) }
            queue.fellBackToLocal = { self.fellBack.append($0.slot.slug) }
            queue.queued = { self.recorded.append(($0.slot.slug, $0.model, self.started.count)) }
            queue.changed = { self.changes += 1 }
            queue.work = { job, progress in
                self.started.append((job.slot.slug, job.model))
                progress(0.42)
                await withCheckedContinuation { self.gates[job.slot.slug] = $0 }
            }
            return queue
        }

        func finish(_ slug: String) { gates.removeValue(forKey: slug)?.resume() }
    }

    private func slot(_ slug: String) -> OutboxSlot {
        let dir = URL(fileURLWithPath: "/nonexistent/notarie-test/\(slug)", isDirectory: true)
        return OutboxSlot(dirURL: dir, slug: slug,
                          systemAudioURL: dir.appendingPathComponent("system.caf"),
                          micAudioURL: dir.appendingPathComponent("mic.caf"),
                          metaURL: dir.appendingPathComponent("meta.json"),
                          transcriptURL: dir.appendingPathComponent("transcript.md"))
    }

    private func wait(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<2_000 where !condition() {
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test("jobs run one at a time, in the order they were asked for")
    func oneAtATimeInOrder() async {
        let bench = Bench(), queue = bench.queue()
        #expect(!queue.isBusy)
        let a = Task { await queue.run(slot: slot("a"), title: "A") }
        await wait { bench.started.count == 1 }
        let b = Task { await queue.run(slot: slot("b"), title: "B", model: .largeV3) }
        await wait { queue.queuedSlugs == ["b"] }
        let c = Task { await queue.run(slot: slot("c"), title: "C") }
        await wait { queue.queuedSlugs == ["b", "c"] }

        #expect(bench.started.map(\.slug) == ["a"])
        #expect(queue.running?.slot.slug == "a")
        #expect(queue.isTranscribing && queue.isBusy)
        #expect(queue.titleForQuit == "A")
        await wait { queue.progressPct == 42 }
        #expect(queue.progressPct == 42)

        bench.finish("a")
        await a.value
        await wait { bench.started.count == 2 }
        #expect(bench.started.map(\.slug) == ["a", "b"])
        #expect(bench.started[1].model == .largeV3)
        #expect(queue.queuedSlugs == ["c"])
        #expect(queue.isBusy)

        bench.finish("b")
        await b.value
        await wait { bench.started.count == 3 }
        #expect(queue.queuedSlugs.isEmpty)
        #expect(queue.running?.slot.slug == "c")
        #expect(bench.started[2].model == .turbo)

        let changesBeforeEnd = bench.changes
        bench.finish("c")
        await c.value
        #expect(!queue.isBusy && !queue.isTranscribing)
        #expect(queue.progressPct == 0)
        #expect(queue.titleForQuit == nil)
        #expect(bench.counted == ["a", "b", "c"])
        // The app is told once more after the last job, when nothing is
        // left: its busy lock is released on that.
        #expect(bench.changes >= changesBeforeEnd + 2)
    }

    @Test("a job queued for the cloud runs on this Mac when cloud transcription was turned off while it waited")
    func cloudIsDecidedWhenTheJobStarts() async {
        let bench = Bench(), queue = bench.queue()
        let a = Task { await queue.run(slot: slot("a"), title: "A", model: .openAIDiarize) }
        await wait { bench.started.count == 1 }
        #expect(bench.started[0].model == .openAIDiarize)
        let b = Task { await queue.run(slot: slot("b"), title: "B", model: .openAIDiarize) }
        await wait { queue.queuedSlugs == ["b"] }
        bench.cloud = false
        bench.finish("a")
        await a.value
        await wait { bench.started.count == 2 }
        #expect(bench.started[1].model == .largeV3)
        #expect(queue.running?.model == .largeV3)
        #expect(bench.fellBack == ["b"])
        bench.finish("b")
        await b.value
    }

    @Test("the model of a job queued without one is the default at that moment, not when it runs")
    func theModelIsResolvedWhenQueued() async {
        let bench = Bench(), queue = bench.queue()
        let a = Task { await queue.run(slot: slot("a"), title: "A") }
        await wait { bench.started.count == 1 }
        let b = Task { await queue.run(slot: slot("b"), title: "B") }
        await wait { queue.queuedSlugs == ["b"] }
        queue.defaultModel = { .medium }
        bench.finish("a")
        await a.value
        await wait { bench.started.count == 2 }
        #expect(bench.started[1].model == .turbo)
        bench.finish("b")
        await b.value
    }

    @Test("a job's model is told when it is queued, before it or anything ahead of it runs")
    func theModelIsRecordedWhenQueued() async {
        let bench = Bench(), queue = bench.queue()
        let a = Task { await queue.run(slot: slot("a"), title: "A") }
        await wait { bench.started.count == 1 }
        let b = Task { await queue.run(slot: slot("b"), title: "B", model: .openAIDiarize) }
        await wait { queue.queuedSlugs == ["b"] }
        // b waits behind a, and what it asked for is already recorded.
        #expect(bench.recorded.map(\.slug) == ["a", "b"])
        #expect(bench.recorded[0].model == .turbo && bench.recorded[0].startedBefore == 0)
        #expect(bench.recorded[1].model == .openAIDiarize && bench.recorded[1].startedBefore == 1)
        bench.finish("a")
        await a.value
        await wait { bench.started.count == 2 }
        bench.finish("b")
        await b.value
    }

    @Test("a resumed recording asks for the model it was queued with, and never for a cloud default chosen since")
    func whatModelLaunchResumesWith() {
        let cloud = TranscriptionModel.openAIDiarize
        // Queued for this Mac, failed, and OpenAI became the default since.
        #expect(TranscriptionQueue.resumeModel(queued: "large-v3", defaultModel: cloud) == .largeV3)
        #expect(TranscriptionQueue.resumeModel(queued: "large-v3_turbo", defaultModel: cloud) == .turbo)
        // Cut off before it was ever queued, or from an older version.
        #expect(TranscriptionQueue.resumeModel(queued: nil, defaultModel: cloud) == .largeV3)
        #expect(TranscriptionQueue.resumeModel(queued: nil, defaultModel: cloud).engine == .whisperKit)
        #expect(TranscriptionQueue.resumeModel(queued: "a-model-from-the-future", defaultModel: cloud) == .largeV3)
        // A local default is the user's choice of local model.
        #expect(TranscriptionQueue.resumeModel(queued: nil, defaultModel: .turbo) == .turbo)
        // Queued for the cloud: that again (the queue still checks, when it
        // starts, that cloud transcription is on).
        #expect(TranscriptionQueue.resumeModel(queued: cloud.rawValue, defaultModel: .largeV3) == cloud)
        #expect(TranscriptionQueue.resumeModel(queued: cloud.rawValue, defaultModel: .largeV3).whenRun(cloudAvailable: false) == .largeV3)
    }

    @Test("the queued model survives in meta.json, and older meta without it still reads")
    func theQueuedModelIsStored() throws {
        let old = Data(#"{"source":"meeting","audio_retained":true,"title":"T","started_at":"2026-12-01T10:00:00Z","device":"mac","client_version":"0.6.8"}"#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var meta = try decoder.decode(RecordingMeta.self, from: old)
        #expect(meta.queued_model == nil)
        meta.queued_model = TranscriptionModel.turbo.rawValue
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let again = try decoder.decode(RecordingMeta.self, from: encoder.encode(meta))
        #expect(again.queued_model == "large-v3_turbo")
    }

    @Test("launch resumes finished recordings without a transcript, oldest first, and gives up after three attempts")
    func whatLaunchResumes() {
        func leftover(_ slug: String, at start: Double, ended: Bool = true, transcribed: Bool = false,
                      hasAudio: Bool = true, failures: Int = 0) -> TranscriptionQueue.Leftover {
            TranscriptionQueue.Leftover(slug: slug, startedAt: Date(timeIntervalSince1970: start), ended: ended,
                                        transcribed: transcribed, hasAudio: hasAudio, failures: failures)
        }
        let plan = TranscriptionQueue.resumable([
            leftover("newer", at: 200),
            leftover("older", at: 100),
            leftover("same-time-b", at: 150), leftover("same-time-a", at: 150),
            leftover("live", at: 300),
            leftover("just-recovered", at: 50),
            leftover("still-recording", at: 60, ended: false),
            leftover("done", at: 70, transcribed: true),
            leftover("no-audio", at: 80, hasAudio: false),
            leftover("twice", at: 90, failures: 2),
            leftover("three-times", at: 95, failures: 3),
        ], live: "live", excluding: ["just-recovered"])
        #expect(plan.queue == ["twice", "older", "same-time-a", "same-time-b", "newer"])
        #expect(plan.givenUp == ["three-times"])
    }
}
