#!/bin/sh
# Actual ordinary linked ELF32/ELF64 host fixtures and inert header text.
# No target execution, no guest privilege operations.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
cat > "$work/normal.c" <<'C'
static volatile unsigned value = 42;
void _start(void) { value += 1; }
C
check="$root/releasetools/x86-static-segments.awk"
for bits in 32 64; do
    case "$bits" in 32) emu=elf_i386;; 64) emu=elf_x86_64;; esac
    "${CC:-cc}" -m"$bits" -std=c17 -Wall -Wextra -Werror -ffreestanding \
        -fno-pie -fno-pic -fno-stack-protector -c "$work/normal.c" -o "$work/normal.o"
    "${LD:-ld}" -m "$emu" --fatal-warnings -static -z noexecstack \
        -e _start "$work/normal.o" -o "$work/normal.elf"
    "${READELF:-readelf}" -lW "$work/normal.elf" > "$work/headers"
    awk -f "$check" "$work/headers"
    # Check only the parser's refusal of absent and ambiguous receipt text;
    # neither modified listing corresponds to a generated executable.
    awk '$1!="GNU_STACK"' "$work/headers" > "$work/no-stack-receipt"
    awk '$1=="GNU_STACK" {print} {print}' "$work/headers" > "$work/duplicate-stack-receipt"
    for f in no-stack-receipt duplicate-stack-receipt; do
        if awk -f "$check" "$work/$f"; then
            echo "Invalid static program header receipt accepted: $f" >&2
            exit 1
        fi
    done
    echo "PASS: actual ELF$bits static stack policy and missing/duplicate receipt refusal"
done
