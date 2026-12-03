//
// The JSON file written next to each Markdown transcript when
// "Also write a JSON file" is on (Settings › General, TRANSCRIPT_JSON).
// It is for scripts and other tools: the same meeting as the Markdown file,
// plus what the Markdown leaves out (timed segments, the guests' email
// addresses, the transcription engine).
//
// Format "notarie-transcript", version 1. Keys never change meaning within
// a version; new keys may be added. Times are ISO 8601 in UTC, segment
// times are seconds from the start of the recording.
//
//   format, version          "notarie-transcript", 1
//   markdown_file            the Markdown file's name, in the same folder
//   source                   "meeting"
//   title, started_at, ended_at
//   calendar_event_id        "ext:" + 32 hex digits, or null
//   calendar_event_url       or null
//   attendees                [{name, email}] from the invite (may be empty)
//   location, notes          only with full meeting details on, else null
//   languages_detected       [{code, fraction}]
//   device, client_version
//   transcription            {engine, model, transcribed_at} or null
//   transcript_segments      [{speaker, start, end, text, language}]
//
// The segments are the ones the Markdown was built from, so speaker labels
// match it. A transcript written before this existed has its segments
// rebuilt from results.json; one older still gets an empty list.
//

import Foundation

struct TranscriptJSON: Codable, Equatable {
    static let formatName = "notarie-transcript"
    static let currentVersion = 1
    /// The slot file holding the segments of the current transcript.
    static let segmentsFileName = "segments.json"

    struct Person: Codable, Equatable {
        var name: String?
        var email: String?
    }
    struct Language: Codable, Equatable {
        var code: String
        var fraction: Double
    }
    struct Transcription: Codable, Equatable {
        var engine: String
        var model: String
        var transcribed_at: Date
    }
    struct Segment: Codable, Equatable {
        var speaker: String
        var start: Float
        var end: Float
        var text: String
        var language: String
    }

    var format: String = formatName
    var version: Int = currentVersion
    var markdown_file: String
    var source: String
    var title: String
    var started_at: Date
    var ended_at: Date?
    var calendar_event_id: String?
    var calendar_event_url: String?
    var attendees: [Person]
    var location: String?
    var notes: String?
    var languages_detected: [Language]
    var device: String
    var client_version: String
    var transcription: Transcription?
    var transcript_segments: [Segment]

    init(meta: RecordingMeta, segments: [TranscriptSegment], markdownFile: String, fullDetails: Bool) {
        markdown_file = markdownFile
        source = meta.source
        title = meta.title
        started_at = meta.started_at
        ended_at = meta.ended_at
        calendar_event_id = meta.calendar_event_id
        calendar_event_url = meta.calendar_event_url
        attendees = (meta.attendees ?? []).map { Person(name: $0.name, email: $0.email) }
        location = fullDetails ? meta.calendar_location : nil
        notes = fullDetails ? meta.calendar_notes : nil
        languages_detected = (meta.languages_detected ?? []).map { Language(code: $0.code, fraction: $0.fraction) }
        device = meta.device
        client_version = meta.client_version
        transcription = meta.transcription.map {
            Transcription(engine: $0.engine, model: $0.model, transcribed_at: $0.transcribed_at)
        }
        transcript_segments = segments.map {
            Segment(speaker: $0.speaker, start: $0.start, end: $0.end, text: $0.text, language: $0.language)
        }
    }

    func encoded() throws -> Data {
        var data = try Self.encoder.encode(self)
        data.append(0x0A)
        return data
    }

    static func decode(_ data: Data) throws -> TranscriptJSON {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(TranscriptJSON.self, from: data)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    // MARK: - The slot's segments

    static func segmentsURL(in slot: OutboxSlot) -> URL {
        slot.dirURL.appendingPathComponent(segmentsFileName)
    }

    /// Written by the folder sink's writeArtifacts with every new transcript.
    static func writeSegments(_ segments: [TranscriptSegment], to slot: OutboxSlot) throws {
        try PrivateFile.write(JSONEncoder().encode(segments), to: segmentsURL(in: slot))
    }

    /// The current transcript's segments: segments.json when it is at least
    /// as new as the transcript, else rebuilt from results.json, else none.
    static func segments(for slot: OutboxSlot, meta: RecordingMeta) -> [TranscriptSegment] {
        let url = segmentsURL(in: slot)
        if let data = try? Data(contentsOf: url),
           let segments = try? JSONDecoder().decode([TranscriptSegment].self, from: data),
           isCurrent(url, meta: meta) {
            return segments
        }
        guard let results = try? SlotResults.read(slot) else { return [] }
        var meta = meta
        meta.title = Outbox.normalizeTitle(meta.title)
        return TranscriptBuilder.build(meta: meta, micResults: results.mic, systemResults: results.system,
                                       roomOnMic: results.roomOnMic, call: results.call,
                                       names: results.names).segments
    }

    private static func isCurrent(_ url: URL, meta: RecordingMeta) -> Bool {
        guard let written = meta.transcript_written_at else { return true }
        guard let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate else { return false }
        return modified >= written
    }
}
