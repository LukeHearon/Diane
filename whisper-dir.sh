#!/bin/bash

FORMATS="aac aif aiff caf flac m4a mp2 mp3 mp4 opus tta wav wma wv"
# Formats whisper-cli decodes natively (per its --help); everything else in FORMATS gets
# transcoded to wav via ffmpeg first.
NATIVE_FORMATS="flac mp3 ogg wav"

WHISPER_BIN="${WHISPER_BIN:-$HOME/Tools/whisper.cpp/build/bin/whisper-cli}"
MODEL_DIR="${WHISPER_MODEL_DIR:-$HOME/Tools/whisper.cpp/models}"
MODEL="${WHISPER_DEFAULT_MODEL:-large-v3-turbo}"
STRIP_TIMESTAMPS=true
OVERWRITE=false
OUTPUT_FILE=""
MAX_CONTEXT=0
PER_FILE=false

usage() {
    echo "Usage: whisper-dir [options] [input_dir]"
    echo "  -m <model>     Model name (default: large-v3-turbo)"
    echo "  -o <file>      Output file path (default: <input_dir>/transcriptions.md)"
    echo "  input_dir      Directory to transcribe (default: current directory)"
    echo "  -t             Keep timestamps (stripped by default)"
    echo "  -f             Overwrite existing transcripts (skips them by default)"
    echo "  -mc <n>        Max context tokens from previous segment (default: 0, reduces hallucinations)"
    echo "  -p             Per-file mode: write foo.mp3's transcript to foo.md instead of concatenating"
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
MODEL_PATH="$MODEL_DIR/ggml-${MODEL}.bin"

if [ ! -f "$WHISPER_BIN" ]; then
    echo "Error: whisper-cli not found at $WHISPER_BIN"
    exit 1
fi

if ! command -v ffmpeg >/dev/null 2>&1; then
    echo "Error: ffmpeg not found on PATH (needed to decode audio for whisper-cli)"
    exit 1
fi

if [ ! -f "$MODEL_PATH" ]; then
    echo "Error: Model '$MODEL' not found. Available models:"
    for f in "$MODEL_DIR"/ggml-*.bin; do
        [ -f "$f" ] && echo "  ${f##*/ggml-}" | sed 's/\.bin$//'
    done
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

total=$(find "$INPUT_DIR" \( "${FIND_ARGS[@]}" \) -type f | wc -l | tr -d ' ')
count=0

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
            transcript=$("$WHISPER_BIN" -m "$MODEL_PATH" -f "$input" -mc "$MAX_CONTEXT" 2>/dev/null \
                | sed 's/\[[0-9:\.]* --> [0-9:\.]*\][[:space:]]*//' \
                | sed '/^[[:space:]]*[\[\(*]/d')
        else
            transcript=$("$WHISPER_BIN" -m "$MODEL_PATH" -f "$input" -mc "$MAX_CONTEXT" 2>/dev/null \
                | sed '/^[[:space:]]*[\[\(*]/d')
        fi

        [ -n "$wavtmp" ] && rm -f "$wavtmp"
    fi

    if [ "$PER_FILE" = true ]; then
        printf '%s\n' "$transcript" > "$dest"
    else
        printf '# %s\n\n%s\n\n---\n\n' "$relpath" "$transcript" >> "$OUTPUT_FILE"
    fi
done < <(find "$INPUT_DIR" \( "${FIND_ARGS[@]}" \) -type f | sort)

if [ "$PER_FILE" = true ]; then
    echo "Done. Wrote one .md file per input, alongside each source file."
else
    echo "Done. Output: $OUTPUT_FILE"
fi