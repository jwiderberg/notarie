//
// What a transcript was built from, kept per recording as results.json: the
// speech-to-text segments with their voices, the call window's evidence, and
// the names the user gave the voices. Renaming a speaker rebuilds the
// transcript from it (TranscriptionJob.rename) without transcribing again.
//
// A voice is addressed by a key: the stream and the voice's letter there
// ("system:A", "mic:B"), or "system:" for a stream with one unlettered
// voice. Letters change with every transcription, so each one gets a new
// `generation`; a re-transcription carries the names over to the voices that
// speak at the same times (`carried`), and anything that stored a key
// elsewhere must check the generation before using it.
//

import Foundation

enum SpeakerKey {
    static func mic(_ id: String?) -> String { "mic:" + clean(id) }
    static func system(_ id: String?) -> String { "system:" + clean(id) }
    static func isMic(_ key: String) -> Bool { key.hasPrefix("mic:") }

    private static func clean(_ id: String?) -> String {
        id?.trimmingCharacters(in: .whitespaces) ?? ""
    }
}

/// A typed speaker name becomes a label line in the transcript ("**Name:**"):
/// one line, at most 100 characters. nil when there is nothing in it.
enum SpeakerName {
    static func clean(_ raw: String?) -> String? {
        let blank = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        guard let trimmed = raw?.trimmingCharacters(in: blank), !trimmed.isEmpty else { return nil }
        return String(Outbox.normalizeTitle(trimmed).prefix(100)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The names the Recordings window offers for a recording's speakers. Only offered: an
/// invite says who was asked, not who spoke, and never which voice is whose.
enum SpeakerSuggestions {
    /// The invite's attendees first (the recording's event's, then those of
    /// `invites`), then the people the call window showed, then people named
    /// before; each name once, the user left out.
    static func names(meta: RecordingMeta, invites: [CalendarInvite] = [], call: CallEvidence?,
                      people: [String], owner: String?) -> [String] {
        // One entry per address; one with a name beats one without.
        var attendees: [Attendee] = []
        for attendee in (meta.attendees ?? []) + invites.flatMap(\.attendees) {
            if let email = attendee.email?.lowercased(), let i = attendees.firstIndex(where: { $0.email?.lowercased() == email }) {
                let known = attendees[i].name ?? ""
                if SpeakerName.clean(known) == nil || known.contains("@") { attendees[i].name = attendee.name ?? attendees[i].name }
            } else {
                attendees.append(attendee)
            }
        }
        let invited = attendees
            .filter { owner == nil || $0.email?.lowercased() != owner?.lowercased() }
            .compactMap(name)
        let known = people.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var seen = Set<String>()
        return (invited + (call?.others ?? []) + known).filter { seen.insert($0.lowercased()).inserted }
    }

    /// "Berg, Anna" → "Anna Berg"; anything else as it is.
    static func firstNameFirst(_ name: String) -> String {
        let parts = name.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }) else { return name }
        return "\(parts[1]) \(parts[0])"
    }

    /// An attendee's name. "Berg, Anna" (Outlook's order) becomes "Anna
    /// Berg". Without a name, anna.berg@… gives "Anna Berg"; other addresses
    /// don't say where the name splits and give nothing. Nor do rooms.
    static func name(_ attendee: Attendee) -> String? {
        let email = attendee.email?.lowercased() ?? ""
        if email.hasSuffix(".calendar.google.com") { return nil }
        if let name = SpeakerName.clean(attendee.name), !name.contains("@") {
            return firstNameFirst(name)
        }
        // Some calendars put the address in the name.
        let address = email.isEmpty ? attendee.name?.lowercased() ?? "" : email
        guard let local = address.split(separator: "@").first, address.contains("@") else { return nil }
        let words = local.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(words.count),
              words.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0 == "-" } }) else { return nil }
        return SpeakerName.clean(words.map { $0.capitalized }.joined(separator: " "))
    }
}

/// Who each segment is shown as. First match wins for the system stream:
/// "System audio" in an in-room meeting, a name the user gave the voice, the
/// other attendee of a calendar 1:1, the name the call window gave the
/// voice, the one other person in the call window, the voice's letter.
struct SpeakerLabels {
    let names: [String: String]
    private let roomOnMic: Bool
    private let roomVoices: Bool
    private let singleStream: Bool
    private let invitee: String?
    private let voiceNames: [String: String]
    private let onScreen: String?

    init(meta: RecordingMeta, micResults: [STTResult], roomOnMic: Bool, call: CallEvidence?, names: [String: String]) {
        self.names = names
        self.roomOnMic = roomOnMic
        roomVoices = roomOnMic && TranscriptBuilder.distinctSpeakers(micResults).count >= 2
        singleStream = meta.isSingleStream
        // 1:1 meetings: if exactly one attendee isn't the operator, the
        // system stream IS that person (no voice-ID needed). Meetings with
        // more people keep "Them (A)".
        invitee = singleStream ? nil : TranscriptBuilder.soleOtherAttendeeName(meta.attendees)
        voiceNames = call?.voiceNames ?? [:]
        // The call window's roster: one other person on screen names the
        // whole stream, like a 1:1 invite does (the invite wins).
        let unnamed = voiceNames.keys.allSatisfy { $0.hasPrefix(CallEvidenceBuilder.captionSpeakerPrefix) }
        onScreen = !singleStream && unnamed ? call?.soleOther : nil
    }

    /// The key of a mic segment's voice; nil when the mic is just "Me".
    func micKey(_ id: String?) -> String? {
        guard roomVoices, let id, !id.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return SpeakerKey.mic(id)
    }

    /// The key of a system segment's voice; nil for a notification in an
    /// in-room meeting and for a caption line (it carries its own name).
    func systemKey(_ id: String?) -> String? {
        if roomOnMic || id?.hasPrefix(CallEvidenceBuilder.captionSpeakerPrefix) == true { return nil }
        return SpeakerKey.system(id)
    }

    func mic(_ id: String?) -> String {
        guard let key = micKey(id), let id else { return "Me" }
        return names[key] ?? "Speaker (\(id.trimmingCharacters(in: .whitespaces)))"
    }

    func system(_ id: String?) -> String {
        if roomOnMic { return "System audio" }
        if let key = systemKey(id), let name = names[key] { return name }
        if let known = knownName(id) { return known }
        // Them would be wrong for a voice memo or an imported file: that
        // one stream includes the operator.
        let label = singleStream ? "Speaker" : "Them"
        guard let id = id?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return label }
        return "\(label) (\(id))"
    }

    /// The name the calendar or the call window gives a system voice.
    func knownName(_ id: String?) -> String? {
        if let invitee { return invitee }
        if let id = id?.trimmingCharacters(in: .whitespaces), let name = voiceNames[id] { return name }
        return onScreen
    }
}

struct SlotResults: Codable, Sendable {
    /// A voice of the recording, as the Recordings window shows it.
    struct Voice: Sendable, Equatable {
        let key: String
        /// What the transcript says without a name from the user.
        let label: String
        /// The name the user gave it.
        let name: String?
        /// The name the calendar or the call window gives it.
        let knownName: String?
        let seconds: Float
        /// The first `maxClipSeconds` of its wordiest segment, in its own
        /// file's time: what is played when the audio can't say better.
        let clipStart: Float
        let clipEnd: Float
        /// Where its speech is to be looked for (VoiceClip.swift).
        let places: [VoiceClip.Place]

        var suggestedName: String? { name ?? knownName }
    }

    static let fileName = "results.json"
    static let maxClipSeconds: Float = 8

    var version = 1
    var generation = UUID()
    /// The write that made the files beside it (RecordingMeta.transcript_revision).
    var revision = UUID()
    /// How it was transcribed.
    var provenance: TranscriptionProvenance?
    /// The speaker letters start over in each result (the cloud engine, a
    /// long file sent in parts): one letter may be several people, so its
    /// voices can't be named.
    var lettersRestart = false
    var mic: [STTResult]
    var system: [STTResult]
    var roomOnMic: Bool
    var call: CallEvidence?
    /// Voice key → the name the user gave it.
    var names: [String: String] = [:]
    /// After a re-transcription: the generation it replaced, and its voice
    /// keys' counterparts here.
    var previousGeneration: UUID?
    var carried: [String: String]?

    static func url(in slot: OutboxSlot) -> URL { slot.dirURL.appendingPathComponent(fileName) }

    /// nil when there is none (a transcript from before it was kept).
    static func read(_ slot: OutboxSlot) throws -> SlotResults? {
        let url = url(in: slot)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(SlotResults.self, from: Data(contentsOf: url))
    }

    /// Moves a file that can't be read out of the way, so the recording can
    /// be transcribed again without losing what may be recoverable.
    static func setAside(_ slot: OutboxSlot) throws {
        try FileManager.default.moveItem(
            at: url(in: slot), to: slot.dirURL.appendingPathComponent("results-unreadable-\(UUID().uuidString).json"))
    }

    func write(to slot: OutboxSlot) throws {
        try PrivateFile.write(JSONEncoder().encode(self), to: Self.url(in: slot))
    }

    func labels(_ meta: RecordingMeta, names: [String: String]) -> SpeakerLabels {
        SpeakerLabels(meta: meta, micResults: mic, roomOnMic: roomOnMic, call: call, names: names)
    }

    /// The voices a name can be given to, most speech first.
    func voices(_ meta: RecordingMeta) -> [Voice] {
        let labels = labels(meta, names: [:])
        return segmentsByKey(meta).map { key, list in
            let places = VoiceClip.places(list)
            let first = places.first ?? VoiceClip.Place(start: Double(list[0].start), end: Double(list[0].end))
            let id = list[0].speaker
            let isMic = SpeakerKey.isMic(key)
            return Voice(
                key: key, label: isMic ? labels.mic(id) : labels.system(id), name: names[key],
                knownName: isMic ? nil : labels.knownName(id),
                seconds: list.reduce(0) { $0 + max(0, $1.end - $1.start) },
                clipStart: Float(first.start), clipEnd: Float(min(first.end, first.start + Double(Self.maxClipSeconds))),
                places: places)
        }
        .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.key < $1.key }
    }

    /// Takes over the names of the transcription this one replaces.
    mutating func carryNames(from old: SlotResults, meta: RecordingMeta) {
        let map = Self.matchingVoices(old.segmentsByKey(meta), segmentsByKey(meta))
        previousGeneration = old.generation
        carried = map
        for (oldKey, name) in old.names {
            if let key = map[oldKey] { names[key] = name }
        }
    }

    private func segmentsByKey(_ meta: RecordingMeta) -> [String: [STTSegment]] {
        guard !lettersRestart else { return [:] }
        let labels = labels(meta, names: [:])
        var out: [String: [STTSegment]] = [:]
        for s in mic.flatMap(\.segments) { if let key = labels.micKey(s.speaker) { out[key, default: []].append(s) } }
        for s in system.flatMap(\.segments) { if let key = labels.systemKey(s.speaker) { out[key, default: []].append(s) } }
        return out
    }

    /// Old key → new key for voices of one stream that speak at the same
    /// times: more than half of the old voice's speech is the new voice's,
    /// and the other way round, so the pairs can't overlap.
    static func matchingVoices(_ old: [String: [STTSegment]], _ new: [String: [STTSegment]]) -> [String: String] {
        func total(_ list: [STTSegment]) -> Float { list.reduce(0) { $0 + max(0, $1.end - $1.start) } }
        var map: [String: String] = [:]
        for (oldKey, a) in old {
            for (newKey, b) in new where SpeakerKey.isMic(oldKey) == SpeakerKey.isMic(newKey) {
                var shared: Float = 0
                for x in a { for y in b { shared += max(0, min(x.end, y.end) - max(x.start, y.start)) } }
                if shared > total(a) / 2, shared > total(b) / 2 { map[oldKey] = newKey }
            }
        }
        return map
    }
}

/// Files only this user may read, replaced whole.
enum PrivateFile {
    static func write(_ data: Data, to url: URL, excludeFromBackup: Bool = false) throws {
        let fm = FileManager.default
        var temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        do {
            if excludeFromBackup {
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try temp.setResourceValues(values)
            }
            guard rename(temp.path, url.path) == 0 else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }
}
