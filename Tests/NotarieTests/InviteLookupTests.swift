import Foundation
import Testing
@testable import Notarie

@Suite struct InviteLookupTests {
    /// Minutes from the recording's start.
    static func at(_ minutes: Double) -> Date { Date(timeIntervalSince1970: 100_000 + minutes * 60) }

    static func invite(_ title: String, _ start: Double, _ end: Double, guests: Int = 1, declined: Bool = false) -> CalendarInvite {
        CalendarInvite(title: title, start: at(start), end: at(end),
                       attendees: (0..<guests).map { Attendee(name: "Guest \($0)", email: nil) }, declined: declined)
    }

    static func titles(_ invites: [CalendarInvite], title: String = "Recording", minutes: Double = 60) -> [String] {
        InviteLookup.match(invites, title: title, start: at(0), end: at(minutes)).map(\.title)
    }

    @Test func theTitleDecidesWhenItMatches() {
        let invites = [Self.invite("Ejadah (UAE) - Next  steps", 50, 90), Self.invite("Other", 0, 60)]
        #expect(Self.titles(invites, title: "Ejadah (UAE) – Next Steps") == ["Ejadah (UAE) - Next  steps"])
        #expect(Self.titles([Self.invite("Sync", 0, 60, declined: true)], title: "Sync") == ["Sync"], "recorded after all")
        #expect(Self.titles([Self.invite("Sync", 120, 180)], title: "Sync").isEmpty, "not at that time")
        #expect(Self.titles([Self.invite("–", 55, 90)], title: "—").isEmpty, "no letters to compare")
    }

    @Test func otherwiseAnEventMustCoverHalfTheRecording() {
        #expect(Self.titles([Self.invite("Before", -60, 5), Self.invite("Main", 5, 65)]) == ["Main"])
        #expect(Self.titles([Self.invite("First", 0, 30), Self.invite("Second", 30, 60)]) == ["First", "Second"])
        #expect(Self.titles([Self.invite("Long", -60, 120)], minutes: 5) == ["Long"])
        #expect(Self.titles([Self.invite("Declined", 0, 60, declined: true), Self.invite("Focus", 0, 60, guests: 0)]).isEmpty)
    }

    @Test func aRecordingWithoutAnEndUsesItsStart() {
        #expect(Self.titles([Self.invite("Now", -5, 25), Self.invite("Over", -30, 0)], minutes: 0) == ["Now"])
    }

    @Test func oneAddressIsOnePersonWithTheBestName() {
        var meta = RecordingMeta(title: "Sync", started_at: Self.at(0), device: "mac", client_version: "1")
        meta.attendees = [Attendee(name: nil, email: "Anna.Berg@example.com"), Attendee(name: "Bo Ek", email: "bo@example.com")]
        let invite = CalendarInvite(title: "Sync", start: Self.at(0), end: Self.at(1), attendees: [
            Attendee(name: "Lind Berg, Anna", email: "anna.berg@example.com"), Attendee(name: "Other", email: "bo@example.com"),
            Attendee(name: nil, email: "cleo.dahl@example.com"),
        ])
        #expect(SpeakerSuggestions.names(meta: meta, invites: [invite], call: nil, people: [], owner: nil)
            == ["Anna Lind Berg", "Bo Ek", "Cleo Dahl"])
    }

    static func event(_ id: String, title: String, _ minutes: Double, guests: Int = 0) -> UpcomingEvent {
        UpcomingEvent(calendar_event_id: id, ical_uid: nil, title: title, start: at(minutes), end: at(minutes + 30), url: nil,
                      location: nil, conferencing: nil, attendees: (0..<guests).map { Attendee(name: "G\($0)", email: nil) })
    }

    @Test func aMeetingInTwoCalendarsComesOnce() {
        let events = CalendarEvents.withoutCopies([
            Self.event("same", title: "Sync", 60, guests: 1), Self.event("same", title: "Sync (updated)", 60, guests: 3),
            Self.event("x", title: "Copied meeting", 0, guests: 2), Self.event("y", title: "Copied  Meeting", 0),
            Self.event("next", title: "Copied meeting", 30), Self.event("p", title: "", 0), Self.event("q", title: "", 0),
        ])
        #expect(Set(events.compactMap(\.calendar_event_id)) == ["same", "x", "next", "p", "q"])
        #expect(events.first { $0.calendar_event_id == "same" }?.title == "Sync (updated)")
        #expect(events.map(\.start) == events.map(\.start).sorted())
    }

    @Test func anEventsIdIsFrozen() {
        // A receiving side uses it as a key: never change how it is made.
        let id = CalendarEvents.id(icalUID: "uid-1", occurrence: Date(timeIntervalSince1970: 1_000))
        #expect(id == "ext:0aa4ba9661699c7791afa1de44b85c78")
        #expect(id != CalendarEvents.id(icalUID: "uid-1", occurrence: Date(timeIntervalSince1970: 2_000)))
    }

    @Test func aChosenCalendarIsFoundAgainAndNeverBecomesAll() {
        let work = CalendarRef(id: "1", account: "Exchange", name: "Calendar, work | å")
        #expect(CalendarRef(stored: work.stored) == work)
        #expect(!work.stored.contains(","))
        #expect(CalendarRef(stored: "nonsense") == nil)
        let other = CalendarRef(id: "2", account: "Google", name: "Formula 1")
        #expect(CalendarRef.resolve([work], in: [work, other]) == [work])
        let resynced = CalendarRef(id: "9", account: work.account, name: work.name)
        #expect(CalendarRef.resolve([work], in: [resynced, other]) == [resynced])
        let twin = CalendarRef(id: "10", account: work.account, name: work.name)
        #expect(CalendarRef.resolve([work], in: [resynced, twin, other]).isEmpty, "can't tell which")
        #expect(CalendarRef.resolve([work], in: [other]).isEmpty)
    }
}
