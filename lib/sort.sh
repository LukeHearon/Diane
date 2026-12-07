#!/bin/zsh

# Move audio files into a destination day folder, taking each file's .md sidecar
# transcript along with it. Creates the destination if it doesn't exist.

POSITIONAL=()

usage() {
    echo "Usage: Diane sort <dest_dir> <file>..."
    echo ""
    echo "Moves each audio file into <dest_dir>, along with its foo.md sidecar"
    echo "transcript if one exists. Creates <dest_dir> if needed."
    echo ""
    echo "Flags:"
    echo "  -h   Show this help message"
    echo ""
    echo "Example:"
    echo "  Diane sort 'pollinator habitat/2026-06-30' unsorted/260630_*.mp3"
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h)  usage ;;
        -*)  usage ;;
        *)   POSITIONAL+=("$1"); shift ;;
    esac
done

if [ ${#POSITIONAL[@]} -lt 2 ]; then
    echo "Error: need a destination directory and at least one file."
    usage
fi

DEST="${POSITIONAL[1]}"
FILES=("${POSITIONAL[@]:1}")

mkdir -p "$DEST" || exit 1

moved=0
for f in "${FILES[@]}"; do
    if [ ! -f "$f" ]; then
        echo "Error: '$f' is not a file"
        exit 1
    fi
    if [ "${f:e}" = "md" ]; then
        echo "Skipping '$f' (sidecars move with their audio file automatically)"
        continue
    fi

    mv "$f" "$DEST/" || exit 1
    moved=$((moved + 1))

    sidecar="${f:r}.md"
    [ -f "$sidecar" ] && mv "$sidecar" "$DEST/"
done

echo "Moved $moved audio file(s) into $DEST"
