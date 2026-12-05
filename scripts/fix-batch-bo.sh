#!/bin/sh
# davka BO: libc.so.12.224 SLINKOVALA — build postoupil do minix/lib/libminc
# a selhal na: lib/libc/stdlib/_env.c:47: fatal error: 'csu-common.h' file
# not found.
# PRICINA: host _env.c je netbsd-11 verze. NetBSD-11 (2021) presunul
# definice environ/__progname/__ps_strings do NOVEHO
# lib/csu/common/csu-common.h (`extern char **environ __common;` atd. —
# "For historical reasons ... defined both in libc and csu"); minix master
# _env.c v1.9 ho jeste nema (to je netbsd-11 zmena). libc build ma
# -I${NETBSDSRCDIR}/lib/csu/common v CPPFLAGS, minix/lib/libminc/Makefile
# (_env.o se buildi z ${LIBCDIR}/stdlib pres .for loop) ho NEMA.
# Fix BO-1: CPPFLAGS._env.c+= -I${NETBSDSRCDIR}/lib/csu/common do
# minix/lib/libminc/Makefile (append, gate grep CPPFLAGS._env.c).
# Diag: existence vsech .c importu libminc (predikce dalsich fails —
# netbsd-11 mazalo/menilo soubory) + stack_protector nm watch (netbsd-11
# vola syslog_ss, ktera v libminc chybi — unresolved v .a se projevi az
# pri linku serveru, ne pri ar).
# Zalohy .pre-bo, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"
NM="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-nm"

cd "$TREE" || { echo "CHYBA: neni $TREE"; exit 1; }

FMK=minix/lib/libminc/Makefile
FENV=lib/libc/stdlib/_env.c
SUF=.pre-bo
FAIL=0

LF="-std=gnu99 --sysroot=$DEST -D_LIBMINC -I$TREE/lib/libc/include -I$TREE/lib/libc -I$TREE/lib/libc/stdlib"
CSU="-I$TREE/lib/csu/common"

echo "=== 1. pre-test: vzory + baseline ==="
nM=$(grep -c 'CPPFLAGS._env.c' "$FMK")
nE=$(grep -c 'csu-common' "$FENV")
if [ -f "$TREE/lib/csu/common/csu-common.h" ]; then nC=1; else nC=0; fi
echo "    libminc Makefile: CPPFLAGS._env.c=$nM (0), _env.c csu-common ref: $nE (1), csu-common.h existuje: $nC (1)"
if [ "$nC" -ne 1 ]; then
  echo "    CHYBA: csu-common.h v lib/csu/common chybi — fix nema smysl, poslat vystup"
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi
echo "--- _env.c include region ---"
sed -n '40,52p' "$FENV" | sed 's/^/  /'
echo "--- csu-common.h (hlavicka + symboly) ---"
grep -n 'environ\|__progname\|__ps_strings\|__common' "$TREE/lib/csu/common/csu-common.h" | sed 's/^/  /'
echo "--- baseline compile _env.c (libminc-like flags, BEZ -I csu) ---"
"$CC" -O2 $LF -c "$FENV" -o /tmp/bo-b.o 2>/tmp/bo-b.err
_rc=$?
_e=$(grep -c 'error:' /tmp/bo-b.err)
_v=$(grep -c 'warning:' /tmp/bo-b.err)
echo "    rc=$_rc (1 ocekavano), chyby: $_e, varoveni: $_v"
grep -E 'error:|warning:' /tmp/bo-b.err | sed 's/^/      /'

echo ""
echo "=== 2. fixy ==="

# fix BO-1: minix/lib/libminc/Makefile — CPPFLAGS._env.c += -I csu/common
if grep -q 'CPPFLAGS._env.c' "$FMK"; then
  echo "    libminc Makefile: CPPFLAGS._env.c uz existuje"
else
  if [ ! -f "$FMK$SUF" ]; then
    cp -p "$FMK" "$FMK$SUF"
    echo "    zaloha: Makefile$SUF (libminc)"
  fi
  cat >> "$FMK" <<'MEOF'

# MINIX3: netbsd-11 _env.c includes "csu-common.h" (environ/__progname
# common symbols moved out of _env.c in netbsd-11); libminc imports _env.o
# from lib/libc/stdlib but lacks the csu include path that libc has.
CPPFLAGS._env.c+= -I${NETBSDSRCDIR}/lib/csu/common
MEOF
  echo "    libminc Makefile: CPPFLAGS._env.c pridano"
fi

echo ""
echo "=== 3. finalni test + aserce ==="
echo "--- compile _env.c s -I csu/common ---"
"$CC" -O2 $LF $CSU -c "$FENV" -o /tmp/bo-b.o 2>/tmp/bo-b.err
_rc=$?
_e=$(grep -c 'error:' /tmp/bo-b.err)
_v=$(grep -c 'warning:' /tmp/bo-b.err)
echo "    _env.c: rc=$_rc, chyby: $_e, varoveni: $_v"
grep -E 'error:|warning:' /tmp/bo-b.err | sed 's/^/      /'
if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ]; then
  echo "    FAIL: _env.c stale nekompiluje — poslat vystup vyse"
  FAIL=1
fi
"$NM" /tmp/bo-b.o 2>/dev/null | grep -E 'environ|__libc_env_init' | sed 's/^/      /'
g1=$(grep -c 'CPPFLAGS._env.c' "$FMK")
echo "    libminc Makefile CPPFLAGS._env.c: $g1 (1)"
if [ "$g1" -lt 1 ]; then
  echo "    FAIL: CPPFLAGS nepridano"
  FAIL=1
fi

echo ""
echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- libminc Makefile konec po fixu ---"
tail -8 "$FMK" | sed 's/^/  /'
if [ -f "$FMK$SUF" ]; then
  echo ""
  echo "    diff libminc Makefile proti zaloze:"
  diff -u "$FMK$SUF" "$FMK" | sed 's/^/      /' | head -20
fi
echo "--- existence .c importu libminc (chybi = dalsi fails v buildu) ---"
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
  common/lib/libc/gen/bswap64.c common/lib/libc/gen/rb.c \
  common/lib/libc/hash/sha2/sha2.c common/lib/libc/stdlib/random.c \
  common/lib/libc/stdlib/strtoul.c common/lib/libc/string/strcasecmp.c \
  common/lib/libc/string/strcspn.c common/lib/libc/string/strncasecmp.c \
  common/lib/libc/string/strnlen.c common/lib/libc/string/strlcat.c \
  minix/lib/libc/gen/read_tsc_64.c minix/lib/libc/gen/fslib.c \
  minix/lib/libc/gen/itoa.c \
  minix/lib/libsys/kputc.c minix/lib/libsys/sys_diagctl.c
do
  if [ ! -f "$TREE/$f" ]; then
    echo "    CHYBI: $f"
  fi
done
echo "  (prazdny vypis = vse existuje)"
echo "--- stack_protector nm watch (syslog_ss v libminc neni) ---"
"$CC" -O2 -std=gnu99 --sysroot=$DEST -D_LIBMINC -I$TREE/lib/libc/include -I$TREE/lib/libc -Dxprintf=printf -c lib/libc/misc/stack_protector.c -o /tmp/bo-sp.o 2>/tmp/bo-sp.err
_rc=$?
echo "    stack_protector.c compile: rc=$_rc"
grep -E 'error:|warning:' /tmp/bo-sp.err | head -5 | sed 's/^/      /'
"$NM" /tmp/bo-sp.o 2>/dev/null | grep -E ' U ' | sed 's/^/      /' | head -10
echo "--- environ.h v minix/lib/libsys (environ.o import) ---"
ls minix/lib/libsys/environ.c 2>/dev/null | sed 's/^/  /' || echo "  environ.c v libsys nenalezen"

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
