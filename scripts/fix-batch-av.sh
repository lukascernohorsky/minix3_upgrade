#!/bin/sh
# davka AV: DIAGNOSTICKA, read-only — zadne zmeny souboru.
# Cil: zjistit data pro fix iconv.c conflicting types
# (_iconv r. 87, __iconv r. 109):
#   1. cely error kontext vypsany clangem (vc. note: previous
#      declaration — ukaze konfliktni hlavicku + jeji radek)
#   2. vitezna iconv.h pres -M (precedens AU: muze byt destdir)
#   3. definice v iconv.c r. 78-115 (cat -A)
#   4. deklarace _iconv/__iconv ve vitezne iconv.h (kontext -B3 -A6)
#   5. verze iconv.c (head -1) + ls iconv adresare
# Vystup poslat cely. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

echo "=== 1. error kontext (clang vystup, vse) ==="
out=$("$CC" -fsyntax-only -ferror-limit=500 $FLAGS iconv/iconv.c 2>&1)
printf '%s\n' "$out" | sed 's/^/    /'

echo ""
echo "=== 2. vitezna iconv.h (-M) ==="
"$CC" -M $FLAGS iconv/iconv.c 2>/dev/null | tr ' ' '\n' | grep '/iconv[.]h$' | sort -u | sed 's/^/    /'

echo ""
echo "=== 3. iconv.c r. 78-115 (cat -A) ==="
sed -n '78,115p' iconv/iconv.c | cat -A | sed 's/^/    /'

echo ""
echo "=== 4. deklarace _iconv/__iconv ve vitezne iconv.h ==="
WIN=$("$CC" -M $FLAGS iconv/iconv.c 2>/dev/null | tr ' ' '\n' | grep '/iconv[.]h$' | sort -u | head -1)
echo "  vitez: $WIN"
if [ -n "$WIN" ] && [ -f "$WIN" ]; then
  grep -n -B3 -A6 '_iconv' "$WIN" | cat -A | sed 's/^/    /'
  echo "  --- __iconv ---"
  grep -n -B3 -A6 '__iconv' "$WIN" | cat -A | sed 's/^/    /'
else
  echo "  POZOR: vitezna iconv.h nenalezena"
fi

echo ""
echo "=== 5. info ==="
head -1 iconv/iconv.c | sed 's/^/  iconv.c: /'
ls iconv/ | sed 's/^/    /'
for h in "$TREE/include/iconv.h" "$DEST/usr/include/iconv.h" "$TREE/lib/libc/include/iconv.h"; do
  if [ -f "$h" ]; then
    echo "  existuje: $h ($(head -1 "$h" | tr -d '\t' | cut -c1-70))"
  fi
done

echo ""
echo "VYSLEDEK: OK — poslat cely vystup (diagnostika, zadne zmeny)"
exit 0
