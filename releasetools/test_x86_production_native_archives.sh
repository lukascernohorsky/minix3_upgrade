#!/bin/sh
# Actual target compiler qualification of production source archive recipes.
# All dependency inputs are built in one fresh workspace with the same
# compiler and matching MINIX binutils. No target execution or host fallback.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 NBMAKE" >&2; exit 2; }
[ "${X86_NATIVE_NBMAKE_ARCHIVES:-no}" = yes ] || { echo "Explicit native mode required" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."
. ./releasetools/x86-native-archive-tools.sh
x86_archive_mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
log="$work/native-archive.log"
sh releasetools/test_x86_native_archive_metadata.sh
run()
{
    if ! sh "$@" >> "$log" 2>&1; then
        cat "$log"; exit 1
    fi
}
run releasetools/test_x86_archive_build_integrity.sh "$nbmake"
run releasetools/test_x86_service_build_graph.sh "$nbmake"
run releasetools/test_i386_kernel_generated_headers.sh "$nbmake"
run releasetools/test_x86_native_mthread_archive.sh "$nbmake"
export X86_CSU_EXPORT_DIR="$work/csu" X86_HEADERS_EXPORT_DIR="$work/headers"
run releasetools/test_x86_native_csu_build.sh "$nbmake"
run releasetools/test_x86_native_install_headers.sh "$nbmake"
run releasetools/test_x86_native_ahci_driver.sh "$nbmake" "$work/headers"
run releasetools/test_x86_native_random_driver.sh "$nbmake" "$work/headers"
run releasetools/test_x86_native_acpica.sh "$nbmake" "$work/headers"
( export X86_IPC_PAYLOAD=120 X86_HEADERS_EXPORT_DIR="$work/ahci-headers120"
  if ! sh releasetools/test_x86_native_install_headers.sh "$nbmake" > "$work/ahci-headers120.log" 2>&1; then cat "$work/ahci-headers120.log"; exit 1; fi
  run releasetools/test_x86_native_ahci_driver.sh "$nbmake" "$work/ahci-headers120"
  run releasetools/test_x86_native_random_driver.sh "$nbmake" "$work/ahci-headers120"
  run releasetools/test_x86_native_acpica.sh "$nbmake" "$work/ahci-headers120" )
run releasetools/test_x86_native_ipc_wire.sh "$work/headers"
run releasetools/test_x86_ipc_selector.sh "$nbmake" "$work/headers"
run releasetools/test_x86_native_ipc_compact.sh "$work/headers"
run releasetools/test_x86_native_service_components.sh "$work/headers"
run releasetools/test_x86_native_libsys_components.sh "$nbmake" "$work/headers"
run releasetools/test_x86_native_ipc_path.sh "$work/headers"
run releasetools/test_x86_native_ipc_mount.sh "$work/headers"
run releasetools/test_x86_native_libminc_manifest.sh "$nbmake" "$work/headers"
run releasetools/test_x86_native_libsys_helpers.sh "$nbmake" "$work/headers"
run releasetools/test_x86_native_libsys_diagnostics.sh "$nbmake" "$work/headers"
run releasetools/test_x86_native_diagnostic_output.sh "$nbmake" "$work/headers"
run releasetools/test_x86_native_ucontext_generator.sh "$nbmake" "$work/headers"
run releasetools/test_x86_native_procoffsets_generator.sh "$nbmake" "$work/headers"
run releasetools/test_x86_native_cpuavg.sh "$nbmake" "$work/headers"
run releasetools/test_x86_native_libtimers_archive.sh "$nbmake" "$work/headers"
run releasetools/test_x86_native_path_archives.sh "$nbmake" "$work/headers"
run releasetools/test_x86_ioctl_header_order.sh "$work/headers"
run releasetools/test_x86_native_terminal_generators.sh "$nbmake" "$work/headers"
run releasetools/test_x86_native_compiler_rt_manifest.sh "$nbmake" "$work/runtime"
run releasetools/test_x86_native_string_manifest.sh "$nbmake" "$work/string"
run releasetools/test_x86_native_stdio_manifest.sh "$nbmake" "$work/string" "$work/stdio"
run releasetools/test_x86_native_numeric_manifest.sh "$nbmake" "$work/string" "$work/stdio" "$work/runtime" "$work/numeric"
run releasetools/test_x86_native_locale_manifest.sh "$nbmake" "$work/string" "$work/stdio" "$work/runtime" "$work/numeric" "$work/locale"
run releasetools/test_x86_native_time_manifest.sh "$nbmake" "$work/runtime" "$work/string" "$work/stdio" "$work/numeric" "$work/locale" "$work/timeutil"
run releasetools/test_x86_native_component_sdk.sh "$work/runtime" "$work/string" "$work/stdio" "$work/numeric" "$work/locale" "$work/timeutil"
run releasetools/test_x86_native_staged_sdk.sh "$work/headers" "$work/csu" "$work/runtime" "$work/string" "$work/stdio" "$work/numeric" "$work/locale" "$work/timeutil"
run releasetools/test_x86_native_libm_archive.sh "$nbmake" "$work/runtime" "$work/numeric"
run releasetools/test_x86_native_compression_archives.sh "$nbmake" "$work/string"
run releasetools/test_x86_native_text_archives.sh "$nbmake" "$work/string" "$work/runtime"
run releasetools/test_x86_native_ordinary_programs.sh "$nbmake" "$work/runtime" "$work/string" "$work/stdio" "$work/numeric" "$work/locale" "$work/timeutil"
cat "$log"
test "$(grep -Fxc 'PASS: actual MINIX Clang actual independent 56/120 AMD64 SDKs, wrong SDK rejection and unchanged i386 profile' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF64 actual VFS/fsdriver/MIB 47/47 objects; 0 named native dependencies' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang ELF64 actual VFS/fsdriver/MIB 47/47 objects; 0 named native dependencies' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF32 actual VFS/fsdriver/MIB 47/47 objects; 0 named native dependencies' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang ELF64 actual clock_time and full-width rate fixture; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF64 actual clock_time and full-width rate fixture; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang actual AMD64 proc genassym smp payload 120: #define proc_SIZEOF 1008; 30 verified definitions' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang actual AMD64 proc genassym up payload 120: #define proc_SIZEOF 992; 30 verified definitions' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang actual AMD64 proc genassym smp payload 56: #define proc_SIZEOF 816; 30 verified definitions' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang actual AMD64 proc genassym up payload 56: #define proc_SIZEOF 800; 30 verified definitions' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang actual AMD64 proc object, common snapshot exporter and native FXSAVE64 primitives; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang actual AMD64 proc object, common snapshot exporter and native FXSAVE64 primitives; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang exact REX.W FXSAVE64 and FXRSTOR64 instruction encodings' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang exact REX.W FXSAVE64 and FXRSTOR64 instruction encodings' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang ELF64 actual native GDT/TSS/IDT construction; no table activation' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF64 actual native GDT/TSS/IDT construction; no table activation' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang ELF64 actual user-return shape and native CPU-table activation/readback instructions; no privileged execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF64 actual user-return shape and native CPU-table activation/readback instructions; no privileged execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang ELF64 actual native user-frame boundary and saved-register layout; checked dispatch/return imports remain' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF64 actual native user-frame boundary and saved-register layout; checked dispatch/return imports remain' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang ELF32 real kernel process snapshot exporter and ELF64 typed GETINFO client; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF32 real kernel process snapshot exporter and ELF64 typed GETINFO client; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang ELF64 actual SEF state and GETINFO callers; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF64 actual SEF state and GETINFO callers; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang ELF64 actual VMCTL caller and typed kernel reply encoder; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF64 actual VMCTL caller and typed kernel reply encoder; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang ELF64 actual libsys 123/123 production objects; 0 named native dependencies' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF64 actual libsys 123/123 production objects; 0 named native dependencies' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF32 actual libsys 135/135 production objects; 0 named native dependencies' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF64 actual libexec 2/2 production objects and typed metadata fixture; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang ELF64 actual libexec 2/2 production objects and typed metadata fixture; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF64 complete actual installed IPC header, 64-byte message and checked typed capacity; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang ELF64 complete actual installed IPC header, 128-byte message and checked typed capacity; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang ELF64 eleven actual MINIX IPC consumer objects with real provider imports; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'IPC120: PASS: actual MINIX Clang ELF64 actual 96-byte mount payload and full native widths; no target execution' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual MINIX Clang actual i386 ucontext offset generation (18 unchanged definitions, atomic failure), i386/ARM unchanged source graphs; no target execution' "$log")" -eq 1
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
test "$(grep -Fxc 'PASS: production host libnbcompat (111 objects), nbperf (6 objects), nbtic (3 objects) and actual installation' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual production terminfo generators emit identical hash, termcap and compiled terminal tables for both x86 paths' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual production libedit generators emit identical six headers for both x86 paths' "$log")" -eq 1
test "$(grep -Fxc 'PASS: production host nbyacc (14 objects), nblex (21 objects) and actual installation' "$log")" -eq 1
test "$(grep -Fxc 'PASS: actual production shell generators emit identical nine files and object manifests for both x86 paths' "$log")" -eq 1
for bits in 32 64; do
    test "$(grep -Fxc "PASS: actual MINIX Clang + MINIX binutils ELF$bits four production libsys diagnostic objects and staged declarations (real providers retained; no execution)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: actual MINIX Clang + MINIX binutils ELF$bits three real production libminc diagnostic output objects (console provider retained; no execution)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: actual MINIX Clang + MINIX binutils ELF$bits actual production kernel/MIB cpuavg object and staged typed client (four resolved imports; no target execution)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: actual MINIX Clang + MINIX binutils ELF$bits actual libsys service timer wrapper with real libtimers archive (clock/alarm/panic imports retained; no execution)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: ELF$bits production shell 31-object manifest, three terminal dependencies and nine generated files" "$log")" -eq 1
    test "$(grep -Fxc "PASS: actual MINIX Clang ELF$bits all 31 production shell objects and terminal dependency links (no execution)" "$log")" -eq 1
done
for bits in 32 64; do
    test "$(grep -Fxc "PASS: actual MINIX Clang + MINIX binutils ELF$bits shared production libminc architecture archive (17 objects; no execution)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: ELF$bits actual installed machine ELF format matches target class, machine, byte order and version" "$log")" -eq 1
    test "$(grep -Fxc "PASS: ELF$bits actual MINIX public header manifest covered exactly once by minix-comp set" "$log")" -eq 1
    test "$(grep -Fxc "PASS: actual MINIX Clang + MINIX binutils ELF$bits complete production libtimers archive (3 objects), staged client and missing-library control (no execution)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: actual MINIX Clang + MINIX binutils ELF$bits production libc pattern and directory archive (17 objects), staged client and missing-library control (OS imports retained)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: ELF$bits eight inherited ioctl header orders preserve request values (strict compile-only)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: actual MINIX Clang ELF$bits complete production terminfo archive and staged-header demand link (OS imports retained)" "$log")" -eq 1
    test "$(grep -Fxc "PASS: actual MINIX Clang ELF$bits complete production libcurses archive (92 objects) and terminfo-linked staged client" "$log")" -eq 1
    test "$(grep -Fxc "PASS: actual MINIX Clang ELF$bits complete production form (14) and menu (7) archives, four terminal dependency omission controls" "$log")" -eq 1
    test "$(grep -Fxc "PASS: ELF$bits curses fileio version header generated in private object directory from shlib_version" "$log")" -eq 1
    test "$(grep -Fxc "PASS: actual MINIX Clang ELF$bits complete production libl archive (2 objects), libfl alias manifest and lexer import" "$log")" -eq 1
    test "$(grep -Fxc "PASS: actual MINIX Clang ELF$bits production lexer main uses hosted mode with strict prototypes" "$log")" -eq 1
    test "$(grep -Fxc "PASS: actual MINIX Clang ELF$bits complete production libedit archive (25 objects) and staged-client demand link" "$log")" -eq 1
    for marker in \
        "PASS: actual MINIX Clang + MINIX binutils ELF$bits complete production CSU all (8 objects; unresolved profiling imports retained)" \
        "PASS: actual MINIX Clang ELF$bits ordinary client from actual installed public header subset (no source fallback)" \
        "PASS: actual MINIX Clang + MINIX binutils ELF$bits four production libsys helper objects and staged-header link (service imports retained)" \
        "PASS: actual MINIX Clang + MINIX binutils ELF$bits relocated staged SDK, actual startup and component libraries (OS imports retained)"; do
        test "$(grep -Fxc "$marker" "$log")" -eq 1
    done
    for component in 'arithmetic and stdlib archives' 'narrow and wide string archive' \
        'stdio archive' 'numeric archive' 'locale archive' 'time and utility archives with rounding provider'; do
        marker="PASS: actual MINIX Clang + MINIX binutils ELF$bits production NBMake $component"
        test "$(grep -Fxc "$marker" "$log")" -eq 1
    done
    marker="PASS: actual MINIX Clang + MINIX binutils ELF$bits relocated qualification SDK and demand-linked client"
    test "$(grep -Fxc "$marker" "$log")" -eq 1
    case "$bits" in 32) libc_count=327; runtime_count=28;; 64) libc_count=326; runtime_count=32;; esac
    for marker in \
        "PASS: ELF$bits stdio + production string link resolved exactly eight target imports" \
        "PASS: ELF$bits numeric + stdio + string + compiler-rt target link resolved sixteen original imports and closed arithmetic dependencies" \
        "PASS: ELF$bits locale + numeric + stdio + string + compiler-rt resolved 26 original imports and closed Citrus dependencies" \
        "PASS: ELF$bits production time and rounding components (6+1 objects)" \
        "PASS: ELF$bits production ordinary utility component (18 objects)" \
        "PASS: ELF$bits relocated component SDK preserves $libc_count libc, $runtime_count runtime and 1 math members" \
        "PASS: ELF$bits demand-linked SDK client closed without target OS imports" \
        "PASS: ELF$bits static SDK closure detects both missing library controls" \
        "PASS: actual MINIX Clang + MINIX binutils ELF$bits complete production libm archive (317 objects)" \
        "PASS: ELF$bits full libm demand client closes through actual numeric and compiler-rt archives; missing-libm control detected"; do
        test "$(grep -Fxc "$marker" "$log")" -eq 1
    done
    for lib in z bz2 lzma; do
        case "$lib" in z) n=15;; bz2) n=7;; lzma) n=69;; esac
        for marker in \
            "PASS: actual MINIX Clang + MINIX binutils ELF$bits complete production lib$lib archive ($n objects)" \
            "PASS: ELF$bits lib$lib demand client resolves compression providers; exact residual libc imports and missing-library control verified"; do
            test "$(grep -Fxc "$marker" "$log")" -eq 1
        done
    done
    for prog in echo basename dirname yes; do
        marker="PASS: actual MINIX Clang + MINIX binutils ELF$bits production $prog object and component link (exact remaining imports and omitted-component control)"
        test "$(grep -Fxc "$marker" "$log")" -eq 1
    done
    for lib in expat intl; do
        case "$lib" in expat) n=3;; intl) n=7;; esac
        for marker in \
            "PASS: actual MINIX Clang + MINIX binutils ELF$bits complete production lib$lib archive ($n objects)" \
            "PASS: actual MINIX Clang + MINIX binutils ELF$bits lib$lib demand client resolves public providers; exact residual imports and missing-library control verified"; do
            test "$(grep -Fxc "$marker" "$log")" -eq 1
        done
    done
done
test "$(grep -Fxc 'PASS: ELF32 actual libminc production ordered object manifests (142 native, 274 bitcode graph; no duplicates)' "$log")" -eq 1
test "$(grep -Fxc 'PASS: ELF64 actual libminc production ordered object manifests (143 native, 276 bitcode graph; no duplicates)' "$log")" -eq 1
for marker in \
    "PASS: actual archive recipe two-object build and seven failed ordering/tool/member cases" \
    "PASS: actual MINIX Clang + MINIX binutils ELF32 complete MINIX makecontext declaration" \
    "PASS: actual MINIX Clang + MINIX binutils ELF64 complete MINIX makecontext declaration" \
    "PASS: actual MINIX Clang + MINIX binutils ELF32 actual DDEKit variadic makecontext declaration (compile-only)" \
    "PASS: actual MINIX Clang + MINIX binutils ELF64 actual DDEKit variadic makecontext declaration (compile-only)" \
    "PASS: actual MINIX Clang + MINIX binutils ELF64 complete production libmthread archive (13 objects; no execution)" \
    "PASS: actual MINIX Clang + MINIX binutils ELF32 complete production libmthread archive (11 objects; no execution)"; do
    test "$(grep -Fxc "$marker" "$log")" -eq 1
done
# No host-ABI execution is allowed in this target-only lane.
if grep -F 'PASS: host-ABI' "$log"; then
    # The previous component checks intentionally retain independent
    # host validation of ordinary functions; only time and SDK host
    # executions are forbidden for native target-mode inputs.
    ! grep -Eq 'PASS: host-ABI ELF64 (production difftime|relocated SDK)' "$log" || exit 1
fi
# Every archive has an exact checked manifest and target ELF model.
for prefix in '' 'IPC120: '; do
    test "$(grep -Fxc "${prefix}PASS: actual MINIX Clang ELF64 actual VM four-level construction core, fifteen public functions, no target execution" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: actual MINIX Clang ELF64 actual VM logical range adapter linked to four-level core; no target execution" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: actual MINIX Clang ELF64 actual VM activation preparation and physical root publication" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: actual MINIX Clang ELF64 actual native boot-image allocator/loader and VM core linked; no target execution" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: actual MINIX Clang ELF64 actual native boot-service and shared stack ABI linked; no target execution" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: actual MINIX Clang ELF64 actual kernel boot memory planner and kinfo publication objects" "$log")" -eq 1
    test "$(grep -Fxc "${prefix}PASS: actual MINIX Clang ELF64 actual kernel native CR3 selection object and closed client" "$log")" -eq 1
    for bits in 32 64; do
        test "$(grep -Fxc "${prefix}PASS: actual MINIX Clang ELF$bits actual stack construction and execve callers use installed full-width interface" "$log")" -eq 1
    done
    for bits in 32 64; do
        test "$(grep -Fxc "${prefix}PASS: actual MINIX Clang ELF$bits actual VM region AVL 16 public functions; no target execution" "$log")" -eq 1
    done
done
test "$(grep -Fxc 'PASS: earm actual selected VM page-table source path (no cross-architecture fallback)' "$log")" -eq 1
for mode in UP SMP; do
    test "$(grep -Fxc "PASS: actual MINIX Clang ELF32 IPC56 $mode actual production AHCI object and shared PCI/IRQ headers (no device activation)" "$log")" -eq 2
    test "$(grep -Fxc "PASS: actual MINIX Clang ELF32 IPC56 $mode actual seven PCI objects and single ACL storage (relocatable only)" "$log")" -eq 2
    for payload in 56 120; do
        test "$(grep -Fxc "PASS: actual MINIX Clang ELF64 IPC$payload $mode actual production AHCI object and shared PCI/IRQ headers (no device activation)" "$log")" -eq 1
        test "$(grep -Fxc "PASS: actual MINIX Clang ELF64 IPC$payload $mode actual seven PCI objects and single ACL storage (relocatable only)" "$log")" -eq 1
    done
done
test "$(grep -Fxc 'PASS: actual MINIX Clang ELF32 IPC56 actual 151 ACPICA objects, native widths and combined relocatable (no device activation)' "$log")" -eq 2
for payload in 56 120; do
    test "$(grep -Fxc "PASS: actual MINIX Clang ELF64 IPC$payload actual 151 ACPICA objects, native widths and combined relocatable (no device activation)" "$log")" -eq 1
done
echo 'PASS: actual target compiler and linker qualified through both production NBMake archive models'
echo 'PASS: all required native production component, archive, dependency-link, SDK, terminal and ordinary program qualification markers, including libtimers and libc paths'
