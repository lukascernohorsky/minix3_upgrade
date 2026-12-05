#!/bin/sh
# davka BM: link libc.so po BK+BL selhal uz jen na 2 priciny (z puvodnich ~118):
#  1) XSYSLOG/SYSLOG_SS nejsou v buildu: netbsd-11 gen/Makefile.inc (v1.225)
#     ma v SRCS syslog_ss.c i xsyslog.c; host gen/Makefile.inc (minix-era)
#     je nema → v libc_pic.a chybi cela syslog rodina (_vxsyslogp_r ×7,
#     _openlog_unlocked_r ×2, _closelog_unlocked_r ×2, __setlogmask_r60,
#     _syslog_ss volane ze stack_protector.c). Fix: SRCS+= syslog_ss.c
#     xsyslog.c (append, gate grep xsyslog.c).
#  2) EXIT.C TLS ATEXIT: BK-E vyradilo cxa_thread_atexit.c (___tls_get_addr),
#     ale netbsd-11 exit.c (v1.17) ma `if (__cxa_thread_atexit_used)
#     __cxa_thread_run_atexit();` — oba symboly definuje jen
#     cxa_thread_atexit.c (__dso_hidden bool __cxa_thread_atexit_used +
#     __cxa_thread_run_atexit). Hidden unresolved → ld err
#     R_386_GOTOFF against undefined hidden symbol. Fix: #if !defined(__minix)
#     kolem if-bloku (na MINIXu TLS destruktory neexistuji;
#     __cxa_finalize(NULL) zustava).
# Pozn.: netbsd cxa_thread_atexit.c ma __weak_alias(__cxa_thread_atexit,
# __cxa_thread_atexit_impl) — "libstdc++ includes __cxa_thread_atexit
# unconditionally"; minix-era libstdc++ ji nevolá, ale pokud se v buildu
# objevi novejsi libstdc++ s timto ref, bude treba weak stub
# __cxa_thread_atexit_impl (viz log).
# Testy: ctu syslog_ss.c/xsyslog.c/exit.c 0/0; nm xsyslog definice + syslog_ss
# _syslog_ss/_syslog_ss_fun; exit.o bez U __cxa_thread_atexit_*; pp bez used.
# Zalohy .pre-bm, idempotence = bez zmeny. Spoustet odkudkoliv.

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
SUF=.pre-bm
FAIL=0

applyfix() {
  _file="$1"
  _tmp="$2"
  if diff -q "$_file" "$_tmp" >/dev/null 2>&1; then
    echo "    $(basename "$_file"): bez zmeny"
    rm -f "$_tmp"
  else
    if [ ! -f "$_file$SUF" ]; then
      cp -p "$_file" "$_file$SUF"
      echo "    zaloha: $(basename "$_file")$SUF"
    fi
    mv "$_tmp" "$_file"
    echo "    $(basename "$_file"): oprava provedena"
  fi
}

ctuv() {
  "$CC" -O2 $FLAGS $2 -c "$1" -o /tmp/bm-b.o 2>/tmp/bm-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bm-b.err)
  _v=$(grep -c 'warning:' /tmp/bm-b.err)
  echo "    $(basename "$1"): rc=$_rc, chyby: $_e, varoveni: $_v"
  grep -E 'error:|warning:' /tmp/bm-b.err | sed 's/^/      /'
  return 0
}

ctu() {
  "$CC" -O2 $FLAGS $2 -c "$1" -o /tmp/bm-b.o 2>/tmp/bm-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bm-b.err)
  _v=$(grep -c 'warning:' /tmp/bm-b.err)
  echo "    $(basename "$1"): rc=$_rc, chyby: $_e, varoveni: $_v"
  grep -E 'error:|warning:' /tmp/bm-b.err | sed 's/^/      /'
  rm -f /tmp/bm-b.err
  if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ] || [ "$_v" -ne 0 ]; then
    return 1
  fi
  return 0
}

nmu() {
  "$NM" /tmp/bm-b.o 2>/dev/null | grep -E "$1" | sed 's/^/      /'
}

nmd() {
  "$NM" /tmp/bm-b.o 2>/dev/null | grep -E "$1" | grep -cv ' U '
}

nmu1() {
  "$NM" /tmp/bm-b.o 2>/dev/null | grep -cE "^[[:space:]]+U $1\$"
}

ppe() {
  rm -f /tmp/bm-pp.i
  "$CC" -E $FLAGS "$1" -o /tmp/bm-pp.i 2>/dev/null
  if [ -f /tmp/bm-pp.i ]; then
    grep -cE "$2" /tmp/bm-pp.i
  else
    echo 0
  fi
}

echo "=== 1. pre-test: vzory + baseline ==="
nM1=$(grep -c 'xsyslog\.c' "$FMK")
nM2=$(grep -c 'syslog_ss\.c' "$FMK")
nE1=$(grep -c '__cxa_thread_atexit_used' "$FEX")
nE2=$(grep -c '__cxa_thread_run_atexit' "$FEX")
echo "    gen/Makefile.inc SRCS: xsyslog.c=$nM1 (0), syslog_ss.c=$nM2 (0)"
echo "    exit.c: __cxa_thread_atexit_used=$nE1 (1), __cxa_thread_run_atexit=$nE2 (1)"
echo "--- baseline exit.c (compile OK; nm ukaze chybne U ref) ---"
ctuv "$FEX" ""
nmu '__cxa_thread_atexit_used|__cxa_thread_run_atexit'
eU=$(nmu1 '__cxa_thread_atexit_used')
eP=$(ppe "$FEX" '__cxa_thread_atexit_used')
echo "      baseline: U __cxa_thread_atexit_used=$eU (>=1), -E used=$eP (>=1)"
echo "--- baseline syslog_ss.c + xsyslog.c (po BL 0/0) ---"
ctuv "$FSS" ""
ctuv "$FXS" ""

echo ""
echo "=== 2. kontexty pred fixem ==="
echo "--- gen/Makefile.inc: syslog radky v SRCS ---"
grep -n 'syslog' "$FMK" | sed 's/^/  /'
echo "--- stdlib/exit.c: cxa_thread_atexit region ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /__cxa_thread_atexit_used/) {for(k=i-2;k<=i+3;k++) if(k>=1&&k<=NR) print "  " k ": " L[k]}}' "$FEX"
echo "--- stdlib/Makefile.inc: cxa stav po BK-E ---"
grep -n 'cxa' stdlib/Makefile.inc | sed 's/^/  /'
echo "--- libc_pic.a: syslog clenove (pred rebuildem) ---"
PICA=$(find /usr/home/cerluk/Projekty/obj -name 'libc_pic.a' 2>/dev/null | head -1)
if [ -n "$PICA" ]; then
  "$NM" -A "$PICA" 2>/dev/null | grep -cE 'syslog\.pico|syslog_ss\.pico|xsyslog\.pico' | sed 's/^/  syslog clenu: /'
else
  echo "  libc_pic.a nenalezeno"
fi

echo ""
echo "=== 3. fixy ==="

# fix BM-1: gen/Makefile.inc — SRCS+= syslog_ss.c xsyslog.c
if grep -q 'xsyslog\.c' "$FMK"; then
  echo "    gen/Makefile.inc uz ma xsyslog.c"
else
  if [ ! -f "$FMK$SUF" ]; then
    cp -p "$FMK" "$FMK$SUF"
    echo "    zaloha: Makefile.inc$SUF"
  fi
  cat >> "$FMK" <<'MEOF'

# MINIX3: netbsd-11 syslog signal-safe backend + xsyslog (v1.7); the old
# minix SRCS list did not include these files. Needed for _vxsyslogp_r,
# _openlog_unlocked_r, _closelog_unlocked_r, __setlogmask_r60, _syslog_ss
# (called from misc/stack_protector.c).
SRCS+= syslog_ss.c xsyslog.c
MEOF
  echo "    gen/Makefile.inc: SRCS+= syslog_ss.c xsyslog.c pridano"
fi

# fix BM-2: stdlib/exit.c — TLS atexit guard na MINIX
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
}' "$FEX" > "$FEX.bm" || { echo "CHYBA: awk fix BM-2 selhalo"; exit 1; }
applyfix "$FEX" "$FEX.bm"

echo ""
echo "=== 4. finalni testy + aserce ==="
echo "--- syslog_ss.c: 0/0 + definice ---"
ctu "$FSS" "" || FAIL=1
s1=$(nmd '_syslog_ss$')
s2=$(nmd '_syslog_ss_fun')
nmu '_syslog_ss$|_syslog_ss_fun|syslog_ss'
echo "    syslog_ss.o definice: _syslog_ss=$s1 (>=1), _syslog_ss_fun=$s2 (>=1)"
if [ "$s1" -lt 1 ] || [ "$s2" -lt 1 ]; then
  echo "    FAIL: syslog_ss nedefinuje _syslog_ss/_syslog_ss_fun"
  FAIL=1
fi
echo "--- xsyslog.c: 0/0 + definice ---"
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
echo "--- exit.c: 0/0 + bez TLS atexit ref ---"
ctu "$FEX" "" || FAIL=1
e1=$(nmu1 '__cxa_thread_atexit_used')
e2=$(nmu1 '__cxa_thread_run_atexit')
e3=$(ppe "$FEX" '__cxa_thread_atexit_used')
echo "    exit.o: U used=$e1 (0), U run_atexit=$e2 (0); -E used=$e3 (0; baseline=$eP)"
if [ "$e1" -gt 0 ] || [ "$e2" -gt 0 ]; then
  echo "    FAIL: exit.c stale ref TLS atexit"
  FAIL=1
fi
if [ "$e3" -ne 0 ]; then
  echo "    FAIL: exit.c -E stale obsahuje __cxa_thread_atexit_used"
  FAIL=1
fi
echo "--- gen/Makefile.inc po fixu ---"
g1=$(grep -c 'syslog_ss\.c' "$FMK")
g2=$(grep -c 'xsyslog\.c' "$FMK")
echo "    SRCS: syslog_ss.c=$g1 (>=1), xsyslog.c=$g2 (>=1)"
if [ "$g1" -lt 1 ] || [ "$g2" -lt 1 ]; then
  echo "    FAIL: SRCS nebylo doplneno"
  FAIL=1
fi

echo ""
echo "=== 5. sanity + diag (poslat cely vystup) ==="
echo "--- stdlib/exit.c region po fixu ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /__cxa_thread_atexit_used/) {for(k=i-2;k<=i+4;k++) if(k>=1&&k<=NR) print "  " k ": " L[k]}}' "$FEX"
echo "--- gen/Makefile.inc konec po fixu ---"
tail -8 "$FMK" | sed 's/^/  /'
for f in "$FMK" "$FEX"; do
  if [ -f "$f$SUF" ]; then
    echo ""
    echo "    diff $(basename "$f") proti zaloze:"
    diff -u "$f$SUF" "$f" | sed 's/^/      /' | head -30
  fi
done

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
