//
// Which few seconds of a recording to play for a voice.
//
// A segment's times don't say where the speech in it is. Whisper stretches
// a two-word reply over a 30 s window, so "the first 8 s of the voice's
// longest segment" was mostly room noise: on six real recordings ten of
// fourteen such clips held under a second of speech. So the clip is chosen
// from the sound itself. The voice's segments with the most words are the
// places to look (`places`), and in them the 8 s with the most speech are
// played, starting just before the first of it (`best`, `choose`).
//
// Speech here means sound that lasts: 100 ms frames above a level set from
// the loudest frames and at least twice the place's own background, in
// runs of 300 ms or more. A click or a key press is loud for one frame and
// doesn't count; neither does a hum that never lets up (a hearing room
// heard through a call gave a clip Whisper found no word in).
//

import AVFoundation
import Accelerate
import Foundation

enum VoiceClip {
    /// A stretch of one audio file, in seconds from its start.
    struct Place: Sendable, Equatable {
        let start: Double
        let end: Double
    }

    static let maxSeconds = 8.0
    static let frameSeconds = 0.1
    /// How many of a voice's segments are listened to.
    static let maxPlaces = 6
    /// A segment is listened to this far in; the rest is left out.
    static let maxPlaceSeconds = 30.0
    /// A clip with less speech than this isn't worth choosing.
    static let minSpeechFrames = 10
    /// The shortest run of loud frames that counts as speech.
    static let minRunFrames = 3

    /// The segments to listen to, the ones with the most words first (then
    /// the longest), each cut to `maxPlaceSeconds`.
    static func places(_ segments: [STTSegment]) -> [Place] {
        struct Counted { let start: Double, end: Double, words: Int }
        let counted: [Counted] = segments.filter { $0.end > $0.start }.map {
            Counted(start: Double($0.start), end: Double($0.end), words: $0.text.split(whereSeparator: \.isWhitespace).count)
        }
        let ranked = counted.sorted { a, b in
            if a.words != b.words { return a.words > b.words }
            let lengthA = a.end - a.start, lengthB = b.end - b.start
            return lengthA != lengthB ? lengthA > lengthB : a.start < b.start
        }
        return ranked.prefix(maxPlaces).map { Place(start: $0.start, end: min($0.end, $0.start + maxPlaceSeconds)) }
    }

    /// Which frames are speech: above the level, in a run long enough.
    static func speech(_ levels: [Float]) -> [Bool] {
        guard !levels.isEmpty else { return [] }
        // Speech on a call or a mic sits at 0.02–0.2 RMS (Transcriber uses
        // 0.01 as its floor). A quiet recording gets a lower bar, from its
        // own loudest frames, but never one that room noise clears.
        let sorted = levels.sorted()
        let high = sorted[min(sorted.count - 1, sorted.count * 95 / 100)]
        // And it has to stand out from the place's own background: in a
        // recording of a room, the hum between sentences clears a fixed
        // bar all the time, and the clip chosen was hum. Twice the level of
        // the quietest tenth of the frames; speech has gaps that quiet,
        // steady noise doesn't rise above its own floor.
        let floor = sorted[sorted.count / 10]
        let bar = max(min(0.01, max(0.003, high * 0.2)), floor * 2)
        var out = [Bool](repeating: false, count: levels.count)
        var runStart: Int?
        for i in 0...levels.count {
            let loud = i < levels.count && levels[i] > bar
            if loud {
                if runStart == nil { runStart = i }
            } else if let from = runStart {
                if i - from >= minRunFrames { for j in from..<i { out[j] = true } }
                runStart = nil
            }
        }
        return out
    }

    /// The frames to play out of `levels` (one RMS value per frame): the
    /// stretch of at most `maxFrames` with the most speech, from two
    /// frames before its first speech to three after its last. nil when
    /// there is too little speech anywhere.
    static func best(levels: [Float], maxFrames: Int = Int(maxSeconds / frameSeconds)) -> (frames: Range<Int>, speech: Int)? {
        let isSpeech = speech(levels)
        guard !isSpeech.isEmpty, maxFrames > 0 else { return nil }
        let width = min(maxFrames, isSpeech.count)
        var count = isSpeech[0..<width].filter { $0 }.count
        var bestCount = count, bestStart = 0
        if isSpeech.count > width {
            for start in 1...(isSpeech.count - width) {
                if isSpeech[start - 1] { count -= 1 }
                if isSpeech[start + width - 1] { count += 1 }
                if count > bestCount { bestCount = count; bestStart = start }
            }
        }
        guard bestCount >= minSpeechFrames else { return nil }
        let window = bestStart..<(bestStart + width)
        guard let first = window.first(where: { isSpeech[$0] }), let last = window.last(where: { isSpeech[$0] }) else { return nil }
        let from = max(0, first - 2)
        let to = min(isSpeech.count, max(last + 4, from + 1), from + maxFrames)
        return (from..<to, bestCount)
    }

    /// One RMS value per 100 ms of `place` in the file, all channels
    /// together. Empty when it can't be read.
    static func levels(of file: AVAudioFile, in place: Place) -> [Float] {
        let format = file.processingFormat
        let rate = format.sampleRate
        let from = AVAudioFramePosition(max(0, place.start) * rate)
        let wanted = min(AVAudioFramePosition((place.end - place.start) * rate), file.length - from)
        guard rate > 0, wanted > 0, wanted < AVAudioFramePosition(UInt32.max),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(wanted)) else { return [] }
        file.framePosition = from
        guard (try? file.read(into: buffer, frameCount: AVAudioFrameCount(wanted))) != nil,
              let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return [] }
        let length = Int(buffer.frameLength), channelCount = Int(format.channelCount)
        let frame = max(1, Int(rate * frameSeconds))
        var out: [Float] = []
        var i = 0
        while i + frame <= length {
            var sum: Float = 0
            for c in 0..<channelCount {
                var square: Float = 0
                vDSP_measqv(channels[c] + i, 1, &square, vDSP_Length(frame))
                sum += square
            }
            out.append((sum / Float(channelCount)).squareRoot())
            i += frame
        }
        return out
    }

    /// The clip to play for a voice whose speech is somewhere in `places`
    /// of the file at `url`: the place with the most speech in its best
    /// stretch. nil when none of them has any (or the file can't be read).
    static func choose(url: URL, places: [Place]) -> Place? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        var chosen: (place: Place, speech: Int)?
        for place in places {
            guard let found = best(levels: levels(of: file, in: place)) else { continue }
            if chosen == nil || found.speech > chosen!.speech {
                chosen = (Place(start: place.start + Double(found.frames.lowerBound) * frameSeconds,
                                end: place.start + Double(found.frames.upperBound) * frameSeconds), found.speech)
            }
            // Nearly all speech: no need to read the rest.
            if found.speech >= Int(maxSeconds / frameSeconds) * 3 / 4 { break }
        }
        return chosen?.place
    }
}
