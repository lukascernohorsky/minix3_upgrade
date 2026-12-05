#!/bin/sh
# davka AQ: build33 — jediny compile error v libc:
#   lib/libc/gen/arc4random.c:516:32: error: use of undeclared identifier
#     'KERN_ENTROPY'
#   lib/libc/gen/arc4random.c:516:46: error: use of undeclared identifier
#     'KERN_ENTROPY_EPOCH'
#   lib/libc/gen/arc4random.c:520:18: error: invalid application of
#     'sizeof' to an incomplete type 'const int []'
#     (nasledek: const int mib[] ma nezpracovatelny inicializator)
# Kontext (netbsd-11 arc4random.c, entropy_epoch() ~r. 517-531):
#   const int mib[] = { CTL_KERN, KERN_ENTROPY, KERN_ENTROPY_EPOCH };
#   sysctl(mib, __arraycount(mib), &epoch, &epochlen, NULL, 0)
# Konstanty definuje netbsd-11 sys/sys/sysctl.h:
#   r. 283: #define KERN_ENTROPY        86  /* node: entropy(9) subsystem */
#   r. 801: #define KERN_ENTROPY_EPOCH   1   /* int: PRNG reseed epoch */
#   (kern.entropy.epoch — 3. uroven pod uzlem kern.entropy = 86;
#    hodnota 1 je namespaced, nekoliduje s top-level KERN_ cisly)
# Stejny soubor pouziva i KERN_ARND (r. ~539, minix-era ho ma) —
# syntax test to odhali, kdyby chybel.
# Fix:
#   1. clang -M s libc FLAGS na gen/arc4random.c -> vitezni
#      sys/sysctl.h (ocekavan strom sys/sys/sysctl.h pres -I$TREE/sys)
#   2. guardovany append obou definic do vitezce (zaloha .pre-aq)
#   3. durability: to same do strom sys/sys/sysctl.h i kdyz vitez
#      je jinde; info o pripadne kolizi hodnoty 86 mezi KERN_ konstantami
#   4. syntax test gen/arc4random.c — ocekavan rc=0 bez varoveni
# Idempotentni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FAILED=""

[ -x "$CC" ] || { echo "CHYBA: neni $CC"; echo "VYSLEDEK: FAIL"; exit 1; }

cd "$TREE/lib/libc" || { echo "CHYBA: cd lib/libc"; echo "VYSLEDEK: FAIL"; exit 1; }
FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

echo "=== 1. vitez sys/sysctl.h (clang -M na gen/arc4random.c) ==="
INC=$("$CC" -M $FLAGS gen/arc4random.c 2>/dev/null | awk '{for (i = 1; i <= NF; i++) print $i}' | grep 'sys/sysctl[.]h$' | sort -u)
if [ -z "$INC" ]; then
  echo "  CHYBA: clang -M nevratil sys/sysctl.h — poslat rucne vystup:"
  echo "  $CC -M \$FLAGS gen/arc4random.c | head -40"
  echo "VYSLEDEK: FAIL"
  exit 1
fi
printf '%s\n' "$INC" | sed 's/^/    /'

echo ""
echo "=== 2. pridani KERN_ENTROPY + KERN_ENTROPY_EPOCH ==="
add_kern() {
  h="$1"
  if [ ! -f "$h" ]; then
    echo "  $h: neexistuje — preskakuji"
    return 0
  fi
  if grep -q 'KERN_ENTROPY_EPOCH' "$h" && grep -Eq '#define[[:space:]]+KERN_ENTROPY[[:space:]]' "$h"; then
    echo "  $h: uz ma KERN_ENTROPY + KERN_ENTROPY_EPOCH"
    return 0
  fi
  if grep -Eq '#define[[:space:]]+KERN_[A-Z0-9_]+[[:space:]]+86([[:space:]/]|$)' "$h"; then
    echo "  POZOR: $h uz pouziva hodnotu 86 jinou KERN_ konstantou:"
    grep -En '#define[[:space:]]+KERN_[A-Z0-9_]+[[:space:]]+86([[:space:]/]|$)' "$h" | head -3 | sed 's/^/    /'
    echo "  (info — hodnota se z definice nemeni, jen report)"
  fi
  cp "$h" "$h.pre-aq" || { echo "  $h: zaloha selhala"; return 1; }
  {
    printf '\n'
    printf '/* fix-batch-aq: KERN_ENTROPY/KERN_ENTROPY_EPOCH (netbsd-11 sys/sys/sysctl.h) */\n'
    printf '#ifndef KERN_ENTROPY\n'
    printf '#define\tKERN_ENTROPY\t\t86\t/* node: entropy(9) subsystem */\n'
    printf '#endif\n'
    printf '#ifndef KERN_ENTROPY_EPOCH\n'
    printf '#define\tKERN_ENTROPY_EPOCH\t1\t/* int: PRNG reseed epoch (kern.entropy.epoch) */\n'
    printf '#endif\n'
  } >> "$h" || { echo "  $h: append selhal"; return 1; }
  echo "  $h: + KERN_ENTROPY/KERN_ENTROPY_EPOCH (zaloha .pre-aq)"
  return 0
}
for h in $INC; do
  add_kern "$h" || FAILED="$FAILED add:$h"
done
echo ""
echo "  durability: strom sys/sys/sysctl.h"
add_kern "$TREE/sys/sys/sysctl.h" || FAILED="$FAILED add:strom-sysctl"

echo ""
echo "=== 3. info: KERN_ARND a CTL_KERN ve vitezem ==="
for h in $INC; do
  arnd=$(grep -E '#define[[:space:]]+KERN_ARND' "$h" | head -1)
  if [ -n "$arnd" ]; then
    echo "  $h: KERN_ARND ok ($arnd)"
  else
    echo "  $h: KERN_ARND CHYBI — syntax test ukaze, jestli chybi"
  fi
  grep -Eq '#define[[:space:]]+CTL_KERN[[:space:]]' "$h" && echo "  $h: CTL_KERN ok" || echo "  $h: CTL_KERN CHYBI"
done

echo ""
echo "=== 4. syntax test gen/arc4random.c ==="
t() {
  out=$("$CC" -fsyntax-only $FLAGS "$1" 2>&1)
  rc=$?
  if [ "$rc" -eq 0 ]; then
    w=$(printf '%s\n' "$out" | grep -c 'warning:')
    if [ "$w" -eq 0 ]; then
      echo "  $1: syntax OK (bez varovani)"
    else
      echo "  $1: syntax OK, ale $w varovani:"
      printf '%s\n' "$out" | grep 'warning:' | head -5 | sed 's/^/    /'
      FAILED="$FAILED $1-warn"
    fi
  else
    echo "  $1 rc=$rc — chyby:"
    printf '%s\n' "$out" | grep -E 'error:|warning:' | head -10 | sed 's/^/    /'
    FAILED="$FAILED $1"
  fi
}
t gen/arc4random.c

echo ""
echo "=== sanity ==="
ok=1
for h in $INC "$TREE/sys/sys/sysctl.h"; do
  grep -q 'KERN_ENTROPY_EPOCH' "$h" || { echo "  CHYBI KERN_ENTROPY_EPOCH v $h"; ok=0; }
done
if [ -n "$FAILED" ]; then
  echo "  neprojdene polozky:$FAILED"
  ok=0
fi
if [ "$ok" -eq 0 ]; then
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi
echo "VYSLEDEK: OK — dalsi build (compile libc by mel byt hotov; nasleduje link)"
