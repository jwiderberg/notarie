//
// Which command-line flags a build accepts.
//
// The developer harnesses in main.swift record the microphone and the
// Mac's audio, screenshot the meeting window, read the calendar and the
// Voice Memos library, and use the saved OpenAI key. Run inside the
// installed bundle they act with Notarie's permissions and show nothing in
// the menu bar, so in a build people install any other program running as
// the user could start one with `open -n -g Notarie.app --args …`. A
// release build therefore accepts only the flags below; everything else is
// refused before any harness runs. `--transcribe-file` is among them
// because it only reads the files it is given, on this Mac
// (FileTranscription.swift).
//
// Debug builds (`swift run`, `swift test`, CI) keep every flag. A release
// build gets them back only when it is compiled with
// NOTARIE_DEV_HARNESSES (`HARNESSES=1 bash scripts/make-app.sh`). Because
// this is decided when the binary is compiled, nothing at run time can
// switch it on.
//

enum HarnessGate {
    /// Flags a release build accepts: none of them records, captures the
    /// screen, reads the calendar or Voice Memos, or calls OpenAI.
    static let releaseFlags: Set<String> = ["--version", "--harnesses", "--settings", "--cleanup-test", "--self-test", FileTranscription.flag]

    /// What `notarie --harnesses` prints. scripts/make-app.sh refuses to sign
    /// a binary for distribution unless it says "off".
    static var statusLine: String { "harnesses: \(harnessesCompiledIn ? "on" : "off")" }

    #if DEBUG || NOTARIE_DEV_HARNESSES
    static let harnessesCompiledIn = true
    #else
    static let harnessesCompiledIn = false
    #endif

    /// The first flag this build refuses, or nil when every flag is allowed.
    /// Only arguments that start with "--" count: macOS may pass its own
    /// single-dash arguments (-psn_…, -NS… defaults) to an app it launches.
    static func refusedFlag(in arguments: [String], harnessesCompiledIn: Bool = harnessesCompiledIn) -> String? {
        guard !harnessesCompiledIn else { return nil }
        // `--model` and the like are let through only beside the command
        // they belong to, which checks them itself.
        let allowed = arguments.contains(FileTranscription.flag) ? releaseFlags.union(FileTranscription.options) : releaseFlags
        return arguments.dropFirst().first { $0.hasPrefix("--") && !allowed.contains($0) }
    }
}
