#!/bin/zsh

# Print the opening lines of every per-file transcript in a directory, joined into a
# single output. Enough to decide where each recording belongs without reading every
# transcript in full — the experiment is normally announced in the first few lines.

LINES=5
POSITIONAL=()

usage() {
    echo "Usage: Diane heads [-n <lines>] [dir]"
    echo ""
    echo "Prints the first few lines of each foo.md sidecar next to each audio file,"
    echo "with the file's duration, joined into one output."
    echo ""
    echo "Flags:"
    echo "  -n <lines>   Lines of transcript to show per file (default: 5)"
    echo "  -h           Show this help message"
    echo ""
    echo "Run 'whisper-dir -p <dir>' first to produce the sidecar transcripts."
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -n)  LINES="$2"; shift 2 ;;
        -h)  usage ;;
        -*)  usage ;;
        *)   POSITIONAL+=("$1"); shift ;;
    esac
done

INPUT_DIR="${POSITIONAL[1]:-.}"

if [ ! -d "$INPUT_DIR" ]; then
    echo "Error: '$INPUT_DIR' is not a directory"
    exit 1
fi

fmt_dur() {
    local secs="${1%%.*}"
    if [ -z "$secs" ] || [ "$secs" = "N/A" ]; then
        printf '?'
    else
        printf '%d:%02d' $((secs / 60)) $((secs % 60))
    fi
}

setopt NULL_GLOB
files=("$INPUT_DIR"/*.(aac|aif|aiff|caf|flac|m4a|mp2|mp3|mp4|opus|tta|wav|wma|wv))

if [ ${#files[@]} -eq 0 ]; then
    echo "No audio files in $INPUT_DIR"
    exit 0
fi

total_secs=0
missing=0

for f in "${files[@]}"; do
    base="${f:t}"
    sidecar="${f:r}.md"

    dur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$f" 2>/dev/null)
    [ -n "${dur%%.*}" ] && [ "$dur" != "N/A" ] && total_secs=$((total_secs + ${dur%%.*}))

    printf '## %s  (%s)\n' "$base" "$(fmt_dur "$dur")"

    if [ ! -s "$sidecar" ]; then
        printf '(no transcript yet)\n\n'
        missing=$((missing + 1))
        continue
    fi

    shown=$(grep -v '^[[:space:]]*$' "$sidecar" | head -n "$LINES")
    printf '%s\n' "$shown"

    body_lines=$(grep -c -v '^[[:space:]]*$' "$sidecar")
    [ "$body_lines" -gt "$LINES" ] && printf '[...%d more lines]\n' $((body_lines - LINES))
    printf '\n'
done

printf -- '---\n%d files, %s total audio' ${#files[@]} "$(fmt_dur "$total_secs")"
[ "$missing" -gt 0 ] && printf ', %d without transcripts' "$missing"
printf '\n'
