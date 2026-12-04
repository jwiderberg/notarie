//
// The two windows for naming voices:
//   - Speakers (Recordings › a recording › Speakers…): the voices of one
//     recording, each with a clip and a name field;
//   - Voices (menu › Voices…, with RECOGNIZE_VOICES on or voices stored):
//     the "same person?" question on top, the people below.
// They only collect answers: AppDelegate changes the store and the
// transcripts. Clips play from the kept audio and never while a recording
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

    func play(slug: String, onMic: Bool, from start: Double, to end: Double) {
        stop()
        guard allowed(), end > start, let player = try? AVAudioPlayer(contentsOf: Self.url(slug: slug, onMic: onMic)) else {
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
        stopTimer?.invalidate()
        stopTimer = nil
        player?.stop()
        player = nil
    }
}

/// A button that runs a closure.
@MainActor
private final class ActionButton: NSButton {
    private var run: () -> Void = {}

    static func make(_ title: String, _ run: @escaping () -> Void) -> ActionButton {
        let button = ActionButton(title: title, target: nil, action: nil)
        button.run = run
        button.target = button
        button.action = #selector(fire)
        return button
    }

    @objc private func fire() { run() }
}

private func spokenTime(_ seconds: Double) -> String {
    seconds < 60 ? "\(Int(seconds)) s" : "\(Int((seconds / 60).rounded())) min"
}

@MainActor
private func secondary(_ text: String) -> NSTextField {
    let label = SettingsUI.note(text)
    label.maximumNumberOfLines = 2
    return label
}

// MARK: - Speakers of one recording

@MainActor
final class SpeakersWindowController: NSWindowController, NSWindowDelegate {
    let slot: OutboxSlot
    private let generation: UUID
    private let voices: [SlotResults.Voice]
    private var fields: [NSTextField] = []
    private let player: ClipPlayer
    private let onSave: ([String: String?], UUID) -> Bool
    private let onClose: () -> Void

    /// `onSave` gets only the voices whose name changed (nil: no name) and
    /// the transcription they belong to; true closes the window.
    init(slot: OutboxSlot, meta: RecordingMeta, results: SlotResults, suggestions: [String], events: [String] = [],
         canPlay: @escaping () -> Bool, onSave: @escaping ([String: String?], UUID) -> Bool, onClose: @escaping () -> Void) {
        self.slot = slot
        generation = results.generation
        voices = results.voices(meta)
        player = ClipPlayer(allowed: canPlay)
        self.onSave = onSave
        self.onClose = onClose
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 200),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Speakers: \(meta.title)"
        super.init(window: window)
        window.delegate = self
        build(suggestions: suggestions, events: events)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        player.stop()
        onClose()
    }

    func stopClip() { player.stop() }

    private func build(suggestions: [String], events: [String]) {
        let grid = NSGridView(numberOfColumns: 4, rows: 0)
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.rowAlignment = .firstBaseline
        for voice in voices {
            let label = NSTextField(labelWithString: voice.label)
            label.lineBreakMode = .byTruncatingTail
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 160).isActive = true
            let onMic = SpeakerKey.isMic(voice.key)
            let play = ActionButton.make("▶︎") { [weak self] in
                guard let self else { return }
                player.play(slug: slot.slug, onMic: onMic, from: Double(voice.clipStart), to: Double(voice.clipEnd))
            }
            play.isEnabled = ClipPlayer.hasAudio(slug: slot.slug, onMic: onMic)
            play.toolTip = play.isEnabled ? "Play a few seconds of this voice" : "The audio isn't kept any more"
            play.setAccessibilityLabel("Play \(voice.label)")
            let field = NSComboBox()
            field.addItems(withObjectValues: suggestions)
            field.numberOfVisibleItems = 12
            field.completes = true
            field.stringValue = voice.name ?? ""
            field.placeholderString = voice.knownName ?? "Name"
            field.widthAnchor.constraint(equalToConstant: 220).isActive = true
            field.setAccessibilityLabel("Name for \(voice.label)")
            fields.append(field)
            grid.addRow(with: [play, label, NSTextField(labelWithString: spokenTime(Double(voice.seconds))), field])
        }
        let save = ActionButton.make("Save") { [weak self] in self?.save() }
        save.keyEquivalent = "\r"
        save.isEnabled = !voices.isEmpty
        let cancel = ActionButton.make("Cancel") { [weak self] in self?.close() }
        cancel.keyEquivalent = "\u{1b}"
        let note = voices.isEmpty
            ? "Speaker names aren't available for this transcript. Transcribe it again using an on-device model, then reopen this window."
            : "Saving updates the speaker names in the transcript and saves the updated version to your transcript folder. Leave a name empty to keep the label on the left."
        var rows: [NSView] = [grid]
        // So a wrong match is easy to see.
        if !voices.isEmpty, !events.isEmpty {
            rows.append(SettingsUI.note("The lists include guests from your calendar: \(events.joined(separator: "; "))", width: 500))
        }
        rows += [SettingsUI.note(note, width: 500), SettingsUI.hstack([save, cancel])]
        let stack = SettingsUI.vstack(rows, spacing: 14)
        let page = SettingsUI.page(stack)
        window?.contentView = page
        window?.setContentSize(page.fittingSize)
    }

    private func save() {
        window?.makeFirstResponder(nil)
        var changes: [String: String?] = [:]
        for (voice, field) in zip(voices, fields) {
            let name = SpeakerName.clean(field.stringValue)
            if name != voice.name { changes.updateValue(name, forKey: voice.key) }
        }
        if changes.isEmpty || onSave(changes, generation) { close() }
    }
}

// MARK: - Voices across recordings

@MainActor
final class VoicesWindowController: NSWindowController, NSWindowDelegate {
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
    private var refreshing = false

    init(store: VoiceStore, canPlay: @escaping () -> Bool,
         apply: @escaping (@escaping @Sendable (inout VoiceData) -> Void) -> Bool, onClose: @escaping () -> Void) {
        self.store = store
        player = ClipPlayer(allowed: canPlay)
        self.apply = apply
        self.onClose = onClose
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Voices"
        window.contentMinSize = NSSize(width: 640, height: 400)
        super.init(window: window)
        window.delegate = self
        nameField.widthAnchor.constraint(equalToConstant: 240).isActive = true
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
            if let question = questions.first {
                views.append(questionView(question, data: data, left: questions.count))
            } else {
                nameFieldQuestion = nil
                let none = Config.recognizeVoices()
                    ? "Nothing to check right now. New recordings are compared when they are transcribed. An older one is compared when you transcribe it again."
                    : "Voice comparison is off (Settings › Transcription). The voices stored earlier are still listed here."
                views.append(SettingsUI.note(none, width: 580))
            }
            if undo != nil { views.append(ActionButton.make("Undo Last Answer") { [weak self] in self?.undoLast() }) }
            views.append(heading("People"))
            let people = data.people.sorted { ($0.name ?? "\u{10FFFF}").localizedStandardCompare($1.name ?? "\u{10FFFF}") == .orderedAscending }
            if people.isEmpty {
                views.append(SettingsUI.note("No one yet. Answer a question, or name someone in a recording's Speakers window.", width: 580))
            }
            views += people.map { personRow($0, data: data) }
        } catch {
            undo = nil
            views.append(SettingsUI.note(error.localizedDescription, width: 580))
        }
        if store.exists {
            views.append(ActionButton.make("Forget All Voices…") { [weak self] in self?.forgetAll() })
        }
        let stack = SettingsUI.vstack(views, spacing: 12)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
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

    private func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        return label
    }

    private func questionView(_ q: VoiceQuestion, data: VoiceData, left: Int) -> NSView {
        let pair = VoicePair(q.a.id, q.b.id)
        let sides = NSStackView(views: [side(q.a, data: data), side(q.b, data: data)])
        sides.spacing = 24
        sides.alignment = .top
        sides.distribution = .fillEqually
        var views: [NSView] = [heading("Is the same person speaking in both clips?" + (left > 1 ? "  (\(left) to check)" : "")), sides]
        let named = data.name(of: q.a) ?? data.name(of: q.b)
        if named == nil {
            if nameFieldQuestion != pair { nameField.stringValue = "" }
            nameField.placeholderString = "Optional"
            // A name from the calendar or the call window may be wrong, so
            // it takes a click to use it.
            let suggestions = Set([q.a.suggestedName, q.b.suggestedName].compactMap { $0 }).sorted()
            let offers = suggestions.map { name in
                ActionButton.make("Use \u{201C}\(name.prefix(24))\u{201D}") { [weak self] in self?.nameField.stringValue = name }
            }
            views.append(SettingsUI.hstack([NSTextField(labelWithString: "Name, if it is:"), nameField]))
            if !offers.isEmpty { views.append(SettingsUI.hstack(offers)) }
        }
        nameFieldQuestion = pair
        func button(_ title: String, _ answer: VoiceAnswer) -> NSButton {
            ActionButton.make(title) { [weak self] in
                guard let self else { return }
                let name = named == nil && answer == .same ? nameField.stringValue : nil
                change(undoable: true) { $0.answer(q, answer, name: name) }
            }
        }
        views.append(SettingsUI.hstack([button("Same", .same), button("Different", .different), button("Not Sure", .unsure)]))
        return SettingsUI.vstack(views, spacing: 10)
    }

    private func side(_ sample: VoiceSample, data: VoiceData) -> NSView {
        let title = NSTextField(labelWithString: data.name(of: sample) ?? "No name yet")
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        let others = sample.personID.map { data.samples(of: $0).count - 1 } ?? 0
        var about = "\(sample.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(spokenTime(sample.seconds))"
        if others > 0 { about += " · also appears in \(others) other recording\(others == 1 ? "" : "s")" }
        let recording = secondary(sample.title)
        for label in [title, recording] {
            label.lineBreakMode = .byTruncatingTail
            label.widthAnchor.constraint(equalToConstant: 270).isActive = true
        }
        return SettingsUI.vstack([title, recording, secondary(about), playButton(sample)], spacing: 4)
    }

    private func playButton(_ sample: VoiceSample) -> NSButton {
        let play = ActionButton.make("▶︎ Play") { [weak self] in
            self?.player.play(slug: sample.slug, onMic: sample.onMic, from: sample.clipStart, to: sample.clipEnd)
        }
        play.isEnabled = ClipPlayer.hasAudio(slug: sample.slug, onMic: sample.onMic)
        if !play.isEnabled { play.title = "Audio no longer kept" }
        return play
    }

    private func personRow(_ person: VoicePerson, data: VoiceData) -> NSView {
        let samples = data.samples(of: person.id).sorted { $0.startedAt > $1.startedAt }
        let id = person.id
        let field = NSTextField(string: person.name ?? "")
        field.placeholderString = samples.lazy.compactMap(\.suggestedName).first ?? "No name yet"
        field.widthAnchor.constraint(equalToConstant: 220).isActive = true
        field.setAccessibilityLabel("Person's name")
        let rename = ActionButton.make("Rename") { [weak self, weak field] in
            guard let name = SpeakerName.clean(field?.stringValue), name != person.name else { return }
            self?.change { $0.setName(name, of: id) }
        }
        let menu = NSPopUpButton(frame: .zero, pullsDown: true)
        menu.addItem(withTitle: samples.count == 1 ? "1 recording" : "\(samples.count) recordings")
        func add(_ title: String, _ run: @escaping () -> Void) {
            let item = ClosureMenuItem(title: title, run: run)
            menu.menu?.addItem(item)
        }
        for sample in samples {
            let date = sample.startedAt.formatted(date: .abbreviated, time: .omitted)
            if ClipPlayer.hasAudio(slug: sample.slug, onMic: sample.onMic) {
                add("Play: \(sample.title), \(date)") { [weak self] in
                    self?.player.play(slug: sample.slug, onMic: sample.onMic, from: sample.clipStart, to: sample.clipEnd)
                }
            }
            if samples.count > 1 {
                add("Not this person: \(sample.title), \(date)") { [weak self] in self?.change { $0.detach(sample.id) } }
            }
        }
        menu.menu?.addItem(.separator())
        let reviewAgain = ClosureMenuItem(title: "Review This Person Again") { [weak self] in
            self?.change { $0.askAgain(about: id) }
        }
        reviewAgain.toolTip = "Clears earlier ‘Different’ and ‘Not Sure’ answers for this person."
        menu.menu?.addItem(reviewAgain)
        let forget = ActionButton.make("Forget…") { [weak self] in
            guard let self, confirm("Forget \(person.name ?? "this voice")?", "Their voiceprints are deleted and can't be brought back. Names already in transcripts stay.", "Forget") else { return }
            change { $0.forget(id) }
        }
        return SettingsUI.hstack([field, rename, menu, forget])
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
        guard confirm("Forget all voices?", "Notarie will forget all saved voice matches and voiceprints. Speaker names already written in transcripts will not change. This can't be undone.\(Config.recognizeVoices() ? " Voice comparison stays on: turn it off in Settings › Transcription to keep new voices from being stored." : "")", "Forget All") else { return }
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

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class ClosureMenuItem: NSMenuItem {
    private var run: () -> Void = {}

    convenience init(title: String, run: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.run = run
        target = self
    }

    @objc private func fire() { run() }
}
