#!/bin/bash
# Builds and downloads what the engines in scripts/stt-bench.engines.json run,
# into ~/Library/Caches/notarie-stt-bench (about 8 GB). Nothing goes into the
# repository or the installed app. Needs Swift, git and uv (for the Hugging
# Face downloader). Run again to pick up a newer FluidAudio tag:
#
#   bash scripts/stt-bench-setup.sh [whisper] [cohere]      # default: both
#   FLUIDAUDIO_TAG=v0.18.7 bash scripts/stt-bench-setup.sh cohere
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="$HOME/Library/Caches/notarie-stt-bench"
FLUIDAUDIO_TAG="${FLUIDAUDIO_TAG:-v0.18.7}"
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

python3 "$REPO/scripts/stt-bench.py" engines
