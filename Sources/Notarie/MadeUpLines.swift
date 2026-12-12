//
// Drops lines Whisper made up, judged against where the speaker detection
// heard someone talk. Works in any language, unlike the phrase list in
// TranscriptBuilder, which stays as a backstop for single invented lines.
//
// Whisper was trained partly on subtitle files. On silence, music or
// noise, and sometimes on speech it can't make out, it writes what those
// files contain instead: credits ("ترجمة نانسي قنقر"), "music",
// "subscribe to the channel", or one line over and over. Two rules, tuned
// with `--hallucination-check` on two noisy Arabic voice memos (made-up
// lines) and two English meetings (none flagged):
//
// 1. A long line with almost no text for the speech under it: at least
//    `longLineSeconds` long, at least `minSpeechSeconds` of detected speech
//    inside it, and fewer than `minCharactersPerSpeechSecond` letters and
//    digits per second of that speech. Measured: real English lines 3.7+,
//    made-up ones 0.2–2.2. Characters, not words, so a language written
//    without spaces isn't read as one word. Speech was there but Whisper
//    wrote a caption instead; the words of that stretch are lost either way.
// 2. A line with no speech under it (less than `maxSilentShare` of its
//    span) that is also a repeat: the same text as one of the stream's
//    previous `repeatLookback` lines, or decoded in a window Whisper itself
//    scored as repetitive (compression ratio above `maxWindowCompression`,
//    Whisper's own failure threshold). No speech alone is not enough: the
//    detection misses short replies ("Okay.", "Sorry.") that are real.
//
// Only for local transcriptions (the cloud model fails differently) and
// only for a stream that was diarized, since the turns are the evidence.
// A diarization that found no speech at all still judges: then every line
// is on silence and only the repeats go. Text is read as the transcript
// shows it (`TranscriptBuilder.cleanText`), so an invented "SPEAKER 1:"
// prefix neither counts as text nor keeps a stream from looking empty.
// The mic on a call isn't diarized, so its lines are never judged here.
// Never empties a stream: if every line would go, all are kept.
//

import Foundation

enum MadeUpLines {
    static let longLineSeconds: Float = 10
    static let minSpeechSeconds: Float = 3
    static let minCharactersPerSpeechSecond: Float = 2.5
    static let maxSilentShare: Float = 0.2
    static let maxWindowCompression: Float = 2.4
    static let repeatLookback = 6

    enum Reason: String, Sendable {
        case longAndSparse = "long line, little text"
        case silentRepeat = "no speech, repeated"
    }

    /// Why `segment` would be dropped, or nil to keep it. `previous` is the
    /// normalised text of the stream's earlier lines, oldest first.
    static func reason(for segment: STTSegment, language: String, speech turns: [SpeakerTurn], previous: [String]) -> Reason? {
        let length = segment.end - segment.start
        guard length > 0 else { return nil }
        let text = TranscriptBuilder.cleanText(segment.text, language: language)
        let speech = speechSeconds(from: segment.start, to: segment.end, in: turns)
        if length >= longLineSeconds, speech >= minSpeechSeconds {
            let characters = Float(text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count)
            if characters / speech < minCharactersPerSpeechSecond { return .longAndSparse }
        }
        if speech / length < maxSilentShare {
            let repetitiveWindow = (segment.windowCompression ?? 0) > maxWindowCompression
            let key = normalized(text)
            let repeated = !key.isEmpty && previous.suffix(repeatLookback).contains(key)
            if repetitiveWindow || repeated { return .silentRepeat }
        }
        return nil
    }

    /// The stream without its made-up lines, and how many went. Every
    /// result is kept (with fewer segments), so window languages stay put.
    static func filter(_ results: [STTResult], speech turns: [SpeakerTurn]) -> (results: [STTResult], dropped: Int) {
        var previous: [String] = []
        var dropped = 0
        var kept: [STTResult] = []
        for result in results {
            var segments: [STTSegment] = []
            for segment in result.segments {
                let text = TranscriptBuilder.cleanText(segment.text, language: result.language)
                if text.isEmpty {
                    segments.append(segment)
                    continue
                }
                if reason(for: segment, language: result.language, speech: turns, previous: previous) != nil {
                    dropped += 1
                } else {
                    segments.append(segment)
                }
                // Judged lines count as earlier text either way, so a run of
                // three made-up copies loses all three, not every other one.
                previous.append(normalized(text))
            }
            kept.append(STTResult(segments: segments, language: result.language))
        }
        let content = kept.contains { result in
            result.segments.contains { !TranscriptBuilder.cleanText($0.text, language: result.language).isEmpty }
        }
        if dropped > 0, !content { return (results, 0) }
        return (kept, dropped)
    }

    /// Seconds of [start, end] covered by at least one turn (overlapping
    /// turns of two speakers count once).
    static func speechSeconds(from start: Float, to end: Float, in turns: [SpeakerTurn]) -> Float {
        let spans = turns
            .map { (max(start, $0.start), min(end, $0.end)) }
            .filter { $0.1 > $0.0 }
            .sorted { $0.0 < $1.0 }
        var total: Float = 0
        var current: (Float, Float)?
        for span in spans {
            if let c = current, span.0 <= c.1 {
                current = (c.0, max(c.1, span.1))
            } else {
                if let c = current { total += c.1 - c.0 }
                current = span
            }
        }
        if let c = current { total += c.1 - c.0 }
        return total
    }

    static func normalized(_ text: String) -> String {
        text.lowercased()
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || CharacterSet.whitespaces.contains($0) }
            .map(String.init).joined()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
