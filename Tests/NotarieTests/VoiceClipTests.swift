import AVFoundation
import Foundation
import Testing
@testable import Notarie

@Suite struct VoiceClipTests {
    private func segment(_ start: Float, _ end: Float, _ text: String) -> STTSegment {
        STTSegment(start: start, end: end, text: text, speaker: "A")
    }

    @Test("the places to listen are the segments with the most words, not the longest ones")
    func placesAreTheWordiestSegments() {
        let places = VoiceClip.places([
            segment(0, 30, "Okay. Yes."),
            segment(40, 52, "So the plan for next week is to move the review to Thursday morning"),
            segment(60, 100, "one two three four five"),
            segment(110, 110, "nothing at all here"),
            segment(120, 124, "one two three four five"),
        ])
        #expect(places.map(\.start) == [40, 60, 120, 0])
        // A long segment is listened to 30 s in.
        #expect(places[1].end == 90)
        #expect(VoiceClip.places((0..<20).map { segment(Float($0) * 10, Float($0) * 10 + 5, "a b") }).count == VoiceClip.maxPlaces)
    }

    @Test("speech is sound that lasts; a click is not")
    func clicksAreNotSpeech() {
        var levels = [Float](repeating: 0.001, count: 60)
        levels[5] = 0.3                                  // a click
        levels[20] = 0.2; levels[21] = 0.2               // two frames: too short
        for i in 30..<45 { levels[i] = 0.05 }            // speech
        let speech = VoiceClip.speech(levels)
        #expect(!speech[5] && !speech[20] && !speech[21])
        #expect(speech[30..<45].allSatisfy { $0 })
        #expect(speech.filter { $0 }.count == 15)
        #expect(VoiceClip.speech([]).isEmpty)
    }

    @Test("room noise alone is no speech, however long, and a quiet voice over it still is")
    func theBarFollowsTheRecording() {
        #expect(VoiceClip.speech([Float](repeating: 0.002, count: 100)).allSatisfy { !$0 })
        var quiet = [Float](repeating: 0.0005, count: 100)
        for i in 40..<70 { quiet[i] = 0.006 }
        #expect(VoiceClip.speech(quiet).filter { $0 }.count == 30)
    }

    @Test("a steady hum is no speech, however loud; the voice over it is")
    func speechStandsOutFromTheBackground() throws {
        // A room recorded through the call: hum at 0.008 all the way,
        // which clears the fixed bar, and a voice from 18 s to 28 s.
        var levels = [Float](repeating: 0.008, count: 300)
        for i in 180..<280 { levels[i] = 0.02 }
        let speech = VoiceClip.speech(levels)
        #expect(speech[0..<180].allSatisfy { !$0 })
        #expect(speech[180..<280].allSatisfy { $0 })
        let found = try #require(VoiceClip.best(levels: levels))
        #expect(found.frames.lowerBound >= 178 && found.frames.upperBound <= 284)
        // Hum alone: nothing to choose, so the caller keeps its fallback.
        #expect(VoiceClip.best(levels: [Float](repeating: 0.02, count: 300)) == nil)
    }

    @Test("the clip is the stretch with the most speech, starting just before it")
    func theClipIsWhereTheSpeechIs() throws {
        // 30 s: two words at 2 s, then a long answer from 14 s to 26 s.
        var levels = [Float](repeating: 0.001, count: 300)
        for i in 20..<26 { levels[i] = 0.05 }
        for i in 140..<260 { levels[i] = 0.05 }
        let found = try #require(VoiceClip.best(levels: levels))
        #expect(found.speech == 80)
        #expect(found.frames.count == 80)
        #expect(found.frames.lowerBound >= 138 && found.frames.upperBound <= 262)

        // A short reply in a long silent segment: the clip is the reply.
        var reply = [Float](repeating: 0.001, count: 300)
        for i in 200..<215 { reply[i] = 0.05 }
        let short = try #require(VoiceClip.best(levels: reply))
        #expect(short.frames == 198..<218)

        // Under a second of speech anywhere: nothing to choose.
        var blip = [Float](repeating: 0.001, count: 300)
        for i in 100..<105 { blip[i] = 0.05 }
        #expect(VoiceClip.best(levels: blip) == nil)
        #expect(VoiceClip.best(levels: []) == nil)
    }

    @Test("chosen from a file: silence, a click, then a voice")
    func chosenFromAFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("notarie-clip-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let rate = 16_000.0
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let seconds = 40
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds) * 16_000))
        buffer.frameLength = buffer.frameCapacity
        let samples = try #require(buffer.floatChannelData)[0]
        for i in 0..<Int(buffer.frameLength) {
            let t = Double(i) / rate
            var value = Float(0.0005 * sin(2 * .pi * 60 * t))            // hum
            if t >= 3, t < 3.02 { value = 0.8 }                          // a click
            if t >= 22, t < 27 { value += Float(0.1 * sin(2 * .pi * 220 * t)) }   // the voice
            samples[i] = value
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
        let clip = try #require(VoiceClip.choose(url: url, places: [VoiceClip.Place(start: 0, end: 30)]))
        #expect(abs(clip.start - 21.8) < 0.11)
        #expect(abs(clip.end - 27.3) < 0.21)
        // Nothing but hum in the places given.
        #expect(VoiceClip.choose(url: url, places: [VoiceClip.Place(start: 5, end: 15)]) == nil)
        #expect(VoiceClip.choose(url: url.appendingPathExtension("missing"), places: [VoiceClip.Place(start: 0, end: 30)]) == nil)
    }
}
