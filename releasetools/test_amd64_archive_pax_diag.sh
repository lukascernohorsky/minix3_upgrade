#!/bin/sh
# Actual fixed diagnostic function with controlled local command outcomes.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
awk '/^pax_restore\(\)/ {p=1;n++} /^reason=EXTRACT_DIRS$/ {p=0;exit} p {print} END{if(n!=1)exit 1}' "$root/releasetools/amd64_transfer/archiveqa.sh" | sed 's@/archiveqa/pax@pax_fixture@;s@/dev/urandom@./rng-fixture@' > "$work/fragment"
cat > "$work/harness" <<'END'
#!/bin/sh
set -eu
mode=$1
. "$2"
# Test presence/absence independent of host real random device.
test(){ if [ "$1" = -c ]; then [ "$mode" != norng ]; else command test "$@"; fi; }
pax_fixture(){
    case $mode in
        success) return 0;;
        exec) return 126;;
        signal|norng) return 134;;
        memory) printf '%s\n' 'pax: Cannot malloc 8 bytes';;
        create) printf '%s\n' 'pax: Cannot create ordinary';;
        close) printf '%s\n' 'pax: Cannot close file descriptor on ordinary';;
        rename) printf '%s\n' 'pax: Cannot rename ordinary';;
        mode) printf '%s\n' 'pax: Cannot set permissions on ordinary';;
        time) printf '%s\n' 'pax: Access/modification time set failed';;
        write) printf '%s\n' 'pax: Failed write to file ordinary';;
        open) printf '%s\n' 'pax: Failed open ordinary';;
        data) printf '%s\n' 'pax: Archive data incomplete for ordinary';;
        path) printf '%s\n' 'pax: Cannot get working directory';;
        metadata) printf '%s\n' 'pax: Cannot set file uid/gid';;
        read) printf '%s\n' 'pax: Failed read on archive';;
        seek) printf '%s\n' 'pax: Forward positioning operation on archive failed';;
        format) printf '%s\n' 'pax: Cannot identify format';;
        cleanup) printf '%s\n' 'pax: Cannot remove incomplete temporary file';;
        setup) printf '%s\n' 'pax: Unable to set signal mask';;
        alloc) printf '%s' 'pax: Cannot allocate memory for temp file name.';;
        empty) return 1;;
        missinglog) rm -f pax-restore.log; return 1;;
        partial) printf '%s' partial > payload; printf '%s\n' 'private diagnostic';;
        complete) printf '%s\n' 'MINIX native archive fixture' > payload; printf '%s\n' 'private diagnostic';;
        *) printf '%s\n' 'private unclassified diagnostic';;
    esac
    return 1
}
if pax_restore "$3" -Or -f fixture; then printf '0:%s\n' "$reason"; else printf '1:%s\n' "$reason"; fi
END
for spec in success:PLAIN:0:PLAIN unknown:PLAIN:1:RESTORE_NO_FILE unknown:PAX_Z:1:RESTORE_NO_FILE exec:PLAIN:1:RESTORE_EXEC signal:PLAIN:1:RESTORE_SIGNAL norng:PLAIN:1:RESTORE_SIGNAL_NO_RNG_NODE memory:PLAIN:1:RESTORE_MEMORY create:PLAIN:1:RESTORE_CREATE close:PLAIN:1:RESTORE_CLOSE rename:PLAIN:1:RESTORE_RENAME mode:PLAIN:1:RESTORE_MODE time:PLAIN:1:RESTORE_TIME write:PLAIN:1:RESTORE_WRITE open:PLAIN:1:RESTORE_OPEN data:PLAIN:1:RESTORE_DATA path:PLAIN:1:RESTORE_PATH metadata:PLAIN:1:RESTORE_METADATA read:PLAIN:1:RESTORE_READ seek:PLAIN:1:RESTORE_SEEK format:PLAIN:1:RESTORE_FORMAT cleanup:PLAIN:1:RESTORE_CLEANUP setup:PLAIN:1:RESTORE_SIGNAL_SETUP alloc:PLAIN:1:RESTORE_MEMORY empty:PLAIN:1:RESTORE_EMPTY_LOG missinglog:PLAIN:1:RESTORE_LOG_CREATE partial:PLAIN:1:RESTORE_FILE_CONTENT complete:PLAIN:1:RESTORE_FILE_OK_STATUS; do
    IFS=: read -r mode stage status expected <<EOF
$spec
EOF
    rm -f "$work/payload"
    result=$(cd "$work" && sh harness "$mode" ./fragment "$stage")
    test "$result" = "$status:$expected"
    grep -F "\"ARCHIVEQA_CAUSE_$expected\"" "$root/releasetools/amd64_transfer/login_reexec_probe.c" >/dev/null
done
echo 'PASS: actual pax restore classifier distinguishes 26 fixed failure cases and success'
