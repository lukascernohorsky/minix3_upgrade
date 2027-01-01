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
LC_ALL=C; export LC_ALL
umask 077
reason=INSTALL_MFS_CREATE
name=.installqa-$$
mkdir "$name"
work=$name
cd "$work"
echo ARCHIVEQA_HOME_OK
# Qualify file mappings independently; a failure must never turn a
# successful cmp/fsck into an accepted installation. Still run the MFS
# checks to retain their independent diagnosis in the same CI boot.
reason=INSTALL_FILE_MMAP
mmap_ok=no
test -x /archiveqa/file_mmap
if /archiveqa/file_mmap > mmap.log 2>&1; then
    mmap_ok=yes
    echo ARCHIVEQA_FILE_MMAP_OK
else
    detail=
    mmap_failure=OTHER
    while IFS= read -r detail || [ -n "$detail" ]; do
        case "$detail" in
        *"page size"*) mmap_failure=PAGESIZE; break;;
        *"allocate fixture"*) mmap_failure=ALLOC; break;;
        *"create fixture"*) mmap_failure=CREATE; break;;
        *"write fixture"*) mmap_failure=IO_WRITE; break;;
        *"fsync fixture"*) mmap_failure=FSYNC; break;;
        *"close fixture"*) mmap_failure=CLOSE; break;;
        *"open read-only file"*) mmap_failure=OPEN; break;;
        *"close while mappings remain live"*) mmap_failure=CLOSE_LIVE; break;;
        *"unmap "*) mmap_failure=UNMAP; break;;
        *"shared read-only first page"*) mmap_failure=SHARED; break;;
        *"private read-only second page"*) mmap_failure=PRIVATE; break;;
        *"private writable mapping"*|*"private writes must not change file"*) mmap_failure=WRITE; break;;
        *"fork"*|*"exec with a live private mapping"*) mmap_failure=LIFECYCLE; break;;
        esac
    done < mmap.log
    [ -s mmap.log ] || mmap_failure=EMPTY_LOG
    echo "ARCHIVEQA_FILE_MMAP_FAILED_$mmap_failure"
fi
rm mmap.log
reason=INSTALL_MFS_CREATE
test -x /archiveqa/mkfs_mfs && test -x /archiveqa/cmp
test -f /archiveqa/reference.mfs && test ! -L /archiveqa/reference.mfs
printf '%s\n' 'MINIX native installer fixture' > install-payload
printf '%s\n' boot '8 16' 'd--755 1001 1001' \
    'marker ---644 1001 1001 install-payload' '$' > install-proto
test ! -e private.mfs && test ! -L private.mfs
/archiveqa/mkfs_mfs -T 1700000000 -B 4096 private.mfs install-proto > mkfs.log 2>&1
# Retain fixed failure categories, not arbitrary terminal output. The
# regular cmp path and its ordinary stream fallback are independently
# informative; neither may replace a failed required comparison.
reason=INSTALL_MFS_FILE
test -f private.mfs && test ! -L private.mfs
reason=INSTALL_MFS_PRIVATE_SIZE
test "$(wc -c < private.mfs)" -eq 32768
reason=INSTALL_MFS_REFERENCE_SIZE
test "$(wc -c < /archiveqa/reference.mfs)" -eq 32768
classify_difference() {
    reason=INSTALL_MFS_CMP_DIFFER
    IFS= read -r detail < "$1" || return 0
    case "$detail" in
      *' differ: char '*', line '*)
        byte=${detail#* differ: char }
        byte=${byte%%,*}
        case "$byte" in ''|*[!0-9]*|0*) return 0;; esac
        [ "${#byte}" -le 5 ] && [ "$byte" -le 32768 ] || return 0
        if [ "$byte" -le 1024 ]; then reason=INSTALL_MFS_CMP_BOOT
        elif [ "$byte" -le 2048 ]; then reason=INSTALL_MFS_CMP_SUPER
        elif [ "$byte" -le 8192 ]; then reason=INSTALL_MFS_CMP_PAD
        elif [ "$byte" -le 16384 ]; then reason=INSTALL_MFS_CMP_BITMAP
        elif [ "$byte" -le 20480 ]; then
            field=$(((byte-16385)%64))
            if [ "$field" -lt 8 ]; then reason=INSTALL_MFS_CMP_INODE_ID
            elif [ "$field" -lt 12 ]; then reason=INSTALL_MFS_CMP_INODE_SIZE
            elif [ "$field" -lt 24 ]; then reason=INSTALL_MFS_CMP_INODE_TIME
            else reason=INSTALL_MFS_CMP_INODE_ZONE; fi
        elif [ "$byte" -le 24576 ]; then reason=INSTALL_MFS_CMP_DIRECTORY
        elif [ "$byte" -le 28672 ]; then reason=INSTALL_MFS_CMP_PAYLOAD
        else reason=INSTALL_MFS_CMP_TAIL; fi;;
    esac
}
classify_regular_failure() {
    # Only fixed categories leave the guest.
    case "$1" in
      1) reason=INSTALL_MFS_CMP_REGULAR_DIFFER; return;;
      2) reason=INSTALL_MFS_CMP_REGULAR_ERROR;;
      *) reason=INSTALL_MFS_CMP_REGULAR_STATUS; return;;
    esac
    if ! test -s "$2"; then
        reason=INSTALL_MFS_CMP_EMPTY_LOG
        return
    fi
    while IFS= read -r detail || [ -n "$detail" ]; do
        case "$detail" in
          *'fdopen private.mfs:'*) reason=INSTALL_MFS_CMP_FDOPEN_PRIVATE; return;;
          *'fdopen /archiveqa/reference.mfs:'*) reason=INSTALL_MFS_CMP_FDOPEN_REFERENCE; return;;
          *'open private.mfs:'*) reason=INSTALL_MFS_CMP_OPEN_PRIVATE; return;;
          *'open /archiveqa/reference.mfs:'*) reason=INSTALL_MFS_CMP_OPEN_REFERENCE; return;;
          *'fstat private.mfs:'*) reason=INSTALL_MFS_CMP_FSTAT_PRIVATE; return;;
          *'fstat /archiveqa/reference.mfs:'*) reason=INSTALL_MFS_CMP_FSTAT_REFERENCE; return;;
          *'read private.mfs:'*) reason=INSTALL_MFS_CMP_READ_PRIVATE; return;;
          *'read /archiveqa/reference.mfs:'*'Bad address'*) reason=INSTALL_MFS_CMP_READ_REFERENCE_ADDRESS; return;;
          *'read /archiveqa/reference.mfs:'*'Cannot allocate memory'*) reason=INSTALL_MFS_CMP_READ_REFERENCE_MEMORY; return;;
          *'read /archiveqa/reference.mfs:'*'Input/output error'*) reason=INSTALL_MFS_CMP_READ_REFERENCE_IO; return;;
          *'read /archiveqa/reference.mfs:'*'Bad file descriptor'*) reason=INSTALL_MFS_CMP_READ_REFERENCE_BADFD; return;;
          *'read /archiveqa/reference.mfs:'*'Invalid argument'*) reason=INSTALL_MFS_CMP_READ_REFERENCE_ARGUMENT; return;;
          *'read /archiveqa/reference.mfs:'*'Operation not supported'*) reason=INSTALL_MFS_CMP_READ_REFERENCE_UNSUPPORTED; return;;
          *'read /archiveqa/reference.mfs:'*) reason=INSTALL_MFS_CMP_READ_REFERENCE; return;;
        esac
    done < "$2"
}
reason=INSTALL_MFS_CMP_REGULAR
if /archiveqa/cmp private.mfs /archiveqa/reference.mfs > cmp.log 2>&1; then
    # Require the ordinary stream readback too, retaining the regular result.
    reason=INSTALL_MFS_CMP_STREAM
    /bin/cat private.mfs | /archiveqa/cmp - /archiveqa/reference.mfs > cmp-stream.log 2>&1 || {
        classify_difference cmp-stream.log; exit 1;
    }
else
    regular_status=$?
    if /bin/cat private.mfs | /archiveqa/cmp - /archiveqa/reference.mfs > cmp-stream.log 2>&1; then
        classify_regular_failure "$regular_status" cmp.log
    elif [ "$regular_status" -eq 1 ]; then
        classify_difference cmp-stream.log
    else
        reason=INSTALL_MFS_CMP_ERROR
    fi
    exit 1
fi
# Qualify the actual ordinary descriptor path on small regular files,
# including its difference status and offsets, not just identical images.
reason=INSTALL_MFS_CMP_REGULAR
printf 'xABC\n' > cmp-left
printf 'yABC\n' > cmp-right
/archiveqa/cmp -s private.mfs /archiveqa/reference.mfs
if /archiveqa/cmp -s cmp-left cmp-right; then
    exit 1
else
    test "$?" -eq 1
fi
/archiveqa/cmp cmp-left cmp-right 1 1
rm cmp-left cmp-right
reason=INSTALL_MFS_FSCK
# No repair options: inspect the regular image and require unchanged bytes.
/sbin/fsck_mfs private.mfs > fsck.log 2>&1
/archiveqa/cmp private.mfs /archiveqa/reference.mfs
echo ARCHIVEQA_INSTALL_MFS_OK
reason=INSTALL_FILE_MMAP
[ "$mmap_ok" = yes ]
reason=CLEANUP
cd "$HOME"
rm -r "$work"
test ! -e "$work"
work=
trap - 0
echo ARCHIVEQA_OK
