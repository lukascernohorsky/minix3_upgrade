#!/bin/sh
# davka AX: DIAGNOSTICKA, read-only — zadne zmeny souboru.
# Cil: locale TU (mbrtoc16/c16rtomb/c8rtomb/mbrtoc8) fail na
# NBBY + uintmax_t + '<dependent type>' + expected ')' — vse
# ukazuje na pozice __BITS(...) v TU → expanze __BIT/__BITS
# ve viteznem sys/sys/cdefs.h obsahuje NBBY a uintmax_t, ktere
# TU nema dostupne (locale TU neincluduji sys/param.h ani
# stdint.h). Netbsd-11 i current __BIT pouzivaji compiler
# vestavene (__UINTMAX_TYPE__/__CHAR_BIT__) — host ma
# meziverzi. data k fixu:
#   1. chybejici identifikatory per TU + error radky
#   2. cat -A regiony kolem error radku (L-2..L+2)
#   3. vitezny sys/sys/cdefs.h pres -M
#   4. definice __BIT/__BITS/__SHIFTOUT/__SHIFTIN/__LOWEST_SET_BIT
#      + _DIAGASSERT + __CTASSERT z viteznho cdefs.h (cat -A)
#   5. NBBY ve viteznem sys/sys/param.h (je-li includnuty)
#   6. verze vsech dotcenych souboru (head -1)
# Vystup poslat cely. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

TUS="locale/mbrtoc16.c locale/c16rtomb.c locale/c8rtomb.c locale/mbrtoc8.c"

echo "=== 1. chyby per TU ==="
for t in $TUS; do
  echo "--- $t ---"
  head -1 "$t" | sed 's/^/    ver: /'
  out=$("$CC" -fsyntax-only -ferror-limit=500 $FLAGS "$t" 2>&1)
  printf '%s\n' "$out" | grep -o "use of undeclared identifier '[^']*'" | sed -e "s/use of undeclared identifier '//" -e "s/'\$//" | sort -u | sed 's/^/    chybi: /'
  printf '%s\n' "$out" | grep 'error:' | head -6 | sed 's/^/    /'
done

echo ""
echo "=== 2. cat -A regiony kolem error radku ==="
for t in $TUS; do
  out=$("$CC" -fsyntax-only $FLAGS "$t" 2>&1)
  L=$(printf '%s\n' "$out" | grep 'error:' | head -1 | sed "s/.*\([a-z0-9_]*\.c\):\([0-9][0-9]*\):.*/\2/" | head -1)
  if [ -n "$L" ] && [ "$L" -gt 2 ] 2>/dev/null; then
    echo "--- $t r.$((L - 2))-$((L + 2)) ---"
    sed -n "$((L - 2)),$((L + 2))p" "$t" | cat -A | sed 's/^/    /'
  else
    echo "--- $t: zadny error radek ---"
  fi
done

echo ""
echo "=== 3. vitezne hlavicky (-M, mbrtoc16.c) ==="
"$CC" -M $FLAGS locale/mbrtoc16.c 2>/dev/null | tr ' ' '\n' | grep -E '/(cdefs|param|assert|stdint|uchar)[.]h$' | sort -u | sed 's/^/    /'

echo ""
echo "=== 4. definice z viteznho cdefs.h (cat -A) ==="
CDEFS=$("$CC" -M $FLAGS locale/mbrtoc16.c 2>/dev/null | tr ' ' '\n' | grep '/cdefs[.]h$' | sort -u | head -1)
echo "  vitez: $CDEFS"
if [ -n "$CDEFS" ] && [ -f "$CDEFS" ]; then
  echo "  ver: $(head -1 "$CDEFS" | tr -d '\t')"
  for m in __BIT __BITS __SHIFTOUT __SHIFTIN __LOWEST_SET_BIT _DIAGASSERT __CTASSERT; do
    echo "  --- definice $m ---"
    grep -n "#define[[:space:]]*$m" "$CDEFS" | head -3 | sed 's/^/    /'
    grep -A6 "#define[[:space:]]*$m(" "$CDEFS" | head -9 | cat -A | sed 's/^/    /'
  done
else
  echo "  POZOR: cdefs.h nenalezen"
fi

echo ""
echo "=== 5. NBBY ve viteznem param.h ==="
PARAM=$("$CC" -M $FLAGS locale/mbrtoc16.c 2>/dev/null | tr ' ' '\n' | grep '/param[.]h$' | sort -u | head -1)
echo "  vitez param.h: ${PARAM:-NEINCLUDNUTY}"
for p in "$TREE/sys/sys/param.h" "$DEST/usr/include/sys/param.h"; do
  if [ -f "$p" ]; then
    grep -n 'NBBY' "$p" | head -3 | sed 's/^/    /'
  else
    echo "  $p: neexistuje"
  fi
done

echo ""
echo "=== 6. verze souboru ==="
for t in $TUS; do
  echo "  $t: $(head -1 "$t" | tr -d '\t')"
done
for h in "$TREE/sys/sys/cdefs.h" "$DEST/usr/include/sys/cdefs.h" "$TREE/lib/libc/include/assert.h"; do
  if [ -f "$h" ]; then
    echo "  $h: $(head -1 "$h" | tr -d '\t')"
  fi
done

echo ""
echo "VYSLEDEK: OK — poslat cely vystup (diagnostika, zadne zmeny)"
exit 0
