import Foundation
import Testing
@testable import Notarie

@Suite struct SmokeTests {
    @Test func defaultModelIsLargeV3() {
        #expect(TranscriptionModel.default == .largeV3)
    }

    @Test("a recording's folder is named in local time, like its transcript")
    func slugUsesLocalTime() throws {
        let dubai = try #require(TimeZone(identifier: "Asia/Dubai"))
        let start = Date(timeIntervalSince1970: 1_796_641_154)  // 2026-12-07 10:59:14 UTC
        #expect(Outbox.slug(title: "ARO Sync", startedAt: start, timeZone: dubai) == "2026-12-07-1459-aro-sync")
    }
}
