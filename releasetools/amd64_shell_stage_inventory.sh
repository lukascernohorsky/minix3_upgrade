# Shared stage inventory routines; callers supply their fixed program list.
# This is reproducibility evidence, not an authenticated signature.
amd64_stage_inventory()
(
    set -eu
    dir=$1; shift
    cd "$dir"
    if command -v sha256sum >/dev/null 2>&1; then
        digest() { value=$(sha256sum "$1"); printf '%s\n' "${value%% *}"; }
    elif command -v sha256 >/dev/null 2>&1; then
        digest() { sha256 -q "$1"; }
    else
        echo 'sha256sum or sha256 required for AMD64 stage inventory' >&2
        exit 1
    fi
    # Stable byte-wise order even when consumers list applications differently.
    export LC_ALL=C
    names=$(printf '%s\n' "$@" | sort)
    printf 'AMD64 shell stage inventory v1\n'
    for name in profile $names; do
        case "$name" in profile) file=profile;; *) file="$name.elf";; esac
        [ -f "$file" ] && [ ! -L "$file" ] && [ -s "$file" ] || exit 1
        sum=$(digest "$file")
        case "$sum" in *[!0-9a-f]*|'') exit 1;; esac
        [ "${#sum}" -eq 64 ] || exit 1
        size=$(wc -c < "$file" | tr -d '[:space:]')
        printf '%s %s %s\n' "$sum" "$size" "$file"
    done
)
amd64_check_stage_inventory()
(
    set -eu
    dir=$1; shift
    manifest="$dir/inventory.sha256"
    [ -f "$manifest" ] && [ ! -L "$manifest" ] || exit 1
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    trap 'exit 1' HUP INT TERM
    amd64_stage_inventory "$dir" "$@" > "$work/expected"
    cmp "$work/expected" "$manifest"
)
