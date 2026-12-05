#!/bin/sh
# davka AM: doplnek k AL. AL fixy jsou aplikovany (signal.h verze,
# O_REGULAR, sync sys/compat/sys/event.h z netbsd-11), ale AL
# syntax testy selhaly — build log neechoje compile prikazy
# (extrakce flag setu z logu neni mozna). Vracime se k rucnimu
# flag setu (metoda AH/AK): AK flag set + compat adresare
# (-I lib/libc/compat pro <compat/include/...>, -I lib/libc/time
# pro private.h/tzfile.h, dynamicky -I adresar extern.h).
# Navic: diagnostika kevent wrapperu — netbsd-11 compat_kevent.c
# (nyni ve stromu) vola __kevent100; ten se ve stromu negeneruje
# (ruce psane wrappery v minix/lib/libc/sys). Predpoved: link
# selze na undefined __kevent100. Diagnostika ukaze stav.
# Zadne zmeny ve stromu nedela. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FAILED=""

[ -x "$CC" ] || { echo "CHYBA: neni $CC"; exit 1; }
[ -f "$TREE/sys/compat/sys/event.h.pre-al" ] || echo "POZOR: chybni zaloha event.h.pre-al — AL bez zalohy?"

echo "=== 0. lokalizace extern.h ==="
EXTH=""
f=$(find "$TREE/lib/libc" -name extern.h -print | head -1)
if [ -n "$f" ]; then
  EXTH=${f%/*}
  echo "  extern.h: $f"
else
  echo "  extern.h nenalezen (test sigtramp muze selhat na include)"
fi

cd "$TREE/lib/libc" || { echo "CHYBA: cd lib/libc"; exit 1; }

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time"
if [ -n "$EXTH" ]; then
  FLAGS="$FLAGS -I$EXTH"
fi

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

echo ""
echo "=== 1. syntax testy po AL fixech ==="
t compat/sys/compat_kevent.c
t compat/sys/compat___sigaction14_sigtramp.c
t compat/time/localtime.c

echo ""
echo "=== 2. kevent wrapper diagnostika (predpoved linku) ==="
echo "--- minix/lib/libc/sys: soubory kevent ---"
ls "$TREE/minix/lib/libc/sys/" 2>/dev/null | grep -i 'kevent' | sed 's/^/    /'
echo "  (prazdny vypis = rucny wrapper neni)"
echo "--- minix/lib/libc/sys: radky s kevent ---"
grep -rn 'kevent' "$TREE/minix/lib/libc/sys" 2>/dev/null | head -10 | sed 's/^/    /'
echo "  (prazdny vypis = kevent se tam nikde nevyskytuje)"
echo "--- definice __kevent100 mimo compat (cca zlomky) ---"
grep -rn '__kevent100' "$TREE/minix/lib" "$TREE/lib" 2>/dev/null | grep -v '/compat/' | head -8 | sed 's/^/    /'
echo "  (prazdny vypis = __kevent100 nedefinovano → link selze, bude shim davka AN)"

echo ""
echo "=== sanity ==="
if [ -n "$FAILED" ]; then
  echo "  neprojdene:$FAILED"
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi
echo "VYSLEDEK: OK — pokracovat dalsim buildem"
