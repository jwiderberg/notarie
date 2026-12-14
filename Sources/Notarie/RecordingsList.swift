//
// What the menu's recent recordings, the Recordings window and the
// Settings popups show, without any AppKit: a recording as one row, the
// day sections, the search, the times and lengths as text, the choices of
// a number popup, and language names for codes.
//

import Foundation
import WhisperKit

/// The language of one transcription: detected among the Settings
/// languages, or one language for the whole recording.
enum LanguageChoice: Sendable, Equatable {
    case detect
    case fixed(String)

    var pin: String? {
        if case .fixed(let code) = self { return code }
        return nil
    }

    /// From the stored setting: "auto" or a code.
    init(setting raw: String) {
        self = raw == "auto" ? .detect : .fixed(raw)
    }
}

/// The language choice of the transcription job this task runs, when the
/// user made one for it (Transcribe Again); it wins over the setting.
enum JobLanguage {
    @TaskLocal static var choice: LanguageChoice?
}

/// One recording as the menu and the Recordings window list it.
struct RecordingItem: Sendable, Equatable {
    enum State: Sendable, Equatable {
        /// Audio, no transcript yet.
        case recorded
        /// Being transcribed now, or waiting for its turn.
        case transcribing
        case queued
        /// A transcript and no folder to save it to.
        case transcribed
        case saved
        /// Not in the folder yet; `failed` after an attempt that didn't work.
        case waiting
        case failed

        /// SF Symbol name.
        var symbol: String {
            switch self {
            case .recorded: return "waveform"
            case .transcribing, .queued: return "ellipsis.circle"
            case .transcribed: return "doc.text"
            case .saved: return "checkmark.circle.fill"
            case .waiting: return "arrow.up.circle"
            case .failed: return "exclamationmark.triangle.fill"
            }
        }
    }

    var slug: String
    var title: String
    var startedAt: Date
    /// nil while it isn't known (a recording that never got an end time).
    var seconds: Double?
    var state: State
    /// The state in words: "saved", "couldn't be saved to Notes".
    var status: String
    /// What it was last transcribed with, for display.
    var model: String?
    var hasTranscript = false
    var hasAudio = false
    /// Its speakers can be named (it has results to rebuild from).
    var canName = false
    /// A delivery is owed and ready to try again.
    var canSaveAgain = false

    mutating func set(_ state: State, _ status: String) {
        self.state = state
        self.status = status
    }
}

enum RecordingsList {
    enum Section: Equatable, Sendable {
        case today, yesterday, thisWeek, earlier

        var title: String {
            switch self {
            case .today: return "Today"
            case .yesterday: return "Yesterday"
            case .thisWeek: return "This Week"
            case .earlier: return "Earlier"
            }
        }
    }

    static func section(for date: Date, now: Date, calendar: Calendar = .current) -> Section {
        if calendar.isDate(date, inSameDayAs: now) { return .today }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return .yesterday
        }
        // A date after now (a clock that was wrong) is not "earlier".
        if date > now || calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear) { return .thisWeek }
        return .earlier
    }

    /// Newest first, in sections; the items keep their order within one.
    static func grouped(_ items: [RecordingItem], now: Date, calendar: Calendar = .current) -> [(section: Section, items: [RecordingItem])] {
        var groups: [(section: Section, items: [RecordingItem])] = []
        for item in items.sorted(by: { $0.startedAt > $1.startedAt }) {
            let section = section(for: item.startedAt, now: now, calendar: calendar)
            if groups.last?.section == section {
                groups[groups.count - 1].items.append(item)
            } else {
                groups.append((section, [item]))
            }
        }
        return groups
    }

    /// Every word of the query has to be in the title; case and accents
    /// don't count. An empty query keeps everything.
    static func filter(_ items: [RecordingItem], query: String) -> [RecordingItem] {
        let words = fold(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return items }
        return items.filter { item in
            let title = fold(item.title)
            return words.allSatisfy { title.contains($0) }
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// "Today 14:00", "Yesterday 16:30", "Tuesday 09:00", "2 Dec 09:00".
    static func when(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = DateFormatter()
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.locale = locale
        time.dateStyle = .none
        time.timeStyle = .short
        let day = DateFormatter()
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        day.locale = locale
        let prefix: String
        switch section(for: date, now: now, calendar: calendar) {
        case .today: prefix = "Today"
        case .yesterday: prefix = "Yesterday"
        case .thisWeek where date <= now:
            day.setLocalizedDateFormatFromTemplate("EEEE")
            prefix = day.string(from: date)
        default:
            let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
            day.setLocalizedDateFormatFromTemplate(sameYear ? "d MMM" : "d MMM yyyy")
            prefix = day.string(from: date)
        }
        return "\(prefix) \(time.string(from: date))"
    }

    /// "45 s", "32 min", "1 h 5 min".
    static func length(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "" }
        if seconds < 60 { return "\(Int(seconds)) s" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// The second line of a row: when, how long, and the state when it
    /// isn't simply saved.
    static func subtitle(_ item: RecordingItem, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var bits = [when(item.startedAt, now: now, calendar: calendar, locale: locale)]
        if let seconds = item.seconds, seconds >= 1 { bits.append(length(seconds)) }
        switch item.state {
        case .saved: break
        case .transcribing: bits.append("transcribing…")
        case .queued: bits.append("waiting to be transcribed")
        default: bits.append(item.status)
        }
        return bits.joined(separator: " · ")
    }
}

/// The values of a popup that replaces a number field: the usual ones, and
/// the one in force when it is another (set earlier, or by a developer
/// override), so the popup never shows a value that isn't the real one.
/// 0 means "never" or "forever" and comes last.
enum NumberChoices {
    static func values(_ usual: [Int], current: Int) -> [Int] {
        let all = Set(usual + [current])
        return all.filter { $0 > 0 }.sorted() + (all.contains(0) ? [0] : [])
    }

    static func keepAudioTitle(_ days: Int) -> String {
        switch days {
        case 0: return "Forever"
        case 1: return "1 day"
        case 365: return "1 year"
        default: return "\(days) days"
        }
    }

    static func calendarPromptTitle(_ minutes: Int) -> String {
        minutes == 1 ? "1 minute before" : "\(minutes) minutes before"
    }

    static func autoStopTitle(_ minutes: Int) -> String {
        switch minutes {
        case 0: return "Never"
        case 1: return "1 minute of silence"
        default: return "\(minutes) minutes of silence"
        }
    }
}

enum LanguageNames {
    /// "sv" → "Swedish"; a code the system has no name for stays a code.
    static func name(for code: String, locale: Locale = .current) -> String {
        guard let name = locale.localizedString(forLanguageCode: code), name.lowercased() != code.lowercased() else { return code }
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// The codes Whisper transcribes. Any other one would be stored and
    /// then transcribed as English.
    static let supported: Set<String> = Constants.languageCodes

    /// What someone typed, as the code of a language Whisper transcribes:
    /// its name ("Swedish", "svenska", Whisper's own "cantonese") or the
    /// code itself. nil when it is neither.
    static func code(for typed: String, locale: Locale = .current) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return nil }
        let english = Locale(identifier: "en")
        if supported.contains(text) { return text }
        if let code = Constants.languages[text] { return code }
        for code in supported.sorted() {
            for names in [locale, english, Locale(identifier: code)]
            where names.localizedString(forLanguageCode: code)?.lowercased() == text {
                return code
            }
        }
        return nil
    }
}
