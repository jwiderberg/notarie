//
// The grouped look of Settings, the Recordings window and Voices: a bold
// heading over a rounded box of rows, each row a name with a line of
// explanation under it and its control on the right (as System Settings
// does it). Plus the small controls those windows share.
//

import AppKit

@MainActor
extension SettingsUI {
    /// Width of a group in the Settings window (700 wide, 20 margins).
    static let groupWidth: CGFloat = 660

    /// A switch that reads as its row's name to VoiceOver.
    static func toggle(_ name: String) -> NSSwitch {
        let toggle = NSSwitch()
        toggle.controlSize = .small
        toggle.setAccessibilityLabel(name)
        return toggle
    }

    static func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        return label
    }

    /// One row of a group. `status` sits between the name and the note
    /// (a permission's state); `below` spans the row under them (a message,
    /// a list). Views in `below` that are hidden take no room.
    static func row(_ title: String, status: NSTextField? = nil, note: String? = nil,
                    control: NSView? = nil, below: [NSView] = [], width: CGFloat = groupWidth) -> NSView {
        let name = NSTextField(labelWithString: title)
        name.lineBreakMode = .byTruncatingTail
        var labels: [NSView] = [name]
        if let status {
            status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            labels.append(status)
        }
        let inner = width - 28
        // The text gets what the control leaves, as a fixed width: a note
        // wraps to the width it was measured for, so the two must agree.
        // Controls whose content changes are given a width before this.
        let textWidth = control.map { max(inner - $0.fittingSize.width - 16, 160) } ?? inner
        if let note { labels.append(SettingsUI.note(note, width: textWidth)) }
        let text = vstack(labels, spacing: 2)
        text.widthAnchor.constraint(equalToConstant: textWidth).isActive = true
        for case let label as NSTextField in labels {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let line = NSStackView(views: [text] + (control.map { [$0] } ?? []))
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = 16
        line.distribution = .fill
        control?.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let column = NSStackView(views: [line] + below)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8
        column.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        line.widthAnchor.constraint(equalToConstant: inner).isActive = true
        column.widthAnchor.constraint(equalToConstant: width).isActive = true
        return column
    }

    /// A rounded box of rows with hairlines between them, under an
    /// optional heading.
    static func group(_ title: String? = nil, _ rows: [NSView], width: CGFloat = groupWidth) -> NSView {
        var stacked: [NSView] = []
        for (i, row) in rows.enumerated() {
            if i > 0 {
                let line = NSBox()
                line.boxType = .separator
                line.widthAnchor.constraint(equalToConstant: width - 28).isActive = true
                stacked.append(line)
            }
            stacked.append(row)
        }
        let column = NSStackView(views: stacked)
        column.orientation = .vertical
        column.alignment = .centerX
        column.spacing = 0
        let box = GroupBox()
        column.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: box.topAnchor),
            column.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            column.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            box.widthAnchor.constraint(equalToConstant: width),
        ])
        guard let title else { return box }
        let head = heading(title)
        let all = NSStackView(views: [head, box])
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 8
        return all
    }

    /// A small rounded button that offers a name; it takes a click to use.
    static func chip(_ title: String, _ run: @escaping () -> Void) -> NSButton {
        let button = ClosureButton.make(String(title.prefix(28)), run)
        button.controlSize = .small
        button.toolTip = "Use “\(title)”"
        return button
    }

    /// A round play button.
    static func playButton(_ label: String, _ run: @escaping () -> Void) -> NSButton {
        let button = ClosureButton.make("", run)
        button.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)
        button.imagePosition = .imageOnly
        button.bezelStyle = .circular
        button.setAccessibilityLabel(label)
        return button
    }
}

/// The rounded box behind a group's rows; its colours follow the
/// appearance.
private final class GroupBox: NSView {
    override var wantsUpdateLayer: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func updateLayer() {
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    }
}

/// A button that runs a closure.
@MainActor
final class ClosureButton: NSButton {
    private var run: () -> Void = {}

    static func make(_ title: String, _ run: @escaping () -> Void) -> ClosureButton {
        let button = ClosureButton(title: title, target: nil, action: nil)
        button.run = run
        button.target = button
        button.action = #selector(fire)
        return button
    }

    @objc private func fire() { run() }
}

/// A menu item that runs a closure.
@MainActor
final class ClosureMenuItem: NSMenuItem {
    private var run: () -> Void = {}

    convenience init(title: String, run: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.run = run
        target = self
    }

    @objc private func fire() { run() }
}

/// A view whose origin is its top left, for scrolling content.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
