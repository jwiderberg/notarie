import Foundation
import Testing
@testable import Notarie

@Suite struct RecordingsListTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }()
    private let locale = Locale(identifier: "en_GB")

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func item(_ title: String, _ startedAt: Date, state: RecordingItem.State = .saved, status: String = "saved",
                      seconds: Double? = nil) -> RecordingItem {
        RecordingItem(slug: title, title: title, startedAt: startedAt, seconds: seconds, state: state, status: status)
    }

    // Saturday 12 December 2026, 15:00.
    private var now: Date { date(2026, 12, 12, 15) }

    @Test func sections() {
        #expect(RecordingsList.section(for: date(2026, 12, 12, 0, 1), now: now, calendar: calendar) == .today)
        #expect(RecordingsList.section(for: date(2026, 12, 11, 23, 59), now: now, calendar: calendar) == .yesterday)
        // Monday of the same week.
        #expect(RecordingsList.section(for: date(2026, 12, 7), now: now, calendar: calendar) == .thisWeek)
        // The Sunday before is last week.
        #expect(RecordingsList.section(for: date(2026, 12, 6), now: now, calendar: calendar) == .earlier)
        #expect(RecordingsList.section(for: date(2025, 12, 12), now: now, calendar: calendar) == .earlier)
        // A clock that was ahead: never "earlier".
        #expect(RecordingsList.section(for: date(2026, 12, 20), now: now, calendar: calendar) == .thisWeek)
    }

    @Test func yesterdayAcrossAWeekBoundary() {
        // Monday: Sunday is yesterday, not last week's "earlier".
        let monday = date(2026, 12, 14, 9)
        #expect(RecordingsList.section(for: date(2026, 12, 13, 20), now: monday, calendar: calendar) == .yesterday)
    }

    @Test func groupedNewestFirstWithoutEmptySections() {
        let items = [item("old", date(2026, 11, 2)), item("morning", date(2026, 12, 12, 9)),
                     item("noon", date(2026, 12, 12, 12)), item("monday", date(2026, 12, 7))]
        let groups = RecordingsList.grouped(items, now: now, calendar: calendar)
        #expect(groups.map(\.section) == [.today, .thisWeek, .earlier])
        #expect(groups[0].items.map(\.title) == ["noon", "morning"])
        #expect(RecordingsList.grouped([], now: now, calendar: calendar).isEmpty)
    }

    @Test func filterMatchesEveryWordWithoutCaseOrAccents() {
        let items = [item("Möte med Åsa", now), item("Product sync", now), item("Sync with Åsa", now)]
        #expect(RecordingsList.filter(items, query: "").count == 3)
        #expect(RecordingsList.filter(items, query: "   ").count == 3)
        #expect(RecordingsList.filter(items, query: "asa").map(\.title) == ["Möte med Åsa", "Sync with Åsa"])
        #expect(RecordingsList.filter(items, query: "SYNC asa").map(\.title) == ["Sync with Åsa"])
        #expect(RecordingsList.filter(items, query: "budget").isEmpty)
    }

    @Test func whenNamesTheDay() {
        #expect(RecordingsList.when(date(2026, 12, 12, 14), now: now, calendar: calendar, locale: locale) == "Today 14:00")
        #expect(RecordingsList.when(date(2026, 12, 11, 16, 30), now: now, calendar: calendar, locale: locale) == "Yesterday 16:30")
        #expect(RecordingsList.when(date(2026, 12, 8, 9), now: now, calendar: calendar, locale: locale) == "Tuesday 09:00")
        #expect(RecordingsList.when(date(2026, 12, 2, 9), now: now, calendar: calendar, locale: locale) == "2 Dec 09:00")
        #expect(RecordingsList.when(date(2025, 12, 2, 9), now: now, calendar: calendar, locale: locale) == "2 Dec 2025 09:00")
    }

    @Test func lengths() {
        #expect(RecordingsList.length(45) == "45 s")
        #expect(RecordingsList.length(32 * 60) == "32 min")
        #expect(RecordingsList.length(59.6 * 60) == "1 h")
        #expect(RecordingsList.length(65 * 60) == "1 h 5 min")
        #expect(RecordingsList.length(-1) == "")
        #expect(RecordingsList.length(.infinity) == "")
    }

    @Test func subtitleSaysTheStateOnlyWhenItIsNotSaved() {
        let start = date(2026, 12, 12, 14)
        #expect(RecordingsList.subtitle(item("a", start, seconds: 1920), now: now, calendar: calendar, locale: locale)
                == "Today 14:00 · 32 min")
        #expect(RecordingsList.subtitle(item("a", start, state: .transcribing, status: "transcribing"), now: now, calendar: calendar, locale: locale)
                == "Today 14:00 · transcribing…")
        #expect(RecordingsList.subtitle(item("a", start, state: .failed, status: "couldn't be saved to Notes", seconds: 60),
                                        now: now, calendar: calendar, locale: locale)
                == "Today 14:00 · 1 min · couldn't be saved to Notes")
    }

    @Test func numberChoicesKeepTheValueInForce() {
        #expect(NumberChoices.values([7, 30, 90, 365, 0], current: 30) == [7, 30, 90, 365, 0])
        // A value set earlier or by an override is listed, in order.
        #expect(NumberChoices.values([7, 30, 90, 365, 0], current: 45) == [7, 30, 45, 90, 365, 0])
        #expect(NumberChoices.values([5, 10, 30], current: 0) == [5, 10, 30, 0])
        #expect(NumberChoices.keepAudioTitle(0) == "Forever")
        #expect(NumberChoices.keepAudioTitle(365) == "1 year")
        #expect(NumberChoices.keepAudioTitle(45) == "45 days")
        #expect(NumberChoices.calendarPromptTitle(1) == "1 minute before")
        #expect(NumberChoices.calendarPromptTitle(2) == "2 minutes before")
        #expect(NumberChoices.autoStopTitle(0) == "Never")
        #expect(NumberChoices.autoStopTitle(10) == "10 minutes of silence")
    }

    @Test func languageNamesAndCodes() {
        let english = Locale(identifier: "en")
        #expect(LanguageNames.name(for: "sv", locale: english) == "Swedish")
        #expect(LanguageNames.name(for: "zz", locale: english) == "zz")
        #expect(LanguageNames.code(for: " Swedish ", locale: english) == "sv")
        #expect(LanguageNames.code(for: "svenska", locale: english) == "sv")
        #expect(LanguageNames.code(for: "ARABIC", locale: english) == "ar")
        #expect(LanguageNames.code(for: "sv", locale: english) == "sv")
        #expect(LanguageNames.code(for: "yue", locale: english) == "yue")
        #expect(LanguageNames.code(for: "auto", locale: english) == nil)
        #expect(LanguageNames.code(for: "zzz", locale: english) == nil)
        #expect(LanguageNames.code(for: "zz", locale: english) == nil)
        // A language the system knows and Whisper doesn't.
        #expect(LanguageNames.code(for: "zu", locale: english) == nil)
        #expect(LanguageNames.code(for: "Zulu", locale: english) == nil)
        // Three-letter codes by name too.
        #expect(LanguageNames.code(for: "Cantonese", locale: english) == "yue")
        #expect(LanguageNames.code(for: "Hawaiian", locale: english) == "haw")
        #expect(LanguageNames.code(for: "he", locale: english) == "he")
        for code in LanguageNames.supported { #expect(LanguageNames.code(for: code, locale: english) == code) }
        #expect(LanguageNames.code(for: "Klingonish", locale: english) == nil)
        #expect(LanguageNames.code(for: "", locale: english) == nil)
    }

    @Test func languageChoiceFromTheSetting() {
        #expect(LanguageChoice(setting: "auto") == .detect)
        #expect(LanguageChoice(setting: "sv") == .fixed("sv"))
        #expect(LanguageChoice.detect.pin == nil)
        #expect(LanguageChoice.fixed("ar").pin == "ar")
    }

    /// Transcribe Again's language is for that job alone and wins over the
    /// setting, also when the choice is to detect.
    @Test func aJobsLanguageWinsOverTheSetting() async {
        let setting = Config.sttLanguage()
        await JobLanguage.$choice.withValue(.fixed("ar")) {
            #expect(Config.sttLanguage() == "ar")
            // Through an actor hop and a child task, as the transcriber runs.
            let inChild = await Task { Config.sttLanguage() }.value
            #expect(inChild == "ar")
        }
        await JobLanguage.$choice.withValue(.detect) {
            #expect(Config.sttLanguage() == nil)
        }
        #expect(Config.sttLanguage() == setting)
    }
}
