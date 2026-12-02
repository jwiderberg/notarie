import Foundation
import Testing
@testable import Notarie

@Suite struct SpeakerNamesTests {
    static func seg(_ start: Float, _ end: Float, _ text: String, _ speaker: String? = nil) -> STTSegment {
        STTSegment(start: start, end: end, text: text, speaker: speaker)
    }

    static func results(_ segments: [STTSegment]) -> [STTResult] { [STTResult(segments: segments, language: "en")] }

    static let provenance = TranscriptionProvenance(engine: "whisperkit", model: "test", transcribed_at: Date(timeIntervalSince1970: 5))

    static func withSlot(_ body: (OutboxSlot, RecordingMeta) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("speakers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let slot = Outbox.slot(forDir: dir)
        let meta = RecordingMeta(title: "Sync", started_at: Date(timeIntervalSince1970: 1_000), device: "mac", client_version: "1")
        try Outbox.writeMeta(meta, to: slot.metaURL)
        try body(slot, meta)
    }

    static func transcript(_ slot: OutboxSlot) throws -> String { try String(contentsOf: slot.transcriptURL, encoding: .utf8) }

    @Test func renamingRebuildsTheTranscriptAndResetsDeliveries() throws {
        try Self.withSlot { slot, meta in
            try TranscriptionJob.finish(
                slot: slot, meta: meta, micResults: Self.results([Self.seg(5, 6, "Hello both.")]),
                systemResults: Self.results([Self.seg(0, 2, "Good morning.", "A"), Self.seg(3, 4, "Morning.", "B")]),
                provenance: Self.provenance)
            try Outbox.mutateMeta(slot) {
                $0.recordDelivery(SinkDelivery(delivered_at: Date(), location: "/x/a.md"), for: "folder")
                $0.transcription_failures = 2
            }
            #expect(try TranscriptionJob.rename(slot: slot, changes: ["system:A": " Anna\nBerg "]))
            let text = try Self.transcript(slot)
            #expect(text.contains("**Anna Berg:**\nGood morning."))
            #expect(text.contains("**Them (B):**\nMorning."))
            #expect(text.contains("**Me:**\nHello both."))
            let after = try Outbox.readMeta(from: slot.metaURL)
            #expect(after.deliveries == nil)
            #expect(after.previous_locations?["folder"] == "/x/a.md")
            #expect(after.transcription?.transcribed_at == Self.provenance.transcribed_at)
            #expect(after.transcription_failures == 2)
            #expect(try !TranscriptionJob.rename(slot: slot, changes: ["system:A": "Anna Berg"]))
            #expect(try TranscriptionJob.rename(slot: slot, changes: ["system:A": nil]))
            #expect(try Self.transcript(slot).contains("**Them (A):**"))
        }
    }

    @Test func resultsAreReadableByTheUserOnly() throws {
        try Self.withSlot { slot, meta in
            try TranscriptionJob.finish(slot: slot, meta: meta, micResults: [], systemResults: Self.results([Self.seg(0, 2, "Good morning.")]), provenance: Self.provenance)
            let mode = try FileManager.default.attributesOfItem(atPath: SlotResults.url(in: slot).path)[.posixPermissions] as? Int
            #expect(mode == 0o600)
            #expect(try FileManager.default.contentsOfDirectory(atPath: slot.dirURL.path).allSatisfy { !$0.hasPrefix(".results") })
        }
    }

    @Test func aRetranscriptionKeepsNamesOfVoicesThatSpeakAtTheSameTimes() throws {
        try Self.withSlot { slot, meta in
            func transcribe(_ first: String, _ second: String) throws {
                try TranscriptionJob.finish(
                    slot: slot, meta: meta, micResults: [],
                    systemResults: Self.results([Self.seg(0, 10, "The first speaker.", first), Self.seg(11, 20, "The second speaker.", second)]),
                    provenance: Self.provenance)
            }
            try transcribe("A", "B")
            let old = try #require(try SlotResults.read(slot))
            try TranscriptionJob.rename(slot: slot, changes: ["system:A": "Anna"])
            try transcribe("B", "A")
            let new = try #require(try SlotResults.read(slot))
            #expect(new.names == ["system:B": "Anna"])
            #expect(new.previousGeneration == old.generation)
            #expect(new.carried == ["system:A": "system:B", "system:B": "system:A"])
            #expect(try Self.transcript(slot).contains("**Anna:**\nThe first speaker."))
            // Keys of the old transcription mean other voices now.
            #expect(try !TranscriptionJob.rename(slot: slot, changes: ["system:A": "Wrong"], generation: old.generation))
            #expect(try !Self.transcript(slot).contains("Wrong"))
            // A queued name follows its voice there, once.
            try TranscriptionJob.rename(slot: slot, changes: ["system:B": "Bob"], generation: old.generation, followingCarried: true)
            #expect(try Self.transcript(slot).contains("**Bob:**\nThe second speaker."))
            #expect(try !TranscriptionJob.rename(slot: slot, changes: ["system:B": "Wrong"], generation: UUID(), followingCarried: true))
        }
    }

    @Test func aVoiceSplitInHalvesCarriesNoName() {
        let map = SlotResults.matchingVoices(
            ["system:A": [Self.seg(0, 10, "")], "mic:A": [Self.seg(0, 10, "")]],
            ["system:A": [Self.seg(0, 5, "")], "system:B": [Self.seg(5, 10, "")]])
        #expect(map.isEmpty)
    }

    @Test func aRenameWithoutResultsSaysSo() throws {
        try Self.withSlot { slot, _ in
            #expect(throws: TranscriptionJob.JobError.self) {
                try TranscriptionJob.rename(slot: slot, changes: ["system:A": "Anna"])
            }
        }
    }

    @Test func aTypedNameWinsOverTheCallWindow() {
        let meta = RecordingMeta(title: "Sync", started_at: Date(timeIntervalSince1970: 0), device: "mac", client_version: "1")
        let call = CallEvidence(me: nil, others: ["Bob Lee"], voiceNames: ["A": "Bob Lee", "~Cleo": "Cleo"], corrections: [:], captionFills: [])
        let labels = SpeakerLabels(meta: meta, micResults: [], roomOnMic: false, call: call, names: ["system:A": "Anna"])
        #expect(labels.system("A") == "Anna")
        #expect(labels.system("~Cleo") == "Cleo")
        #expect(labels.knownName("A") == "Bob Lee")
        #expect(labels.mic(nil) == "Me")
        let results = SlotResults(mic: [], system: Self.results([Self.seg(0, 20, "", "A"), Self.seg(20, 24, "", "A"), Self.seg(30, 31, "", "~Cleo")]),
                                  roomOnMic: false, call: call, names: ["system:A": "Anna"])
        let voices = results.voices(meta)
        #expect(voices.map(\.key) == ["system:A"])
        #expect(voices[0].label == "Bob Lee")
        #expect(voices[0].name == "Anna")
        #expect(voices[0].seconds == 24)
        #expect(voices[0].clipStart == 0 && voices[0].clipEnd == 8)
    }

    @Test func anInRoomMeetingNamesTheMicsVoices() {
        let meta = RecordingMeta(title: "Sync", started_at: Date(timeIntervalSince1970: 0), device: "mac", client_version: "1")
        let mic = Self.results([Self.seg(0, 5, "Shall we start?", "A"), Self.seg(6, 9, "Yes, go ahead.", "B")])
        let out = TranscriptBuilder.build(meta: meta, micResults: mic, systemResults: Self.results([Self.seg(1, 2, "Ping there", "A")]),
                                          roomOnMic: true, names: ["mic:A": "Anna", "system:A": "Never"])
        #expect(out.segments.map(\.speaker) == ["Anna", "System audio", "Speaker (B)"])
        // On a call the mic is the user, whatever letters it has.
        #expect(SlotResults(mic: mic, system: [], roomOnMic: false).voices(meta).isEmpty)
    }

    @Test func theInviteesAreOfferedFirstAndOnlyOffered() {
        var meta = RecordingMeta(title: "Sync", started_at: Date(timeIntervalSince1970: 0), device: "mac", client_version: "1")
        meta.attendees = [
            Attendee(name: "Me Myself", email: "Me@example.com"), Attendee(name: "Lind  Berg, Anna", email: "ab@example.com"),
            Attendee(name: nil, email: "bob.lee@example.com"), Attendee(name: "Room 4", email: "x@resource.calendar.google.com"),
        ]
        let call = CallEvidence(me: nil, others: ["bob lee", "Cleo"], voiceNames: [:], corrections: [:], captionFills: [])
        #expect(SpeakerSuggestions.names(meta: meta, call: call, people: ["Zoe", "Anna Lind Berg", "Adam"], owner: "me@example.com")
            == ["Anna Lind Berg", "Bob Lee", "Cleo", "Adam", "Zoe"])
        meta.attendees = nil
        #expect(SpeakerSuggestions.names(meta: meta, call: nil, people: ["Zoe", "Adam"], owner: nil) == ["Adam", "Zoe"])
    }

    @Test func anInviteesNameComesFromTheAddressOnlyWhenItShowsOne() {
        func name(_ name: String?, _ email: String?) -> String? { SpeakerSuggestions.name(Attendee(name: name, email: email)) }
        #expect(name(nil, "anna-lena.berg@example.com") == "Anna-Lena Berg")
        #expect(name("anna.berg@example.com", nil) == "Anna Berg")
        #expect(name("anna.berg@example.com", "anna.berg@example.com") == "Anna Berg")
        for email in ["aberg@example.com", "anna.berg2@example.com", "anna..berg@example.com", "anna.berg", ""] {
            #expect(name(nil, email) == nil, "\(email)")
        }
        #expect(name("Berg, Anna, PhD", nil) == "Berg, Anna, PhD")
        #expect(name("Berg,", nil) == "Berg,")
    }

    @Test func emptyNamesAreNoNames() {
        #expect(SpeakerName.clean(nil) == nil)
        #expect(SpeakerName.clean(" \n\u{0} ") == nil)
        #expect(SpeakerName.clean(String(repeating: "a", count: 300))?.count == 100)
    }

    /// Only what recordOutcome uses.
    struct FakeSink: TranscriptSink {
        let id = "fake"
        let displayName = "Fake"
        var isConfigured: Bool { true }
        func applies(to meta: RecordingMeta) -> Bool { true }
        func requiredFiles(slot: OutboxSlot) -> [URL] { [] }
        func deliver(slot: OutboxSlot, meta: RecordingMeta) async throws -> SinkDelivery { throw CancellationError() }
    }

    @Test func aDeliveryOfTheTranscriptBeforeARenameDoesNotCount() throws {
        try Self.withSlot { slot, meta in
            try TranscriptionJob.finish(slot: slot, meta: meta, micResults: [], systemResults: Self.results([Self.seg(0, 2, "Good morning.", "A")]), provenance: Self.provenance)
            let started = try Outbox.readMeta(from: slot.metaURL)
            try TranscriptionJob.rename(slot: slot, changes: ["system:A": "Anna"])
            // The new text has even been delivered; the old may land on top.
            try Outbox.mutateMeta(slot) { $0.recordDelivery(SinkDelivery(delivered_at: Date(), location: "new"), for: "fake") }
            SinkDispatcher.recordOutcome(.failure(CancellationError()), sink: FakeSink(), slot: slot, deliveredMeta: started)
            #expect(try Outbox.readMeta(from: slot.metaURL).deliveries?["fake"] != nil)
            #expect(try Outbox.readMeta(from: slot.metaURL).delivery_attempts?["fake"] == nil)
            SinkDispatcher.recordOutcome(.success(SinkDelivery(delivered_at: Date(), location: "old")), sink: FakeSink(), slot: slot, deliveredMeta: started)
            let after = try Outbox.readMeta(from: slot.metaURL)
            #expect(after.deliveries?["fake"] == nil && after.previous_locations?["fake"] == "old")
            SinkDispatcher.recordOutcome(.success(SinkDelivery(delivered_at: Date(), location: "now")), sink: FakeSink(), slot: slot, deliveredMeta: after)
            #expect(try Outbox.readMeta(from: slot.metaURL).deliveries?["fake"]?.location == "now")
        }
    }

    @Test func anInterruptedWriteIsFinished() throws {
        try Self.withSlot { slot, meta in
            try TranscriptionJob.finish(slot: slot, meta: meta, micResults: [], systemResults: Self.results([Self.seg(0, 2, "Good morning.", "A")]), provenance: Self.provenance)
            try Outbox.mutateMeta(slot) { $0.recordDelivery(SinkDelivery(delivered_at: Date(), location: "x"), for: "folder") }
            // A directory where transcript.md goes: the write stops after results.json.
            try FileManager.default.removeItem(at: slot.transcriptURL)
            try FileManager.default.createDirectory(at: slot.transcriptURL.appendingPathComponent("x"), withIntermediateDirectories: true)
            #expect(throws: (any Error).self) { try TranscriptionJob.rename(slot: slot, changes: ["system:A": "Anna"]) }
            var after = try Outbox.readMeta(from: slot.metaURL)
            #expect(after.pending_revision != nil && after.deliveries?["folder"] != nil)
            #expect(!SinkDispatcher.isReady(FakeSink(), slot: slot, meta: after))
            try FileManager.default.removeItem(at: slot.transcriptURL)
            try TranscriptionJob.finishInterruptedWrite(slot: slot)
            after = try Outbox.readMeta(from: slot.metaURL)
            #expect(after.pending_revision == nil && after.deliveries == nil)
            #expect(after.transcription?.model == "test")
            #expect(try Self.transcript(slot).contains("**Anna:**"))
            // Stopped before results.json changed: nothing to redo.
            try Outbox.mutateMeta(slot) {
                $0.pending_revision = UUID()
                $0.recordDelivery(SinkDelivery(delivered_at: Date(), location: "x"), for: "folder")
            }
            try TranscriptionJob.finishInterruptedWrite(slot: slot)
            after = try Outbox.readMeta(from: slot.metaURL)
            #expect(after.pending_revision == nil && after.deliveries?["folder"] != nil)
        }
    }

    @Test func unreadableResultsAreSetAsideNotOverwritten() throws {
        try Self.withSlot { slot, meta in
            try Data("damaged".utf8).write(to: SlotResults.url(in: slot))
            try TranscriptionJob.finish(slot: slot, meta: meta, micResults: [], systemResults: Self.results([Self.seg(0, 2, "Good morning.")]), provenance: Self.provenance)
            #expect(try SlotResults.read(slot) != nil)
            let aside = try #require(try FileManager.default.contentsOfDirectory(atPath: slot.dirURL.path).first { $0.hasPrefix("results-unreadable-") })
            #expect(try String(contentsOf: slot.dirURL.appendingPathComponent(aside), encoding: .utf8) == "damaged")
        }
    }

    @Test func lettersThatStartOverCannotBeNamed() throws {
        try Self.withSlot { slot, meta in
            func finish(_ parts: Int, engine: String) throws -> [String] {
                let part = STTResult(segments: [Self.seg(0, 20, "Good morning.", "A")], language: "en")
                try TranscriptionJob.finish(slot: slot, meta: meta, micResults: [], systemResults: Array(repeating: part, count: parts),
                                            provenance: TranscriptionProvenance(engine: engine, model: "test", transcribed_at: Date()))
                return try #require(try SlotResults.read(slot)).voices(meta).map(\.key)
            }
            let cloud = TranscriptionModel.Engine.openAI.rawValue
            let parts = try finish(2, engine: cloud), whole = try finish(1, engine: cloud)
            let local = try finish(2, engine: TranscriptionModel.Engine.whisperKit.rawValue)
            #expect(parts.isEmpty)
            #expect(whole == ["system:A"])
            #expect(local == ["system:A"])
            let call = CallEvidence(me: nil, others: ["Alice", "Bob"], voiceNames: ["A": "Alice", "~Bob": "Bob"], corrections: [:], captionFills: [])
            let part = STTResult(segments: [Self.seg(0, 20, "Good morning.", "A")], language: "en")
            let out = try TranscriptionJob.finish(
                slot: slot, meta: meta, micResults: [], systemResults: [part, part],
                provenance: TranscriptionProvenance(engine: cloud, model: "test", transcribed_at: Date()), call: call)
            #expect(out.segments.allSatisfy { $0.speaker == "Them (A)" })
            #expect(try SlotResults.read(slot)?.call?.voiceNames == ["~Bob": "Bob"])
        }
    }

    // MARK: From a diarization to samples

    static func heard(_ seconds: [(String, Double)]) -> Diarization {
        Diarization(turns: [], voices: seconds.map {
            DiarizedVoice(speaker: $0.0, seconds: $0.1, embedding: [1, 0], clipStart: 1, clipEnd: 4)
        })
    }

    @Test func samplesAreMadeForNameableVoicesWithEnoughSpeech() {
        let meta = RecordingMeta(title: "Sync", started_at: Date(timeIntervalSince1970: 0), device: "mac", client_version: "1")
        let results = SlotResults(mic: [], system: Self.results([Self.seg(0, 60, "", "A"), Self.seg(60, 70, "", "B")]), roomOnMic: false)
        let made = TranscriptionJob.samples(Self.heard([("A", 60), ("B", 10), ("C", 40)]), labelled: true, onMic: false,
                                            results: results, meta: meta, slug: "s")
        #expect(made.map(\.key) == ["system:A"])
        #expect(made.first?.generation == results.generation)
        #expect(made.first?.personID == nil)
    }

    @Test func anUnletteredStreamIsAVoiceOnlyWhenOneVoiceDominates() {
        let meta = RecordingMeta(title: "Sync", started_at: Date(timeIntervalSince1970: 0), device: "mac", client_version: "1")
        let results = SlotResults(mic: [], system: Self.results([Self.seg(0, 60, "")]), roomOnMic: false)
        func keys(_ voices: [(String, Double)]) -> [String?] {
            TranscriptionJob.samples(Self.heard(voices), labelled: false, onMic: false, results: results, meta: meta, slug: "s").map(\.key)
        }
        #expect(keys([("A", 95), ("B", 5)]) == ["system:"])
        #expect(keys([("A", 60), ("B", 40)]).isEmpty)
        #expect(keys([]).isEmpty)
    }

    @Test func diarizedVoicesAreUnitLengthWithTheirLongestTurn() {
        let voice = Diarizer.voice("A", turns: [SpeakerTurn(speaker: "A", start: 0, end: 2), SpeakerTurn(speaker: "A", start: 10, end: 30)],
                                   embedding: [3, 4])
        #expect(abs(voice.embedding[0] - 0.6) < 1e-6 && abs(voice.embedding[1] - 0.8) < 1e-6)
        #expect(voice.seconds == 22 && voice.clipStart == 10 && voice.clipEnd == 18)
        #expect(Diarizer.voice("A", turns: [], embedding: [0, 0]).embedding.isEmpty)
    }
}
