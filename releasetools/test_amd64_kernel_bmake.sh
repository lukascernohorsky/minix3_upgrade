#!/bin/sh
# Actual production kernel Makefile using staged MINIX headers and host GCC.
# No userland archives, no test hooks, no unresolved-symbol relaxations.
set -eu
[ "$#" = 2 ] || { echo "usage: $0 NBMAKE SDK" >&2; exit 2; }
nbmake=$(realpath "$1")
headers=$(cd "$2/ELF64" && pwd)
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
payload=$(awk '$1=="#define" && $2=="MINIX_IPC_CONFIG_PAYLOAD_BYTES" {print $3}' "$headers/minix/ipc_abi_config.h")
case "$payload" in 56|120) ;; *) exit 2;; esac
export NATIVE_KERNEL_HEADERS="$headers"
export NATIVE_KERNEL_CC="${CC:-cc}"
cat > "$work/cc-kernel" <<'CC'
#!/bin/sh
exec "$NATIVE_KERNEL_CC" -m64 -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
    -ffreestanding -U_FORTIFY_SOURCE -fno-stack-protector -fno-builtin \
    -mgeneral-regs-only -fno-pie -nostdinc -I"$NATIVE_KERNEL_HEADERS" \
    -isystem "$("$NATIVE_KERNEL_CC" -print-file-name=include)" "$@"
CC
chmod +x "$work/cc-kernel"
MAKEOBJDIR="$work" MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" \
    -C "$root/minix/kernel" NETBSDSRCDIR="$root" MACHINE_ARCH=x86_64 MACHINE=amd64 \
    USETOOLS=no MAKECONF=/dev/null MINIX_IPC_PAYLOAD="$payload" CC="$work/cc-kernel" \
    LD="${LD:-ld}" HOST_SH=sh TOOL_GENASSYM="sh $root/usr.bin/genassym/genassym.sh" kernel \
    > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
nm -u "$work/kernel" > "$work/imports"
test ! -s "$work/imports"
nm "$work/kernel" > "$work/symbols"
! grep -Eq 'amd64_test_|test_gate' "$work/symbols"
readelf -h "$work/kernel" > "$work/header"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/header"
grep -Eq 'Type:[[:space:]]+EXEC' "$work/header"
readelf -lW "$work/kernel" > "$work/segments"
! grep -Eq '^[[:space:]]*(INTERP|DYNAMIC)[[:space:]]' "$work/segments"
awk '$1=="LOAD" {n++; if($0~/W E|W.*E/) bad=1} END{exit n!=3 || bad}' "$work/segments"
sh releasetools/amd64_transfer/check-userinfo-layout.sh "$work/kernel"
# Check the actual linked fatal exception stubs. The CPU itself supplies
# an error word for these architectural vectors; other vectors need zero.
test "$(grep -Ec '[[:space:]]t[[:space:]]amd64_native_exception[0-9]+$' "$work/symbols")" -eq 32
readelf -sW "$work/kernel" > "$work/exception-symbols"
awk '$8=="amd64_native_exception_table" {n++; if($3!=256 || $4!="OBJECT") bad=1}
    END {exit n!=1 || bad}' "$work/exception-symbols"
for v in $(seq 0 31); do
    objdump -d --disassemble="amd64_native_exception$v" "$work/kernel" > "$work/stub"
    awk '/[[:space:]]push[[:space:]]/ {print $NF}' "$work/stub" > "$work/pushes"
    case "$v" in 8|10|11|12|13|14|17|21|29|30) count=1;; *) count=2;; esac
    test "$(wc -l < "$work/pushes")" -eq "$count"
    test "$(tail -n 1 "$work/pushes")" = "\$0x$(printf '%x' "$v")"
    if [ "$count" = 2 ]; then test "$(head -n 1 "$work/pushes")" = '$0x0'; fi
done
echo 'PASS: all 32 linked native fatal exception frames normalized'
if [ -n "${AMD64_BMAKE_KERNEL_EXPORT_DIR:-}" ]; then
    mkdir -p "$AMD64_BMAKE_KERNEL_EXPORT_DIR"
    cp "$work/kernel" "$work/header" "$work/segments" "$work/build.log" "$AMD64_BMAKE_KERNEL_EXPORT_DIR/"
fi
echo "PASS: production NBMake native AMD64 kernel ELF64/IPC$payload, zero unresolved imports and RX/R/RW segments"
