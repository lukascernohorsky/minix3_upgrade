#!/bin/sh
# davka AN: rozbor compat/time. AM test selhal na ceste
# compat/time/localtime.c — soubor ve strome NENI, ackoli ho build
# kompiloval (error r. 685, O_REGULAR). Bud ho build generuje a
# neco ho maze, nebo modul vypada jinak. Netbsd-11 resi compat
# localtime jinak: soubor compat_localtime.c dela na konci
# #include "time/localtime.c" s premapovanymi typy
# (timeval->timeval50, time_t->int32_t); Makefile.inc (v1.3
# christos 2023) ma SRCS+= compat_asctime.c compat_localtime.c
# compat_difftime.c.
# AN: zadne zmeny ve stromu — jen rozbor + syntax test
# time/localtime.c (validace O_REGULAR fixu z AL).
# Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
WT=/usr/home/cerluk/Projekty/nbsd-11
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"
LOG=/usr/home/cerluk/Projekty/minix3/nbsd-upgrade.log.build

[ -x "$CC" ] || { echo "CHYBA: neni $CC"; exit 1; }

echo "=== 1. strom lib/libc/compat/time — obsah ==="
if [ -d "$TREE/lib/libc/compat/time" ]; then
  ls -la "$TREE/lib/libc/compat/time/" | sed 's/^/    /'
  echo "--- strom compat/time/Makefile.inc ---"
  cat "$TREE/lib/libc/compat/time/Makefile.inc" 2>/dev/null | sed 's/^/    /'
else
  echo "  adresar NEEXISTUJE"
fi

echo ""
echo "=== 2. wt netbsd-11 lib/libc/compat/time — obsah (referencni) ==="
if [ -d "$WT/lib/libc/compat/time" ]; then
  ls -la "$WT/lib/libc/compat/time/" | sed 's/^/    /'
  echo "--- wt compat/time/Makefile.inc ---"
  cat "$WT/lib/libc/compat/time/Makefile.inc" 2>/dev/null | sed 's/^/    /'
else
  echo "  adresar NEEXISTUJE ve wt"
fi

echo ""
echo "=== 3. stopy po localtime v build logu ==="
if [ -f "$LOG" ]; then
  echo "--- grep localtime (prvnich 30) ---"
  grep -n 'localtime' "$LOG" | head -30 | sed 's/^/    /'
  echo "--- grep compat_localtime (prvnich 15) ---"
  grep -n 'compat_localtime' "$LOG" | head -15 | sed 's/^/    /'
else
  echo "  log nenalezen: $LOG"
fi

echo ""
echo "=== 4. syntax test time/localtime.c (validace O_REGULAR) ==="
cd "$TREE/lib/libc" || { echo "CHYBA: cd lib/libc"; exit 1; }
FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time"
out=$("$CC" -fsyntax-only $FLAGS time/localtime.c 2>&1)
rc=$?
if [ "$rc" -eq 0 ]; then
  w=$(printf '%s\n' "$out" | grep -c 'warning:')
  if [ "$w" -eq 0 ]; then
    echo "  time/localtime.c: syntax OK (bez varovani) — O_REGULAR fix funguje"
  else
    echo "  time/localtime.c: syntax OK, ale $w varovani:"
    printf '%s\n' "$out" | grep 'warning:' | head -5 | sed 's/^/    /'
    echo "VYSLEDEK: WARN — poslat cely vystup"
    exit 1
  fi
else
  echo "  time/localtime.c rc=$rc — chyby:"
  printf '%s\n' "$out" | grep -E 'error:|warning:' | head -10 | sed 's/^/    /'
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi

echo ""
echo "POZNAMKA: diagnostiku v krocich 1-3 poslat celou — podle ni se urci dalsi davka (sync compat/time z wt vs. generovani buildem)"
echo "VYSLEDEK: OK — diagnostiku poslat, pak dalsi build"
