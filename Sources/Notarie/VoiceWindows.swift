//
// The Voices window (menu › Voices…, with RECOGNIZE_VOICES on or voices
// stored): the "same person?" question on top, the people below. The
// voices of one recording are named in the Recordings window. Both only
// collect answers: AppDelegate changes the store and the transcripts. Clips play from the kept audio and never while a recording
// runs (they would end up in it).
//

import AppKit
import AVFoundation

/// Plays a few seconds of a recording.
@MainActor
final class ClipPlayer {
    private let allowed: () -> Bool
    private var player: AVAudioPlayer?
    private var stopTimer: Timer?

    init(allowed: @escaping () -> Bool) { self.allowed = allowed }

    static func hasAudio(slug: String, onMic: Bool) -> Bool {
        FileManager.default.fileExists(atPath: url(slug: slug, onMic: onMic).path)
    }

    private static func url(slug: String, onMic: Bool) -> URL {
        let slot = Outbox.slot(forDir: Outbox.rootURL.appendingPathComponent(slug, isDirectory: true))
        return onMic ? slot.micAudioReadURL : slot.systemAudioReadURL
    }

    /// The clips already chosen, by file and places: listening for the
    /// speech reads up to a few minutes of audio.
    private var chosen: [String: VoiceClip.Place] = [:]
    private var request = 0

    /// Plays the part of `places` with the most speech in it (`from`…`to`
    /// when there is none to be found, or no places are given: then the
    /// speech is looked for in `from`…`to` itself).
    func play(slug: String, onMic: Bool, from fallbackStart: Double, to fallbackEnd: Double, places: [VoiceClip.Place] = []) {
        stop()
        let url = Self.url(slug: slug, onMic: onMic)
        let fallback = VoiceClip.Place(start: fallbackStart, end: fallbackEnd)
        let places = places.isEmpty ? [fallback] : places
        let key = url.path + places.map { " \($0.start)-\($0.end)" }.joined()
        request += 1
        let mine = request
        if let known = chosen[key] {
            start(url: url, from: known.start, to: known.end)
            return
        }
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { VoiceClip.choose(url: url, places: places) }.value
            // Another clip was asked for, or Stop, while this one was looked for.
            guard let self, self.request == mine else { return }
            let clip = found ?? fallback
            self.chosen[key] = clip
            self.start(url: url, from: clip.start, to: clip.end)
        }
    }

    private func start(url: URL, from start: Double, to end: Double) {
        guard allowed(), end > start, let player = try? AVAudioPlayer(contentsOf: url) else {
            NSSound.beep()
            return
        }
        player.currentTime = start
        player.play()
        self.player = player
        // Common modes: an open menu or a window drag must not delay it.
        let timer = Timer(timeInterval: end - start, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        RunLoop.main.add(timer, forMode: .common)
        stopTimer = timer
    }

    func stop() {
        request += 1
        stopTimer?.invalidate()
        stopTimer = nil
        player?.stop()
        player = nil
    }
}

func spokenTime(_ seconds: Double) -> String {
    seconds < 60 ? "\(Int(seconds)) s" : "\(Int((seconds / 60).rounded())) min"
}

// MARK: - Voices across recordings

@MainActor
final class VoicesWindowController: NSWindowController, NSWindowDelegate {
    private static let width: CGFloat = 680

    private let store: VoiceStore
    private let player: ClipPlayer
    /// Changes the store and the transcripts that show a changed name;
    /// false when the store couldn't be changed.
    private let apply: (@escaping @Sendable (inout VoiceData) -> Void) -> Bool
    private let onClose: () -> Void
    /// The state before the last answer, and the one it left: Undo works
    /// only while nothing else has changed the store.
    private var undo: (before: VoiceData, after: VoiceData)?
    private let nameField = NSTextField()
    private var nameFieldQuestion: VoicePair?
    /// Questions put off with Skip; they come back when the rest are done.
    private var skipped: [VoicePair] = []
    private var refreshing = false

    init(store: VoiceStore, canPlay: @escaping () -> Bool,
         apply: @escaping (@escaping @Sendable (inout VoiceData) -> Void) -> Bool, onClose: @escaping () -> Void) {
        self.store = store
        player = ClipPlayer(allowed: canPlay)
        self.apply = apply
        self.onClose = onClose
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width + 40, height: 580),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Voices"
        window.contentMinSize = NSSize(width: Self.width + 40, height: 400)
        window.contentMaxSize = NSSize(width: Self.width + 40, height: 2000)
        super.init(window: window)
        window.delegate = self
        nameField.widthAnchor.constraint(equalToConstant: 220).isActive = true
        nameField.setAccessibilityLabel("Name, if both are the same person")
        refresh()
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        player.stop()
        onClose()
    }

    func stopClip() { player.stop() }

    func refresh() {
        // Replacing the fields ends their editing, which fires their action.
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        player.stop()
        var views: [NSView] = []
        do {
            let data = try store.read()
            let questions = try store.questions()
            if let undo, undo.after != data { self.undo = nil }
            let pairs = questions.map { VoicePair($0.a.id, $0.b.id) }
            skipped.removeAll { !pairs.contains($0) }
            // Every one skipped: start over.
            if !questions.isEmpty, skipped.count == questions.count { skipped = [] }
            if let index = pairs.firstIndex(where: { !skipped.contains($0) }) {
                views.append(questionView(questions[index], data: data, number: index + 1, of: questions.count))
            } else {
                nameFieldQuestion = nil
                let none = Config.recognizeVoices()
                    ? "Nothing to check right now. New recordings are compared when they are transcribed. An older one is compared when you transcribe it again."
                    : "Voice comparison is off (Settings › Speakers). The voices stored earlier are still listed here."
                views.append(SettingsUI.note(none, width: Self.width))
            }
            if undo != nil { views.append(ClosureButton.make("Undo Last Answer") { [weak self] in self?.undoLast() }) }
            let line = NSBox()
            line.boxType = .separator
            line.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
            views.append(line)
            views.append(SettingsUI.hstack([SettingsUI.heading("People"),
                                            SettingsUI.note("Voiceprints are encrypted and stay on this Mac.", width: 400)], spacing: 10))
            let people = data.people.sorted { ($0.name ?? "\u{10FFFF}").localizedStandardCompare($1.name ?? "\u{10FFFF}") == .orderedAscending }
            if people.isEmpty {
                views.append(SettingsUI.note("No one yet. Answer a question, or name someone in the Recordings window.", width: Self.width))
            } else {
                views.append(SettingsUI.group(nil, [peopleHeader()] + people.map { personRow($0, data: data) }, width: Self.width))
            }
        } catch {
            undo = nil
            views.append(SettingsUI.note(error.localizedDescription, width: Self.width))
        }
        if store.exists {
            let forget = ClosureButton.make("Forget All Voices…") { [weak self] in self?.forgetAll() }
            forget.hasDestructiveAction = true
            views.append(forget)
        }
        let stack = SettingsUI.vstack(views, spacing: 14)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let page = FlippedView()
        page.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(stack)
        scroll.documentView = page
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: page.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: page.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -18),
            page.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            page.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
        ])
        window?.contentView = scroll
    }

    /// A line as wide as the window's content, its last views pushed right.
    private func line(_ left: [NSView], right: [NSView]) -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = SettingsUI.hstack(left + [spacer] + right)
        stack.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        return stack
    }

    private func questionView(_ q: VoiceQuestion, data: VoiceData, number: Int, of count: Int) -> NSView {
        let pair = VoicePair(q.a.id, q.b.id)
        let title = SettingsUI.heading("Is this the same person?")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        var head: [NSView] = [title]
        var skip: [NSView] = []
        if count > 1 {
            head.append(SettingsUI.note("\(number) of \(count)"))
            let button = ClosureButton.make("Skip") { [weak self] in
                self?.skipped.append(pair)
                self?.refresh()
            }
            button.toolTip = "Leaves this one for later"
            skip = [button]
        }
        let cards = NSStackView(views: [card(q.a, data: data), card(q.b, data: data)])
        cards.spacing = 12
        cards.alignment = .top
        var views: [NSView] = [line(head, right: skip), cards]
        let named = data.name(of: q.a) ?? data.name(of: q.b)
        if named == nil {
            if nameFieldQuestion != pair { nameField.stringValue = "" }
            nameField.placeholderString = "Optional"
            // A name from the calendar or the call window may be wrong, so
            // it takes a click to use it.
            let suggestions = Set([q.a.suggestedName, q.b.suggestedName].compactMap { $0 }).sorted()
            let offers = suggestions.map { name in SettingsUI.chip(name) { [weak self] in self?.nameField.stringValue = name } }
            views.append(SettingsUI.hstack([NSTextField(labelWithString: "Name, if it is:"), nameField] + offers))
        }
        nameFieldQuestion = pair
        func button(_ title: String, _ answer: VoiceAnswer) -> NSButton {
            ClosureButton.make(title) { [weak self] in
                guard let self else { return }
                let name = named == nil && answer == .same ? nameField.stringValue : nil
                change(undoable: true) { $0.answer(q, answer, name: name) }
            }
        }
        let same = button("Same Person", .same)
        same.keyEquivalent = "\r"
        views.append(line([], right: [button("Not Sure", .unsure), button("Different People", .different), same]))
        return SettingsUI.vstack(views, spacing: 12)
    }

    /// One side of the question: a clip to play and where it is from.
    private func card(_ sample: VoiceSample, data: VoiceData) -> NSView {
        let width = (Self.width - 12) / 2
        let title = NSTextField(labelWithString: data.name(of: sample) ?? "No name yet")
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        let recording = NSTextField(labelWithString: sample.title)
        recording.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let others = sample.personID.map { data.samples(of: $0).count - 1 } ?? 0
        var about = "\(RecordingsList.when(sample.startedAt, now: Date())) · speaks \(spokenTime(sample.seconds))"
        if others > 0 { about += " · in \(others) other recording\(others == 1 ? "" : "s")" }
        let detail = SettingsUI.note(about, width: width - 80)
        for label in [title, recording] {
            label.lineBreakMode = .byTruncatingTail
            label.widthAnchor.constraint(lessThanOrEqualToConstant: width - 80).isActive = true
        }
        let play = SettingsUI.playButton("Play the voice in \(sample.title)") { [weak self] in
            self?.player.play(slug: sample.slug, onMic: sample.onMic, from: sample.clipStart, to: sample.clipEnd)
        }
        play.isEnabled = ClipPlayer.hasAudio(slug: sample.slug, onMic: sample.onMic)
        play.toolTip = play.isEnabled ? "Play a few seconds of this voice" : "The audio isn't kept any more"
        let text = SettingsUI.vstack([title, recording, detail], spacing: 2)
        let row = NSView()
        for view in [play, text] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(view)
        }
        NSLayoutConstraint.activate([
            play.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 14),
            play.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            text.leadingAnchor.constraint(equalTo: play.trailingAnchor, constant: 12),
            text.topAnchor.constraint(equalTo: row.topAnchor, constant: 12),
            text.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -12),
            row.widthAnchor.constraint(equalToConstant: width),
        ])
        return SettingsUI.group(nil, [row], width: width)
    }

    private static let columns: [CGFloat] = [120, 170, 36]

    private func peopleRow(_ name: NSView, _ count: NSView, _ last: NSView, _ menu: NSView) -> NSView {
        let cells = [count, last, menu]
        for (cell, width) in zip(cells, Self.columns) { cell.widthAnchor.constraint(equalToConstant: width).isActive = true }
        name.setContentHuggingPriority(.init(1), for: .horizontal)
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [name] + cells)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 5, left: 14, bottom: 5, right: 8)
        row.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        return row
    }

    private func peopleHeader() -> NSView {
        func head(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
            label.textColor = .secondaryLabelColor
            return label
        }
        return peopleRow(head("Name"), head("Recordings"), head("Last heard"), NSView())
    }

    private func personRow(_ person: VoicePerson, data: VoiceData) -> NSView {
        let samples = data.samples(of: person.id).sorted { $0.startedAt > $1.startedAt }
        let id = person.id
        let suggested = samples.lazy.compactMap(\.suggestedName).first
        let name = NSTextField(labelWithString: person.name ?? "No name yet")
        name.lineBreakMode = .byTruncatingTail
        if person.name == nil { name.textColor = .secondaryLabelColor }
        let count = NSTextField(labelWithString: samples.count == 1 ? "1 recording" : "\(samples.count) recordings")
        let last = NSTextField(labelWithString: samples.first.map { RecordingsList.when($0.startedAt, now: Date()) } ?? "")
        for label in [count, last] { label.textColor = .secondaryLabelColor }

        let menu = NSPopUpButton(frame: .zero, pullsDown: true)
        menu.isBordered = false
        (menu.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        menu.addItem(withTitle: "")
        menu.item(at: 0)?.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
        menu.setAccessibilityLabel("Actions for \(person.name ?? "this voice")")
        func add(_ title: String, _ run: @escaping () -> Void) {
            menu.menu?.addItem(ClosureMenuItem(title: title, run: run))
        }
        add(person.name == nil ? "Name…" : "Rename…") { [weak self] in
            guard let self, let typed = askName(person.name ?? suggested ?? ""),
                  let name = SpeakerName.clean(typed), name != person.name else { return }
            change { $0.setName(name, of: id) }
        }
        menu.menu?.addItem(.separator())
        for sample in samples {
            let date = sample.startedAt.formatted(date: .abbreviated, time: .omitted)
            if ClipPlayer.hasAudio(slug: sample.slug, onMic: sample.onMic) {
                add("Play: \(sample.title), \(date)") { [weak self] in
                    self?.player.play(slug: sample.slug, onMic: sample.onMic, from: sample.clipStart, to: sample.clipEnd)
                }
            }
            if samples.count > 1 {
                add("Not This Person: \(sample.title), \(date)") { [weak self] in self?.change { $0.detach(sample.id) } }
            }
        }
        menu.menu?.addItem(.separator())
        let reviewAgain = ClosureMenuItem(title: "Review This Person Again") { [weak self] in
            self?.change { $0.askAgain(about: id) }
        }
        reviewAgain.toolTip = "Clears earlier ‘Different’ and ‘Not Sure’ answers for this person."
        menu.menu?.addItem(reviewAgain)
        add("Forget…") { [weak self] in
            guard let self, confirm("Forget \(person.name ?? "this voice")?", "Their voiceprints are deleted and can't be brought back. Names already in transcripts stay.", "Forget") else { return }
            change { $0.forget(id) }
        }
        return peopleRow(name, count, last, menu)
    }

    /// nil when cancelled.
    private func askName(_ current: String) -> String? {
        let alert = NSAlert()
        alert.messageText = "Who is this?"
        alert.informativeText = "The name is used in the transcripts this voice is in."
        let field = NSTextField(string: current)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        field.placeholderString = "Name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    /// Runs after the current event: the button that asked for it is
    /// replaced by the refresh.
    private func change(undoable: Bool = false, _ body: @escaping @Sendable (inout VoiceData) -> Void) {
        Task { @MainActor in
            let before = try? store.read()
            undo = nil
            if apply(body), undoable, let before, let after = try? store.read() { undo = (before, after) }
            refresh()
        }
    }

    private func undoLast() {
        guard let undo else { return }
        change { if $0 == undo.after { $0 = undo.before } }
    }

    private func forgetAll() {
        guard confirm("Forget all voices?", "Notarie will forget all saved voice matches and voiceprints. Speaker names already written in transcripts will not change. This can't be undone.\(Config.recognizeVoices() ? " Voice comparison stays on: turn it off in Settings › Speakers to keep new voices from being stored." : "")", "Forget All") else { return }
        Task { @MainActor in
            undo = nil
            do { try store.forgetAll() } catch { NSAlert(error: error).runModal() }
            refresh()
        }
    }

    private func confirm(_ title: String, _ text: String, _ action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = .warning
        alert.addButton(withTitle: action).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }
}
