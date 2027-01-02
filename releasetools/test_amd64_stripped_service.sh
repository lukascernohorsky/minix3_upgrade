#!/bin/sh
# Validate actual stripped native ELF program headers, not only file size.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/service.c" <<'C'
volatile unsigned counter = 7;
volatile unsigned char memory[4096];
void _start(void) { memory[0] = counter; for (;;) counter++; }
C
${CC:-cc} -m64 -g -O2 -nostdlib -static -no-pie "$work/service.c" -o "$work/original"
"${OBJCOPY:-objcopy}" -S "$work/original" "$work/stripped"
test "$(wc -c < "$work/stripped")" -lt "$(wc -c < "$work/original")"
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=c17 -O2 -Wall -Wextra -Werror $flags \
        releasetools/check_amd64_stripped_service.c -o "$work/check"
    "$work/check" "$work/original" "$work/stripped"
    # Change the ELF entry and one executable LOAD byte independently.
    cp "$work/stripped" "$work/changed"
    printf '\000\000\000\000\000\000\000\000' | dd of="$work/changed" bs=1 seek=24 conv=notrunc 2>/dev/null
    if "$work/check" "$work/original" "$work/changed"; then exit 1; fi
    offset=$("${READELF:-readelf}" -lW "$work/stripped" | awk '$1=="LOAD" && $0~/ R E / {print $2; exit}')
    test -n "$offset"
    cp "$work/stripped" "$work/changed"
    # Truncate away the executable segment and the trailing data.
    dd if="$work/stripped" of="$work/changed" bs=1 count="$((offset))" 2>/dev/null
    if "$work/check" "$work/original" "$work/changed"; then exit 1; fi
    cp "$work/stripped" "$work/changed"
    # Change one byte regardless of the host compiler's instruction choice.
    byte=$(od -An -tu1 -N1 -j "$((offset))" "$work/stripped" | tr -d ' ')
    if [ "$byte" = 0 ]; then octet='\377'; else octet='\000'; fi
    printf "$octet" | dd of="$work/changed" bs=1 seek="$((offset))" conv=notrunc 2>/dev/null
    if "$work/check" "$work/original" "$work/changed"; then exit 1; fi
done
echo 'PASS: stripped static service preserves runtime bytes and rejects changed or truncated segments'
