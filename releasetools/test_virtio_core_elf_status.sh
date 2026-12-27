#!/bin/sh
# Run real standalone core fixtures with real readelf output whose exit
# status or specific ELF field has been deliberately changed.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
MINIX_QA_READELF=$(command -v "${READELF:-readelf}")
export MINIX_QA_READELF
cat > "$work/readelf" <<'WRAPPER'
#!/bin/sh
set -eu
header=$("$MINIX_QA_READELF" "$@")
: > "$MINIX_QA_MARKER"
case "$MINIX_QA_CASE" in
    status) printf '%s\n' "$header"; exit 77 ;;
    machine) sed 's/^\([[:space:]]*Machine:\).*/\1 ARM/' <<EOF_HEADER ;;
$header
EOF_HEADER
    type) sed 's/^\([[:space:]]*Type:\).*/\1 EXEC (Executable file)/' <<EOF_HEADER ;;
$header
EOF_HEADER
    *) exit 2 ;;
esac
WRAPPER
chmod +x "$work/readelf"
negative()
{
    core=$1
    mode=$2
    expect=$3
    marker="$work/$core-$mode"
    rc=0
    MINIX_QA_CASE="$mode" MINIX_QA_MARKER="$marker" READELF="$work/readelf" \
        sh "releasetools/test_virtio_${core}_core.sh" > "$marker.log" 2>&1 || rc=$?
    if [ ! -f "$marker" ] || [ "$rc" -ne "$expect" ]; then
        cat "$marker.log" >&2
        echo "VirtIO $core $mode mismatch (exit $rc; expected $expect)" >&2
        exit 1
    fi
    echo "VirtIO $core rejects $mode (exit $rc)"
}
for core in 9p balloon console fs gpu input mem pmem rng scsi snd; do
    negative "$core" status 77
done
# All standalone entry points share exactly one verifier. Check successful
# tool exits with a wrong ELF machine and a wrong object type too.
negative console machine 1
negative console type 1
