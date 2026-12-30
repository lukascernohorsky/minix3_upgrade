# Validate the actual unresolved prefix before adding the partial libminc.
# __memcpy_chk may be emitted for the native exec inventory copy. The
# separately checked Fortify closure must still resolve every wrapper.
vm_check_import_prefix() (
    export LC_ALL=C
    vm_expected="$2/prefix.expected"
    cat > "$vm_expected" <<'SYMBOLS'
__errno
__minix_init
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
    # GCC may retain either the ordinary or the checked strcat call.
    if grep -Fxq strcat "$1"; then
        printf "%s\n" strcat >> "$vm_expected"
    fi
    if grep -Fxq __strcat_chk "$1"; then
        printf "%s\n" __strcat_chk >> "$vm_expected"
    elif ! grep -Fxq strcat "$1"; then
        echo "Unexpected VM prefix import inventory: no strcat variant" >&2
        exit 1
    fi
    if grep -Fxq __memcpy_chk "$1"; then
        printf '%s\n' __memcpy_chk >> "$vm_expected"
    fi
    sort "$vm_expected" > "$2/prefix.sorted"
    if ! cmp "$2/prefix.sorted" "$1"; then
        echo 'Unexpected VM prefix import inventory:' >&2
        diff -u "$2/prefix.sorted" "$1" >&2 || :
        exit 1
    fi
)
