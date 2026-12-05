#!/bin/sh
# davka BS: build po BR selhal na regcomp.c v libminc:
#   lib/libc/regex/regcomp.c:1699:8: error: implicit declaration of function
#   'reallocarray' is invalid in C99 [-Werror,-Wimplicit-function-declaration]
#   + 6x "incompatible integer to pointer conversion ... from 'int'"
#   (1699 allocset, 1770 CHadd, 1802 CHaddrange, 1829 CHaddtype,
#    1963 enlarge, 1985 stripsnug).
# Pricina: netbsd-11 regcomp.c (v1.49) vola reallocarray(); host
# include/stdlib.h je stale stara v1.115 (2015), ktera ho deklaruje JEN pod
# _OPENBSD_SOURCE (upstream netbsd-11 stdlib.h v1.130 ho deklaruje take pod
# _NETBSD_SOURCE, ktere featuretest.h defaultne nastavi — stara v1.115 ne).
# libc build to prosel, protoze lib/libc/Makefile.inc pro __MINIX nastavuje
# NOGCCERROR/NOCLANGERROR => bez -Werror zustala implicitni deklarace a
# int-conversion jen varovanim (na i386 je int a pointer stejne siroky, takze
# se to zlinkovalo a funguje). libminc Makefile NOGCCERROR nema => -Werror.
# Fix BS-1: CPPFLAGS.regcomp.c+= -D_OPENBSD_SOURCE do libminc Makefile
# (stejny pristup, jaky pouziva samotne reallocarray.c: #define _OPENBSD_SOURCE).
# Fix BS-2: import reallocarray.o (lib/libc/stdlib/reallocarray.c) do libminc —
# regcomp.o bude mit U reallocarray; bez definice by link serveru selhal.
# reallocarray.c vola reallocarr, namespace.h to remapuje na _reallocarr,
# ktere definuje jiz importovany reallocarr.o. Jiny importovany soubor
# reallocarray/strtonum nepouziva (census nize, aserce).
# Zalohy .pre-bs, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"
NM="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-nm"

cd "$TREE" || { echo "CHYBA: neni $TREE"; exit 1; }

FMK=minix/lib/libminc/Makefile
FRC=lib/libc/regex/regcomp.c
FRA=lib/libc/stdlib/reallocarray.c
SUF=.pre-bs
FAIL=0

LF="-std=gnu99 --sysroot=$DEST -D_LIBMINC -I$TREE/lib/libc/include -I$TREE/lib/libc -I$TREE/lib/libc/gen -I$TREE/lib/libc/stdlib"
CSU="-I$TREE/lib/csu/common"
RF="$LF $CSU -I$TREE/lib/libc/regex -Werror"

ctu() {
  "$CC" -O2 $2 -c "$1" -o /tmp/bs-b.o 2>/tmp/bs-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bs-b.err)
  _v=$(grep -c 'warning:' /tmp/bs-b.err)
  echo "    $(basename "$1"): rc=$_rc, chyby: $_e, varoveni: $_v"
  grep -E 'error:|warning:' /tmp/bs-b.err | sed 's/^/      /'
  rm -f /tmp/bs-b.err
  if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ] || [ "$_v" -ne 0 ]; then
    return 1
  fi
  return 0
}

applyfix() {
  f=$1; t=$2
  if [ ! -f "$f$SUF" ]; then
    cp -p "$f" "$f$SUF"
    echo "    zaloha: $(basename "$f")$SUF"
  fi
  mv "$t" "$f"
}

echo "=== 1. pre-test: vzory + reallocarray census importu + baseline ==="
nI=$(grep -c 'regcomp\.o' "$FMK")
nC=$(grep -c 'CPPFLAGS\.regcomp\.c' "$FMK")
nR=$(grep -c 'reallocarray\.o' "$FMK")
echo "    libminc Makefile: regcomp import: $nI (>=1), regcomp CPPFLAGS: $nC (0/1), reallocarray.o: $nR (0/1)"
if [ "$nI" -lt 1 ]; then
  echo "    FAIL: libminc neimportuje regcomp.o — struktura jina nez cekano"
  FAIL=1
fi
if [ ! -f "$FRA" ]; then
  echo "    FAIL: $FRA neexistuje"
  FAIL=1
fi
echo "--- reallocarray/strtonum v importovanych souborech (census) ---"
_nother=0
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
  if [ -f "$TREE/$f" ] && grep -qE 'reallocarray|strtonum' "$TREE/$f" 2>/dev/null; then
    echo "    $f"
    if [ "$f" != "lib/libc/regex/regcomp.c" ]; then
      _nother=$((_nother+1))
    fi
  fi
done
echo "  (konec census; dalsi soubory s reallocarray/strtonum: $_nother (0))"
if [ "$_nother" -ne 0 ]; then
  echo "    FAIL: i jine importovane soubory pouzivaji reallocarray/strtonum — per-file fix nestaci"
  FAIL=1
fi
echo "--- baseline compile regcomp.c (BEZ -D_OPENBSD_SOURCE; fail ocekavan) ---"
"$CC" -O2 $RF -c "$FRC" -o /tmp/bs-b.o 2>/tmp/bs-b.err
_rc=$?
_e=$(grep -c "implicit declaration of function 'reallocarray'" /tmp/bs-b.err)
echo "    rc=$_rc (1 ocekavano), implicit reallocarray: $_e (>=1)"
grep -E 'error:' /tmp/bs-b.err | head -8 | sed 's/^/      /'
rm -f /tmp/bs-b.err
if [ "$_rc" -eq 0 ] || [ "$_e" -lt 1 ]; then
  echo "    FAIL: baseline nepotvrdil diagnizu (rc=$_rc, implicit=$_e)"
  FAIL=1
fi

echo ""
echo "=== 2. fixy ==="

if grep -q 'reallocarray\.o' "$FMK"; then
  echo "    libminc Makefile: reallocarray.o import uz existuje"
else
  awk '{ sub(/reallocarr\.o _rand48\.o/, "reallocarr.o reallocarray.o _rand48.o"); print }' "$FMK" > /tmp/bs-mk.tmp || { echo "    FAIL: awk selhal"; FAIL=1; }
  if [ -f /tmp/bs-mk.tmp ]; then
    applyfix "$FMK" /tmp/bs-mk.tmp
    echo "    libminc Makefile: reallocarray.o pridano do import listu (stdlib)"
  fi
fi

if grep -q 'CPPFLAGS\.regcomp\.c+= -D_OPENBSD_SOURCE' "$FMK"; then
  echo "    libminc Makefile: regcomp _OPENBSD_SOURCE uz existuje"
else
  cat >> "$FMK" <<'MEOF'

# MINIX3: netbsd-11 regcomp.c (v1.49) calls reallocarray() at six places
# (allocset, CHadd, CHaddrange, CHaddtype, enlarge, stripsnug). The host
# include/stdlib.h (still v1.115) declares it only under _OPENBSD_SOURCE;
# upstream netbsd-11 stdlib.h (v1.130) also under _NETBSD_SOURCE. The libc
# build never noticed because lib/libc/Makefile.inc sets NOGCCERROR for
# __MINIX (no -Werror); libminc builds with -Werror. Same approach as
# reallocarray.c itself: "#define _OPENBSD_SOURCE".
CPPFLAGS.regcomp.c+= -D_OPENBSD_SOURCE
MEOF
  echo "    libminc Makefile: regcomp _OPENBSD_SOURCE pridano"
fi

echo ""
echo "=== 3. finalni testy + aserce ==="
ctu "$FRC" "$RF -D_OPENBSD_SOURCE" || FAIL=1
"$NM" /tmp/bs-b.o 2>/dev/null | grep -E 'regcomp|reallocarray' | sed 's/^/      /'
p1=$("$NM" /tmp/bs-b.o 2>/dev/null | grep -cE ' U reallocarray$')
p2=$("$NM" /tmp/bs-b.o 2>/dev/null | grep -cE ' [TW] _?regcomp$')
echo "    regcomp.o: U reallocarray=$p1 (>=1), regcomp export=$p2 (>=1; T _regcomp/W regcomp remap ok)"
if [ "$p1" -lt 1 ] || [ "$p2" -lt 1 ]; then
  echo "    FAIL: regcomp.o nm aserce"
  FAIL=1
fi
ctu "$FRA" "$RF" || FAIL=1
"$NM" /tmp/bs-b.o 2>/dev/null | grep -E 'reallocarr' | sed 's/^/      /'
q1=$("$NM" /tmp/bs-b.o 2>/dev/null | grep -cE ' T reallocarray$')
q2=$("$NM" /tmp/bs-b.o 2>/dev/null | grep -cE ' U _?reallocarr$')
echo "    reallocarray.o: T reallocarray=$q1 (1), U reallocarr/_reallocarr=$q2 (>=1; definici dodava reallocarr.o)"
if [ "$q1" -ne 1 ] || [ "$q2" -lt 1 ]; then
  echo "    FAIL: reallocarray.o nm aserce"
  FAIL=1
fi
g1=$(grep -c 'CPPFLAGS\.regcomp\.c+= -D_OPENBSD_SOURCE' "$FMK")
g2=$(grep -c 'reallocarray\.o' "$FMK")
echo "    libminc Makefile: regcomp CPPFLAGS=$g1 (1), reallocarray.o=$g2 (1)"
if [ "$g1" -ne 1 ] || [ "$g2" -ne 1 ]; then
  echo "    FAIL: Makefile fixy nejsou v finalnim stavu"
  FAIL=1
fi

echo ""
echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- libminc Makefile: stdlib import list po fixu ---"
grep -n -B3 'reallocarray\.o' "$FMK" | sed 's/^/  /'
echo ""
echo "--- libminc Makefile konec po fixu ---"
tail -12 "$FMK" | sed 's/^/  /'
if [ -f "$FMK$SUF" ]; then
  echo ""
  echo "    diff libminc Makefile proti zaloze $SUF:"
  diff -u "$FMK$SUF" "$FMK" | sed 's/^/      /' | head -40
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
