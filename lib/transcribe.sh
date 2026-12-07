#!/usr/bin/env bash
# Shared transcription backend selection. Sourced by Diane, whisper-dir.sh and whisper-snip.sh.
#
# Model names:
#   cohere-nano   Cohere Transcribe 2 Nano, via transcribe.cpp (default)
#   cohere        Cohere Transcribe 2 (2B), via transcribe.cpp
#   anything else a whisper.cpp ggml model name, e.g. large-v3-turbo

DEFAULT_TRANSCRIBE_MODEL="cohere-nano"

WHISPER_BIN="${WHISPER_BIN:-$HOME/Tools/whisper.cpp/build/bin/whisper-cli}"
WHISPER_MODEL_DIR="${WHISPER_MODEL_DIR:-$HOME/Tools/whisper.cpp/models}"
TRANSCRIBE_BIN="${TRANSCRIBE_BIN:-$HOME/Tools/transcribe.cpp/build/bin/transcribe-cli}"
TRANSCRIBE_MODEL_DIR="${TRANSCRIBE_MODEL_DIR:-$HOME/Tools/transcribe.cpp/models}"
# Cohere models need a language hint or fall back to auto-detect. Field notes are English.
COHERE_LANGUAGE="${COHERE_LANGUAGE:-en}"
COHERE_QUANT="${COHERE_QUANT:-Q8_0}"

is_cohere_model() {
    [ "$1" = "cohere" ] || [ "$1" = "cohere-nano" ]
}

cohere_gguf_path() {
    case "$1" in
        cohere-nano) echo "$TRANSCRIBE_MODEL_DIR/cohere-transcribe-2.0-nano/cohere-transcribe-2.0-nano-$COHERE_QUANT.gguf" ;;
        cohere)      echo "$TRANSCRIBE_MODEL_DIR/cohere-transcribe-2.0/cohere-transcribe-2.0-$COHERE_QUANT.gguf" ;;
    esac
}

# Typical speed in x-realtime on an M1 with Metal, used only for ETA estimates.
model_speed() {
    case "$1" in
        cohere-nano) echo 40 ;;
        cohere)      echo 15 ;;
        *)           echo 8 ;;
    esac
}

# Print an error and return 1 if the backend binary or model file for $1 is missing.
check_transcribe_model() {
    local model="$1"
    if is_cohere_model "$model"; then
        if [ ! -x "$TRANSCRIBE_BIN" ]; then
            echo "Error: transcribe-cli not found at $TRANSCRIBE_BIN"
            return 1
        fi
        local gguf; gguf=$(cohere_gguf_path "$model")
        if [ ! -f "$gguf" ]; then
            echo "Error: model file not found: $gguf"
            return 1
        fi
        return 0
    fi
    if [ ! -f "$WHISPER_BIN" ]; then
        echo "Error: whisper-cli not found at $WHISPER_BIN"
        return 1
    fi
    if [ ! -f "$WHISPER_MODEL_DIR/ggml-${model}.bin" ]; then
        echo "Error: Model '$model' not found. Available models:"
        echo "  cohere-nano"
        echo "  cohere"
        local f
        for f in "$WHISPER_MODEL_DIR"/ggml-*.bin; do
            [ -f "$f" ] && echo "  ${f##*/ggml-}" | sed 's/\.bin$//'
        done
        return 1
    fi
}

# Transcribe any audio file with a Cohere model; print plain text on stdout.
# Usage: cohere_transcribe <model> <audio_file> [runner...]   (runner, e.g. taskpolicy -b, is optional)
cohere_transcribe() {
    local model="$1" audio="$2"; shift 2
    local gguf wav out status
    gguf=$(cohere_gguf_path "$model")
    wav=$(mktemp -t cohere-in).wav
    out=$(mktemp -t cohere-out)
    ffmpeg -y -loglevel error -i "$audio" -ar 16000 -ac 1 "$wav" || { rm -f "$wav" "$out"; return 1; }
    "$@" "$TRANSCRIBE_BIN" -q -l "$COHERE_LANGUAGE" --timestamps none -m "$gguf" -o "$out" "$wav" >/dev/null 2>&1
    status=$?
    [ $status -eq 0 ] && cat "$out"
    rm -f "$wav" "$out"
    return $status
}
