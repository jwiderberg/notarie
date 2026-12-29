import Foundation
import Testing
@testable import Notarie

@Suite("FileTranscription")
struct FileTranscriptionTests {
    private func parse(_ arguments: [String], stored: TranscriptionModel = .largeV3, stdin: [String] = []) -> Result<FileTranscription.Request, FileTranscription.UsageError> {
        FileTranscription.parse(arguments, storedModel: stored) { stdin }
    }

    private func request(_ arguments: [String], stored: TranscriptionModel = .largeV3, stdin: [String] = []) -> FileTranscription.Request? {
        try? parse(arguments, stored: stored, stdin: stdin).get()
    }

    @Test("files, model, language and json in any order")
    func parsesArguments() {
        #expect(request(["--transcribe-file", "a.opus"]) ==
                .init(paths: ["a.opus"], model: .largeV3, language: nil, json: false))
        #expect(request(["--json", "--transcribe-file", "a.opus", "--model", "large-v3_turbo", "b c.m4a", "--language", "SV"]) ==
                .init(paths: ["a.opus", "b c.m4a"], model: .turbo, language: .fixed("sv"), json: true))
        #expect(request(["--transcribe-file", "a.opus", "--language", "auto"])?.language == .detect)
    }

    @Test("- reads paths from stdin, blank lines dropped, in place")
    func readsStdin() {
        #expect(request(["--transcribe-file", "first.wav", "-", "last.wav"], stdin: ["one.opus", "", "  two.opus  "])?.paths ==
                ["first.wav", "one.opus", "two.opus", "last.wav"])
    }

    @Test("the model is the one in Settings, unless that is the cloud one")
    func defaultModel() {
        #expect(request(["--transcribe-file", "a.opus"], stored: .turbo)?.model == .turbo)
        #expect(request(["--transcribe-file", "a.opus"], stored: .openAIDiarize)?.model == TranscriptionModel.default)
        #expect(TranscriptionModel.default.engine == .whisperKit)
    }

    @Test("the cloud model is refused, with or without cloud transcription switched on")
    func refusesCloud() {
        for stored in TranscriptionModel.allCases {
            guard case .failure(let error) = parse(["--transcribe-file", "a.opus", "--model", "gpt-4o-transcribe-diarize"], stored: stored) else {
                Issue.record("a cloud model was accepted")
                continue
            }
            #expect(error.message.contains("cloud"))
        }
        #expect(FileTranscription.localModels.allSatisfy { $0.engine == .whisperKit })
    }

    @Test("wrong usage is an error, never a guess")
    func usageErrors() {
        for arguments in [["--transcribe-file"], ["--transcribe-file", "-"], ["--transcribe-file", "a.opus", "--model"],
                          ["--transcribe-file", "a.opus", "--model", "large-v9"], ["--transcribe-file", "a.opus", "--language"],
                          ["--transcribe-file", "a.opus", "--language", "klingon"], ["--transcribe-file", "a.opus", "--mic-test"]] {
            guard case .failure = parse(arguments) else {
                Issue.record("accepted \(arguments)")
                continue
            }
        }
    }

    @Test("a model counts as on disk only with every file a load reads, tokenizer included")
    func modelOnDisk() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("notarie-ft-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        func touch(_ url: URL) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        #expect(!LocalModel.isComplete(.turbo, home: home))
        let folder = LocalModel.folder(.turbo, home: home)
        #expect(folder.path.hasSuffix("Documents/huggingface/models/argmaxinc/whisperkit-coreml/openai_whisper-large-v3_turbo"))
        // The three folders alone (a download that stopped inside one) are not enough.
        for part in LocalModel.parts {
            try fm.createDirectory(at: folder.appendingPathComponent(part), withIntermediateDirectories: true)
        }
        #expect(!LocalModel.isComplete(.turbo, home: home))
        for part in LocalModel.parts {
            for file in LocalModel.partFiles { try touch(folder.appendingPathComponent(part).appendingPathComponent(file)) }
        }
        // Without the tokenizer WhisperKit would fetch it.
        #expect(!LocalModel.isComplete(.turbo, home: home))
        let tokenizer = LocalModel.tokenizerFolder(.turbo, home: home)
        #expect(tokenizer.path.hasSuffix("Documents/huggingface/models/openai/whisper-large-v3"))
        #expect(LocalModel.tokenizerFolder(.medium, home: home).lastPathComponent == "whisper-medium")
        for file in LocalModel.tokenizerFiles { try touch(tokenizer.appendingPathComponent(file)) }
        #expect(LocalModel.isComplete(.turbo, home: home))
        try fm.removeItem(at: folder.appendingPathComponent("TextDecoder.mlmodelc/weights/weight.bin"))
        #expect(!LocalModel.isComplete(.turbo, home: home))
        #expect(!LocalModel.isComplete(.largeV3, home: home))
        #expect(!LocalModel.isComplete(.openAIDiarize, home: home))
    }

    private let results = [
        STTResult(segments: [
            STTSegment(start: 0, end: 2.5, text: "<|startoftranscript|><|en|><|transcribe|><|0.00|> Hello there.<|2.50|>", speaker: nil),
            STTSegment(start: 2.5, end: 3, text: "<|2.50|><|3.00|>", speaker: nil),
            STTSegment(start: 3, end: 5, text: " Thank you.", speaker: nil),
        ], language: "en"),
        STTResult(segments: [STTSegment(start: 30, end: 36, text: " Vi ses i morgon.", speaker: nil)], language: "sv"),
    ]

    @Test("text comes out without decoder markers; empty lines go, stock phrases stay")
    func cleansSegments() {
        let segments = FileTranscription.segments(from: results)
        #expect(segments.map(\.text) == ["Hello there.", "Thank you.", "Vi ses i morgon."])
        #expect(segments.map(\.language) == ["en", "en", "sv"])
        #expect(FileTranscription.text(segments) == "Hello there. Thank you. Vi ses i morgon.")
        #expect(FileTranscription.dominantLanguage(segments) == "sv")
        #expect(FileTranscription.dominantLanguage([]) == "")
    }

    @Test("a repetition loop is dropped")
    func dropsLoops() {
        let loop = Array(repeating: "okay", count: 40).joined(separator: " ")
        #expect(TranscriptBuilder.isRepetitionLoop(loop))
        let looped = [STTResult(segments: [STTSegment(start: 0, end: 30, text: loop, speaker: nil)], language: "en")]
        #expect(FileTranscription.segments(from: looped).isEmpty)
    }

    private func object(_ line: String) throws -> [String: Any] {
        #expect(!line.contains("\n"))
        return try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
    }

    @Test("json: one object on one line, with the text, language, length and segments")
    func jsonForText() throws {
        let segments = FileTranscription.segments(from: results)
        let json = try object(FileTranscription.jsonLine(file: "/tmp/a b/note.opus", .text(seconds: 36.004, segments: segments)))
        #expect(json["file"] as? String == "/tmp/a b/note.opus")
        #expect(json["seconds"] as? Double == 36)
        #expect(json["language"] as? String == "sv")
        #expect(json["text"] as? String == "Hello there. Thank you. Vi ses i morgon.")
        let rows = try #require(json["segments"] as? [[String: Any]])
        #expect(rows.count == 3)
        #expect(rows[0]["start"] as? Double == 0)
        #expect(rows[0]["end"] as? Double == 2.5)
        #expect(rows[2]["language"] as? String == "sv")
        #expect(json["error"] == nil)
        let line = FileTranscription.jsonLine(file: "a.opus", .text(seconds: 7.05, segments: [.init(start: 0, end: 6.94, language: "en", text: "Hi.")]))
        #expect(line.contains(#""seconds":7.05,"#))
        #expect(line.contains(#""end":6.94,"#))
    }

    @Test("json: a failure carries a code and a message, and no text")
    func jsonForFailure() throws {
        let json = try object(FileTranscription.jsonLine(file: "gone.opus", .failure(.unreadable, "no readable file at this path")))
        let error = try #require(json["error"] as? [String: String])
        #expect(error == ["code": "unreadable", "message": "no readable file at this path"])
        #expect(json["text"] == nil)
        #expect(Set([FileTranscription.Failure.unreadable, .unsupported, .failed, .busy].map(\.rawValue)) ==
                ["unreadable", "unsupported", "failed", "busy"])
    }

    @Test("plain: the text alone for one file, a # line per file for several, nothing for a failure")
    func plainOutput() {
        let segments = FileTranscription.segments(from: results)
        #expect(FileTranscription.plainLines(file: "a.opus", .text(seconds: 36, segments: segments), several: false) ==
                ["Hello there. Thank you. Vi ses i morgon."])
        #expect(FileTranscription.plainLines(file: "a.opus", .text(seconds: 36, segments: segments), several: true) ==
                ["# a.opus", "Hello there. Thank you. Vi ses i morgon."])
        #expect(FileTranscription.plainLines(file: "a.opus", .failure(.failed, "x"), several: true).isEmpty)
    }

    @Test("exit status: 0 when all worked, else the first failure's; the numbers are frozen")
    func exitStatuses() {
        let fine = FileTranscription.Outcome.text(seconds: 1, segments: [])
        #expect(FileTranscription.exitStatus([fine, fine]) == .ok)
        #expect(FileTranscription.exitStatus([]) == .ok)
        #expect(FileTranscription.exitStatus([fine, .failure(.unsupported, ""), .failure(.unreadable, "")]) == .unsupported)
        #expect(FileTranscription.exitStatus([.failure(.busy, ""), .failure(.busy, "")]) == .busy)
        #expect([FileTranscription.Status.ok, .usage, .unsupported, .unreadable, .modelMissing, .failed, .busy].map(\.rawValue) ==
                [0, 64, 65, 66, 69, 70, 75])
    }

    @Test("a folder, a missing path and a text file are not audio")
    func fileChecks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notarie-ft-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = folder.appendingPathComponent("notes.opus")
        try Data("not audio".utf8).write(to: text)
        #expect(!FileTranscription.isReadableFile(folder.path))
        #expect(!FileTranscription.isReadableFile(folder.appendingPathComponent("gone.opus").path))
        #expect(FileTranscription.isReadableFile(text.path))
        #expect(FileTranscription.audioSeconds(text.path) == nil)
    }
}

@Suite("ActivityLock")
@MainActor
struct ActivityLockTests {
    private func temporaryPath() -> String {
        FileManager.default.temporaryDirectory.appendingPathComponent("notarie-busy-\(UUID().uuidString)").path
    }

    @Test("busy while the app holds the lock, free before and after")
    func holdAndRelease() {
        let path = temporaryPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        #expect(!ActivityLock.appIsBusy(path: path))   // no file yet
        let lock = ActivityLock(path: path)
        lock.set(busy: true)
        #expect(lock.isHeld)
        #expect(ActivityLock.appIsBusy(path: path))
        lock.set(busy: true)                             // saying it again changes nothing
        #expect(ActivityLock.appIsBusy(path: path))
        lock.set(busy: false)
        #expect(!lock.isHeld)
        #expect(!ActivityLock.appIsBusy(path: path))
        lock.set(busy: false)
        #expect(!ActivityLock.appIsBusy(path: path))
    }

    @Test("asking does not take the lock away from the app")
    func probingLeavesItFree() {
        let path = temporaryPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let lock = ActivityLock(path: path)
        lock.set(busy: true)
        lock.set(busy: false)
        for _ in 0..<5 { #expect(!ActivityLock.appIsBusy(path: path)) }
        lock.set(busy: true)
        #expect(lock.isHeld)
        lock.set(busy: false)
    }

    @Test("a lock file nobody holds, as a crashed app leaves it, is not busy")
    func staleFile() {
        let path = temporaryPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        FileManager.default.createFile(atPath: path, contents: nil)
        #expect(!ActivityLock.appIsBusy(path: path))
    }
}
