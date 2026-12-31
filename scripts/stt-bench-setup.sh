#!/bin/bash
# Builds and downloads what the engines in scripts/stt-bench.engines.json run,
# into ~/Library/Caches/notarie-stt-bench (about 8 GB). Nothing goes into the
# repository or the installed app. Needs Swift, git and uv (for the Hugging
# Face downloader); tinyasr also needs cargo (Rust 1.85 or newer) and ffmpeg.
# Run again to pick up a newer FluidAudio tag:
#
#   bash scripts/stt-bench-setup.sh [whisper] [cohere] [tinyasr]   # default: all
#   FLUIDAUDIO_TAG=v0.18.7 bash scripts/stt-bench-setup.sh cohere
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="$HOME/Library/Caches/notarie-stt-bench"
FLUIDAUDIO_TAG="${FLUIDAUDIO_TAG:-v0.18.7}"
TINYASR_COMMIT="${TINYASR_COMMIT:-c2e03f26442ab2e4b9e14c3919a85eede2f86d84}"
mkdir -p "$CACHE/models"

want() { [ $# -eq 0 ] && return 0; local name="$1"; shift; for arg in "$@"; do [ "$arg" = "$name" ] && return 0; done; return 1; }
targets=("$@")
wants() { [ ${#targets[@]} -eq 0 ] || want "$1" "${targets[@]}"; }

if wants whisper; then
    # A release build of Notarie with the harness flags, kept apart from
    # .build so it can never be signed or installed by make-app.sh.
    (cd "$REPO" && swift build -c release -Xswiftc -DNOTARIE_DEV_HARNESSES --build-path "$CACHE/notarie-build")
fi

if wants cohere; then
    if [ ! -d "$CACHE/FluidAudio/.git" ]; then
        git clone --depth 1 --branch "$FLUIDAUDIO_TAG" https://github.com/FluidInference/FluidAudio.git "$CACHE/FluidAudio"
    else
        (cd "$CACHE/FluidAudio" && git fetch --depth 1 origin tag "$FLUIDAUDIO_TAG" && git checkout -q "$FLUIDAUDIO_TAG")
    fi
    (cd "$CACHE/FluidAudio" && swift build -c release --product fluidaudiocli)
    # The same CLI runs the parakeet-v3 engine, which downloads its own
    # model (about 470 MB) into $CACHE/models on its first run.

    # Only the compiled models the loader picks. The repositories also hold
    # .mlpackage copies and older encoders: all of it is over 20 GB.
    fetch() { # <repo> <variant> <dir>
        uvx --from huggingface_hub hf download "$1" --local-dir "$CACHE/models/$3" \
            --include "$2/cohere_encoder_v3.mlmodelc/*" \
            --include "$2/cohere_decoder_cache_external_v4.mlmodelc/*" \
            --include "$2/cohere_cross_kv.mlmodelc/*" \
            --include "$2/vocab.json"
        rm -rf "$CACHE/models/$3/.cache"
    }
    fetch FluidInference/cohere-transcribe-2.0-nano-coreml q8 cohere-2.0-nano
    fetch FluidInference/cohere-transcribe-2.0-coreml f16 cohere-2.0
fi

if wants tinyasr; then
    # The source and three of its models (English, Arabic, Swedish groups):
    # the whole repository is 2 GB. No dependencies and no build script, so
    # the build needs no network.
    if [ ! -d "$CACHE/tinyasr/.git" ]; then
        git clone --filter=blob:none --no-checkout https://github.com/dkaraush/tinyasr.git "$CACHE/tinyasr"
    fi
    (cd "$CACHE/tinyasr"
     git sparse-checkout set --no-cone '/*' '!/models/*' '!/web/*' '!/benchmark.html' \
         /models/en-es-it-pt.tzf.gz /models/ar.tzf.gz /models/nl-sv-no-da-is-af.tzf.gz \
         /models/silero_vad.onnx.gz /models/tinylid.bin.gz
     git fetch --depth 1 origin "$TINYASR_COMMIT" && git checkout -q "$TINYASR_COMMIT"
     cargo build --release --features c-api --offline
     for packed in models/*.gz; do [ -f "${packed%.gz}" ] || gunzip -k "$packed"; done)
    mkdir -p "$CACHE/tinyasr-cli"
    clang -O2 -I "$CACHE/tinyasr/include" "$REPO/scripts/stt-bench-tinyasr.c" \
        "$CACHE/tinyasr/target/release/libtinyasr.a" -o "$CACHE/tinyasr-cli/tinyasr-cli"
fi

python3 "$REPO/scripts/stt-bench.py" engines
