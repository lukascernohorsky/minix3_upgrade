#!/bin/sh
# Exercise the exact rc startup ordering function without running host or
# guest startup scripts. Optional real host rcorder checks staged metadata.
set -eu
[ "$#" = 0 ] || [ "$#" = 3 ] || exit 2
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
LC_ALL=C; export LC_ALL
# Copy only complete function definitions, never source all of /etc/rc.
for fn in rc_order_startup_scripts rc_postprocess rc_postprocess_metadata; do
    awk -v fn="$fn" '
        $0==fn "()" { active=1; found++ }
        active { print }
        active && ($0=="}" || $0==")") { active=0; done++ }
        END { if (found!=1 || done!=1 || active) exit 1 }
    ' "$root/etc/rc" > "$tmp/$fn"
done
. "$tmp/rc_order_startup_scripts"
. "$tmp/rc_postprocess"
. "$tmp/rc_postprocess_metadata"
mkdir "$tmp/fixtures" "$tmp/fixtures2" "$tmp/bin" "$tmp/empty-bin" "$tmp/empty-rc"
mkdir "$tmp/fixtures/not-a-script" "$tmp/empty-rc/not-a-script"
: > "$tmp/fixtures/alpha"
: > "$tmp/fixtures/beta"
: > "$tmp/fixtures2/gamma"
# The ordinary fixture program checks argument order and emits output even
# on failure. It is never installed or included in an image.
cat > "$tmp/bin/rcorder" <<'STUB'
#!/bin/sh
[ "$#" -eq 5 ] || exit 99
[ "$1" = -s ] && [ "$2" = nostart ] || exit 99
[ "$3" = "$FIXTURE_ROOT/fixtures/alpha" ] || exit 99
[ "$4" = "$FIXTURE_ROOT/fixtures/beta" ] || exit 99
[ "$5" = "$FIXTURE_ROOT/fixtures2/gamma" ] || exit 99
printf '%s\n' "$5" "$3" "$4"
exit "$FIXTURE_STATUS"
STUB
chmod 0755 "$tmp/bin/rcorder"
FIXTURE_ROOT=$tmp; export FIXTURE_ROOT
rc_directories="$tmp/fixtures $tmp/not-present $tmp/fixtures2"
rc_rcorder_flags=
RC_FILES_OVERRIDE=
rc_metadata_prefix='startup:test:metadata:'
rc_silent=false
rc_failures=
nl='
'
print_rc_metadata() { printf '%s%s\n' "$rc_metadata_prefix" "$1" >&9; }
rc_log_message() { :; }
rc_log_flush() { :; }
yesno_to_truefalse() { :; }
human_exit_code() { printf 'error %s\n' "$1"; }
rc_postprocess_plain_line() { printf '%s\n' "$1"; }
rc_postprocess_partial_line() { printf '%s' "$1"; }
# Use the actual postprocessor to check the EXIT metadata from a failed
# ordering operation, preserving the status seen by INIT.
run_order()
(
    export PATH="$1" FIXTURE_STATUS="$2"
    RC_FILES_OVERRIDE=$3
    rc_order_startup_scripts || return "$?"
    printf 'ORDER=%s\n' "$files"
)
expected=$(printf '%s\n' "$tmp/fixtures2/gamma" "$tmp/fixtures/alpha" "$tmp/fixtures/beta")
run_case()
{
    wanted=$1; path=$2; result=$3; override=$4; expected_files=$5
    status=0
    (
        exec 9>&1
        trap 'es=$?; print_rc_metadata "exit:$es"; trap "" 0; exit "$es"' 0
        run_order "$path" "$result" "$override"
    ) 2>&1 | rc_postprocess > "$tmp/output" || status=$?
    [ "$status" -eq "$wanted" ] || { cat "$tmp/output"; exit 1; }
    if [ "$wanted" -eq 0 ]; then
        printf 'ORDER=%s\n' "$expected_files" > "$tmp/expected"
        cmp "$tmp/expected" "$tmp/output"
    else
        if grep -q '^ORDER=' "$tmp/output"; then exit 1; fi
    fi
}
run_case 0 "$tmp/bin" 0 '' "$expected"
run_case 0 "$tmp/bin" 0 'explicit-test-override' 'explicit-test-override'
run_case 1 "$tmp/bin" 1 '' ''
run_case 2 "$tmp/bin" 2 '' ''
run_case 1 "$tmp/bin" 1 'must-not-hide-error' ''
run_case 127 "$tmp/empty-bin" 0 '' ''
rc_directories="$tmp/empty-rc $tmp/not-present"
run_case 1 "$tmp/bin" 0 '' ''
grep -Fq "no startup scripts found (1 directories, 1 entries)" "$tmp/output"
rc_directories="$tmp/not-present"
run_case 1 "$tmp/bin" 0 '' ''
grep -Fq "no startup scripts found (0 directories, 0 entries)" "$tmp/output"
mkdir "$tmp/empty-only"
rc_directories="$tmp/empty-only"
run_case 1 "$tmp/bin" 0 '' ''
grep -Fq "no startup scripts found (1 directories, 0 entries)" "$tmp/output"
echo 'PASS: rcorder PATH, glob, directories/empty list, success/override, error and metadata status (9 cases)'
if [ "$#" -eq 3 ]; then
    case "$1" in /*) ;; *) exit 2 ;; esac
    [ -x "$1" ] && [ -f "$2" ] && [ -f "$3" ]
    mkdir "$tmp/actual" "$tmp/actualbin"
    cp "$2" "$tmp/actual/minixrc"
    cp "$3" "$tmp/actual/DISKS"
    ln -s "$1" "$tmp/actualbin/rcorder"
    rc_directories="$tmp/actual"
    expected=$(printf '%s\n' "$tmp/actual/minixrc" "$tmp/actual/DISKS")
    run_case 0 "$tmp/actualbin" 0 '' "$expected"
    echo 'PASS: actual host rcorder with staged startup scripts, shell PATH and glob'
fi
