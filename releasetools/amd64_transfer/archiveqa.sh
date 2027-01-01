#!/bin/sh
# Private disposable bootqa home on the qualification-only RAM filesystem.
# Neither an installer nor a storage device test.
set -eu
work=
reason=HOME
cleanup() {
    rc=$?
    trap - 0
    # Report the failing stage before cleanup can disturb the terminal
    # or change shell variables. Start on a fresh line after child exits.
    if [ "$rc" -ne 0 ]; then
        echo
        echo "ARCHIVEQA_CAUSE_$reason"
    fi
    if [ -n "$work" ]; then
        cd "$HOME" && rm -r "$work" || {
            if [ "$rc" -eq 0 ]; then echo ARCHIVEQA_CAUSE_CLEANUP; fi
            rc=1
        }
    fi
    if [ "$rc" -ne 0 ]; then echo ARCHIVEQA_FAILED; fi
    exit "$rc"
}
trap cleanup 0
echo ARCHIVEQA_START
[ "$(id -u)" = 1001 ]
[ "$HOME" = /home/bootqa ]
cd "$HOME"
for tool in gzip pax; do test -x "/archiveqa/$tool"; done
PATH=/archiveqa:/bin:/usr/bin; export PATH
umask 077
name=.archiveqa-$$
mkdir "$name"
work=$name
cd "$work"
echo ARCHIVEQA_HOME_OK
reason=CWD
[ "$(pwd -P)" = "$HOME/$work" ]
TMPDIR=$HOME/$work; export TMPDIR
reason=PAYLOAD_DIR
[ -w . ]
reason=PAYLOAD_FD
true 1>&2
reason=PAYLOAD_CREATE
if true > payload; then
    :
else
    if true > "$HOME/$work/absolute-probe"; then reason=PAYLOAD_REL_ONLY
    elif (set -C; echo probe > "$HOME/$work/noclobber-probe"); then reason=PAYLOAD_TRUNC_OR_PUSH
    else reason=PAYLOAD_OPEN_ALL
    fi
    exit 1
fi
reason=PAYLOAD_EXIST_TRUNC
true > payload
reason=PAYLOAD_APPEND_OPEN
true >> payload
reason=PAYLOAD_APPEND
if echo 'MINIX native archive fixture' >> payload; then
    :
else
    # Failure remains fatal. Check bytes independently of builtin status.
    reason=PAYLOAD_APPEND_COUNT
    count=$(wc -c < payload) || exit 1
    if [ "$count" -eq 29 ]; then
        reason=PAYLOAD_APPEND_STATUS_BYTES
        [ "$(cat payload)" = 'MINIX native archive fixture' ] || reason=PAYLOAD_APPEND_STATUS_CONTENT
    elif [ "$count" -ne 0 ]; then
        reason=PAYLOAD_APPEND_PARTIAL
    else
        reason=PAYLOAD_APPEND_CAT_OPEN
        true >> cat-probe || exit 1
        reason=PAYLOAD_APPEND_CAT
        if detail=$(LC_ALL=C /bin/cat /marker 2>&1 >>cat-probe); then
            reason=PAYLOAD_APPEND_CAT_READBACK
            if [ "$(wc -c < cat-probe)" -eq 31 ] &&
               [ "$(cat cat-probe)" = 'MINIX amd64 qualification only' ]; then
                reason=PAYLOAD_APPEND_CAT_OK
                if (set -C; echo 'MINIX native archive fixture' > fresh-probe) &&
                   [ "$(wc -c < fresh-probe)" -eq 29 ] &&
                   [ "$(cat fresh-probe)" = 'MINIX native archive fixture' ]; then
                    reason=PAYLOAD_APPEND_CHILD_OK
                fi
            fi
        else
            case "$detail" in
                *'stdout: Bad address'*) reason=PAYLOAD_APPEND_CAT_ADDRESS;;
                *'stdout: Operation not supported'*) reason=PAYLOAD_APPEND_CAT_UNSUPPORTED;;
                *'stdout: Operation not permitted'*|*'stdout: Permission denied'*) reason=PAYLOAD_APPEND_CAT_PERMISSION;;
                *'stdout: Input/output error'*) reason=PAYLOAD_APPEND_CAT_IO;;
                *'stdout: No space left on device'*) reason=PAYLOAD_APPEND_CAT_SPACE;;
                *'stdout: Read-only file system'*) reason=PAYLOAD_APPEND_CAT_READONLY;;
                *'stdout: Invalid argument'*) reason=PAYLOAD_APPEND_CAT_ARGUMENT;;
            esac
        fi
    fi
    exit 1
fi
reason=PAYLOAD_APPEND_SIZE
[ "$(wc -c < payload)" -eq 29 ]
reason=PAYLOAD_OVERWRITE
echo 'MINIX native archive fixture' > payload
reason=PAYLOAD_SIZE
[ "$(wc -c < payload)" -eq 29 ]
reason=PAYLOAD_READ
IFS= read -r value < payload
[ "$value" = 'MINIX native archive fixture' ]
reason=PAYLOAD_WRITE_STATUS
true 3<payload 1>&3
if echo should-fail 3<payload 1>&3; then exit 1; fi
echo ARCHIVEQA_PAYLOAD_OK
# Retain raw child output privately; emit only fixed categories.
reason=PAX_OTHER
if /archiveqa/pax -w -O -x ustar -b 1024 -f fixture.tar payload > pax.log 2>&1; then
    :
else
    rc=$?
    case "$rc" in
        126|127) reason=PAX_EXEC;;
        *) if [ "$rc" -ge 128 ]; then reason=PAX_SIGNAL_EXIT; fi;;
    esac
    if [ "$reason" = PAX_OTHER ]; then
        while IFS= read -r line; do
            case "$line" in
                *'Cannot get working directory'*) reason=PAX_CWD; break;;
                *'Unable to set up signal'*) reason=PAX_SIGNAL; break;;
                *'Cannot allocate memory'*) reason=PAX_MEMORY; break;;
                *'Failed open'*|*"Can't open current working directory"*) reason=PAX_OPEN; break;;
                *'Failed stat'*|*'Unable to access'*) reason=PAX_STAT; break;;
                *'Failed write'*|*'partial archive write'*) reason=PAX_WRITE; break;;
                *'usage:'*|*'Invalid block size'*) reason=PAX_USAGE; break;;
            esac
        done < pax.log
    fi
    exit 1
fi
echo ARCHIVEQA_TAR_OK
# Classify gzip failure at the exact required operation, without retaining
# arbitrary guest output in the host authentication log.
gzip_step() {
    stage=$1
    shift
    reason=GZIP_${stage}
    if LC_ALL=C /archiveqa/gzip "$@" 2> gzip.log; then return 0; else rc=$?; fi
    case "$rc" in
        126|127) reason=GZIP_EXEC;;
        *) if [ "$rc" -ge 128 ]; then reason=GZIP_SIGNAL_EXIT; fi;;
    esac
    if [ "$reason" = "GZIP_$stage" ]; then
        while IFS= read -r line; do
            case "$line" in
                *'malloc failed'*|*'memory allocation error'*) reason=GZIP_MEMORY; break;;
                *'deflateInit2 failed'*|*'failed to inflateInit'*) reason=GZIP_INIT; break;;
                *'deflate failed'*|*'deflateEnd failed'*) reason=GZIP_CODEC; break;;
                *"can't stat"*|*'could not stat input'*) reason=GZIP_STAT; break;;
                *"can't open"*) reason=GZIP_OPEN; break;;
                *'unexpected end of file'*|*'truncated input'*|*'invalid compressed'*) reason=GZIP_DATA; break;;
                *'error writing to output'*|*'write:'*) reason=GZIP_WRITE; break;;
                *'read:'*|*"can't read"*) reason=GZIP_READ; break;;
                *'snprintf'*) reason=GZIP_FORMAT; break;;
            esac
        done < gzip.log
    fi
    return 1
}
reason=GZIP_COMPRESS
gzip_step COMPRESS -c fixture.tar > fixture.tgz
gzip_step TEST -t fixture.tgz
reason=GZIP_DECODE
gzip_step DECODE -dc fixture.tgz > decoded.tar
echo ARCHIVEQA_GZIP_OK
# Confirm the decoded archive is complete and independently readable.
# Observe the node, without reading or substituting entropy.
if test -c /dev/urandom; then echo ARCHIVEQA_RNG_NODE_PRESENT
else echo ARCHIVEQA_RNG_NODE_ABSENT; fi
reason=DECODE_SIZE
echo ARCHIVEQA_DECODE_START
decoded_size=$(wc -c < decoded.tar)
source_size=$(wc -c < fixture.tar)
[ "$decoded_size" -eq "$source_size" ]
echo ARCHIVEQA_DECODE_SIZE_OK
reason=DECODE_LIST
echo ARCHIVEQA_LIST_START
LC_ALL=C /archiveqa/pax -f decoded.tar > members 2> pax-list.log
IFS= read -r member < members
[ "$member" = payload ]
[ "$(wc -l < members)" -eq 1 ]
echo ARCHIVEQA_LIST_OK
# Keep only files still needed by later checks. Every deletion is from
# this private fixture and a failure remains fatal.
archive_discard() {
    reason=CLEANUP
    test "$#" -gt 0 || return 1
    for file in "$@"; do test -f "$file" && test ! -L "$file" || return 1; done
    /bin/rm "$@" || return 1
    for file in "$@"; do test ! -e "$file" && test ! -L "$file" || return 1; done
}
archive_discard fixture.tar members pax.log gzip.log pax-list.log || exit 1
# Retain fixed failure categories, never raw archive diagnostics. Entropy
# absence on signal exit is a separate observation, not an RNG substitute.
pax_restore() {
    stage=$1
    shift
    reason=$stage
    if LC_ALL=C /archiveqa/pax "$@" > pax-restore.log 2>&1; then return 0; else rc=$?; fi
    case "$rc" in
        126|127) reason=RESTORE_EXEC;;
        *) if [ "$rc" -ge 128 ]; then
               reason=RESTORE_SIGNAL
               if ! test -c /dev/urandom; then reason=RESTORE_SIGNAL_NO_RNG_NODE; fi
           fi;;
    esac
    if [ "$reason" = "$stage" ]; then
        # A final unterminated diagnostic is useful as well, but never
        # expose its text to the retained console.
        if ! test -f pax-restore.log; then
            reason=RESTORE_LOG_CREATE
            return 1
        fi
        while IFS= read -r line || [ -n "$line" ]; do
            case "$line" in
                *'Cannot malloc'*|*'Cannot allocate memory'*|*'Out of memory'*|*'out of memory'*) reason=RESTORE_MEMORY; break;;
                *'Cannot get working directory'*|*'Cannot chdir to'*|*'Cannot resolve'*|*'Cannot canonicalize'*) reason=RESTORE_PATH; break;;
                *'Unable to create temporary file'*) reason=RESTORE_CREATE; break;;
                *'Cannot set file uid/gid'*|*'Cannot set file flags'*) reason=RESTORE_METADATA; break;;
                *'Failed read on archive'*|*'Unexpected EOF on archive'*|*'Unable to recover'*) reason=RESTORE_READ; break;;
                *'Forward positioning operation'*|*'Unable to seek archive backwards'*|*'Failed seek'*|*'File seek'*) reason=RESTORE_SEEK; break;;
                *'Cannot identify format'*|*'unable to determine archive format'*|*'Invalid block size'*) reason=RESTORE_FORMAT; break;;
                *'Cannot unlink'*|*'Cannot remove incomplete temporary file'*) reason=RESTORE_CLEANUP; break;;
                *'Unable to set signal mask'*|*'Unable to restore signal mask'*) reason=RESTORE_SIGNAL_SETUP; break;;
                *'Cannot create'*) reason=RESTORE_CREATE; break;;
                *'Cannot close file descriptor'*) reason=RESTORE_CLOSE; break;;
                *'Cannot rename'*) reason=RESTORE_RENAME; break;;
                *'Cannot set permissions'*) reason=RESTORE_MODE; break;;
                *'Access/modification time set failed'*) reason=RESTORE_TIME; break;;
                *'Failed write'*|*'Incomplete file'*) reason=RESTORE_WRITE; break;;
                *'Failed open'*|*"Can't open"*) reason=RESTORE_OPEN; break;;
                *'Archive data incomplete'*|*'does not match expected crc'*) reason=RESTORE_DATA; break;;
            esac
        done < pax-restore.log
        # A nonzero status is still fatal, even if the member reached
        # disk. Distinguish silent failure from incomplete publication.
        if [ "$reason" = "$stage" ]; then
            if ! test -s pax-restore.log; then
                reason=RESTORE_EMPTY_LOG
            elif test -f payload; then
                reason=RESTORE_FILE_CONTENT
                if [ "$(wc -c < payload)" -eq 29 ] &&
                   [ "$(cat payload)" = 'MINIX native archive fixture' ]; then
                    reason=RESTORE_FILE_OK_STATUS
                fi
            else
                reason=RESTORE_NO_FILE
            fi
        fi
    fi
    return 1
}
reason=EXTRACT_DIRS
mkdir plain out
reason=PLAIN_CWD
cd plain
echo ARCHIVEQA_RESTORE_START
# Exercise ordinary metadata operations in the same private directory
# before pax creates its temporary file. No privileged operations.
restore_probe_failure() {
    # Diagnostic only: a failed builtin stays fatal even with exact bytes.
    if ! test -f meta-probe; then
        reason=RESTORE_PROBE_CREATE_ABSENT
    elif ! count=$(wc -c < meta-probe); then
        reason=RESTORE_PROBE_COUNT
    elif [ "$count" -eq 0 ]; then
        reason=RESTORE_PROBE_EMPTY
    elif [ "$count" -ne 29 ]; then
        reason=RESTORE_PROBE_PARTIAL
    elif [ "$(cat meta-probe)" = 'MINIX native archive fixture' ]; then
        reason=RESTORE_PROBE_STATUS_BYTES
    else
        reason=RESTORE_PROBE_STATUS_CONTENT
    fi
    return 1
}
# A failed original write remains fatal; compare ordinary alternatives in
# the same disposable directory with distinct files. Never export raw data.
restore_diag_exact() {
    test -f "$1" && [ "$(wc -c < "$1")" -eq 29 ] &&
        [ "$(/bin/cat "$1")" = 'MINIX native archive fixture' ]
}
restore_diag_remove() {
    if test -e "$1"; then /bin/rm "$1" || return 1; fi
    test ! -e "$1"
}
restore_empty_matrix() {
    reason=RESTORE_EMPTY_DIAG_CLEANUP
    e=0 p=0 l=0 c=0
    test ! -e diag-echo || return 1
    if ( set -C; echo 'MINIX native archive fixture' > diag-echo ) 2>/dev/null &&
       restore_diag_exact diag-echo; then e=1; fi
    restore_diag_remove diag-echo || return 1
    test ! -e diag-parent || return 1
    if printf '%s\n' 'MINIX native archive fixture' > diag-parent 2>/dev/null &&
       restore_diag_exact diag-parent; then p=1; fi
    restore_diag_remove diag-parent || return 1
    test ! -e diag-literal || return 1
    if ( set -C; printf 'MINIX native archive fixture\n' > diag-literal ) 2>/dev/null &&
       restore_diag_exact diag-literal; then l=1; fi
    restore_diag_remove diag-literal || return 1
    test ! -e diag-cat || return 1
    if /bin/cat ../payload > diag-cat 2>/dev/null &&
       restore_diag_exact diag-cat; then c=1; fi
    restore_diag_remove diag-cat || return 1
    reason=RESTORE_EMPTY_E${e}_P${p}_L${l}_C${c}
    return 0
}
reason=RESTORE_PROBE_CWD
[ "$(pwd -P)" = "$HOME/$work/plain" ]
reason=RESTORE_PROBE_DIR
test -w .
reason=RESTORE_PROBE_NOCLOBBER_OPEN
test ! -e meta-open-probe
( set -C; true > meta-open-probe )
test -f meta-open-probe
test ! -s meta-open-probe
reason=RESTORE_PROBE_OPEN_CLEANUP
/bin/rm meta-open-probe
test ! -e meta-open-probe
reason=RESTORE_PROBE_CREATE
test ! -e meta-probe
if ( set -C; printf '%s\n' 'MINIX native archive fixture' > meta-probe ); then
    :
else
    original_rc=$?
    restore_probe_failure || :
    if [ "$reason" = RESTORE_PROBE_EMPTY ]; then
        case "$original_rc" in
            1) restore_empty_matrix || :;;
            2) reason=RESTORE_PROBE_CHILD_ERROR;;
            126|127) reason=RESTORE_PROBE_CHILD_EXEC;;
            *) if [ "$original_rc" -ge 128 ]; then
                   reason=RESTORE_PROBE_CHILD_SIGNAL
               else
                   reason=RESTORE_PROBE_CHILD_OTHER
               fi;;
        esac
    fi
    exit 1
fi
reason=RESTORE_PROBE_MODE
/bin/chmod 400 meta-probe
test ! -w meta-probe
/bin/chmod 600 meta-probe
test -w meta-probe
reason=RESTORE_PROBE_RENAME
/bin/mv meta-probe meta-renamed
reason=RESTORE_PROBE_READ
test ! -e meta-probe
[ "$(wc -c < meta-renamed)" -eq 29 ]
[ "$(cat meta-renamed)" = 'MINIX native archive fixture' ]
reason=RESTORE_PROBE_CLEANUP
/bin/rm meta-renamed
test ! -e meta-renamed
pax_restore PLAIN -Or -f ../decoded.tar || exit 1
reason=COMPARE
restore_diag_exact payload
archive_discard pax-restore.log || exit 1
cd ..
archive_discard decoded.tar || exit 1
echo ARCHIVEQA_PLAIN_OK
reason=PAX_Z_CWD
cd out
pax_restore PAX_Z -Orz -f ../fixture.tgz || exit 1
reason=COMPARE
restore_diag_exact payload
archive_discard pax-restore.log || exit 1
cd ..
archive_discard fixture.tgz || exit 1
echo ARCHIVEQA_PAX_Z_OK
reason=COMPARE
for file in plain/payload out/payload; do
    test "$(wc -c < "$file")" -eq "$(wc -c < payload)"
    test "$(cat "$file")" = 'MINIX native archive fixture'
done
echo ARCHIVEQA_COMPARE_OK
# Formatted output remains a separate required check.
# Verify persistent builtin state after error and stop-output.
reason=PRINTF_RESET
if printf '%d' ordinary > bad-number 2> printf.log; then exit 1
else test "$?" -eq 1; fi
archive_discard bad-number printf.log || exit 1
reason=PRINTF_RESET
printf '%b' 'left\cignored' > escaped
[ "$(wc -c < escaped)" -eq 4 ]
[ "$(cat escaped)" = left ]
archive_discard escaped || exit 1
reason=PRINTF_WRITE
printf '%s\n' 'MINIX native archive fixture' > formatted
reason=PRINTF_SIZE
[ "$(wc -c < formatted)" -eq 29 ]
reason=PRINTF_READ
[ "$(cat formatted)" = 'MINIX native archive fixture' ]
echo ARCHIVEQA_PRINTF_OK
reason=EXEC_REPEAT
code='test "$$" = "$1" || exit 1
if [ "$2" -eq 0 ]; then
    IFS= read -r line <&3 && test "$line" = "MINIX native archive fixture"
else
    exec /bin/sh -c "$0" "$0" "$1" "$(($2-1))"
fi'
/bin/sh -c 'exec /bin/sh -c "$1" "$1" "$$" 3' sh "$code" 3<payload
reason=EXEC_FAILURE
test ! -e ./absent-exec
if /bin/sh -c 'exec ./absent-exec' 2>/dev/null; then exit 1
else test "$?" -eq 127; fi
test "$(cat payload)" = 'MINIX native archive fixture'
echo ARCHIVEQA_EXEC_OK
reason=CLEANUP
cd "$HOME"
rm -r "$work"
test ! -e "$work"
work=
# The existing archive scratch has been fully reclaimed. This independent
# installer-tool trial operates only on a fresh private regular RAM file.
reason=INSTALL_MFS_CREATE
name=.installqa-$$
mkdir "$name"
work=$name
cd "$work"
test -x /archiveqa/mkfs_mfs && test -x /archiveqa/cmp
test -f /archiveqa/reference.mfs && test ! -L /archiveqa/reference.mfs
printf '%s\n' 'MINIX native installer fixture' > install-payload
printf '%s\n' boot '8 16' 'd--755 1001 1001' \
    'marker ---644 1001 1001 install-payload' '$' > install-proto
test ! -e private.mfs && test ! -L private.mfs
/archiveqa/mkfs_mfs -T 1700000000 -B 4096 private.mfs install-proto > mkfs.log 2>&1
reason=INSTALL_MFS_READBACK
test -f private.mfs && test ! -L private.mfs
test "$(wc -c < private.mfs)" -eq 32768
/archiveqa/cmp private.mfs /archiveqa/reference.mfs
reason=INSTALL_MFS_FSCK
# No repair options: inspect the regular image and require unchanged bytes.
/sbin/fsck_mfs private.mfs > fsck.log 2>&1
/archiveqa/cmp private.mfs /archiveqa/reference.mfs
echo ARCHIVEQA_INSTALL_MFS_OK
reason=CLEANUP
cd "$HOME"
rm -r "$work"
test ! -e "$work"
work=
trap - 0
echo ARCHIVEQA_OK
