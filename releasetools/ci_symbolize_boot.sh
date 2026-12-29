#!/usr/bin/env bash
# Preserve the existing boot-timeout and userspace crash diagnostics on
# every independent UEFI runner. Arguments select the original code path.
set -e -o pipefail
case "${1:-}" in
kernel)
out="$RUNNER_TEMP/minix-results"
a2l=addr2line
nm=nm
objdump=objdump
readelf=readelf
# Include the interrupted PC, not only the later spinlock sample.
mapfile -t addresses < <(
  {
    grep -hoE 'EIP=[0-9a-fA-F]+' "$out"/*-registers*.txt 2>/dev/null | cut -d= -f2
    find "$out" -name '*-cpu-reset.log' -type f -print0 |
      while IFS= read -r -d '' trace; do
        tail -n 100 "$trace" | sed -nE 's/.*cpl=0 IP=0008:(00000000)?([[:xdigit:]]{8}) .*/\2/p' | tail -n 1
      done
    find "$out" -name 'uefi-timeout-qmp.json' -type f -exec grep -hoE 'EIP=[0-9a-fA-F]{8}' {} + | cut -d= -f2
  } | sort -u
)
{
  while IFS= read -r -d '' exe; do
    header=$("$readelf" -h "$exe" 2>/dev/null) || continue
    grep -q 'Intel 80386' <<< "$header" || continue
    grep -q 'EXEC (Executable file)' <<< "$header" || continue
    echo "=== $exe ==="
    "$nm" -n "$exe" > "$out/kernel.nm" || true
    for pc in "${addresses[@]}"; do
      [[ "$pc" =~ ^[0-9a-fA-F]{8}$ ]] || continue
      addr=$((16#$pc))
      (( addr >= 0xf0400000 && addr < 0xf1000000 )) || continue
      "$a2l" -a -f -C -i -e "$exe" "0x$pc" || true
      "$objdump" -d --start-address=$((addr-32)) --stop-address=$((addr+32)) "$exe" || true
    done
  done < <(find .ci-symbols -type f -name kernel -print0)
} 2>&1 | tee "$out/kernel-symbols.log"
    ;;
userspace)
out="$RUNNER_TEMP/minix-results"
mkdir -p "$out"
if ! find "$out" -type f \( -name '*-console.txt' -o -name '*-serial.log' \) \
    -exec grep -El 'PM: coredump signal|VM: pagefault: SIGSEGV' {} \; | awk 'END {exit (NR==0)}'; then
  echo "No observed userspace crash to symbolize" | tee "$out/boot-symbols.log"
  exit 0
fi
a2l=addr2line
nm=nm
readelf=readelf
{
  for prog in pax readclock.drv readclock sh awk sync umount devsize cmp dd stat; do
    while IFS= read -r -d '' exe; do
      header=$("$readelf" -h "$exe" 2>/dev/null) || continue
      grep -q 'Intel 80386' <<< "$header" || continue
      grep -q 'EXEC (Executable file)' <<< "$header" || continue
      echo "=== $exe ==="
      "$readelf" -S "$exe" | grep -E '\.symtab|\.debug_' || true
      case "$prog" in
        pax) addresses=(0x80a20a1 0x80a0513 0x80a0207 0x80a0035 0x8091d4a 0x8091739 0x8091a94 0x808fb26 0x808fa50 0x804d81e 0x804c1d7 0x8053ff2 0x804824b 0x8048117) ;;
        *) addresses=(0x8048293 0x804813f 0x8048117) ;;
      esac
      # CI #99 reported this same ring-3 PC in both UEFI ISO installs.
      addresses+=(0x8048b30)
      "$a2l" -a -f -C -i -e "$exe" "${addresses[@]}" || true
      # Preserve the complete address map for any new crash addresses.
      name=$(printf '%s' "$exe" | tr '/ ' '__')
      "$nm" -n "$exe" > "$out/$name.nm" 2>/dev/null || true
    done < <(find .ci-symbols -type f -name "*-$prog" -print0)
  done
} 2>&1 | tee "$out/boot-symbols.log"
    ;;
*) echo "usage: $0 kernel|userspace" >&2; exit 2 ;;
esac
