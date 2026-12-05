#!/bin/sh
# davka AS: build — 2 TU:
# A) gen/sysconf.c: 15x use of undeclared identifier (seznam je uplny,
#    clang error-limit 20 nebyl dosazen):
#    _SC_RTSIG_MAX 345, SIGRTMAX/SIGRTMIN 346, _POSIX_SPAWN 361,
#    _SC_AVPHYS_PAGES 389, _POSIX_THREAD_PRIO_PROTECT 430,
#    _SC_TIMER_MAX 437, _SC_SEM_NSEMS_MAX 439, _SC_CPUTIME 441,
#    _POSIX_CPUTIME 442, _SC_THREAD_CPUTIME 443,
#    _POSIX_THREAD_CPUTIME 444, _SC_DELAYTIMER_MAX 445,
#    _SC_SIGQUEUE_MAX 447, _SC_REALTIME_SIGNALS 449
#    (HW_PHYSMEM64/HW_NCPUONLINE/VM_UVMEXP2/USER_ATEXIT_MAX v erroru
#    nejsou → strom je ma)
# B) gen/syslog.c pres syslog_private.h r. 43/49: __sysloglike makro
#    (netbsd-11 sys/sys/cdefs.h r. 586; trida AP __nothing)
# Hodnoty (fetch netbsd-11):
#   sys/sys/unistd.h: _SC_TIMER_MAX 88, _SC_SEM_NSEMS_MAX 89,
#     _SC_CPUTIME 90, _SC_THREAD_CPUTIME 91, _SC_DELAYTIMER_MAX 92,
#     _SC_SIGQUEUE_MAX 93, _SC_REALTIME_SIGNALS 94, _SC_RTSIG_MAX 95,
#     _SC_AVPHYS_PAGES 122; _POSIX_SPAWN 200809L, _POSIX_CPUTIME 200112L,
#     _POSIX_THREAD_CPUTIME 200112L, _POSIX_THREAD_PRIO_PROTECT 200112L
#   sys/sys/signal.h: SIGRTMIN 33, SIGRTMAX 63
#   sys/sys/cdefs.h: __sysloglike + alias __syslog__ __printf__
# Vitezci: <sys/*.h> pres -I$TREE/sys = STROM. Destdir build-artifact
# kopie take (AR precedent). Sekce:
#   1. pre-test: uplny vypis chybejicich identifikatoru obou TU
#      (-ferror-limit=500)
#   2. appends do strom sys/sys/unistd.h (13 konstant)
#   3. appends do strom sys/sys/signal.h (SIGRTMIN/SIGRTMAX)
#   4. __sysloglike do strom sys/sys/cdefs.h
#   5. destdir build-artifact kopie (stejne appends)
#   6. syntax testy gen/sysconf.c + gen/syslog.c
# Idempotentni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FAILED=""

[ -x "$CC" ] || { echo "CHYBA: neni $CC"; echo "VYSLEDEK: FAIL"; exit 1; }
cd "$TREE/lib/libc" || { echo "CHYBA: cd lib/libc"; echo "VYSLEDEK: FAIL"; exit 1; }
FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

echo "=== 1. pre-test: chybejici identifikatory (uplny vypis) ==="
missing_ids() {
  "$CC" -fsyntax-only -ferror-limit=500 $FLAGS "$1" 2>&1 | grep -o "use of undeclared identifier '[^']*'" | sed -e "s/use of undeclared identifier '//" -e "s/'\$//" | sort -u
}
SC_MISS=$(missing_ids gen/sysconf.c)
SYS_MISS=$(missing_ids gen/syslog.c)
echo "  gen/sysconf.c chybi:"
printf '%s\n' "$SC_MISS" | sed 's/^/    /'
echo "  gen/syslog.c chybi:"
printf '%s\n' "$SYS_MISS" | sed 's/^/    /'

add_const() {
  h="$1"
  name="$2"
  val="$3"
  lbl="${4:-sys/sys/unistd.h}"
  if [ ! -f "$h" ]; then
    echo "  $h: neexistuje — preskakuji"
    return 0
  fi
  if grep -Eq "#define[[:space:]]+$name([[:space:](]|$)" "$h"; then
    echo "  $h: $name uz definovano — preskakuji"
    return 0
  fi
  if [ ! -f "$h.pre-as" ]; then
    cp "$h" "$h.pre-as" || { echo "  $h: zaloha selhala"; return 1; }
  fi
  {
    printf '\n'
    printf '/* fix-batch-as: %s (netbsd-11 %s) */\n' "$name" "$lbl"
    printf '#ifndef %s\n' "$name"
    printf '#define\t%s\t\t%s\n' "$name" "$val"
    printf '#endif\n'
  } >> "$h" || { echo "  $h: append selhal"; return 1; }
  echo "  $h: + $name $val"
  return 0
}

echo ""
echo "=== 2. strom sys/sys/unistd.h (_SC_ + _POSIX_) ==="
U="$TREE/sys/sys/unistd.h"
add_const "$U" _SC_TIMER_MAX 88 || FAILED="$FAILED sc:timermax"
add_const "$U" _SC_SEM_NSEMS_MAX 89 || FAILED="$FAILED sc:semnsems"
add_const "$U" _SC_CPUTIME 90 || FAILED="$FAILED sc:cputime"
add_const "$U" _SC_THREAD_CPUTIME 91 || FAILED="$FAILED sc:threadcputime"
add_const "$U" _SC_DELAYTIMER_MAX 92 || FAILED="$FAILED sc:delaytimer"
add_const "$U" _SC_SIGQUEUE_MAX 93 || FAILED="$FAILED sc:sigqueue"
add_const "$U" _SC_REALTIME_SIGNALS 94 || FAILED="$FAILED sc:rt"
add_const "$U" _SC_RTSIG_MAX 95 || FAILED="$FAILED sc:rtsig"
add_const "$U" _SC_AVPHYS_PAGES 122 || FAILED="$FAILED sc:avphys"
add_const "$U" _POSIX_SPAWN 200809L || FAILED="$FAILED posix:spawn"
add_const "$U" _POSIX_CPUTIME 200112L || FAILED="$FAILED posix:cputime"
add_const "$U" _POSIX_THREAD_CPUTIME 200112L || FAILED="$FAILED posix:tcputime"
add_const "$U" _POSIX_THREAD_PRIO_PROTECT 200112L || FAILED="$FAILED posix:protect"

echo ""
echo "=== 3. strom sys/sys/signal.h (SIGRTMIN/SIGRTMAX) ==="
S="$TREE/sys/sys/signal.h"
add_const "$S" SIGRTMIN 33 sys/sys/signal.h || FAILED="$FAILED sig:rtmin"
add_const "$S" SIGRTMAX 63 sys/sys/signal.h || FAILED="$FAILED sig:rtmax"

echo ""
echo "=== 4. strom sys/sys/cdefs.h (__sysloglike) ==="
C="$TREE/sys/sys/cdefs.h"
if [ ! -f "$C" ]; then
  echo "  CHYBA: neni $C"
  FAILED="$FAILED cdefs:missing"
else
  if grep -q '__sysloglike' "$C"; then
    echo "  $C: __sysloglike uz definovano — preskakuji"
  else
    if cp "$C" "$C.pre-as"; then
      {
        printf '\n'
        printf '/* fix-batch-as: __sysloglike (netbsd-11 sys/sys/cdefs.h) */\n'
        printf '#ifndef __sysloglike\n'
        printf '#ifndef __syslog__\n'
        printf '#define __syslog__ __printf__\n'
        printf '#endif\n'
        printf '#define __sysloglike(fmtarg, firstvararg) __attribute__((__format__ (__syslog__, fmtarg, firstvararg)))\n'
        printf '#endif\n'
      } >> "$C" || { echo "  $C: append selhal"; FAILED="$FAILED cdefs:append"; }
      echo "  $C: + __sysloglike (zaloha .pre-as)"
    else
      echo "  $C: zaloha selhala"
      FAILED="$FAILED cdefs:backup"
    fi
  fi
fi

echo ""
echo "=== 5. destdir build-artifact (nainstalovane kopie) ==="
add_const "$DEST/usr/include/sys/unistd.h" _SC_TIMER_MAX 88 || FAILED="$FAILED d-sc:timermax"
add_const "$DEST/usr/include/sys/unistd.h" _SC_SEM_NSEMS_MAX 89 || FAILED="$FAILED d-sc:semnsems"
add_const "$DEST/usr/include/sys/unistd.h" _SC_CPUTIME 90 || FAILED="$FAILED d-sc:cputime"
add_const "$DEST/usr/include/sys/unistd.h" _SC_THREAD_CPUTIME 91 || FAILED="$FAILED d-sc:threadcputime"
add_const "$DEST/usr/include/sys/unistd.h" _SC_DELAYTIMER_MAX 92 || FAILED="$FAILED d-sc:delaytimer"
add_const "$DEST/usr/include/sys/unistd.h" _SC_SIGQUEUE_MAX 93 || FAILED="$FAILED d-sc:sigqueue"
add_const "$DEST/usr/include/sys/unistd.h" _SC_REALTIME_SIGNALS 94 || FAILED="$FAILED d-sc:rt"
add_const "$DEST/usr/include/sys/unistd.h" _SC_RTSIG_MAX 95 || FAILED="$FAILED d-sc:rtsig"
add_const "$DEST/usr/include/sys/unistd.h" _SC_AVPHYS_PAGES 122 || FAILED="$FAILED d-sc:avphys"
add_const "$DEST/usr/include/sys/unistd.h" _POSIX_SPAWN 200809L || FAILED="$FAILED d-posix:spawn"
add_const "$DEST/usr/include/sys/unistd.h" _POSIX_CPUTIME 200112L || FAILED="$FAILED d-posix:cputime"
add_const "$DEST/usr/include/sys/unistd.h" _POSIX_THREAD_CPUTIME 200112L || FAILED="$FAILED d-posix:tcputime"
add_const "$DEST/usr/include/sys/unistd.h" _POSIX_THREAD_PRIO_PROTECT 200112L || FAILED="$FAILED d-posix:protect"
add_const "$DEST/usr/include/sys/signal.h" SIGRTMIN 33 sys/sys/signal.h || FAILED="$FAILED d-sig:rtmin"
add_const "$DEST/usr/include/sys/signal.h" SIGRTMAX 63 sys/sys/signal.h || FAILED="$FAILED d-sig:rtmax"
if [ -f "$DEST/usr/include/sys/cdefs.h" ] && ! grep -q '__sysloglike' "$DEST/usr/include/sys/cdefs.h"; then
  cp "$DEST/usr/include/sys/cdefs.h" "$DEST/usr/include/sys/cdefs.h.pre-as" || FAILED="$FAILED d-cdefs:backup"
  {
    printf '\n'
    printf '/* fix-batch-as: __sysloglike (netbsd-11 sys/sys/cdefs.h) */\n'
    printf '#ifndef __sysloglike\n'
    printf '#ifndef __syslog__\n'
    printf '#define __syslog__ __printf__\n'
    printf '#endif\n'
    printf '#define __sysloglike(fmtarg, firstvararg) __attribute__((__format__ (__syslog__, fmtarg, firstvararg)))\n'
    printf '#endif\n'
  } >> "$DEST/usr/include/sys/cdefs.h" || FAILED="$FAILED d-cdefs:append"
  echo "  destdir/usr/include/sys/cdefs.h: + __sysloglike"
else
  echo "  destdir/usr/include/sys/cdefs.h: preskakuji (chybi nebo uz ma)"
fi

echo ""
echo "=== 6. syntax testy ==="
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
    printf '%s\n' "$out" | grep -E 'error:|warning:' | head -12 | sed 's/^/    /'
    echo "  $1: chybejici identifikatory po fixu:"
    printf '%s\n' "$("$CC" -fsyntax-only -ferror-limit=500 $FLAGS "$1" 2>&1 | grep -o "use of undeclared identifier '[^']*'" | sed -e "s/use of undeclared identifier '//" -e "s/'\$//" | sort -u)" | sed 's/^/    /'
    FAILED="$FAILED $1"
  fi
}
t gen/sysconf.c
t gen/syslog.c

echo ""
echo "=== sanity ==="
ok=1
for c in _SC_TIMER_MAX _SC_SEM_NSEMS_MAX _SC_CPUTIME _SC_THREAD_CPUTIME _SC_DELAYTIMER_MAX _SC_SIGQUEUE_MAX _SC_REALTIME_SIGNALS _SC_RTSIG_MAX _SC_AVPHYS_PAGES _POSIX_SPAWN _POSIX_CPUTIME _POSIX_THREAD_CPUTIME _POSIX_THREAD_PRIO_PROTECT; do
  grep -q "#define[[:space:]]*$c" "$U" || { echo "  CHYBI $c ve strom sys/sys/unistd.h"; ok=0; }
done
grep -q '#define[[:space:]]*SIGRTMIN' "$S" || { echo "  CHYBI SIGRTMIN ve strom sys/sys/signal.h"; ok=0; }
grep -q '#define[[:space:]]*SIGRTMAX' "$S" || { echo "  CHYBI SIGRTMAX ve strom sys/sys/signal.h"; ok=0; }
grep -q '__sysloglike' "$C" || { echo "  CHYBI __sysloglike ve strom sys/sys/cdefs.h"; ok=0; }
if [ -n "$FAILED" ]; then
  echo "  neprojdene polozky:$FAILED"
  ok=0
fi
if [ "$ok" -eq 0 ]; then
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi
echo "VYSLEDEK: OK — dalsi build (compile libc pokracuje; iterovat dalsi chyby)"
