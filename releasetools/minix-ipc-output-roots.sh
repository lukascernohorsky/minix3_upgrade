#!/bin/sh
# Check/claim dedicated experimental AMD64 output trees. No file removal.
set -eu
[ "$#" -eq 5 ] || { echo "usage: $0 check|claim 56|120 OBJ DEST RELEASE" >&2; exit 2; }
mode=$1; payload=$2; shift 2
case "$mode" in check|claim) ;; *) exit 2;; esac
case "$payload" in 56|120) ;; *) exit 2;; esac
identity="MINIX_IPC_ABI_V1 amd64 x86_64 $payload"
fail() { echo "IPC output roots: $*" >&2; exit 1; }
canonical()
{
    path=$1; suffix=
    case "$path" in /*) ;; *) fail "explicit absolute output roots required";; esac
    case "$path/" in /|//|*/./*|*/../*|*//*)
        fail "ambiguous output root: $path";; esac
    while [ ! -e "$path" ]; do
        [ ! -L "$path" ] || fail "dangling symlink: $path"
        suffix="/${path##*/}$suffix"
        path=${path%/*}; [ -n "$path" ] || path=/
    done
    [ -d "$path" ] || fail "not a directory: $path"
    prefix=$(cd -P "$path" && pwd -P) || fail "cannot resolve $path"
    [ "$prefix$suffix" != / ] || fail "filesystem root is not an output directory"
    printf '%s%s\n' "${prefix%/}" "$suffix"
}
obj=$(canonical "$1") || exit 1
dest=$(canonical "$2") || exit 1
release=$(canonical "$3") || exit 1
overlap()
{
    case "$1/" in "$2/"*) fail "output roots overlap";; esac
    case "$2/" in "$1/"*) fail "output roots overlap";; esac
}
overlap "$obj" "$dest"
overlap "$obj" "$release"
overlap "$dest" "$release"
check_root()
{
    dir=$1; marker="$dir/.minix-ipc-abi"
    [ -e "$dir" ] || return 0
    [ -d "$dir" ] || fail "not a directory: $dir"
    if [ -e "$marker" ] || [ -L "$marker" ]; then
        [ -f "$marker" ] && [ ! -L "$marker" ] &&
            printf '%s\n' "$identity" | cmp -s - "$marker" ||
            fail "existing IPC ABI differs: $dir"
        return 0
    fi
    for entry in "$dir"/* "$dir"/.[!.]* "$dir"/..?*; do
        if [ -e "$entry" ] || [ -L "$entry" ]; then
            fail "unmarked nonempty output root: $dir"
        fi
    done
}
for dir in "$obj" "$dest" "$release"; do
    case "$dir" in *:*) fail "colon in output roots is unsupported";; esac
    check_root "$dir"
done
if [ "$mode" = claim ]; then
    for dir in "$obj" "$dest" "$release"; do
        mkdir -p "$dir" || fail "cannot create $dir"
        check_root "$dir"
        marker="$dir/.minix-ipc-abi"
        if [ ! -e "$marker" ]; then
            # Refuse overwrites also when two configurations race.
            (set -C; printf '%s\n' "$identity" > "$marker") 2>/dev/null || :
            [ -f "$marker" ] && [ ! -L "$marker" ] &&
                printf '%s\n' "$identity" | cmp -s - "$marker" ||
                fail "could not claim output root: $dir"
        fi
    done
fi
printf 'IPC %s roots: %s %s %s\n' "$payload" "$obj" "$dest" "$release"
