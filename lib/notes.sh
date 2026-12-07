#!/bin/zsh

DIANE_DIR="$(dirname "$0")/.."
CURRENT_DIR="$(pwd)"

TRANSCRIPT_FILE="$CURRENT_DIR/transcriptions.md"
NOTES_FILE="$CURRENT_DIR/notes.md"

DELETE_TRANSCRIPTIONS=false
OVERWRITE=false
ALL_MODE=false

usage() {
    echo "Usage: Diane notes [flags] [message]"
    echo ""
    echo "Transcribes audio files in the current directory and organizes them into notes.md."
    echo ""
    echo "Flags:"
    echo "  -m <model>   Claude model to use (default: sonnet)"
    echo "               Aliases: sonnet, opus, haiku"
    echo "               Full IDs: claude-sonnet-4-6, claude-opus-4-7, etc."
    echo "  -e <level>   Thinking effort: low, medium, high, xhigh, max (default: medium)"
    echo "  -w <model>   Whisper model to use (default: cohere-nano; or cohere, or a whisper.cpp model)"
    echo "               Examples: tiny.en, base.en, small.en, medium.en, large-v3"
    echo "  -mc <n>      Max context tokens from previous segment (default: 0, reduces hallucinations)"
    echo "  -o <path>    Output file path (default: notes.md in current directory)"
    echo "  -d           Delete transcriptions.md after notes.md is written"
    echo "  -f           Overwrite an existing notes.md (errors by default)"
    echo "  -a           All mode: recurse from the current directory and run in every"
    echo "               folder that has audio files but no notes.md yet."
    echo "  -v           Verbose: print Claude's thinking after run completes (requires jq)"
    echo "  -h           Show this help message"
    echo ""
    echo "Arguments:"
    echo "  message  Optional message passed directly to Diane (overrides everything else)"
    echo ""
    echo "Examples:"
    echo "  Diane notes"
    echo "  Diane notes -a"
    echo "  Diane notes \"This is a one-off recording — write it up as a numbered protocol\""
    echo "  Diane notes -e high"
    echo "  Diane notes -m opus -e high \"Focus on the weather data\""
    echo "  Diane notes -w large-v3 \"Speaker has a strong accent\""
    echo "  Diane notes -d"
    echo "  Diane notes -f"
    exit 0
}

POSITIONAL=()
FORWARD=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        -o)  NOTES_FILE="$2";            FORWARD+=("$1" "$2"); shift 2 ;;
        -d)  DELETE_TRANSCRIPTIONS=true; FORWARD+=("$1");      shift ;;
        -f)  OVERWRITE=true;             FORWARD+=("$1");      shift ;;
        -v)  DIANE_VERBOSE=true;         FORWARD+=("$1");      shift ;;
        -a)  ALL_MODE=true;                                    shift ;;
        -h)  usage ;;
        -*)  usage ;;
        *)   POSITIONAL+=("$1"); FORWARD+=("$1"); shift ;;
    esac
done

USER_INSTRUCTION="${POSITIONAL[1]}"

# All mode: find every folder under cwd holding audio but no notes.md, and run there.
if [ "$ALL_MODE" = true ]; then
    AUDIO_EXTS=(aac aif aiff caf flac m4a mp2 mp3 mp4 opus tta wav wma wv)
    FIND_ARGS=()
    for ext in "${AUDIO_EXTS[@]}"; do
        FIND_ARGS+=(-o -name "*.$ext")
    done
    FIND_ARGS=("${FIND_ARGS[@]:1}")

    TARGETS=()
    while IFS= read -r d; do
        [ -f "$d/notes.md" ] && continue
        TARGETS+=("$d")
    done < <(find "$CURRENT_DIR" \( "${FIND_ARGS[@]}" \) -type f -print0 \
             | xargs -0 -n1 dirname | sort -u)

    if [ ${#TARGETS[@]} -eq 0 ]; then
        echo "Nothing to do — every folder with audio already has a notes.md."
        exit 0
    fi

    echo "Folders needing notes: ${#TARGETS[@]}"
    for d in "${TARGETS[@]}"; do echo "  ${d#$CURRENT_DIR/}"; done
    echo ""

    for d in "${TARGETS[@]}"; do
        echo "=== ${d#$CURRENT_DIR/} ==="
        ( cd "$d" && "$0" "${FORWARD[@]}" ) || exit 1
        echo ""
    done
    exit 0
fi

if [ -f "$NOTES_FILE" ] && [ "$OVERWRITE" = false ]; then
    echo "Error: notes.md already exists in this directory. Use -f to overwrite, or remove it first."
    exit 1
fi

WHISPER_ARGS=(-m "$DIANE_WHISPER_MODEL" "$CURRENT_DIR")
[ -n "$DIANE_WHISPER_MAX_CONTEXT" ] && WHISPER_ARGS=(-mc "$DIANE_WHISPER_MAX_CONTEXT" "${WHISPER_ARGS[@]}")
"$DIANE_DIR/whisper-dir.sh" "${WHISPER_ARGS[@]}" || exit 1

if [ ! -s "$TRANSCRIPT_FILE" ]; then
    echo "No audio files found or transcription produced nothing."
    exit 1
fi

PROMPT="$(cat "$TRANSCRIPT_FILE")"
if [ -n "$USER_INSTRUCTION" ]; then
    PROMPT="$PROMPT

---
Special instruction from the researcher: $USER_INSTRUCTION"
fi

NOTES_TMP="$(mktemp)"
SYSTEM_PROMPT="$(cat "$(dirname "$0")/shared.md"; printf '\n\n'; cat "$(dirname "$0")/notes.md")"

if [ "${DIANE_VERBOSE:-false}" = true ]; then
    if ! command -v jq &>/dev/null; then
        echo "Error: -v requires jq. Install it with: brew install jq"
        exit 1
    fi
    while IFS= read -r line; do
        thinking=$(printf '%s' "$line" | jq -r 'if .type == "assistant" then (.message.content[]? | select(.type == "thinking") | .thinking) else empty end' 2>/dev/null)
        [[ -n "$thinking" ]] && printf '\033[2m%s\033[0m\n' "$thinking"
        result=$(printf '%s' "$line" | jq -r 'if .type == "result" and .subtype == "success" then .result else empty end' 2>/dev/null)
        [[ -n "$result" ]] && printf '%s\n' "$result" >> "$NOTES_TMP"
    done < <(claude -p "$PROMPT" \
        --output-format stream-json --verbose \
        --model "$DIANE_MODEL" \
        --effort "$DIANE_EFFORT" \
        --system-prompt "$SYSTEM_PROMPT" \
        --tools "")
else
    source "$DIANE_DIR/lib/spinner.sh"
    spinner_start
    claude -p "$PROMPT" \
        --model "$DIANE_MODEL" \
        --effort "$DIANE_EFFORT" \
        --system-prompt "$SYSTEM_PROMPT" \
        --tools "" \
        > "$NOTES_TMP"
    spinner_stop
fi

mv "$NOTES_TMP" "$NOTES_FILE"
echo "Notes written to: $NOTES_FILE"

if [ "$DELETE_TRANSCRIPTIONS" = true ]; then
    rm "$TRANSCRIPT_FILE"
    echo "Deleted transcriptions.md"
fi
