#!/bin/bash
# The tinyasr engine of scripts/stt-bench.py, for one audio file:
#   stt-bench-tinyasr.sh <audio> <language|auto> <candidates> [beam]
# ffmpeg decodes the file; the recogniser runs with network access denied.
set -euo pipefail
CACHE="$HOME/Library/Caches/notarie-stt-bench"
ffmpeg -nostdin -loglevel error -i "$1" -f f32le -ac 1 -ar 16000 - |
    sandbox-exec -p '(version 1)(allow default)(deny network*)' \
        "$CACHE/tinyasr-cli/tinyasr-cli" "$CACHE/tinyasr/models" "$2" "$3" ${4:+"$4"}
