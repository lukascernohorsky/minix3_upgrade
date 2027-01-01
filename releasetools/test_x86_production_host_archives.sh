#!/bin/sh
# Require both real production NBMake archive builds, not the target-Clang
# variant of this test. Host AMD64 execution is not execution in MINIX.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 PATH_TO_NBMAKE" >&2; exit 2; }
[ "$(uname -m)" = x86_64 ] || { echo "x86_64 host required" >&2; exit 2; }
# Refuse mixed qualification modes rather than silently skipping the gates.
for value in "${X86_TARGET_CLANG:-}" "${X86_BINUTILS32:-}" "${X86_BINUTILS64:-}"; do
    [ -z "$value" ] || { echo "Production host archive lane must use host tools" >&2; exit 2; }
done
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
work=$(mktemp -d)
log="$work/build.log"
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cd "$(dirname "$0")/.."
if ! sh releasetools/test_x86_archive_build_integrity.sh "$nbmake" > "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_service_build_graph.sh "$nbmake" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_i386_kernel_generated_headers.sh "$nbmake" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_mthread_archive.sh "$nbmake" --host-check >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_compiler_rt_manifest.sh "$nbmake" "$work/runtime" >> "$log" 2>&1; then
    cat "$log"
    exit 1
fi
if ! sh releasetools/test_x86_native_string_manifest.sh "$nbmake" "$work/string" >> "$log" 2>&1; then
    cat "$log"
    exit 1
fi
if ! sh releasetools/test_x86_native_stdio_manifest.sh "$nbmake" "$work/string" "$work/stdio" >> "$log" 2>&1; then
    cat "$log"
    exit 1
fi
if ! sh releasetools/test_x86_native_numeric_manifest.sh "$nbmake" "$work/string" "$work/stdio" "$work/runtime" "$work/numeric" >> "$log" 2>&1; then
    cat "$log"
    exit 1
fi
if ! sh releasetools/test_x86_native_locale_manifest.sh "$nbmake" "$work/string" "$work/stdio" "$work/runtime" "$work/numeric" "$work/locale" >> "$log" 2>&1; then
    cat "$log"
    exit 1
fi
if ! sh releasetools/test_x86_native_time_manifest.sh "$nbmake" "$work/runtime" "$work/string" "$work/stdio" "$work/numeric" "$work/locale" "$work/timeutil" >> "$log" 2>&1; then
    cat "$log"
    exit 1
fi
if ! X86_CSU_EXPORT_DIR="$work/csu" sh releasetools/test_x86_native_csu_build.sh "$nbmake" --host-check >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! X86_HEADERS_EXPORT_DIR="$work/headers" sh releasetools/test_x86_native_install_headers.sh "$nbmake" --host-check >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_ahci_driver.sh "$nbmake" "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_random_driver.sh "$nbmake" "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_acpica.sh "$nbmake" "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
( export X86_IPC_PAYLOAD=120 X86_HEADERS_EXPORT_DIR="$work/ahci-headers120"
  if ! sh releasetools/test_x86_native_install_headers.sh "$nbmake" --host-check > "$work/ahci-headers120.log" 2>&1; then cat "$work/ahci-headers120.log"; exit 1; fi
  if ! sh releasetools/test_x86_native_ahci_driver.sh "$nbmake" "$work/ahci-headers120" >> "$log" 2>&1; then cat "$log"; exit 1; fi
  if ! sh releasetools/test_x86_native_random_driver.sh "$nbmake" "$work/ahci-headers120" >> "$log" 2>&1; then cat "$log"; exit 1; fi
  if ! sh releasetools/test_x86_native_acpica.sh "$nbmake" "$work/ahci-headers120" >> "$log" 2>&1; then cat "$log"; exit 1; fi )
if ! sh releasetools/test_x86_native_ipc_wire.sh "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_ipc_selector.sh "$nbmake" "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_ipc_compact.sh "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_service_components.sh "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_libsys_components.sh "$nbmake" "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_tty_production.sh "$nbmake" "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_ipc_path.sh "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_ipc_mount.sh "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_libminc_manifest.sh "$nbmake" "$work/headers" --host-check >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_libsys_helpers.sh "$nbmake" "$work/headers" --host-check >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_libsys_diagnostics.sh "$nbmake" "$work/headers" --host-check >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_diagnostic_output.sh "$nbmake" "$work/headers" --host-check >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_ucontext_generator.sh "$nbmake" "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_procoffsets_generator.sh "$nbmake" "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_cpuavg.sh "$nbmake" "$work/headers" --host-check >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_libtimers_archive.sh "$nbmake" "$work/headers" --host-check >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_path_archives.sh "$nbmake" "$work/headers" --host-check >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_ioctl_header_order.sh "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_terminal_generators.sh "$nbmake" "$work/headers" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_staged_sdk.sh "$work/headers" "$work/csu" "$work/runtime" "$work/string" "$work/stdio" "$work/numeric" "$work/locale" "$work/timeutil" >> "$log" 2>&1; then
    cat "$log"; exit 1
fi
if ! sh releasetools/test_x86_native_component_sdk.sh "$work/runtime" "$work/string" "$work/stdio" "$work/numeric" "$work/locale" "$work/timeutil" >> "$log" 2>&1; then
    cat "$log"
    exit 1
fi
cat "$log"
test "$(grep -Fxc 'PASS: host-model GCC actual i386 ucontext offset generation (18 unchanged definitions, atomic failure), i386/ARM unchanged source graphs; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC actual i386 kernel process-offset generation (15 unchanged definitions in each UP/SMP layout, atomic failure, bitcode flag retained); no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-ABI ELF64 actual 64-byte message and asynchronous-entry byte preservation' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-ABI ELF64 actual 128-byte message and asynchronous-entry byte preservation' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC actual independent 56/120 AMD64 SDKs, wrong SDK rejection and unchanged i386 profile' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF64 actual VFS/fsdriver/MIB 47/47 objects; 0 named native dependencies' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC ELF64 actual VFS/fsdriver/MIB 47/47 objects; 0 named native dependencies' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF32 actual VFS/fsdriver/MIB 47/47 objects; 0 named native dependencies' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC ELF64 actual clock_time and full-width rate fixture; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF64 actual clock_time and full-width rate fixture; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-ABI ELF64 real proc snapshot status/precedence and ordinary FXSAVE64 round trip' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-ABI ELF64 real proc snapshot status/precedence and ordinary FXSAVE64 round trip' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC actual AMD64 proc genassym smp payload 120: #define proc_SIZEOF 1008; 30 verified definitions' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC actual AMD64 proc genassym up payload 120: #define proc_SIZEOF 992; 30 verified definitions' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC actual AMD64 proc genassym smp payload 56: #define proc_SIZEOF 816; 30 verified definitions' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC actual AMD64 proc genassym up payload 56: #define proc_SIZEOF 800; 30 verified definitions' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC actual AMD64 proc object, common snapshot exporter and native FXSAVE64 primitives; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC actual AMD64 proc object, common snapshot exporter and native FXSAVE64 primitives; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC exact REX.W FXSAVE64 and FXRSTOR64 instruction encodings' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC exact REX.W FXSAVE64 and FXRSTOR64 instruction encodings' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC ELF64 actual native GDT/TSS/IDT construction; no table activation' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF64 actual native GDT/TSS/IDT construction; no table activation' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC ELF64 actual user-return shape and native CPU-table activation/readback instructions; no privileged execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF64 actual user-return shape and native CPU-table activation/readback instructions; no privileged execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-ABI ELF64 actual proc-owned frame, endpoint generation, selector, flags and canonical address checks' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-ABI ELF64 actual proc-owned frame, endpoint generation, selector, flags and canonical address checks' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-ABI ELF64 exact ring-0/ring-3 GDT, TSS and IDT bytes and invalid-input preservation' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-ABI ELF64 exact ring-0/ring-3 GDT, TSS and IDT bytes and invalid-input preservation' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-ABI ELF64 actual GPR save/restore macros and 160-byte core frame round trip' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-ABI ELF64 actual GPR save/restore macros and 160-byte core frame round trip' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC ELF64 actual native user-frame boundary and saved-register layout; checked dispatch/return imports remain' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF64 actual native user-frame boundary and saved-register layout; checked dispatch/return imports remain' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-ABI ELF64 actual snapshot GETINFO caller retains two records, full counters and errors' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-ABI ELF64 actual snapshot GETINFO caller retains two records, full counters and errors' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC ELF32 real kernel process snapshot exporter and ELF64 typed GETINFO client; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF32 real kernel process snapshot exporter and ELF64 typed GETINFO client; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-ABI ELF64 actual SEF narrow state lookup preserves full-width source/destination and error' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-ABI ELF64 actual SEF narrow state lookup preserves full-width source/destination and error' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-ABI ELF64 actual VMCTL caller preserves addresses, lengths, signed endpoints and status' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-ABI ELF64 actual VMCTL caller preserves addresses, lengths, signed endpoints and status' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC ELF64 actual SEF state and GETINFO callers; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF64 actual SEF state and GETINFO callers; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC ELF64 actual VMCTL caller and typed kernel reply encoder; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF64 actual VMCTL caller and typed kernel reply encoder; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC ELF64 actual libsys 123/123 production objects; 0 named native dependencies' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF64 actual libsys 123/123 production objects; 0 named native dependencies' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF32 actual libsys 135/135 production objects; 0 named native dependencies' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF64 actual libexec 2/2 production objects and typed metadata fixture; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC ELF64 actual libexec 2/2 production objects and typed metadata fixture; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-ABI ELF64 actual loader header bounds, machine/class, full-width mmap remainder and callback order' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-ABI ELF64 actual loader header bounds, machine/class, full-width mmap remainder and callback order' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC ELF64 complete actual installed IPC header, 128-byte message and checked typed capacity; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC ELF64 eleven actual MINIX IPC consumer objects with real provider imports; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-model GCC ELF64 actual 96-byte mount payload and full native widths; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: host-ABI ELF64 actual mount representation retains full native length values' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF32 actual VFS lookup and MIB producer/consumer syntax' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-ABI ELF64 actual sysctl sender with synchronous local mock, lengths 0..9 and full-width values; legacy retained fields' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF32 actual pathname sender and receiver syntax; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-ABI ELF64 actual pathname helper short/40/41 byte and roundtrip boundary checks' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-model GCC ELF32 actual mount sender and receiver syntax with receiver bound assertion; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: host-ABI ELF64 actual mount length helper preserves 65537 values and rejects overflow by sentinel' "$log")" -eq 1
for bits in 32 64; do
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits complete actual installed IPC header, 64-byte message and checked typed capacity; no target execution" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits five actual compact payloads and actual sysctl sender object; no target execution" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits actual 56-byte pathname payload and native-width representation helper; no target execution" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits actual 56-byte mount payload and checked length encoding; no target execution" "$log")" -eq 1
done
test "$(grep -Fxc 'PASS: actual i386 kernel diagnostic headers, recursive source dependencies, checked regeneration and atomic failure' "$log")" -eq 1
for arch in i386 earm; do
    test "$(grep -Fxc "PASS: $arch actual kernel diagnostic source commands and unchanged ordered object graphs (native and bitcode metadata only)" "$log")" -eq 1
done
test "$(grep -Fxc 'PASS: i386 production kernel link dependencies include libraries and linker script' "$log")" -eq 1
test "$(grep -Fxc 'PASS: i386 11 actual production service link dependency manifests (no target link or execution)' "$log")" -eq 1
test "$(grep -Fxc 'PASS: x86_64 11 actual production service link dependency manifests (no target link or execution)' "$log")" -eq 1
for arch in i386 x86_64; do
    test "$(grep -Fxc "PASS: $arch actual VM source graph (25 shared + selected backend and native-only core where applicable; no VM build)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: $arch actual selected VM page-table source path (no cross-architecture fallback)" "$log")" -eq 1
done
for bits in 32 64; do
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits four production libsys diagnostic objects and staged declarations (real providers retained; no execution)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits three real production libminc diagnostic output objects (console provider retained; no execution)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits actual production kernel/MIB cpuavg object and staged typed client (four resolved imports; no target execution)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits actual libsys service timer wrapper with real libtimers archive (clock/alarm/panic imports retained; no execution)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits shared production libminc architecture archive (17 objects; no execution)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: ELF$bits actual installed machine ELF format matches target class, machine, byte order and version" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits four production libsys helper objects and staged-header link (service imports retained)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits complete production libtimers archive (3 objects), staged client and missing-library control (no execution)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits production libc pattern and directory archive (17 objects), staged client and missing-library control (OS imports retained)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: ELF$bits actual MINIX public header manifest covered exactly once by minix-comp set" "$log")" -eq 1
    test "$(grep -Fxc "PASS: ELF$bits eight inherited ioctl header orders preserve request values (strict compile-only)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits complete production terminfo archive and staged-header demand link (OS imports retained)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits complete production libcurses archive (92 objects) and terminfo-linked staged client" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits complete production form (14) and menu (7) archives, four terminal dependency omission controls" "$log")" -eq 1
    test "$(grep -Fxc "PASS: ELF$bits curses fileio version header generated in private object directory from shlib_version" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits complete production libl archive (2 objects), libfl alias manifest and lexer import" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits production lexer main uses hosted mode with strict prototypes" "$log")" -eq 1
    test "$(grep -Fxc "PASS: ELF$bits production libedit 25-object manifest and six generated headers (host GCC archive not qualified)" "$log")" -eq 1
done
test "$(grep -Fxc 'PASS: ELF32 actual libminc production ordered object manifests (142 native, 274 bitcode graph; no duplicates)' "$log")" -eq 1
test "$(grep -Fxc 'PASS: ELF64 actual libminc production ordered object manifests (143 native, 276 bitcode graph; no duplicates)' "$log")" -eq 1
test "$(grep -Fxc "PASS: host-ABI ELF64 pure production integer square root at all 65535 square boundaries" "$log")" -eq 1
test "$(grep -Fxc "PASS: host-ABI ELF64 production CPU usage initialization, read-only snapshot, full utilization and idle decay" "$log")" -eq 1
test "$(grep -Fxc 'PASS: production host libnbcompat (111 objects), nbperf (6 objects), nbtic (3 objects) and actual installation' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual production terminfo generators emit identical hash, termcap and compiled terminal tables for both x86 paths' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual production libedit generators emit identical six headers for both x86 paths' "$log")" -eq 1
test "$(grep -Fxc 'PASS: production host nbyacc (14 objects), nblex (21 objects) and actual installation' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual production shell generators emit identical nine files and object manifests for both x86 paths' "$log")" -eq 1
for bits in 32 64; do
    test "$(grep -Fxc "PASS: ELF$bits production shell 31-object manifest, three terminal dependencies and nine generated files" "$log")" -eq 1
    test "$(grep -Fxc "PASS: host-model GCC ELF$bits strict 28 shell objects including eval (three inherited warning blockers excluded, native requires 31)" "$log")" -eq 1
done
for marker in \
    'PASS: ELF32 production bsd.lib.mk static archive (28 objects)' \
    'PASS: ELF64 production bsd.lib.mk static archive (32 objects)' \
    'PASS: ELF32 production stdlib component (13 objects), exact manifest and closed runtime link' \
    'PASS: ELF64 production stdlib component (12 objects), exact manifest and closed runtime link' \
    'PASS: host-ABI ELF64 production stdlib arithmetic, sorting/search and queue operations' \
    'PASS: ELF32 production string component (58 objects), exact manifest and closed link' \
    'PASS: ELF64 production string component (58 objects), exact manifest and closed link' \
    'PASS: host-ABI ELF64 production string narrow/wide text and copy operations' \
    'PASS: ELF32 production stdio AUDIT archive (102 objects), exact manifest, target FILE layout and ordinary typed client' \
    'PASS: ELF64 production stdio AUDIT archive (102 objects), exact manifest, target FILE layout and ordinary typed client' \
    'PASS: ELF32 stdio + production string link resolved exactly eight target imports' \
    'PASS: ELF64 stdio + production string link resolved exactly eight target imports' \
    'PASS: ELF32 production numeric conversion archive (62 objects), exact manifest, target typed client and dependency inventory' \
    'PASS: ELF64 production numeric conversion archive (62 objects), exact manifest, target typed client and dependency inventory' \
    'PASS: ELF32 numeric + stdio + string + compiler-rt target link resolved sixteen original imports and closed arithmetic dependencies' \
    'PASS: ELF64 numeric + stdio + string + compiler-rt target link resolved sixteen original imports and closed arithmetic dependencies' \
    'PASS: ELF32 production locale and multibyte component (68 objects), exact manifest, target typed client and dependency inventory' \
    'PASS: ELF64 production locale and multibyte component (68 objects), exact manifest, target typed client and dependency inventory' \
    'PASS: ELF32 locale + numeric + stdio + string + compiler-rt resolved 26 original imports and closed Citrus dependencies' \
    'PASS: ELF64 locale + numeric + stdio + string + compiler-rt resolved 26 original imports and closed Citrus dependencies' \
    'PASS: ELF32 production time and rounding components (6+1 objects)' \
    'PASS: ELF64 production time and rounding components (6+1 objects)' \
    'PASS: host-ABI ELF64 production difftime and ordinary floating-point rounding' \
    'PASS: ELF32 production ordinary utility component (18 objects)' \
    'PASS: ELF64 production ordinary utility component (18 objects)' \
    'PASS: ELF32 relocated component SDK preserves 327 libc, 28 runtime and 1 math members' \
    'PASS: ELF64 relocated component SDK preserves 326 libc, 32 runtime and 1 math members' \
    'PASS: ELF32 demand-linked SDK client closed without target OS imports' \
    'PASS: ELF64 demand-linked SDK client closed without target OS imports' \
    'PASS: ELF32 static SDK closure detects both missing library controls' \
    'PASS: ELF64 static SDK closure detects both missing library controls' \
    'PASS: host-ABI ELF64 relocated SDK ordinary static client'
do
    [ "$(grep -Fxc "$marker" "$log")" -eq 1 ] || {
        printf 'Missing or repeated qualification marker: %s\n' "$marker" >&2
        exit 1
    }
done
for bits in 32 64; do
    for marker in \
        "PASS: host-model GCC ELF$bits complete production CSU all (8 objects; unresolved profiling imports retained)" \
        "PASS: host-model GCC ELF$bits ordinary client from actual installed public header subset (no source fallback)" \
        "PASS: host-model GCC ELF$bits relocated staged SDK, actual startup and component libraries (OS imports retained)"; do
        test "$(grep -Fxc "$marker" "$log")" -eq 1
    done
done
for marker in \
    "PASS: actual archive recipe two-object build and seven failed ordering/tool/member cases" \
    "PASS: host-model GCC ELF32 complete MINIX makecontext declaration" \
    "PASS: host-model GCC ELF64 complete MINIX makecontext declaration" \
    "PASS: host-model GCC ELF32 actual DDEKit variadic makecontext declaration (compile-only)" \
    "PASS: host-model GCC ELF64 actual DDEKit variadic makecontext declaration (compile-only)" \
    "PASS: host-model GCC ELF64 complete production libmthread archive (13 objects; no execution)" \
    "PASS: host-model GCC ELF32 complete production libmthread archive (11 objects; no execution)"; do
    test "$(grep -Fxc "$marker" "$log")" -eq 1
done
for prefix in '' 'IPC120: '; do
    test "$(grep -Fxc "${prefix}PASS: host-model GCC ELF64 actual VM four-level construction core, fifteen public functions, no target execution" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: host-model GCC ELF64 actual VM logical range adapter linked to four-level core; no target execution" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: host-model GCC ELF64 actual VM activation preparation and physical root publication" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: host-model GCC ELF64 actual native boot-image allocator/loader and VM core linked; no target execution" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: host-model GCC ELF64 actual native boot-service and shared stack ABI linked; no target execution" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: actual host-ABI native eager boot image, independent RX/RO/RW/NX payload and zero stack, rollback and sealed lifecycle" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: actual host-ABI service stack across two pages, argc/argv/envp, ps_strings, explicit top and failure rollback" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: actual native VM activation rejects missing roles, wrong frames, COW write and overlapping spans; seals only complete exact mappings" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: host-model GCC ELF64 actual kernel boot memory planner and kinfo publication objects" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: host-model GCC ELF64 actual kernel native CR3 selection object and closed client" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: actual native CR3 check validates width, owned arena, CPU mode and expected root without privileged host execution" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: actual producer and VM consumer agree; reservations, 4 GiB boundary, capacity, malformed input, atomic publication" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: host-ABI ELF64 native load preflight, executable intent, BSS and callback failures" "$log")" -eq 1
    for bits in 32 64; do
        test "$(grep -Fxc "${prefix}PASS: host-model GCC ELF$bits actual stack construction and execve callers use installed full-width interface" "$log")" -eq 1
    done
    test "$(grep -Fxc "${prefix}PASS: host-ABI ELF64 actual high stack, argc/argv/envp, ps_strings, aux area and 16-byte alignment" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: host-model ELF32 closed stack fixture link; no target execution" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: host-ABI native VM adapter actual prepare, permissions, COW verify, clear and sealed lifecycle" "$log")" -eq 1
    for bits in 32 64; do
        test "$(grep -Fxc "${prefix}PASS: host-model GCC ELF$bits actual VM region AVL 16 public functions; no target execution" "$log")" -eq 1
    done
    test "$(grep -Fxc "${prefix}PASS: host-ABI ELF64 actual VM AVL high-address insertion, search, substitution, iteration and removal" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: host-ABI ELF64 VM AVL rejects a disposable truncated-comparator negative control" "$log")" -eq 1
done
test "$(grep -Fxc 'PASS: earm actual selected VM page-table source path (no cross-architecture fallback)' "$log")" -eq 1
for mode in UP SMP; do
    test "$(grep -Fxc "PASS: host-model GCC ELF32 IPC56 $mode actual production AHCI object and shared PCI/IRQ headers (no device activation)" "$log")" -eq 2
    test "$(grep -Fxc "PASS: host-model GCC ELF32 IPC56 $mode actual seven PCI objects and single ACL storage (relocatable only)" "$log")" -eq 2
    for payload in 56 120; do
        test "$(grep -Fxc "PASS: host-model GCC ELF64 IPC$payload $mode actual production AHCI object and shared PCI/IRQ headers (no device activation)" "$log")" -eq 1
        test "$(grep -Fxc "PASS: host-model GCC ELF64 IPC$payload $mode actual seven PCI objects and single ACL storage (relocatable only)" "$log")" -eq 1
    done
done
test "$(grep -Fxc 'PASS: host-model GCC ELF32 IPC56 actual 151 ACPICA objects, native widths and combined relocatable (no device activation)' "$log")" -eq 2
for payload in 56 120; do
    test "$(grep -Fxc "PASS: host-model GCC ELF64 IPC$payload actual 151 ACPICA objects, native widths and combined relocatable (no device activation)" "$log")" -eq 1
done
test "$(grep -Fxc 'PASS: host-model GCC ELF64 actual ACPICA native integer arithmetic (no service execution)' "$log")" -eq 2
echo 'PASS: all required production host archive qualification markers, including libtimers and libc paths'
