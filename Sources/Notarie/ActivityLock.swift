//
// How `notarie --transcribe-file` learns that the app is recording or
// transcribing, without talking to it: the app holds an exclusive flock on
// `outbox/.busy` for as long as it is, and the command only tries the lock.
// A lock dies with its process, so a crashed app never leaves "busy" behind.
//

import Foundation
import os.log

private let activityLog = Logger(subsystem: "com.jwiderberg.notarie", category: "ActivityLock")

/// The app's side. Confined to the main actor by its only caller
/// (`AppDelegate.refreshStatusItem`), which states the truth on every
/// change, so `set` is cheap when nothing changed and retries a lock it
/// could not take.
@MainActor
final class ActivityLock {
    static let shared = ActivityLock(path: ActivityLock.defaultPath)

    nonisolated static var defaultPath: String { Outbox.rootURL.appendingPathComponent(".busy").path }

    private let path: String
    private var fd: Int32 = -1

    init(path: String) { self.path = path }

    var isHeld: Bool { fd >= 0 }

    func set(busy: Bool) {
        if busy {
            guard fd < 0 else { return }
            let opened = open(path, O_CREAT | O_RDWR, 0o600)
            guard opened >= 0 else {
                activityLog.error("busy lock: open failed (errno \(errno, privacy: .public))")
                return
            }
            // Never wait: a command testing the lock holds it for an
            // instant, and the next refresh takes it.
            guard flock(opened, LOCK_EX | LOCK_NB) == 0 else {
                close(opened)
                return
            }
            fd = opened
        } else if fd >= 0 {
            flock(fd, LOCK_UN)
            close(fd)
            fd = -1
        }
    }

    /// The command's side: true while a running Notarie holds the lock.
    /// No file, or one that can't be opened, means nobody does.
    nonisolated static func appIsBusy(path: String = defaultPath) -> Bool {
        let probe = open(path, O_RDONLY)
        guard probe >= 0 else { return false }
        defer { close(probe) }
        if flock(probe, LOCK_SH | LOCK_NB) == 0 {
            flock(probe, LOCK_UN)
            return false
        }
        return errno == EWOULDBLOCK
    }
}
