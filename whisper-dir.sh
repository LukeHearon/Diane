#!/bin/bash

FORMATS="aac aif aiff caf flac m4a mp2 mp3 mp4 opus tta wav wma wv"
# Formats whisper-cli decodes natively (per its --help); everything else in FORMATS gets
# transcoded to wav via ffmpeg first.
NATIVE_FORMATS="flac mp3 ogg wav"

# Resolve symlinks so lib/ is found when this script is linked onto PATH.
_src="${BASH_SOURCE[0]}"
while [ -L "$_src" ]; do
    _d="$(cd "$(dirname "$_src")" && pwd)"; _src="$(readlink "$_src")"
    [[ "$_src" != /* ]] && _src="$_d/$_src"
done
# shellcheck source=lib/transcribe.sh
source "$(cd "$(dirname "$_src")" && pwd)/lib/transcribe.sh"

MODEL="${WHISPER_DEFAULT_MODEL:-$DEFAULT_TRANSCRIBE_MODEL}"
STRIP_TIMESTAMPS=true
OVERWRITE=false
OUTPUT_FILE=""
MAX_CONTEXT=0
PER_FILE=false
LOW_PRIORITY=false
# SPEED (x-realtime) is only used to print an ETA. It is set per model after argument
# parsing; override with WHISPER_SPEED if your machine differs.

usage() {
    echo "Usage: whisper-dir [options] [input_dir]"
    echo "  -m <model>     Model: cohere-nano (default), cohere, or a whisper.cpp model name (e.g. large-v3-turbo)"
    echo "  -o <file>      Output file path (default: <input_dir>/transcriptions.md)"
    echo "  input_dir      Directory to transcribe (default: current directory)"
    echo "  -t             Keep timestamps (stripped by default; whisper models only)"
    echo "  -f             Overwrite existing transcripts (skips them by default)"
    echo "  -mc <n>        Max context tokens from previous segment (whisper models only; default: 0, reduces hallucinations)"
    echo "  -p             Per-file mode: write foo.mp3's transcript to foo.md instead of concatenating"
    echo "  -n             Low priority: run at background QoS (efficiency cores), so it"
    echo "                 stays out of the way of foreground work. Slower."
    exit 1
}

POSITIONAL=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        -m)  MODEL="$2";       shift 2 ;;
        -o)  OUTPUT_FILE="$2"; shift 2 ;;
        -mc) MAX_CONTEXT="$2"; shift 2 ;;
        -t)  STRIP_TIMESTAMPS=false; shift ;;
        -f)  OVERWRITE=true;   shift ;;
        -p)  PER_FILE=true;    shift ;;
        -n)  LOW_PRIORITY=true; shift ;;
        -*)  usage ;;
        *)   POSITIONAL+=("$1"); shift ;;
    esac
done

INPUT_DIR="${POSITIONAL[0]:-.}"

if [ ! -d "$INPUT_DIR" ]; then
    echo "Error: '$INPUT_DIR' is not a directory"
    exit 1
fi

if [ "$PER_FILE" = true ] && [ -n "$OUTPUT_FILE" ]; then
    echo "Error: -o is not compatible with -p (per-file mode)"
    exit 1
fi

OUTPUT_FILE="${OUTPUT_FILE:-$INPUT_DIR/transcriptions.md}"
MODEL_PATH="$WHISPER_MODEL_DIR/ggml-${MODEL}.bin"
SPEED="${WHISPER_SPEED:-$(model_speed "$MODEL")}"
USE_COHERE=false
is_cohere_model "$MODEL" && USE_COHERE=true

check_transcribe_model "$MODEL" || exit 1
if [ "$USE_COHERE" = true ] && [ "$STRIP_TIMESTAMPS" = false ]; then
    echo "Warning: -t (timestamps) is only supported for whisper models; ignoring."
    STRIP_TIMESTAMPS=true
fi

if ! command -v ffmpeg >/dev/null 2>&1; then
    echo "Error: ffmpeg not found on PATH (needed to decode audio)"
    exit 1
fi

if [ "$PER_FILE" = false ] && [ "$OVERWRITE" = true ]; then
    > "$OUTPUT_FILE"
fi

FIND_ARGS=()
for ext in $FORMATS; do
    FIND_ARGS+=(-o -name "*.$ext")
done
# Build find expression: remove the leading -o
FIND_ARGS=("${FIND_ARGS[@]:1}")

total=$(find "$INPUT_DIR" \( "${FIND_ARGS[@]}" \) -type f ! -name '._*' | wc -l | tr -d ' ')
count=0

WHISPER_RUN=()
if [ "$LOW_PRIORITY" = true ]; then
    if command -v taskpolicy >/dev/null 2>&1; then
        WHISPER_RUN=(taskpolicy -b)
    else
        echo "Warning: taskpolicy not found; running at normal priority."
    fi
fi

# Estimate up front. File count is a poor proxy for how long this takes — a folder of
# 30 clips can finish before a single long one does — so sum the actual audio duration.
pending_secs=0
while IFS= read -r f; do
    [ -f "$f" ] || continue
    if [ "$PER_FILE" = true ]; then
        [ "$OVERWRITE" = false ] && [ -s "${f%.*}.md" ] && continue
    else
        [ -s "${f%.*}.md" ] && continue
        [ "$OVERWRITE" = false ] && [ -f "$OUTPUT_FILE" ] \
            && grep -qF "# ${f#$INPUT_DIR/}" "$OUTPUT_FILE" && continue
    fi
    d=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$f" 2>/dev/null)
    d="${d%%.*}"
    [ -n "$d" ] && pending_secs=$((pending_secs + d))
done < <(find "$INPUT_DIR" \( "${FIND_ARGS[@]}" \) -type f ! -name '._*' | sort)

if [ "$pending_secs" -gt 0 ]; then
    eta=$(awk -v s="$pending_secs" -v r="$SPEED" 'BEGIN{printf "%d", s/r}')
    printf 'To transcribe: %d:%02d of audio — ETA ~%d:%02d%s\n' \
        $((pending_secs / 60)) $((pending_secs % 60)) \
        $((eta / 60)) $((eta % 60)) \
        "$([ "$LOW_PRIORITY" = true ] && echo ' (longer at low priority)')"
fi

while IFS= read -r f; do
    [ -f "$f" ] || continue
    count=$((count + 1))
    relpath="${f#$INPUT_DIR/}"

    if [ "$PER_FILE" = true ]; then
        dest="${f%.*}.md"
        if [ "$OVERWRITE" = false ] && [ -s "$dest" ]; then
            echo "[$count/$total] Skipping (already transcribed): $relpath"
            continue
        fi
    else
        if [ "$OVERWRITE" = false ] && [ -f "$OUTPUT_FILE" ] && grep -qF "# $relpath" "$OUTPUT_FILE"; then
            echo "[$count/$total] Skipping (already transcribed): $relpath"
            continue
        fi
    fi
    sidecar="${f%.*}.md"
    if [ "$PER_FILE" = false ] && [ -s "$sidecar" ]; then
        echo "[$count/$total] Reusing existing transcript: $relpath"
        transcript=$(cat "$sidecar")
    else
        echo "[$count/$total] Transcribing: $relpath"

        if [ "$USE_COHERE" = true ]; then
            transcript=$(cohere_transcribe "$MODEL" "$f" "${WHISPER_RUN[@]}")
        else
            ext=$(printf '%s' "${f##*.}" | tr '[:upper:]' '[:lower:]')
            wavtmp=""
            input="$f"
            is_native=false
            for nf in $NATIVE_FORMATS; do
                [ "$ext" = "$nf" ] && is_native=true && break
            done
            if [ "$is_native" = false ]; then
                wavtmp=$(mktemp -t whisper-dir).wav
                ffmpeg -y -loglevel error -i "$f" -ar 16000 -ac 1 "$wavtmp"
                input="$wavtmp"
            fi

            if [ "$STRIP_TIMESTAMPS" = true ]; then
                transcript=$("${WHISPER_RUN[@]}" "$WHISPER_BIN" -m "$MODEL_PATH" -f "$input" -mc "$MAX_CONTEXT" 2>/dev/null \
                    | sed 's/\[[0-9:\.]* --> [0-9:\.]*\][[:space:]]*//' \
                    | sed '/^[[:space:]]*[\[\(*]/d')
            else
                transcript=$("${WHISPER_RUN[@]}" "$WHISPER_BIN" -m "$MODEL_PATH" -f "$input" -mc "$MAX_CONTEXT" 2>/dev/null \
                    | sed '/^[[:space:]]*[\[\(*]/d')
            fi

            [ -n "$wavtmp" ] && rm -f "$wavtmp"
        fi
    fi

    if [ "$PER_FILE" = true ]; then
        printf '%s\n' "$transcript" > "$dest"
    else
        printf '# %s\n\n%s\n\n---\n\n' "$relpath" "$transcript" >> "$OUTPUT_FILE"
    fi
done < <(find "$INPUT_DIR" \( "${FIND_ARGS[@]}" \) -type f ! -name '._*' | sort)

if [ "$PER_FILE" = true ]; then
    echo "Done. Wrote one .md file per input, alongside each source file."
else
    echo "Done. Output: $OUTPUT_FILE"
fi