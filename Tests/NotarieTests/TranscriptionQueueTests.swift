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
        var changes = 0
        var gates: [String: CheckedContinuation<Void, Never>] = [:]
        var cloud = true

        func queue() -> TranscriptionQueue {
            let queue = TranscriptionQueue()
            queue.defaultModel = { .turbo }
            queue.cloudAvailable = { self.cloud }
            queue.countAttempt = { self.counted.append($0.slug) }
            queue.fellBackToLocal = { self.fellBack.append($0.slot.slug) }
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
