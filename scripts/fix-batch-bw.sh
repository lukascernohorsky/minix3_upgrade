#!/bin/sh
# davka BW: build po BV — libkvm prosla cela (kvm_proc fix OK). Nova chyba:
#   lib/libm: b_tgamma.pico, b_exp.pico, b_log.pico, b_tgammal.pico —
#   error: unknown warning option '-Werror=implicit-int-float-conversion'
#   [-Werror,-Wunknown-warning-option]  (4x, po jedne na soubor)
# PRICINA: hosti lib/libm/Makefile je starsi netbsd-11 snapshot, ktery jeste
# nastavuje per-file
#   COPTS.b_exp.c/b_log.c/b_tgamma.c/b_tgammal.c+= -Werror=implicit-int-float-conversion
# (upstream to pozdeji vymenil za globalni downgrade
# CWARNFLAGS.clang+= -Wno-error=implicit-int-float-conversion — repo v1.242 to
# tak ma). Toolchain clang (i586-elf32-minix-clang) tuto volbu (clang 11+)
# NEZNA → unknown warning option; libm nema NOGCCERROR → -Werror → fatal.
# libc to prezila jen proto, ze pro __MINIX bezi bez -Werror (jen varovani);
# libminc/libkvm flag nemely (per-file COPTS jen v libm Makefile).
# Fix BW-1: z libm makefilu (Makefile + gen/compiler_rt/complex Makefile.inc)
# smazat radky s -Werror=implicit-int-float-conversion. Starsi clang varovani
# stejne nemue vynucovat; -Wno-error= radky se nechavaji (nejskodive, mlci).
# Baseline: presne compile prikazy z logu (4x b_*), ocekava se fail na
# unknown warning option. Final: tyz prikazy s odstranenym flagem (tak je
# vygeneruje opraveny Makefile) → 0/0/0.
# Zalohy .pre-bw, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
FLM=lib/libm/Makefile
FLG=lib/libm/gen/Makefile.inc
FLC=lib/libm/compiler_rt/Makefile.inc
FLX=lib/libm/complex/Makefile.inc
SUF=.pre-bw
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

cmE=""; cmL=""; cmG=""; cmGL=""
if [ -n "$LOG" ]; then
  cmE=$(grep -m1 -E 'clang.* -c .*b_exp\.c' "$LOG")
  cmL=$(grep -m1 -E 'clang.* -c .*b_log\.c' "$LOG")
  cmG=$(grep -m1 -E 'clang.* -c .*b_tgamma\.c' "$LOG")
  cmGL=$(grep -m1 -E 'clang.* -c .*b_tgammal\.c' "$LOG")
fi

echo "=== 1. pre-test: vzory + baseline (prikazy z logu) ==="
if [ -n "$LOG" ]; then
  echo "    log: $LOG"
else
  echo "    POZN: nbsd-upgrade.log.build nenalezen — baseline/final pres log preskoceny"
fi
nE1=$(grep -c 'Werror=implicit-int-float-conversion' "$FLM")
nE2=$(grep -c 'Werror=implicit-int-float-conversion' "$FLG" 2>/dev/null)
nE3=$(grep -c 'Werror=implicit-int-float-conversion' "$FLC" 2>/dev/null)
nE4=$(grep -c 'Werror=implicit-int-float-conversion' "$FLX" 2>/dev/null)
echo "    libm Makefile: -Werror= radky: $nE1 (4/0), gen: $nE2 (0), compiler_rt: $nE3 (0), complex: $nE4 (0)"
if [ "$nE1" -ne 4 ] && [ "$nE1" -ne 0 ]; then
  echo "    FAIL: pocet -Werror= radku v libm Makefile neni 4 ani 0 (jiz opraveno)"
  FAIL=1
fi
if [ "$nE1" -gt 0 ] && [ -n "$cmG" ]; then
  echo "--- baseline compile b_tgamma.c (BEZ fixu; fail ocekavan) ---"
  echo "    $cmG" | cut -c1-200
  ( cd "$OBJD" && eval "$cmG" ) >/dev/null 2>/tmp/bw-b.err
  _rc=$?
  _e=$(grep -c "unknown warning option '-Werror=implicit-int-float-conversion'" /tmp/bw-b.err)
  echo "    rc=$_rc (1 ocekavano), unknown warning option: $_e (>=1)"
  grep -E 'error:' /tmp/bw-b.err | head -4 | sed 's/^/      /'
  rm -f /tmp/bw-b.err
  if [ "$_rc" -eq 0 ] || [ "$_e" -lt 1 ]; then
    echo "    FAIL: baseline nepotvrdil diagnizu"
    FAIL=1
  fi
fi

echo ""
echo "=== 2. fix ==="
fixmk() {
  f=$1
  if [ ! -f "$f" ]; then
    echo "    POZN: $f neexistuje (preskoceno)"
    return
  fi
  if grep -q 'Werror=implicit-int-float-conversion' "$f"; then
    sed '/Werror=implicit-int-float-conversion/d' "$f" > /tmp/bw-f.tmp || { echo "    FAIL: sed selhal ($f)"; FAIL=1; return; }
    if [ ! -f "$f$SUF" ]; then
      cp -p "$f" "$f$SUF"
      echo "    zaloha: $f$SUF"
    fi
    mv /tmp/bw-f.tmp "$f"
    echo "    $f: -Werror=implicit-int-float-conversion radky odstraneny"
  else
    echo "    $f: bez -Werror= radku (uz opraveno nebo nepritomno)"
  fi
}
fixmk "$FLM"
fixmk "$FLG"
fixmk "$FLC"
fixmk "$FLX"

echo ""
echo "=== 3. finalni testy + aserce ==="
nE1=$(grep -c 'Werror=implicit-int-float-conversion' "$FLM")
nE2=$(grep -c 'Werror=implicit-int-float-conversion' "$FLG" 2>/dev/null)
nE3=$(grep -c 'Werror=implicit-int-float-conversion' "$FLC" 2>/dev/null)
nE4=$(grep -c 'Werror=implicit-int-float-conversion' "$FLX" 2>/dev/null)
echo "    libm Makefile: -Werror= radky: $nE1 (0), gen: $nE2 (0), compiler_rt: $nE3 (0), complex: $nE4 (0)"
if [ "$nE1" -ne 0 ] || [ "$nE2" -ne 0 ] || [ "$nE3" -ne 0 ] || [ "$nE4" -ne 0 ]; then
  echo "    FAIL: -Werror= radky stale pritomny"
  FAIL=1
fi
fin() {
  cm=$1; lbl=$2
  [ -z "$cm" ] && { echo "    POZN: $lbl — compile prikaz v logu nenalezen (preskoceno)"; return; }
  cmc=$(printf '%s\n' "$cm" | sed 's/[[:space:]]*-Werror=implicit-int-float-conversion//g')
  ( cd "$OBJD" && eval "$cmc" ) >/dev/null 2>/tmp/bw-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bw-b.err)
  _v=$(grep -c 'warning:' /tmp/bw-b.err)
  echo "    final compile $lbl: rc=$_rc, chyby: $_e, varoveni: $_v (0/0/0)"
  grep -E 'error:|warning:' /tmp/bw-b.err | head -5 | sed 's/^/      /'
  rm -f /tmp/bw-b.err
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
echo "--- zbyvajici implicit-int-float-conversion zminky v libm makefilech ---"
grep -n 'implicit-int-float-conversion' "$FLM" "$FLG" "$FLC" "$FLX" 2>/dev/null | sed 's/^/  /' || echo "  (zadne)"
if [ -f "$FLM$SUF" ]; then
  echo ""
  echo "    diff libm Makefile proti zaloze $SUF:"
  diff "$FLM$SUF" "$FLM" | sed 's/^/      /'
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
