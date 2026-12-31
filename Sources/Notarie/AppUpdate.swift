//
// Updating the app from its GitHub releases (Settings › General › Updates;
// CHECK_FOR_UPDATES, default off).
//
// The check: one GET of the repository's latest release, once a day while
// the setting is on, and whenever "Check Now" is pressed. It sends nothing
// but the request (GitHub sees the address it comes from and "Notarie" as
// the client name; no version, no identifier).
//
// The update, only ever after a click:
//   1. Download `Notarie-<version>.zip` from the release. The address is
//      built here from the version, never taken from the answer. GitHub
//      answers with a redirect to its file store; the app's HTTP session
//      refuses redirects, so the one hop is made by hand and only to a
//      githubusercontent.com host over https.
//   2. The file must have the SHA-256 the release lists for it.
//   3. Unpack it (`/usr/bin/ditto`, the one program Notarie ever runs) into
//      a temporary folder on the volume the app is on.
//   4. The unpacked app must be Notarie (bundle id), signed with a
//      Developer ID of the same team as the running app, notarized, at the
//      version the release names, and newer than the running one. This is
//      the check that matters: it holds whatever GitHub or the network
//      sent.
//   5. Swap it for the running app (one atomic replace) and open it. The
//      new copy waits for this one to quit and release the instance lock
//      (`relaunchKey`).
//
// Nothing outside the app bundle is touched: settings, recordings,
// voiceprints, keys and the macOS permissions (which follow the bundle id
// and the signing team) stay as they are.
//
// Never installs by itself, never while a recording or a transcription
// runs, and only for a copy that can be replaced: signed with a Developer
// ID (a source build has no team to compare with) and not run from a
// read-only or translocated place.
//

import CryptoKit
import Foundation
import os
import Security

private let updateLog = Logger(subsystem: "com.jwiderberg.notarie", category: "Update")

enum AppUpdate {
    static let repository = "jwiderberg/notarie"
    static let latestURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let checkInterval: TimeInterval = 24 * 60 * 60
    /// UserDefaults: when the last check was made (seconds since 1970).
    static let lastCheckKey = "state.update.lastCheck"
    /// UserDefaults: until when a starting copy may wait for the instance
    /// lock, set by the copy that just replaced itself.
    static let relaunchKey = "state.update.relaunchUntil"
    static let relaunchWait: TimeInterval = 20
    /// A release zip is about 6 MB; refuse anything absurd.
    static let maxZipBytes = 200 * 1024 * 1024

    struct Release: Sendable, Equatable {
        let version: String
        /// The SHA-256 the release lists for the zip, lower-case hex.
        let sha256: String?

        var zipName: String { "Notarie-\(version).zip" }
        var zipURL: URL {
            URL(string: "https://github.com/\(AppUpdate.repository)/releases/download/v\(version)/\(zipName)")!
        }
    }

    enum Failure: Error, Equatable, CustomStringConvertible {
        case notReplaceable(String)
        case network(String)
        case unexpectedAnswer(String)
        case wrongFile(String)
        case notTrusted(String)
        case install(String)

        var description: String {
            switch self {
            case .notReplaceable(let why), .network(let why), .unexpectedAnswer(let why),
                 .wrongFile(let why), .notTrusted(let why), .install(let why): return why
            }
        }
    }

    // MARK: Versions

    /// "0.6.6" → [0, 6, 6]; nil for anything that isn't two to four plain
    /// numbers, so a tag can never smuggle a path into the download address.
    static func parts(_ version: String) -> [Int]? {
        let pieces = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(pieces.count) else { return nil }
        var out: [Int] = []
        for piece in pieces {
            guard !piece.isEmpty, piece.count <= 6, piece.allSatisfy(\.isASCII), piece.allSatisfy(\.isNumber),
                  let number = Int(piece) else { return nil }
            out.append(number)
        }
        return out
    }

    static func isNewer(_ version: String, than current: String) -> Bool {
        guard let a = parts(version), let b = parts(current) else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: The latest release

    /// The release GitHub's answer names, when it is a published one with
    /// the app's zip in it.
    static func release(fromLatest data: Data) -> Release? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String, tag.hasPrefix("v"),
              object["draft"] as? Bool != true, object["prerelease"] as? Bool != true else { return nil }
        let version = String(tag.dropFirst())
        guard parts(version) != nil else { return nil }
        let candidate = Release(version: version, sha256: nil)
        guard let assets = object["assets"] as? [[String: Any]],
              let zip = assets.first(where: { $0["name"] as? String == candidate.zipName }) else { return nil }
        var sha: String?
        if let digest = zip["digest"] as? String, digest.hasPrefix("sha256:") {
            let hex = digest.dropFirst("sha256:".count).lowercased()
            if hex.count == 64, hex.allSatisfy(\.isHexDigit) { sha = hex }
        }
        return Release(version: version, sha256: sha)
    }

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        // GitHub's API refuses a request without a client name.
        request.setValue("Notarie", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func latest() async throws -> Release {
        var request = request(latestURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await HTTP.session.data(for: request) } catch {
            throw Failure.network("GitHub couldn't be reached.")
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw Failure.unexpectedAnswer(status == 403 || status == 429
                ? "GitHub is limiting requests from this network. Try again in an hour."
                : "GitHub answered with an error (\(status)).")
        }
        guard let release = release(fromLatest: data) else {
            throw Failure.unexpectedAnswer("The latest release has no download for this app.")
        }
        return release
    }

    // MARK: Download

    /// Where a release download may be redirected to: GitHub's file store,
    /// over https.
    static func redirectTarget(location: String?) -> URL? {
        guard let location, let url = URL(string: location), url.scheme == "https", let host = url.host?.lowercased(),
              host.hasSuffix(".githubusercontent.com"), url.user == nil, url.port == nil else { return nil }
        return url
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The release's zip, in `folder`.
    static func download(_ release: Release, into folder: URL) async throws -> URL {
        let first: URLResponse
        do { (_, first) = try await HTTP.session.data(for: request(release.zipURL)) } catch {
            throw Failure.network("The download couldn't be started.")
        }
        guard let http = first as? HTTPURLResponse, (301...308).contains(http.statusCode),
              let target = redirectTarget(location: http.value(forHTTPHeaderField: "Location")) else {
            throw Failure.unexpectedAnswer("GitHub didn't point to the download.")
        }
        let (temporary, response): (URL, URLResponse)
        do { (temporary, response) = try await HTTP.session.download(for: request(target)) } catch {
            throw Failure.network("The download was interrupted.")
        }
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure.unexpectedAnswer("The download failed (\((response as? HTTPURLResponse)?.statusCode ?? 0)).")
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: temporary.path))?[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size <= maxZipBytes else { throw Failure.wrongFile("The download has an unexpected size.") }
        if let expected = release.sha256 {
            guard try sha256(of: temporary) == expected else {
                throw Failure.wrongFile("The download doesn't match the release's checksum.")
            }
        }
        let zip = folder.appendingPathComponent(release.zipName)
        try FileManager.default.moveItem(at: temporary, to: zip)
        return zip
    }

    /// Unpacks the zip with ditto (what the release was packed with) and
    /// returns the app in it.
    static func unpack(_ zip: URL, into folder: URL) throws -> URL {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path, folder.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw Failure.wrongFile("The download couldn't be unpacked.") }
        process.waitUntilExit()
        let app = folder.appendingPathComponent("Notarie.app", isDirectory: true)
        var isDirectory: ObjCBool = false
        guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: app.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { throw Failure.wrongFile("The download couldn't be unpacked.") }
        return app
    }

    // MARK: Trust

    /// The Developer ID team that signed the app at `url`, nil when it has
    /// none (ad-hoc or self-signed: a source build).
    static func team(ofAppAt url: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any],
              let team = dictionary[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty else { return nil }
        return team
    }

    /// What the unpacked app has to satisfy, in the code signing
    /// requirement language. `team` and `bundleID` are checked to be plain
    /// before they go into it.
    static func requirement(bundleID: String, team: String) -> String? {
        let plain: (String) -> Bool = { text in
            !text.isEmpty && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
        }
        guard plain(bundleID), plain(team) else { return nil }
        return "identifier \"\(bundleID)\" and anchor apple generic"
            + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"\(team)\" and notarized"
    }

    /// Throws unless the app at `url` is a notarized Notarie signed by
    /// `team`, at `version`.
    static func verify(appAt url: URL, version: String, bundleID: String, team: String) throws {
        guard let text = requirement(bundleID: bundleID, team: team) else {
            throw Failure.notTrusted("This copy has no signing team to compare the update with.")
        }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else {
            throw Failure.notTrusted("The signature check couldn't be set up.")
        }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else {
            throw Failure.notTrusted("The downloaded app has no readable signature.")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        let status = SecStaticCodeCheckValidity(code, flags, requirement)
        guard status == errSecSuccess else {
            updateLog.error("update refused: signature check failed (\(status, privacy: .public))")
            throw Failure.notTrusted("The downloaded app isn't a notarized Notarie from the same developer, so it was not installed.")
        }
        let plist = url.appendingPathComponent("Contents/Info.plist")
        let info = (try? Data(contentsOf: plist)).flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
        }
        guard info?["CFBundleShortVersionString"] as? String == version else {
            throw Failure.notTrusted("The downloaded app isn't version \(version), so it was not installed.")
        }
    }

    // MARK: Whether this copy can be replaced

    /// nil when the app at `bundle` can be updated in place, else why not.
    static func obstacle(bundle: URL, team: String?, writable: (String) -> Bool = { FileManager.default.isWritableFile(atPath: $0) }) -> String? {
        guard bundle.pathExtension == "app" else {
            return "This copy isn't running from an app, so it can't update itself."
        }
        guard team != nil else {
            return "This copy was built from source. Update it by building again."
        }
        guard !bundle.path.contains("/AppTranslocation/") else {
            return "Move Notarie to the Applications folder and open it from there, then it can update itself."
        }
        guard writable(bundle.deletingLastPathComponent().path), writable(bundle.path) else {
            return "Notarie can't change the folder it is in, so it can't update itself. Download the new version from the releases page."
        }
        return nil
    }

    // MARK: Install

    /// How long a starting copy may wait for the instance lock: what is
    /// left until the time the replaced copy wrote, never more than
    /// `relaunchWait` (a wrong value must not hang a launch).
    static func lockWait(until: Double, now: Date = Date()) -> TimeInterval {
        min(relaunchWait, max(0, until - now.timeIntervalSince1970))
    }

    /// Downloads, checks and unpacks `release`, and puts it where the
    /// running app is. `stillIdle` is asked right before the swap: a
    /// recording started during the download keeps the app as it is. The
    /// caller quits afterwards.
    static func install(_ release: Release, over bundle: URL, currentVersion: String, bundleID: String,
                        stillIdle: @MainActor () -> Bool = { true }) async throws {
        let team = team(ofAppAt: bundle)
        if let obstacle = obstacle(bundle: bundle, team: team) { throw Failure.notReplaceable(obstacle) }
        guard let team, isNewer(release.version, than: currentVersion) else {
            throw Failure.notReplaceable("Notarie \(release.version) isn't newer than this copy.")
        }
        let fm = FileManager.default
        // On the app's volume, so the swap is a rename.
        let work: URL
        do {
            work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: bundle, create: true)
        } catch {
            throw Failure.install("A temporary folder couldn't be made.")
        }
        defer { try? fm.removeItem(at: work) }
        let zip = try await download(release, into: work)
        let unpacked = try unpack(zip, into: work.appendingPathComponent("unpacked", isDirectory: true))
        try verify(appAt: unpacked, version: release.version, bundleID: bundleID, team: team)
        guard await stillIdle() else {
            throw Failure.install("Notarie started recording or transcribing, so the update was not installed. Try again afterwards.")
        }
        do {
            _ = try fm.replaceItemAt(bundle, withItemAt: unpacked)
        } catch {
            updateLog.error("update: replace failed: \(LogSafe.code(error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            throw Failure.install("The new version couldn't be put in place. The app was left as it was.")
        }
        updateLog.notice("update: \(currentVersion, privacy: .public) replaced by \(release.version, privacy: .public)")
    }
}

/// What the app knows about updates, for Settings and the menu.
@MainActor
final class Updater {
    enum Status: Equatable {
        case never
        case checking
        case upToDate
        case available(AppUpdate.Release)
        case installing(AppUpdate.Release)
        case failed(String)
    }

    private(set) var status: Status = .never
    /// Settings and the menu redraw on this.
    var changed: () -> Void = {}
    private var timer: Timer?
    private let currentVersion: String

    init(currentVersion: String = AppInfo.version) {
        self.currentVersion = currentVersion
    }

    /// The release to offer, when one is known.
    var available: AppUpdate.Release? {
        if case .available(let release) = status { return release }
        return nil
    }

    var isWorking: Bool {
        switch status {
        case .checking, .installing: return true
        default: return false
        }
    }

    /// One line for Settings.
    var summary: String {
        switch status {
        case .never: return "Notarie \(currentVersion)"
        case .checking: return "Checking…"
        case .upToDate: return "Notarie \(currentVersion) is the latest version."
        case .available(let release): return "Notarie \(release.version) is available. You have \(currentVersion)."
        case .installing(let release): return "Installing Notarie \(release.version)…"
        case .failed(let why): return why
        }
    }

    /// Starts or stops the daily check to match the setting. A check is
    /// made now when the last one is a day old.
    func settingChanged() {
        timer?.invalidate()
        timer = nil
        guard Config.checkForUpdates() else { return }
        let hourly = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        RunLoop.main.add(hourly, forMode: .common)
        timer = hourly
        checkIfDue()
    }

    private func checkIfDue() {
        guard Config.checkForUpdates(), !isWorking else { return }
        let last = UserDefaults.standard.double(forKey: AppUpdate.lastCheckKey)
        guard Date().timeIntervalSince1970 - last >= AppUpdate.checkInterval else { return }
        Task { await check() }
    }

    /// Asks GitHub now.
    func check() async {
        guard !isWorking else { return }
        set(.checking)
        do {
            let release = try await AppUpdate.latest()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: AppUpdate.lastCheckKey)
            set(AppUpdate.isNewer(release.version, than: currentVersion) ? .available(release) : .upToDate)
        } catch {
            set(.failed((error as? AppUpdate.Failure)?.description ?? "The check failed."))
        }
    }

    /// Installs the offered release. True when the app was replaced and
    /// should now quit and reopen.
    func install(stillIdle: @escaping @MainActor () -> Bool) async -> Bool {
        guard let release = available else { return false }
        set(.installing(release))
        do {
            try await AppUpdate.install(release, over: Bundle.main.bundleURL, currentVersion: currentVersion,
                                        bundleID: Bundle.main.bundleIdentifier ?? "", stillIdle: stillIdle)
            return true
        } catch {
            set(.failed((error as? AppUpdate.Failure)?.description ?? "The update failed."))
            return false
        }
    }

    private func set(_ new: Status) {
        status = new
        changed()
    }
}
