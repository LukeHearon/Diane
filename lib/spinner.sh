spinner_start() {
    SPINNER_MSG="$(awk 'BEGIN{srand()} {lines[NR]=$0} END{print lines[int(rand()*NR)+1]}' "$DIANE_DIR/lib/loading_lines.txt")"
    if [ ! -t 1 ]; then
        # Not a terminal (e.g. piped/captured) — the \r animation would just spam
        # the output with repeated lines instead of animating in place.
        printf "%s\n" "$SPINNER_MSG"
        SPINNER_PID=""
        return
    fi
    (while true; do
        printf "\r%s.  " "$SPINNER_MSG"; sleep 0.4
        printf "\r%s.. " "$SPINNER_MSG"; sleep 0.4
        printf "\r%s..." "$SPINNER_MSG"; sleep 0.4
    done) &
    SPINNER_PID=$!
}

spinner_stop() {
    if [ -z "$SPINNER_PID" ]; then
        echo "Done."
        return
    fi
    kill $SPINNER_PID 2>/dev/null
    wait $SPINNER_PID 2>/dev/null
    printf "\r%s    \n" "$SPINNER_MSG"
}
