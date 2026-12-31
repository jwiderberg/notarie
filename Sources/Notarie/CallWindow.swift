//
// Finding the call's window, taking a screenshot of it, and reading its
// text.
//
// The window: ScreenCaptureKit lists every window with its app and title.
// A call app's meeting window is recognised by bundle id and title (Zoom's
// "Zoom Meeting", a Teams meeting or call window, a browser window whose
// front tab is Google Meet or Teams on the web). Among several, the one
// whose app is playing audio wins, then the biggest. A browser window shows
// only its front tab: when Meet is in a background tab the title says so
// and the window isn't taken.
//
// The screenshot: SCScreenshotManager with a filter for that one window,
// so other windows on top of it don't matter (a minimised window can't be
// captured). Needs the Screen Recording grant, like the ScreenCaptureKit
// audio engine.
//
// The text: Apple Vision's accurate recognition with language correction,
// on an image scaled so it is at least 2× the window's points (Retina
// screens already are). Lines come back with boxes in image pixels, origin
// top left.
//

import AppKit
import CoreAudio
import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit
import Vision

enum CallWindowMatcher {
    static let zoom: Set<String> = ["us.zoom.xos"]
    static let teams: Set<String> = ["com.microsoft.teams2", "com.microsoft.teams"]
    static let webex: Set<String> = ["com.cisco.webexmeetingsapp", "Cisco-Systems.Spark"]
    static let browsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.microsoft.edgemac", "com.apple.Safari",
        "company.thebrowser.Browser", "com.brave.Browser", "org.mozilla.firefox", "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
    ]

    /// A browser, or an app a browser installed from a web page (Chrome's
    /// and Edge's installed web apps have the browser's id plus
    /// ".app.<id>", so Teams installed from Chrome is one of these).
    static func isBrowser(_ bundleID: String) -> Bool {
        browsers.contains(bundleID) || browsers.contains(where: { bundleID.hasPrefix($0 + ".app.") })
    }

    /// Whether a window is worth naming in the log when none matched: a
    /// call app's window, or a browser's while it plays sound (other tabs'
    /// titles stay out of the log).
    static func isWorthLogging(_ bundleID: String, playingAudio: Bool) -> Bool {
        zoom.contains(bundleID) || teams.contains(bundleID) || webex.contains(bundleID)
            || playingAudio && isBrowser(bundleID)
    }

    /// The title lowercased, without the unread count Teams puts in front
    /// ("(3) Chat | Anna | Microsoft Teams").
    static func normalizedTitle(_ title: String) -> String {
        var t = Substring(title.lowercased())
        if t.hasPrefix("("), let close = t.firstIndex(of: ")"), t[t.index(after: t.startIndex)..<close].allSatisfy(\.isNumber) {
            t = t[t.index(after: close)...].drop(while: { $0 == " " })
        }
        return String(t)
    }

    static func hasCallWords(_ t: String) -> Bool {
        t.contains("meeting") || t.contains("call") || t.contains("meet now") || t.contains("möte") || t.contains("samtal")
    }

    /// One of the Teams main window's views (chat, activity, calendar,
    /// files), by its normalized title.
    static func isTeamsMainView(_ t: String) -> Bool {
        t.hasPrefix("chat |") || t.hasPrefix("activity |") || t.hasPrefix("calendar")
            || t.hasPrefix("teams |") || t.hasPrefix("files |")
    }

    /// The call app a window belongs to, by bundle id and title, or nil
    /// when it isn't a meeting window. `titleOverride` (the harness) takes
    /// any window whose title contains it.
    /// `playingAudio`: the window's app is playing sound. A Teams window
    /// titled only with the meeting's name ("Weekly sync | Microsoft Teams")
    /// counts when Teams plays. Native Teams shows a call in a window of its
    /// own, so its main views never count; in a browser the call stays in
    /// its tab when you go to chat or the calendar during it, so there a
    /// main view counts while the browser plays (`preference` ranks it
    /// below a call title). A browser's title may also be shortened in the
    /// middle, which hides the rest of it.
    static func classify(bundleID: String, title: String, titleOverride: String? = nil,
                         playingAudio: Bool = false) -> String? {
        let t = normalizedTitle(title)
        if let titleOverride, !titleOverride.isEmpty {
            return t.contains(titleOverride.lowercased()) ? "Window" : nil
        }
        let callWords = hasCallWords(t)
        if zoom.contains(bundleID) {
            return t.contains("zoom meeting") || t.contains("zoom webinar") || t == "meeting" ? "Zoom" : nil
        }
        if teams.contains(bundleID) {
            return (callWords || playingAudio) && !isTeamsMainView(t) && !t.isEmpty ? "Teams" : nil
        }
        if webex.contains(bundleID) {
            return t.contains("meeting") || t.contains("webex") ? "Webex" : nil
        }
        if isBrowser(bundleID) {
            if t.hasPrefix("meet - ") || t.hasPrefix("meet – ") || t.hasPrefix("meet: ") || t.contains("google meet") {
                return "Meet"
            }
            if t.contains("microsoft teams") && (playingAudio || callWords && !isTeamsMainView(t)) {
                return "Teams (web)"
            }
            if t.contains("zoom meeting") || t.hasPrefix("zoom") && t.contains("meeting") { return "Zoom (web)" }
            return nil
        }
        return nil
    }

    /// The window to read. A window picked by hand is the only one read:
    /// when it has closed, nothing is, until the user picks again or goes
    /// back to Automatic. Falling back to the automatic match would read
    /// another meeting than the one chosen.
    static func read<Window>(picked: Window?, automatic: Window?, pickedByHand: Bool) -> Window? {
        pickedByHand ? picked : automatic
    }

    /// Whether a window picked by hand still shows what it showed when it
    /// was picked. A browser window is whatever tab is in front, and the
    /// title is the tab's; any other app's window stays the picked one
    /// whatever its title becomes. The unread count some pages put in
    /// front of the title doesn't count as a change.
    static func pickStillShows(bundleID: String, pickedTitle: String, currentTitle: String) -> Bool {
        !isBrowser(bundleID) || normalizedTitle(pickedTitle) == normalizedTitle(currentTitle)
    }

    /// Among matching windows of one app (which all share its playing
    /// flag): a call title first, a main view last.
    static func preference(title: String) -> Int {
        let t = normalizedTitle(title)
        return (hasCallWords(t) ? 1 : 0) - (isTeamsMainView(t) ? 1 : 0)
    }

    /// The processes playing audio now (Core Audio's process list). The
    /// bundle ids come from Core Audio too: a browser plays through a helper
    /// process that `NSRunningApplication` has no entry for.
    static func processesPlayingAudio() -> (pids: Set<pid_t>, bundleIDs: Set<String>) {
        guard let objects = try? CoreAudioHAL.getArray(AudioObjectID(kAudioObjectSystemObject),
                                                       kAudioHardwarePropertyProcessObjectList,
                                                       AudioObjectID.self, step: "list process objects") else { return ([], []) }
        var pids = Set<pid_t>(), bundleIDs = Set<String>()
        for object in objects {
            guard let running: UInt32 = try? CoreAudioHAL.get(object, kAudioProcessPropertyIsRunningOutput, step: "process output"),
                  running != 0 else { continue }
            if let pid: pid_t = try? CoreAudioHAL.get(object, kAudioProcessPropertyPID, step: "process pid") {
                pids.insert(pid)
            }
            if let id = try? CoreAudioHAL.getString(object, kAudioProcessPropertyBundleID, step: "process bundle id"), !id.isEmpty {
                bundleIDs.insert(id)
            }
        }
        return (pids, bundleIDs)
    }

    /// Whether the app with `bundleID` plays audio, given the playing
    /// processes' bundle ids: itself or a helper ("com.google.Chrome.helper").
    /// An installed web app ("com.google.Chrome.app.<id>") plays through its
    /// browser's helper.
    static func isPlaying(bundleID: String, playingBundleIDs: Set<String>) -> Bool {
        guard !bundleID.isEmpty else { return false }
        let owner = browsers.first(where: { bundleID.hasPrefix($0 + ".app.") }) ?? bundleID
        return playingBundleIDs.contains { $0 == bundleID || $0 == owner || $0.hasPrefix(owner + ".") }
    }
}

/// A window the call could be in, for the menu's Call Window list.
struct CallWindowCandidate: Sendable, Equatable {
    let id: CGWindowID
    let appName: String
    let bundleID: String
    let title: String
    /// The call app it was recognised as, or nil.
    let kind: String?
    let playing: Bool

    /// "Google Chrome — Probe Weekly Sync | Microsoft Teams", cut to
    /// `limit` characters.
    func label(limit: Int = 70) -> String {
        let text = title.isEmpty ? appName : "\(appName) — \(title)"
        return text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
    }
}

/// What a look for the call window found: the window to read (the one
/// picked in the menu when it still exists, else the best match), the best
/// match itself, every titled window for the menu (matches first), and the
/// call apps' and playing browsers' windows that weren't taken, described
/// for the log ("com.google.Chrome \"Title\" playing").
struct CallWindowSearch: @unchecked Sendable {
    let choice: CallWindowChoice?
    let automatic: CGWindowID?
    let candidates: [CallWindowCandidate]
    let rejected: [String]
    /// The bundle ids playing audio, for the log.
    let playing: [String]
}

struct CallWindowChoice: @unchecked Sendable {
    let window: SCWindow
    let app: String
    let title: String
    let bundleID: String
}

enum CallWindowLocator {
    /// The meeting window, or nil when no call app shows one.
    static func find(titleOverride: String? = nil) async throws -> CallWindowChoice? {
        try await search(titleOverride: titleOverride).choice
    }

    /// `find`, plus the windows it passed over. `selected`: a window picked
    /// by hand, read instead of the best match. When it is gone nothing is
    /// read (`CallWindowMatcher.read`).
    static func search(titleOverride: String? = nil, selected: CGWindowID? = nil) async throws -> CallWindowSearch {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        // Helper processes (a browser's audio service) play the audio, so a
        // window counts as playing when its app or one of the app's helpers
        // does.
        let playing = CallWindowMatcher.processesPlayingAudio()
        let ownBundle = Bundle.main.bundleIdentifier
        var best: (CallWindowChoice, Int)?
        var picked: CallWindowChoice?
        var rejected: [String] = []
        var candidates: [(CallWindowCandidate, Int)] = []
        for window in content.windows {
            guard let app = window.owningApplication, window.windowLayer == 0,
                  window.frame.width >= 320, window.frame.height >= 200 else { continue }
            let title = window.title ?? ""
            let isPlaying = playing.pids.contains(app.processID)
                || CallWindowMatcher.isPlaying(bundleID: app.bundleIdentifier, playingBundleIDs: playing.bundleIDs)
            let kind = CallWindowMatcher.classify(bundleID: app.bundleIdentifier, title: title,
                                                  titleOverride: titleOverride, playingAudio: isPlaying)
            var score = Int(window.frame.width * window.frame.height / 10_000)
            if window.isOnScreen { score += 1_000 }
            if isPlaying { score += 10_000 }
            score += 3_000 * CallWindowMatcher.preference(title: title)
            if !title.isEmpty, app.bundleIdentifier != ownBundle {
                candidates.append((CallWindowCandidate(id: window.windowID, appName: app.applicationName,
                                                       bundleID: app.bundleIdentifier, title: title,
                                                       kind: kind, playing: isPlaying),
                                   (kind == nil ? 0 : 100_000) + score))
            }
            if window.windowID == selected {
                picked = CallWindowChoice(window: window, app: kind ?? app.applicationName, title: title,
                                          bundleID: app.bundleIdentifier)
            }
            guard let kind else {
                if !title.isEmpty, CallWindowMatcher.isWorthLogging(app.bundleIdentifier, playingAudio: isPlaying) {
                    rejected.append("\(app.bundleIdentifier) \"\(title)\"\(isPlaying ? " playing" : "")\(window.isOnScreen ? "" : " offscreen")")
                }
                continue
            }
            let choice = CallWindowChoice(window: window, app: kind, title: title, bundleID: app.bundleIdentifier)
            if best == nil || score > best!.1 { best = (choice, score) }
        }
        let ordered = candidates.sorted {
            $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.label() < $1.0.label()
        }.map(\.0)
        return CallWindowSearch(choice: CallWindowMatcher.read(picked: picked, automatic: best?.0, pickedByHand: selected != nil),
                                automatic: best?.0.window.windowID,
                                candidates: ordered, rejected: rejected.sorted(),
                                playing: playing.bundleIDs.sorted())
    }

    /// A screenshot of the window at (at least) twice its size in points.
    static func capture(_ choice: CallWindowChoice) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: choice.window)
        let config = SCStreamConfiguration()
        let scale = max(2, CGFloat(filter.pointPixelScale))
        config.width = Int(choice.window.frame.width * scale)
        config.height = Int(choice.window.frame.height * scale)
        config.showsCursor = false
        config.capturesAudio = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

enum CallFrameReader {
    /// Vision text lines of `image`, boxes in its pixels, origin top left.
    static func recognize(_ image: CGImage, languages: [String] = ["en-US", "sv-SE"]) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let wanted = languages.filter { supported.contains($0) }
        if !wanted.isEmpty { request.recognitionLanguages = wanted }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        let w = Double(image.width), h = Double(image.height)
        return (request.results ?? []).compactMap { observation in
            guard let top = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox
            return OCRLine(text: top.string, x: box.minX * w, y: (1 - box.maxY) * h,
                           width: box.width * w, height: box.height * h, confidence: top.confidence)
        }
    }

    /// RGB access to `image`, drawn once into an 8-bit RGBA buffer.
    static func sampler(_ image: CGImage) -> PixelSampler {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        let buffer = drawn ? pixels : []
        return { x, y in
            guard !buffer.isEmpty, x >= 0, y >= 0, x < w, y < h else { return nil }
            let i = (y * w + x) * 4
            return (Double(buffer[i]) / 255, Double(buffer[i + 1]) / 255, Double(buffer[i + 2]) / 255)
        }
    }

    /// OCR plus analysis of one image.
    static func frame(from image: CGImage, app: String, host: Double, wall: Date) throws -> CallFrame {
        let lines = try recognize(image)
        return CallFrameAnalyzer.analyze(lines: lines, width: Double(image.width), height: Double(image.height),
                                         app: app, host: host, wall: wall, sample: sampler(image))
    }
}
