import Foundation
import Testing
@testable import Notarie

@Suite("TranscriptJSON", .serialized)
struct TranscriptJSONTests {
    static func meta() -> RecordingMeta {
        var m = RecordingMeta(title: "Weekly sync", started_at: Date(timeIntervalSince1970: 1_800_000_000),
                              device: "mac", client_version: "0.5.0")
        m.ended_at = Date(timeIntervalSince1970: 1_800_003_600)
        m.calendar_event_id = "ext:0123456789abcdef0123456789abcdef"
        m.attendees = [Attendee(name: "Anna Berg", email: "anna.berg@example.com"), Attendee(name: nil, email: "bo@example.com")]
        m.calendar_location = "Room 4"
        m.calendar_notes = "Agenda"
        m.languages_detected = [DetectedLanguage(code: "sv", fraction: 0.7), DetectedLanguage(code: "en", fraction: 0.3)]
        m.transcription = TranscriptionProvenance(engine: "whisperkit", model: "large-v3",
                                                  transcribed_at: Date(timeIntervalSince1970: 1_800_004_000))
        return m
    }

    static let segments = [
        TranscriptSegment(speaker: "Me", start: 0, end: 3.5, text: "Hej.", language: "sv"),
        TranscriptSegment(speaker: "Anna Berg", start: 4, end: 7.25, text: "Hello.", language: "en"),
    ]

    @Test func carriesTheMeetingAndItsSegments() throws {
        let json = TranscriptJSON(meta: Self.meta(), segments: Self.segments,
                                  markdownFile: "2027-01-15 0800 Weekly sync.md", fullDetails: false)
        let data = try json.encoded()
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["format"] as? String == "notarie-transcript")
        #expect(object["version"] as? Int == 1)
        #expect(object["markdown_file"] as? String == "2027-01-15 0800 Weekly sync.md")
        #expect(object["started_at"] as? String == "2027-01-15T08:00:00Z")
        #expect(object["calendar_event_id"] as? String == "ext:0123456789abcdef0123456789abcdef")
        #expect((object["attendees"] as? [[String: Any]])?.count == 2)
        #expect((object["transcript_segments"] as? [[String: Any]])?.count == 2)
        // Location and notes only with full meeting details.
        #expect(object["location"] == nil)
        #expect(object["notes"] == nil)
        #expect(try TranscriptJSON.decode(data) == json)
    }

    @Test func fullDetailsAddLocationAndNotes() {
        let json = TranscriptJSON(meta: Self.meta(), segments: [], markdownFile: "x.md", fullDetails: true)
        #expect(json.location == "Room 4")
        #expect(json.notes == "Agenda")
    }

    private static func tempSlot() throws -> (slot: OutboxSlot, folder: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tjson-\(UUID().uuidString)")
        let dir = root.appendingPathComponent("slot")
        let folder = root.appendingPathComponent("Transcripts")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (Outbox.slot(forDir: dir), folder)
    }

    @Test func staleSegmentsAreNotUsed() throws {
        let (slot, _) = try Self.tempSlot()
        try TranscriptJSON.writeSegments(Self.segments, to: slot)
        var meta = Self.meta()
        meta.transcript_written_at = Date(timeIntervalSinceNow: -60)
        #expect(TranscriptJSON.segments(for: slot, meta: meta).count == 2)
        // A transcript written after the segments file: no results.json to
        // rebuild from, so no segments rather than the old ones.
        meta.transcript_written_at = Date(timeIntervalSinceNow: 60)
        #expect(TranscriptJSON.segments(for: slot, meta: meta).isEmpty)
    }

    @Test func folderSinkWritesTheJSONBesideTheMarkdown() async throws {
        let (slot, folder) = try Self.tempSlot()
        var meta = Self.meta()
        meta.calendar_location = nil
        meta.calendar_notes = nil
        meta.transcript_written_at = Date(timeIntervalSinceNow: -60)
        try "# Weekly sync\n\n**Me:** Hej.\n".write(to: slot.transcriptURL, atomically: true, encoding: .utf8)
        let sink = MarkdownFolderSink(folder: folder)
        try sink.writeArtifacts(slot: slot, meta: meta,
                                output: TranscriptBuilder.Output(markdown: "", languages: [], segments: Self.segments))

        setenv("TRANSCRIPT_JSON", "1", 1)
        defer { unsetenv("TRANSCRIPT_JSON") }
        let delivery = try await sink.deliver(slot: slot, meta: meta)
        let markdown = try #require(delivery.location.map { URL(fileURLWithPath: $0) })
        let jsonURL = MarkdownFolderSink.jsonURL(beside: markdown)
        let json = try TranscriptJSON.decode(Data(contentsOf: jsonURL))
        #expect(json.markdown_file == markdown.lastPathComponent)
        #expect(json.transcript_segments.map(\.speaker) == ["Me", "Anna Berg"])

        meta.deliveries = [MarkdownFolderSink.sinkID: delivery]
        #expect(sink.isDelivered(meta))
        // The JSON gone: owed again, so the next tick writes it.
        try FileManager.default.removeItem(at: jsonURL)
        #expect(!sink.isDelivered(meta))
        unsetenv("TRANSCRIPT_JSON")
        #expect(sink.isDelivered(meta))
    }

    @Test("choosing another folder writes the transcript there and leaves the old file")
    func aNewFolderGetsTheTranscriptAgain() async throws {
        let (slot, oldFolder) = try Self.tempSlot()
        var meta = Self.meta()
        try "# Weekly sync\n".write(to: slot.transcriptURL, atomically: true, encoding: .utf8)
        let old = MarkdownFolderSink(folder: oldFolder)
        let first = try await old.deliver(slot: slot, meta: meta)
        meta.deliveries = [MarkdownFolderSink.sinkID: first]
        #expect(old.isDelivered(meta))

        let newFolder = oldFolder.deletingLastPathComponent().appendingPathComponent("moved", isDirectory: true)
        let moved = MarkdownFolderSink(folder: newFolder)
        #expect(!moved.isDelivered(meta))
        let second = try await moved.deliver(slot: slot, meta: meta)
        let location = try #require(second.location)
        #expect(URL(fileURLWithPath: location).deletingLastPathComponent().resolvingSymlinksInPath().path
                == newFolder.resolvingSymlinksInPath().path)
        #expect(FileManager.default.fileExists(atPath: try #require(first.location)))
        meta.deliveries = [MarkdownFolderSink.sinkID: second]
        #expect(moved.isDelivered(meta))
    }

    @Test func aNewNameNeedsTheJSONNameFreeToo() async throws {
        let (slot, folder) = try Self.tempSlot()
        let meta = Self.meta()
        try "# Weekly sync\n".write(to: slot.transcriptURL, atomically: true, encoding: .utf8)
        let sink = MarkdownFolderSink(folder: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = try await sink.deliver(slot: slot, meta: meta)
        let taken = MarkdownFolderSink.jsonURL(beside: URL(fileURLWithPath: try #require(first.location)))
        try FileManager.default.removeItem(atPath: try #require(first.location))
        try "someone else's".write(to: taken, atomically: true, encoding: .utf8)
        let second = try await sink.deliver(slot: slot, meta: meta)
        #expect(second.location?.hasSuffix(" (2).md") == true)
        #expect(try String(contentsOf: taken, encoding: .utf8) == "someone else's")
    }
}
