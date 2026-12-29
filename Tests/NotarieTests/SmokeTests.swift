import Foundation
import Testing
@testable import Notarie

@Suite struct SmokeTests {
    @Test func defaultModelIsLargeV3() {
        #expect(TranscriptionModel.default == .largeV3)
    }

    @Test("a job queued for the cloud runs on this Mac when cloud transcription was turned off meanwhile")
    func cloudIsCheckedAgainWhenAJobStarts() {
        #expect(TranscriptionModel.openAIDiarize.whenRun(cloudAvailable: true) == .openAIDiarize)
        #expect(TranscriptionModel.openAIDiarize.whenRun(cloudAvailable: false) == .largeV3)
        #expect(TranscriptionModel.turbo.whenRun(cloudAvailable: false) == .turbo)
        #expect(TranscriptionModel.openAIDiarize.whenRun(cloudAvailable: false).engine == .whisperKit)
    }

    @Test("a recording's folder is named in local time, like its transcript")
    func slugUsesLocalTime() throws {
        let dubai = try #require(TimeZone(identifier: "Asia/Dubai"))
        let start = Date(timeIntervalSince1970: 1_796_641_154)  // 2026-12-07 10:59:14 UTC
        #expect(Outbox.slug(title: "ARO Sync", startedAt: start, timeZone: dubai) == "2026-12-07-1459-aro-sync")
    }

    @Test("folders background jobs can't read are recognised")
    func hiddenFromBackgroundJobs() {
        let home = URL(fileURLWithPath: "/Users/someone")
        for path in ["Documents", "Documents/Notarie Transcripts", "Desktop/x", "Downloads",
                     "Library/Mobile Documents/com~apple~CloudDocs/Notes"] {
            #expect(MarkdownFolderSink.isHiddenFromBackgroundJobs(home.appendingPathComponent(path), home: home), "\(path)")
        }
        for path in ["Notarie Transcripts", "Notes/Meetings", "DocumentsArchive", "Library/Application Support/x"] {
            #expect(!MarkdownFolderSink.isHiddenFromBackgroundJobs(home.appendingPathComponent(path), home: home), "\(path)")
        }
    }
}
