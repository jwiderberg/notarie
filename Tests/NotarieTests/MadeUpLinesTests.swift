import Foundation
import Testing
@testable import Notarie

extension MadeUpLines {
    static func reasonEN(for segment: STTSegment, speech: [SpeakerTurn], previous: [String]) -> Reason? {
        reason(for: segment, language: "en", speech: speech, previous: previous)
    }
}

@Suite("MadeUpLines")
struct MadeUpLinesTests {
    private func seg(_ start: Float, _ end: Float, _ text: String, compression: Float? = nil) -> STTSegment {
        STTSegment(start: start, end: end, text: text, speaker: nil, windowCompression: compression)
    }

    private func turn(_ start: Float, _ end: Float, _ speaker: String = "A") -> SpeakerTurn {
        SpeakerTurn(speaker: speaker, start: start, end: end)
    }

    @Test func aSubtitleCreditOverThirtySecondsOfSpeechGoes() {
        // 30 s of speech that came out as a three-word credit.
        let credit = seg(0, 30, "ترجمة نانسي قنقر")
        #expect(MadeUpLines.reasonEN(for: credit, speech: [turn(0, 29)], previous: []) == .longAndSparse)
        let music = seg(30, 60, "Music")
        #expect(MadeUpLines.reasonEN(for: music, speech: [turn(31, 55)], previous: []) == .longAndSparse)
    }

    @Test func aLongRealLineStays() {
        // A slow speaker with pauses: 18 s line, 17 s of speech, ~3.7 letters a second.
        let text = String(repeating: "word ", count: 16) // 64 letters
        #expect(MadeUpLines.reasonEN(for: seg(0, 18, text), speech: [turn(0, 17)], previous: []) == nil)
    }

    @Test func aLongLineWithLittleSpeechUnderItIsNotJudgedByRuleOne() {
        // Under 3 s of speech: too little to say the text is too short for it.
        #expect(MadeUpLines.reasonEN(for: seg(0, 26, "Hello"), speech: [turn(0, 2)], previous: []) == nil)
    }

    @Test func languagesWithoutSpacesCountCharacters() {
        // 12 s of speech, 48 characters and no spaces: 4 a second, kept.
        let text = String(repeating: "会议今天下午开始", count: 6)
        #expect(MadeUpLines.reasonEN(for: seg(0, 12, text), speech: [turn(0, 12)], previous: []) == nil)
    }

    @Test func aShortReplyTheDetectionMissedStays() {
        // No speech under it, but not a repeat and not in a repetitive window.
        #expect(MadeUpLines.reasonEN(for: seg(10, 11, "Okay."), speech: [turn(0, 9)], previous: ["so"]) == nil)
    }

    @Test func aRepeatOnSilenceGoes() {
        let line = seg(50, 52, "What is the money?")
        #expect(MadeUpLines.reasonEN(for: line, speech: [turn(0, 40)], previous: ["what is the money"]) == .silentRepeat)
        // The same repeat over speech stays: people do repeat themselves.
        #expect(MadeUpLines.reasonEN(for: line, speech: [turn(49, 53)], previous: ["what is the money"]) == nil)
        // Too far back to count as a repeat.
        let older = ["what is the money"] + Array(repeating: "other", count: MadeUpLines.repeatLookback)
        #expect(MadeUpLines.reasonEN(for: line, speech: [turn(0, 40)], previous: older) == nil)
    }

    @Test func silenceInARepetitiveWindowGoes() {
        let line = seg(250, 252, "Welcome to the city", compression: 4.0)
        #expect(MadeUpLines.reasonEN(for: line, speech: [turn(0, 200)], previous: []) == .silentRepeat)
        let calm = seg(250, 252, "Welcome to the city", compression: 1.9)
        #expect(MadeUpLines.reasonEN(for: calm, speech: [turn(0, 200)], previous: []) == nil)
    }

    @Test func overlappingTurnsCountOnce() {
        let turns = [turn(0, 10, "A"), turn(5, 15, "B"), turn(20, 22, "A")]
        #expect(MadeUpLines.speechSeconds(from: 0, to: 30, in: turns) == 17)
        #expect(MadeUpLines.speechSeconds(from: 8, to: 21, in: turns) == 8)
    }

    @Test func aRunOfCopiesLosesAllButTheFirst() {
        let speech = [turn(0, 10)]
        let results = [STTResult(segments: [
            seg(0, 4, "We start now."),
            seg(20, 22, "No no"), seg(22, 24, "No no"), seg(24, 26, "No no"),
        ], language: "en")]
        let out = MadeUpLines.filter(results, speech: speech)
        // The first "No no" has no earlier copy; the next two repeat it on silence.
        #expect(out.dropped == 2)
        #expect(out.results[0].segments.map(\.text) == ["We start now.", "No no"])
    }

    @Test func keepsEverythingRatherThanEmptyAStream() {
        let results = [STTResult(segments: [seg(0, 30, "Music")], language: "en")]
        let out = MadeUpLines.filter(results, speech: [turn(0, 30)])
        #expect(out.dropped == 0)
        #expect(out.results[0].segments.count == 1)
    }

    @Test func aDiarizationThatHeardNobodyStillDropsRepeats() {
        // No speech anywhere: copies after the first go, the first stays.
        let results = [STTResult(segments: [seg(0, 2, "Thank you all"), seg(30, 32, "Thank you all"), seg(60, 62, "Thank you all")], language: "en")]
        let out = MadeUpLines.filter(results, speech: [])
        #expect(out.dropped == 2)
        #expect(out.results[0].segments.count == 1)
        // A single line on silence is not a repeat and stays.
        #expect(MadeUpLines.filter([STTResult(segments: [seg(0, 30, "Music")], language: "en")], speech: []).dropped == 0)
    }

    @Test func anInventedSpeakerPrefixIsNotText() {
        // "SPEAKER 1:" is removed from the transcript, so it doesn't count:
        // 5 letters over 5 s of speech is a made-up line.
        #expect(MadeUpLines.reasonEN(for: seg(0, 10, "SPEAKER 1: Hello"), speech: [turn(0, 5)], previous: []) == .longAndSparse)
        // And a stream of prefix-only lines counts as empty for the guard.
        let results = [STTResult(segments: [seg(0, 30, "Music"), seg(30, 32, "SPEAKER 2:")], language: "en")]
        #expect(MadeUpLines.filter(results, speech: [turn(0, 30)]).dropped == 0)
    }

    @Test func combiningMarksKeepWordsApart() {
        // Hindi vowel signs and Arabic diacritics are part of the word.
        #expect(MadeUpLines.normalized("कि") != MadeUpLines.normalized("की"))
        #expect(MadeUpLines.normalized("मुझे की") == "मुझे की")
        #expect(MadeUpLines.normalized("Thank you!") == "thank you")
    }

    @Test func emptyAndTokenOnlySegmentsAreLeftAlone() {
        let results = [STTResult(segments: [
            seg(0, 10, "A real sentence with enough words in it for the speech."),
            seg(10, 40, "<|startoftranscript|><|endoftext|>"),
        ], language: "en")]
        let out = MadeUpLines.filter(results, speech: [turn(0, 40)])
        #expect(out.dropped == 0)
        #expect(out.results[0].segments.count == 2)
    }

    @Test func windowCompressionSurvivesSpeakerLabels() {
        let results = [STTResult(segments: [seg(0, 5, "Hi", compression: 3.1)], language: "en")]
        let labelled = Diarizer.label(results, with: [turn(0, 5, "B")])
        #expect(labelled[0].segments[0].windowCompression == 3.1)
        #expect(labelled[0].segments[0].speaker == "B")
    }

    @Test func olderResultsWithoutTheFieldStillDecode() throws {
        let json = #"{"start":0,"end":1,"text":"Hi","speaker":null}"#
        let decoded = try JSONDecoder().decode(STTSegment.self, from: Data(json.utf8))
        #expect(decoded.windowCompression == nil)
    }
}
