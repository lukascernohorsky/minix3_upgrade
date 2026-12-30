#!/bin/sh
# Dependency gate regression: actual observed 30/31 prefix variants.
set -eu
export LC_ALL=C
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
. "$root/releasetools/amd64_transfer/vm_imports.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/imports" <<'SYMBOLS'
__errno
__minix_init
__strcat_chk
_brksize
_end
_etext
_minix_ipcvecs
_syscall
calloc
environ
exit
free
get_minix_kerninfo
malloc
memchr
memcpy
memmove
memset
minix_stack_build_at
pt_ptmap
realloc
snprintf
strchr
strcmp
strcpy
strlen
strncmp
strncpy
strtol
vprintf
SYMBOLS
vm_check_import_prefix "$work/imports" "$work"
{ cat "$work/imports"; echo __memcpy_chk; } | sort > "$work/fortified"
vm_check_import_prefix "$work/fortified" "$work"
sed "s/^__strcat_chk$/strcat/" "$work/imports" | sort > "$work/ordinary"
vm_check_import_prefix "$work/ordinary" "$work"
{ cat "$work/ordinary"; echo __memcpy_chk; } | sort > "$work/ordinary-copy"
vm_check_import_prefix "$work/ordinary-copy" "$work"
{ cat "$work/fortified"; echo strcat; } | sort > "$work/both"
vm_check_import_prefix "$work/both" "$work"
reject() {
    if vm_check_import_prefix "$work/bad" "$work" > "$work/error" 2>&1; then
        echo "unexpected inventory accepted: $1" >&2; exit 1
    fi
    grep -F 'Unexpected VM prefix import inventory' "$work/error" >/dev/null
}
# Neither an unexpected import nor a missing mandatory import may be
# accepted, even if the total remains 30 or 31.
{ grep -vx memmove "$work/imports"; echo unexpected; } | sort > "$work/bad"
reject substitution
{ cat "$work/imports"; echo get_bp; } | sort > "$work/bad"
reject obsolete
{ cat "$work/fortified"; echo unexpected; } | sort > "$work/bad"
reject extra
grep -vx memcpy "$work/fortified" > "$work/bad"
reject missing
{ cat "$work/imports"; echo memcpy; } | sort > "$work/bad"
reject duplicate
sed '1d' "$work/imports" > "$work/bad"
reject missing-required
grep -vx __strcat_chk "$work/imports" > "$work/bad"
reject missing-concat
echo 'PASS: exact compiler-dependent VM prefix inventory, seven negative variants'
