//
// Voices across recordings: the "same person?" questions and what the
// answers mean (Settings › Transcription › "Ask about voices across
// recordings"; RECOGNIZE_VOICES, default off). Plain values and rules here;
// VoiceStore keeps them encrypted.
//
// A sample is one voice of one recording (its voiceprint). Samples the user
// said are the same person share a person, who may not have a name yet.
// Nothing is linked or named automatically: a question is only ever asked,
// and only an answer or a typed name links samples. Names propagate to the
// transcripts through `names` (VoiceData.changes).
//
// When to ask, for two groups of samples:
//   - compare the nearest pair (no averaging: mixing microphones into one
//     average made later matches worse), from the same model, cosine
//     similarity ≥ askSimilarity, each with ≥ minSeconds of speech;
//   - never when they can't be one person: a voice of the same recording in
//     each, two different names, or an earlier "Different";
//   - never when someone known to be a different person than one side
//     comes within rivalMargin for the other. Only known-different groups
//     count: two unlinked recordings of one person always score alike.
// "Not sure" holds the question back until either side has a newer sample.
//

import Accelerate
import Foundation

struct VoiceSample: Codable, Sendable, Equatable, Identifiable {
    var id = UUID()
    var slug: String
    /// The transcription `key` belongs to (SlotResults.generation).
    var generation: UUID
    /// The voice's key there; nil when the current transcription has no
    /// voice that matches it.
    var key: String?
    var title: String
    var startedAt: Date
    /// What made the embedding; different models can't be compared.
    var model: String
    var seconds: Double
    /// Unit length.
    var embedding: [Float]
    var onMic: Bool
    var clipStart: Double
    var clipEnd: Double
    var createdAt = Date()
    var personID: UUID?
    /// From the calendar or the call window: offered, never applied.
    var suggestedName: String?
}

struct VoicePerson: Codable, Sendable, Equatable, Identifiable {
    var id = UUID()
    var name: String?
}

/// Two samples, in either order.
struct VoicePair: Codable, Sendable, Hashable {
    let a: UUID
    let b: UUID
    init(_ x: UUID, _ y: UUID) {
        (a, b) = x.uuidString < y.uuidString ? (x, y) : (y, x)
    }
}

struct VoiceQuestion: Sendable, Equatable {
    let a: VoiceSample
    let b: VoiceSample
    let similarity: Double
    /// Speech the answer would put a name or a link on.
    let unnamedSeconds: Double
}

enum VoiceAnswer: String, Codable, Sendable { case same, different, unsure }

struct VoiceData: Codable, Sendable, Equatable {
    static let askSimilarity = 0.5
    static let rivalMargin = 0.05
    static let minSeconds = 15.0

    /// Kept to choose a threshold for automatic naming later.
    struct Answer: Codable, Sendable, Equatable {
        var date: Date
        var answer: VoiceAnswer
        var similarity: Double
        var shorterSeconds: Double
    }
    struct PendingName: Codable, Sendable, Equatable {
        var target: Target
        var name: String?
    }
    struct Unsure: Codable, Sendable, Equatable {
        var pair: VoicePair
        var date: Date
    }

    var version = 1
    var samples: [VoiceSample] = []
    var people: [VoicePerson] = []
    var different: Set<VoicePair> = []
    var unsure: [Unsure] = []
    var answers: [Answer] = []
    /// How many people were forgotten.
    var forgets = 0
    /// Names not yet written to their transcripts; kept until they are.
    var pending: [PendingName] = []

    var isEmpty: Bool { samples.isEmpty && people.isEmpty && answers.isEmpty }

    func name(of sample: VoiceSample) -> String? { person(sample.personID)?.name }
    func person(_ id: UUID?) -> VoicePerson? { id.flatMap { id in people.first { $0.id == id } } }
    func samples(of person: UUID) -> [VoiceSample] { samples.filter { $0.personID == person } }

    // MARK: Questions

    static func similarity(_ a: VoiceSample, _ b: VoiceSample) -> Double? {
        guard a.model == b.model, a.embedding.count == b.embedding.count, !a.embedding.isEmpty else { return nil }
        return Double(vDSP.dot(a.embedding, b.embedding))
    }

    /// A person's samples, or one sample that has no person yet.
    private func groups() -> [[VoiceSample]] {
        var linked: [UUID: [VoiceSample]] = [:]
        var out: [[VoiceSample]] = []
        for s in samples {
            if let p = s.personID { linked[p, default: []].append(s) } else { out.append([s]) }
        }
        return out + linked.sorted { $0.key.uuidString < $1.key.uuidString }.map(\.value)
    }

    private func saidDifferent(_ x: [VoiceSample], _ y: [VoiceSample]) -> Bool {
        x.contains { a in y.contains { different.contains(VoicePair(a.id, $0.id)) } }
    }

    private func knownDifferent(_ x: [VoiceSample], _ y: [VoiceSample]) -> Bool {
        if !Set(x.map(\.slug)).isDisjoint(with: y.map(\.slug)) { return true }
        if let n = name(of: x[0]), let m = name(of: y[0]), n.caseInsensitiveCompare(m) != .orderedSame { return true }
        return saidDifferent(x, y)
    }

    private func heldBack(_ x: [VoiceSample], _ y: [VoiceSample]) -> Bool {
        let newest = (x + y).map(\.createdAt).max() ?? .distantPast
        return unsure.contains { u in
            u.date >= newest && x.contains { a in y.contains { VoicePair(a.id, $0.id) == u.pair } }
        }
    }

    /// What to ask, the answers that name most speech first.
    func questions() -> [VoiceQuestion] {
        let groups = groups().filter { $0.contains { $0.seconds >= Self.minSeconds } }
        let n = groups.count
        guard n >= 2 else { return [] }
        var best = [[VoiceQuestion?]](repeating: Array(repeating: nil, count: n), count: n)
        for i in 0..<n {
            for j in (i + 1)..<n {
                let unnamed = [groups[i], groups[j]].filter { name(of: $0[0]) == nil }.joined().reduce(0) { $0 + $1.seconds }
                for a in groups[i] where a.seconds >= Self.minSeconds {
                    for b in groups[j] where b.seconds >= Self.minSeconds {
                        guard let s = Self.similarity(a, b), s.isFinite, s > best[i][j]?.similarity ?? -2 else { continue }
                        best[i][j] = VoiceQuestion(a: a, b: b, similarity: s, unnamedSeconds: unnamed)
                    }
                }
                best[j][i] = best[i][j]
            }
        }
        var out: [VoiceQuestion] = []
        for i in 0..<n {
            for j in (i + 1)..<n {
                guard let q = best[i][j], q.similarity >= Self.askSimilarity,
                      name(of: q.a) == nil || name(of: q.b) == nil,
                      !knownDifferent(groups[i], groups[j]), !heldBack(groups[i], groups[j]) else { continue }
                let rival = (0..<n).contains { k in
                    guard k != i, k != j else { return false }
                    func close(_ side: Int, _ other: Int) -> Bool {
                        guard let s = best[side][k]?.similarity, s > q.similarity - Self.rivalMargin else { return false }
                        return knownDifferent(groups[k], groups[other])
                    }
                    return close(i, j) || close(j, i)
                }
                if !rival { out.append(q) }
            }
        }
        return out.sorted {
            if $0.unnamedSeconds != $1.unnamedSeconds { return $0.unnamedSeconds > $1.unnamedSeconds }
            return $0.similarity > $1.similarity
        }
    }

    // MARK: Answers and names

    /// `name`: for `same`, the person's name when neither side has one.
    mutating func answer(_ q: VoiceQuestion, _ answer: VoiceAnswer, name: String? = nil, now: Date = Date()) {
        guard let a = samples.first(where: { $0.id == q.a.id }), let b = samples.first(where: { $0.id == q.b.id }) else { return }
        answers.append(Answer(date: now, answer: answer, similarity: q.similarity, shorterSeconds: min(a.seconds, b.seconds)))
        switch answer {
        case .different: different.insert(VoicePair(a.id, b.id))
        case .unsure: unsure.append(Unsure(pair: VoicePair(a.id, b.id), date: now))
        case .same:
            let target = self.name(of: a) != nil ? a.personID : self.name(of: b) != nil ? b.personID : a.personID ?? b.personID
            let id = target ?? addPerson(nil)
            for s in [a, b] {
                if let p = s.personID { merge(p, into: id) } else { setPerson(id, of: s.id) }
            }
            if person(id)?.name == nil, let name = SpeakerName.clean(name) { setName(name, of: id) }
        }
        tidy()
    }

    /// The user named this voice in one recording, or took its name away.
    /// An unnamed group gets the name as a whole. A voice of someone with
    /// another name moves alone, without a "Different" on record: it may be
    /// a spelling fix, and giving both the same name later joins them.
    mutating func assign(_ sampleID: UUID, name: String?) {
        guard let sample = samples.first(where: { $0.id == sampleID }) else { return }
        let current = person(sample.personID)
        guard let name = SpeakerName.clean(name) else {
            if current?.name != nil { detach(sampleID) }
            return
        }
        if let current, current.name == nil || current.name?.caseInsensitiveCompare(name) == .orderedSame {
            setName(name, of: current.id)
        } else {
            setPerson(existing(name, besides: nil, fitting: [sample]) ?? addPerson(name), of: sampleID)
        }
        tidy()
    }

    /// Names a person. Someone else with that name becomes the same person,
    /// unless the user said they are different: then two people share it.
    mutating func setName(_ raw: String, of id: UUID) {
        guard let name = SpeakerName.clean(raw), let i = people.firstIndex(where: { $0.id == id }) else { return }
        people[i].name = name
        if let other = existing(name, besides: id, fitting: samples(of: id)) { merge(id, into: other) }
        tidy()
    }

    /// Takes one sample out of its person, and remembers that it isn't them.
    mutating func detach(_ sampleID: UUID) {
        guard let i = samples.firstIndex(where: { $0.id == sampleID }), let p = samples[i].personID else { return }
        samples[i].personID = nil
        for other in samples(of: p) { different.insert(VoicePair(sampleID, other.id)) }
        tidy()
    }

    /// Drops the "Different" and "Not sure" answers about a person, so a
    /// wrong one can be answered again.
    mutating func askAgain(about person: UUID) {
        let ids = Set(samples(of: person).map(\.id))
        different = different.filter { !ids.contains($0.a) && !ids.contains($0.b) }
        unsure.removeAll { ids.contains($0.pair.a) || ids.contains($0.pair.b) }
    }

    /// Deletes a person and their voiceprints. Names already in transcripts
    /// stay.
    mutating func forget(_ id: UUID) {
        samples.removeAll { $0.personID == id }
        people.removeAll { $0.id == id }
        forgets += 1
        tidy()
    }

    private mutating func addPerson(_ name: String?) -> UUID {
        let p = VoicePerson(name: name)
        people.append(p)
        return p.id
    }

    private func existing(_ name: String, besides id: UUID?, fitting group: [VoiceSample]) -> UUID? {
        people.first { p in
            p.id != id && p.name?.caseInsensitiveCompare(name) == .orderedSame && !saidDifferent(samples(of: p.id), group)
        }?.id
    }

    private mutating func setPerson(_ person: UUID, of sample: UUID) {
        if let i = samples.firstIndex(where: { $0.id == sample }) { samples[i].personID = person }
    }

    private mutating func merge(_ from: UUID, into target: UUID) {
        guard from != target else { return }
        for i in samples.indices where samples[i].personID == from { samples[i].personID = target }
        people.removeAll { $0.id == from }
    }

    /// Drops people without samples and pairs whose samples are gone.
    private mutating func tidy() {
        let ids = Set(samples.map(\.id)), used = Set(samples.compactMap(\.personID))
        people.removeAll { !used.contains($0.id) }
        different = different.filter { ids.contains($0.a) && ids.contains($0.b) }
        unsure.removeAll { !ids.contains($0.pair.a) || !ids.contains($0.pair.b) }
    }

    // MARK: Recordings

    /// After a recording is transcribed (again): its samples follow their
    /// voices to the new transcription's keys (`carried`), taking the new
    /// voiceprint when there is one. A sample whose voice isn't there any
    /// more keeps only its place with a named person.
    mutating func transcribed(slug: String, generation: UUID, previous: UUID?, carried: [String: String], new: [VoiceSample]) {
        var fresh = new
        for i in samples.indices where samples[i].slug == slug {
            let key = samples[i].generation == previous ? samples[i].key.flatMap { carried[$0] } : nil
            samples[i].generation = generation
            samples[i].key = key
            if let key, let n = fresh.firstIndex(where: { $0.key == key }) {
                var sample = fresh.remove(at: n)
                sample.id = samples[i].id
                sample.personID = samples[i].personID
                samples[i] = sample
            }
        }
        let named = Set(people.filter { $0.name != nil }.map(\.id))
        remove { $0.slug == slug && $0.key == nil && !($0.personID.map(named.contains) ?? false) }
        samples += fresh
        tidy()
    }

    /// Samples nobody has named go when their recording's audio does.
    mutating func prune(hasAudio: (String) -> Bool) {
        let named = Set(people.filter { $0.name != nil }.map(\.id))
        var audio: [String: Bool] = [:]
        for s in samples where audio[s.slug] == nil { audio[s.slug] = hasAudio(s.slug) }
        remove { s in !(s.personID.map(named.contains) ?? false) && audio[s.slug] != true }
        tidy()
    }

    /// Removes samples one by one; what was said about one ("Different",
    /// "Not sure") stays true of the rest of its group.
    private mutating func remove(where gone: (VoiceSample) -> Bool) {
        for s in samples.filter(gone) {
            samples.removeAll { $0.id == s.id }
            guard let p = s.personID else { continue }
            let mates = samples(of: p).map(\.id)
            for pair in different where pair.a == s.id || pair.b == s.id {
                let other = pair.a == s.id ? pair.b : pair.a
                for mate in mates where mate != other { different.insert(VoicePair(mate, other)) }
            }
            for u in unsure where u.pair.a == s.id || u.pair.b == s.id {
                let other = u.pair.a == s.id ? u.pair.b : u.pair.a
                for mate in mates where mate != other { unsure.append(Unsure(pair: VoicePair(mate, other), date: u.date)) }
            }
        }
    }

    /// Makes a change and queues the transcript names it changes.
    mutating func changeNames(_ body: (inout VoiceData) -> Void) {
        let before = self
        body(&self)
        // An undo puts the names back through `changes`, not by bringing
        // back an old queue.
        pending = before.pending
        for (target, name) in Self.changes(from: before, to: self) {
            pending.removeAll { $0.target == target }
            pending.append(PendingName(target: target, name: name))
        }
    }

    /// One voice of one transcription.
    struct Target: Codable, Hashable, Sendable {
        let slug: String
        let generation: UUID
        let key: String
    }

    /// The transcript names that differ between two states: voice → its
    /// name now (nil: none). Forgotten samples aren't in `after`, so their
    /// transcripts keep the name.
    static func changes(from before: VoiceData, to after: VoiceData) -> [Target: String?] {
        let old = Dictionary(uniqueKeysWithValues: before.samples.map { ($0.id, before.name(of: $0)) })
        var out: [Target: String?] = [:]
        for s in after.samples {
            guard let key = s.key, let was = old[s.id] else { continue }
            let now = after.name(of: s)
            if now != was { out.updateValue(now, forKey: Target(slug: s.slug, generation: s.generation, key: key)) }
        }
        return out
    }
}
