#!/bin/sh
# Pure metadata fixtures: no simulated target compiler or linker is run.
set -eu
cd "$(dirname "$0")/.."
. ./releasetools/x86-native-archive-tools.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/input"
unset X86_TARGET_CLANG X86_TARGET_BUILTIN_INC X86_BINUTILS32 X86_BINUTILS64
export X86_NATIVE_NBMAKE_ARCHIVES=yes
if x86_archive_mode 2>/dev/null; then exit 1; fi
native_archive=yes
X86_TARGET_CLANG=/example/clang
X86_TARGET_BUILTIN_INC=/example/headers
X86_BINUTILS32=/example/bin32
X86_BINUTILS64=/example/bin64
if x86_archive_check_input "$work/input" 2>/dev/null; then exit 1; fi
printf '%s\n' wrong > "$work/input/native-toolchain"
if x86_archive_check_input "$work/input" >/dev/null 2>&1; then exit 1; fi
x86_archive_identity > "$work/input/native-toolchain"
x86_archive_check_input "$work/input"
model_cc='/example/clang -target i586-elf32-minix -fintegrated-as'
printf '%s\n' "$model_cc -O2 -c    one.c -o one.o" \
    "$model_cc -O2 -c    two.c -o two.o" > "$work/log"
x86_archive_check_compiles "$work/log" 2
if x86_archive_check_compiles "$work/log" 3 2>/dev/null; then exit 1; fi
printf 'PASS: six archive mode/provenance/compile-count metadata controls\n'
