//
// Reads the call window while a recording runs (Settings › Transcription ›
// "Read the call window for names"; READ_CALL_WINDOW).
//
// Every 2 seconds: find the call window (again every 10 s, or after a
// failed capture, since the meeting window can change), take a screenshot,
// read it (CallFrameReader) and append the derived CallFrame to the slot's
// call.jsonl. The screenshot itself is dropped at once. Frames with nothing
// on them aren't written. A tick that runs long (OCR on a big window takes
// about a second) just delays the next one.
//
// The menu's Call Window list (while recording) shows the windows of the
// last look, the automatic pick ticked; picking another window reads that
// one for the rest of the recording (while it exists; when it closes the
// automatic pick is read again), and "Don't Read a Window" stops reading.
// The pick is not saved.
//
// Best-effort throughout: no window, no grant or a failed read costs a
// frame, never the recording.
//

import CoreGraphics
import Foundation
import os
import Synchronization

private let callLog = Logger(subsystem: "com.jwiderberg.notarie", category: "CallWindow")

enum CallWindowSelection: Equatable, Sendable {
    case automatic
    case window(CGWindowID)
    case none
}

final class CallObserver: @unchecked Sendable {
    static let interval: Double = 2
    static let refindInterval: Double = 10

    struct State: Sendable {
        var selection: CallWindowSelection = .automatic
        /// The windows of the last look, for the menu.
        var candidates: [CallWindowCandidate] = []
        /// The best match of the last look.
        var automatic: CGWindowID?
        /// The window being read.
        var reading: CGWindowID?
        var refindNow = false
    }

    private let url: URL
    private let titleOverride: String?
    private var task: Task<Void, Never>?
    private let state = Mutex(State())

    var snapshot: State { state.withLock { $0 } }

    /// From the menu: read this window, the automatic pick, or none.
    func select(_ selection: CallWindowSelection) {
        state.withLock {
            $0.selection = selection
            $0.refindNow = true
        }
        let described: String
        switch selection {
        case .automatic: described = "automatic"
        case .none: described = "none"
        case .window(let id):
            let label = snapshot.candidates.first(where: { $0.id == id })?.label() ?? "window \(id)"
            described = label
        }
        callLog.notice("call window picked: \(described, privacy: .private)")
    }

    /// `titleOverride` (harness): any window whose title contains it.
    init(url: URL, titleOverride: String? = nil) {
        self.url = url
        self.titleOverride = titleOverride
    }

    func start() {
        task = Task.detached(priority: .utility) { [self] in
            await run()
        }
    }

    func stop() async {
        task?.cancel()
        await task?.value
        task = nil
    }

    private func run() async {
        let url = url, titleOverride = titleOverride
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: url) else {
            callLog.error("can't open \(url.lastPathComponent, privacy: .public)")
            return
        }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()

        var choice: CallWindowChoice?
        var lastFind = Date.distantPast
        var written = 0, failures = 0
        var apps = Set<String>()
        var reportedMissing = false
        var foundTitle: String?
        var lastRejected: [String] = []
        var rejectedLogs = 0
        while !Task.isCancelled {
            let tick = Date()
            let selection = state.withLock { s -> CallWindowSelection in
                let current = s.selection
                if s.refindNow { s.refindNow = false; lastFind = .distantPast }
                return current
            }
            if choice == nil || tick.timeIntervalSince(lastFind) >= Self.refindInterval {
                do {
                    var selected: CGWindowID?
                    if case .window(let id) = selection { selected = id }
                    let search = try await CallWindowLocator.search(titleOverride: titleOverride, selected: selected)
                    choice = selection == .none ? nil : search.choice
                    state.withLock {
                        $0.candidates = search.candidates
                        $0.automatic = search.automatic
                        $0.reading = choice?.window.windowID
                    }
                    // While nothing matches, name the windows passed over and
                    // the apps playing audio (when they change, at most 20
                    // times a recording), so a call app's unexpected title
                    // or a missed playing app shows up in the log.
                    let seen = search.rejected + search.playing
                    if choice == nil, selection != .none, seen != lastRejected, rejectedLogs < 20 {
                        lastRejected = seen
                        rejectedLogs += 1
                        // The titles can be any window the user has open (a private
                        // browser tab), so they stay out of the persisted log; the
                        // apps playing audio are bundle ids.
                        callLog.notice("not a call window: \(search.rejected.joined(separator: "; "), privacy: .private) · playing audio: \(search.playing.joined(separator: ", "), privacy: .public)")
                    }
                } catch {
                    choice = nil
                    if failures == 0 {
                        callLog.error("listing windows failed: \(String(describing: error), privacy: .public)")
                    }
                    failures += 1
                }
                if choice == nil && selection != .none && !reportedMissing {
                    callLog.notice("no call window found")
                    reportedMissing = true
                } else if let found = choice, foundTitle != found.title {
                    callLog.notice("call window: \(found.app, privacy: .public) (\(found.bundleID, privacy: .public))")
                    foundTitle = found.title
                }
                lastFind = tick
            }
            if let current = choice {
                do {
                    let image = try await CallWindowLocator.capture(current)
                    let host = Double(mach_absolute_time()) / HostClock.ticksPerSecond
                    let frame = try CallFrameReader.frame(from: image, app: current.app, host: host, wall: tick)
                    if !(frame.participants.isEmpty && frame.captions.isEmpty && frame.words.isEmpty) {
                        try handle.write(contentsOf: CallFrameLog.encode(frame))
                        written += 1
                        apps.insert(current.app)
                    }
                } catch {
                    failures += 1
                    if failures == 1 {
                        callLog.error("call window read failed: \(String(describing: error), privacy: .public)")
                    }
                    choice = nil
                    state.withLock { $0.reading = nil }
                }
            }
            let wait = Self.interval - Date().timeIntervalSince(tick)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        }
        callLog.notice("call window: \(written, privacy: .public) frames from \(apps.sorted().joined(separator: ","), privacy: .public), \(failures, privacy: .public) failed reads")
    }
}
