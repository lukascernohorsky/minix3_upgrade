#!/bin/sh
# nbsd-fix-batch-cy: rtld.c, MINIX blok _lwp_park/_lwp_unpark
# Fix: doplneni jmen parametru (C11 v definici funkce zakazuje parametry
# bez jmen; chyby "parameter name omitted" na r. 2336-2343, 8 chyb)
set -u
FAIL=0
TREE=/usr/home/cerluk/Projekty/minix3
LOG=$TREE/nbsd-upgrade.log.build
RTLD=$TREE/libexec/ld.elf_so/rtld.c
OBJDIR=$TREE/../obj/libexec/ld.elf_so
TOOLDIR=$TREE/../obj/tooldir.FreeBSD-15.2-STABLE-amd64/bin
CLANGBIN=$TOOLDIR/i586-elf32-minix-clang
TMPALL=/tmp/cy-batch.$$
mkdir -p "$TMPALL"
cleanup() { rm -rf "$TMPALL"; }

echo "=== 1. diag ==="
echo "--- rtld.c r. 2330-2350 ---"
sed -n '2330,2350p' "$RTLD"

echo "=== 2. pre-aserce bloku ==="
FIXED=0
if grep -q 'clock_id __unused' "$RTLD"; then
  echo "(idempotence: jmena parametru jiz pritomna)"
  FIXED=1
else
  NA=$(awk 'index($0, "_lwp_park(clockid_t, int, struct timespec *, lwpid_t,") == 1 { n++ } END { print n + 0 }' "$RTLD")
  NB=$(awk 'index($0, "_lwp_unpark(lwpid_t, const void *)") == 1 { n++ } END { print n + 0 }' "$RTLD")
  if [ "$NA" -ne 1 ] || [ "$NB" -ne 1 ]; then
    echo "FAIL: neocekavany stav bloku (park=$NA, unpark=$NB), ocekavano 1/1"
    FAIL=$((FAIL+1))
  else
    echo "pre-aserce OK: blok v ocekavanem tvaru"
  fi
fi

if [ "$FAIL" -eq 0 ] && [ "$FIXED" -eq 0 ]; then
  echo "=== 3. fix: doplneni jmen parametru ==="
  cp "$RTLD" "$RTLD.pre-cy"
  awk '
BEGIN { skip = 0; badcont = 0 }
{
  if (skip == 1) {
    if (index($0, "const void *, const void *)") == 0) { badcont = 1 }
    skip = 0
    next
  }
  if (index($0, "_lwp_park(clockid_t, int, struct timespec *, lwpid_t,") == 1) {
    print "\t/* MINIX: param names (C11) */"
    print "_lwp_park(clockid_t clock_id __unused, int flags __unused,"
    print "\t    struct timespec *ts __unused, lwpid_t lid __unused,"
    print "\t    const void *unused1 __unused, const void *unused2 __unused)"
    skip = 1
    next
  }
  if (index($0, "_lwp_unpark(lwpid_t, const void *)") == 1) {
    print "\t/* MINIX: param names (C11) */"
    print "_lwp_unpark(lwpid_t lid __unused, const void *unused __unused)"
    next
  }
  print
}
END { if (badcont == 1) exit 9 }
' "$RTLD" > "$TMPALL/rtld.new"
  if [ $? -ne 0 ]; then
    echo "FAIL: neocekavana pokracovaci radka po _lwp_park (kontrola: rtld.c.pre-cy)"
    FAIL=$((FAIL+1))
  else
    mv "$TMPALL/rtld.new" "$RTLD"
    echo "jmena parametru doplnena (zaloha: rtld.c.pre-cy)"
  fi
fi

echo "=== 4. aserce ==="
if grep -q 'unused2 __unused)' "$RTLD" && grep -q 'unused __unused)' "$RTLD"; then
  if grep -q '_lwp_park(clockid_t, int' "$RTLD" || grep -q '_lwp_unpark(lwpid_t, const' "$RTLD"; then
    echo "aserce FAIL: stary anonymni tvar stale pritomen"
    FAIL=$((FAIL+1))
  else
    echo "aserce OK: nova jmena pritomna, stary tvar odstranen"
  fi
else
  if [ "$FIXED" -eq 0 ]; then
    echo "aserce FAIL: nova jmena v rtld.c chybi"
    FAIL=$((FAIL+1))
  fi
fi

echo "=== 5. final: replay compile rtld.o z logu ==="
CMDLINE=$(awk '/^CC=/ && /rtld\.c/ && $0 !~ /nbmkdep/ { last=$0 } END { if (last != "") print last }' "$LOG")
SRCMODE="cmd-from-log"
if [ -z "$CMDLINE" ]; then
  CMDLINE=$(awk -v cb="$CLANGBIN" 'index($0, cb) > 0 && index($0, "rtld.c") > 0 && index($0, "nbmkdep") == 0 && index($0, " -c ") > 0 { last=$0 } END { if (last != "") print last }' "$LOG")
  SRCMODE="cmd-direct"
fi
if [ -z "$CMDLINE" ]; then
  REF=$(awk -v cb="$CLANGBIN" 'index($0, cb) > 0 && index($0, "ld.elf_so") > 0 && index($0, "nbmkdep") == 0 && index($0, " -c ") > 0 { last=$0 } END { if (last != "") print last }' "$LOG")
  if [ -n "$REF" ]; then
    CMDLINE=$(printf '%s' "$REF" | awk -v new="$RTLD" '{ if ($NF ~ /\.c$/) $(NF) = new; print }')
    SRCMODE="cmd-flagset-reuse"
  fi
fi
if [ -n "$CMDLINE" ]; then
  echo "--- replay compile ($SRCMODE, lekce 25: -o odstranit + append vlastni) ---"
  BASE=$(printf '%s' "$CMDLINE" | sed 's# -o [^ ]\{1,\}##' | tr -s ' ')
  TMPD="$TMPALL/replay"
  mkdir -p "$TMPD"
  CW="$OBJDIR"
  [ -d "$CW" ] || CW="$TMPD"
  {
    printf 'cd "%s"\n' "$CW"
    printf '%s -o "%s"\n' "$BASE" "$TMPD/rtld.o"
  } > "$TMPD/cmd.sh"
  sh "$TMPD/cmd.sh" > "$TMPD/out.log" 2>&1
  rc=$?
  if [ -s "$TMPD/out.log" ]; then
    echo "--- compile vystup ---"
    cat "$TMPD/out.log"
  fi
  if grep -q 'parameter name omitted' "$TMPD/out.log"; then
    echo "final FAIL: chyby parameter name omitted pretrvavaji"
    FAIL=$((FAIL+1))
  elif [ "$rc" -eq 0 ] && [ -s "$TMPD/rtld.o" ]; then
    echo "final OK: rtld.o zkompilovano (rc=0), blok parametru opraven"
  else
    echo "final CASTECNE OK: blok parametru odstranen; zbyvaji jine chyby (poslat cely vystup)"
  fi
else
  echo "final FAIL: v logu neni zadny pouzitelny cmd pro rtld.c"
  FAIL=$((FAIL+1))
  echo "--- diag logu: vyskyty rtld (pro dalsi iteraci) ---"
  if grep -q 'rtld' "$LOG"; then
    grep -n 'rtld' "$LOG" | head -30
  else
    echo "(log neobsahuje rtld vubec)"
  fi
fi

if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK, spustit build pres GUI; pak diag"
  cleanup
else
  echo "VYSLEDEK: FAIL ($FAIL), poslat cely vystup"
fi
exit $FAIL
