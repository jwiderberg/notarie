//
// Text from outside (a calendar invite's title and notes, attendee names,
// what was said) on its way into transcript.md.
//
// Anyone who can send the user an invite controls the title and notes, so
// they must not be able to break the frontmatter for the tools that read
// it, or make a notes app fetch something when the transcript is opened.
//

import Foundation

enum MarkdownSafe {
    /// A YAML scalar that reads back as exactly this string. Plain when
    /// that is unambiguous (most titles), double-quoted and escaped when a
    /// plain scalar would be read as something else: null, a boolean, a
    /// number or date, a comment, an alias, a flow collection, or text
    /// with control characters.
    static func yamlString(_ value: String) -> String {
        guard yamlNeedsQuoting(value) else { return value }
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F || (0x80...0x9F).contains(scalar.value)
                    || scalar.value == 0x2028 || scalar.value == 0x2029 {
                    out += String(format: "\\u%04X", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    /// YAML 1.1 and 1.2 words a plain scalar would turn into null or a
    /// boolean (parsers differ, so both sets).
    private static let yamlReserved: Set<String> = [
        "null", "~", "true", "false", "yes", "no", "on", "off", "y", "n",
    ]

    static func yamlNeedsQuoting(_ value: String) -> Bool {
        guard let first = value.unicodeScalars.first, let last = value.unicodeScalars.last else { return true }
        if yamlReserved.contains(value.lowercased()) { return true }
        // Indicators that start something other than a plain string.
        if "-?:,[]{}#&*!|>'\"%@`".unicodeScalars.contains(first) { return true }
        if first.properties.isWhitespace || last.properties.isWhitespace { return true }
        // Numbers, dates, times, .inf/.nan: anything that starts like one.
        let chars = Array(value)
        if chars[0].isNumber { return true }
        if chars.count > 1, "+.".contains(chars[0]), chars[1].isNumber || chars[1] == "i" || chars[1] == "n" || chars[1] == "I" || chars[1] == "N" {
            return true
        }
        // A colon or hash can end the value or start a comment.
        if value.contains(":") || value.contains("#") { return true }
        // Escapes and control characters only survive in a quoted scalar.
        return value.unicodeScalars.contains { s in
            s == "\\" || s == "\"" || s.value < 0x20 || s.value == 0x7F || (0x80...0x9F).contains(s.value)
                || s.value == 0x2028 || s.value == 0x2029 || s == "\u{FEFF}"
        }
    }

    /// Text that renders as itself in a Markdown viewer instead of loading
    /// anything: raw HTML (`<img src=…>`) is shown as text and an image
    /// (`![…](https://…)`) as a link. Everything else is left as it was.
    static func inert(_ text: String) -> String {
        text.replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: "![", with: "!\\[")
    }
}
