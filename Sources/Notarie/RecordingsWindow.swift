//
// The Recordings window (menu › a recent recording, or Show All
// Recordings…): every recording on the left, by day, with a search; the
// chosen one on the right with what can be done with it (open the
// transcript, transcribe it again, show it in Finder, save it again) and
// its speakers, each with a clip to play and a name to give. It replaces
// the menu's submenus per recording and the separate Speakers window.
//
// The window only shows and collects: AppDelegate reads the outbox and
// does the work, through RecordingsActions, so the --voice-windows
// harness can show it on invented data.
//

import AppKit

/// The voices of one recording, to name.
struct RecordingSpeakers {
    /// The transcription they belong to (see SlotResults.generation).
    var generation: UUID
    var voices: [SlotResults.Voice]
    /// Names to pick from.
    var suggestions: [String]
    /// The calendar events the suggestions' guests came from.
    var events: [String] = []
}

/// What the Recordings window needs from the app.
@MainActor
struct RecordingsActions {
    var list: () -> [RecordingItem]
    /// Throws with the reason when the speakers can't be named.
    var speakers: (_ slug: String) throws -> RecordingSpeakers
    /// The models to offer for a recording, and the one used last.
    var models: (_ slug: String) -> (offered: [TranscriptionModel], last: TranscriptionModel?)
    var openTranscript: (_ slug: String) -> Void
    /// nil: the folder with all recordings.
    var showInFinder: (_ slug: String?) -> Void
    var transcribeAgain: (_ slug: String, TranscriptionModel, LanguageChoice) -> Void
    var saveAgain: (_ slug: String) -> Void
    /// Only the voices whose name changed (nil: no name), and the
    /// transcription they belong to; false when nothing was saved.
    var saveNames: (_ slug: String, [String: String?], UUID) -> Bool
    var canPlay: () -> Bool
}

/// A name field that says when it gets the focus, so a suggestion goes
/// into the field the user was in.
@MainActor
private final class NameField: NSComboBox {
    var onFocus: () -> Void = {}

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus() }
        return became
    }
}

@MainActor
final class RecordingsWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate,
    NSSearchFieldDelegate, NSComboBoxDelegate {
    private enum Row {
        case header(String)
        case item(RecordingItem)
    }

    private static let listWidth: CGFloat = 300
    private static let detailWidth: CGFloat = 560
    private static let width = listWidth + 1 + 20 + detailWidth + 20

    private let actions: RecordingsActions
    private let player: ClipPlayer
    private let onClose: () -> Void
    private var rows: [Row] = []
    private let table = NSTableView()
    private let search = NSSearchField()
    private let detail = NSView()
    private var reloading = false

    /// What the right side shows, and the speakers it was built with.
    private var shown: RecordingItem?
    private var speakers: RecordingSpeakers?
    private var fields: [NameField] = []
    private weak var focusedField: NameField?
    private var saveButton: NSButton?
    private var revertButton: NSButton?

    init(actions: RecordingsActions, onClose: @escaping () -> Void) {
        self.actions = actions
        player = ClipPlayer(allowed: actions.canPlay)
        self.onClose = onClose
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Recordings"
        window.contentMinSize = NSSize(width: Self.width, height: 420)
        window.contentMaxSize = NSSize(width: Self.width, height: 3000)
        super.init(window: window)
        window.delegate = self
        build()
        reload()
        window.initialFirstResponder = table
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmLeaving() }

    func windowWillClose(_ notification: Notification) {
        player.stop()
        onClose()
    }

    func stopClip() { player.stop() }

    // MARK: The list

    private func build() {
        guard let content = window?.contentView else { return }
        search.placeholderString = "Search"
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.target = self
        search.action = #selector(searchChanged)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("recording"))
        column.width = Self.listWidth - 20
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = true
        table.allowsMultipleSelection = false
        table.backgroundColor = .clear
        table.setAccessibilityLabel("Recordings")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false

        let divider = NSBox()
        divider.boxType = .separator
        for view in [search, scroll, divider, detail] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            search.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            search.widthAnchor.constraint(equalToConstant: Self.listWidth - 24),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.widthAnchor.constraint(equalToConstant: Self.listWidth),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: scroll.trailingAnchor),
            divider.topAnchor.constraint(equalTo: content.topAnchor),
            divider.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            detail.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            detail.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            detail.topAnchor.constraint(equalTo: content.topAnchor),
            detail.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    /// Reads the recordings again. The chosen one stays chosen; its side
    /// is rebuilt only when something about it changed, and never under
    /// names being typed.
    func reload() {
        let chosen = shown?.slug
        let items = RecordingsList.filter(actions.list(), query: search.stringValue)
        rows = RecordingsList.grouped(items, now: Date()).flatMap { group in
            [Row.header(group.section.title)] + group.items.map(Row.item)
        }
        reloading = true
        table.reloadData()
        var index = chosen.flatMap(rowIndex(of:))
        // Nothing chosen yet: the newest one, so the window opens on something.
        if index == nil, chosen == nil { index = rows.firstIndex { if case .item = $0 { return true } else { return false } } }
        if let index {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        reloading = false
        showSelection()
    }

    /// Opens the window on one recording.
    func select(slug: String) {
        // The one already shown: nothing is left, so nothing to ask. It
        // comes back into the list if a search hid it, and is read again.
        if shown?.slug == slug {
            if rowIndex(of: slug) == nil { search.stringValue = "" }
            reload()
            if let index = rowIndex(of: slug) { table.scrollRowToVisible(index) }
            return
        }
        guard confirmLeaving() else { return }
        if rowIndex(of: slug) == nil, !search.stringValue.isEmpty {
            search.stringValue = ""
        }
        shown = nil
        reload()
        guard let index = rowIndex(of: slug) else { return }
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
        showSelection()
    }

    private func rowIndex(of slug: String) -> Int? {
        rows.firstIndex { if case .item(let item) = $0 { return item.slug == slug } else { return false } }
    }

    private func item(at row: Int) -> RecordingItem? {
        guard rows.indices.contains(row), case .item(let item) = rows[row] else { return nil }
        return item
    }

    @objc private func searchChanged() { reload() }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { item(at: row) == nil }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { item(at: row) != nil }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { item(at: row) == nil ? 24 : 44 }

    func selectionShouldChange(in tableView: NSTableView) -> Bool { confirmLeaving() }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !reloading else { return }
        showSelection()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        switch rows[row] {
        case .header(let title):
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
            label.textColor = .secondaryLabelColor
            return label
        case .item(let item):
            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: item.state.symbol, accessibilityDescription: item.status)
            icon.contentTintColor = Self.tint(item.state)
            icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
            let title = NSTextField(labelWithString: item.title)
            title.lineBreakMode = .byTruncatingTail
            let subtitle = NSTextField(labelWithString: RecordingsList.subtitle(item, now: Date()))
            subtitle.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            subtitle.textColor = .secondaryLabelColor
            subtitle.lineBreakMode = .byTruncatingTail
            let text = SettingsUI.vstack([title, subtitle], spacing: 1)
            for label in [title, subtitle] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
            let stack = NSStackView(views: [icon, text])
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = 8
            let cell = NSTableCellView()
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
                stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }
    }

    static func tint(_ state: RecordingItem.State) -> NSColor {
        switch state {
        case .saved: return .systemGreen
        case .failed: return .systemOrange
        default: return .secondaryLabelColor
        }
    }

    // MARK: The chosen recording

    private var dirty: Bool {
        guard let speakers else { return false }
        return zip(speakers.voices, fields).contains { SpeakerName.clean($1.stringValue) != $0.name }
    }

    private func showSelection() {
        let item = item(at: table.selectedRow)
        // The same recording, nothing new about it: leave the side as it
        // is. Names being typed are never rebuilt from under the user.
        if let item, let shown, item.slug == shown.slug, item == shown || dirty { return }
        // A search that leaves the chosen recording out mustn't take typed
        // names with it: its side stays until they are saved or given up.
        if item == nil, dirty { return }
        player.stop()
        shown = item
        speakers = nil
        fields = []
        focusedField = nil
        saveButton = nil
        revertButton = nil
        let content = item.map(detailView) ?? emptyView()
        let page = SettingsUI.page(content)
        page.translatesAutoresizingMaskIntoConstraints = false
        detail.subviews.forEach { $0.removeFromSuperview() }
        detail.addSubview(page)
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: detail.topAnchor),
            page.bottomAnchor.constraint(equalTo: detail.bottomAnchor),
            page.leadingAnchor.constraint(equalTo: detail.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
        ])
        updateButtons()
    }

    private func emptyView() -> NSView {
        let none = rows.isEmpty
        let text = !none ? "Choose a recording on the left."
            : search.stringValue.isEmpty ? "No recordings yet. Start one from the menu bar." : "No recording has that in its title."
        let finder = ClosureButton.make("Show Recordings in Finder") { [weak self] in self?.actions.showInFinder(nil) }
        return SettingsUI.vstack([SettingsUI.note(text, width: Self.detailWidth), finder], spacing: 12)
    }

    private func detailView(_ item: RecordingItem) -> NSView {
        let title = NSTextField(labelWithString: item.title)
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.widthAnchor.constraint(lessThanOrEqualToConstant: Self.detailWidth).isActive = true
        var about = [RecordingsList.when(item.startedAt, now: Date())]
        if let seconds = item.seconds, seconds >= 1 { about.append(RecordingsList.length(seconds)) }
        switch item.state {
        case .transcribing: about.append("transcribing…")
        case .queued: about.append("waiting to be transcribed")
        default: about.append(item.status)
        }
        if let model = item.model { about.append(model) }

        let slug = item.slug
        let open = ClosureButton.make("Open Transcript") { [weak self] in self?.actions.openTranscript(slug) }
        open.isEnabled = item.hasTranscript
        let again = ClosureButton.make("Transcribe Again…") { [weak self] in self?.askTranscribeAgain(item) }
        let busy = item.state == .transcribing || item.state == .queued
        again.isEnabled = item.hasAudio && !busy
        again.toolTip = !item.hasAudio ? "The audio isn't kept any more" : busy ? "It is being transcribed" : nil
        let finder = ClosureButton.make("Show in Finder") { [weak self] in self?.actions.showInFinder(slug) }
        var buttons: [NSView] = [open, again, finder]
        if item.canSaveAgain {
            buttons.append(ClosureButton.make("Save Again") { [weak self] in self?.actions.saveAgain(slug) })
        }

        var views: [NSView] = [
            SettingsUI.vstack([title, SettingsUI.note(about.joined(separator: " · "), width: Self.detailWidth)], spacing: 3),
            SettingsUI.hstack(buttons),
        ]
        if !item.hasAudio {
            views.append(SettingsUI.note("The audio isn't kept any more, so this one can't be transcribed again.", width: Self.detailWidth))
        }
        let line = NSBox()
        line.boxType = .separator
        line.widthAnchor.constraint(equalToConstant: Self.detailWidth).isActive = true
        views.append(line)
        views.append(SettingsUI.heading("Speakers"))
        views += speakerViews(item)
        return SettingsUI.vstack(views, spacing: 14)
    }

    private func speakerViews(_ item: RecordingItem) -> [NSView] {
        func note(_ text: String) -> [NSView] { [SettingsUI.note(text, width: Self.detailWidth)] }
        guard item.hasTranscript else { return note("The speakers are listed here once it is transcribed.") }
        guard item.canName else {
            return note("This transcript is from before speakers could be named. Transcribe it again to name them.")
        }
        let found: RecordingSpeakers
        do { found = try actions.speakers(item.slug) } catch {
            return note((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
        guard !found.voices.isEmpty else {
            return note("Speaker names aren't available for this transcript. Transcribe it again with a model on this Mac to name them.")
        }
        speakers = found
        var rows: [NSView] = []
        for voice in found.voices {
            let onMic = SpeakerKey.isMic(voice.key)
            let play = SettingsUI.playButton("Play \(voice.label)") { [weak self] in
                self?.player.play(slug: item.slug, onMic: onMic, from: Double(voice.clipStart), to: Double(voice.clipEnd),
                                  places: voice.places)
            }
            play.isEnabled = ClipPlayer.hasAudio(slug: item.slug, onMic: onMic)
            play.toolTip = play.isEnabled ? "Play a few seconds of this voice" : "The audio isn't kept any more"
            let label = NSTextField(labelWithString: voice.label)
            label.lineBreakMode = .byTruncatingTail
            label.setContentHuggingPriority(.init(1), for: .horizontal)
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let time = NSTextField(labelWithString: "speaks \(spokenTime(Double(voice.seconds)))")
            time.textColor = .secondaryLabelColor
            time.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            time.widthAnchor.constraint(equalToConstant: 96).isActive = true
            let field = NameField()
            field.addItems(withObjectValues: found.suggestions)
            field.numberOfVisibleItems = 12
            field.completes = true
            field.stringValue = voice.name ?? ""
            field.placeholderString = voice.knownName ?? "Name"
            field.widthAnchor.constraint(equalToConstant: 220).isActive = true
            field.setAccessibilityLabel("Name for \(voice.label)")
            field.delegate = self
            field.onFocus = { [weak self, weak field] in self?.focusedField = field }
            fields.append(field)
            let row = NSStackView(views: [play, label, time, field])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 10
            row.edgeInsets = NSEdgeInsets(top: 7, left: 12, bottom: 7, right: 12)
            row.widthAnchor.constraint(equalToConstant: Self.detailWidth).isActive = true
            rows.append(row)
        }
        var views: [NSView] = [SettingsUI.group(nil, rows, width: Self.detailWidth)]
        // A name from the calendar or the call window may be wrong, so it
        // takes a click to use it.
        let offered = found.suggestions.prefix(5)
        if !offered.isEmpty {
            let chips = offered.map { name in SettingsUI.chip(name) { [weak self] in self?.use(name) } }
            let label = NSTextField(labelWithString: "Suggestions:")
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            // Five long names are wider than the pane: they go on to a
            // second line instead of squeezing the label.
            views.append(SettingsUI.vstack(Self.lines([label] + chips, width: Self.detailWidth, spacing: 6)))
        }
        // So a wrong match is easy to see.
        if !found.events.isEmpty {
            views += note("The suggestions include guests from your calendar: \(found.events.joined(separator: "; "))")
        }
        views += note("Saving puts the names in the transcript and saves it to your transcripts folder again. Leave a name empty to keep the label on the left.")
        let revert = ClosureButton.make("Revert") { [weak self] in self?.revert() }
        let save = ClosureButton.make("Save Names") { [weak self] in _ = self?.save() }
        save.keyEquivalent = "\r"
        revertButton = revert
        saveButton = save
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = SettingsUI.hstack([spacer, revert, save])
        buttons.widthAnchor.constraint(equalToConstant: Self.detailWidth).isActive = true
        views.append(buttons)
        return views
    }

    /// The views in as many left-aligned lines as it takes to keep each
    /// line within the width.
    private static func lines(_ views: [NSView], width: CGFloat, spacing: CGFloat) -> [NSView] {
        var lines: [[NSView]] = []
        var used: CGFloat = 0
        for view in views {
            let needed = view.fittingSize.width
            if let last = lines.last, !last.isEmpty, used + spacing + needed <= width {
                lines[lines.count - 1].append(view)
                used += spacing + needed
            } else {
                lines.append([view])
                used = needed
            }
        }
        return lines.map { SettingsUI.hstack($0, spacing: spacing) }
    }

    /// A suggestion goes into the field the user was in, else the first
    /// one without a name.
    private func use(_ name: String) {
        guard let field = focusedField ?? fields.first(where: { $0.stringValue.isEmpty }) ?? fields.first else { return }
        field.stringValue = name
        updateButtons()
    }

    private func updateButtons() {
        saveButton?.isEnabled = dirty
        revertButton?.isEnabled = dirty
    }

    func controlTextDidChange(_ obj: Notification) { updateButtons() }

    /// The field takes the chosen item's text after this is sent.
    func comboBoxSelectionDidChange(_ notification: Notification) {
        Task { @MainActor in self.updateButtons() }
    }

    private func revert() {
        guard let speakers else { return }
        window?.makeFirstResponder(nil)
        for (voice, field) in zip(speakers.voices, fields) { field.stringValue = voice.name ?? "" }
        updateButtons()
        // Kept only for the typed names when a search left it out. After
        // the current event: this may run while the table is deciding a
        // selection (the "Don't Save" answer).
        if let slug = shown?.slug, rowIndex(of: slug) == nil {
            Task { @MainActor in
                if self.shown?.slug == slug, !self.dirty, self.rowIndex(of: slug) == nil { self.reload() }
            }
        }
    }

    /// false when the names weren't saved.
    private func save() -> Bool {
        guard let speakers, let slug = shown?.slug else { return true }
        window?.makeFirstResponder(nil)
        var changes: [String: String?] = [:]
        for (voice, field) in zip(speakers.voices, fields) {
            let name = SpeakerName.clean(field.stringValue)
            if name != voice.name { changes.updateValue(name, forKey: voice.key) }
        }
        guard !changes.isEmpty else { return true }
        guard actions.saveNames(slug, changes, speakers.generation) else { return false }
        // Rebuilt from what was written.
        shown = nil
        reload()
        return true
    }

    /// Before another recording is shown or the window closes with names
    /// typed and not saved; false keeps things as they are.
    private func confirmLeaving() -> Bool {
        guard dirty, let shown else { return true }
        let alert = NSAlert()
        alert.messageText = "Save the names you typed for “\(shown.title)”?"
        alert.informativeText = "They aren't in the transcript yet."
        alert.addButton(withTitle: "Save Names")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertSecondButtonReturn:
            revert()
            return true
        default: return false
        }
    }

    // MARK: Transcribe Again

    private func askTranscribeAgain(_ item: RecordingItem) {
        guard let window, confirmLeaving() else { return }
        let (offered, last) = actions.models(item.slug)
        guard !offered.isEmpty else { return }
        let models = NSPopUpButton()
        for model in offered {
            models.addItem(withTitle: model.displayName)
            models.lastItem?.representedObject = model.rawValue
        }
        let preferred = last.flatMap(offered.firstIndex(of:)) ?? offered.firstIndex(of: Config.defaultModel()) ?? 0
        models.selectItem(at: preferred)
        models.setAccessibilityLabel("Model")

        let languages = NSPopUpButton()
        let current = Config.sttLanguageRaw()
        var codes = Config.sttCandidateLanguages()
        if current != "auto", !codes.contains(current) { codes.append(current) }
        languages.addItem(withTitle: "Detect (\(codes.map { LanguageNames.name(for: $0) }.joined(separator: ", ")))")
        languages.lastItem?.representedObject = "auto"
        languages.menu?.addItem(.separator())
        for code in codes {
            languages.addItem(withTitle: LanguageNames.name(for: code))
            languages.lastItem?.representedObject = code
        }
        if let index = languages.itemArray.firstIndex(where: { ($0.representedObject as? String) == current }) {
            languages.selectItem(at: index)
        }
        languages.setAccessibilityLabel("Language")

        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.rowSpacing = 6
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.addRow(with: [NSTextField(labelWithString: "Model:"), models])
        if let last {
            grid.addRow(with: [NSGridCell.emptyContentView, SettingsUI.note("Last time: \(last.shortName).", width: 300)])
        }
        grid.addRow(with: [NSTextField(labelWithString: "Language:"), languages])
        grid.frame = NSRect(origin: .zero, size: grid.fittingSize)

        let alert = NSAlert()
        alert.messageText = "Transcribe “\(item.title)” again?"
        alert.informativeText = "The transcript is replaced when it is done. Names you gave the speakers are kept where the voices match."
        alert.accessoryView = grid
        alert.addButton(withTitle: "Transcribe")
        alert.addButton(withTitle: "Cancel")
        let slug = item.slug
        alert.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .alertFirstButtonReturn,
                      let raw = models.selectedItem?.representedObject as? String, let model = TranscriptionModel(rawValue: raw),
                      let code = languages.selectedItem?.representedObject as? String else { return }
                self?.actions.transcribeAgain(slug, model, LanguageChoice(setting: code))
            }
        }
    }
}
