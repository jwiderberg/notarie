import Foundation
import Testing
@testable import Notarie

/// Invite titles, notes and speech on their way into transcript.md: the
/// frontmatter reads back as the same strings, and nothing in the body
/// loads anything in a notes app.
@Suite("MarkdownSafe")
struct MarkdownSafeTests {
    @Test("an ordinary title stays plain")
    func plainTitles() {
        for title in ["Weekly sync", "Q3 planning", "Anna / Bob", "Möte om budget", "Sync - ok"] {
            #expect(MarkdownSafe.yamlString(title) == title)
        }
    }

    @Test("titles a YAML parser would read as something else are quoted")
    func ambiguousTitlesAreQuoted() {
        for title in ["null", "Null", "~", "true", "False", "yes", "NO", "on", "off", "y", "n",
                      "2026-12-04", "12:30", "42", "3.14", "1e3", "+1", "+.5", "+.inf", ".5", ".inf", "-.nan", "0x1F",
                      "? question", "% directive", "@handle", "`code`", "'single", ", comma",
                      " leading space", "trailing space ", "", "a: b", "tag #1"] {
            #expect(MarkdownSafe.yamlString(title).hasPrefix("\""), "\(title) should be quoted")
        }
    }

    @Test("quoted values escape quotes, backslashes and control characters")
    func escapes() {
        #expect(MarkdownSafe.yamlString("Say \"hi\" \\ bye") == "\"Say \\\"hi\\\" \\\\ bye\"")
        #expect(MarkdownSafe.yamlString("one\ntwo\tthree") == "\"one\\ntwo\\tthree\"")
        #expect(MarkdownSafe.yamlString("bell\u{07}") == "\"bell\\u0007\"")
        #expect(MarkdownSafe.yamlString("line\u{2028}sep") == "\"line\\u2028sep\"")
    }

    @Test("HTML and images are shown as text, other Markdown is left alone")
    func inert() {
        #expect(MarkdownSafe.inert("![status](https://attacker.example/u)") == "!\\[status](https://attacker.example/u)")
        #expect(MarkdownSafe.inert("<img src=\"https://x.example/p.png\">") == "&lt;img src=\"https://x.example/p.png\">")
        #expect(MarkdownSafe.inert("Plan: 1 > 0, [link](https://a.example) and *stress*") == "Plan: 1 > 0, [link](https://a.example) and *stress*")
    }

    @Test("a hostile invite title can neither break the frontmatter nor load an image")
    func hostileTitleInTranscript() {
        let meta = RecordingMeta(title: "true", started_at: Date(timeIntervalSince1970: 0), device: "mac", client_version: "1")
        let out = TranscriptBuilder.build(meta: meta, micResults: [], systemResults: []).markdown
        #expect(out.contains("\ntitle: \"true\"\n"))

        let image = RecordingMeta(title: "![x](https://attacker.example/open)", started_at: Date(timeIntervalSince1970: 0),
                                  device: "mac", client_version: "1")
        let body = TranscriptBuilder.build(meta: image, micResults: [], systemResults: []).markdown
        #expect(body.contains("\n# !\\[x](https://attacker.example/open)\n"))
        #expect(!body.contains("\n# ![x]"))
    }

    @Test("speech and invite notes are inert too")
    func speechAndNotes() {
        let meta = RecordingMeta(title: "Sync", started_at: Date(timeIntervalSince1970: 0), device: "mac", client_version: "1")
        let system = [STTResult(segments: [STTSegment(start: 0, end: 2, text: "Look at <b>this</b>.", speaker: nil)], language: "en")]
        let out = TranscriptBuilder.build(meta: meta, micResults: [], systemResults: system).markdown
        #expect(!out.contains("<b>"))

        var withNotes = meta
        withNotes.calendar_notes = "Join: ![pixel](https://t.example/p)"
        let applied = MeetingDetails.apply(to: out, meta: withNotes)
        #expect(applied.contains("> Join: !\\[pixel](https://t.example/p)"))
    }
}
