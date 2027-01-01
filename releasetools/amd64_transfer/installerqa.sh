#!/bin/sh
# Private disposable bootqa home on the qualification-only RAM filesystem.
# Installer-tool-only trial; no actual installation or storage device.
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
PATH=/archiveqa:/bin:/usr/bin; export PATH
umask 077
reason=INSTALL_MFS_CREATE
name=.installqa-$$
mkdir "$name"
work=$name
cd "$work"
echo ARCHIVEQA_HOME_OK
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
