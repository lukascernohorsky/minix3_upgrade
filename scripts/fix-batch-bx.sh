#!/bin/sh
# davka BX (korekce BW): BW predpokladala per-file COPTS s -Werror=... v libm
# Makefile — na hostu ZADNE nejsou (census: 0). Skutecny zdroj flagu je r.580
# lib/libm/Makefile (v1.242):
#   CWARNFLAGS.clang+=	-Wno-error=implicit-int-float-conversion
# Stary toolchain clang nezna warning 'implicit-int-float-conversion' vubec
# (clang 11+) a neznamou volbu -Wno-error=X HLASI s canonickym jmenem
# '-Werror=X' — proto chyba cituje -Werror=, ackoli prikaz obsahuje -Wno-error=.
# libm nema NOGCCERROR → -Werror → fatal. libc (bez -Werror) jen varovani.
# Fix BX-1: smazat VSECHNY radky s 'implicit-int-float-conversion' z makefilu
# v lib/, minix/lib/ a sys/lib/ (u nas libm Makefile r.580). Warning name je
# tomuto clangovi neznamy — radek je bud fatal, nebo ignorovan; smazani je
# vzdy v poradku. Ostatni -Wno-error= radky (znamy warning) se NEDOTYKAME.
# Baseline: b_tgamma.c prikaz z logu AS-IS → fail na unknown warning option.
# Final: tyz prikazy s odstranenymi obema formami flagu → 0/0/0.
# Zalohy .pre-bx, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
SUF=.pre-bx
FAIL=0

LOG=""
for cand in \
  "$TREE/nbsd-upgrade.log.build" \
  "$TREE/../nbsd-upgrade.log.build" \
  "$HOME/nbsd-upgrade.log.build" \
  "$HOME/Projekty/nbsd-upgrade.log.build"
do
  if [ -f "$cand" ]; then
    LOG="$cand"
    break
  fi
done

cd "$TREE" || { echo "CHYBA: neni $TREE"; exit 1; }

OBJD="$TREE/../obj/lib/libm"
[ -d "$OBJD" ] || OBJD=/tmp

cmG=""; cmE=""; cmL=""; cmGL=""
if [ -n "$LOG" ]; then
  cmE=$(grep -m1 -E 'clang.* -c .*b_exp\.c' "$LOG")
  cmL=$(grep -m1 -E 'clang.* -c .*b_log\.c' "$LOG")
  cmG=$(grep -m1 -E 'clang.* -c .*b_tgamma\.c' "$LOG")
  cmGL=$(grep -m1 -E 'clang.* -c .*b_tgammal\.c' "$LOG")
fi

# census + seznam souboru k oprave
found=""
echo "=== 1. pre-test: census + baseline (prikaz z logu) ==="
if [ -n "$LOG" ]; then
  echo "    log: $LOG"
else
  echo "    POZN: nbsd-upgrade.log.build nenalezen — baseline/final pres log preskoceny"
fi
for f in $(find lib minix/lib sys/lib -name 'Makefile*' ! -name '*.pre-*' -type f 2>/dev/null); do
  if grep -q 'implicit-int-float-conversion' "$f" 2>/dev/null; then
    echo "    nalezeno: $f"
    grep -n 'implicit-int-float-conversion' "$f" | sed 's/^/      /'
    found="$found $f"
  fi
done
if [ -z "$found" ]; then
  echo "    zadne vyskyty implicit-int-float-conversion v makefilech (jiz opraveno)"
fi
if [ -n "$found" ] && [ -n "$cmG" ]; then
  echo "--- baseline compile b_tgamma.c (BEZ fixu; fail ocekavan) ---"
  echo "    $cmG" | cut -c1-200
  ( cd "$OBJD" && eval "$cmG" ) >/dev/null 2>/tmp/bx-b.err
  _rc=$?
  _e=$(grep -c "unknown warning option '-Werror=implicit-int-float-conversion'" /tmp/bx-b.err)
  echo "    rc=$_rc (1 ocekavano), unknown warning option: $_e (>=1)"
  grep -E 'error:' /tmp/bx-b.err | head -4 | sed 's/^/      /'
  rm -f /tmp/bx-b.err
  if [ "$_rc" -eq 0 ] || [ "$_e" -lt 1 ]; then
    echo "    FAIL: baseline nepotvrdil diagnizu (rc=$_rc, unknown=$_e)"
    FAIL=1
  fi
fi

echo ""
echo "=== 2. fix ==="
for f in $found; do
  sed '/implicit-int-float-conversion/d' "$f" > /tmp/bx-f.tmp || { echo "    FAIL: sed selhal ($f)"; FAIL=1; continue; }
  if [ ! -f "$f$SUF" ]; then
    cp -p "$f" "$f$SUF"
    echo "    zaloha: $f$SUF"
  fi
  mv /tmp/bx-f.tmp "$f"
  echo "    $f: radky s implicit-int-float-conversion odstraneny"
done
if [ -z "$found" ]; then
  echo "    (zadna zmena — fix uz aplikovan)"
fi

echo ""
echo "=== 3. finalni testy + aserce ==="
nR=0
for f in $(find lib minix/lib sys/lib -name 'Makefile*' ! -name '*.pre-*' -type f 2>/dev/null); do
  if grep -q 'implicit-int-float-conversion' "$f" 2>/dev/null; then
    echo "    FAIL: $f stale obsahuje implicit-int-float-conversion"
    FAIL=1
    nR=1
  fi
done
[ "$nR" -eq 0 ] && echo "    makefily: bez implicit-int-float-conversion (OK)"
fin() {
  cm=$1; lbl=$2
  [ -z "$cm" ] && { echo "    POZN: $lbl — compile prikaz v logu nenalezen (preskoceno)"; return; }
  cmc=$(printf '%s\n' "$cm" | sed -e 's/[[:space:]]*-Wno-error=implicit-int-float-conversion//g' -e 's/[[:space:]]*-Werror=implicit-int-float-conversion//g')
  ( cd "$OBJD" && eval "$cmc" ) >/dev/null 2>/tmp/bx-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bx-b.err)
  _v=$(grep -c 'warning:' /tmp/bx-b.err)
  echo "    final compile $lbl: rc=$_rc, chyby: $_e, varoveni: $_v (0/0/0)"
  grep -E 'error:|warning:' /tmp/bx-b.err | head -5 | sed 's/^/      /'
  rm -f /tmp/bx-b.err
  if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ] || [ "$_v" -ne 0 ]; then
    echo "    FAIL: final compile $lbl"
    FAIL=1
  fi
}
fin "$cmE" "b_exp.c"
fin "$cmL" "b_log.c"
fin "$cmG" "b_tgamma.c"
fin "$cmGL" "b_tgammal.c"

echo ""
echo "=== 4. sanity + diag (poslat cely vystup) ==="
if [ -f "lib/libm/Makefile$SUF" ]; then
  echo "    diff libm Makefile proti zaloze $SUF:"
  diff "lib/libm/Makefile$SUF" lib/libm/Makefile | sed 's/^/      /'
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
