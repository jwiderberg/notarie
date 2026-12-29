//
// The Settings window: every user-facing setting, so the .env file is only
// ever a developer override. Six tabs as toolbar icons — General,
// Transcription, Speakers, Calendar, Cloud, Permissions — each a page of
// grouped rows (FormGroups.swift).
//
// Controls show the EFFECTIVE value (Config's resolver: env > Settings >
// .env > default) and write through Settings.shared, so what the window
// shows is what the next recording uses. When an environment variable or a
// .env line is what's in force, the row says so — otherwise a value that
// "won't stick" would look like a bug.
//
// Validation happens before the write and is shown inline under the field;
// nothing is stored that the resolver would later have to reject.
//
// The Permissions helpers (status + System Settings deep links) are shared
// with the onboarding window.
//

import AppKit
import AVFoundation
import CoreGraphics
import EventKit
import ServiceManagement
import os.log

private let settingsWindowLog = Logger(subsystem: "com.jwiderberg.notarie", category: "SettingsWindow")

// MARK: - Permissions (shared with Onboarding)

struct PermissionStatus {
    enum Level { case ok, attention, neutral }
    let text: String
    let level: Level

    var color: NSColor {
        switch level {
        case .ok: return .systemGreen
        case .attention: return .systemOrange
        case .neutral: return .secondaryLabelColor
        }
    }
}

/// Each capture engine needs a different grant: ScreenCaptureKit needs
/// Screen Recording, a Core Audio process tap needs System Audio Recording.
extension SystemAudioEngineKind {
    var displayName: String {
        switch self {
        case .sck: return "Screen Recording"
        case .taps: return "System Audio Recording"
        }
    }
}

@MainActor
enum Permissions {
    /// The engine the NEXT recording will use; the Permissions tab and the
    /// onboarding step show the grant that engine needs.
    static var systemAudioEngine: SystemAudioEngineKind { Config.systemAudioEngine() }

    enum Pane: String {
        case microphone = "Privacy_Microphone"
        case screenRecording = "Privacy_ScreenCapture"   // also System Audio Recording
        case calendars = "Privacy_Calendars"
        case fullDiskAccess = "Privacy_AllFiles"
    }

    static func open(_ pane: Pane) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") {
            NSWorkspace.shared.open(url)
        }
    }

    static func microphone() -> PermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return PermissionStatus(text: "Granted", level: .ok)
        case .notDetermined: return PermissionStatus(text: "Not requested yet", level: .attention)
        case .denied: return PermissionStatus(text: "Off. Turn it on in System Settings", level: .attention)
        case .restricted: return PermissionStatus(text: "Restricted by the system", level: .attention)
        @unknown default: return PermissionStatus(text: "Unknown", level: .neutral)
        }
    }

    static var microphoneGranted: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    /// Shows the macOS prompt the first time; afterwards macOS answers from
    /// its record without asking, so a denial has to be undone in Settings.
    static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    static func screenRecording() -> PermissionStatus {
        // Preflight can lag a grant made while the app runs (macOS caches it
        // per process); the capture itself is the final word.
        CGPreflightScreenCaptureAccess()
            ? PermissionStatus(text: "Granted", level: .ok)
            : PermissionStatus(text: "Not allowed. If you just allowed it, restart Notarie", level: .attention)
    }

    /// The tap grant has no query API: it shows up the first time a tap
    /// starts, and a denied tap just delivers silence.
    static func systemAudioRecording() -> PermissionStatus {
        PermissionStatus(text: "Unknown until the first recording", level: .neutral)
    }

    static func calendar() -> PermissionStatus {
        let status = EKEventStore.authorizationStatus(for: .event)
        let text = EventKitCalendar.describe(status).prefix(1).uppercased() + EventKitCalendar.describe(status).dropFirst()
        return PermissionStatus(text: text, level: status == .fullAccess ? .ok : .attention)
    }

    /// Full Disk Access has no query API either; listing the Voice Memos
    /// library folder is the cheapest read it gates, and it's the only
    /// thing the app needs FDA for.
    static func fullDiskAccess() -> PermissionStatus {
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: VoiceMemoLibrary.recordingsURL.path)
            return PermissionStatus(text: "Granted", level: .ok)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return PermissionStatus(text: "No Voice Memos library on this Mac", level: .neutral)
        } catch {
            return PermissionStatus(text: "Not granted", level: .attention)
        }
    }
}

// MARK: - Small layout helpers (shared with Onboarding)

@MainActor
enum SettingsUI {
    static let controlColumnWidth: CGFloat = 430

    static var appName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "Notarie"
    }

    static func note(_ text: String, width: CGFloat = controlColumnWidth) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = width
        return label
    }

    /// An inline message under a field: red for a rejected value, grey for
    /// "this value comes from somewhere else". Hidden while empty.
    static func messageLabel(width: CGFloat = controlColumnWidth) -> NSTextField {
        let label = note("", width: width)
        label.isHidden = true
        return label
    }

    static func show(_ label: NSTextField, error: String?) {
        label.stringValue = error ?? ""
        label.textColor = .systemRed
        setHidden(label, (error ?? "").isEmpty)
    }

    /// Hides a view and, when it sits in a grid, its whole row — a hidden
    /// view alone still leaves the row's spacing behind as a gap.
    static func setHidden(_ view: NSView, _ hidden: Bool) {
        view.isHidden = hidden
        if let grid = view.superview as? NSGridView {
            grid.cell(for: view)?.row?.isHidden = hidden
        }
    }

    static func show(_ label: NSTextField, info: String?) {
        label.stringValue = info ?? ""
        label.textColor = .secondaryLabelColor
        setHidden(label, (info ?? "").isEmpty)
    }

    static func hstack(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .firstBaseline
        stack.spacing = spacing
        return stack
    }

    static func vstack(_ views: [NSView], spacing: CGFloat = 6) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        return stack
    }

    static func numberField(width: CGFloat = 60) -> NSTextField {
        let field = NSTextField()
        field.alignment = .right
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        // Commit on focus loss too, not only on Return — otherwise a value
        // typed before switching tabs silently doesn't save.
        field.cell?.sendsActionOnEndEditing = true
        return field
    }

    static func textField(width: CGFloat) -> NSTextField {
        let field = NSTextField()
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        field.cell?.sendsActionOnEndEditing = true
        return field
    }

    /// Where a key's value comes from, when that isn't this window.
    static func overrideNote(for key: SettingKey) -> String? {
        switch Config.resolve(key)?.source {
        case .env?:
            return "Overridden by the \(key.envKey ?? key.name) environment variable while it is set."
        case .dotEnv?:
            return "Read from the .env file (a developer setting). A value set here replaces it."
        default:
            return nil
        }
    }

    /// A tab page: the grid pinned to the top-left with standard margins,
    /// inside a scroll view, so every tab fits the same fixed window. A tab
    /// taller than the window scrolls instead of resizing it; short tabs
    /// show no scroll bar.
    static func page(_ content: NSView) -> NSView {
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = document
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: document.topAnchor, constant: 18),
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -20),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -18),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        return scroll
    }
}

private final class FlippedListView: NSView {
    override var isFlipped: Bool { true }
}
// MARK: - Window

/// A tab's page. Its content can be replaced (Permissions is rebuilt when
/// the capture engine changes).
@MainActor
private final class TabPage: NSViewController {
    init(_ content: NSView) {
        super.init(nibName: nil, bundle: nil)
        view = NSView(frame: NSRect(origin: .zero, size: SettingsWindowController.contentSize))
        setContent(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func setContent(_ content: NSView) {
        view.subviews.forEach { $0.removeFromSuperview() }
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.topAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }
}

/// The tabs as toolbar icons, the way macOS settings windows have them.
@MainActor
private final class SettingsTabs: NSTabViewController {
    var onSelect: () -> Void = {}

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        onSelect()
    }
}

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTokenFieldDelegate {
    enum Tab: String, CaseIterable {
        case general, transcription, speakers, calendar, cloud, permissions

        var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .transcription: return "waveform"
            case .speakers: return "person.2"
            case .calendar: return "calendar"
            case .cloud: return "cloud"
            case .permissions: return "lock.shield"
            }
        }
    }

    /// One size for every tab: a tab that needs more height scrolls.
    static let contentSize = NSSize(width: 700, height: 580)
    private static let messageWidth = SettingsUI.groupWidth - 28

    private let onRunSetup: () -> Void
    private let updater: Updater?
    private let onInstallUpdate: () -> Void
    private let onOpenVoices: () -> Void
    private let voicesSummary: () -> String?
    private let onClose: () -> Void
    private let tabs = SettingsTabs()
    private var pages: [Tab: TabPage] = [:]
    private var tabView: NSTabView { tabs.tabView }
    private var refreshTimer: Timer?

    // General
    private let folderMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private let folderPathLabel = SettingsUI.note("", width: messageWidth)
    private let folderMessage = SettingsUI.messageLabel(width: messageWidth)
    private let keepDaysPopup = NSPopUpButton()
    private let keepDaysMessage = SettingsUI.messageLabel(width: messageWidth)
    private let autoStopPopup = NSPopUpButton()
    private let autoStopMessage = SettingsUI.messageLabel(width: messageWidth)
    private let launchAtLoginCheckbox = SettingsUI.toggle("Open at login")
    private let launchAtLoginStatus = SettingsUI.note("")
    private let launchAtLoginMessage = SettingsUI.messageLabel(width: messageWidth)
    private let detailsCheckbox = SettingsUI.toggle("Add meeting details")
    private let jsonCheckbox = SettingsUI.toggle("Also save a JSON file")
    private let updatesCheckbox = SettingsUI.toggle("Check for updates")
    private let updateButton = NSButton(title: "Check Now", target: nil, action: nil)
    private let updateStatus = SettingsUI.note("")
    private let updateMessage = SettingsUI.messageLabel(width: messageWidth)

    // Transcription
    private let modelPopup = NSPopUpButton()
    private let enginePopup = NSPopUpButton()
    private let languagePopup = NSPopUpButton()
    private let languageMessage = SettingsUI.messageLabel(width: messageWidth)
    private let languagesField = NSTokenField()
    private let languagesMessage = SettingsUI.messageLabel(width: messageWidth)
    private let marginField = SettingsUI.numberField()
    private let marginMessage = SettingsUI.messageLabel(width: messageWidth)
    private let advancedDisclosure = NSButton()
    private var advancedViews: [NSView] = []
    private let echoCheckbox = SettingsUI.toggle("Remove echo")
    private let voiceMemoPopup = NSPopUpButton()
    private let excludedTable = NSTableView()
    private var excludedIDs: [String] = []
    private let removeExcludedButton = NSButton()
    private let excludedMessage = SettingsUI.messageLabel(width: messageWidth)

    // Speakers
    private let diarizeCheckbox = SettingsUI.toggle("Tell speakers apart")
    private let voicesCheckbox = SettingsUI.toggle("Recognise voices from earlier recordings")
    private let callWindowCheckbox = SettingsUI.toggle("Read names from the call window")
    private let inviteesCheckbox = SettingsUI.toggle("Suggest calendar guests")
    private let voicesSummaryLabel = SettingsUI.note("")

    // Cloud
    private let cloudCheckbox = SettingsUI.toggle("Cloud transcription")
    private let keyField = NSSecureTextField()
    private let keyStatusLabel = SettingsUI.note("")
    private let keyMessage = SettingsUI.messageLabel(width: messageWidth)
    private let testKeyButton = NSButton(title: "Test Key", target: nil, action: nil)

    // Calendar
    private let calendarSourcePopup = NSPopUpButton()
    private let calendarLeadPopup = NSPopUpButton()
    private let calendarLeadMessage = SettingsUI.messageLabel(width: messageWidth)
    private let calendarList = SettingsUI.vstack([], spacing: 4)
    private var calendarListRefs: [CalendarRef] = []
    private var calendarListViews: [NSView] = []
    private let calendarStatusLabel = NSTextField(labelWithString: "")
    private let calendarGrantButton = NSButton(title: "Grant Calendar Access…", target: nil, action: nil)
    private let calendarMessage = SettingsUI.messageLabel(width: messageWidth)
    private var eventKitViews: [NSView] = []

    // Permissions
    private struct PermissionRow {
        let status: NSTextField
        let button: NSButton
    }
    private var micRow: PermissionRow?
    private var screenRow: PermissionRow?
    private var systemAudioRow: PermissionRow?
    private var calendarRow: PermissionRow?
    private var fdaRow: PermissionRow?
    private var screenRecordingRequested = false

    /// `voicesSummary` is the line beside Open Voices… (nil: nothing stored).
    init(onRunSetup: @escaping () -> Void, onOpenVoices: @escaping () -> Void = {},
         voicesSummary: @escaping () -> String? = { nil }, updater: Updater? = nil,
         onInstallUpdate: @escaping () -> Void = {}, onClose: @escaping () -> Void) {
        self.updater = updater
        self.onInstallUpdate = onInstallUpdate
        self.onRunSetup = onRunSetup
        self.onOpenVoices = onOpenVoices
        self.voicesSummary = voicesSummary
        self.onClose = onClose
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.contentSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered, defer: false
        )
        super.init(window: window)
        window.delegate = self
        buildUI()
        reloadAll()
        window.center()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStatuses() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        // No field pre-focused: a focus ring reads as "this needs your
        // attention".
        window?.makeFirstResponder(nil)
    }

    func select(_ tab: Tab) {
        if let index = Tab.allCases.firstIndex(of: tab) { tabs.selectedTabViewItemIndex = index }
        tabChanged()
    }

    /// Coming back from the Voices window: its answers change the summary.
    func windowDidBecomeKey(_ notification: Notification) { reloadSpeakers() }

    func windowWillClose(_ notification: Notification) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        onClose()
    }

    private func buildUI() {
        tabs.tabStyle = .toolbar
        for tab in Tab.allCases {
            let content: NSView
            switch tab {
            case .general: content = buildGeneral()
            case .transcription: content = buildTranscription()
            case .speakers: content = buildSpeakers()
            case .calendar: content = buildCalendar()
            case .cloud: content = buildCloud()
            case .permissions: content = buildPermissions()
            }
            let page = TabPage(SettingsUI.page(content))
            pages[tab] = page
            let item = NSTabViewItem(viewController: page)
            item.identifier = tab.rawValue
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
        tabs.onSelect = { [weak self] in self?.tabChanged() }
        window?.contentViewController = tabs
        window?.toolbarStyle = .preference
        window?.setContentSize(Self.contentSize)
        tabChanged()
    }

    /// The window is named after its tab, and a tab switch refreshes the
    /// permission rows at once instead of on the next timer tick.
    private func tabChanged() {
        let raw = tabView.selectedTabViewItem?.identifier as? String
        window?.title = raw.flatMap(Tab.init(rawValue:))?.title ?? "\(SettingsUI.appName) Settings"
        reloadSpeakers()
        refreshStatuses()
    }

    private func reloadAll() {
        reloadGeneral()
        reloadTranscription()
        reloadSpeakers()
        reloadCloud()
        reloadCalendar()
        refreshStatuses()
    }

    private func wire(_ control: NSControl, _ action: Selector, width: CGFloat? = nil) {
        control.target = self
        control.action = action
        if let width { control.widthAnchor.constraint(equalToConstant: width).isActive = true }
    }

    private func groups(_ views: [NSView]) -> NSView { SettingsUI.vstack(views, spacing: 18) }

    // MARK: General

    private func buildGeneral() -> NSView {
        folderMenu.widthAnchor.constraint(equalToConstant: 220).isActive = true
        folderMenu.addItem(withTitle: "")
        for (title, action) in [("Choose Folder…", #selector(chooseFolder)), ("Show in Finder", #selector(revealFolder)),
                                ("Stop Saving to a Folder", #selector(turnFolderOff))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            folderMenu.menu?.addItem(item)
        }
        folderMenu.menu?.autoenablesItems = false
        folderMenu.setAccessibilityLabel("Transcripts folder")
        folderPathLabel.lineBreakMode = .byTruncatingMiddle
        folderPathLabel.maximumNumberOfLines = 1
        folderPathLabel.isSelectable = true
        wire(detailsCheckbox, #selector(detailsToggled))
        wire(jsonCheckbox, #selector(jsonToggled))
        wire(keepDaysPopup, #selector(keepDaysChanged), width: 220)
        wire(autoStopPopup, #selector(autoStopChanged), width: 220)
        wire(launchAtLoginCheckbox, #selector(launchAtLoginToggled))
        wire(updatesCheckbox, #selector(updatesToggled))
        // Its title changes ("Check Now", "Update to 0.7.0…"), so it gets
        // its width before it goes into a row.
        wire(updateButton, #selector(updateButtonPressed), width: 170)
        let rerun = NSButton(title: "Run Setup Again…", target: self, action: #selector(runSetupAgain))
        return groups([
            SettingsUI.group("Transcripts", [
                SettingsUI.row("Folder", note: "Each transcript is saved here as a Markdown file. \(SettingsUI.appName) adds and updates files there and never deletes any. Without a folder, transcripts stay inside the app.",
                               control: folderMenu, below: [folderPathLabel, folderMessage]),
                SettingsUI.row("Add meeting details", note: "Guests, location and invite notes. The title, time and calendar link are always in the file. Applies to new transcripts.",
                               control: detailsCheckbox),
                SettingsUI.row("Also save a JSON file", note: "Beside each transcript, with each line's speaker and times, for your own scripts. Turning it on also writes one for every transcript \(SettingsUI.appName) still has.",
                               control: jsonCheckbox),
            ]),
            SettingsUI.group("Audio", [
                SettingsUI.row("Keep audio for", note: "After that the audio is deleted. Transcripts in your folder are never deleted.",
                               control: keepDaysPopup, below: [keepDaysMessage]),
                SettingsUI.row("Stop recording after", note: "Ends a recording nobody has spoken in.",
                               control: autoStopPopup, below: [autoStopMessage]),
            ]),
            SettingsUI.group("Startup", [
                SettingsUI.row("Open at login", status: launchAtLoginStatus, control: launchAtLoginCheckbox, below: [launchAtLoginMessage]),
                SettingsUI.row("Setup", note: "Asks for the folder and the permissions again.", control: rerun),
            ]),
            SettingsUI.group("Updates", [
                SettingsUI.row("Check for updates", note: "Once a day, asks GitHub whether there is a newer version. Nothing about you or your recordings is sent, and nothing is installed without a click.",
                               control: updatesCheckbox, below: [updateMessage]),
                SettingsUI.row("Version", status: updateStatus, control: updateButton),
            ]),
        ])
    }

    private func reloadGeneral() {
        let folder = Config.transcriptsFolderURL()
        folderMenu.item(at: 0)?.title = folder?.lastPathComponent ?? "None"
        folderMenu.toolTip = folder?.path
        folderMenu.item(at: 2)?.isEnabled = folder != nil
        folderMenu.item(at: 3)?.isEnabled = folder != nil && SettingsStorage.isSet(.transcriptsFolderPath)
        folderPathLabel.stringValue = folder?.path ?? ""
        folderPathLabel.isHidden = folder == nil
        SettingsUI.show(folderMessage, info: SettingsUI.overrideNote(for: .transcriptsFolderPath)
            ?? folder.flatMap { MarkdownFolderSink.isHiddenFromBackgroundJobs($0) ? MarkdownFolderSink.hiddenFromBackgroundJobsNote : nil })

        detailsCheckbox.state = Config.markdownFullMeetingDetails() ? .on : .off
        jsonCheckbox.state = Config.writeTranscriptJSON() ? .on : .off
        fill(keepDaysPopup, NumberChoices.values([7, 30, 90, 365, 0], current: Config.recordingsKeepDays()),
             current: Config.recordingsKeepDays(), title: NumberChoices.keepAudioTitle)
        SettingsUI.show(keepDaysMessage, info: SettingsUI.overrideNote(for: .recordingsKeepDays))
        fill(autoStopPopup, NumberChoices.values([5, 10, 30, 0], current: Config.autoStopSilenceMinutes()),
             current: Config.autoStopSilenceMinutes(), title: NumberChoices.autoStopTitle)
        SettingsUI.show(autoStopMessage, info: SettingsUI.overrideNote(for: .autoStopSilenceMinutes))
        reloadLaunchAtLogin()
        reloadUpdates()
    }

    /// The Updates group, from what the updater knows now. AppDelegate
    /// calls it whenever that changes.
    func reloadUpdates() {
        updatesCheckbox.state = Config.checkForUpdates() ? .on : .off
        SettingsUI.show(updateMessage, info: SettingsUI.overrideNote(for: .checkForUpdates))
        guard let updater else {
            updateStatus.stringValue = "\(SettingsUI.appName) \(AppInfo.version)"
            updateButton.isEnabled = false
            return
        }
        updateStatus.stringValue = updater.summary
        if case .failed = updater.status { updateStatus.textColor = .systemRed } else { updateStatus.textColor = .secondaryLabelColor }
        updateButton.title = updater.available.map { "Update to \($0.version)…" } ?? "Check Now"
        updateButton.isEnabled = !updater.isWorking
    }

    @objc private func updatesToggled() {
        Settings.shared.set(Setting.checkForUpdates, updatesCheckbox.state == .on)
        updater?.settingChanged()
        reloadUpdates()
    }

    @objc private func updateButtonPressed() {
        guard let updater else { return }
        if updater.available != nil {
            onInstallUpdate()
        } else {
            Task { await updater.check() }
        }
    }

    private func fill(_ popup: NSPopUpButton, _ values: [Int], current: Int, title: (Int) -> String) {
        popup.removeAllItems()
        for value in values {
            popup.addItem(withTitle: title(value))
            popup.lastItem?.representedObject = value
        }
        if let index = values.firstIndex(of: current) { popup.selectItem(at: index) }
    }

    /// SMAppService is the source of truth — the user can also flip it in
    /// System Settings › General › Login Items, so nothing is cached here.
    private func reloadLaunchAtLogin() {
        let status = SMAppService.mainApp.status
        launchAtLoginCheckbox.state = (status == .enabled || status == .requiresApproval) ? .on : .off
        // The switch says on or off; the line under the name is for the rest.
        switch status {
        case .enabled, .notRegistered: launchAtLoginStatus.stringValue = ""
        case .requiresApproval: launchAtLoginStatus.stringValue = "Waiting for approval in System Settings › Login Items"
        // What macOS reports for a copy it hasn't registered as an app yet
        // (e.g. run straight from a build folder); registering may fix it.
        case .notFound: launchAtLoginStatus.stringValue = "Off (macOS doesn't know this copy of the app yet)"
        @unknown default: launchAtLoginStatus.stringValue = "Unknown"
        }
        launchAtLoginStatus.isHidden = launchAtLoginStatus.stringValue.isEmpty
    }

    @objc private func chooseFolder() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        panel.message = "Finished transcripts are written to this folder."
        if let current = Config.transcriptsFolderURL() { panel.directoryURL = current }
        panel.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url, let self else { return }
                do {
                    try Settings.shared.setValue(fromString: url.path, for: .transcriptsFolderPath)
                    self.reloadGeneral()
                } catch {
                    SettingsUI.show(self.folderMessage, error: String(describing: error))
                }
            }
        }
    }

    @objc private func revealFolder() {
        guard let url = Config.transcriptsFolderURL() else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            SettingsUI.show(folderMessage, error: "The folder doesn't exist yet. Notarie creates it with the first transcript.")
        }
    }

    @objc private func turnFolderOff() {
        try? Settings.shared.reset(.transcriptsFolderPath)
        reloadGeneral()
    }

    @objc private func keepDaysChanged() {
        commitCount(keepDaysPopup, key: .recordingsKeepDays, message: keepDaysMessage)
    }

    @objc private func autoStopChanged() {
        commitCount(autoStopPopup, key: .autoStopSilenceMinutes, message: autoStopMessage)
    }

    private func commitCount(_ popup: NSPopUpButton, key: SettingKey, message: NSTextField) {
        guard let value = popup.selectedItem?.representedObject as? Int else { return }
        // Choosing what is already in force must not turn a default into a
        // stored setting.
        guard String(value) != Config.displayValue(for: key) else { return }
        do {
            try Settings.shared.setValue(fromString: String(value), for: key)
            reloadGeneral()
        } catch {
            SettingsUI.show(message, error: String(describing: error))
        }
    }

    @objc private func launchAtLoginToggled() {
        do {
            if launchAtLoginCheckbox.state == .on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            SettingsUI.show(launchAtLoginMessage, error: nil)
        } catch {
            SettingsUI.show(launchAtLoginMessage, error: "Couldn't change the login item: \(error.localizedDescription)")
        }
        reloadLaunchAtLogin()
    }

    @objc private func runSetupAgain() {
        onRunSetup()
    }

    // MARK: Transcription

    private func buildTranscription() -> NSView {
        wire(modelPopup, #selector(modelChanged), width: 320)
        wire(languagePopup, #selector(languageChanged), width: 220)
        wire(languagesField, #selector(languagesChanged), width: 260)
        languagesField.delegate = self
        languagesField.cell?.sendsActionOnEndEditing = true
        languagesField.placeholderString = "English, Swedish"
        languagesField.setAccessibilityLabel("Your languages")
        voiceMemoPopup.addItems(withTitles: ["Transcribe on this Mac", "Use the iPhone's own transcript"])
        wire(voiceMemoPopup, #selector(voiceMemoChanged), width: 260)
        wire(enginePopup, #selector(engineChanged), width: 220)
        wire(echoCheckbox, #selector(echoToggled))

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("bundleID"))
        column.isEditable = true
        column.width = 236
        excludedTable.addTableColumn(column)
        excludedTable.headerView = nil
        excludedTable.dataSource = self
        excludedTable.rowHeight = 18
        excludedTable.setAccessibilityLabel("Apps left out")
        let scroll = NSScrollView()
        scroll.documentView = excludedTable
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.widthAnchor.constraint(equalToConstant: 260).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 60).isActive = true
        let add = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "Add an app")!,
                           target: self, action: #selector(showAddAppMenu(_:)))
        removeExcludedButton.image = NSImage(systemSymbolName: "minus", accessibilityDescription: "Remove the selected app")
        removeExcludedButton.imagePosition = .imageOnly
        wire(removeExcludedButton, #selector(removeExcluded))
        for button in [add, removeExcludedButton] {
            button.bezelStyle = .smallSquare
            button.widthAnchor.constraint(equalToConstant: 26).isActive = true
            button.heightAnchor.constraint(equalToConstant: 22).isActive = true
        }
        let excluded = SettingsUI.vstack([scroll, SettingsUI.hstack([add, removeExcludedButton], spacing: 0)], spacing: 4)

        advancedDisclosure.bezelStyle = .disclosure
        advancedDisclosure.setButtonType(.pushOnPushOff)
        advancedDisclosure.title = ""
        advancedDisclosure.setAccessibilityLabel("Show the advanced settings")
        wire(advancedDisclosure, #selector(advancedToggled))
        wire(marginField, #selector(marginChanged))
        marginField.setAccessibilityLabel("Language margin")
        let marginLine = SettingsUI.hstack([NSTextField(labelWithString: "Language margin:"), marginField,
                                            NSTextField(labelWithString: "(0 turns it off)")])
        let marginNote = SettingsUI.note("How much more likely another language has to be before \(SettingsUI.appName) uses it instead of your main one. The default is 0.2.",
                                         width: Self.messageWidth)
        advancedViews = [marginLine, marginNote]
        advancedViews.forEach { $0.isHidden = true }

        return groups([
            SettingsUI.group("Speech to text", [
                SettingsUI.row("Model", note: "Used for new recordings. OpenAI is listed once it is turned on under Cloud.", control: modelPopup),
                SettingsUI.row("Language", note: "Detect works out which of your languages is spoken, also when it changes during a meeting. Choose one to use it for every recording.",
                               control: languagePopup, below: [languageMessage]),
                SettingsUI.row("Your languages", note: "The ones spoken in your meetings, main one first. Type a name or a code, such as Swedish or sv.",
                               control: languagesField, below: [languagesMessage]),
                SettingsUI.row("Voice Memos", note: "The iPhone's own transcript is instant but often gets names wrong.", control: voiceMemoPopup),
            ]),
            SettingsUI.group("Call audio", [
                SettingsUI.row("Record the call with", note: "The permission \(SettingsUI.appName) uses for the other side of a call. Try Screen Recording if the other side is silent. Applies from the next recording.",
                               control: enginePopup),
                SettingsUI.row("Remove echo", note: "On speakers, takes the other side's voice out of your track after the call.", control: echoCheckbox),
                SettingsUI.row("Leave out these apps", note: "Their sound isn't recorded, for example a tool that plays your own microphone back. Applies from the next recording. Double-click a row to edit it.",
                               control: excluded, below: [excludedMessage]),
            ]),
            SettingsUI.group(nil, [
                SettingsUI.row("Advanced", note: "Leave these unless a language is often picked wrongly.",
                               control: advancedDisclosure, below: advancedViews + [marginMessage]),
            ]),
        ])
    }

    private func reloadTranscription() {
        reloadModelPopup()
        reloadEnginePopup()
        reloadLanguagePopup()
        languagesField.objectValue = Config.sttCandidateLanguages()
        SettingsUI.show(languagesMessage, info: SettingsUI.overrideNote(for: .sttLanguages))
        marginField.stringValue = String(format: "%g", Config.sttLanguageMargin())
        SettingsUI.show(marginMessage, info: SettingsUI.overrideNote(for: .sttLanguageMargin))
        echoCheckbox.state = Config.echoCancellationEnabled() ? .on : .off
        voiceMemoPopup.selectItem(at: Config.voiceMemoUsesAppleTranscript() ? 1 : 0)
        excludedIDs = Config.systemAudioExcludedBundleIDs()
        excludedTable.reloadData()
        removeExcludedButton.isEnabled = !excludedIDs.isEmpty
        SettingsUI.show(excludedMessage, info: SettingsUI.overrideNote(for: .systemAudioExcludedBundleIDs))
    }

    @objc private func advancedToggled() {
        let open = advancedDisclosure.state == .on
        advancedViews.forEach { $0.isHidden = !open }
    }

    /// Detect, then the user's languages; a language chosen earlier that is
    /// no longer among them stays listed while it is the one in force.
    private func reloadLanguagePopup() {
        let current = Config.sttLanguageRaw()
        var codes = Config.sttCandidateLanguages()
        if current != "auto", !codes.contains(current) { codes.append(current) }
        languagePopup.removeAllItems()
        languagePopup.addItem(withTitle: "Detect")
        languagePopup.lastItem?.representedObject = "auto"
        languagePopup.menu?.addItem(.separator())
        for code in codes {
            languagePopup.addItem(withTitle: LanguageNames.name(for: code))
            languagePopup.lastItem?.representedObject = code
        }
        if let index = languagePopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == current }) {
            languagePopup.selectItem(at: index)
        }
        SettingsUI.show(languageMessage, info: SettingsUI.overrideNote(for: .sttLanguage))
    }

    @objc private func languageChanged() {
        guard let code = languagePopup.selectedItem?.representedObject as? String, code != Config.sttLanguageRaw() else { return }
        Settings.shared.set(Setting.sttLanguage, code)
        reloadLanguagePopup()
    }

    private func reloadEnginePopup() {
        enginePopup.removeAllItems()
        for kind in SystemAudioEngineKind.allCases {
            enginePopup.addItem(withTitle: kind.displayName)
            enginePopup.lastItem?.representedObject = kind.rawValue
        }
        let current = Config.systemAudioEngine().rawValue
        if let index = enginePopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == current }) {
            enginePopup.selectItem(at: index)
        }
    }

    @objc private func engineChanged() {
        guard let raw = enginePopup.selectedItem?.representedObject as? String,
              let kind = SystemAudioEngineKind(rawValue: raw) else { return }
        Settings.shared.set(Setting.systemAudioEngine, kind)
        rebuildPermissions()
    }

    /// The Permissions rows depend on the engine (Screen Recording for
    /// ScreenCaptureKit, System Audio Recording for taps), and they are
    /// built once; rebuild so the tab matches the choice without reopening
    /// the window. Re-reads the effective engine, so an environment
    /// override that wins over the popup is still reflected truthfully.
    private func rebuildPermissions() {
        pages[.permissions]?.setContent(SettingsUI.page(buildPermissions()))
        refreshStatuses()
    }

    /// Local models always; the cloud model only while it is actually
    /// usable, so the popup can never offer a choice that resolves to
    /// something else (Config.defaultModel falls back to local).
    private func reloadModelPopup() {
        modelPopup.removeAllItems()
        let cloud = Config.cloudTranscriptionAvailable()
        for model in TranscriptionModel.allCases where model.engine == .whisperKit || cloud {
            modelPopup.addItem(withTitle: model.displayName)
            modelPopup.lastItem?.representedObject = model.rawValue
        }
        let current = Config.defaultModel().rawValue
        if let index = modelPopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == current }) {
            modelPopup.selectItem(at: index)
        }
    }

    @objc private func modelChanged() {
        guard let raw = modelPopup.selectedItem?.representedObject as? String,
              let model = TranscriptionModel(rawValue: raw) else { return }
        Settings.shared.set(Setting.defaultModel, model)
    }

    // The language tokens hold codes and show names.

    func tokenField(_ tokenField: NSTokenField, displayStringForRepresentedObject representedObject: Any) -> String? {
        (representedObject as? String).map { LanguageNames.name(for: $0) }
    }

    func tokenField(_ tokenField: NSTokenField, editingStringForRepresentedObject representedObject: Any) -> String? {
        (representedObject as? String).map { LanguageNames.name(for: $0) }
    }

    /// What was typed stays as it is when it is no language, so the message
    /// can quote it.
    func tokenField(_ tokenField: NSTokenField, representedObjectForEditing editingString: String) -> Any? {
        LanguageNames.code(for: editingString) ?? editingString.trimmingCharacters(in: .whitespaces)
    }

    @objc private func languagesChanged() {
        let typed = (languagesField.objectValue as? [Any] ?? []).compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !typed.isEmpty else {
            SettingsUI.show(languagesMessage, error: "Enter at least one language, such as English or sv.")
            return
        }
        var codes: [String] = []
        for entry in typed {
            guard let code = LanguageNames.code(for: entry) else {
                SettingsUI.show(languagesMessage, error: "“\(entry)” isn't a language \(SettingsUI.appName) can transcribe. Type its name or its code, such as Swedish or sv.")
                return
            }
            if !codes.contains(code) { codes.append(code) }
        }
        // The field also fires when it merely loses focus; an unchanged
        // value must not turn a default into a stored setting.
        guard codes != Config.sttCandidateLanguages() else {
            reloadTranscription()
            return
        }
        do {
            try Settings.shared.setValue(fromString: codes.joined(separator: ","), for: .sttLanguages)
            reloadTranscription()
        } catch {
            SettingsUI.show(languagesMessage, error: String(describing: error))
        }
    }

    @objc private func marginChanged() {
        let raw = marginField.stringValue.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(raw), value.isFinite, value >= 0 else {
            SettingsUI.show(marginMessage, error: "Enter a number, 0 or more (default 0.2).")
            return
        }
        guard Float(value) != Config.sttLanguageMargin() else {
            reloadTranscription()
            return
        }
        do {
            try Settings.shared.setValue(fromString: String(value), for: .sttLanguageMargin)
            reloadTranscription()
        } catch {
            SettingsUI.show(marginMessage, error: String(describing: error))
        }
    }

    @objc private func diarizeToggled() {
        Settings.shared.set(Setting.diarizeEnabled, diarizeCheckbox.state == .on)
    }

    @objc private func voicesToggled() {
        if voicesCheckbox.state == .on, !confirmVoices() {
            voicesCheckbox.state = .off
            return
        }
        Settings.shared.set(Setting.recognizeVoices, voicesCheckbox.state == .on)
        reloadSpeakers()
    }

    private func confirmVoices() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Keep voiceprints of the people you record?"
        alert.informativeText = """
        \(SettingsUI.appName) will store a voiceprint of each speaker in the recordings it transcribes on this Mac, including people you haven't named. It uses them only to ask you whether two voices are the same person. Nobody is named without your answer.

        Voiceprints are encrypted and stay on this Mac. They are not put in transcripts, uploaded or backed up. Unnamed ones are deleted with the recording's audio. Named ones stay until you choose Forget in the Voices window. Turning this off stops new ones and keeps the ones already stored.

        Voiceprints are biometric data. In many places, especially for work calls, you need the consent of everyone recorded. Turn this on only if you have it.
        """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Keep Voiceprints")
        return alert.runModal() == .alertSecondButtonReturn
    }

    @objc private func callWindowToggled() {
        Settings.shared.set(Setting.readCallWindow, callWindowCheckbox.state == .on)
    }

    @objc private func detailsToggled() {
        Settings.shared.set(Setting.markdownFullMeetingDetails, detailsCheckbox.state == .on)
    }

    @objc private func jsonToggled() {
        Settings.shared.set(Setting.writeTranscriptJSON, jsonCheckbox.state == .on)
    }

    @objc private func echoToggled() {
        Settings.shared.set(Setting.echoCancellationEnabled, echoCheckbox.state == .on)
    }

    @objc private func voiceMemoChanged() {
        Settings.shared.set(Setting.voiceMemoUsesAppleTranscript, voiceMemoPopup.indexOfSelectedItem == 1)
    }

    private func saveExcluded() {
        // Duplicates and blanks out; order kept as the user arranged it.
        var seen = Set<String>()
        excludedIDs = excludedIDs
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        Settings.shared.set(Setting.systemAudioExcludedBundleIDs, excludedIDs)
        reloadTranscription()
    }

    /// The running apps that aren't left out yet, then a row to type an
    /// identifier into.
    @objc private func showAddAppMenu(_ sender: NSButton) {
        let menu = NSMenu()
        let own = Bundle.main.bundleIdentifier
        var seen = Set(excludedIDs)
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy != .prohibited }
            .compactMap { app -> (String, String)? in
                guard let id = app.bundleIdentifier, id != own else { return nil }
                return (app.localizedName ?? id, id)
            }
            .sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
        for (name, id) in apps where seen.insert(id).inserted {
            menu.addItem(ClosureMenuItem(title: name) { [weak self] in
                self?.excludedIDs.append(id)
                self?.saveExcluded()
            })
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(ClosureMenuItem(title: "Other App…") { [weak self] in self?.addExcludedManually() })
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    private func addExcludedManually() {
        excludedIDs.append("com.example.app")
        excludedTable.reloadData()
        let row = excludedIDs.count - 1
        excludedTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        excludedTable.editColumn(0, row: row, with: nil, select: true)
        removeExcludedButton.isEnabled = true
    }

    @objc private func removeExcluded() {
        let row = excludedTable.selectedRow >= 0 ? excludedTable.selectedRow : excludedIDs.count - 1
        guard excludedIDs.indices.contains(row) else { return }
        excludedIDs.remove(at: row)
        saveExcluded()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { excludedIDs.count }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        excludedIDs.indices.contains(row) ? excludedIDs[row] : nil
    }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {
        guard excludedIDs.indices.contains(row), let value = object as? String else { return }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty && (trimmed.contains(where: \.isWhitespace) || trimmed.contains(",")) {
            SettingsUI.show(excludedMessage, error: "An app identifier has no spaces or commas. For example, com.example.app.")
            return
        }
        excludedIDs[row] = trimmed
        saveExcluded()
    }

    // MARK: Speakers

    private func buildSpeakers() -> NSView {
        wire(diarizeCheckbox, #selector(diarizeToggled))
        wire(callWindowCheckbox, #selector(callWindowToggled))
        wire(inviteesCheckbox, #selector(inviteesToggled))
        wire(voicesCheckbox, #selector(voicesToggled))
        let open = NSButton(title: "Open Voices…", target: self, action: #selector(openVoices))
        return groups([
            SettingsUI.group("Who said what", [
                SettingsUI.row("Tell speakers apart", note: "Gives each voice on a call a letter, such as Them (A) and Them (B).", control: diarizeCheckbox),
            ]),
            SettingsUI.group("Names", [
                SettingsUI.row("Read names from the call window", note: "Reads the Zoom, Teams or Meet window every 2 seconds while recording: the names on the tiles, who is highlighted as speaking, and live captions. Needs Screen Recording. \(SettingsUI.appName) keeps only the text, on this Mac.",
                               control: callWindowCheckbox),
                SettingsUI.row("Suggest calendar guests", note: "Offers the guests of macOS Calendar events during a recording as names to pick. Nothing is stored or sent.",
                               control: inviteesCheckbox),
            ]),
            SettingsUI.group("Voices", [
                SettingsUI.row("Recognise voices from earlier recordings", note: "Compares voices across recordings and asks you when the same person seems to speak again. Nobody is named without your answer.",
                               control: voicesCheckbox),
                SettingsUI.row("People and answers", status: voicesSummaryLabel, control: open),
            ]),
        ])
    }

    private func reloadSpeakers() {
        diarizeCheckbox.state = Config.diarizationEnabled() ? .on : .off
        voicesCheckbox.state = Config.recognizeVoices() ? .on : .off
        callWindowCheckbox.state = Config.readCallWindow() ? .on : .off
        inviteesCheckbox.state = Config.suggestInvitees() ? .on : .off
        voicesSummaryLabel.stringValue = voicesSummary() ?? "No voices stored"
    }

    @objc private func openVoices() { onOpenVoices() }

    // MARK: Cloud

    private func buildCloud() -> NSView {
        wire(cloudCheckbox, #selector(cloudToggled))
        keyField.placeholderString = "sk-…"
        keyField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        keyField.setAccessibilityLabel("OpenAI API key")
        let save = NSButton(title: "Save", target: self, action: #selector(saveKey))
        let remove = NSButton(title: "Remove", target: self, action: #selector(removeKey))
        testKeyButton.target = self
        testKeyButton.action = #selector(testKeyClicked)
        return groups([
            SettingsUI.group("OpenAI", [
                SettingsUI.row("Cloud transcription", note: "Adds an OpenAI model to choose from. Audio is sent to OpenAI only when you choose that model.",
                               control: cloudCheckbox),
                SettingsUI.row("API key", status: keyStatusLabel, note: "The key is stored in your keychain, not in a file. Test Key sends one request to OpenAI to check it.",
                               control: keyField, below: [SettingsUI.hstack([save, remove, testKeyButton]), keyMessage]),
            ]),
        ])
    }

    private func reloadCloud() {
        cloudCheckbox.state = Config.cloudTranscriptionEnabled() ? .on : .off
        let source = Config.resolve(.openAIKey)?.source
        switch source {
        case .keychain?: keyStatusLabel.stringValue = "A key is saved in your keychain."
        case .env?: keyStatusLabel.stringValue = "Using the OPENAI_API_KEY environment variable (developer override)."
        case .dotEnv?: keyStatusLabel.stringValue = "Using the key from the .env file (developer override). Save one here to move it to the Keychain."
        default: keyStatusLabel.stringValue = "No key saved."
        }
        testKeyButton.isEnabled = source != nil || !keyField.stringValue.isEmpty
        if Config.cloudTranscriptionEnabled() && source == nil {
            SettingsUI.show(keyMessage, info: "Cloud models stay hidden until a key is saved.")
        }
        reloadModelPopup()
        reloadEnginePopup()
    }

    @objc private func cloudToggled() {
        Settings.shared.set(Setting.cloudTranscriptionEnabled, cloudCheckbox.state == .on)
        SettingsUI.show(keyMessage, error: nil)
        reloadCloud()
    }

    @objc private func saveKey() {
        let value = keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            SettingsUI.show(keyMessage, error: "Paste a key first.")
            return
        }
        do {
            try Settings.shared.setValue(fromString: value, for: .openAIKey)
            keyField.stringValue = ""
            SettingsUI.show(keyMessage, info: "Saved.")
        } catch {
            SettingsUI.show(keyMessage, error: String(describing: error))
        }
        reloadCloud()
    }

    @objc private func removeKey() {
        do {
            try Settings.shared.reset(.openAIKey)
            SettingsUI.show(keyMessage, info: Config.resolve(.openAIKey) == nil
                ? "Removed."
                : "Removed from your keychain. A developer setting still provides a key.")
        } catch {
            SettingsUI.show(keyMessage, error: String(describing: error))
        }
        reloadCloud()
    }

    /// The last Test Key outcome's HTTP status (nil inside = no response),
    /// for the --settings-window harness, which must not print the key.
    private(set) var lastKeyTestStatus: Int??

    @objc func testKeyClicked() {
        testKeyButton.isEnabled = false
        SettingsUI.show(keyMessage, info: "Testing…")
        Task { @MainActor in
            let result = await testOpenAIKey()
            lastKeyTestStatus = .some(result.status)
            SettingsUI.show(keyMessage, error: nil)
            if result.ok {
                SettingsUI.show(keyMessage, info: result.message)
            } else {
                SettingsUI.show(keyMessage, error: result.message)
            }
            testKeyButton.isEnabled = true
        }
    }

    /// One GET /v1/models with the typed key (or the saved one). Only the
    /// status is reported — the response lists models, nothing secret, but
    /// there's no reason to show it.
    func testOpenAIKey() async -> (ok: Bool, status: Int?, message: String) {
        let typed = keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = typed.isEmpty ? (try? Config.openAIKey()) : typed
        guard let key, let url = URL(string: "https://api.openai.com/v1/models") else {
            return (false, nil, "No key to test.")
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        do {
            let (_, response) = try await HTTP.session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            settingsWindowLog.notice("openai key test: HTTP \(status, privacy: .public)")
            switch status {
            case 200: return (true, status, "The API key works.")
            case 401: return (false, status, "OpenAI rejected this API key. Check that it is current.")
            case 429: return (false, status, "The key works, but the OpenAI account has reached a usage or billing limit.")
            default: return (false, status, "OpenAI answered with error \(status). Try again later.")
            }
        } catch {
            return (false, nil, "Couldn't reach OpenAI. Check your internet connection and try again.")
        }
    }

    // MARK: Calendar

    private func buildCalendar() -> NSView {
        wire(calendarSourcePopup, #selector(calendarSourceChanged), width: 200)
        wire(calendarLeadPopup, #selector(calendarLeadChanged), width: 200)
        wire(calendarGrantButton, #selector(grantCalendarAccess), width: 190)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let page = FlippedView()
        page.translatesAutoresizingMaskIntoConstraints = false
        calendarList.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(calendarList)
        scroll.documentView = page
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalToConstant: Self.messageWidth),
            scroll.heightAnchor.constraint(equalToConstant: 170),
            calendarList.topAnchor.constraint(equalTo: page.topAnchor, constant: 8),
            calendarList.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 8),
            calendarList.trailingAnchor.constraint(lessThanOrEqualTo: page.trailingAnchor, constant: -8),
            calendarList.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -8),
            page.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            page.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
        ])
        let macCalendar = SettingsUI.group("macOS Calendar", [
            SettingsUI.row("Access", status: calendarStatusLabel, note: "macOS Calendar uses the accounts set up in the Calendar app (iCloud, Google, Exchange, CalDAV). Add or remove them in Calendar › Settings › Accounts. Nothing leaves this Mac.",
                           control: calendarGrantButton),
            SettingsUI.row("Calendars", note: "Only the ticked calendars are read. A meeting in two of them counts once.", below: [scroll, calendarMessage]),
        ])
        calendarListViews = [scroll]
        eventKitViews = [macCalendar]
        return groups([
            SettingsUI.group("Meetings", [
                SettingsUI.row("Offer to record meetings from", note: "Before a meeting with a Zoom, Meet or Teams link, \(SettingsUI.appName) offers to record it and names the transcript after the event.",
                               control: calendarSourcePopup),
                SettingsUI.row("Offer", note: "How long before the meeting starts.",
                               control: calendarLeadPopup, below: [calendarLeadMessage]),
            ]),
            macCalendar,
        ])
    }

    private func reloadCalendar() {
        let current = Settings.shared.calendarSource
        calendarSourcePopup.removeAllItems()
        for source in CalendarSource.allCases {
            calendarSourcePopup.addItem(withTitle: source.displayName)
            calendarSourcePopup.lastItem?.representedObject = source.rawValue
        }
        if let index = calendarSourcePopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == current.rawValue }) {
            calendarSourcePopup.selectItem(at: index)
        }
        fill(calendarLeadPopup, NumberChoices.values([1, 2, 5, 10], current: Config.calendarPromptMinutes()),
             current: Config.calendarPromptMinutes(), title: NumberChoices.calendarPromptTitle)
        calendarLeadPopup.isEnabled = current != .off
        SettingsUI.show(calendarLeadMessage, info: SettingsUI.overrideNote(for: .calendarPromptMinutes))
        inviteesCheckbox.state = Config.suggestInvitees() ? .on : .off
        let usesMacCalendar = current == .eventkit || Config.suggestInvitees()
        eventKitViews.forEach { SettingsUI.setHidden($0, !usesMacCalendar) }
        refreshCalendarStatus()
    }

    private func refreshCalendarStatus() {
        let status = Permissions.calendar()
        calendarStatusLabel.stringValue = status.text
        calendarStatusLabel.textColor = status.color
        let determined = EventKitCalendar.authorizationStatus != .notDetermined
        calendarGrantButton.title = determined ? "Open System Settings…" : "Grant Calendar Access…"
        calendarGrantButton.isHidden = EventKitCalendar.isAuthorized
        reloadCalendarList()
    }

    /// The list is rebuilt only when the calendars change: this runs on a
    /// timer too, and a rebuild would scroll it back to the top.
    private func reloadCalendarList() {
        let used = Settings.shared.calendarSource == .eventkit || Config.suggestInvitees()
        let available = used ? EventKitCalendar.calendars() : []
        calendarListViews.forEach { SettingsUI.setHidden($0, available.isEmpty) }
        let chosen = Config.macCalendars()
        let ticked = Set((chosen.isEmpty ? available : CalendarRef.resolve(chosen, in: available)).map(\.id))
        if available != calendarListRefs {
            calendarListRefs = available
            calendarList.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for (i, ref) in available.enumerated() {
                let box = NSButton(checkboxWithTitle: ref.account.isEmpty ? ref.name : "\(ref.name) (\(ref.account))",
                                   target: self, action: #selector(calendarTicked(_:)))
                box.tag = i
                calendarList.addArrangedSubview(box)
            }
        }
        for case let box as NSButton in calendarList.arrangedSubviews {
            box.state = ticked.contains(calendarListRefs[box.tag].id) ? .on : .off
        }
        if !available.isEmpty, !chosen.isEmpty, ticked.isEmpty {
            SettingsUI.show(calendarMessage, error: "None of the chosen calendars is in macOS Calendar any more, so no meetings are read. Tick the ones to use.")
        }
    }

    @objc private func calendarTicked(_ sender: NSButton) {
        let ticked = calendarList.arrangedSubviews.compactMap { $0 as? NSButton }.filter { $0.state == .on }
        // None ticked would be stored as "all".
        guard !ticked.isEmpty else {
            sender.state = .on
            SettingsUI.show(calendarMessage, error: "At least one calendar has to stay ticked. To use none, turn off macOS Calendar above.")
            return
        }
        // A calendar that isn't there right now (an account signed out for a
        // while) stays chosen.
        let there = Set(CalendarRef.resolve(Config.macCalendars(), in: calendarListRefs).map(\.id))
        let away = Config.macCalendars().filter { ref in
            !calendarListRefs.contains { $0.id == ref.id || ($0.account == ref.account && $0.name == ref.name) } && !there.contains(ref.id)
        }
        Settings.shared.set(Setting.macCalendars, (ticked.map { calendarListRefs[$0.tag] } + away).map(\.stored))
        SettingsUI.show(calendarMessage, error: nil)
        reloadCalendarList()
    }

    @objc private func inviteesToggled() {
        Settings.shared.set(Setting.suggestInvitees, inviteesCheckbox.state == .on)
        SettingsUI.show(calendarMessage, error: nil)
        reloadCalendar()
    }

    @objc private func calendarLeadChanged() {
        guard let value = calendarLeadPopup.selectedItem?.representedObject as? Int else { return }
        // Choosing what is already in force must not turn a default into a
        // stored setting.
        guard String(value) != Config.displayValue(for: .calendarPromptMinutes) else { return }
        do {
            try Settings.shared.setValue(fromString: String(value), for: .calendarPromptMinutes)
            reloadCalendar()
        } catch {
            SettingsUI.show(calendarLeadMessage, error: String(describing: error))
        }
    }

    @objc private func calendarSourceChanged() {
        guard let raw = calendarSourcePopup.selectedItem?.representedObject as? String,
              let source = CalendarSource(rawValue: raw) else { return }
        Settings.shared.calendarSource = source
        SettingsUI.show(calendarMessage, error: nil)
        reloadCalendar()
    }

    /// Asks once; after a decision macOS won't show the prompt again, so a
    /// denial is undone in System Settings.
    @objc func grantCalendarAccess() {
        guard EventKitCalendar.authorizationStatus == .notDetermined else {
            Permissions.open(.calendars)
            return
        }
        Task { @MainActor in
            do {
                _ = try await EventKitCalendar.requestAccess()
            } catch {
                SettingsUI.show(calendarMessage, error: "Calendar access request failed: \(error.localizedDescription)")
            }
            refreshStatuses()
        }
    }

    // MARK: Permissions

    private func buildPermissions() -> NSView {
        // Rebuilt on engine changes: drop the previous engine's row.
        screenRow = nil
        systemAudioRow = nil
        var rows: [NSView] = []

        func add(_ name: String, why: String, button: String, action: Selector) -> PermissionRow {
            let status = NSTextField(labelWithString: "")
            let button = NSButton(title: button, target: self, action: action)
            button.widthAnchor.constraint(equalToConstant: 180).isActive = true
            rows.append(SettingsUI.row(name, status: status, note: why, control: button))
            return PermissionRow(status: status, button: button)
        }

        micRow = add("Microphone", why: "Records your side of the meeting.",
                     button: "Request Access…", action: #selector(microphoneButton))
        switch Permissions.systemAudioEngine {
        case .sck:
            screenRow = add("Screen Recording", why: "Records the other people in your meeting, and lets \(SettingsUI.appName) read speaker names from the meeting window if that is on. Without it, their voices are missing. It is the top list under Screen & System Audio Recording.",
                            button: "Request Access…", action: #selector(screenRecordingButton))
        case .taps:
            systemAudioRow = add("System Audio Recording", why: "Records the other people in your meeting. Without it, their voices are missing. It is the lower list under Screen & System Audio Recording.",
                                 button: "Open System Settings…", action: #selector(systemAudioButton))
        }
        calendarRow = add("Calendar", why: "Reads upcoming meetings so \(SettingsUI.appName) can offer to record them. Only used with macOS Calendar.",
                          button: "Grant Access…", action: #selector(grantCalendarAccess))
        fdaRow = add("Full Disk Access", why: "Only needed to import Voice Memos, which macOS keeps in a protected folder. macOS doesn't ask for this. Turn \(SettingsUI.appName) on in the list, then restart it.",
                     button: "Open System Settings…", action: #selector(fullDiskAccessButton))
        return groups([
            SettingsUI.group(nil, rows),
            SettingsUI.note("Statuses refresh every two seconds while this window is open.", width: Self.messageWidth),
        ])
    }

    /// Cheap reads only (TCC lookups, one directory listing), so a 2 s
    /// cadence costs nothing; the FDA probe runs only while its tab shows.
    private func refreshStatuses() {
        refreshCalendarStatus()
        guard tabView.selectedTabViewItem?.identifier as? String == Tab.permissions.rawValue else { return }

        func apply(_ row: PermissionRow?, _ status: PermissionStatus) {
            row?.status.stringValue = status.text
            row?.status.textColor = status.color
        }
        apply(micRow, Permissions.microphone())
        let micUndetermined = AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
        micRow?.button.title = micUndetermined ? "Request Access…" : "Open System Settings…"

        if let screenRow {
            apply(screenRow, Permissions.screenRecording())
            screenRow.button.title = screenRecordingRequested || CGPreflightScreenCaptureAccess()
                ? "Open System Settings…" : "Request Access…"
        }
        apply(systemAudioRow, Permissions.systemAudioRecording())

        apply(calendarRow, Permissions.calendar())
        calendarRow?.button.title = EventKitCalendar.authorizationStatus == .notDetermined ? "Grant Access…" : "Open System Settings…"

        apply(fdaRow, Permissions.fullDiskAccess())
    }

    @objc private func microphoneButton() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else {
            Permissions.open(.microphone)
            return
        }
        Task { @MainActor in
            _ = await Permissions.requestMicrophone()
            refreshStatuses()
        }
    }

    /// The first request adds the app to the Screen Recording list (macOS
    /// shows its own alert); after that the switch lives in System Settings.
    @objc private func screenRecordingButton() {
        if !screenRecordingRequested && !CGPreflightScreenCaptureAccess() {
            screenRecordingRequested = true
            _ = CGRequestScreenCaptureAccess()
        } else {
            Permissions.open(.screenRecording)
        }
        refreshStatuses()
    }

    @objc private func systemAudioButton() {
        Permissions.open(.screenRecording)
    }

    @objc private func fullDiskAccessButton() {
        Permissions.open(.fullDiskAccess)
    }
}
