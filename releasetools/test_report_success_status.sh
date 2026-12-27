#!/bin/sh
# A positive report must produce the expected output AND exit successfully.
# Exercise the exact checker with the real offline CLI; never mock its text.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 CHECKER REAL_REPORT" >&2; exit 2; }
checker=$1
real=$(CDPATH= cd -- "$(dirname "$2")" && pwd -P)/$(basename "$2")
[ -f "$checker" ] && [ -f "$real" ] && [ -x "$real" ] || exit 2
case "$checker" in
    */hda-metadata-report/check.sh) late=hda-filter ;;
    */gma945-report/check.sh|*/usb2-power-report/check.sh) late=help ;;
    */usb2-camera-report/check.sh) late="help camera-query" ;;
    */acpi-platform-report/check.sh) late=acpi-filter ;;
    */usb2-audio-report/check.sh) late=audio-default ;;
    */ral-metadata-report/check.sh|*/elantech-report/check.sh|*/acpi-battery-report/check.sh) late= ;;
    *) echo "Unsupported offline report checker: $checker" >&2; exit 2 ;;
esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/report" <<'WRAPPER'
#!/bin/sh
set -eu
if "$MINIX_QA_REAL_REPORT" "$@"; then
    inject=no
    case "$MINIX_QA_FAIL_CASE" in
        all) inject=yes ;;
        help)
            if [ "$#" -eq 1 ] && [ "$1" = --help ]; then inject=yes; fi ;;
        camera-query)
            if [ "$#" -eq 2 ] && [ "$1" = mjpeg ] && [ "$2" = 500000 ]; then inject=yes; fi ;;
        hda-filter)
            if [ "$#" -eq 2 ] && [ "$1" = pin ] && [ "$2" = 2424 ]; then inject=yes; fi ;;
        acpi-filter)
            if [ "$#" -eq 2 ] && [ "$1" = desk ] && [ "$2" = --change ]; then inject=yes; fi ;;
        audio-default)
            if [ "$#" -eq 1 ] && [ "$1" = stereo ]; then
                if [ -f "$MINIX_QA_STATE/seen-stereo" ]; then inject=yes
                else : > "$MINIX_QA_STATE/seen-stereo"; fi
            fi ;;
        *) exit 2 ;;
    esac
    if [ "$inject" = yes ]; then
        : > "$MINIX_QA_STATE/injected"
        exit 73
    fi
    exit 0
else
    exit "$?"
fi
WRAPPER
chmod +x "$work/report"
sh "$checker" "$real"
negative()
{
    mode=$1
    state="$work/$mode"
    mkdir "$state"
    rc=0
    MINIX_QA_REAL_REPORT="$real" MINIX_QA_FAIL_CASE="$mode" MINIX_QA_STATE="$state" \
        sh "$checker" "$work/report" > "$state/log" 2>&1 || rc=$?
    if [ "$rc" -ne 73 ] || [ ! -f "$state/injected" ]; then
        echo "FAIL: exact-output nonzero exit not preserved ($checker, $mode, exit $rc)" >&2
        cat "$state/log" >&2
        exit 1
    fi
    echo "PASS: $checker rejects real output with injected status 73 ($mode)"
}
negative all
for mode in $late; do negative "$mode"; done
