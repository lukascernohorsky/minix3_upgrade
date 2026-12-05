#!/bin/sh
# davka AO: AL pridal O_REGULAR do sys/sys/fcntl.h, ale
# time/localtime.c ho porad nevidi (AN test rc=1) — viteznim
# fcntl.h pro libc build je JINY soubor (nejpravdepodobneji
# self-contained include/fcntl.h pres destdir sysroot; -I sys
# ho nepredbizi, protoze <fcntl.h> nikde v -I cestach neni).
# Metoda AI: clang -M s plnym flag setem → seznam viteznich
# fcntl.h → do kazdeho chybejiciho pridat O_REGULAR (zaloha
# .pre-ao). Zaroven pridat do stromoveho include/fcntl.h
# (zdroj pro destdir instalaci — durability), aby fix
# prezil reinstalaci includes.
# Testy: time/localtime.c + compat/time/compat_localtime.c
# (spravna cesta — AM pouzil spatnou compat/time/localtime.c)
# + compat_asctime.c + compat_difftime.c.
# Idempotentni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FAILED=""

[ -x "$CC" ] || { echo "CHYBA: neni $CC"; exit 1; }

cd "$TREE/lib/libc" || { echo "CHYBA: cd lib/libc"; exit 1; }

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time"

echo "=== 1. vitezove fcntl.h (clang -M na time/localtime.c) ==="
INC=$("$CC" -M $FLAGS time/localtime.c 2>/dev/null | awk '{for (i = 1; i <= NF; i++) print $i}' | grep 'fcntl[.]h$' | sort -u)
if [ -z "$INC" ]; then
  echo "  POZOR: clang -M nevratil zadny fcntl.h — poslat vystup rucne:"
  echo "  $CC -M <FLAGS> time/localtime.c | head -40"
fi
printf '%s\n' "$INC" | sed 's/^/    /'

echo ""
echo "=== 2. pridani O_REGULAR ==="
add_o() {
  h="$1"
  if [ ! -f "$h" ]; then
    echo "  $h: neexistuje — preskakuji"
    return 0
  fi
  if grep -q 'O_REGULAR' "$h"; then
    echo "  $h: uz ma O_REGULAR"
    return 0
  fi
  if grep -q '0x02000000' "$h"; then
    echo "  $h: KOLIZE 0x02000000 — NEPRIDANO, poslat: grep -n 0x02000000 $h"
    return 1
  fi
  cp "$h" "$h.pre-ao" || { echo "  $h: zaloha selhala"; return 1; }
  {
    printf '\n'
    printf '/* fix-batch-ao: O_REGULAR (netbsd-11 sys/sys/fcntl.h) */\n'
    printf '#ifndef O_REGULAR\n'
    printf '#define O_REGULAR 0x02000000 /* fail if not a regular file */\n'
    printf '#endif\n'
  } >> "$h" || { echo "  $h: append selhal"; return 1; }
  echo "  $h: + O_REGULAR (zaloha .pre-ao)"
  return 0
}

failadd=0
for h in $INC; do
  add_o "$h" || failadd=1
done

echo ""
echo "--- zdrojove hlavicky ve strome (durabilita) ---"
add_o "$TREE/sys/sys/fcntl.h" || failadd=1
add_o "$TREE/include/fcntl.h" || failadd=1

echo ""
echo "=== 3. retesty ==="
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
t time/localtime.c
t compat/time/compat_localtime.c
t compat/time/compat_asctime.c
t compat/time/compat_difftime.c

echo ""
echo "=== sanity ==="
ok=1
if [ "$failadd" -eq 1 ]; then
  echo "  problem s pridavanim O_REGULAR (kolize/chyba) — viz vypis nahore"
  ok=0
fi
if [ -n "$FAILED" ]; then
  echo "  neprojdene testy:$FAILED"
  ok=0
fi
if [ "$ok" -eq 0 ]; then
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi
echo "VYSLEDEK: OK — pokracovat dalsim buildem"
