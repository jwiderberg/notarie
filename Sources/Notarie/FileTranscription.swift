//
// `notarie --transcribe-file`: speech to text for other programs on this
// Mac, from the installed app, with nothing left behind.
//
//   notarie --transcribe-file <audio-file>… [--model <id>] [--language <code>|auto] [--json]
//
// `-` in place of a file reads paths from stdin, one per line. The model
// loads once for the whole call.
//
// Unlike the developer harnesses, a release build accepts it, because it
// can only read the files it is given: no microphone, screen, calendar or
// Voice Memos, no Keychain and no network. It refuses the cloud model (a
// program running as the user could otherwise spend the OpenAI key and
// send audio out through the installed app) and a model that is not on
// disk yet (it never downloads). It writes no recording folder, no
// transcript file, no delivery, no voice sample: the text goes to stdout
// and nowhere else. The unified log gets the usual line per decoded window
// (times and language, never words).
//
// Output: the text of each file, or with `--json` one object per file on
// its own line:
//   {"file": …, "seconds": …, "language": "en", "text": …,
//    "segments": [{"start": …, "end": …, "language": …, "text": …}]}
//   {"file": …, "error": {"code": "unreadable", "message": …}}
// Error codes: unreadable, unsupported, failed, busy. Add keys, never
// change their meaning.
//
// Exit status: 0 every file transcribed; 64 wrong usage; 65 a file that is
// no audio we can read; 66 a file that is missing or unreadable; 69 the
// model is not downloaded; 70 transcription failed; 75 Notarie is recording
// or transcribing (try again later). One bad file does not stop the rest;
// the status is then that of the first failure. Busy stops the call, since
// the files after it would only wait.
//

import AVFoundation
import Foundation

enum FileTranscription {
    static let flag = "--transcribe-file"
    /// Options that mean something only beside `flag`; HarnessGate lets a
    /// release build take them only then.
    static let options: Set<String> = ["--model", "--language", "--json"]
    static let usage = "usage: --transcribe-file <audio-file>… [--model <id>] [--language <code>|auto] [--json]   (- reads paths from stdin)"

    enum Status: Int32, Sendable {
        case ok = 0, usage = 64, unsupported = 65, unreadable = 66, modelMissing = 69, failed = 70, busy = 75
    }

    struct Request: Equatable, Sendable {
        var paths: [String]
        var model: TranscriptionModel
        /// nil: what Settings says.
        var language: LanguageChoice?
        var json: Bool
    }

    struct UsageError: Error, Equatable { let message: String }

    /// `arguments` without the executable. `storedModel` is the model
    /// Settings has for new recordings; `stdin` supplies the lines for `-`.
    static func parse(_ arguments: [String], storedModel: TranscriptionModel, stdin: () -> [String] = { [] }) -> Result<Request, UsageError> {
        var paths: [String] = []
        var model: TranscriptionModel?
        var language: LanguageChoice?
        var json = false
        var i = 0
        while i < arguments.count {
            let argument = arguments[i]
            i += 1
            switch argument {
            case flag: continue
            case "--json": json = true
            case "--model":
                guard i < arguments.count, let parsed = TranscriptionModel(rawValue: arguments[i]) else {
                    return .failure(UsageError(message: "--model needs one of: \(localModels.map(\.rawValue).joined(separator: ", "))"))
                }
                guard parsed.engine == .whisperKit else {
                    return .failure(UsageError(message: "--transcribe-file runs on this Mac only; \(parsed.rawValue) is a cloud model"))
                }
                model = parsed
                i += 1
            case "--language":
                guard i < arguments.count else { return .failure(UsageError(message: "--language needs a code such as en, or auto")) }
                let raw = arguments[i].lowercased()
                if raw == "auto" {
                    language = .detect
                } else if LanguageNames.supported.contains(raw) {
                    language = .fixed(raw)
                } else {
                    return .failure(UsageError(message: "unknown language '\(arguments[i])'"))
                }
                i += 1
            case "-":
                paths += stdin().map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            default:
                guard !argument.hasPrefix("--") else { return .failure(UsageError(message: "unknown option \(argument)")) }
                paths.append(argument)
            }
        }
        guard !paths.isEmpty else { return .failure(UsageError(message: usage)) }
        // The stored model can be the cloud one; this command never is.
        let chosen = model ?? (storedModel.engine == .whisperKit ? storedModel : .default)
        return .success(Request(paths: paths, model: chosen, language: language, json: json))
    }

    static var localModels: [TranscriptionModel] { TranscriptionModel.allCases.filter { $0.engine == .whisperKit } }

    /// Where WhisperKit keeps a downloaded model (see Transcriber.swift).
    static func modelFolder(_ model: TranscriptionModel, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Documents/huggingface/models/argmaxinc/whisperkit-coreml/openai_whisper-\(model.whisperKitName)", isDirectory: true)
    }

    /// The three compiled parts WhisperKit loads; a download that stopped
    /// half way lacks one of them.
    static func isDownloaded(_ model: TranscriptionModel, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let folder = modelFolder(model, home: home)
        return ["MelSpectrogram.mlmodelc", "AudioEncoder.mlmodelc", "TextDecoder.mlmodelc"].allSatisfy {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
    }

    // MARK: One file's outcome

    struct Segment: Equatable, Sendable {
        let start: Float
        let end: Float
        let language: String
        let text: String
    }

    enum Failure: String, Sendable {
        case unreadable, unsupported, failed, busy

        var status: Status {
            switch self {
            case .unreadable: return .unreadable
            case .unsupported: return .unsupported
            case .failed: return .failed
            case .busy: return .busy
            }
        }
    }

    enum Outcome: Sendable {
        case text(seconds: Double, segments: [Segment])
        case failure(Failure, String)
    }

    /// The transcript's own cleaning (decoder markers, invented speaker
    /// prefixes, shouting), minus empty lines and repetition loops. Stock
    /// phrases stay: a voice note that says only "Thank you." is real.
    static func segments(from results: [STTResult]) -> [Segment] {
        results.flatMap { result in
            result.segments.compactMap { segment -> Segment? in
                guard !TranscriptBuilder.isRepetitionLoop(segment.text) else { return nil }
                let text = TranscriptBuilder.cleanText(segment.text, language: result.language)
                guard !text.isEmpty else { return nil }
                return Segment(start: segment.start, end: segment.end, language: result.language, text: text)
            }
        }
        .sorted { $0.start < $1.start }
    }

    static func text(_ segments: [Segment]) -> String {
        segments.map(\.text).joined(separator: " ")
    }

    /// The language with the most transcribed time; "" when there is no text.
    static func dominantLanguage(_ segments: [Segment]) -> String {
        var seconds: [String: Float] = [:]
        for segment in segments { seconds[segment.language, default: 0] += max(segment.end - segment.start, 0) }
        return seconds.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? ""
    }

    /// A time as JSON writes it: 7.05, not 7.0499999999999998.
    private static func hundredths(_ value: Double) -> NSDecimalNumber {
        NSDecimalNumber(string: String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value.isFinite ? value : 0))
    }

    static func jsonLine(file: String, _ outcome: Outcome) -> String {
        var object: [String: Any] = ["file": file]
        switch outcome {
        case .text(let seconds, let segments):
            object["seconds"] = hundredths(seconds)
            object["language"] = dominantLanguage(segments)
            object["text"] = text(segments)
            object["segments"] = segments.map {
                ["start": hundredths(Double($0.start)), "end": hundredths(Double($0.end)),
                 "language": $0.language, "text": $0.text] as [String: Any]
            }
        case .failure(let failure, let message):
            object["error"] = ["code": failure.rawValue, "message": message]
        }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// The plain form: the text alone for one file, a `# <file>` line
    /// before each when there are several.
    static func plainLines(file: String, _ outcome: Outcome, several: Bool) -> [String] {
        guard case .text(_, let segments) = outcome else { return [] }
        return (several ? ["# \(file)"] : []) + [text(segments)]
    }

    static func exitStatus(_ outcomes: [Outcome]) -> Status {
        for outcome in outcomes {
            if case .failure(let failure, _) = outcome { return failure.status }
        }
        return .ok
    }

    // MARK: Running it

    /// A file that is there and may be read (its format is another matter).
    static func isReadableFile(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
            && FileManager.default.isReadableFile(atPath: path)
    }

    static func audioSeconds(_ path: String) -> Double? {
        guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
              file.length > 0, file.fileFormat.sampleRate > 0 else { return nil }
        return Double(file.length) / file.fileFormat.sampleRate
    }

    private static func say(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    private static func complain(_ line: String) {
        FileHandle.standardError.write(Data(("notarie: " + line + "\n").utf8))
    }

    static func run(_ request: Request, isBusy: @Sendable () -> Bool = { ActivityLock.appIsBusy() }) async -> Status {
        guard isDownloaded(request.model) else {
            complain("the model \(request.model.rawValue) is not on this Mac yet. Choose it in Notarie's Settings › Transcription, or transcribe something with it in the app, and try again.")
            return .modelMissing
        }
        var outcomes: [Outcome] = []
        let several = request.paths.count > 1
        func emit(_ path: String, _ outcome: Outcome) {
            outcomes.append(outcome)
            if case .failure(_, let message) = outcome { complain("\(path): \(message)") }
            if request.json {
                say(jsonLine(file: path, outcome))
            } else {
                plainLines(file: path, outcome, several: several).forEach(say)
            }
        }
        for (index, path) in request.paths.enumerated() {
            if isBusy() {
                for waiting in request.paths[index...] {
                    emit(waiting, .failure(.busy, "Notarie is recording or transcribing; try again later"))
                }
                break
            }
            guard isReadableFile(path) else {
                emit(path, .failure(.unreadable, "no readable file at this path"))
                continue
            }
            guard let seconds = audioSeconds(path) else {
                emit(path, .failure(.unsupported, "not an audio file Notarie can read"))
                continue
            }
            do {
                let results = try await JobLanguage.$choice.withValue(request.language) {
                    try await Transcriber.shared.transcribe(audioPath: path, model: request.model, language: request.language?.pin)
                }
                emit(path, .text(seconds: seconds, segments: segments(from: results)))
            } catch Transcriber.TranscriberError.audioReadFailed, Transcriber.TranscriberError.audioEndedEarly {
                emit(path, .failure(.unsupported, "the audio could not be read to its end"))
            } catch {
                emit(path, .failure(.failed, "transcription failed: \(error.localizedDescription)"))
            }
        }
        return exitStatus(outcomes)
    }
}
