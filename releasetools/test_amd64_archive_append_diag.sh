#!/bin/sh
# Exercise the exact native guest failure-classification shell fragment on
# ordinary private files, with controlled command outcomes. It is not a guest run.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
awk '/^reason=PAYLOAD_APPEND$/ {p=1;n++} /^reason=PAYLOAD_APPEND_SIZE$/ {p=0;exit} p {print} END{if(n!=1)exit 1}' "$root/releasetools/amd64_transfer/archiveqa.sh" | sed 's@/bin/cat /marker@cat_fixture@' > "$work/fragment"
cat > "$work/harness" <<'SH'
#!/bin/sh
set -eu
mode=$1
fragment=$2
trap 'rc=$?; printf "%s:%s\n" "$rc" "$reason"' EXIT
reason=START
: > payload
if [ "$mode" = catopen ]; then mkdir cat-probe; fi
echo(){
    case $mode in
        success) printf '%s\n' "$1"; return 0;;
        full) printf '%s\n' "$1"; return 1;;
        wrong) printf '%029d' 0; return 1;;
        partial) printf 'partial'; return 1;;
        child) if [ -e cat-probe ]; then printf '%s\n' "$1"; return 0; fi;;
    esac
    return 1
}
wc(){ if [ "$mode" = count ]; then return 1; fi; command wc "$@"; }
cat_fixture(){
    case $mode in
        child|catok) printf '%s\n' 'MINIX amd64 qualification only'; return 0;;
        badread) printf 'wrong'; return 0;;
        address) printf 'cat: stdout: Bad address\n' >&2;;
        unsupported) printf 'cat: stdout: Operation not supported\n' >&2;;
        permission) printf 'cat: stdout: Permission denied\n' >&2;;
        io) printf 'cat: stdout: Input/output error\n' >&2;;
        space) printf 'cat: stdout: No space left on device\n' >&2;;
        readonly) printf 'cat: stdout: Read-only file system\n' >&2;;
        argument) printf 'cat: stdout: Invalid argument\n' >&2;;
        *) printf 'private unclassified diagnostic\n' >&2;;
    esac
    return 1
}
. "$fragment"
reason=CONTINUE
SH
for spec in success:0:CONTINUE full:1:PAYLOAD_APPEND_STATUS_BYTES wrong:1:PAYLOAD_APPEND_STATUS_CONTENT partial:1:PAYLOAD_APPEND_PARTIAL count:1:PAYLOAD_APPEND_COUNT catopen:1:PAYLOAD_APPEND_CAT_OPEN child:1:PAYLOAD_APPEND_CHILD_OK catok:1:PAYLOAD_APPEND_CAT_OK badread:1:PAYLOAD_APPEND_CAT_READBACK address:1:PAYLOAD_APPEND_CAT_ADDRESS unsupported:1:PAYLOAD_APPEND_CAT_UNSUPPORTED permission:1:PAYLOAD_APPEND_CAT_PERMISSION io:1:PAYLOAD_APPEND_CAT_IO space:1:PAYLOAD_APPEND_CAT_SPACE readonly:1:PAYLOAD_APPEND_CAT_READONLY argument:1:PAYLOAD_APPEND_CAT_ARGUMENT unknown:1:PAYLOAD_APPEND_CAT; do
    IFS=: read -r mode status expected <<END
$spec
END
    mkdir "$work/$mode"
    rc=0
    result=$(cd "$work/$mode" && sh "$work/harness" "$mode" "$work/fragment" 2>stderr) || rc=$?
    test "$rc" -eq "$status" && test "$result" = "$status:$expected" || { printf 'FAIL: %s (%s)\n' "$mode" "$rc" >&2; exit 1; }
    if [ "$status" -ne 0 ]; then grep -F "\"ARCHIVEQA_CAUSE_$expected\"" "$root/releasetools/amd64_transfer/login_reexec_probe.c" >/dev/null; fi
done
echo 'PASS: actual append diagnostic distinguishes 16 fixed failure categories, full/partial/empty failed writes and normal continuation'
