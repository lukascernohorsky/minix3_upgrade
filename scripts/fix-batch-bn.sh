#!/bin/sh
# davka BN: oprava dvou chyb BM (fixy samotne byly spravne, skript ne):
#  1) BM-1 gate byl prilis hruby: host gen/Makefile.inc ma DVE SRCS vetve —
#     minix (r.52: sysctlnametomib.c syslog.c telldir.c — bez syslog_ss/xsyslog)
#     a netbsd-11 (r.82/87: s syslog_ss.c i xsyslog.c; netbsd-11 ma JEDEN
#     SRCS seznam). BM gate `grep xsyslog.c` nasl netbsd vetev → append se
#     preskocil → soubory stale nejsou v minix buildu. Fix: gate na PRESNY
#     radek '^SRCS+= syslog_ss.c xsyslog.c$'; append na konec Makefile.inc
#     (top-level, za vsemi .if — plati pro obe vetve).
#  2) BM final aserce exit.c -E byla spatna: pp VZDY obsahuje DEKLARACI
#     __cxa_thread_atexit_used (stdlib/atexit.h: __dso_hidden extern bool),
#     takze baseline=2 (deklarace+pouziti) a po fixu=1 (jen deklarace).
#     exit.c guard BM-2 je OK (nm U used/run_atexit = 0). Fix aserce:
#     pp obsahuje POUZITI 'if (__cxa_thread_atexit_used)' == 0.
# Final: SRCS radek = 1; ctu syslog_ss.c/xsyslog.c/exit.c 0/0; nm definice
# syslog rodiny; exit.o bez U __cxa_thread_atexit_*; pp bez pouziti.
# Zalohy .pre-bn, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"
NM="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-nm"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

FMK=gen/Makefile.inc
FEX=stdlib/exit.c
FSS=gen/syslog_ss.c
FXS=gen/xsyslog.c
SUF=.pre-bn
FAIL=0

ctu() {
  "$CC" -O2 $FLAGS $2 -c "$1" -o /tmp/bn-b.o 2>/tmp/bn-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bn-b.err)
  _v=$(grep -c 'warning:' /tmp/bn-b.err)
  echo "    $(basename "$1"): rc=$_rc, chyby: $_e, varoveni: $_v"
  grep -E 'error:|warning:' /tmp/bn-b.err | sed 's/^/      /'
  rm -f /tmp/bn-b.err
  if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ] || [ "$_v" -ne 0 ]; then
    return 1
  fi
  return 0
}

nmu() {
  "$NM" /tmp/bn-b.o 2>/dev/null | grep -E "$1" | sed 's/^/      /'
}

nmd() {
  "$NM" /tmp/bn-b.o 2>/dev/null | grep -E "$1" | grep -cv ' U '
}

nmu1() {
  "$NM" /tmp/bn-b.o 2>/dev/null | grep -cE "^[[:space:]]+U $1\$"
}

ppe() {
  rm -f /tmp/bn-pp.i
  "$CC" -E $FLAGS "$1" -o /tmp/bn-pp.i 2>/dev/null
  if [ -f /tmp/bn-pp.i ]; then
    grep -cE "$2" /tmp/bn-pp.i
  else
    echo 0
  fi
}

echo "=== 1. pre-test: vzory + struktura gen/Makefile.inc ==="
nG=$(grep -cE '^SRCS\+= syslog_ss\.c xsyslog\.c[[:space:]]*$' "$FMK")
nX=$(grep -c 'xsyslog\.c' "$FMK")
nE=$(grep -c '__cxa_thread_atexit_used' "$FEX")
nGd=$(grep -cE '^#if !defined\(__minix\)[[:space:]]*$' "$FEX")
echo "    gen/Makefile.inc: SRCS radek syslog_ss+xsyslog: $nG (0 → prida se), xsyslog celkem: $nX (1 = netbsd vetev)"
echo "    exit.c: __cxa_thread_atexit_used vyskyty: $nE (1 = jen deklarace v pp pujde), __minix guard: $nGd (>=1 = BM-2 na miste)"
echo "--- gen/Makefile.inc: .if/.else/.endif mapa ---"
awk '/^\.if|^\.else|^\.endif/ {print "  " NR ": " $0}' "$FMK" | head -30
echo "--- gen/Makefile.inc: SRCS radky (kontext vetvi) ---"
grep -n 'SRCS' "$FMK" | sed 's/^/  /' | head -12

echo ""
echo "=== 2. fixy ==="

# fix BN-1: gen/Makefile.inc — SRCS+= syslog_ss.c xsyslog.c (gate na presny radek)
if grep -qE '^SRCS\+= syslog_ss\.c xsyslog\.c[[:space:]]*$' "$FMK"; then
  echo "    gen/Makefile.inc: SRCS radek uz existuje"
else
  if [ ! -f "$FMK$SUF" ]; then
    cp -p "$FMK" "$FMK$SUF"
    echo "    zaloha: Makefile.inc$SUF"
  fi
  cat >> "$FMK" <<'MEOF'

# MINIX3: netbsd-11 syslog signal-safe backend + xsyslog (v1.7); the minix
# SRCS branch above does not include these files (the netbsd-11 branch does,
# but is not built on MINIX). Needed for _vxsyslogp_r, _openlog_unlocked_r,
# _closelog_unlocked_r, __setlogmask_r60, _syslog_ss (misc/stack_protector.c).
# Appended at the end so it applies in both branches.
SRCS+= syslog_ss.c xsyslog.c
MEOF
  echo "    gen/Makefile.inc: SRCS+= syslog_ss.c xsyslog.c pridano"
fi

# fix BN-2: zadna zmena exit.c (BM-2 guard je na miste); pripadna re-aplikace:
if [ "$nGd" -lt 1 ]; then
  awk '
  { L[NR] = $0 }
  END {
    openg = 0
    for (i = 1; i <= NR; i++) {
      if (L[i] ~ /if[[:space:]]+\(__cxa_thread_atexit_used\)/ &&
          L[i-1] !~ /^#if !defined\(__minix\)[[:space:]]*$/) {
        print "#if !defined(__minix)"
        print L[i]
        openg = 1
        continue
      }
      if (openg == 1 && L[i] ~ /__cxa_thread_run_atexit\(\);/) {
        print L[i]
        print "#endif /* !defined(__minix) */"
        openg = 0
        continue
      }
      print L[i]
    }
  }' "$FEX" > "$FEX.bn" || { echo "CHYBA: awk fix BN-2 selhalo"; exit 1; }
  if diff -q "$FEX" "$FEX.bn" >/dev/null 2>&1; then
    rm -f "$FEX.bn"
  else
    if [ ! -f "$FEX$SUF" ]; then
      cp -p "$FEX" "$FEX$SUF"
      echo "    zaloha: exit.c$SUF"
    fi
    mv "$FEX.bn" "$FEX"
    echo "    exit.c: guard doplnen"
  fi
else
  echo "    exit.c: __minix guard uz na miste (BM-2)"
fi

echo ""
echo "=== 3. finalni testy + aserce ==="
g1=$(grep -cE '^SRCS\+= syslog_ss\.c xsyslog\.c[[:space:]]*$' "$FMK")
echo "    gen/Makefile.inc SRCS radek: $g1 (1)"
if [ "$g1" -ne 1 ]; then
  echo "    FAIL: SRCS radek chybi"
  FAIL=1
fi
ctu "$FSS" "" || FAIL=1
s1=$(nmd '_syslog_ss$')
s2=$(nmd '_syslog_ss_fun')
nmu '_syslog_ss$|_syslog_ss_fun'
echo "    syslog_ss.o definice: _syslog_ss=$s1 (>=1), _syslog_ss_fun=$s2 (>=1)"
if [ "$s1" -lt 1 ] || [ "$s2" -lt 1 ]; then
  echo "    FAIL: syslog_ss nedefinuje _syslog_ss/_syslog_ss_fun"
  FAIL=1
fi
ctu "$FXS" "" || FAIL=1
f1=$(nmd '_vxsyslogp_r')
f2=$(nmd '_openlog_unlocked_r')
f3=$(nmd '_closelog_unlocked_r')
f4=$(nmd 'setlogmask')
nmu '_vxsyslogp_r|_openlog_unlocked_r|_closelog_unlocked_r|setlogmask'
echo "    xsyslog.o definice: _vxsyslogp_r=$f1 (>=1), _openlog_unlocked_r=$f2 (>=1), _closelog_unlocked_r=$f3 (>=1), setlogmask=$f4 (>=1)"
if [ "$f1" -lt 1 ] || [ "$f2" -lt 1 ] || [ "$f3" -lt 1 ] || [ "$f4" -lt 1 ]; then
  echo "    FAIL: xsyslog nedefinuje pozadovane symboly"
  FAIL=1
fi
ctu "$FEX" "" || FAIL=1
e1=$(nmu1 '__cxa_thread_atexit_used')
e2=$(nmu1 '__cxa_thread_run_atexit')
e3=$(ppe "$FEX" 'if[[:space:]]+\(__cxa_thread_atexit_used\)')
echo "    exit.o: U used=$e1 (0), U run_atexit=$e2 (0); -E pouziti: $e3 (0)"
if [ "$e1" -gt 0 ] || [ "$e2" -gt 0 ] || [ "$e3" -ne 0 ]; then
  echo "    FAIL: exit.c stale ref TLS atexit"
  FAIL=1
fi

echo ""
echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- gen/Makefile.inc konec po fixu ---"
tail -10 "$FMK" | sed 's/^/  /'
for f in "$FMK" "$FEX"; do
  if [ -f "$f$SUF" ]; then
    echo ""
    echo "    diff $(basename "$f") proti zaloze $SUF:"
    diff -u "$f$SUF" "$f" | sed 's/^/      /' | head -30
  else
    echo ""
    echo "    $(basename "$f"): zaloza $SUF neexistuje (bez zmeny ci zustava BM zaloha)"
  fi
done
echo "--- stdlib/exit.c region ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /__cxa_thread_atexit_used/) {for(k=i-1;k<=i+4;k++) if(k>=1&&k<=NR) print "  " k ": " L[k]}}' "$FEX"

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
