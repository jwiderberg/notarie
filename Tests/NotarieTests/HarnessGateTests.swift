import Testing
@testable import Notarie

@Suite("HarnessGate")
struct HarnessGateTests {
    let exe = "/Applications/Notarie.app/Contents/MacOS/notarie"

    @Test("a release build refuses capture, calendar, memo and cloud harnesses")
    func releaseRefusesHarnesses() {
        for flag in ["--mic-test", "--system-test", "--tap-test", "--pair-test", "--audio-test",
                     "--call-snapshot", "--call-test", "--calendar", "--calendars", "--invitees",
                     "--list-memos", "--import-memo", "--transcribe", "--retranscribe", "--import-file",
                     "--settings-window", "--onboarding", "--memo-window", "--something-new"] {
            #expect(HarnessGate.refusedFlag(in: [exe, flag, "30", "/tmp/x.caf"], harnessesCompiledIn: false) == flag)
        }
    }

    @Test("a release build allows version, settings and the self-checks")
    func releaseAllowsSafeFlags() {
        for args in [[exe], [exe, "--version"], [exe, "--harnesses"], [exe, "--settings"], [exe, "--settings", "set", "recordingsKeepDays", "90"],
                     [exe, "--cleanup-test"], [exe, "--self-test"]] {
            #expect(HarnessGate.refusedFlag(in: args, harnessesCompiledIn: false) == nil)
        }
    }

    @Test("a release build takes --transcribe-file and its options, and those options only beside it")
    func releaseAllowsFileTranscription() {
        #expect(HarnessGate.refusedFlag(in: [exe, "--transcribe-file", "a.opus"], harnessesCompiledIn: false) == nil)
        #expect(HarnessGate.refusedFlag(in: [exe, "--transcribe-file", "a.opus", "b.m4a", "--model", "large-v3_turbo",
                                             "--language", "sv", "--json"], harnessesCompiledIn: false) == nil)
        #expect(HarnessGate.refusedFlag(in: [exe, "--model", "large-v3"], harnessesCompiledIn: false) == "--model")
        #expect(HarnessGate.refusedFlag(in: [exe, "--settings", "--json"], harnessesCompiledIn: false) == "--json")
        #expect(HarnessGate.refusedFlag(in: [exe, "--transcribe-file", "a.opus", "--retranscribe", "slug"],
                                        harnessesCompiledIn: false) == "--retranscribe")
        #expect(HarnessGate.refusedFlag(in: [exe, "--transcribe-file", "a.opus", "--import-file", "a.opus"],
                                        harnessesCompiledIn: false) == "--import-file")
    }

    @Test("a disallowed flag anywhere is refused, even after an allowed one")
    func refusedAnywhere() {
        #expect(HarnessGate.refusedFlag(in: [exe, "--settings", "--mic-test"], harnessesCompiledIn: false) == "--mic-test")
        #expect(HarnessGate.refusedFlag(in: [exe, "--transcribe", "a.m4a", "--model", "gpt-4o-transcribe-diarize"],
                                        harnessesCompiledIn: false) == "--transcribe")
    }

    @Test("the executable path and macOS's single-dash arguments are ignored")
    func ignoresNonFlags() {
        #expect(HarnessGate.refusedFlag(in: ["--mic-test"], harnessesCompiledIn: false) == nil)
        #expect(HarnessGate.refusedFlag(in: [exe, "-psn_0_12345", "-NSDocumentRevisionsDebugMode", "YES"],
                                        harnessesCompiledIn: false) == nil)
    }

    @Test("a developer build allows everything")
    func developerBuildAllowsAll() {
        #expect(HarnessGate.refusedFlag(in: [exe, "--mic-test", "30", "/tmp/x.caf"], harnessesCompiledIn: true) == nil)
    }

    @Test("the test build has the harnesses compiled in")
    func debugHasHarnesses() {
        #expect(HarnessGate.harnessesCompiledIn)
    }
}
