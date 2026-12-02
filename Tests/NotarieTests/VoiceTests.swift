import Foundation
import Synchronization
import Testing
@testable import Notarie

@Suite struct VoiceTests {
    /// A voice at an angle: two are cos(difference) alike.
    static func sample(_ slug: String, _ degrees: Double, seconds: Double = 60, key: String = "system:A",
                       model: String = "m", created: Double = 0) -> VoiceSample {
        let r = degrees * .pi / 180
        return VoiceSample(slug: slug, generation: UUID(), key: key, title: slug, startedAt: Date(timeIntervalSince1970: 0),
                           model: model, seconds: seconds, embedding: [Float(cos(r)), Float(sin(r))], onMic: false,
                           clipStart: 0, clipEnd: 5, createdAt: Date(timeIntervalSince1970: created))
    }

    static func data(_ samples: VoiceSample...) -> VoiceData { VoiceData(samples: samples) }

    static func name(_ data: VoiceData, _ sample: VoiceSample) -> String? {
        data.samples.first { $0.id == sample.id }.flatMap { data.name(of: $0) }
    }

    @Test func asksAboutSimilarVoicesOfDifferentRecordings() throws {
        let a = Self.sample("one", 0), b = Self.sample("two", 30)
        let q = try #require(Self.data(a, b).questions().first)
        #expect(Set([q.a.id, q.b.id]) == [a.id, b.id])
        #expect(abs(q.similarity - 0.866) < 0.001)
        #expect(q.unnamedSeconds == 120)
    }

    @Test func doesNotAskWhenItCannotCompare() {
        #expect(Self.data(Self.sample("one", 0), Self.sample("one", 1, key: "system:B")).questions().isEmpty, "one recording")
        #expect(Self.data(Self.sample("one", 0), Self.sample("two", 61)).questions().isEmpty, "not alike")
        #expect(Self.data(Self.sample("one", 0), Self.sample("two", 1, seconds: 14)).questions().isEmpty, "too short")
        #expect(Self.data(Self.sample("one", 0), Self.sample("two", 1, model: "other")).questions().isEmpty, "other model")
    }

    @Test func unlinkedRecordingsOfOnePersonDoNotBlockEachOther() {
        #expect(Self.data(Self.sample("one", 0), Self.sample("two", 1), Self.sample("three", 2)).questions().count == 3)
    }

    @Test func aKnownDifferentVoiceThatIsAsCloseBlocksTheQuestion() {
        // "two" has two voices, both close to "one": a tie.
        #expect(Self.data(Self.sample("one", 0), Self.sample("two", 10), Self.sample("two", -11, key: "system:B")).questions().isEmpty)
        // A clear lead: only the closer one is asked about.
        let near = Self.sample("two", 5), far = Self.sample("two", -40, key: "system:B")
        let asked = Self.data(Self.sample("one", 0), near, far).questions()
        #expect(asked.count == 1 && [asked[0].a.id, asked[0].b.id].contains(near.id))
    }

    @Test func sameLinksBeforeThereIsANameAndTheNameReachesBoth() throws {
        let a = Self.sample("one", 0), b = Self.sample("two", 10)
        var d = Self.data(a, b)
        d.answer(try #require(d.questions().first), .same, name: "  ")
        #expect(d.people.count == 1 && d.people[0].name == nil)
        #expect(d.questions().isEmpty)
        let before = d
        d.assign(a.id, name: "Anna")
        #expect(Self.name(d, b) == "Anna")
        let changes = VoiceData.changes(from: before, to: d)
        #expect(changes.count == 2 && changes.values.allSatisfy { $0 == "Anna" })
        #expect(d.answers.count == 1 && d.answers[0].answer == .same)
    }

    @Test func sameTakesTheNamedSidesNameAndAsksAboutTheMostSpeechFirst() throws {
        let anna = Self.sample("one", 0), b = Self.sample("two", 10, seconds: 20), c = Self.sample("three", 12, seconds: 300)
        var d = Self.data(anna, b, c)
        d.assign(anna.id, name: "Anna")
        let q = try #require(d.questions().first { [$0.a.id, $0.b.id].contains(anna.id) })
        #expect([q.a.id, q.b.id].contains(c.id))
        d.answer(q, .same, name: "Ignored")
        #expect(Self.name(d, c) == "Anna" && d.people.count == 1)
    }

    @Test func differentIsRememberedForTheWholeGroup() throws {
        let a = Self.sample("one", 0), b = Self.sample("two", 10), c = Self.sample("three", 5)
        var d = Self.data(a, b, c)
        func question(_ x: VoiceSample, _ y: VoiceSample) -> VoiceQuestion? {
            d.questions().first { VoicePair($0.a.id, $0.b.id) == VoicePair(x.id, y.id) }
        }
        d.answer(try #require(question(a, b)), .different)
        #expect(question(a, b) == nil)
        // c is as close to a as to b, who differ: no telling whose it is.
        #expect(d.questions().isEmpty)
        // Typing one name for both keeps them apart: two people share it.
        d.assign(a.id, name: "Anna")
        d.assign(b.id, name: "anna")
        #expect(d.people.count == 2)
        // Until the answer is taken back.
        d.askAgain(about: try #require(d.samples.first { $0.id == a.id }?.personID))
        d.assign(b.id, name: "Anna")
        #expect(d.different.isEmpty)
        let id = try #require(d.samples.first { $0.id == b.id }?.personID)
        d.setName("Anna", of: id)
        #expect(d.people.count == 1)
    }

    @Test func notSureWaitsForANewerSample() throws {
        var d = Self.data(Self.sample("one", 0), Self.sample("two", 10))
        d.answer(try #require(d.questions().first), .unsure, now: Date(timeIntervalSince1970: 50))
        #expect(d.questions().isEmpty)
        for i in d.samples.indices where d.samples[i].slug == "two" { d.samples[i].createdAt = Date(timeIntervalSince1970: 60) }
        #expect(d.questions().count == 1)
    }

    @Test func aSpellingFixInOneRecordingCanBeJoinedAgain() {
        let a = Self.sample("one", 0), b = Self.sample("two", 5)
        var d = Self.data(a, b)
        d.assign(a.id, name: "Ana")
        d.assign(b.id, name: "Ana")
        #expect(d.people.count == 1)
        d.assign(a.id, name: "Anna")
        #expect(Self.name(d, a) == "Anna" && Self.name(d, b) == "Ana" && d.different.isEmpty)
        d.assign(b.id, name: "Anna")
        #expect(d.people.count == 1 && Self.name(d, b) == "Anna")
    }

    @Test func removingANameDetachesTheVoiceForGood() {
        let a = Self.sample("one", 0), b = Self.sample("two", 5)
        var d = Self.data(a, b)
        d.assign(a.id, name: "Anna")
        d.assign(b.id, name: "Anna")
        let before = d
        d.assign(b.id, name: nil)
        #expect(Self.name(d, b) == nil && Self.name(d, a) == "Anna")
        #expect(d.questions().isEmpty)
        #expect(VoiceData.changes(from: before, to: d).values.map { $0 } == [nil])
    }

    @Test func forgettingDeletesTheVoiceprintsButLeavesTranscriptsAlone() throws {
        let a = Self.sample("one", 0), b = Self.sample("two", 70)
        var d = Self.data(a, b)
        d.assign(a.id, name: "Anna")
        let before = d
        d.forget(try #require(d.people.first?.id))
        #expect(d.samples == [b] && d.people.isEmpty)
        #expect(VoiceData.changes(from: before, to: d).isEmpty)
    }

    @Test func aRetranscriptionMovesSamplesToTheirNewKeys() throws {
        let g1 = UUID(), g2 = UUID()
        var a = Self.sample("one", 0), b = Self.sample("one", 60, key: "system:B")
        a.generation = g1
        b.generation = g1
        var d = Self.data(a, b)
        d.assign(a.id, name: "Anna")
        var fresh = Self.sample("one", 3, key: "system:B")
        fresh.generation = g2
        d.transcribed(slug: "one", generation: g2, previous: g1, carried: ["system:A": "system:B"], new: [fresh])
        let kept = try #require(d.samples.first)
        #expect(d.samples.count == 1, "the unnamed voice without a counterpart goes")
        #expect(kept.id == a.id && kept.key == "system:B" && kept.embedding == fresh.embedding && d.name(of: kept) == "Anna")
        // A transcription missed in between (made by a command-line tool):
        // the key can't be trusted, so it names nothing.
        d.transcribed(slug: "one", generation: UUID(), previous: UUID(), carried: ["system:B": "system:A"], new: [])
        #expect(d.samples.first?.key == nil && d.samples.first.flatMap { d.name(of: $0) } == "Anna")
        let before = d
        d.setName("Anna Berg", of: try #require(d.people.first?.id))
        #expect(VoiceData.changes(from: before, to: d).isEmpty)
    }

    @Test func unnamedVoicesGoWithTheirAudio() {
        let a = Self.sample("one", 0), b = Self.sample("two", 70), c = Self.sample("three", 140)
        var d = Self.data(a, b, c)
        d.assign(a.id, name: "Anna")
        d.prune { $0 == "three" }
        #expect(Set(d.samples.map(\.id)) == [a.id, c.id])
    }

    @Test func differentOutlivesTheSampleItWasSaidAbout() throws {
        let a1 = Self.sample("one", 0), a2 = Self.sample("two", 40), b = Self.sample("three", -15)
        var d = Self.data(a1, a2, b)
        func question(_ x: VoiceSample, _ y: VoiceSample) throws -> VoiceQuestion {
            try #require(d.questions().first { VoicePair($0.a.id, $0.b.id) == VoicePair(x.id, y.id) })
        }
        d.answer(try question(a1, a2), .same)
        d.answer(try question(a1, b), .different)
        d.prune { $0 != "one" }
        #expect(d.samples.count == 2)
        #expect(d.different == [VoicePair(a2.id, b.id)])
        #expect(d.questions().isEmpty)
    }

    @Test func changedNamesAreQueuedAndAnUndoPutsThemBack() throws {
        let a = Self.sample("one", 0)
        var d = Self.data(a)
        let start = d
        d.changeNames { $0.assign(a.id, name: "Anna") }
        #expect(d.pending.map(\.name) == ["Anna"])
        // Not written yet: the undo replaces it.
        d.changeNames { $0 = start }
        #expect(d.pending.count == 1 && d.pending[0].name == nil && d.pending[0].target.slug == "one")
    }

    // MARK: Store

    final class FakeKey: Sendable {
        let value = Mutex<String?>(nil)
        var key: VoiceKey {
            VoiceKey(get: { self.value.withLock { $0 } }, set: { v in self.value.withLock { $0 = v } },
                     delete: { self.value.withLock { $0 = nil } })
        }
    }

    static func withStore(_ body: (URL, FakeKey) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("voices-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir.appendingPathComponent("voices.enc"), FakeKey())
    }

    @Test func theStoreIsEncryptedPrivateAndOutOfBackups() throws {
        try Self.withStore { url, key in
            let store = VoiceStore(url: url, key: key.key)
            try store.update { _ in }
            #expect(!store.exists && key.value.withLock { $0 } == nil, "reading creates nothing")
            let a = Self.sample("secret-meeting", 0)
            try store.update { $0.samples = [a]; $0.assign(a.id, name: "Anna Berg") }
            let raw = try Data(contentsOf: url)
            #expect(raw.range(of: Data("Anna".utf8)) == nil && raw.range(of: Data("secret-meeting".utf8)) == nil)
            #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o600)
            #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
            #expect(try VoiceStore(url: url, key: key.key).read().people.map(\.name) == ["Anna Berg"])
            // Still so after the file is replaced.
            try store.update { $0.assign(a.id, name: "Anna B") }
            #expect(try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        }
    }

    @Test func aStoreThatCannotBeOpenedIsNeverReplaced() throws {
        try Self.withStore { url, key in
            try VoiceStore(url: url, key: key.key).update { $0.samples = [Self.sample("one", 0)] }
            let raw = try Data(contentsOf: url)
            let secret = key.value.withLock { $0 }
            for wrong in [nil, Data(repeating: 1, count: 32).base64EncodedString()] {
                key.value.withLock { $0 = wrong }
                let store = VoiceStore(url: url, key: key.key)
                #expect(throws: VoiceStoreError.self) { try store.update { $0.samples = [] } }
                #expect(try Data(contentsOf: url) == raw)
                #expect(key.value.withLock { $0 } == wrong)
            }
            key.value.withLock { $0 = secret }
            let store = VoiceStore(url: url, key: key.key)
            #expect(try store.read().samples.count == 1)
            try store.forgetAll()
            #expect(try !store.exists && key.value.withLock { $0 } == nil && store.read().isEmpty)
        }
    }

    @Test func aJobRunningWhileSomeoneIsForgottenStoresNoVoices() throws {
        try Self.withStore { url, key in
            let store = VoiceStore(url: url, key: key.key)
            let results = SlotResults(mic: [], system: [], roomOnMic: false)
            let new = Self.sample("job", 0)
            var consent = try #require(store.consent())
            try store.update { $0.samples = [Self.sample("one", 0)] }
            try store.forgetAll()
            try store.transcribed(slug: "job", results: results, new: [new], consent: consent)
            #expect(!store.exists && key.value.withLock { $0 } == nil)

            consent = try #require(store.consent())
            let a = Self.sample("one", 90)
            try store.update { $0.samples = [a]; $0.assign(a.id, name: "Anna") }
            try store.update { data in if let id = data.people.first?.id { data.forget(id) } }
            try store.transcribed(slug: "job", results: results, new: [new], consent: consent)
            #expect(try store.read().samples.isEmpty)
            try store.transcribed(slug: "job", results: results, new: [new], consent: nil)
            #expect(try store.read().samples.isEmpty)
            try store.transcribed(slug: "job", results: results, new: [new], consent: store.consent())
            #expect(try store.read().samples.count == 1)
        }
    }

    @Test func questionsFollowTheData() throws {
        try Self.withStore { url, key in
            let store = VoiceStore(url: url, key: key.key)
            #expect(try store.questions().isEmpty)
            try store.update { $0.samples = [Self.sample("one", 0), Self.sample("two", 5)] }
            let q = try #require(try store.questions().first)
            try store.update { $0.answer(q, .different) }
            #expect(try store.questions().isEmpty)
        }
    }
}
