//
// What of an error may be read in the system log by anyone who can read
// the log (an administrator, whoever gets a sysdiagnose): its domain and
// code, never its description. Descriptions carry file paths, and with
// them the user's name and recording titles, so they are logged
// `.private` beside this.
//
//   log.error("…: \(LogSafe.code(error), privacy: .public) \(String(describing: error), privacy: .private)")
//

import Foundation

enum LogSafe {
    /// "NSCocoaErrorDomain 513", "notarie.Transcriber.TranscriberError 1".
    /// A Swift error's domain is its type and its code the case's number;
    /// neither holds anything the error was made with.
    static func code(_ error: Error?) -> String {
        guard let error else { return "no error" }
        let bridged = error as NSError
        return "\(bridged.domain) \(bridged.code)"
    }
}
