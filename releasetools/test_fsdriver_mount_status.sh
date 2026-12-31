#!/bin/sh
# Source inventory gate, not a proof of runtime filesystem operation.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/check.awk" <<'AWK'
function fail(message) {
    print FILENAME ":" FNR ": " message
    bad=1
}
function callback(field, text, value) {
    if (!match(text, "[.]" field "[[:space:]]*=[[:space:]]*")) return ""
    value=substr(text,RSTART+RLENGTH)
    if (!match(value,/^[[:alpha:]_][[:alnum:]_]*/)) return "NULL"
    return substr(value,RSTART,RLENGTH)
}
function finish() {
    if (mount != "") {
        if (mount == "NULL") fail("null mount callback")
        else if (statvfs != "" && statvfs != "NULL") print "STATVFS " file " " mount " " statvfs
        else if (file=="minix/fs/pfs/pfs.c" && mount=="pfs_mount")
            print "PFS_INTERNAL " file " " mount
        else fail("mount table lacks a STATVFS callback")
    }
    active=0
}
FNR == 1 {
    if (active) fail("unterminated fsdriver table")
    active=0
}
{
    if ($0 ~ /^[[:space:]]*(static[[:space:]]+)?struct[[:space:]]+fsdriver[[:space:]]+[[:alnum:]_]+[[:space:]]*=[[:space:]]*[{]/) {
        if (active) fail("overlapping fsdriver declarations")
        active=1; file=FILENAME; mount=""; statvfs=""
    }
    m=callback("fdr_mount",$0)
    s=callback("fdr_statvfs",$0)
    if (!active && m!="") fail("unrecognized mount initializer")
    if (active) {
        if (m!="") {if (mount!="") fail("duplicate mount initializer"); mount=m}
        if (s!="") {if (statvfs!="") fail("duplicate STATVFS initializer"); statvfs=s}
        if ($0 ~ /[}][[:space:]]*;/) finish()
    }
}
END {if (active) fail("unterminated fsdriver table"); if (bad) exit 1}
AWK
if ! find minix/fs minix/lib -type f -name '*.c' \
        -exec awk -f "$work/check.awk" {} + > "$work/result"; then
    cat "$work/result" >&2
    exit 1
fi
# All currently supported registrations must be accounted for. A new
# mount table is automatically checked by the scan above.
for f in minix/fs/ext2/table.c minix/fs/isofs/table.c minix/fs/mfs/table.c \
    minix/fs/ptyfs/ptyfs.c minix/fs/virtio_9p/virtio_9p.c \
    minix/fs/virtio_fs/virtio_fs.c minix/lib/libpuffs/table.c \
    minix/lib/libsffs/table.c minix/lib/libvtreefs/table.c; do
    awk -v file="$f" '$1=="STATVFS" && $2==file {n++} END {exit n!=1}' "$work/result"
done
test "$(grep -c '^PFS_INTERNAL minix/fs/pfs/pfs.c pfs_mount$' "$work/result")" -eq 1
# PFS is not an ordinary filesystem: its dedicated VFS mount path
# acknowledges READSUPER without calling update_statvfs.
awk '/^void mount_pfs\(void\)/ {active=1}
    active && /req_readsuper\(/ {readsuper++}
    active && /update_statvfs\(/ {statvfs++}
    active && /^}/ {active=0; found++}
    END {exit !(found==1 && readsuper==1 && statvfs==0)}' minix/servers/vfs/mount.c
sort "$work/result"
echo "PASS: ordinary fsdriver mount tables have STATVFS; internal PFS exception retained"
