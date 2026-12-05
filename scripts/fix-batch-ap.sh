#!/bin/sh
# davka AP: citrus compile errory — use of undeclared identifier
# '__nothing' (citrus_csmapper.c r. 322/337, citrus_iconv.c r. 80/
# 91/269/296/304/322; celkem 8 vyskytu, jen 2 objekty — zbytek
# compile faze libc prosel).
# netbsd-11 sys/sys/cdefs.h definuje (r. 402, blok "To be used
# when an empty body is required"):
#   #define __nothing (/*LINTED*/(void)0)
# Stromovy sys/sys/cdefs.h (minix-era) makro nema → guardovany
# append. cdefs.h includuje kazdy TU — append makra s #ifndef
# je bezpecny.
#   1. append do strom sys/sys/cdefs.h (zaloha .pre-ap), jen
#      chybi-li
#   2. syntax testy citrus_csmapper.c + citrus_iconv.c
#   3. info: verze (RCSID) stromovych citrus souboru —
#      archeologie, jestli sedi na netbsd-11 (v1.12/v1.11)
# Idempotentni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FAILED=""

[ -x "$CC" ] || { echo "CHYBA: neni $CC"; exit 1; }

echo "=== 0. info: verze citrus souboru ve strome ==="
for f in citrus_iconv.c citrus_csmapper.c citrus_namespace.h; do
  p="$TREE/lib/libc/citrus/$f"
  if [ -f "$p" ]; then
    head -1 "$p" | sed "s/^/    $f: /"
  else
    echo "    $f: CHYBI"
  fi
done

echo ""
echo "=== 1. __nothing do sys/sys/cdefs.h ==="
CDEFS="$TREE/sys/sys/cdefs.h"
[ -f "$CDEFS" ] || { echo "CHYBA: neni $CDEFS"; exit 1; }
if grep -q '__nothing' "$CDEFS"; then
  echo "  uz definovano — nechavame"
else
  cp "$CDEFS" "$CDEFS.pre-ap" || { echo "CHYBA: zaloha"; exit 1; }
  {
    printf '\n'
    printf '/* fix-batch-ap: __nothing (netbsd-11 sys/sys/cdefs.h) */\n'
    printf '#ifndef __nothing\n'
    printf '#define __nothing (/*LINTED*/(void)0)\n'
    printf '#endif\n'
  } >> "$CDEFS" || { echo "CHYBA: append"; exit 1; }
  echo "  + __nothing pridano (zaloha cdefs.h.pre-ap)"
fi

echo ""
echo "=== 2. syntax testy ==="
cd "$TREE/lib/libc" || { echo "CHYBA: cd lib/libc"; exit 1; }
FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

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
t citrus/citrus_csmapper.c
t citrus/citrus_iconv.c

echo ""
echo "=== sanity ==="
ok=1
grep -q '__nothing' "$CDEFS" || { echo "  CHYBI __nothing v cdefs.h"; ok=0; }
if [ -n "$FAILED" ]; then
  echo "  neprojdene testy:$FAILED"
  ok=0
fi
if [ "$ok" -eq 0 ]; then
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi
echo "VYSLEDEK: OK — pokracovat dalsim buildem (pravdepodobne uz link faze libc)"
