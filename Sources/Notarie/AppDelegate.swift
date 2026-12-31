//
// Menubar UI for Notarie.
//
// NSStatusItem with three states:
//   Idle         → mic icon, no label
//   Recording    → red circle + elapsed mm:ss
//   Transcribing → waveform icon, menu shows "Transcribing: <title>…"
//
// State is held by AppDelegate (recording in RecordingSession) and by
// `transcriptions` (TranscriptionQueue): only one transcription runs at a
// time, later jobs wait in order, and the menu points at the running one.
//

import AppKit
import Carbon.HIToolbox
import Foundation
import os.log

private let appLog = Logger(subsystem: "com.jwiderberg.notarie", category: "App")
private let calendarLog = Logger(subsystem: "com.jwiderberg.notarie", category: "Calendar")

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let session = RecordingSession()
    private var recordingTimer: Timer?
    // Hidden mode: a click on the red dot hides the counter and level bars
    // (and shows them again), for screen sharing. Kept until the app quits.
    private var counterHidden = false
    // ⌃⌥⌘R: start a recording named after the time, or stop the current one.
    private var quickRecordHotKey: GlobalHotKey?
    private var recordingsWindow: RecordingsWindowController?
    private var voicesWindow: VoicesWindowController?

    // Calendar prompt loop. Polls the calendar (EventKit) for soon-to-start
    // meetings and offers to record them. promptedEventIDs keeps us from re-prompting
    // the same event every poll.
    private var calendarTimer: Timer?
    private var promptedEventIDs: Set<String> = []

    // Guards the sustained-silence auto-stop from re-firing during the
    // async stop. Reset when a new recording starts.
    private var isAutoStopping = false

    // One "microphone stopped" alert per recording. The mic restarts itself
    // on route changes; the alert fires only if it stays dead for 10 s.
    private var micStallAlerted = false
    // One "mic is delivering digital silence" alert per recording: buffers
    // keep arriving but every sample is zero for 2 min after the mic had
    // signal — the dead-but-alive signature (Continuity mic on a call, a
    // VPIO-over-Bluetooth input). A quiet room still has a noise floor.
    private var micZeroAlerted = false
    private static let micZeroAlertSeconds: TimeInterval = 120
    private var systemStallAlerted = false
    private var writerFailureAlerted = false
    // Call audio was recorded with the engine in use, now or in an earlier
    // recording: its permission works, so a silent call track is not
    // alerted about (SilenceCheck).
    private var callAudioHeard = false

    // Guards against two stop paths (manual Stop + external SCStream stop)
    // both calling session.stop() on the same recording, which would
    // double-transcribe. Set on MainActor before the stop's first await.
    private var isStopping = false
    private var stopTask: Task<Void, Never>?

    // AppKit termination is synchronous, but a clean recording stop is not.
    // Keep the app alive long enough to flush both writers and persist
    // ended_at, with a bounded escape hatch if capture shutdown wedges.
    private var terminationDeadlineTask: Task<Void, Never>?
    private var terminationReplyPending = false
    private static let terminationDeadlineNanoseconds: UInt64 = 15_000_000_000
    private var recoveryRetryTask: Task<Void, Never>?

    // Cached count of recordings with a pending delivery, for the menu
    // badge. The menu is rebuilt on every state change (refreshStatusItem:
    // recording start and stop, each transcription job, deliveries, menu
    // toggles), so scanning the outbox from disk each time is
    // wasteful. Invalidated (→ nil) whenever the pending set changes: a new
    // transcript payload is written, or a sink delivers. nil = recompute.
    private var cachedPendingDeliveryCount: Int?

    // Auto-retry timer for pending deliveries (mr#3). 5 min cadence;
    // SinkDispatcher + RetrySchedule decide which sinks are due based on
    // each one's persisted attempt count + last-attempt timestamp.
    private var deliveryRetryTimer: Timer?
    private static let deliveryRetryTickInterval: TimeInterval = 5 * 60

    // The transcription jobs, one at a time and in order
    // (TranscriptionQueue.swift). The queue decides when a job runs and
    // with which model; what a job does is `transcribe(_:progress:)` here.
    private lazy var transcriptions: TranscriptionQueue = {
        let queue = TranscriptionQueue()
        queue.countAttempt = { slot in
            // Three strikes and the launch resume leaves the slot alone;
            // TranscriptionJob.finish clears the count on success.
            do {
                try Outbox.mutateMeta(slot) {
                    $0.transcription_failures = ($0.transcription_failures ?? 0) + 1
                }
            } catch {
                appLog.error("transcription: couldn't record the attempt for \(slot.slug, privacy: .public): \(LogSafe.code(error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            }
        }
        queue.queued = { job in
            do {
                try Outbox.mutateMeta(job.slot) { $0.queued_model = job.model.rawValue }
            } catch {
                appLog.error("transcription: couldn't record the model for \(job.slot.slug, privacy: .public): \(LogSafe.code(error), privacy: .public) \(String(describing: error), privacy: .private)")
            }
        }
        queue.fellBackToLocal = { job in
            appLog.notice("transcription: cloud transcription was turned off while \(job.slot.slug, privacy: .public) waited; using \(job.model.rawValue, privacy: .public) on this Mac")
        }
        queue.work = { [weak self] job, progress in
            await self?.transcribe(job, progress: progress)
        }
        queue.changed = { [weak self] in
            guard let self else { return }
            refreshStatusItem()
            // refreshStatusItem leaves the window alone while a recording runs.
            recordingsWindow?.reload()
        }
        queue.progressed = { [weak self] in self?.showTranscriptionProgress() }
        return queue
    }()
    // Updates from the GitHub releases (AppUpdate.swift): the daily check
    // while the setting is on, and the release to offer.
    private lazy var updater: Updater = {
        let updater = Updater()
        updater.changed = { [weak self] in
            self?.refreshStatusItem()
            self?.settingsWindow?.reloadUpdates()
        }
        return updater
    }()
    // The compression tail of the job that just finished transcribing;
    // quitting waits for it.
    private var compressionTask: Task<Void, Never>?

    // The "Transcribing…" menu header, held weakly so progress ticks
    // update it in place instead of rebuilding the whole menu.
    private weak var transcribingHeaderItem: NSMenuItem?

    // The Voice Memos picker, retained while open (a window controller
    // with no owner is deallocated and its window vanishes).
    private var voiceMemoImportWindow: VoiceMemoImportWindowController?
    private var settingsWindow: SettingsWindowController?
    private var onboardingWindow: OnboardingWindowController?

    // fd holding the single-instance flock on outbox/.lock. Never closed:
    // the kernel drops the lock when the process exits, however it exits.
    private var instanceLockFD: Int32 = -1

    nonisolated static func systemAudioPermissionName(for engine: SystemAudioEngineKind) -> String {
        switch engine {
        case .sck: "Screen Recording"
        case .taps: "System Audio Recording"
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before the lock: the lock file is in the folder a rename moves.
        if PreviousName.moveInIfNeeded() == .oldAppRunning, let previous = BuildFlavor.previousName {
            let alert = NSAlert()
            alert.messageText = "Quit \(previous.displayName) first."
            alert.informativeText = "\(Self.appName) is the new name of \(previous.displayName). Quit \(previous.displayName), then open \(Self.appName) again, and its recordings and settings move over."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        // A second instance would "recover" the first one's live recording
        // (no ended_at, raw .caf files), transcribe it, and compressAudio
        // would unlink the .caf the first instance is still writing. So the
        // lock comes before anything touches the outbox.
        // Fails closed: if the lock cannot even be created, running unlocked
        // would reintroduce the exact loss the lock prevents.
        if case .acquired = acquireInstanceLock() {} else {
            let alert = NSAlert()
            switch acquireInstanceLockResult {
            case .failed:
                alert.messageText = "Notarie couldn't open its working folder."
                alert.informativeText = "Quit and reopen Notarie. If this keeps happening, check that you have access to the Notarie folder in Library/Application Support."
            default:
                alert.messageText = "Notarie is already running."
            }
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        NSApp.mainMenu = Self.makeMainMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = Self.idleIcon()
            button.image?.isTemplate = true
            button.imagePosition = .imageLeading
            // Fixed-width font for the " 0:42 ▆ ▁" counter: in the
            // proportional menu bar font the digits, the level bars and ✗
            // have different widths, so the item jittered every second.
            button.font = .monospacedSystemFont(
                ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
            button.toolTip = Self.appName
        }
        item.menu = makeMenu()
        statusItem = item
        quickRecordHotKey = GlobalHotKey(
            keyCode: kVK_ANSI_R, modifiers: cmdKey | optionKey | controlKey, label: "⌃⌥⌘R"
        ) { [weak self] in
            self?.quickRecordToggle()
        }
        session.onUnexpectedStop = { [weak self] in
            self?.handleExternalStop()
        }
        // First run: setup comes before the calendar poll, so the first
        // thing a new user sees isn't a record prompt for a source they
        // haven't chosen yet. The poll starts from Finish (the window's
        // close handler), never from launch or a source change before then.
        if Settings.shared.onboardingCompleted {
            startCalendarPollingIfConfigured()
        } else {
            showOnboarding()
        }
        NotificationCenter.default.addObserver(forName: .calendarSourceDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartCalendarPolling() }
        }
        startDeliveryRetryTimer()
        updater.settingChanged()
        // Recovery before pruning: an interrupted recording has no
        // transcript yet, and pruning must see it as the finished slot it
        // is about to become, not as stale audio.
        Outbox.removeCompressionTemporaryFiles()
        finishInterruptedWrites()
        if VoiceStore.shared.exists { writePendingNames(alerting: false) }
        let recoveredSlugs = recoverInterruptedRecordings()
        resumeUntranscribedRecordings(excluding: recoveredSlugs)
        Outbox.pruneOldRecordings(keepDays: Config.recordingsKeepDays())
        pruneVoices()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // A job in its compression tail falls through to the bounded wait
        // below: its transcript is already written, so "continues at the
        // next launch" would be false and the .part file would be orphaned.
        if !session.isRunning, stopTask == nil, compressionTask == nil,
           transcriptions.isBusy {
            let title = transcriptions.titleForQuit ?? "Recording"
            let alert = NSAlert()
            alert.messageText = "A transcription is running"
            alert.informativeText = "\"\(title)\" is still being transcribed. It will continue at the next launch."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
        }
        guard session.isRunning || stopTask != nil || compressionTask != nil else { return .terminateNow }
        guard !terminationReplyPending else { return .terminateLater }

        terminationReplyPending = true
        let pendingStop = session.isRunning || stopTask != nil ? beginStoppingRecording() : nil
        let pendingCompression = compressionTask
        Task { @MainActor [self] in
            await pendingStop?.value
            await pendingCompression?.value
            replyToTerminationRequest(timedOut: false)
        }
        terminationDeadlineTask = Task { @MainActor [self] in
            do {
                try await Task.sleep(nanoseconds: Self.terminationDeadlineNanoseconds)
            } catch {
                return
            }
            replyToTerminationRequest(timedOut: true)
        }
        return .terminateLater
    }

    private func replyToTerminationRequest(timedOut: Bool) {
        guard terminationReplyPending else { return }
        terminationReplyPending = false
        if timedOut {
            appLog.error("quit: recording stop did not finish within 15s; terminating with recoverable raw audio")
        }
        terminationDeadlineTask?.cancel()
        terminationDeadlineTask = nil
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    /// Takes an exclusive, non-blocking flock on outbox/.lock. .heldByOther
    /// when another instance holds it; .failed when the directory or file
    /// can't be created or locked. Both stop the launch: an unlocked instance
    /// could still destroy a live recording, and an outbox it can't write
    /// couldn't hold a recording anyway.
    enum InstanceLockResult { case acquired, heldByOther, failed(String) }
    private var acquireInstanceLockResult: InstanceLockResult = .failed("not attempted")

    private func acquireInstanceLock() -> InstanceLockResult {
        var result = tryAcquireInstanceLock()
        // Opened by the copy this one replaced (an update): that copy is
        // quitting and still holds the lock for a moment. Wait for it, a
        // bounded time, before saying "already running".
        let defaults = UserDefaults.standard
        let wait = AppUpdate.lockWait(until: defaults.double(forKey: AppUpdate.relaunchKey))
        defaults.removeObject(forKey: AppUpdate.relaunchKey)
        if case .heldByOther = result, wait > 0 {
            appLog.notice("instance lock held by the copy this one replaces; waiting for it to quit")
            let deadline = Date().addingTimeInterval(wait)
            while case .heldByOther = result, Date() < deadline {
                usleep(250_000)
                result = tryAcquireInstanceLock()
            }
        }
        if case .heldByOther = result { appLog.notice("instance lock held by another Notarie; exiting") }
        acquireInstanceLockResult = result
        return result
    }

    private func tryAcquireInstanceLock() -> InstanceLockResult {
        do {
            try FileManager.default.createDirectory(at: Outbox.rootURL, withIntermediateDirectories: true)
        } catch {
            appLog.error("instance lock: couldn't create outbox: \(LogSafe.code(error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            return .failed("Couldn't create \(Outbox.rootURL.path): \(error.localizedDescription)")
        }
        let path = Outbox.rootURL.appendingPathComponent(".lock").path
        let fd = open(path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else {
            let err = errno
            appLog.error("instance lock: open failed (errno \(err, privacy: .public))")
            return .failed("Couldn't open \(path) (errno \(err)).")
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let err = errno
            close(fd)
            if err == EWOULDBLOCK {
                return .heldByOther
            }
            appLog.error("instance lock: flock failed (errno \(err, privacy: .public))")
            return .failed("flock on \(path) failed (errno \(err)).")
        }
        instanceLockFD = fd
        appLog.notice("instance lock acquired (pid \(getpid(), privacy: .public))")
        return .acquired
    }

    /// A recording the app died in the middle of (crash, force-quit, power
    /// loss) leaves raw .caf captures and a meta.json with no ended_at. The
    /// partial CAFs are readable as-is, so finish the slot: stamp ended_at
    /// from the capture files' modification time and transcribe + upload
    /// it like any other recording. Nothing recorded is ever left to rot.
    @discardableResult
    private func recoverInterruptedRecordings(
        only slugs: Set<String>? = nil,
        scheduleRecentRetry: Bool = true
    ) -> Set<String> {
        let fm = FileManager.default
        var tooRecent: Set<String> = []
        var queuedSlugs: Set<String> = []
        for slot in Outbox.listSlots() {
            if let slugs, !slugs.contains(slot.slug) { continue }
            if session.slot?.slug == slot.slug {
                appLog.notice("recovery: leaving live recording \(slot.slug, privacy: .public) alone")
                continue
            }
            guard let meta = try? Outbox.readMeta(from: slot.metaURL), meta.ended_at == nil,
                  !meta.isSingleStream else { continue }
            let captures = [slot.micAudioURL, slot.systemAudioURL].filter { fm.fileExists(atPath: $0.path) }
            guard !captures.isEmpty else { continue }
            let endedAt = captures.compactMap {
                (try? fm.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date
            }.max() ?? Date()
            // A capture written in the last minute is probably still live
            // (another process recording into it despite the lock): leave it.
            let idle = Date().timeIntervalSince(endedAt)
            if idle < 60 {
                appLog.notice("recovery: skipping \(slot.slug, privacy: .public), capture modified \(Int(idle), privacy: .public)s ago")
                tooRecent.insert(slot.slug)
                continue
            }
            do {
                try Outbox.mutateMeta(slot) { $0.ended_at = endedAt }
            } catch {
                appLog.error("recovery: couldn't write meta for \(slot.slug, privacy: .public): \(LogSafe.code(error), privacy: .public) \(error.localizedDescription, privacy: .private)")
                continue
            }
            let minutes = Int(endedAt.timeIntervalSince(meta.started_at) / 60)
            appLog.error("recovered interrupted recording \(slot.slug, privacy: .public) (\(minutes, privacy: .public) min); transcribing")
            let alert = NSAlert()
            alert.messageText = "Recovered an interrupted recording"
            alert.informativeText = "\"\(meta.title)\" (\(minutes) min) was still recording when Notarie last quit. The audio was saved and is being transcribed now."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            startTranscription(slot: slot, title: meta.title, model: resumeModel(meta))
            queuedSlugs.insert(slot.slug)
        }
        if scheduleRecentRetry, !tooRecent.isEmpty {
            recoveryRetryTask?.cancel()
            let retrySlugs = tooRecent
            recoveryRetryTask = Task { @MainActor [self] in
                do {
                    try await Task.sleep(nanoseconds: 65_000_000_000)
                } catch {
                    return
                }
                recoveryRetryTask = nil
                recoverInterruptedRecordings(only: retrySlugs, scheduleRecentRetry: false)
            }
        }
        return queuedSlugs
    }

    /// Resume slots that reached a clean stop but never finished writing a
    /// transcript (for example, because the app quit during transcription).
    /// Recovery has already stamped interrupted captures, and pruning runs
    /// only after these jobs have been queued.
    private func resumeUntranscribedRecordings(excluding excludedSlugs: Set<String> = []) {
        let fm = FileManager.default
        var slots: [String: (slot: OutboxSlot, meta: RecordingMeta)] = [:]
        var leftovers: [TranscriptionQueue.Leftover] = []
        for slot in Outbox.listSlots() {
            guard let meta = try? Outbox.readMeta(from: slot.metaURL) else { continue }
            let hasMic = fm.fileExists(atPath: slot.micAudioReadURL.path)
            let hasSystem = fm.fileExists(atPath: slot.systemAudioReadURL.path)
            slots[slot.slug] = (slot, meta)
            leftovers.append(TranscriptionQueue.Leftover(
                slug: slot.slug, startedAt: meta.started_at, ended: meta.ended_at != nil,
                transcribed: meta.transcription != nil || fm.fileExists(atPath: slot.transcriptURL.path),
                hasAudio: meta.isSingleStream ? hasSystem : (hasMic || hasSystem),
                failures: meta.transcription_failures ?? 0))
        }
        let plan = TranscriptionQueue.resumable(leftovers, live: session.slot?.slug, excluding: excludedSlugs)
        for slug in plan.givenUp {
            appLog.notice("transcription resume: skipping \(slug, privacy: .public) after \(slots[slug]?.meta.transcription_failures ?? 0, privacy: .public) failures")
        }
        for slug in plan.queue {
            guard let (slot, meta) = slots[slug] else { continue }
            appLog.notice("transcription resume: queued \(slug, privacy: .public) (\(meta.title, privacy: .public))")
            startTranscription(slot: slot, title: meta.title, model: resumeModel(meta))
        }
    }

    /// The model for a recording that launch picks up again: the one it was
    /// queued with, never a cloud default chosen since.
    private func resumeModel(_ meta: RecordingMeta) -> TranscriptionModel {
        TranscriptionQueue.resumeModel(queued: meta.queued_model, defaultModel: Config.defaultModel())
    }

    // MARK: Calendar prompt loop

    /// The source the poll reads: the user's choice.
    private var activeCalendarSource: CalendarSource {
        Settings.shared.calendarSource
    }

    private func restartCalendarPolling() {
        calendarTimer?.invalidate()
        calendarTimer = nil
        startCalendarPollingIfConfigured()
    }

    private func startCalendarPollingIfConfigured() {
        // Single choke point for every start/restart (launch, source change
        // while onboarding is open, the window closing): until setup is
        // finished the poll must not run, or a half-configured source would
        // prompt to record before the user has chosen anything.
        guard Settings.shared.onboardingCompleted else { return }
        guard activeCalendarSource != .off, calendarTimer == nil else { return }
        // Poll a touch more often than the lead time so a meeting can't slip
        // through between ticks.
        pollCalendar()
        calendarTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.pollCalendar() }
        }
    }

    private func pollCalendar() {
        switch activeCalendarSource {
        case .eventkit: pollEventKitCalendar()
        case .off: return
        }
    }

    private func pollEventKitCalendar() {
        // Not granted (yet): nothing to read, and nothing to nag about —
        // Settings › Calendar shows the status. The timer keeps ticking so a
        // grant made while the app runs is picked up within a minute.
        guard EventKitCalendar.isAuthorized else { return }
        Task { @MainActor in
            let events: [UpcomingEvent]
            do {
                events = try await EventKitCalendar.upcoming(withinMinutes: Config.calendarPromptMinutes())
            } catch {
                calendarLog.error("eventkit calendar poll failed: \(LogSafe.code(error), privacy: .public) \(String(describing: error), privacy: .private)")
                return
            }
            self.offerToRecord(from: events)
        }
    }

    /// Prompts for the first not-yet-seen recordable event, whichever
    /// source the events came from.
    private func offerToRecord(from events: [UpcomingEvent]) {
        // Don't interrupt an in-progress recording. A running
        // transcription is fine — the new recording queues behind it.
        guard !session.isRunning else { return }
        // Drop remembered IDs no longer in the window so the set can't
        // grow without bound over a multi-day run. An event that has
        // started drops out of this future-only window and won't return,
        // so pruning it can't cause a re-prompt.
        promptedEventIDs.formIntersection(events.compactMap(\.calendar_event_id))
        for event in events {
            guard let id = event.calendar_event_id, !promptedEventIDs.contains(id) else { continue }
            // Only auto-prompt for events with an online meeting link
            // (a conferencing tag). Skips in-person meetings, lunches,
            // link-less 1:1s, reminders, birthdays — see
            // isRecordableMeeting. Mark seen either way so it isn't
            // re-evaluated every tick.
            promptedEventIDs.insert(id)
            guard Self.isRecordableMeeting(event) else { continue }
            promptToRecord(event)
            break   // one prompt per tick
        }
    }

    private func promptToRecord(_ event: UpcomingEvent) {
        NSApp.activate(ignoringOtherApps: true)
        let title = event.title ?? "Meeting"
        let mins = max(0, Int(event.start.timeIntervalSinceNow / 60))
        let alert = NSAlert()
        alert.messageText = "\(title) starts in \(mins) min"
        alert.informativeText = "Start recording this meeting?"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Start Recording")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        guard !session.isRunning else { return }
        let tag = CalendarTag(event: event)
        // Route through startSession (not session.start directly) so the
        // calendar-prompt flow gets the same isAutoStopping reset + preflight
        // silence check as a manual start.
        Task { @MainActor in await startSession(title: title, tag: tag) }
    }

    private func handleExternalStop() {
        // The selected system-audio engine stopped outside our control
        // (capture stopped or permission revoked). Flush mic, write meta.json,
        // alert the user, then transcribe the partial anyway — they'll at least
        // get something for what was captured.
        guard session.isRunning else { return }
        Task { @MainActor in
            guard !isStopping else { return }
            isStopping = true
            defer { isStopping = false }
            let title = session.meta?.title ?? "untitled"
            let engine = session.systemAudioEngineKind()
            do {
                let slot = try await session.stop()
                refreshStatusItem()
                let alert = NSAlert()
                alert.messageText = "Recording stopped because call audio was lost."
                let permission = Self.systemAudioPermissionName(for: engine)
                alert.informativeText = "Notarie saved what it recorded and will transcribe it now. Check Notarie's access under System Settings › Privacy & Security › \(permission), then start a new recording."
                alert.alertStyle = .critical
                alert.addButton(withTitle: "OK")
                alert.runModal()
                startTranscription(slot: slot, title: title)
            } catch {
                refreshStatusItem()
                presentError("Couldn't clean up after external stop.", error: error)
            }
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        // Recording stays available during setup (it is the core feature
        // and has its own prompts); this is the way back into the window
        // after closing it early.
        if !Settings.shared.onboardingCompleted {
            menu.addItem(NSMenuItem(title: "Finish Setup…", action: #selector(finishSetup), keyEquivalent: ""))
            menu.addItem(NSMenuItem.separator())
        }
        if session.isRunning {
            let title = session.meta?.title ?? "recording"
            let header = NSMenuItem(title: "Recording: \(title)", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            menu.addItem(
                NSMenuItem(
                    title: "Stop Recording",
                    action: #selector(stopRecording),
                    keyEquivalent: "s"
                )
            )
            if let observer = session.callWindowObserver {
                menu.addItem(makeCallWindowMenuItem(observer.snapshot))
            }
        } else {
            menu.addItem(
                NSMenuItem(
                    title: "Start Recording…",
                    action: #selector(startRecording),
                    keyEquivalent: "r"
                )
            )
            // Shows the global shortcut; works from any app, not only here.
            let quick = NSMenuItem(
                title: "Quick Recording",
                action: #selector(quickRecordFromMenu),
                keyEquivalent: "r"
            )
            quick.keyEquivalentModifierMask = [.control, .option, .command]
            quick.toolTip = "Starts a recording named by the time, with no questions"
            menu.addItem(quick)
            // The newest recordings, one click from their window; what can
            // be done with one is there, not in submenus.
            let recent = recordingItems(limit: 3)
            menu.addItem(.separator())
            if !recent.isEmpty {
                menu.addItem(.sectionHeader(title: "Recent"))
                for item in recent {
                    let row = NSMenuItem(title: item.title, action: #selector(showRecording(_:)), keyEquivalent: "")
                    row.subtitle = RecordingsList.subtitle(item, now: Date())
                    let image = NSImage(systemSymbolName: item.state.symbol, accessibilityDescription: item.status)
                    row.image = image?.withSymbolConfiguration(.init(hierarchicalColor: RecordingsWindowController.tint(item.state)))
                    row.representedObject = item.slug
                    menu.addItem(row)
                }
            }
            // Always there: with no recordings yet the window says so and
            // still leads to the folder in Finder.
            menu.addItem(
                NSMenuItem(
                    title: "Show All Recordings…",
                    action: #selector(showRecordings),
                    keyEquivalent: "0"
                )
            )
            menu.addItem(.separator())
            menu.addItem(
                NSMenuItem(
                    title: "Import Voice Memos…",
                    action: #selector(importVoiceMemos),
                    keyEquivalent: "i"
                )
            )
            menu.addItem(
                NSMenuItem(
                    title: "Transcribe Audio File…",
                    action: #selector(importAudioFiles),
                    keyEquivalent: "t"
                )
            )
            menu.addItem(.separator())
            if let voices = makeVoicesMenuItem() {
                menu.addItem(voices)
            }
            if let release = updater.available {
                menu.addItem(NSMenuItem(title: "Update to Notarie \(release.version)…", action: #selector(installUpdate), keyEquivalent: ""))
            }
            menu.addItem(
                NSMenuItem(
                    title: "Settings…",
                    action: #selector(showSettings),
                    keyEquivalent: ","
                )
            )
            let pending = pendingDeliveryCount()
            if pending > 0 {
                menu.addItem(
                    NSMenuItem(
                        title: pending == 1 ? "Save 1 Transcript Again" : "Save \(pending) Transcripts Again",
                        action: #selector(retryPendingDeliveries),
                        keyEquivalent: "u"
                    )
                )
            }
        }
        // Transcription runs alongside either state above (a recording can
        // start while the previous meeting is still being transcribed), so
        // its header is appended rather than being a state of its own.
        if let transcribingTitle = transcriptions.running?.title {
            menu.addItem(NSMenuItem.separator())
            let header = NSMenuItem(title: transcribingHeaderTitle(transcribingTitle), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            transcribingHeaderItem = header
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(
            NSMenuItem(
                title: "Quit Notarie",
                action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"
            )
        )
        for item in menu.items where item.action != nil && item.action != #selector(NSApplication.terminate(_:)) {
            item.target = self
        }
        return menu
    }

    private func refreshStatusItem() {
        // Every change of state comes through here, so this is where
        // `--transcribe-file` learns to stay away (ActivityLock.swift).
        ActivityLock.shared.set(busy: session.isRunning || transcriptions.isBusy)
        let menu = makeMenu()
        guard let button = statusItem.button else {
            statusItem.menu = menu
            return
        }
        if session.isRunning {
            // No menu on the item: the click comes to statusItemClicked.
            statusItem.menu = nil
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        } else {
            statusItem.menu = menu
            button.action = nil
            button.toolTip = Self.appName
            // Not while recording: this runs every second then.
            recordingsWindow?.reload()
        }

        if session.isRunning, let startedAt = session.meta?.started_at {
            let image = Self.recordingIcon()
            image?.isTemplate = false
            button.image = image
            let micBar = Self.levelBar(for: session.micPeak())
            let sysBar = Self.levelBar(for: session.systemPeak())
            button.title = StatusItemPolicy.recordingTitle(
                elapsed: Self.elapsedString(since: startedAt), micBar: micBar, systemBar: sysBar,
                hidden: counterHidden)
            button.toolTip = "Recording. Click to hide or show the timer. Option-click for the menu. ⌃⌥⌘R stops the recording."
            startRecordingTimer()
        } else if transcriptions.isTranscribing {
            let image = Self.transcribingIcon()
            image?.isTemplate = true
            button.image = image
            button.title = transcriptions.progressPct > 0 ? " \(transcriptions.progressPct)%" : ""
            stopRecordingTimer()
        } else {
            let image = Self.idleIcon()
            image?.isTemplate = true
            button.image = image
            button.title = ""
            stopRecordingTimer()
        }
    }

    /// A menu bar app shows no menu bar of its own, but ⌘X/⌘C/⌘V/⌘A/⌘Z in
    /// a text field are still menu key equivalents: without an Edit menu in
    /// mainMenu there is nothing to send paste: to, and the memo titles, the
    /// import title dialog and the API key field could not be pasted into.
    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        // The first item is the app menu. It stays empty: a ⌘Q there would
        // stop a recording whenever one of the app's windows had focus.
        let appItem = NSMenuItem()
        appItem.submenu = NSMenu()
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        return main
    }

    /// "Call Window ▸" while recording with the call window read: the
    /// window being read in the title, then Automatic (with what it found),
    /// the open windows (recognised call windows first, at most 20) and
    /// Don't Read a Window. Tags: -1 automatic, -2 none, else the window id.
    private func makeCallWindowMenuItem(_ state: CallObserver.State) -> NSMenuItem {
        let reading = state.candidates.first(where: { $0.id == state.reading })
        let title: String
        switch state.selection {
        case .none: title = "Meeting Window: Off"
        default: title = "Meeting Window: \(reading?.label(limit: 40) ?? "None Found")"
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let automaticFound = state.candidates.first(where: { $0.id == state.automatic })
        let automatic = NSMenuItem(title: "Automatic (\(automaticFound?.label(limit: 50) ?? "None Found"))",
                                   action: #selector(selectCallWindow(_:)), keyEquivalent: "")
        automatic.tag = -1
        automatic.state = state.selection == .automatic ? .on : .off
        sub.addItem(automatic)
        sub.addItem(NSMenuItem.separator())
        for candidate in state.candidates.prefix(20) {
            let row = NSMenuItem(title: candidate.label() + (candidate.playing ? " 🔊" : ""),
                                 action: #selector(selectCallWindow(_:)), keyEquivalent: "")
            row.tag = Int(candidate.id)
            row.state = state.selection == .window(candidate.id) ? .on : .off
            row.target = self
            sub.addItem(row)
        }
        if state.candidates.isEmpty {
            let empty = NSMenuItem(title: "No Meeting Windows Found", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            sub.addItem(empty)
        }
        sub.addItem(NSMenuItem.separator())
        let none = NSMenuItem(title: "Don't Read a Window", action: #selector(selectCallWindow(_:)), keyEquivalent: "")
        none.tag = -2
        none.state = state.selection == .none ? .on : .off
        sub.addItem(none)
        for row in sub.items where row.action != nil { row.target = self }
        item.submenu = sub
        return item
    }

    @objc private func selectCallWindow(_ sender: NSMenuItem) {
        guard let observer = session.callWindowObserver else { return }
        switch sender.tag {
        case -1: observer.select(.automatic)
        case -2: observer.select(.none)
        default: observer.select(.window(CGWindowID(sender.tag)))
        }
    }

    /// A click on the status item while recording. Plain click: hidden mode
    /// on/off. Option- or Control-click (or a secondary click): the menu.
    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let flags = event?.modifierFlags ?? []
        if StatusItemPolicy.clickOpensMenu(
            isRightClick: event?.type == .rightMouseUp,
            option: flags.contains(.option), control: flags.contains(.control)
        ) {
            // Built afresh: the Call Window list changes during a call.
            let menu = makeMenu()
            // Attach the menu only for this click; performClick shows it
            // and returns when it closes.
            statusItem.menu = menu
            sender.performClick(nil)
            if session.isRunning { statusItem.menu = nil }
            return
        }
        counterHidden.toggle()
        appLog.notice("counter \(self.counterHidden ? "hidden" : "shown", privacy: .public)")
        refreshStatusItem()
    }

    /// ⌃⌥⌘R from any app: stop the recording that is on, or start one named
    /// "Recording <date> <time>" without the title dialog or calendar picker.
    @objc private func quickRecordFromMenu() { quickRecordToggle() }

    private func quickRecordToggle() {
        if session.isRunning {
            appLog.notice("hotkey: stopping recording")
            _ = beginStoppingRecording()
            return
        }
        guard !isStopping else { return }
        let title = StatusItemPolicy.quickRecordingTitle(at: Date())
        appLog.notice("hotkey: starting \(title, privacy: .public)")
        Task { @MainActor in
            await startSession(title: title, tag: nil)
        }
    }

    private func startRecordingTimer() {
        guard recordingTimer == nil else { return }
        // 10 Hz tick: drives both the elapsed mm:ss (only changes once a
        // second visually) and the mic level meter, which needs the
        // higher refresh rate to feel responsive. The closure is
        // non-isolated; hop to MainActor before touching UI.
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickRecordingIndicator()
            }
        }
        recordingTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopRecordingTimer() {
        recordingTimer?.invalidate()
        recordingTimer = nil
    }

    private func tickRecordingIndicator() {
        guard session.isRunning, let startedAt = session.meta?.started_at else {
            stopRecordingTimer()
            return
        }
        // Route changes (AirPods connecting, default output switching) stop
        // the mic engine; this re-attaches it if the notification path
        // didn't. Cheap at 10 Hz.
        session.micHealthCheck()
        session.systemHealthCheck()
        let stalled = session.micStalledSince()
        let sysStalled = session.systemStalledSince()
        let micBar = stalled == nil ? Self.levelBar(for: session.micPeak()) : "✗"
        let sysBar = sysStalled == nil ? Self.levelBar(for: session.systemPeak()) : "✗"
        // Format: " 0:42 ▇ ▁" — mic level, then space, then system level;
        // empty in hidden mode.
        statusItem.button?.title = StatusItemPolicy.recordingTitle(
            elapsed: Self.elapsedString(since: startedAt), micBar: micBar, systemBar: sysBar,
            hidden: counterHidden)
        if let stalled, !micStallAlerted, Date().timeIntervalSince(stalled) > 10 {
            micStallAlerted = true
            alertMicStalled()
        }
        if let sysStalled, !systemStallAlerted, Date().timeIntervalSince(sysStalled) > 10 {
            systemStallAlerted = true
            alertStreamStalled(stream: "system audio")
        }
        if !callAudioHeard, session.systemHasSignal() {
            callAudioHeard = true
            UserDefaults.standard.set(true, forKey: SilenceCheck.heardKey(session.systemAudioEngineKind()))
        }
        if !writerFailureAlerted, session.systemWriterFailed() || session.micWriteErrors() > 0 {
            writerFailureAlerted = true
            alertWriterFailure(stream: session.systemWriterFailed() ? "system audio" : "microphone")
        }
        if stalled == nil, !micZeroAlerted, session.micHasSignal(),
           let lastSignal = session.micLastSignalAt(),
           Date().timeIntervalSince(lastSignal) > Self.micZeroAlertSeconds {
            micZeroAlerted = true
            alertMicDigitalSilence(since: lastSignal)
        }

        // Auto-stop after sustained silence on both streams (meeting over /
        // walked away). Measured from the last activity, or start if none yet.
        let silenceMinutes = Config.autoStopSilenceMinutes()
        if silenceMinutes > 0, !isAutoStopping {
            let lastActive = session.lastActivityAt() ?? startedAt
            if Date().timeIntervalSince(lastActive) > Double(silenceMinutes) * 60 {
                autoStopForSilence(minutes: silenceMinutes)
            }
        }
    }

    /// The mic engine died (usually an audio route change) and the restart
    /// loop hasn't brought it back in 10 s. Say so loudly — a recording
    /// that silently loses the user's side is the worst failure this app
    /// has.
    private func alertMicStalled() { alertStreamStalled(stream: "microphone") }

    private func alertStreamStalled(stream: String) {
        let audioName = stream == "microphone" ? "microphone audio" : "call audio"
        let other = stream == "microphone" ? "Call audio is" : "Microphone audio is"
        let settingsPath: String
        if stream == "microphone" {
            settingsPath = "System Settings › Sound › Input"
        } else {
            let permission = Self.systemAudioPermissionName(for: session.systemAudioEngineKind())
            settingsPath = "System Settings › Privacy & Security › \(permission)"
        }
        let alert = NSAlert()
        alert.messageText = "\(audioName.prefix(1).uppercased() + audioName.dropFirst()) stopped"
        alert.informativeText = "Notarie is trying to reconnect it. \(other) still being recorded. Check \(settingsPath), or stop and start a new recording."
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Keep Recording")
        alert.addButton(withTitle: "Stop")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            stopRecording()
        }
    }

    /// The mic engine is running and delivering buffers, but every sample
    /// has been exactly zero for a while after it had real signal. Real mics
    /// have a noise floor even in a silent room; a flat zero stream means
    /// the device behind the input is not actually capturing.
    /// A capture file refused data (disk full, writer error). Restarting the
    /// stream can't fix the file; the user has to stop and start again.
    private func alertWriterFailure(stream: String) {
        let audioName = stream == "microphone" ? "microphone audio" : "call audio"
        let alert = NSAlert()
        alert.messageText = "Notarie can't save \(audioName)"
        alert.informativeText = "Stop this recording, check that your Mac has free storage, then start a new recording. Audio from this point may be missing."
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Stop")
        alert.addButton(withTitle: "Keep Going")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            stopRecording()
        }
    }

    private func alertMicDigitalSilence(since _: Date) {
        let alert = NSAlert()
        alert.messageText = "Your microphone is no longer recording sound"
        alert.informativeText = "Check System Settings › Sound › Input and choose a working microphone. Call audio is still being recorded."
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Keep Recording")
        alert.addButton(withTitle: "Stop")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            stopRecording()
        }
    }

    private func autoStopForSilence(minutes: Int) {
        isAutoStopping = true
        appLog.info("auto-stopping after \(minutes, privacy: .public) min of silence on both streams")
        stopRecording()
    }

    private static func elapsedString(since startedAt: Date) -> String {
        let elapsed = max(0, Int(Date().timeIntervalSince(startedAt)))
        let mm = elapsed / 60
        let ss = elapsed % 60
        return String(format: "%d:%02d", mm, ss)
    }

    /// Maps a 0.0–1.0 peak amplitude to a single Unicode block character
    /// covering ~five visually-distinct levels. The thresholds are log-
    /// flavored — typical voice peaks around 0.05–0.3, so we want
    /// granularity in that band rather than at the extremes.
    private static func levelBar(for peak: Float) -> String {
        if peak < 0.002 { return "▁" }      // basically silent
        if peak < 0.02  { return "▂" }      // very quiet
        if peak < 0.08  { return "▄" }      // soft voice
        if peak < 0.25  { return "▆" }      // normal voice
        return "█"                           // loud
    }

    @objc private func startRecording() {
        Task { @MainActor in
            guard !session.isRunning else { return }
            // Tag the recording with a calendar event (title, attendees).
            // Best-effort: no calendar / fetch fails → title-only.
            let events = await fetchEventsForPicker()
            // Silent auto-tag: when exactly one event is happening now (or
            // imminent), start immediately — named + tagged from it, no
            // prompt.
            if let current = Self.singleActiveEvent(events) {
                calendarLog.info("auto-tagging recording with event \(current.calendar_event_id ?? "?", privacy: .public)")
                await startSession(title: current.title ?? "Meeting", tag: Self.tag(for: current))
                return
            }
            // 0 or 2+ candidate events → let the user pick.
            guard let choice = promptForStart(events: events) else { return }
            await startSession(title: choice.title, tag: choice.tag)
        }
    }

    private func startSession(title: String, tag: CalendarTag?) async {
        // If the default mic input looks like a device that tends to deliver
        // silence (an iPhone Continuity mic while you're on a call, a virtual
        // device), warn before committing the whole recording — the usual
        // cause of a fully-silent capture.
        guard confirmMicInputOrCancel() else { return }
        do {
            // A clip still playing would be recorded.
            recordingsWindow?.stopClip()
            voicesWindow?.stopClip()
            try await session.start(title: title, calendar: tag)
            isAutoStopping = false
            micStallAlerted = false
            micZeroAlerted = false
            systemStallAlerted = false
            writerFailureAlerted = false
            callAudioHeard = UserDefaults.standard.bool(forKey: SilenceCheck.heardKey(session.systemAudioEngineKind()))
            refreshStatusItem()
            schedulePreflightCheck()
        } catch {
            presentError("Couldn't start recording.", error: error)
        }
    }

    /// Returns true to proceed with recording. When the default input looks
    /// risky, shows a warning naming the device; false means the user chose to
    /// cancel and fix the input first.
    private func confirmMicInputOrCancel() -> Bool {
        guard AudioRoute.defaultInputLooksRisky(),
              let device = AudioRoute.defaultInputDeviceName() else { return true }
        let alert = NSAlert()
        alert.messageText = "The microphone is set to \"\(device)\""
        alert.informativeText = "This usually records silence. An iPhone microphone is busy during a call, and a virtual device sends Notarie no sound. Choose your Mac's microphone in System Settings › Sound › Input, then start the recording."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Record Anyway")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// A few seconds into a recording, warn if the microphone has captured
    /// only silence, or the call track has while its permission is unproven
    /// (SilenceCheck) — the broken-capture signature (e.g. the 36-min meeting whose
    /// system stream was 396 MB of zeros). Catches it in seconds instead of
    /// after the meeting; recording keeps going unless the user stops.
    private func schedulePreflightCheck() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 15 * 1_000_000_000)
            guard session.isRunning else { return }
            var silent: [String] = []
            let micSilent = !session.micHasSignal()
            let engine = session.systemAudioEngineKind()
            let systemSilent = SilenceCheck.warnsAboutCallAudio(
                silent: !session.systemHasSignal(), heardBefore: callAudioHeard,
                grantKnownMissing: engine == .sck && !CGPreflightScreenCaptureAccess())
            if micSilent { silent.append("microphone audio") }
            if systemSilent { silent.append("call audio") }
            guard !silent.isEmpty else { return }

            let which = silent.joined(separator: " and ")
            // When the MIC is the silent one, name the input device — the
            // usual cause is the default input having switched to a device
            // that delivers silence (an iPhone Continuity mic while you're on
            // a call, a virtual device), which the user can fix in Sound prefs.
            var checks: [String] = []
            if micSilent, let device = AudioRoute.defaultInputDeviceName() {
                checks.append("the selected microphone (\(device)) under System Settings › Sound › Input")
            } else if micSilent {
                checks.append("the selected microphone under System Settings › Sound › Input")
            }
            if systemSilent {
                let permission = Self.systemAudioPermissionName(for: session.systemAudioEngineKind())
                checks.append("Notarie's access under System Settings › Privacy & Security › \(permission)")
            }
            let alert = NSAlert()
            alert.messageText = "No \(which) detected"
            let expected = systemSilent ? " No call audio is expected if nobody on the call has spoken yet; once Notarie has recorded call audio, it stops asking about it." : ""
            alert.informativeText = "Notarie hasn't detected any \(which) after 15 seconds. Check \(checks.joined(separator: " and ")).\(expected) You can keep recording or stop and try again."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Keep Recording")
            alert.addButton(withTitle: "Stop")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertSecondButtonReturn {
                stopRecording()
            }
        }
    }

    private static func tag(for event: UpcomingEvent) -> CalendarTag? {
        CalendarTag(event: event)
    }

    /// Whether an upcoming event should auto-prompt to record. The rule is
    /// simply: does it have an online meeting link (a `conferencing` tag of
    /// zoom/meet/teams)?
    ///
    /// EventKitCalendar derives `conferencing` by sniffing the event's URL,
    /// location and notes for a meeting link. Everything with no detected
    /// link is left alone — in-person meetings, lunches, link-less 1:1s,
    /// reminders, birthdays, focus-time. Record those by hand from the menu
    /// if you ever want to.
    private static func isRecordableMeeting(_ event: UpcomingEvent) -> Bool {
        event.conferencing?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    /// The single event happening now (or starting within ~5 min and not
    /// yet ended). Returns nil when zero or multiple qualify, so the caller
    /// falls back to the picker rather than guess.
    private static func singleActiveEvent(_ events: [UpcomingEvent]) -> UpcomingEvent? {
        let now = Date()
        let active = events.filter { event in
            event.start <= now.addingTimeInterval(5 * 60) && (event.end.map { $0 > now } ?? true)
        }
        return active.count == 1 ? active.first : nil
    }

    private func fetchEventsForPicker() async -> [UpcomingEvent] {
        switch activeCalendarSource {
        case .off: return []
        case .eventkit:
            guard EventKitCalendar.isAuthorized else { return [] }
            do {
                // Look back 60 min too, so a meeting already in progress when
                // you hit record shows up (and silent auto-tag can match it).
                return try await EventKitCalendar.upcoming(withinMinutes: 30, lookbackMinutes: 60)
            } catch {
                calendarLog.error("manual-start eventkit fetch failed: \(LogSafe.code(error), privacy: .public) \(String(describing: error), privacy: .private)")
                return []
            }
        }
    }

    @objc private func stopRecording() {
        _ = beginStoppingRecording()
    }

    private func beginStoppingRecording() -> Task<Void, Never> {
        if let stopTask { return stopTask }
        let task = Task { @MainActor [self] in
            guard !isStopping else { return }
            isStopping = true
            defer {
                isStopping = false
                stopTask = nil
            }
            // Capture title before stop() clears session.meta.
            let title = session.meta?.title ?? "untitled"
            do {
                let slot = try await session.stop()
                refreshStatusItem()
                startTranscription(slot: slot, title: title)
            } catch {
                presentError("Couldn't stop recording cleanly.", error: error)
                refreshStatusItem()
            }
        }
        stopTask = task
        return task
    }

    private static func transcribingLabel(_ title: String, pct: Int) -> String {
        "Transcribing: \(title) (\(pct)%)"
    }

    private func transcribingHeaderTitle(_ title: String) -> String {
        let base = Self.transcribingLabel(title, pct: transcriptions.progressPct)
        let queued = transcriptions.queuedSlugs.count
        return queued > 0 ? "\(base) · \(queued) queued" : base
    }

    /// The running job's percentage changed: update the menu header in
    /// place and the menubar button.
    private func showTranscriptionProgress() {
        guard let title = transcriptions.running?.title else { return }
        transcribingHeaderItem?.title = transcribingHeaderTitle(title)
        // The menubar shows the recording timer while a recording is live;
        // progress is only in the menu header then.
        if !session.isRunning { statusItem?.button?.title = " \(transcriptions.progressPct)%" }
    }

    private func startTranscription(
        slot: OutboxSlot,
        title: String,
        model: TranscriptionModel? = nil,
        language: LanguageChoice? = nil
    ) {
        transcriptions.start(slot: slot, title: title, model: model, language: language)
    }

    /// Queues a recording and returns when it is transcribed, delivered
    /// and compressed (or has failed).
    private func transcribeAndDeliver(
        slot: OutboxSlot,
        title: String,
        model: TranscriptionModel? = nil,
        language: LanguageChoice? = nil
    ) async {
        await transcriptions.run(slot: slot, title: title, model: model, language: language)
    }

    /// What one job of the queue does: transcribe → open transcript →
    /// deliver → compress. A failure is shown and the queue goes on.
    private func transcribe(_ job: TranscriptionQueue.Job, progress: @escaping @Sendable (Double) -> Void) async {
        let slot = job.slot
        do {
            // Shared transcribe → build → persist core (see
            // TranscriptionJob). Progress arrives as a whole-job 0…1
            // fraction.
            try await TranscriptionJob.run(
                slot: slot, model: job.model, language: job.language, voices: .shared,
                onProgress: progress
            )
            voicesWindow?.refresh()
            // A fresh pending payload now exists — refresh the badge count.
            invalidatePendingDeliveryCache()

            // Don't pop the previous meeting's transcript over the
            // current one — it stays in the Recordings window.
            if !session.isRunning { NSWorkspace.shared.open(slot.transcriptURL) }
            await deliverPending(slot: slot)
            // Compression is the final serialized queue step. A queued
            // re-transcription cannot resolve/read the raw .caf until this
            // has either replaced it with a validated m4a or left it intact.
            let task = Task { await Outbox.compressAudio(slot) }
            compressionTask = task
            await task.value
            compressionTask = nil
        } catch {
            presentError("Transcription failed.", error: error)
            // The audio stays on disk: launch recovery retries the slot
            // (up to three attempts, transcription_failures) and the
            // Recordings window's Transcribe Again re-runs it by hand.
        }
    }

    // MARK: Updates

    /// Nothing is being recorded, transcribed or compressed, so the app
    /// can be replaced and reopened.
    private var isIdleForUpdate: Bool {
        !session.isRunning && stopTask == nil && !transcriptions.isBusy && compressionTask == nil
    }

    /// The menu's and Settings' "Update to …": asks, then downloads,
    /// checks, replaces the app and reopens it.
    @objc private func installUpdate() {
        guard let release = updater.available else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        guard isIdleForUpdate else {
            alert.messageText = "Notarie is recording or transcribing."
            alert.informativeText = "Update when it has finished."
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }
        if let obstacle = AppUpdate.obstacle(bundle: Bundle.main.bundleURL, team: AppUpdate.team(ofAppAt: Bundle.main.bundleURL)) {
            alert.messageText = "Notarie \(release.version) is available."
            alert.informativeText = obstacle
            alert.addButton(withTitle: "Open Releases Page")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn,
               let page = URL(string: "https://github.com/\(AppUpdate.repository)/releases/latest") {
                NSWorkspace.shared.open(page)
            }
            return
        }
        alert.messageText = "Update to Notarie \(release.version)?"
        alert.informativeText = "Notarie downloads the new version, checks that it comes from the same developer, and reopens. Your recordings, settings and permissions stay as they are."
        alert.addButton(withTitle: "Update")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { @MainActor [self] in
            if await updater.install(stillIdle: { [weak self] in self?.isIdleForUpdate ?? false }) {
                reopenAfterUpdate()
            } else {
                let failed = NSAlert()
                failed.alertStyle = .warning
                failed.messageText = "The update was not installed."
                failed.informativeText = updater.summary
                failed.addButton(withTitle: "OK")
                failed.runModal()
            }
        }
    }

    /// The app on disk is the new version now: open it and quit. The new
    /// copy waits for this one to release the instance lock.
    private func reopenAfterUpdate() {
        UserDefaults.standard.set(Date().timeIntervalSince1970 + AppUpdate.relaunchWait, forKey: AppUpdate.relaunchKey)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            let failed = error != nil
            Task { @MainActor in
                if failed {
                    UserDefaults.standard.removeObject(forKey: AppUpdate.relaunchKey)
                    let alert = NSAlert()
                    alert.messageText = "The update is installed."
                    alert.informativeText = "Notarie couldn't reopen itself. Open it again from the Applications folder."
                    alert.addButton(withTitle: "Quit")
                    alert.runModal()
                }
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: Settings + first-run setup

    @objc private func showSettings() {
        let controller = settingsWindow ?? SettingsWindowController(
            onRunSetup: { [weak self] in self?.showOnboarding() },
            onOpenVoices: { [weak self] in self?.showVoices() },
            voicesSummary: { Self.voicesSummary() },
            updater: updater,
            onInstallUpdate: { [weak self] in self?.installUpdate() },
            onClose: { [weak self] in
                self?.settingsWindow = nil
                self?.refreshStatusItem()
            }
        )
        settingsWindow = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func finishSetup() { showOnboarding() }

    private func showOnboarding() {
        let controller = onboardingWindow ?? OnboardingWindowController { [weak self] in
            // Finish sets onboardingCompleted before closing, so this starts
            // the poll exactly then; closed early, the guard in
            // startCalendarPollingIfConfigured keeps it off and the menu
            // keeps offering "Finish setup…" (and it returns at launch).
            self?.onboardingWindow = nil
            self?.startCalendarPollingIfConfigured()
            self?.refreshStatusItem()
        }
        onboardingWindow = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Voice Memos import

    @objc private func importVoiceMemos() {
        guard !session.isRunning else { return }
        if let existing = voiceMemoImportWindow {
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let controller = VoiceMemoImportWindowController(onImport: { [weak self] picked in
            guard let self else { return }
            self.voiceMemoImportWindow = nil
            Task { @MainActor in await self.runVoiceMemoImport(picked) }
        }, onClose: { [weak self] in
            // Cancel / the close button: drop the controller so the next
            // "Import Voice Memos…" reads the library afresh instead of
            // re-showing a list captured at first open.
            self?.voiceMemoImportWindow = nil
        })
        voiceMemoImportWindow = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Imports the picked memos one at a time. A memo with Apple's
    /// transcript is complete after `prepare` (transcript + payload
    /// written) and goes straight to upload; one without goes through the
    /// same transcribe-and-upload path as a Mac recording.
    private func runVoiceMemoImport(_ picked: [VoiceMemoImportWindowController.Selection]) async {
        var failures: [String] = []
        for item in picked {
            do {
                let result = try await VoiceMemoImporter.prepare(memo: item.memo, title: item.title)
                if result.usedAppleTranscript {
                    invalidatePendingDeliveryCache()
                    NSWorkspace.shared.open(result.slot.transcriptURL)
                    await deliverPending(slot: result.slot)
                } else {
                    await transcribeAndDeliver(slot: result.slot, title: result.meta.title)
                }
            } catch {
                failures.append("\(item.title): \(userMessage(for: error))")
            }
        }
        refreshStatusItem()
        if !failures.isEmpty {
            let alert = NSAlert()
            alert.messageText = failures.count == picked.count ? "Import Failed" : "Some Voice Memos Couldn't Be Imported"
            alert.informativeText = failures.joined(separator: "\n")
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    // MARK: Audio file import

    /// "Transcribe Audio File…": pick one or more recordings made elsewhere
    /// (a Teams/Zoom cloud recording, a dictaphone file), confirm a title
    /// and the time the meeting actually happened, then transcribe and
    /// upload them exactly like a Mac recording.
    @objc private func importAudioFiles() {
        guard !session.isRunning else { return }
        let panel = NSOpenPanel()
        panel.title = "Transcribe Audio File"
        panel.message = "Choose an audio or video file to transcribe."
        panel.allowedContentTypes = AudioFileImporter.allowedContentTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        var picked: [(url: URL, title: String, startedAt: Date)] = []
        for url in panel.urls {
            guard let details = askImportDetails(for: url) else { continue }
            picked.append((url, details.title, details.startedAt))
        }
        guard !picked.isEmpty else { return }
        Task { @MainActor in await runFileImport(picked) }
    }

    /// One small dialog per file: the note title (defaults to the file
    /// name) and when the meeting happened (defaults to the file's creation
    /// time, which for a downloaded cloud recording is the download, not the
    /// meeting — hence the picker). nil = skipped.
    private func askImportDetails(for url: URL) -> (title: String, startedAt: Date)? {
        let alert = NSAlert()
        alert.messageText = "Transcribe \"\(url.lastPathComponent)\""
        alert.informativeText = "Enter a title and the date of the meeting."
        alert.addButton(withTitle: "Transcribe")
        alert.addButton(withTitle: "Skip")

        let titleField = NSTextField(string: AudioFileImporter.defaultTitle(for: url))
        titleField.placeholderString = "Title"
        let datePicker = NSDatePicker()
        datePicker.datePickerStyle = .textFieldAndStepper
        datePicker.datePickerElements = [.yearMonthDay, .hourMinute]
        datePicker.dateValue = AudioFileImporter.defaultStartedAt(for: url)
        let form = NSStackView(views: [
            NSTextField(labelWithString: "Title"), titleField,
            NSTextField(labelWithString: "Started"), datePicker,
        ])
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 6
        form.frame = NSRect(x: 0, y: 0, width: 360, height: 110)
        titleField.widthAnchor.constraint(equalToConstant: 360).isActive = true
        alert.accessoryView = form
        alert.window.initialFirstResponder = titleField
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return (titleField.stringValue, datePicker.dateValue)
    }

    private func runFileImport(_ picked: [(url: URL, title: String, startedAt: Date)]) async {
        var failures: [String] = []
        for item in picked {
            do {
                let result = try await AudioFileImporter.prepare(
                    fileURL: item.url, title: item.title, startedAt: item.startedAt
                )
                await transcribeAndDeliver(slot: result.slot, title: result.meta.title)
            } catch {
                failures.append("\(item.url.lastPathComponent): \(userMessage(for: error))")
            }
        }
        refreshStatusItem()
        if !failures.isEmpty {
            let alert = NSAlert()
            alert.messageText = failures.count == picked.count ? "Import Failed" : "Some Files Couldn't Be Imported"
            alert.informativeText = failures.joined(separator: "\n")
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    // MARK: Recordings

    /// The recordings as the menu and the Recordings window list them,
    /// newest first.
    private func recordingItems(limit: Int? = nil) -> [RecordingItem] {
        Outbox.listSlots(limit: limit).map(recordingItem)
    }

    /// One recording's row: its state from its files, its meta and the
    /// sinks active right now (saved once every applicable sink delivered).
    private func recordingItem(_ slot: OutboxSlot) -> RecordingItem {
        let fm = FileManager.default
        let meta = try? Outbox.readMeta(from: slot.metaURL)
        let hasTranscript = fm.fileExists(atPath: slot.transcriptURL.path)
        var item = RecordingItem(slug: slot.slug, title: meta?.title ?? slot.slug,
                                 startedAt: meta?.started_at
                                     ?? (try? slot.dirURL.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast,
                                 seconds: meta.flatMap { meta in meta.ended_at.map { $0.timeIntervalSince(meta.started_at) } },
                                 state: .recorded, status: "recorded")
        item.hasTranscript = hasTranscript
        item.hasAudio = slot.hasAudio
        // Transcripts from before results.json have nothing to rebuild from.
        item.canName = hasTranscript && fm.fileExists(atPath: SlotResults.url(in: slot).path)
        if let provenance = meta?.transcription {
            item.model = provenance.engine == VoiceMemoImporter.appleEngine
                ? "Apple Transcript" : TranscriptionModel(rawValue: provenance.model)?.shortName
        }
        if let meta, SinkDispatcher.isReady(slot), !SinkDispatcher.pendingSinks(for: meta).isEmpty { item.canSaveAgain = true }

        if slot.slug == transcriptions.running?.slot.slug {
            item.set(.transcribing, "transcribing")
        } else if transcriptions.queuedSlugs.contains(slot.slug) {
            item.set(.queued, "waiting to be transcribed")
        } else if let meta, hasTranscript || meta.transcription != nil {
            let applicable = SinkDispatcher.activeSinks().filter { $0.applies(to: meta) }
            // As the delivery itself sees it: a file counts only in the
            // folder set now.
            let pending = SinkDispatcher.pendingSinks(for: meta)
            if applicable.isEmpty {
                item.set(.transcribed, "transcribed")
            } else if pending.isEmpty {
                item.set(.saved, "saved")
            } else if (pending.map { meta.attempt(for: $0.id).attempt_count }.max() ?? 0) > 0 {
                item.set(.failed, "couldn't be saved to \(transcriptDestinationName())")
            } else {
                item.set(.waiting, "not saved to \(transcriptDestinationName()) yet")
            }
        } else if hasTranscript {
            item.set(.transcribed, "transcribed")
        }
        return item
    }

    private func slot(_ slug: String) -> OutboxSlot {
        Outbox.slot(forDir: Outbox.rootURL.appendingPathComponent(slug, isDirectory: true))
    }

    @objc private func showRecordings() { showRecordingsWindow(selecting: nil) }

    @objc private func showRecording(_ sender: NSMenuItem) {
        showRecordingsWindow(selecting: sender.representedObject as? String)
    }

    private func showRecordingsWindow(selecting slug: String?) {
        let controller = recordingsWindow ?? RecordingsWindowController(
            actions: RecordingsActions(
                list: { [weak self] in self?.recordingItems() ?? [] },
                speakers: { [weak self] slug in
                    guard let self else { throw TranscriptionJob.JobError.noResults(slug) }
                    return try speakers(of: slug)
                },
                models: { [weak self] slug in self?.modelsOffered(for: slug) ?? ([], nil) },
                openTranscript: { [weak self] slug in
                    guard let self else { return }
                    NSWorkspace.shared.open(slot(slug).transcriptURL)
                },
                showInFinder: { [weak self] slug in
                    guard let self else { return }
                    if let slug {
                        NSWorkspace.shared.activateFileViewerSelecting([slot(slug).dirURL])
                    } else {
                        showOutbox()
                    }
                },
                transcribeAgain: { [weak self] slug, model, language in
                    guard let self else { return }
                    let slot = slot(slug)
                    let title = (try? Outbox.readMeta(from: slot.metaURL))?.title ?? slug
                    startTranscription(slot: slot, title: title, model: model, language: language)
                },
                saveAgain: { [weak self] slug in self?.saveAgain(slug) },
                saveNames: { [weak self] slug, changes, generation in
                    guard let self else { return false }
                    return saveSpeakers(slot: slot(slug), changes: changes, generation: generation)
                },
                canPlay: { [weak self] in self?.session.isRunning == false }
            ),
            onClose: { [weak self] in self?.recordingsWindow = nil }
        )
        recordingsWindow = controller
        if let slug { controller.select(slug: slug) } else { controller.reload() }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// A cloud model sends the audio to OpenAI: offered only while cloud
    /// transcription is switched on with a key (Settings › Cloud), and
    /// never for a recording whose meta can't be read.
    private func modelsOffered(for slug: String) -> (offered: [TranscriptionModel], last: TranscriptionModel?) {
        let meta = try? Outbox.readMeta(from: slot(slug).metaURL)
        let cloudAllowed = meta != nil && Config.cloudTranscriptionAvailable()
        let offered = TranscriptionModel.allCases.filter { cloudAllowed || $0.engine != .openAI }
        return (offered, (meta?.transcription?.model).flatMap(TranscriptionModel.init(rawValue:)))
    }

    private func saveAgain(_ slug: String) {
        let slot = slot(slug)
        Task { @MainActor in
            // The user asked: skip the backoff wait, and say what failed.
            let outcomes = await deliverPending(slot: slot, ignoringSchedule: true)
            refreshStatusItem()
            if let failed = outcomes.first(where: { !$0.succeeded }), let error = failed.error {
                let title = (try? Outbox.readMeta(from: slot.metaURL))?.title ?? "Untitled Recording"
                presentError("“\(title)” couldn't be saved to \(transcriptDestinationName()).", error: error)
            }
        }
    }

    // MARK: Speakers and voices

    /// The voices of a recording and the names to pick from; without the
    /// stored voices they're typed.
    private func speakers(of slug: String) throws -> RecordingSpeakers {
        let slot = slot(slug)
        guard let results = try SlotResults.read(slot) else { throw TranscriptionJob.JobError.noResults(slug) }
        let meta = try Outbox.readMeta(from: slot.metaURL)
        let people = VoiceStore.shared.exists ? (try? VoiceStore.shared.read().people.compactMap(\.name)) ?? [] : []
        let invites = Self.invites(for: meta)
        return RecordingSpeakers(
            generation: results.generation, voices: results.voices(meta),
            suggestions: SpeakerSuggestions.names(meta: meta, invites: invites, call: results.call,
                                                  people: people, owner: Config.ownerEmail()),
            events: invites.map { Outbox.normalizeTitle($0.title) })
    }

    /// The macOS Calendar events a recording was made in; none unless the
    /// setting is on and access is granted.
    static func invites(for meta: RecordingMeta) -> [CalendarInvite] {
        guard Config.suggestInvitees() else { return [] }
        let end = meta.ended_at ?? meta.started_at
        return InviteLookup.match(EventKitCalendar.invites(from: meta.started_at, to: end),
                                  title: meta.title, start: meta.started_at, end: end)
    }

    /// Names typed for one recording: its transcript, then the stored
    /// voices, which may carry a name on to linked recordings.
    private func saveSpeakers(slot: OutboxSlot, changes: [String: String?], generation: UUID) -> Bool {
        do {
            let renamed = try TranscriptionJob.rename(slot: slot, changes: changes, generation: generation)
            // Not renamed: the names were already these, or it is another
            // transcription now.
            guard try renamed || SlotResults.read(slot)?.generation == generation else {
                let alert = NSAlert()
                alert.messageText = "The speakers weren't saved."
                alert.informativeText = "This recording was transcribed again while the window was open, so its speakers may have changed. Choose the recording again to see them."
                alert.runModal()
                return false
            }
        } catch {
            presentError("Couldn't rename the speakers.", error: error)
            return false
        }
        deliverRenamed([slot.slug])
        if VoiceStore.shared.exists {
            applyToVoices { data in
                for (key, name) in changes {
                    guard let sample = data.samples.first(where: {
                        $0.slug == slot.slug && $0.generation == generation && $0.key == key
                    }) else { continue }
                    data.assign(sample.id, name: name)
                }
            }
        }
        voicesWindow?.refresh()
        recordingsWindow?.reload()
        return true
    }

    /// Questions waiting; 0 when nothing is stored, the stored voices can't
    /// be opened (the window says what is wrong) or comparison is off.
    private static func voiceQuestionCount() -> Int {
        VoiceStore.shared.exists && Config.recognizeVoices() ? (try? VoiceStore.shared.questions().count) ?? 0 : 0
    }

    /// "3 people · 1 question waiting", for Settings; nil with nothing stored.
    private static func voicesSummary() -> String? {
        guard VoiceStore.shared.exists, let people = try? VoiceStore.shared.read().people.count else { return nil }
        let questions = voiceQuestionCount()
        return "\(people) \(people == 1 ? "person" : "people") · \(questions) \(questions == 1 ? "question" : "questions") waiting"
    }

    private func makeVoicesMenuItem() -> NSMenuItem? {
        guard Config.recognizeVoices() || VoiceStore.shared.exists else { return nil }
        let item = NSMenuItem(title: "Voices…", action: #selector(showVoices), keyEquivalent: "")
        let count = Self.voiceQuestionCount()
        if count > 0 { item.badge = NSMenuItemBadge(count: count) }
        return item
    }

    @objc private func showVoices() {
        let controller = voicesWindow ?? VoicesWindowController(
            store: .shared,
            canPlay: { [weak self] in self?.session.isRunning == false },
            apply: { [weak self] body in self?.applyToVoices(body) ?? false },
            onClose: { [weak self] in self?.voicesWindow = nil }
        )
        voicesWindow = controller
        controller.refresh()
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Changes the stored voices, then every transcript in which that
    /// changes a name. false when the voices couldn't be saved (then no
    /// transcript changes either).
    @discardableResult
    private func applyToVoices(_ body: @escaping @Sendable (inout VoiceData) -> Void) -> Bool {
        do {
            try VoiceStore.shared.update { $0.changeNames(body) }
        } catch {
            presentError("Couldn't save the voices.", error: error)
            return false
        }
        writePendingNames(alerting: true)
        return true
    }

    /// Writes the queued names to their transcripts. One that fails stays
    /// queued, for the next change or launch.
    private func writePendingNames(alerting: Bool) {
        struct Transcription: Hashable { let slug: String; let generation: UUID }
        var renamed: [String] = []
        do {
            let pending = try VoiceStore.shared.read().pending
            var failure: (any Error)?
            var done: [VoiceData.PendingName] = []
            let groups = Dictionary(grouping: pending) { Transcription(slug: $0.target.slug, generation: $0.target.generation) }
            for (transcription, names) in groups {
                let slot = Outbox.slot(forDir: Outbox.rootURL.appendingPathComponent(transcription.slug, isDirectory: true))
                do {
                    // A pruned recording has no transcript here to change;
                    // after a re-transcription the names follow the voices
                    // that are still there.
                    if FileManager.default.fileExists(atPath: SlotResults.url(in: slot).path) {
                        var changes: [String: String?] = [:]
                        for name in names { changes.updateValue(name.name, forKey: name.target.key) }
                        if try TranscriptionJob.rename(slot: slot, changes: changes, generation: transcription.generation,
                                                       followingCarried: true) {
                            renamed.append(transcription.slug)
                        }
                    }
                    done += names
                } catch {
                    appLog.error("renaming speakers in \(transcription.slug, privacy: .public) failed: \(LogSafe.code(error), privacy: .public) \(String(describing: error), privacy: .private)")
                    failure = error
                }
            }
            let written = done
            try VoiceStore.shared.update { data in data.pending.removeAll { written.contains($0) } }
            if let failure { throw failure }
        } catch {
            appLog.error("not every speaker name was written: \(LogSafe.code(error), privacy: .public) \(String(describing: error), privacy: .private)")
            if alerting { presentError("Some transcripts couldn't be updated with the name. The app tries again after the next change and at the next launch.", error: error) }
        }
        deliverRenamed(renamed)
    }

    /// At launch, before anything is recovered, pruned or delivered, and
    /// on every delivery tick.
    private func finishInterruptedWrites() {
        for slot in Outbox.listSlots() where (try? Outbox.readMeta(from: slot.metaURL))?.pending_revision != nil {
            do {
                try TranscriptionJob.finishInterruptedWrite(slot: slot)
                appLog.notice("\(slot.slug, privacy: .public): finished an interrupted transcript write")
            } catch {
                appLog.error("\(slot.slug, privacy: .public): couldn't finish an interrupted transcript write: \(LogSafe.code(error), privacy: .public) \(String(describing: error), privacy: .private)")
            }
        }
    }

    private func deliverRenamed(_ slugs: [String]) {
        guard !slugs.isEmpty else { return }
        invalidatePendingDeliveryCache()
        Task { @MainActor in
            for slug in slugs {
                await deliverPending(slot: Outbox.slot(forDir: Outbox.rootURL.appendingPathComponent(slug, isDirectory: true)))
            }
            refreshStatusItem()
        }
    }

    /// At launch, after old audio is pruned: voices nobody named go with it.
    private func pruneVoices() {
        guard VoiceStore.shared.exists else { return }
        do {
            try VoiceStore.shared.update {
                $0.prune { Outbox.slot(forDir: Outbox.rootURL.appendingPathComponent($0, isDirectory: true)).hasAudio }
            }
        } catch {
            appLog.error("pruning voices failed: \(LogSafe.code(error), privacy: .public) \(String(describing: error), privacy: .private)")
        }
    }

    // MARK: Delivery

    /// One attempt for every pending, due sink (SinkDispatcher).
    /// Best-effort: a failure leaves the recording pending with its per-sink
    /// retry counters bumped so the auto-retry timer backs off. Shared by
    /// the post-transcribe path, recovery and imports (via
    /// transcribeAndDeliver), the retry timer, and the manual retries.
    @discardableResult
    private func deliverPending(
        slot: OutboxSlot,
        ignoringSchedule: Bool = false
    ) async -> [DeliveryOutcome] {
        let outcomes = await SinkDispatcher.deliverPending(slot: slot, ignoringSchedule: ignoringSchedule)
        if !outcomes.isEmpty { invalidatePendingDeliveryCache() }
        return outcomes
    }

    /// Pending-delivery count for the menu badge, memoized so the per-second
    /// menu rebuild during recording doesn't rescan the outbox from disk.
    private func pendingDeliveryCount() -> Int {
        if let cached = cachedPendingDeliveryCount { return cached }
        let count = SinkDispatcher.pendingCount()
        cachedPendingDeliveryCount = count
        return count
    }

    /// Drop the memoized pending count so the next read rescans. Call after
    /// any change to the pending set (new payload written, sink delivered).
    private func invalidatePendingDeliveryCache() {
        cachedPendingDeliveryCount = nil
    }

    // MARK: Auto-retry timer (mr#3)

    /// Always runs: which sinks are active can change in Settings while the
    /// app is up, and a tick with nothing pending costs one outbox scan.
    private func startDeliveryRetryTimer() {
        guard deliveryRetryTimer == nil else { return }
        // First tick happens after the interval — by then the
        // post-transcription delivery has had a chance to either
        // succeed or land in the retry queue with attempt count >= 1.
        let timer = Timer(timeInterval: Self.deliveryRetryTickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tickDeliveryRetry() }
        }
        deliveryRetryTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func tickDeliveryRetry() {
        finishInterruptedWrites()
        let slots = SinkDispatcher.pendingSlots()
        guard !slots.isEmpty else { return }
        Task { @MainActor in
            for slot in slots {
                await self.deliverPending(slot: slot)
            }
            self.refreshStatusItem()
        }
    }

    @objc private func retryPendingDeliveries() {
        Task { @MainActor in
            let slots = SinkDispatcher.pendingSlots()
            guard !slots.isEmpty else { return }
            var saved = 0
            var failures: [String] = []
            for slot in slots {
                let outcomes = await self.deliverPending(slot: slot, ignoringSchedule: true)
                let failed = outcomes.filter { !$0.succeeded }
                if !outcomes.isEmpty && failed.isEmpty { saved += 1 }
                let meta = try? Outbox.readMeta(from: slot.metaURL)
                for _ in failed {
                    let meetingTitle = meta?.title ?? "Untitled Recording"
                    failures.append("“\(meetingTitle)” couldn't be saved to \(transcriptDestinationName()).")
                }
            }
            refreshStatusItem()
            let alert = NSAlert()
            alert.messageText = "Finished Saving Transcripts"
            alert.informativeText = "Saved \(saved) of \(slots.count)."
                + (failures.isEmpty ? "" : "\n\nCouldn't save:\n" + failures.prefix(5).joined(separator: "\n"))
            alert.alertStyle = failures.isEmpty ? .informational : .warning
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    @objc private func showOutbox() {
        let url = Outbox.rootURL
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    private func transcriptDestinationName() -> String {
        Config.transcriptsFolderURL()?.lastPathComponent ?? "the transcripts folder"
    }


    private static var appName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "Notarie"
    }

    private struct StartChoice {
        let title: String
        let tag: CalendarTag?
    }

    /// Prompts for the recording title and, when calendar events are
    /// available, lets the user attach one (→ calendar_event_id +
    /// attendees on the recording). A typed title wins; otherwise the
    /// chosen event's title is used.
    private func promptForStart(events: [UpcomingEvent]) -> StartChoice? {
        let alert = NSAlert()
        alert.messageText = "New Recording"
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel")

        let width: CGFloat = 300
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: width, height: 24))
        field.placeholderString = "Q3 planning sync"

        guard !events.isEmpty else {
            alert.informativeText = "Enter a title for this meeting."
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            return StartChoice(title: title.isEmpty ? "untitled" : title, tag: nil)
        }

        alert.informativeText = "Choose a calendar event, or enter a different title."
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: width, height: 26))
        popup.addItem(withTitle: "No calendar event")
        for event in events {
            let mins = Int(event.start.timeIntervalSinceNow / 60)
            let when = mins >= 0 ? "in \(mins)m" : "\(-mins)m ago"
            let item = NSMenuItem(title: "\(event.title ?? "(untitled)") — \(when)", action: nil, keyEquivalent: "")
            item.representedObject = event
            popup.menu?.addItem(item)
        }

        let stack = NSStackView(views: [popup, field])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: width, height: 62)
        alert.accessoryView = stack
        alert.window.initialFirstResponder = popup

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }

        let event = popup.selectedItem?.representedObject as? UpcomingEvent
        let typed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = !typed.isEmpty ? typed : (event?.title ?? "untitled")
        return StartChoice(title: title, tag: event.flatMap(Self.tag(for:)))
    }

    private func presentError(_ message: String, error: Error) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = userMessage(for: error) + technicalDetail(for: error)
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// The error itself under the plain sentence, for the cases that get only
    /// a general one, so a failure can still be told apart (it may name a
    /// file on this Mac; the alert is only shown to its user).
    private func technicalDetail(for error: Error) -> String {
        switch error {
        case is AudioFileImporter.ImportError, is VoiceMemoImporter.ImportError, is VoiceMemoLibraryError,
             is ConfigError, is CancellationError, is VoiceStoreError:
            return ""
        default:
            return "\n\nDetails: \(error)"
        }
    }

    private func userMessage(for error: Error) -> String {
        switch error {
        case is RecordingSessionError:
            return "Notarie couldn't change the recording state. Quit and reopen Notarie, then try again."
        case is MicCaptureError, is SystemAudioCaptureError, is SystemAudioTapError,
             is PaddedCAFWriter.OpenError, is CoreAudioHAL.Failure:
            return "Notarie couldn't record audio. Check its audio permissions and your Mac's free storage, then try again."
        case let error as TranscriptionJob.JobError:
            switch error {
            case .noAudio:
                return "No audio is available for this recording."
            case .cloudRefusedForLocalOnly:
                return "This recording is set to stay on this Mac. Choose an on-device model and try again."
            case .badSegmentTimes:
                return "Notarie couldn't read the timing in this transcript. Transcribe the recording again."
            case .noResults:
                return "Transcribe this recording again before changing its speaker names."
            }
        case is Transcriber.TranscriberError, is CloudTranscriberError,
             is AudioExportError, is EchoCanceller.EchoError:
            return "Notarie couldn't transcribe this recording. Check your connection if you chose OpenAI, then try again."
        case is ConfigError:
            return "Add your OpenAI API key in Settings › Cloud, then try again."
        case let error as AudioFileImporter.ImportError:
            switch error {
            case .noAudioTrack:
                return "This file has no audio track. Choose another file."
            case .unreadable:
                return "This file couldn't be opened as audio. Check the file and try again."
            }
        case let error as VoiceMemoImporter.ImportError:
            switch error {
            case .notDownloaded:
                return "This voice memo hasn't finished syncing from iCloud. Open it in Voice Memos on this Mac, then try again."
            }
        case let error as VoiceMemoLibraryError:
            switch error {
            case .libraryNotFound:
                return "Notarie couldn't find the Voice Memos library. Open Voice Memos and check that iCloud sync is on."
            case .accessDenied:
                return "Allow Notarie under System Settings › Privacy & Security › Full Disk Access, then reopen it."
            case .sqlite, .transcriptUnreadable:
                return "Notarie couldn't read the Voice Memos library. Open Voice Memos, wait for syncing to finish, then try again."
            }
        case let error as VoiceStoreError:
            return error.description
        case is KeychainError, is SettingsError:
            return "Notarie couldn't read or save its settings. Quit and reopen Notarie, then try again."
        case is EventKitCalendarError:
            return "Calendar access isn't available. Allow Notarie under System Settings › Privacy & Security › Calendars, then try again."
        case is CancellationError:
            return "Cancelled."
        default:
            return "Try again. If the problem continues, quit and reopen Notarie."
        }
    }

    // MARK: Icons

    /// Idle icon: the app icon's sheet of paper, drawn small: a sound wave
    /// above two lines of text (template, takes on the menu bar's tint).
    private static func idleIcon() -> NSImage? {
        sheetIcon(wave: true, description: "Notarie")
    }

    /// The sheet as a template image, 18 pt. With `wave` the top holds a
    /// sound wave, otherwise more lines of text (transcribing: the sound
    /// has become text).
    static func sheetIcon(wave: Bool, description: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let sheet = NSBezierPath(roundedRect: NSRect(x: 3.25, y: 1.25, width: 11.5, height: 15.5), xRadius: 2.5, yRadius: 2.5)
            sheet.lineWidth = 1.5
            sheet.stroke()
            func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
                NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: min(w, h) / 2, yRadius: min(w, h) / 2).fill()
            }
            if wave {
                let heights: [CGFloat] = [2, 4.5, 6, 3.5, 5, 2.5]
                for (i, h) in heights.enumerated() { bar(5.4 + CGFloat(i) * 1.25, 11.6 - h / 2, 0.95, h) }
            } else {
                bar(5.5, 12.4, 7, 1.3)
                bar(5.5, 9.9, 5, 1.3)
            }
            bar(5.5, 6.4, 7, 1.3)
            bar(5.5, 3.9, 4.5, 1.3)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    private static func recordingIcon() -> NSImage? {
        // Red filled circle, palette-tinted. isTemplate must be false at
        // the call site or the status bar strips color back to monochrome.
        let config = NSImage.SymbolConfiguration(paletteColors: [.systemRed])
        return NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "Notarie recording")?
            .withSymbolConfiguration(config)
    }

    private static func transcribingIcon() -> NSImage? {
        sheetIcon(wave: false, description: "Notarie transcribing")
    }
}
