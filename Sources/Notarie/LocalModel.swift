//
// A Whisper model on this Mac's disk: where WhisperKit keeps it, and
// whether everything it loads is there.
//
// A complete model is loaded from its folder with downloads off, so
// transcribing needs no network at all. WhisperKit's own way (a model name
// with `download: true`) asks Hugging Face for the repository's file list
// on every load, even when nothing is missing, and fails when that request
// can't be made (a network that is up but can't reach Hugging Face). That
// way is kept only for a model that isn't complete yet: the first use, or
// a download that stopped half way.
//

import Foundation

enum LocalModel {
    /// False where a missing model must be an error instead of a download
    /// (`--transcribe-file`).
    @TaskLocal static var downloadAllowed = true

    struct Missing: Error, CustomStringConvertible {
        let model: TranscriptionModel
        var description: String { "the model \(model.rawValue) isn't on this Mac" }
    }

    /// WhisperKit's download folder (the Hub client's default).
    static func base(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Documents/huggingface/models", isDirectory: true)
    }

    static func folder(_ model: TranscriptionModel, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        base(home: home).appendingPathComponent("argmaxinc/whisperkit-coreml/openai_whisper-\(model.whisperKitName)", isDirectory: true)
    }

    /// The tokenizer's repository (WhisperKit's `tokenizerNameForVariant`):
    /// Turbo shares Large v3's.
    static func tokenizerFolder(_ model: TranscriptionModel, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let name = model == .medium ? "whisper-medium" : "whisper-large-v3"
        return base(home: home).appendingPathComponent("openai/\(name)", isDirectory: true)
    }

    /// The three compiled parts WhisperKit loads.
    static let parts = ["MelSpectrogram.mlmodelc", "AudioEncoder.mlmodelc", "TextDecoder.mlmodelc"]
    /// What each part needs to load. The downloader moves a file into place
    /// only when it is whole, so a file that exists is complete.
    static let partFiles = ["coremldata.bin", "model.mil", "weights/weight.bin"]
    static let tokenizerFiles = ["tokenizer.json", "tokenizer_config.json"]

    /// Every file a load reads is on disk: the three parts and the
    /// tokenizer. Only local models can be.
    static func isComplete(_ model: TranscriptionModel, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        guard model.engine == .whisperKit else { return false }
        let fm = FileManager.default
        let folder = folder(model, home: home)
        let tokenizer = tokenizerFolder(model, home: home)
        return parts.allSatisfy { part in
            partFiles.allSatisfy { fm.fileExists(atPath: folder.appendingPathComponent(part).appendingPathComponent($0).path) }
        } && tokenizerFiles.allSatisfy { fm.fileExists(atPath: tokenizer.appendingPathComponent($0).path) }
    }
}
