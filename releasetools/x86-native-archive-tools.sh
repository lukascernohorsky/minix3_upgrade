#!/bin/sh
# Shared selection for qualification-only production archive recipes.
# Source this file; no target executable is ever run.
x86_archive_mode()
{
    native_archive=${X86_NATIVE_NBMAKE_ARCHIVES:-no}
    case "$native_archive" in
        no)
            for value in "${X86_TARGET_CLANG:-}" "${X86_BINUTILS32:-}" "${X86_BINUTILS64:-}"; do
                [ -z "$value" ] || { echo "Host archive lane requires host tools" >&2; return 2; }
            done;;
        yes)
            test -x "${X86_TARGET_CLANG:-}" && test -n "${X86_BINUTILS32:-}" &&
                test -n "${X86_BINUTILS64:-}" && test -f "${X86_TARGET_BUILTIN_INC:-}/stdbool.h" || {
                echo "Native archive lane requires actual MINIX Clang, headers and both MINIX binutils" >&2; return 2;
            };;
        *) return 2;;
    esac
}

x86_archive_model()
{
    case "$bits" in
        32) MINIX_IPC_PAYLOAD=56;;
        64) MINIX_IPC_PAYLOAD=${X86_IPC_PAYLOAD-56};;
        *) return 2;;
    esac
    case "$MINIX_IPC_PAYLOAD" in 56|120) ;; *) return 2;; esac
    MINIX_EXPECTED_IPC_PAYLOAD=$MINIX_IPC_PAYLOAD
    export MINIX_IPC_PAYLOAD MINIX_EXPECTED_IPC_PAYLOAD
    model_cc="${CC:-cc}"
    model_flags="-m$bits -D__minix"
    target_ar=${AR:-ar}
    target_ranlib=${RANLIB:-ranlib}
    target_ld=${LD:-ld}
    if [ "$native_archive" = yes ]; then
        case "$bits" in
            32) triple=i586-elf32-minix; binutils=$X86_BINUTILS32; emulation=elf_i386_minix;;
            64) triple=x86_64-elf64-minix; binutils=$X86_BINUTILS64; emulation=elf_x86_64_minix;;
            *) return 2;;
        esac
        model_cc="$X86_TARGET_CLANG -target $triple -fintegrated-as"
        model_flags=
        target_ar="$binutils/binutils/ar"
        target_ranlib="$binutils/binutils/ranlib"
        target_ld="$binutils/ld/ld-new"
        for exe in "$target_ar" "$target_ranlib" "$target_ld"; do test -x "$exe" || return 2; done
        builtin=$X86_TARGET_BUILTIN_INC
        "$X86_TARGET_CLANG" -target "$triple" -dM -E -x c /dev/null > "$work/target-macros" || return 1
        grep -Fx '#define __minix__ 3' "$work/target-macros" || return 1
        grep -Fx "#define __SIZEOF_POINTER__ $((bits / 8))" "$work/target-macros" || return 1
    else
        builtin=$("${CC:-cc}" "-m$bits" -print-file-name=include) || return 1
    fi
}

x86_archive_compile()
{
    if [ "$native_archive" = yes ]; then
        "$X86_TARGET_CLANG" -target "$triple" -fintegrated-as "-DMINIX_EXPECTED_IPC_PAYLOAD=$MINIX_IPC_PAYLOAD" "$@"
    else
        "${CC:-cc}" "-m$bits" -D__minix "-DMINIX_EXPECTED_IPC_PAYLOAD=$MINIX_IPC_PAYLOAD" "$@"
    fi
}

x86_archive_identity()
{
    printf '%s\n' "$X86_TARGET_CLANG" "$X86_TARGET_BUILTIN_INC" "$X86_BINUTILS32" "$X86_BINUTILS64" "${X86_IPC_PAYLOAD-56}"
}

x86_archive_check_input()
{
    if [ "$native_archive" = yes ]; then
        test -f "$1/native-toolchain" || { echo "Missing native input provenance: $1" >&2; return 1; }
        x86_archive_identity > "$work/expected-toolchain"
        cmp "$work/expected-toolchain" "$1/native-toolchain" || return 1
    fi
}

x86_archive_export()
{
    if [ "$native_archive" = yes ] && [ -n "$archive_dir" ]; then
        x86_archive_identity > "$archive_dir/native-toolchain"
    fi
}

x86_archive_check_compiles()
{
    if [ "$native_archive" = yes ]; then
        awk -v cmd="$model_cc " -v expected="$2" '
            index($0,cmd)==1 && index($0," -c ") {count++}
            END {exit count!=expected}
        ' "$1" || { echo "Native NBMake compile-command count differs: $1" >&2; return 1; }
    fi
}
