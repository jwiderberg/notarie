//
// Which calendar events a recording was probably made in, to offer their
// guests' names in the Speakers window (Settings › Calendar › "Suggest
// names from macOS Calendar"; SUGGEST_INVITEES, default off). Looked up by
// time when the window opens, so it works for any recording, linked to an
// event or not. Only shown: nothing is stored, sent, or used as the
// recording's event, whatever the calendar source is.
//

import CryptoKit
import Foundation

struct CalendarInvite: Sendable {
    let title: String
    let start: Date
    let end: Date
    /// The guests and the organizer, without the user, rooms and groups.
    let attendees: [Attendee]
    /// The user said no.
    var declined = false
}

enum InviteLookup {
    /// Events with the recording's title if there are any, else the ones
    /// (not declined) that cover at least half of it: double-booked or
    /// back-to-back meetings can be more than one. Events without guests
    /// (focus time, reminders) say nothing about who spoke.
    static func match(_ invites: [CalendarInvite], title: String, start: Date, end: Date) -> [CalendarInvite] {
        let length = max(end.timeIntervalSince(start), 1)
        func overlap(_ invite: CalendarInvite) -> TimeInterval {
            min(invite.end, start.addingTimeInterval(length)).timeIntervalSince(max(invite.start, start))
        }
        let during = invites.filter { !$0.attendees.isEmpty && overlap($0) > 0 }
        let wanted = key(title)
        let named = during.filter { !wanted.isEmpty && key($0.title) == wanted }
        return named.isEmpty ? during.filter { !$0.declined && overlap($0) >= length / 2 } : named
    }

    /// Letters and digits only: a title typed or read elsewhere differs in
    /// spaces, dashes and case.
    static func key(_ title: String) -> String {
        title.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

/// A calendar the user chose, as stored in `macCalendars`. macOS gives a
/// calendar a new identifier after a full sync, so it is also found by its
/// account and name. Each part is percent-encoded: the setting is a
/// comma-separated list.
struct CalendarRef: Sendable, Equatable {
    let id: String
    let account: String
    let name: String

    init(id: String, account: String, name: String) {
        self.id = id
        self.account = account
        self.name = name
    }

    init?(stored: String) {
        let parts = stored.split(separator: "|", omittingEmptySubsequences: false).map { String($0).removingPercentEncoding }
        guard parts.count == 3, let id = parts[0], let account = parts[1], let name = parts[2] else { return nil }
        self.init(id: id, account: account, name: name)
    }

    var stored: String {
        [id, account, name].map { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }.joined(separator: "|")
    }

    /// The chosen ones among `available`. One whose identifier is gone is
    /// found by account and name, but only when exactly one fits. When none
    /// is left the result is empty: never every calendar.
    static func resolve(_ chosen: [CalendarRef], in available: [CalendarRef]) -> [CalendarRef] {
        let found = chosen.compactMap { ref -> String? in
            if available.contains(where: { $0.id == ref.id }) { return ref.id }
            let same = available.filter { $0.account == ref.account && $0.name == ref.name }
            return same.count == 1 ? same[0].id : nil
        }
        return available.filter { found.contains($0.id) }
    }
}

enum CalendarEvents {
    /// The event's id in the record prompt, meta.json and what is
    /// delivered: the same for one occurrence on every read, in every
    /// calendar and on every Mac, also after it is moved. A receiving side
    /// can use it as a key, so it must not change.
    static func id(icalUID: String, occurrence: Date) -> String {
        let key = "\(icalUID)|\(Int(occurrence.timeIntervalSince1970))"
        return "ext:" + SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Each meeting once, soonest first. The same meeting in two calendars
    /// has the same id, or, when one is a copy with an id of its own, the
    /// same title and times. The one with most guests stays.
    static func withoutCopies(_ events: [UpcomingEvent]) -> [UpcomingEvent] {
        func guests(_ event: UpcomingEvent) -> Int { event.attendees?.count ?? 0 }
        func same(_ a: UpcomingEvent, _ b: UpcomingEvent) -> Bool {
            if let id = a.calendar_event_id, id == b.calendar_event_id { return true }
            let title = InviteLookup.key(a.title ?? "")
            return !title.isEmpty && title == InviteLookup.key(b.title ?? "") && a.start == b.start && a.end == b.end
        }
        var kept: [UpcomingEvent] = []
        for event in events {
            if let i = kept.firstIndex(where: { same($0, event) }) {
                if guests(event) > guests(kept[i]) { kept[i] = event }
            } else {
                kept.append(event)
            }
        }
        return kept.sorted { $0.start < $1.start }
    }
}
