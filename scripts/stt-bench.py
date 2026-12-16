#!/usr/bin/env python3
"""
Compare speech-to-text models on the same audio.

An engine is a command line that prints a transcript (scripts/stt-bench.engines.json),
so a new model needs one entry there and no code. Python 3 standard library only.

  python3 scripts/stt-bench.py fleurs ar_eg 20 <clips-dir>      # public clips with references
  python3 scripts/stt-bench.py level <clips-dir>                # bring quiet wav files up to a -3 dB peak
  python3 scripts/stt-bench.py run <clips-dir> --out <dir> [--engines a,b] [--baseline a]
  python3 scripts/stt-bench.py engines                          # what is defined, what is missing

A clips directory holds audio files (wav, m4a, caf, flac, mp3). Beside one,
`<name>.txt` is what was really said (then the error rate is measured) and
`<name>.lang` its language code (else every engine detects it).

`fleurs` levels its clips (ffmpeg) unless --raw: some are so quiet that Notarie's
speech floor skips them, which would measure the floor and not the model.

`run` keeps each engine's text in <out>/<engine>/<clip>.txt and skips what is
already there, so adding an engine later runs only that one (--force redoes).
It writes <out>/report.md and <out>/results.json. Without a reference a clip
is scored against the baseline engine's text: that is disagreement, not error.

Recordings of real meetings and their reports are private: keep the clips and
the output directory outside the repository.

Scores are word error rate (WER) and character error rate (CER) after
normalising both sides: case, punctuation, Arabic vowel marks, tatweel and
alef/hamza forms are ignored. Digits against spelled-out numbers still count
as errors. Seconds are wall clock for the whole command, model load included.
"""

import argparse
import json
import os
import re
import subprocess
import sys
import time
import unicodedata
import urllib.request
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
CACHE = Path.home() / "Library/Caches/notarie-stt-bench"
ENGINES_FILE = Path(__file__).with_name("stt-bench.engines.json")
AUDIO = {".wav", ".m4a", ".caf", ".flac", ".mp3", ".mp4", ".aiff"}


# ---- text

ARABIC_MARKS = re.compile("[ؐ-ًؚ-ٰٟۖ-ۭـ]")
ALEF = str.maketrans({"أ": "ا", "إ": "ا", "آ": "ا", "ٱ": "ا", "ى": "ي", "ؤ": "و", "ئ": "ي"})


def normalise(text):
    """Words to compare: no case, punctuation, Arabic vowel marks or hamza seats."""
    text = unicodedata.normalize("NFKC", text).lower()
    text = ARABIC_MARKS.sub("", text).translate(ALEF)
    kept = []
    for ch in text:
        category = unicodedata.category(ch)
        if category[0] in "LN" or category == "Mn":
            kept.append(ch)
        elif ch in "'’" and kept and kept[-1] != " ":
            continue  # don't → dont, on both sides
        else:
            kept.append(" ")
    return "".join(kept).split()


def edits(reference, hypothesis):
    """Levenshtein distance between two sequences."""
    previous = list(range(len(hypothesis) + 1))
    for i, r in enumerate(reference, 1):
        current = [i]
        for j, h in enumerate(hypothesis, 1):
            current.append(min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (r != h)))
        previous = current
    return previous[-1]


def score(reference, hypothesis):
    ref, hyp = normalise(reference), normalise(hypothesis)
    ref_chars, hyp_chars = "".join(ref), "".join(hyp)
    return {
        "ref_words": len(ref),
        "word_edits": edits(ref, hyp),
        "ref_chars": len(ref_chars),
        "char_edits": edits(ref_chars, hyp_chars) if len(ref_chars) * len(hyp_chars) < 40_000_000 else None,
    }


def percent(edit_count, total):
    return None if not total or edit_count is None else 100.0 * edit_count / total


# ---- engines

def load_engines():
    engines = json.loads(ENGINES_FILE.read_text())
    return {name: spec for name, spec in engines.items() if not name.startswith("_")}


def fill(value, variables):
    for key, replacement in variables.items():
        value = value.replace("{" + key + "}", replacement)
    return value


def missing(spec):
    """Files an engine needs that are not there (its `needs` list)."""
    variables = {"repo": str(REPO), "cache": str(CACHE)}
    return [p for p in (fill(n, variables) for n in spec.get("needs", [])) if not Path(p).exists()]


def transcribe(spec, audio, language, candidates):
    variables = {
        "repo": str(REPO), "cache": str(CACHE), "audio": str(audio),
        "language": language or "auto",
        "languages": language or candidates,
    }
    command = [fill(part, variables) for part in spec["cmd"]]
    env = dict(os.environ)
    env.update({key: fill(value, variables) for key, value in spec.get("env", {}).items()})
    started = time.monotonic()
    done = subprocess.run(command, env=env, capture_output=True, text=True)
    seconds = time.monotonic() - started
    if done.returncode != 0:
        raise RuntimeError(f"exit {done.returncode}: {(done.stderr or done.stdout).strip()[-600:]}")
    lines = done.stdout.splitlines()
    if "text_line" in spec:  # only the lines that match; group 1 is the text
        pattern = re.compile(spec["text_line"])
        lines = [m.group(1) for m in map(pattern.match, lines) if m]
    if "skip_line" in spec:
        pattern = re.compile(spec["skip_line"])
        lines = [line for line in lines if not pattern.search(line)]
    if "strip" in spec:  # what the engine prints inside the text, such as Whisper's <|tokens|>
        pattern = re.compile(spec["strip"])
        lines = [pattern.sub(" ", line) for line in lines]
    return "\n".join(line.strip() for line in lines if line.strip()), seconds


def audio_seconds(path):
    try:
        out = subprocess.run(["afinfo", str(path)], capture_output=True, text=True).stdout
        return float(re.search(r"estimated duration: ([\d.]+)", out).group(1))
    except (AttributeError, OSError, ValueError):
        return None


# ---- commands

def command_engines(_):
    for name, spec in load_engines().items():
        gone = missing(spec)
        print(f"{name:24} {'ready' if not gone else 'MISSING ' + ', '.join(gone)}")
        print(f"{'':24} {spec.get('about', '')}")


def level(path, peak=-3.0):
    """Plain gain so the loudest sample sits at `peak` dBFS. FLEURS clips go down to
    -48 dB mean, under the floor Notarie takes for speech, and it skips them."""
    probe = subprocess.run(["ffmpeg", "-hide_banner", "-i", str(path), "-af", "volumedetect", "-f", "null", "-"],
                           capture_output=True, text=True).stderr
    found = re.search(r"max_volume: (-?[\d.]+) dB", probe)
    if not found:
        raise RuntimeError(f"no level for {path}")
    gain = peak - float(found.group(1))
    if abs(gain) < 0.5:
        return
    levelled = path.with_name(path.stem + ".levelled" + path.suffix)
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", str(path),
                    "-af", f"volume={gain:.1f}dB", str(levelled)], check=True)
    levelled.replace(path)


def command_level(args):
    clips = sorted(p for p in Path(args.dir).iterdir() if p.suffix.lower() == ".wav")
    for clip in clips:
        level(clip)
    print(f"{len(clips)} wav files levelled in {args.dir}")


def command_fleurs(args):
    """Clips with references from FLEURS (Google, CC BY 4.0), from the copy FluidAudio's benchmarks use."""
    out = Path(args.dir)
    out.mkdir(parents=True, exist_ok=True)
    language = args.config.split("_")[0]
    language = {"cmn": "zh", "arb": "ar"}.get(language, language)
    base = f"https://huggingface.co/datasets/{args.dataset}/resolve/main/{args.config}"
    with urllib.request.urlopen(f"{base}/{args.config}.trans.txt", timeout=60) as response:
        lines = response.read().decode().splitlines()
    wanted = [line.split(" ", 1) for line in lines if " " in line][args.offset:args.offset + args.count]
    for stem, text in wanted:
        with urllib.request.urlopen(f"{base}/{stem}.wav", timeout=120) as audio:
            (out / f"{stem}.wav").write_bytes(audio.read())
        if not args.raw:
            level(out / f"{stem}.wav")
        (out / f"{stem}.txt").write_text(text.strip() + "\n")
        (out / f"{stem}.lang").write_text(language + "\n")
    print(f"{len(wanted)} clips of {args.config} in {out}")


def command_run(args):
    engines = load_engines()
    names = args.engines.split(",") if args.engines else list(engines)
    for name in names:
        if name not in engines:
            sys.exit(f"no engine '{name}' in {ENGINES_FILE.name}; known: {', '.join(engines)}")
        if missing(engines[name]):
            sys.exit(f"engine '{name}' is missing {', '.join(missing(engines[name]))}")
    baseline = args.baseline or names[0]
    clips = sorted(p for p in Path(args.clips).iterdir() if p.suffix.lower() in AUDIO)
    if not clips:
        sys.exit(f"no audio in {args.clips}")
    out = Path(args.out)
    timings_file = out / "timings.json"
    timings = json.loads(timings_file.read_text()) if timings_file.exists() else {}

    results = []
    for clip in clips:
        sidecar = clip.with_suffix(".lang")
        language = sidecar.read_text().strip() if sidecar.exists() else None
        reference_file = clip.with_suffix(".txt")
        entry = {"clip": clip.name, "language": language, "seconds": audio_seconds(clip),
                 "reference": reference_file.read_text().strip() if reference_file.exists() else None,
                 "engines": {}}
        for name in names:
            text_file = out / name / (clip.stem + ".txt")
            text_file.parent.mkdir(parents=True, exist_ok=True)
            key = f"{name}/{clip.name}"
            if args.force or not text_file.exists():
                print(f"{name}: {clip.name} …", end="", flush=True)
                try:
                    text, seconds = transcribe(engines[name], clip, language, args.languages)
                except RuntimeError as error:
                    print(f" FAILED {error}")
                    entry["engines"][name] = {"error": str(error)}
                    continue
                text_file.write_text(text + "\n")
                timings[key] = seconds
                timings_file.write_text(json.dumps(timings, indent=1))
                print(f" {seconds:.1f} s")
            entry["engines"][name] = {"text": text_file.read_text().strip(), "wall_seconds": timings.get(key)}
        results.append(entry)

    for entry in results:
        against = entry["reference"]
        entry["scored_against"] = "reference" if against is not None else baseline
        if against is None:
            against = entry["engines"].get(baseline, {}).get("text")
        for name, result in entry["engines"].items():
            if "text" in result and against is not None:
                result.update(score(against, result["text"]))

    (out / "results.json").write_text(json.dumps(results, ensure_ascii=False, indent=1))
    (out / "report.md").write_text(report(results, names, baseline))
    print(f"\n{out / 'report.md'}\n")
    print(summary_table(results, names, baseline))


def groups(results):
    """Clips that are scored the same way together: by language, references apart from none."""
    found = {}
    for entry in results:
        key = (entry["language"] or "auto", entry["scored_against"] == "reference")
        found.setdefault(key, []).append(entry)
    return found


def summary_table(results, names, baseline):
    lines = ["| clips | scored against | engine | WER | CER | audio | wall time | speed |",
             "|---|---|---|---|---|---|---|---|"]
    for (language, has_reference), entries in sorted(groups(results).items()):
        for name in names:
            done = [e["engines"][name] for e in entries if "word_edits" in e["engines"].get(name, {})]
            failed = sum(1 for e in entries if "error" in e["engines"].get(name, {}))
            wer = percent(sum(d["word_edits"] for d in done), sum(d["ref_words"] for d in done))
            with_chars = [d for d in done if d["char_edits"] is not None]
            cer = percent(sum(d["char_edits"] for d in with_chars), sum(d["ref_chars"] for d in with_chars))
            timed = [(e["seconds"], e["engines"][name]["wall_seconds"]) for e in entries
                     if e["seconds"] and e["engines"].get(name, {}).get("wall_seconds")]
            audio, wall = sum(t[0] for t in timed), sum(t[1] for t in timed)
            same = not has_reference and name == baseline
            lines.append("| {} {}{} | {} | {} | {} | {} | {} | {} | {} |".format(
                len(entries), language, f" ({failed} failed)" if failed else "",
                "reference" if has_reference else f"{baseline} (disagreement)", name,
                "—" if same or wer is None else f"{wer:.1f} %",
                "—" if same or cer is None else f"{cer:.1f} %",
                f"{audio:.0f} s" if timed else "—", f"{wall:.0f} s" if timed else "—",
                f"{audio / wall:.1f}× realtime" if timed and wall else "—"))
    return "\n".join(lines)


def report(results, names, baseline):
    parts = ["# Speech-to-text comparison", "",
             "WER and CER after normalising (case, punctuation and Arabic vowel marks ignored). "
             "Wall time is the whole command, model load included, so short clips understate speed. "
             "Where a clip has no reference the score is disagreement with the baseline, not error.", "",
             summary_table(results, names, baseline), ""]
    for entry in results:
        parts += [f"## {entry['clip']}", "",
                  f"Language: {entry['language'] or 'detected'}. Scored against: {entry['scored_against']}.", ""]
        if entry["reference"] is not None:
            parts += ["**reference**", "", entry["reference"], ""]
        for name in names:
            result = entry["engines"].get(name, {})
            if "error" in result:
                parts += [f"**{name}** failed: {result['error']}", ""]
                continue
            wer = percent(result.get("word_edits"), result.get("ref_words"))
            head = f"**{name}**" + (f" (WER {wer:.1f} %)" if wer is not None else "")
            parts += [head, "", result.get("text", ""), ""]
    return "\n".join(parts)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("engines").set_defaults(run=command_engines)
    fleurs = commands.add_parser("fleurs")
    fleurs.add_argument("config", help="FLEURS language, such as en_us, ar_eg, sv_se")
    fleurs.add_argument("count", type=int)
    fleurs.add_argument("dir")
    fleurs.add_argument("--offset", type=int, default=0)
    fleurs.add_argument("--dataset", default="FluidInference/fleurs-full")
    fleurs.add_argument("--raw", action="store_true", help="keep the clips' own level (needs no ffmpeg)")
    fleurs.set_defaults(run=command_fleurs)
    levelling = commands.add_parser("level")
    levelling.add_argument("dir")
    levelling.set_defaults(run=command_level)
    run = commands.add_parser("run")
    run.add_argument("clips")
    run.add_argument("--out", required=True)
    run.add_argument("--engines", help="comma separated; default all")
    run.add_argument("--baseline", help="engine that clips without a reference are compared with; default the first")
    run.add_argument("--languages", default="en,sv,ar",
                     help="candidates for engines that detect among a list, for clips without a .lang")
    run.add_argument("--force", action="store_true", help="transcribe again even when the text is there")
    run.set_defaults(run=command_run)
    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
