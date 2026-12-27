#!/bin/sh
# The early i386 preflight precedes NBMake bootstrap. Read the actual
# production SRCS assignment, and require the complete reviewed core set.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 LIBVIRTIO_DIRECTORY" >&2; exit 2; }
dir=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
awk '
    /^SRCS[[:space:]]*[+?:]=/ {exit 2}
    /^SRCS[[:space:]]*=/ {
        if (seen++) exit 2
        sub(/^SRCS[[:space:]]*=[[:space:]]*/, "")
        active=1
    }
    active {
        more=(sub(/\\[[:space:]]*$/, "")>0)
        for(i=1;i<=NF;i++) {
            if ($i !~ /^[A-Za-z0-9_]+[.]c$/) exit 2
            if ($i ~ /^virtio_[a-z0-9]+_core[.]c$/) print $i
        }
        active=more
    }
    END {if(seen!=1 || active) exit 2}
' "$dir/Makefile" > "$work/raw"
sort "$work/raw" > "$work/list"
cat > "$work/expected" <<'LIST'
virtio_9p_core.c
virtio_balloon_core.c
virtio_console_core.c
virtio_fs_core.c
virtio_gpu_core.c
virtio_input_core.c
virtio_mem_core.c
virtio_pmem_core.c
virtio_rng_core.c
virtio_scsi_core.c
virtio_snd_core.c
LIST
cmp "$work/list" "$work/expected" || {
    echo 'VirtIO production core manifest differs from reviewed inventory' >&2; exit 1
}
for src in "$dir/"virtio_*_core.c; do
    test -f "$src" || { echo "Missing VirtIO core: $src" >&2; exit 1; }
    printf '%s\n' "${src##*/}"
done > "$work/raw"
sort "$work/raw" > "$work/actual"
cmp "$work/actual" "$work/expected" || {
    echo 'VirtIO filesystem core inventory differs from production manifest' >&2; exit 1
}
cat "$work/list"
