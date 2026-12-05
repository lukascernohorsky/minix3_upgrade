#!/bin/sh
# davka AL: prvni compile errory libc (build ~31, 3 objekty):
#   1. compat___sigaction14_sigtramp.c — chybi
#      __SIGTRAMP_SIGINFO_VERSION: netbsd-11 sys/sys/signal.h
#      definuje trampoline ABI verze (SIGINFO=2, SIGCONTEXT=1,
#      SIGCODE=0), stromovy signal.h (minix-era) je nema →
#      guardovany append do stromoveho sys/sys/signal.h
#   2. compat/time/localtime.c — chybi O_REGULAR: netbsd-11 O
#      flag (0x02000000, "fail if not a regular file"), stromovy
#      fcntl.h ho nema → guardovany append + kontrola kolize
#      hodnoty 0x02000000
#   3. compat_kevent.c — 4 errory (konflikt kevent, konflikt
#      __kevent50, 2x incomplete struct kevent100). Stromovy
#      compat_kevent.c je netbsd-11 (rin 2023, kevent100 ABI),
#      struct kevent100 + prevodni inline funkce + deklarace
#      jsou v sys/compat/sys/event.h — stromova verze je stara
#      (kevent50-era) → sync z wt netbsd-11 (zaloha .pre-al)
#   4. syntax testy vsech 3 souboru — compile flag set
#      extrahovany primo z build logu (compile prikazy tam
#      jsou cely). Log hledan v ~/Projekty/minix_upgrade,
#      ~/Projekty/minix3, ~/Projekty; prebiti: NBSD_LOG=...
# Idempotentni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
WT=/usr/home/cerluk/Projekty/nbsd-11

fail=0
FAILED=""

die() { echo "CHYBA: $1"; exit 1; }

echo "=== 0. build log ==="
LOG="${NBSD_LOG:-}"
if [ -z "$LOG" ]; then
  for f in /usr/home/cerluk/Projekty/minix_upgrade/nbsd-upgrade.log.build /usr/home/cerluk/Projekty/minix3/nbsd-upgrade.log.build /usr/home/cerluk/Projekty/nbsd-upgrade.log.build; do
    if [ -f "$f" ]; then LOG="$f"; break; fi
  done
fi
if [ -n "$LOG" ]; then
  echo "  log: $LOG"
else
  echo "  POZOR: nbsd-upgrade.log.build nenalezen — syntax testy se preskoci"
  echo "  (prebiti: NBSD_LOG=/cesta/nbsd-upgrade.log.build sh fix-batch-al.sh)"
fi

echo ""
echo "=== 1. signal.h: trampoline ABI verze ==="
SIG="$TREE/sys/sys/signal.h"
[ -f "$SIG" ] || die "neni $SIG"
if grep -q '__SIGTRAMP_SIGINFO_VERSION' "$SIG"; then
  echo "  uz definovano — nechavame"
else
  cp "$SIG" "$SIG.pre-al" || die "zaloha signal.h"
  {
    printf '\n'
    printf '/* fix-batch-al: trampoline ABI verze (netbsd-11 sys/sys/signal.h) */\n'
    printf '#ifndef __SIGTRAMP_SIGCODE_VERSION\n'
    printf '#define __SIGTRAMP_SIGCODE_VERSION 0\n'
    printf '#endif\n'
    printf '#ifndef __SIGTRAMP_SIGCONTEXT_VERSION_MIN\n'
    printf '#define __SIGTRAMP_SIGCONTEXT_VERSION_MIN 1\n'
    printf '#endif\n'
    printf '#ifndef __SIGTRAMP_SIGCONTEXT_VERSION_MAX\n'
    printf '#define __SIGTRAMP_SIGCONTEXT_VERSION_MAX 1\n'
    printf '#endif\n'
    printf '#ifndef __SIGTRAMP_SIGCONTEXT_VERSION\n'
    printf '#define __SIGTRAMP_SIGCONTEXT_VERSION 1\n'
    printf '#endif\n'
    printf '#ifndef __SIGTRAMP_SIGINFO_VERSION_MIN\n'
    printf '#define __SIGTRAMP_SIGINFO_VERSION_MIN 2\n'
    printf '#endif\n'
    printf '#ifndef __SIGTRAMP_SIGINFO_VERSION_MAX\n'
    printf '#define __SIGTRAMP_SIGINFO_VERSION_MAX 2\n'
    printf '#endif\n'
    printf '#ifndef __SIGTRAMP_SIGINFO_VERSION\n'
    printf '#define __SIGTRAMP_SIGINFO_VERSION 2\n'
    printf '#endif\n'
  } >> "$SIG" || die "append signal.h"
  echo "  + verze pridany (zaloha signal.h.pre-al)"
fi

echo ""
echo "=== 2. fcntl.h: O_REGULAR ==="
FCT="$TREE/sys/sys/fcntl.h"
[ -f "$FCT" ] || die "neni $FCT"
echo "--- stavajici O_ definice (poslednich 12) ---"
grep -n 'define O_' "$FCT" | tail -12 | sed 's/^/    /'
if grep -q 'define[ ]*O_REGULAR' "$FCT"; then
  echo "  O_REGULAR uz definovano — nechavame"
else
  if grep -q '0x02000000' "$FCT"; then
    echo "  KOLIZE: 0x02000000 uz je ve fcntl.h pouzito — O_REGULAR se NEPRIDAVA"
    echo "  poslat: grep -n 'define' $FCT | head -60"
    fail=1
  else
    cp "$FCT" "$FCT.pre-al" || die "zaloha fcntl.h"
    {
      printf '\n'
      printf '/* fix-batch-al: O_REGULAR (netbsd-11 sys/sys/fcntl.h) */\n'
      printf '#ifndef O_REGULAR\n'
      printf '#define O_REGULAR 0x02000000 /* fail if not a regular file */\n'
      printf '#endif\n'
    } >> "$FCT" || die "append fcntl.h"
    echo "  + O_REGULAR 0x02000000 pridano (zaloha fcntl.h.pre-al)"
  fi
fi

echo ""
echo "=== 3. sys/compat/sys/event.h: kevent100 ==="
DST="$TREE/sys/compat/sys/event.h"
SRC="$WT/sys/compat/sys/event.h"
[ -f "$SRC" ] || die "neni wt $SRC"
[ -f "$DST" ] || die "neni strom $DST"
echo "--- strom compat_kevent.c (1. radek — verze) ---"
head -1 "$TREE/lib/libc/compat/sys/compat_kevent.c" | sed 's/^/    /'
echo "--- strom sys/sys/event.h: kevent radky ---"
grep -n 'kevent' "$TREE/sys/sys/event.h" | head -20 | sed 's/^/    /'
echo "    __LIBC12_SOURCE__ vyskytu:"
grep -c '__LIBC12_SOURCE__' "$TREE/sys/sys/event.h" | sed 's/^/      /'
if grep -q 'struct kevent100' "$DST"; then
  echo "  kevent100 uz je — nechavame"
else
  if grep -q '__minix' "$DST"; then
    echo "  POZOR: puvodni soubor obsahuje __minix strazy — sync stejne (zaloha je)"
  fi
  cp "$DST" "$DST.pre-al" || die "zaloha compat event.h"
  cp "$SRC" "$DST" || die "kopirovani z wt"
  head -1 "$DST.pre-al" | sed 's/^/    puvodni verze: /'
  head -1 "$DST" | sed 's/^/    nova verze: /'
  echo "  + sync z wt netbsd-11 (zaloha sys/compat/sys/event.h.pre-al)"
fi

echo ""
echo "=== 4. syntax testy (compile flag set z build logu) ==="
run_test() {
  pat="$1"
  name="$2"
  if [ -z "$LOG" ]; then
    echo "  $name: PRESKOCENO (log nenalezen)"
    return 0
  fi
  line=$(grep -- "$pat" "$LOG" | grep -- ' -c ' | grep -- 'minix-clang' | head -1)
  if [ -z "$line" ]; then
    echo "  $name: compile prikaz v logu nenalezen (pattern: $pat)"
    FAILED="$FAILED $name"
    return 0
  fi
  cmd=$(printf '%s\n' "$line" | sed -e 's/[ ]-MF[ ][^ ]*//g' -e 's/[ ]-o[ ][^ ]*[.]o$//' -e 's/[ ]-c[ ]/-fsyntax-only /')
  out=$(cd "$TREE/lib/libc" && eval "$cmd" 2>&1)
  rc=$?
  if [ "$rc" -eq 0 ]; then
    warn=$(printf '%s\n' "$out" | grep -c 'warning:')
    if [ "$warn" -eq 0 ]; then
      echo "  $name: syntax OK (bez varovani)"
    else
      echo "  $name: syntax OK, ale $warn varovani:"
      printf '%s\n' "$out" | grep 'warning:' | head -5 | sed 's/^/    /'
      FAILED="$FAILED $name-warn"
    fi
  else
    echo "  $name rc=$rc — chyby:"
    printf '%s\n' "$out" | grep -E 'error:|warning:' | head -10 | sed 's/^/    /'
    FAILED="$FAILED $name"
  fi
}
run_test 'compat_kevent.c' 'compat_kevent.c'
run_test 'compat___sigaction14_sigtramp.c' 'compat_sigtramp.c'
run_test 'compat/time/localtime.c' 'compat_localtime.c'

echo ""
echo "=== sanity ==="
ok=1
grep -q '__SIGTRAMP_SIGINFO_VERSION' "$SIG" || { echo "  CHYBI sigtramp verze v signal.h"; ok=0; }
grep -q 'define[ ]*O_REGULAR' "$FCT" || { echo "  CHYBI O_REGULAR ve fcntl.h"; ok=0; }
grep -q 'struct kevent100' "$DST" || { echo "  CHYBI kevent100 v sys/compat/sys/event.h"; ok=0; }
if [ -n "$FAILED" ]; then
  echo "  neprojdene/body k doreseni:$FAILED"
  ok=0
fi
if [ "$fail" -eq 1 ]; then
  echo "  kolize O_REGULAR hodnoty"
  ok=0
fi
if [ "$ok" -eq 0 ]; then
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi
echo "VYSLEDEK: OK — pokracovat dalsim buildem"
