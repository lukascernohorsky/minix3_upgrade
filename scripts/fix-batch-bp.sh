#!/bin/sh
# davka BP: build po BO selhal na dalsim souboru se stejnou pricinou:
#   lib/libc/gen/getprogname.c:45: fatal error: 'csu-common.h' file not found.
# NetBSD-11 (2021) presunul environ/__progname/__ps_strings do
# lib/csu/common/csu-common.h — netbsd-11 getprogname.c v1.8 i setprogname.c
# v1.7 ho includuji (stejna zmena jako _env.c z BO). BO fixovalo jen
# CPPFLAGS._env.c; per-file opravy bychom opakovali pro kazdy soubor.
# Fix BP-1: GLOBALNI `CPPFLAGS+= -I${NETBSDSRCDIR}/lib/csu/common` pro cely
# libminc — csu-common.h jsou jen deklarace (extern __common), pridani
# include path ne-skodi zadnemu importovanemu souboru. BO per-file radek
# zustava (naming jednoduche). CPPFLAGS+= za .include <bsd.lib.mk> funguje
# (pravidla .c.o expanduji promenne za behu — dokazano: BO fix za include
# _env.o zbuildil).
# Diag: grep csu-common.h na vsech importovanych libc souborech (predikce
# kompletniho seznamu dotcenych TU).
# Zalohy .pre-bp, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"
NM="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-nm"

cd "$TREE" || { echo "CHYBA: neni $TREE"; exit 1; }

FMK=minix/lib/libminc/Makefile
FGP=lib/libc/gen/getprogname.c
FSP=lib/libc/gen/setprogname.c
FENV=lib/libc/stdlib/_env.c
SUF=.pre-bp
FAIL=0

LF="-std=gnu99 --sysroot=$DEST -D_LIBMINC -I$TREE/lib/libc/include -I$TREE/lib/libc -I$TREE/lib/libc/gen -I$TREE/lib/libc/stdlib"
CSU="-I$TREE/lib/csu/common"

ctu() {
  "$CC" -O2 $2 -c "$1" -o /tmp/bp-b.o 2>/tmp/bp-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bp-b.err)
  _v=$(grep -c 'warning:' /tmp/bp-b.err)
  echo "    $(basename "$1"): rc=$_rc, chyby: $_e, varoveni: $_v"
  grep -E 'error:|warning:' /tmp/bp-b.err | sed 's/^/      /'
  rm -f /tmp/bp-b.err
  if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ] || [ "$_v" -ne 0 ]; then
    return 1
  fi
  return 0
}

echo "=== 1. pre-test: vzory + csu-common.h census importu + baseline ==="
nG=$(grep -cE '^CPPFLAGS\+= -I\$\{NETBSDSRCDIR\}/lib/csu/common[[:space:]]*$' "$FMK")
nB=$(grep -c 'CPPFLAGS._env.c' "$FMK")
echo "    libminc Makefile: globalni csu CPPFLAGS: $nG (0), BO _env per-file: $nB (1)"
echo "--- csu-common.h includujici importovane soubory (census) ---"
for f in \
  lib/libc/gen/_errno.c lib/libc/gen/getprogname.c lib/libc/gen/setprogname.c \
  lib/libc/gen/execle.c lib/libc/gen/sleep.c lib/libc/gen/time.c \
  lib/libc/gen/ctype_.c lib/libc/gen/tolower_.c lib/libc/gen/toupper_.c \
  lib/libc/gen/usleep.c lib/libc/gen/waitpid.c lib/libc/gen/sigsetops.c \
  lib/libc/misc/initfini.c lib/libc/misc/stack_protector.c \
  lib/libc/regex/regcomp.c lib/libc/regex/regerror.c \
  lib/libc/regex/regexec.c lib/libc/regex/regfree.c \
  lib/libc/stdlib/abort.c lib/libc/stdlib/atexit.c lib/libc/stdlib/_env.c \
  lib/libc/stdlib/exit.c lib/libc/stdlib/getenv.c lib/libc/stdlib/ldiv.c \
  lib/libc/stdlib/malloc.c lib/libc/stdlib/setenv.c \
  lib/libc/stdlib/reallocarr.c lib/libc/stdlib/_rand48.c \
  lib/libc/stdlib/lrand48.c lib/libc/stdlib/srand48.c \
  lib/libc/string/strdup.c lib/libc/time/localtime.c \
  lib/libc/gen/bswap64.c lib/libc/gen/rb.c lib/libc/hash/sha2/sha2.c \
  lib/libc/stdlib/random.c lib/libc/stdlib/strtoul.c \
  lib/libc/string/strcasecmp.c lib/libc/string/strcspn.c \
  lib/libc/string/strncasecmp.c lib/libc/string/strnlen.c \
  lib/libc/string/strlcat.c
do
  if [ -f "$TREE/$f" ] && grep -q 'csu-common\.h' "$TREE/$f" 2>/dev/null; then
    echo "    csu-common.h: $f"
  fi
done
echo "  (konec census)"
echo "--- baseline compile getprogname.c (BEZ -I csu) ---"
"$CC" -O2 $LF -c "$FGP" -o /tmp/bp-b.o 2>/tmp/bp-b.err
_rc=$?
echo "    rc=$_rc (1 ocekavano)"
grep -E 'error:' /tmp/bp-b.err | sed 's/^/      /'

echo ""
echo "=== 2. fix ==="

if grep -qE '^CPPFLAGS\+= -I\$\{NETBSDSRCDIR\}/lib/csu/common[[:space:]]*$' "$FMK"; then
  echo "    libminc Makefile: globalni csu CPPFLAGS uz existuje"
else
  if [ ! -f "$FMK$SUF" ]; then
    cp -p "$FMK" "$FMK$SUF"
    echo "    zaloha: Makefile$SUF (libminc)"
  fi
  cat >> "$FMK" <<'MEOF'

# MINIX3: netbsd-11 moved environ/__progname/__ps_strings common symbols to
# lib/csu/common/csu-common.h; several imported sources include it
# (_env.c, getprogname.c, setprogname.c, ...). Global include path for all
# imported libc sources — csu-common.h contains only extern declarations,
# so this cannot break anything.
CPPFLAGS+= -I${NETBSDSRCDIR}/lib/csu/common
MEOF
  echo "    libminc Makefile: globalni csu CPPFLAGS pridano"
fi

echo ""
echo "=== 3. finalni testy + aserce ==="
ctu "$FGP" "$LF $CSU" || FAIL=1
"$NM" /tmp/bp-b.o 2>/dev/null | grep -E 'getprogname|__progname' | sed 's/^/      /'
p1=$("$NM" /tmp/bp-b.o 2>/dev/null | grep -cE ' U __progname$')
echo "    getprogname.o: U __progname=$p1 (1 — definici dodava csu/libsys, ok)"
ctu "$FSP" "$LF $CSU" || FAIL=1
ctu "$FENV" "$LF $CSU" || FAIL=1
g1=$(grep -cE '^CPPFLAGS\+= -I\$\{NETBSDSRCDIR\}/lib/csu/common[[:space:]]*$' "$FMK")
echo "    libminc Makefile globalni csu CPPFLAGS: $g1 (1)"
if [ "$g1" -ne 1 ]; then
  echo "    FAIL: CPPFLAGS nepridano"
  FAIL=1
fi

echo ""
echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- libminc Makefile konec po fixu ---"
tail -12 "$FMK" | sed 's/^/  /'
if [ -f "$FMK$SUF" ]; then
  echo ""
  echo "    diff libminc Makefile proti zaloze $SUF:"
  diff -u "$FMK$SUF" "$FMK" | sed 's/^/      /' | head -20
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
