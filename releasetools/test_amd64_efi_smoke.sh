#!/bin/sh
# Experimental EFI entry smoke only; not a native MINIX kernel/release.
set -eu
LC_ALL=C
export LC_ALL
cd "$(dirname "$0")/.."
mode=${1:---build-only}
variant=legacy
export MINIX_BOOT_PAIR=0
export MINIX_CORE_SDK=
case "$mode" in
    --build-core|--qemu-core)
        MINIX_CORE_SDK=$(cd "${X86_HEADERS_EXPORT_DIR:?provide the staged SDK}" && pwd)
        mode=${mode%-core}-pair ;;
esac
case "$mode" in
    --build-only|--qemu|--qemu-matrix) ;;
    --build-native-tss) variant=native-tss; mode=--build-only ;;
    --qemu-native-tss) variant=native-tss; mode=--qemu ;;
    --build-pair) variant=native-user; mode=--build-only; MINIX_BOOT_PAIR=1 ;;
    --qemu-pair) variant=native-user; mode=--qemu; MINIX_BOOT_PAIR=1 ;;
    --build-native-user) variant=native-user; mode=--build-only ;;
    --qemu-native-user) variant=native-user; mode=--qemu ;;
    *) echo "usage: $0 [--build-only|--qemu|--qemu-matrix|--build-native-tss|--qemu-native-tss|--build-native-user|--qemu-native-user|--build-pair|--qemu-pair|--build-core|--qemu-core]" >&2; exit 2 ;;
esac
[ "$#" -le 1 ] || exit 2
work=$(mktemp -d)
qpid=
stop_qemu()
{
    if [ -n "$qpid" ]; then
        kill "$qpid" 2>/dev/null || :
        wait "$qpid" 2>/dev/null || :
        qpid=
    fi
}
cleanup()
{
    stop_qemu
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if [ "$variant" = native-user ]; then
    cat > "$work/expected-markers" <<'EOF'
MINIX AMD64 EFI SMOKE: ENTRY
MINIX AMD64 EFI SMOKE: EXITED BOOT SERVICES
MINIX AMD64 ELF64 PAYLOAD: NATIVE BOOT MEMORY PLAN
MINIX AMD64 ELF64 PAYLOAD: CPL3 TSS PREPARED
MINIX AMD64 ELF64 PAYLOAD: NATIVE CR3 ROOT SWITCH RETURN
MINIX AMD64 ELF64 PAYLOAD: PRIVATE PAGE TABLES ACTIVE
MINIX AMD64 ELF64 PAYLOAD: TSS ACTIVE
MINIX AMD64 ELF64 PAYLOAD: TSS INTERRUPT RETURN
MINIX AMD64 ELF64 PAYLOAD: CPL3 TSS STACK AND IRETQ RETURN
EOF
elif [ "$variant" = native-tss ]; then
    cat > "$work/expected-markers" <<'EOF'
MINIX AMD64 EFI SMOKE: ENTRY
MINIX AMD64 EFI SMOKE: EXITED BOOT SERVICES
MINIX AMD64 ELF64 PAYLOAD: OWNED MEMORY CPU TSS PREPARED
MINIX AMD64 ELF64 PAYLOAD: PRIVATE PAGE TABLES ACTIVE
MINIX AMD64 ELF64 PAYLOAD: TSS ACTIVE
MINIX AMD64 ELF64 PAYLOAD: TSS INTERRUPT RETURN
EOF
else
    cat > "$work/expected-markers" <<'EOF'
MINIX AMD64 EFI SMOKE: ENTRY
MINIX AMD64 EFI SMOKE: EXITED BOOT SERVICES
MINIX AMD64 ELF64 PAYLOAD: NATIVE ENTRY ABI
MINIX AMD64 ELF64 PAYLOAD: FIRMWARE MEMORY INVENTORY
MINIX AMD64 ELF64 PAYLOAD: NORMALIZED MEMORY REGIONS
MINIX AMD64 ELF64 PAYLOAD: OWNED REGION PLAN
MINIX AMD64 ELF64 PAYLOAD: OWNED STACK AND MAP
MINIX AMD64 ELF64 PAYLOAD: NATIVE CPU FEATURES
MINIX AMD64 ELF64 PAYLOAD: PHYSICAL MEMORY ACCOUNTING
MINIX AMD64 ELF64 PAYLOAD: PRIVATE PAGE TABLES ACTIVE
MINIX AMD64 ELF64 PAYLOAD: GDT IDT AND LOCAL INTERRUPT RETURN
EOF
fi
if [ "$MINIX_BOOT_PAIR" = 1 ]; then
    sed -i '/CPL3 TSS STACK AND IRETQ RETURN/d' "$work/expected-markers"
    cat >> "$work/expected-markers" <<'EOF'
MINIX AMD64 ELF64 PAYLOAD: TWO PRIVATE USER ROOTS
MINIX amd64 userland
AMD64 PAIR: SIX REPLIES AND CLIENT EXIT 0
EOF
fi
if [ -n "$MINIX_CORE_SDK" ]; then
    sed -i '/TWO PRIVATE USER ROOTS/a AMD64 CORE: PROC INIT AND RUN QUEUES' "$work/expected-markers"
    sed -i '/PROC INIT AND RUN QUEUES/a AMD64 CORE: PIT IRQ0 ACTIVE' "$work/expected-markers"
    sed -i '/PIT IRQ0 ACTIVE/i AMD64 CORE: IPC MASKS VERIFIED' "$work/expected-markers"
    printf '%s\n' 'MINIX amd64 diagnostic monitor' 'AMD64 CORE: HALTED' >> "$work/expected-markers"
    sed -i '/SIX REPLIES/i AMD64 CORE: SIX MINIX IPC ROUND TRIPS' "$work/expected-markers"
fi
# Refuse missing, duplicated or out-of-order expected markers; unrelated
# firmware diagnostics do not count as evidence. Strip CR from serial lines.
observe_markers()
{
    awk 'NR==FNR { expected[++n]=$0; known[$0]=1; next }
        { sub(/\r$/, "", $0) }
        $0 in known { if ($0 != expected[++state]) bad=1 }
        END { exit (bad || n==0 || state!=n) }' "$work/expected-markers" "$1"
}


# These are parser fixtures, not a guest boot. Fail if incomplete, reordered
# or repeated evidence can be counted.
awk '{ printf "%s\r\n", $0 }' "$work/expected-markers" > "$work/marker-positive"
observe_markers "$work/marker-positive"
awk 'NR>1' "$work/expected-markers" > "$work/marker-missing"
if observe_markers "$work/marker-missing"; then exit 1; fi
awk 'NR==1 { first=$0; next } NR==2 { print; print first; next } { print }' "$work/expected-markers" > "$work/marker-reordered"
if observe_markers "$work/marker-reordered"; then exit 1; fi
awk 'NR==1 { print } { print }' "$work/expected-markers" > "$work/marker-duplicate"
if observe_markers "$work/marker-duplicate"; then exit 1; fi
: > "$work/marker-empty"
if observe_markers "$work/marker-empty"; then exit 1; fi
echo "PASS: $variant marker parser (one positive, four negative fixtures)"

# Build a distinct position-independent ELF64 payload, then embed it in
# the native EFI application. No arbitrary file input is accepted.
compile()
{
    ${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -ffreestanding \
        -fno-stack-protector -fno-asynchronous-unwind-tables \
        -fno-unwind-tables -fno-builtin -mno-red-zone -fpie -fno-ident -I minix/kernel/arch/x86_64/include "$@"
}
if [ "$variant" = native-tss ]; then
    sh minix/kernel/arch/x86_64/experimental/build_bootstrap.sh --native-tss "$work"
elif [ "$variant" = native-user ]; then
    sh minix/kernel/arch/x86_64/experimental/build_bootstrap.sh --native-user "$work"
else
    sh minix/kernel/arch/x86_64/experimental/build_bootstrap.sh "$work"
fi
# Separately compiled native diagnostic module. It is not linked into
# the one-page runtime payload and does not change any memory policy.
arch=minix/kernel/arch/x86_64
mkdir "$work/diagnostics"
sh "$arch/experimental/build_diagnostics.sh" both "$work/diagnostics"
${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=undefined \
    -I "$arch/include" -I sys/external/bsd/gnu-efi/dist/inc \
    "$arch/experimental/bootstrap_memory_type.c" \
    "$arch/experimental/bootstrap_memory_type_test.c" -o "$work/memory-type-test"
"$work/memory-type-test"
${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=undefined \
    -I minix/kernel/arch/x86_64/include \
    minix/kernel/arch/x86_64/experimental/bootstrap_entry_test.c -o "$work/entry-test"
"$work/entry-test"
${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=undefined \
    -I minix/kernel/arch/x86_64/include \
    minix/kernel/arch/x86_64/experimental/paging_math_test.c -o "$work/paging-math-test"
"$work/paging-math-test"
${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=undefined \
    -I minix/kernel/arch/x86_64/include \
    minix/kernel/arch/x86_64/experimental/paging_budget.c \
    minix/kernel/arch/x86_64/experimental/paging_budget_test.c -o "$work/paging-budget-test"
"$work/paging-budget-test"
${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=undefined \
    -I minix/kernel/arch/x86_64/include \
    minix/kernel/arch/x86_64/experimental/paging_entry.c \
    minix/kernel/arch/x86_64/experimental/paging_entry_test.c -o "$work/paging-entry-test"
"$work/paging-entry-test"
${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=undefined \
    -I minix/kernel/arch/x86_64/include \
    minix/kernel/arch/x86_64/experimental/bootstrap_owned_layout.c \
    minix/kernel/arch/x86_64/experimental/paging_entry.c \
    minix/kernel/arch/x86_64/experimental/bootstrap_owned_leaf.c \
    minix/kernel/arch/x86_64/experimental/bootstrap_owned_leaf_test.c -o "$work/owned-leaf-test"
"$work/owned-leaf-test"
${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=undefined \
    -I minix/kernel/arch/x86_64/include \
    minix/kernel/arch/x86_64/experimental/bootstrap_cpu_features.c \
    minix/kernel/arch/x86_64/experimental/bootstrap_cpu_features_test.c -o "$work/cpu-features-test"
"$work/cpu-features-test"
${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=undefined \
    -I minix/kernel/arch/x86_64/include \
    minix/kernel/arch/x86_64/experimental/bootstrap_memory.c \
    minix/kernel/arch/x86_64/experimental/bootstrap_memory_test.c -o "$work/memory-test"
"$work/memory-test"
${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=undefined \
    -I minix/kernel/arch/x86_64/include \
    minix/kernel/arch/x86_64/experimental/bootstrap_memory_accounting.c \
    minix/kernel/arch/x86_64/experimental/bootstrap_memory_accounting_test.c -o "$work/memory-account-test"
"$work/memory-account-test"
${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=undefined \
    -I minix/kernel/arch/x86_64/include \
    releasetools/amd64_boot_smoke/cpu_tables.c \
    releasetools/amd64_boot_smoke/cpu_tables_test.c -o "$work/cpu-test"
"$work/cpu-test"
${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=undefined \
    -I minix/kernel/arch/x86_64/include \
    -DSMOKE_PAGING_TEST_BOTH \
    releasetools/amd64_boot_smoke/private_paging.c \
    minix/kernel/arch/x86_64/experimental/bootstrap_owned_layout.c \
    minix/kernel/arch/x86_64/experimental/paging_budget.c \
    minix/kernel/arch/x86_64/experimental/paging_entry.c \
    minix/kernel/arch/x86_64/experimental/bootstrap_owned_leaf.c \
    releasetools/amd64_boot_smoke/private_paging_test.c -o "$work/pt-test"
"$work/pt-test"
if [ "$variant" = native-user ]; then
    ${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=undefined \
        -I minix/kernel/arch/x86_64/include -DMINIX_NATIVE_TSS_SMOKE -DMINIX_NATIVE_USER_SMOKE \
        releasetools/amd64_boot_smoke/private_paging.c \
        minix/kernel/arch/x86_64/experimental/bootstrap_owned_layout.c \
        minix/kernel/arch/x86_64/experimental/paging_budget.c \
        minix/kernel/arch/x86_64/experimental/paging_entry.c \
        minix/kernel/arch/x86_64/experimental/bootstrap_owned_leaf.c \
        releasetools/amd64_boot_smoke/user_paging_test.c -o "$work/user-paging-test"
    "$work/user-paging-test"
    set -- -DMINIX_NATIVE_USER_SMOKE
    if [ -n "$MINIX_CORE_SDK" ]; then set -- "$@" -DMINIX_BOOT_CORE; fi
    if [ "$MINIX_BOOT_PAIR" = 1 ]; then set -- "$@" -DMINIX_BOOT_PAIR; fi
    if [ "$MINIX_BOOT_PAIR" = 1 ]; then
        ${CC:-cc} -m64 -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=undefined \
            -I "$arch/include" -I releasetools/amd64_boot_smoke "$@" -DMINIX_NATIVE_TSS_SMOKE \
            releasetools/amd64_boot_smoke/private_paging.c \
            "$arch/experimental/bootstrap_owned_layout.c" "$arch/experimental/paging_budget.c" \
            "$arch/experimental/paging_entry.c" "$arch/experimental/bootstrap_owned_leaf.c" \
            releasetools/amd64_boot_pair/paging_test.c -o "$work/pair-paging"
        "$work/pair-paging"
    fi
else
    set --
fi
${CC:-cc} -m64 -c -x assembler-with-cpp "-DPAYLOAD_FILE=\"$work/payload.elf\"" \
    releasetools/amd64_boot_smoke/embed.S -o "$work/embed.o"
${CC:-cc} -m64 -c releasetools/amd64_boot_smoke/handoff.S -o "$work/handoff.o"
compile "$@" -fshort-wchar -DGNU_EFI_USE_MS_ABI \
    -I sys/external/bsd/gnu-efi/dist/inc \
    -c releasetools/amd64_boot_smoke/entry.c -o "$work/entry.o"
${LD:-ld} -m elf_x86_64 -e efi_main -nostdlib --fatal-warnings \
    -o "$work/entry.elf" "$work/entry.o" "$work/embed.o" "$work/handoff.o"
${READELF:-readelf} -h "$work/entry.elf" > "$work/elf.txt"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf.txt"
grep -Eq 'Machine:[[:space:]]+Advanced Micro Devices X86-64' "$work/elf.txt"
grep -Eq 'Type:[[:space:]]+EXEC' "$work/elf.txt"
${READELF:-readelf} -l "$work/entry.elf" > "$work/elf-load.txt"
! grep -q INTERP "$work/elf-load.txt"
${NM:-nm} -u "$work/entry.elf" > "$work/elf-undefined.txt"
[ ! -s "$work/elf-undefined.txt" ]

mkdir -p "$work/esp/EFI/BOOT"
image="$work/esp/EFI/BOOT/BOOTX64.EFI"
${LD:-ld} -mi386pep --subsystem 10 --entry efi_main \
    --enable-reloc-section --no-insert-timestamp -nostdlib \
    --fatal-warnings -o "$image" "$work/entry.o" "$work/embed.o" "$work/handoff.o"
${OBJDUMP:-objdump} -p "$image" > "$work/pe.txt"
grep -Fq 'file format pei-x86-64' "$work/pe.txt"
grep -Eq 'Magic[[:space:]]+020b' "$work/pe.txt"
grep -Eq 'Subsystem[[:space:]]+0000000a[[:space:]]+\(EFI application\)' "$work/pe.txt"
grep -Eq 'AddressOfEntryPoint[[:space:]]+0*[1-9a-fA-F][0-9a-fA-F]*' "$work/pe.txt"
grep -Eq 'DIR64' "$work/pe.txt"
! grep -q 'DLL Name:' "$work/pe.txt"
echo 'PASS: separate relocation-free ELF64 payload, native ELF64 loader object and PE32+ EFI application'
if [ "$MINIX_BOOT_PAIR" = 1 ] && [ -n "${PAIR_OUT:-}" ]; then
    mkdir -p "$PAIR_OUT/EFI/BOOT"
    cp "$image" "$PAIR_OUT/EFI/BOOT/BOOTX64.EFI"
    if [ -n "$MINIX_CORE_SDK" ]; then
        cp releasetools/amd64_boot_pair/run-core.sh releasetools/amd64_boot_pair/CORE.md "$PAIR_OUT/"
    fi
fi
if [ "$mode" = --build-only ]; then
    echo 'Runtime not requested; EFI entry not yet executed.'
    exit 0
fi

# QEMU is required for this mode, not a silently skipped test. Custom
# firmware paths must be supplied as a matching code+variable pair.
qemu=${QEMU:-qemu-system-x86_64}
command -v "$qemu" >/dev/null 2>&1 || { echo 'QEMU unavailable' >&2; exit 1; }
code=${OVMF_CODE:-}
vars=${OVMF_VARS:-}
if [ -z "$code" ] && [ -z "$vars" ]; then
    for dir in /usr/share/OVMF /usr/share/edk2/ovmf; do
        for suffix in _4M ''; do
            if [ -r "$dir/OVMF_CODE$suffix.fd" ] && [ -r "$dir/OVMF_VARS$suffix.fd" ]; then
                code="$dir/OVMF_CODE$suffix.fd"
                vars="$dir/OVMF_VARS$suffix.fd"
                break 2
            fi
        done
    done
fi
[ -n "$code" ] && [ -n "$vars" ] && [ -r "$code" ] && [ -r "$vars" ] || {
    echo 'Matching non-Secure-Boot OVMF_CODE and OVMF_VARS images required' >&2
    exit 1
}
run_case()
{
    label=$1
    machine=$2
    memory=$3
    case_dir="$work/$label"
    mkdir -p "$case_dir/esp/EFI/BOOT"
    cp "$image" "$case_dir/esp/EFI/BOOT/BOOTX64.EFI"
    cp "$vars" "$case_dir/vars.fd"
    echo "QEMU smoke case: $label ($machine, ${memory} MiB, fresh variable store)"
    # No physical disk, network, installer or i386 release; each case uses
    # an independent temporary EFI volume and copied OVMF variable store.
    # Run sequentially with one vCPU and TCG, without requiring KVM.
    set --
    if [ "$variant" != legacy ]; then
        set -- -d int,cpu_reset -D "$case_dir/cpu.log"
    fi
    serial="file:$case_dir/serial.log"
    if [ -n "$MINIX_CORE_SDK" ]; then
        serial="unix:$case_dir/console,server=on,wait=on"
    fi
    "$qemu" -machine "$machine,accel=tcg" -cpu qemu64 -smp 1 -m "$memory" \
        -display none -monitor none -net none -no-reboot -no-shutdown \
        -drive "if=pflash,format=raw,readonly=on,file=$code" \
        -drive "if=pflash,format=raw,file=$case_dir/vars.fd" \
        -drive "if=ide,format=raw,file=fat:rw:$case_dir/esp" \
        -serial "$serial" "$@" > "$case_dir/qemu.log" 2>&1 &
    qpid=$!
    count=0
    if [ -n "$MINIX_CORE_SDK" ]; then
        if ! python3 releasetools/amd64_boot_pair/serial_test.py "$case_dir"; then
            count=90
        fi
    fi
    while [ "$count" -lt 90 ]; do
        if [ -f "$case_dir/serial.log" ] && observe_markers "$case_dir/serial.log"; then
            echo "PASS: ordered native EFI/$variant ELF64 payload markers in QEMU (one vCPU)"
            tr -d "\r" < "$case_dir/serial.log" | grep -Fx -f "$work/expected-markers"
            stop_qemu
            if [ "$MINIX_BOOT_PAIR" = 1 ] && [ -n "${PAIR_OUT:-}" ]; then
                cp "$case_dir/serial.log" "$PAIR_OUT/$label.log"
            fi
            return 0
        fi
        kill -0 "$qpid" 2>/dev/null || break
        sleep 1
        count=$((count + 1))
    done
    stop_qemu
    cat "$case_dir/qemu.log" >&2
    if [ "$variant" != legacy ] && [ -f "$case_dir/cpu.log" ]; then
        echo "Last virtual CPU exception/reset diagnostics:" >&2
        tail -100 "$case_dir/cpu.log" >&2
    fi
    [ ! -f "$case_dir/serial.log" ] || cat "$case_dir/serial.log" >&2
    echo "FAIL ($label): incomplete or unordered $variant EFI payload evidence" >&2
    return 1
}

# Keep the original one-case runtime entry point. The opt-in matrix
# builds the same EFI image once and resets firmware state each time.
run_case q35-default q35 256
if [ "$MINIX_BOOT_PAIR" = 1 ]; then
    run_case i440fx-512 pc 512
    run_case q35-6144 q35 6144
fi
if [ "$mode" = --qemu-matrix ]; then
    run_case i440fx-512 pc 512
    run_case q35-2048 q35 2048
    run_case q35-6144 q35 6144
    run_case q35-default-repeat q35 256
    echo 'PASS: five independent QEMU EFI smoke cases (same eleven ordered markers per case)'
fi
