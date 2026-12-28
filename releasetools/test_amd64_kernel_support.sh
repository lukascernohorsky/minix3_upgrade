#!/bin/sh
# Build the actual production NBMake support graph, exercise it without a
# hosted library, and close imports in the real core relocatable object.
set -eu
[ "$#" = 3 ] || { echo "usage: $0 NBMAKE SDK CORE.REL" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
headers=$(cd "$2/ELF64" && pwd)
case "$3" in /*) core=$3;; *) core="$PWD/$3";; esac
test -f "$core"
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
payload=$(awk '$1=="#define" && $2=="MINIX_IPC_CONFIG_PAYLOAD_BYTES" {print $3}' "$headers/minix/ipc_abi_config.h")
case "$payload" in 56|120) ;; *) exit 1;; esac
mkdir "$work/obj" "$work/i386"
export SUPPORT_HEADERS="$headers"
cat > "$work/cc-kernel" <<'CC'
#!/bin/sh
exec cc -m64 -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
    -ffreestanding -U_FORTIFY_SOURCE -fno-builtin -fno-stack-protector -mno-red-zone -mgeneral-regs-only \
    -fno-pie -fno-pic -nostdinc -I"$SUPPORT_HEADERS" -isystem "$(cc -print-file-name=include)" "$@"
CC
chmod +x "$work/cc-kernel"
makequery()
{
    arch=$1; machine=$2; width=$3; object_dir=$4; shift 4
    MAKEOBJDIR="$object_dir" MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" \
        -C "$root/minix/kernel" NETBSDSRCDIR="$root" MACHINE_ARCH="$arch" MACHINE="$machine" \
        USETOOLS=no MAKECONF=/dev/null MINIX_AMD64_NATIVE_OBJECTS_ONLY=yes \
        MINIX_IPC_PAYLOAD="$width" CC="$work/cc-kernel" "$@"
}
# Explicit graph inventory: both membership and actual compile recipes must
# select the sources in the production fragment, exactly once per object.
makequery x86_64 amd64 "$payload" "$work/obj" -V '${AMD64_SUPPORT_SRCS}' > "$work/sources"
makequery x86_64 amd64 "$payload" "$work/obj" -V '${OBJS}' > "$work/objects"
makequery i386 i386 56 "$work/i386" -V '${AMD64_SUPPORT_SRCS}' > "$work/legacy-sources"
test ! -s "$work/legacy-sources" || test -z "$(cat "$work/legacy-sources")"
set -- $(cat "$work/sources")
test "$#" -eq 19
for source; do
    test -f "$source"
    object=${source##*/}; object=${object%.*}.o
    awk -v o="$object" '{for(i=1;i<=NF;i++) if($i==o) count++} END{exit count!=1}' "$work/objects"
    makequery x86_64 amd64 "$payload" "$work/obj" -n "$object" > "$work/command"
    grep -F "$source" "$work/command" >/dev/null
    # Verify the selected compiler and flags before running the production recipe.
    grep -F "$work/cc-kernel" "$work/command" >/dev/null
    case "$source" in *.c) grep -F -- '-mno-red-zone' "$work/command" >/dev/null;; esac
    case "$object" in
        subr_prf.o) for flag in '-Dputchar=kputc' '-DLIBSA_PRINTF_LONGLONG_SUPPORT' '-DLIBSA_PRINTF_WIDTH_SUPPORT'; do grep -F -- "$flag" "$work/command" >/dev/null; done;;
        strlcpy.o|strlcat.o) grep -F -- '-D_LIBC' "$work/command" >/dev/null;;
    esac
    makequery x86_64 amd64 "$payload" "$work/obj" "$object" > "$work/build" 2>&1 || { cat "$work/build"; exit 1; }
    obj="$work/obj/$object"
    readelf -h "$obj" > "$work/elf"
    grep -F 'ELF64' "$work/elf" >/dev/null
    grep -F 'Advanced Micro Devices X86-64' "$work/elf" >/dev/null
    case "$source" in
        *.S)
            readelf -SW "$obj" > "$work/sections"
            awk '$0~/[.]note[.]GNU-stack/ {n++; if($0~/[[:space:]]X[[:space:]]/) bad=1}
                END{exit n!=1 || bad}' "$work/sections"
            ;;
    esac
    objdump -d "$obj" > "$work/disassembly"
    # Native assembly must not silently use user FPU/SIMD state. General
    # register only is enforced for C by the compiler as well as this gate.
    if grep -Eq '%(xmm|ymm|zmm|mm[0-7]|st\()' "$work/disassembly"; then exit 1; fi
    echo "PASS: AMD64 payload $payload kernel support $object ($source)"
done
ar crs "$work/support.a" "$work/obj"/*.o
ar t "$work/support.a" > "$work/members"
test "$(wc -l < "$work/members")" -eq 19
ld -m elf_x86_64 -r --whole-archive "$work/support.a" --no-whole-archive -o "$work/support.rel"
imports()
{
    nm -u -P "$1" > "$work/nm"
    awk '$2=="U"{print $1}' "$work/nm" | sort -u
}
imports "$work/support.rel" > "$work/support-imports"
printf '%s\n' kputc panic | cmp - "$work/support-imports"
# These diagnostic sinks must be defined by the actual core, not by the
# semantic fixture below or a userland libsys implementation.
nm --defined-only -P "$core" > "$work/core-defs"
for symbol in kputc panic; do
    awk -v s="$symbol" '$1==s && $2=="T" {count++} END{exit count!=1}' "$work/core-defs"
done
imports "$core" > "$work/before"
ld -m elf_x86_64 -r "$core" "$work/support.a" -o "$work/linked.rel"
imports "$work/linked.rel" > "$work/after"
comm -13 "$work/before" "$work/after" > "$work/added"
test ! -s "$work/added"
comm -23 "$work/before" "$work/after" > "$work/removed"
printf '%s\n' __assert13 atoi cpuavg_increment cpuavg_init memchr memcmp memcpy memmove memset printf strcat strlcat strlcpy strlen strncmp strncpy tmrs_clrtimer tmrs_exptimers tmrs_settimer vprintf | sort > "$work/expected-removed"
cmp "$work/expected-removed" "$work/removed"
printf 'PASS: actual kernel relocatable support archive resolves %s of %s unresolved imports; %s remain\n' \
    "$(wc -l < "$work/removed")" "$(wc -l < "$work/before")" "$(wc -l < "$work/after")"
cat "$work/after"
# The last two imports are actual linker-script boundary symbols. Perform
# a complete ET_EXEC link without GC or unresolved-symbol relaxations.
printf '%s\n' usermapped_end usermapped_nonglo_start | cmp - "$work/after"
ld -m elf_x86_64 -z max-page-size=4096 --no-undefined --fatal-warnings \
    -T "$root/minix/kernel/arch/x86_64/kernel.lds" "$work/linked.rel" -o "$work/kernel"
imports "$work/kernel" > "$work/final-imports"
test ! -s "$work/final-imports"
readelf -h "$work/kernel" > "$work/header"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/header"
grep -Eq 'Type:[[:space:]]+EXEC' "$work/header"
readelf -lW "$work/kernel" > "$work/segments"
! grep -Eq '^[[:space:]]*(INTERP|DYNAMIC)[[:space:]]' "$work/segments"
awk '$1=="LOAD" {n++; if($0~/W E|W.*E/) bad=1} END{exit n!=3 || bad}' "$work/segments"
sh "$root/releasetools/amd64_transfer/check-userinfo-layout.sh" "$work/kernel"
echo "PASS: actual AMD64 ELF64 kernel complete high-half ET_EXEC link, zero unresolved imports (no guest execution)"
if [ -n "${AMD64_KERNEL_EXPORT_DIR:-}" ]; then
    mkdir -p "$AMD64_KERNEL_EXPORT_DIR"
    cp "$work/kernel" "$work/header" "$work/segments" "$AMD64_KERNEL_EXPORT_DIR/"
fi
# Separate, no-libc runtime fixture for the actual archive (Linux x86-64).
for mode in normal assert; do
    case "$mode" in normal) flag=; expected=0;; assert) flag=-DCHECK_ASSERT; expected=77;; esac
    "$work/cc-kernel" -O2 -Werror $flag -c releasetools/test_amd64_kernel_support.c -o "$work/client.o"
    ld -m elf_x86_64 -o "$work/client" "$work/client.o" "$work/support.a"
    imports "$work/client" > "$work/client-imports"
    test ! -s "$work/client-imports"
    if "$work/client"; then status=0; else status=$?; fi
    test "$status" -eq "$expected"
done
echo 'PASS: freestanding memory/string overlap/alignment, formatting/flush, assertion panic, wraparound timer order and CPU accounting initialization'
