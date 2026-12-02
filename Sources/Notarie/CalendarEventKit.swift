//
// The calendar source: EventKit reads whatever accounts are set up in the
// macOS Calendar app (iCloud, Google, Exchange, CalDAV), on the Mac, with
// no server of its own.
//
// It returns UpcomingEvent values for the poll, the record prompt
// (isRecordableMeeting) and the manual-start picker. `conferencing` is
// derived by sniffing the event's URL, location and notes for a Zoom /
// Meet / Teams link, because EventKit has no conferenceData of its own.
//
// Access is "full access" (read), granted once by the user through the
// macOS prompt (NSCalendarsFullAccessUsageDescription in Info.plist; the
// hardened runtime also needs the com.apple.security.personal-information.
// calendars entitlement or the request is silently denied).
//

import EventKit
import Foundation

/// One soon-to-start (or just-started) meeting, as the poll and the picker
/// see it. Codable so a server calendar source can decode it as is.
struct UpcomingEvent: Codable, Sendable {
    let calendar_event_id: String?
    let ical_uid: String?
    let title: String?
    let start: Date
    let end: Date?
    let url: String?
    let location: String?
    let conferencing: String?   // "zoom" | "meet" | "teams" | nil
    let attendees: [Attendee]?
    /// The invite's description. EventKit fills it; a source that doesn't
    /// send it leaves it nil.
    var notes: String? = nil
}

enum EventKitCalendarError: Error, CustomStringConvertible {
    case notAuthorized(EKAuthorizationStatus)

    var description: String {
        switch self {
        case .notAuthorized(let status):
            return "Calendar access not granted (\(EventKitCalendar.describe(status))). Grant it in Settings › Calendar."
        }
    }
}

@MainActor
enum EventKitCalendar {
    // One store for the app's lifetime: creating an EKEventStore loads every
    // account, which is far too heavy for a 60 s poll.
    private static let store = EKEventStore()

    static var authorizationStatus: EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .event)
    }

    static var isAuthorized: Bool { authorizationStatus == .fullAccess }

    /// Shows the macOS Calendar prompt (only the first time — after a
    /// decision the system answers from TCC without asking again).
    static func requestAccess() async throws -> Bool {
        try await store.requestFullAccessToEvents()
    }

    /// Events starting within the next `withinMinutes`, soonest first,
    /// across the chosen calendars. `lookbackMinutes` > 0 also returns events
    /// that started up to that long ago and haven't ended, for the manual
    /// picker. All-day, cancelled and declined events are skipped, and a
    /// meeting in two calendars comes once.
    static func upcoming(withinMinutes: Int = 5, lookbackMinutes: Int = 0) async throws -> [UpcomingEvent] {
        guard isAuthorized else { throw EventKitCalendarError.notAuthorized(authorizationStatus) }
        let now = Date()
        let windowStart = now.addingTimeInterval(-Double(max(0, lookbackMinutes)) * 60)
        let windowEnd = now.addingTimeInterval(Double(max(0, withinMinutes)) * 60)
        // The predicate matches events OVERLAPPING the range; narrow to the
        // start window ourselves so a meeting that began an hour ago doesn't
        // count as "upcoming".
        let found = chosenEvents(from: windowStart, to: windowEnd)
            .filter { event in
                !isDeclined(event)
                    && event.startDate >= windowStart && event.startDate <= windowEnd
                    && (lookbackMinutes == 0 ? event.startDate >= now : event.endDate > now)
            }
        return CalendarEvents.withoutCopies(found.map { makeUpcomingEvent($0, owner: Config.ownerEmail()) })
    }

    /// Every calendar, by account and name.
    static func calendars() -> [CalendarRef] {
        guard isAuthorized else { return [] }
        return store.calendars(for: .event)
            .map { CalendarRef(id: $0.calendarIdentifier, account: $0.source?.title ?? "", name: $0.title) }
            .sorted { ($0.account, $0.name, $0.id) < ($1.account, $1.name, $1.id) }
    }

    /// The timed, not cancelled events in the chosen calendars.
    private static func chosenEvents(from start: Date, to end: Date) -> [EKEvent] {
        guard start < end else { return [] }
        var calendars = store.calendars(for: .event)
        let chosen = Config.macCalendars()
        if !chosen.isEmpty {
            let ids = Set(CalendarRef.resolve(chosen, in: Self.calendars()).map(\.id))
            calendars = calendars.filter { ids.contains($0.calendarIdentifier) }
        }
        // EventKit takes an empty list for every calendar.
        guard !calendars.isEmpty else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendars))
            .filter { !$0.isAllDay && $0.status != .canceled }
    }

    private static func isDeclined(_ event: EKEvent) -> Bool {
        (event.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined }
    }

    /// For --calendars: the meetings the chosen calendars give, copies left
    /// out, and how many copies there were.
    static func chosenMeetings(from: Date, to: Date) -> (events: [UpcomingEvent], copies: Int) {
        guard isAuthorized else { return ([], 0) }
        let all = chosenEvents(from: from, to: to).filter { !isDeclined($0) }.map { makeUpcomingEvent($0, owner: Config.ownerEmail()) }
        let once = CalendarEvents.withoutCopies(all)
        return (once, all.count - once.count)
    }

    /// For --calendars: each calendar's account, name and how many timed
    /// events it has in the range (all, with guests, with the user among
    /// them, with a meeting link). Empty without access.
    static func overview(from: Date, to: Date) -> [String] {
        guard isAuthorized else { return [] }
        let kinds: [EKSourceType: String] = [.local: "local", .exchange: "exchange", .calDAV: "caldav", .mobileMe: "icloud",
                                             .subscribed: "subscribed", .birthdays: "birthdays"]
        let chosen = Config.macCalendars()
        let read = chosen.isEmpty ? Set(calendars().map(\.id)) : Set(CalendarRef.resolve(chosen, in: calendars()).map(\.id))
        return store.calendars(for: .event).map { calendar in
            let ref = CalendarRef(id: calendar.calendarIdentifier, account: calendar.source?.title ?? "", name: calendar.title)
            let events = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: [calendar]))
                .filter { !$0.isAllDay && $0.status != .canceled }
            let guests = events.filter { !($0.attendees ?? []).isEmpty }
            let mine = guests.filter { $0.attendees?.contains { $0.isCurrentUser } == true }
            let links = events.filter { conferencing(in: [$0.url?.absoluteString, $0.location, $0.notes]) != nil }
            return "\(read.contains(ref.id) ? "[x]" : "[ ]") \(calendar.source.map { kinds[$0.sourceType] ?? "other" } ?? "none") | \(calendar.source?.title ?? "-") | \(calendar.title) | \(calendar.allowsContentModifications ? "writable" : "read-only") | \(events.count) events, \(guests.count) with guests, \(mine.count) with you, \(links.count) with a link | \(ref.stored)"
        }.sorted()
    }

    /// The events during a recording, for InviteLookup. Empty without
    /// access.
    static func invites(from start: Date, to end: Date) -> [CalendarInvite] {
        guard isAuthorized else { return [] }
        return chosenEvents(from: start, to: max(end, start.addingTimeInterval(1)))
            .map { event in
                let people = people(in: event).filter { !$0.isCurrentUser }
                return CalendarInvite(
                    title: event.title ?? "", start: event.startDate, end: event.endDate,
                    attendees: people.compactMap(makeAttendee),
                    declined: isDeclined(event))
            }
    }

    /// The guests and the organizer, whom some servers list only as the
    /// organizer; no rooms or groups.
    private static func people(in event: EKEvent) -> [EKParticipant] {
        ((event.attendees ?? []) + [event.organizer].compactMap { $0 })
            .filter { ![.room, .resource, .group].contains($0.participantType) }
    }

    private static func makeAttendee(_ participant: EKParticipant) -> Attendee? {
        let email = participant.url.absoluteString.lowercased().hasPrefix("mailto:")
            ? String(participant.url.absoluteString.dropFirst("mailto:".count)).removingPercentEncoding
            : nil
        guard participant.name != nil || email != nil else { return nil }
        return Attendee(name: participant.name, email: email?.lowercased())
    }

    private static func makeUpcomingEvent(_ event: EKEvent, owner: String?) -> UpcomingEvent {
        // The user may be invited at an address other than their own
        // (work). They get their own one here: it tells them apart from the
        // other person in a 1:1.
        var attendees: [Attendee] = []
        for participant in people(in: event) {
            guard var attendee = makeAttendee(participant) else { continue }
            if participant.isCurrentUser, let owner { attendee.email = owner }
            attendee.name = attendee.name.map(SpeakerSuggestions.firstNameFirst)
            let known = attendees.contains { $0.email != nil && $0.email == attendee.email }
            if !known { attendees.append(attendee) }
        }
        let uid = event.calendarItemExternalIdentifier ?? event.calendarItemIdentifier
        // Outlook's location names Teams; the link is only in the body.
        let teams = event.location?.lowercased().contains("microsoft teams meeting") == true ? "teams" : nil
        return UpcomingEvent(
            calendar_event_id: CalendarEvents.id(icalUID: uid, occurrence: event.occurrenceDate ?? event.startDate),
            ical_uid: uid,
            title: event.title,
            start: event.startDate,
            end: event.endDate,
            url: event.url?.absoluteString,
            location: event.location,
            conferencing: conferencing(in: [event.url?.absoluteString, event.location, event.notes]) ?? teams,
            attendees: attendees.isEmpty ? nil : attendees,
            notes: event.notes
        )
    }

    /// "zoom" | "meet" | "teams" | nil, from the first meeting link found.
    nonisolated static func conferencing(in fields: [String?]) -> String? {
        let text = fields.compactMap { $0 }.joined(separator: "\n").lowercased()
        guard !text.isEmpty else { return nil }
        if text.contains("zoom.us/") || text.contains("zoomgov.com/") { return "zoom" }
        if text.contains("meet.google.com/") { return "meet" }
        if text.contains("teams.microsoft.com/") || text.contains("teams.live.com/") { return "teams" }
        return nil
    }

    nonisolated static func describe(_ status: EKAuthorizationStatus) -> String {
        switch status {
        case .fullAccess: return "granted"
        case .writeOnly: return "add-only — needs full access"
        case .denied: return "denied"
        case .restricted: return "restricted by the system"
        case .notDetermined: return "not requested yet"
        @unknown default: return "unknown"
        }
    }
}
