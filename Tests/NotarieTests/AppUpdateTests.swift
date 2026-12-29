import Foundation
import Testing
@testable import Notarie

@Suite struct AppUpdateTests {
    @Test("a version is two to four plain numbers and nothing else")
    func versions() {
        #expect(AppUpdate.parts("0.6.6") == [0, 6, 6])
        #expect(AppUpdate.parts("1.0") == [1, 0])
        #expect(AppUpdate.parts("1.2.3.4") == [1, 2, 3, 4])
        for bad in ["", "1", "1.2.3.4.5", "1..2", "1.2.", "v1.2", "1.2-beta", "1.2/../x", "1.２", "1.2 ", "1.9999999"] {
            #expect(AppUpdate.parts(bad) == nil, "\(bad)")
        }
    }

    @Test("newer is by number, not by text")
    func newer() {
        #expect(AppUpdate.isNewer("0.6.10", than: "0.6.9"))
        #expect(AppUpdate.isNewer("0.7", than: "0.6.9"))
        #expect(AppUpdate.isNewer("1.0.0", than: "0.99.99"))
        #expect(!AppUpdate.isNewer("0.6.6", than: "0.6.6"))
        #expect(!AppUpdate.isNewer("0.6", than: "0.6.0"))
        #expect(!AppUpdate.isNewer("0.6.5", than: "0.6.6"))
        #expect(!AppUpdate.isNewer("nonsense", than: "0.6.6"))
        #expect(!AppUpdate.isNewer("9.9.9", than: "nonsense"))
    }

    private func latest(tag: String = "v0.7.0", draft: Bool = false, prerelease: Bool = false,
                        assets: String = #"{"name":"Notarie-0.7.0.zip","digest":"sha256:AB12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12","browser_download_url":"https://evil.example/x.zip"},{"name":"Notarie-0.7.0.zip.sha256"}"#) -> Data {
        Data(#"{"tag_name":"\#(tag)","draft":\#(draft),"prerelease":\#(prerelease),"assets":[\#(assets)]}"#.utf8)
    }

    @Test("the release is read from GitHub's answer; the download address is built here, never taken from it")
    func readsTheLatestRelease() throws {
        let release = try #require(AppUpdate.release(fromLatest: latest()))
        #expect(release.version == "0.7.0")
        #expect(release.sha256 == "ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12")
        #expect(release.zipURL.absoluteString == "https://github.com/jwiderberg/notarie/releases/download/v0.7.0/Notarie-0.7.0.zip")
        #expect(AppUpdate.latestURL.absoluteString == "https://api.github.com/repos/jwiderberg/notarie/releases/latest")
    }

    @Test("a draft, a prerelease, an odd tag or a release without the zip is no release")
    func refusesOddAnswers() {
        #expect(AppUpdate.release(fromLatest: latest(draft: true)) == nil)
        #expect(AppUpdate.release(fromLatest: latest(prerelease: true)) == nil)
        #expect(AppUpdate.release(fromLatest: latest(tag: "0.7.0")) == nil)
        #expect(AppUpdate.release(fromLatest: latest(tag: "v0.7.0/../../evil")) == nil)
        #expect(AppUpdate.release(fromLatest: latest(assets: #"{"name":"Other.zip"}"#)) == nil)
        #expect(AppUpdate.release(fromLatest: latest(tag: "v0.8.0")) == nil)   // the zip is 0.7.0's
        #expect(AppUpdate.release(fromLatest: Data("not json".utf8)) == nil)
        // A digest that isn't a SHA-256 is left out, not trusted.
        let odd = AppUpdate.release(fromLatest: latest(assets: #"{"name":"Notarie-0.7.0.zip","digest":"md5:abc"}"#))
        #expect(odd?.version == "0.7.0" && odd?.sha256 == nil)
    }

    @Test("a download may be redirected only to GitHub's file store, over https")
    func redirects() {
        #expect(AppUpdate.redirectTarget(location: "https://release-assets.githubusercontent.com/github-production-release-asset/1/abc?sig=1")?.host
                == "release-assets.githubusercontent.com")
        #expect(AppUpdate.redirectTarget(location: "https://objects.githubusercontent.com/x") != nil)
        for bad in ["http://release-assets.githubusercontent.com/x", "https://githubusercontent.com.evil.example/x",
                    "https://evil.example/release-assets.githubusercontent.com", "https://user@objects.githubusercontent.com/x",
                    "https://objects.githubusercontent.com:8443/x", "https://githubusercontent.com/x", "/relative", ""] {
            #expect(AppUpdate.redirectTarget(location: bad) == nil, "\(bad)")
        }
        #expect(AppUpdate.redirectTarget(location: nil) == nil)
    }

    @Test("the signature requirement names the app, the team and notarization, and takes no odd text")
    func requirement() throws {
        let text = try #require(AppUpdate.requirement(bundleID: "com.jwiderberg.notarie", team: "ABCDE12345"))
        #expect(text.contains(#"identifier "com.jwiderberg.notarie""#))
        #expect(text.contains("anchor apple generic"))
        #expect(text.contains(#"certificate leaf[subject.OU] = "ABCDE12345""#))
        #expect(text.hasSuffix("and notarized"))
        #expect(AppUpdate.requirement(bundleID: "com.x", team: #"A" or anchor apple or "x" = "x"#) == nil)
        #expect(AppUpdate.requirement(bundleID: "", team: "ABCDE12345") == nil)
        #expect(AppUpdate.requirement(bundleID: "com.x", team: "") == nil)
    }

    @Test("only a downloaded copy in a folder it can change replaces itself")
    func whatCanBeReplaced() {
        let app = URL(fileURLWithPath: "/Applications/Notarie.app")
        #expect(AppUpdate.obstacle(bundle: app, team: "ABCDE12345", writable: { _ in true }) == nil)
        #expect(AppUpdate.obstacle(bundle: app, team: nil, writable: { _ in true })?.contains("built from source") == true)
        #expect(AppUpdate.obstacle(bundle: app, team: "ABCDE12345", writable: { $0 != "/Applications" })?.contains("can't change the folder") == true)
        let moved = URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/1234/d/Notarie.app")
        #expect(AppUpdate.obstacle(bundle: moved, team: "ABCDE12345", writable: { _ in true })?.contains("Applications folder") == true)
        #expect(AppUpdate.obstacle(bundle: URL(fileURLWithPath: "/tmp/.build/debug"), team: "ABCDE12345", writable: { _ in true }) != nil)
    }

    @Test("a reopened copy waits for the lock only as long as it was told, and never long")
    func lockWait() {
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(AppUpdate.lockWait(until: 0, now: now) == 0)
        #expect(AppUpdate.lockWait(until: 990, now: now) == 0)
        #expect(AppUpdate.lockWait(until: 1_012, now: now) == 12)
        #expect(AppUpdate.lockWait(until: 9_999_999, now: now) == AppUpdate.relaunchWait)
    }

    @Test("a file's SHA-256")
    func hashing() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("notarie-hash-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("abc".utf8).write(to: url)
        #expect(try AppUpdate.sha256(of: url) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test("what Settings says about updates")
    @MainActor func summaries() {
        let updater = Updater(currentVersion: "0.6.6")
        #expect(updater.summary == "Notarie 0.6.6")
        #expect(updater.available == nil && !updater.isWorking)
    }
}
