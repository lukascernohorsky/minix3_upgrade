#!/bin/sh
# Exercise actual object qualification with a real inspector that emits
# accurate output and then fails. No hardware or emulated device required.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
MINIX_QA_NM=$(command -v "${NM:-nm}")
MINIX_QA_READELF=$(command -v "${READELF:-readelf}")
export MINIX_QA_NM MINIX_QA_READELF
cat > "$work/nm" <<'WRAPPER'
#!/bin/sh
set -eu
"$MINIX_QA_NM" "$@"
for arg do last=$arg; done
case "$MINIX_QA_CASE:$1:${last##*/}" in
    undefined:-u:host-core64.o|defined:-g:up-audio-linked.o)
        : > "$MINIX_QA_MARKER"; exit 77 ;;
esac
WRAPPER
cat > "$work/readelf" <<'WRAPPER'
#!/bin/sh
set -eu
"$MINIX_QA_READELF" "$@"
for arg do last=$arg; done
case "$MINIX_QA_CASE:${last##*/}" in
    header:smp-camera-linked.o) : > "$MINIX_QA_MARKER"; exit 77 ;;
esac
WRAPPER
chmod +x "$work/nm" "$work/readelf"
for mode in undefined defined header; do
    rc=0
    MINIX_QA_CASE="$mode" MINIX_QA_MARKER="$work/$mode" \
        NM="$work/nm" READELF="$work/readelf" USB2_AMD64_HEADER_ROOT= \
        sh releasetools/test_usb2_i386_compile.sh > "$work/$mode.log" 2>&1 || rc=$?
    if [ ! -f "$work/$mode" ] || [ "$rc" -ne 77 ]; then
        cat "$work/$mode.log" >&2
        echo "USB2 $mode failure not propagated (exit $rc)" >&2
        exit 1
    fi
    echo "USB2 $mode inspector failure propagated (exit 77)"
done
