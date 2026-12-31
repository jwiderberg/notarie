import Foundation
import Testing
@testable import Notarie

@Suite struct LogSafeTests {
    private enum Sample: Error { case first, withPath(String) }

    @Test("an error's public form is its domain and code, never what it was made with")
    func codeHoldsNoDetails() {
        let secret = "/Users/distinctive-name/Notarie Transcripts/Salary review.md"
        let cocoa = NSError(domain: NSCocoaErrorDomain, code: 513,
                            userInfo: [NSFilePathErrorKey: secret, NSLocalizedDescriptionKey: "You can't save \(secret)"])
        #expect(LogSafe.code(cocoa) == "NSCocoaErrorDomain 513")
        let own = LogSafe.code(Sample.withPath(secret))
        #expect(own.contains("Sample "))
        #expect(!own.contains("distinctive-name") && !own.contains("Salary"))
        #expect(LogSafe.code(nil) == "no error")
    }

    /// SECURITY.md says file paths and error details can't be read in the
    /// log. Every source file is checked for an interpolation that would
    /// make one public.
    @Test("no log line makes an error's description or a file path public")
    func noPublicErrorTextOrPaths() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Notarie")
        let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(files.count > 40)
        // \(…, privacy: .public) whose expression is an error's text or a path.
        let forbidden = try NSRegularExpression(pattern:
            #"\\\((?:[^()]|\([^()]*\))*(?:localizedDescription|describing: \w*[eE]rror|\.path\b)(?:[^()]|\([^()]*\))*, privacy: \.public\)"#)
        var found: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (number, line) in text.components(separatedBy: "\n").enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                if forbidden.firstMatch(in: line, range: range) != nil {
                    found.append("\(file.lastPathComponent):\(number + 1)")
                }
            }
        }
        #expect(found.isEmpty, "public error text or path in: \(found.joined(separator: ", "))")
    }
}
