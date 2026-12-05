#!/bin/sh
# davka BU: build po BT — libsa subr_prf prosel (v logu zadne jeji chyby).
# Nova chyba: lib/libkvm/kvm_i386.c i kvm_i386pae.c — 8x "use of undeclared
# identifier 'PTE_FRAME'/'PTE_P'/'PTE_PS'/'PTE_LGFRAME'" v kazdem (Error code
# na kvm_i386.pico i kvm_i386pae.pico; kvm.pico budilo).
# PRICINA: netbsd-11 kvm_i386.c (v1.32) / kvm_i386pae.c (v1.4) pouzivaji
# prejmenovana i386 PTE makra (PG_V->PTE_P, PG_PS->PTE_PS, PG_FRAME->PTE_FRAME,
# PG_LGFRAME->PTE_LGFRAME; stejne bitove hodnoty). Minix strom ma stale starou
# sys/arch/i386/include/pte.h (v1.27) se jmeny PG_*, PTE_* nedefinuje.
# Minix master kvm_i386.c (v1.30) i kvm_i386pae.c (v1.2) pouzivaji PG_*.
# Fix BU-1: v obou souborech vratit minix nazvy: PTE_LGFRAME->PG_LGFRAME,
# PTE_FRAME->PG_FRAME, PTE_PS->PG_PS, PTE_P->PG_V (poradi substituci davkuje
# nejdrive delsi tokeny — PTE_P je prefix PTE_PS/PTE_FRAME).
# Baseline/final: presne compile prikazy z build logu (mechanismus z BT),
# objdir libkvm. Zalohy .pre-bu, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
FK1=lib/libkvm/kvm_i386.c
FK2=lib/libkvm/kvm_i386pae.c
FPTESRC=sys/arch/i386/include/pte.h
SUF=.pre-bu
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

OBJD="$TREE/../obj/lib/libkvm"
[ -d "$OBJD" ] || OBJD=/tmp

cm1=""
cm2=""
if [ -n "$LOG" ]; then
  cm1=$(grep -m1 -E 'clang.* -c .*kvm_i386\.c' "$LOG")
  cm2=$(grep -m1 -E 'clang.* -c .*kvm_i386pae\.c' "$LOG")
fi

runptecount() {
  if [ -f "$1" ]; then
    grep -cE 'PTE_(FRAME|LGFRAME|P|PS)' "$1"
  else
    echo 0
  fi
}

runpgcount() {
  grep -oE 'PG_(FRAME|LGFRAME|V|PS)' "$1" 2>/dev/null | wc -l
}

echo "=== 1. pre-test: vzory + minix PG_* makra + baseline ==="
if [ -n "$LOG" ]; then
  echo "    log: $LOG"
else
  echo "    POZN: nbsd-upgrade.log.build nenalezen — baseline/final pres log preskoceny"
fi
nP1=$(runptecount "$FK1"); nP2=$(runptecount "$FK2")
nG1=$(runpgcount "$FK1"); nG2=$(runpgcount "$FK2")
echo "    kvm_i386.c: PTE_ radky: $nP1 (8/0), PG_ tokeny: $nG1 (0/8)"
echo "    kvm_i386pae.c: PTE_ radky: $nP2 (8/0), PG_ tokeny: $nG2 (0/8)"
if { [ "$nP1" -ne 8 ] && [ "$nP1" -ne 0 ]; } || { [ "$nP2" -ne 8 ] && [ "$nP2" -ne 0 ]; }; then
  echo "    FAIL: pocet PTE_ radek neodpovida ocekavani (8 pred fixem, 0 po)"
  FAIL=1
fi
if [ "$nP1" -eq 0 ] && [ "$nG1" -ne 8 ]; then
  echo "    FAIL: kvm_i386.c je bez PTE_ ale PG_ neni 8"
  FAIL=1
fi
if [ "$nP2" -eq 0 ] && [ "$nG2" -ne 8 ]; then
  echo "    FAIL: kvm_i386pae.c je bez PTE_ ale PG_ neni 8"
  FAIL=1
fi
nH=$(grep -cE '^#define[[:space:]]+PG_(V|FRAME|PS|LGFRAME)' "$FPTESRC")
echo "    i386/pte.h: PG_ definice: $nH (>=4 — minix stara jmena pritomna)"
if [ "$nH" -lt 4 ]; then
  echo "    FAIL: sys/arch/i386/include/pte.h nema PG_* definice — fix by nepomohl"
  FAIL=1
fi
if [ -f "$DEST/usr/include/i386/pte.h" ]; then
  nHD=$(grep -cE '^#define[[:space:]]+PG_(V|FRAME|PS|LGFRAME)' "$DEST/usr/include/i386/pte.h")
  echo "    destdir i386/pte.h: PG_ definice: $nHD (>=4)"
else
  echo "    POZN: $DEST/usr/include/i386/pte.h nenalezen (kontrola preskocena)"
fi
if [ "$nP1" -gt 0 ] && [ -n "$cm1" ]; then
  echo "--- baseline compile kvm_i386.c (BEZ fixu; fail ocekavan) ---"
  echo "    $cm1" | cut -c1-200
  ( cd "$OBJD" && eval "$cm1" ) >/dev/null 2>/tmp/bu-b.err
  _rc=$?
  _e=$(grep -c "undeclared identifier 'PTE_" /tmp/bu-b.err)
  echo "    rc=$_rc (1 ocekavano), PTE_ undeclared: $_e (>=1)"
  grep -E 'error:' /tmp/bu-b.err | head -4 | sed 's/^/      /'
  rm -f /tmp/bu-b.err
  if [ "$_rc" -eq 0 ] || [ "$_e" -lt 1 ]; then
    echo "    FAIL: baseline kvm_i386.c nepotvrdil diagnizu"
    FAIL=1
  fi
fi

echo ""
echo "=== 2. fixy ==="
fixpte() {
  f=$1
  if grep -qE 'PTE_(FRAME|LGFRAME|P|PS)' "$f"; then
    sed -e 's/PTE_LGFRAME/PG_LGFRAME/g' \
        -e 's/PTE_FRAME/PG_FRAME/g' \
        -e 's/PTE_PS/PG_PS/g' \
        -e 's/PTE_P/PG_V/g' "$f" > /tmp/bu-f.tmp || { echo "    FAIL: sed selhal ($f)"; FAIL=1; return; }
    if [ ! -f "$f$SUF" ]; then
      cp -p "$f" "$f$SUF"
      echo "    zaloha: $(basename "$f")$SUF"
    fi
    mv /tmp/bu-f.tmp "$f"
    echo "    $(basename "$f"): PTE_* -> PG_* (minix nazvy maker)"
  else
    echo "    $(basename "$f"): uz opraveno (PTE_ tokeny nepritomny)"
  fi
}
fixpte "$FK1"
fixpte "$FK2"

echo ""
echo "=== 3. finalni testy + aserce ==="
nP1=$(runptecount "$FK1"); nP2=$(runptecount "$FK2")
nG1=$(runpgcount "$FK1"); nG2=$(runpgcount "$FK2")
echo "    kvm_i386.c: PTE_: $nP1 (0), PG_: $nG1 (8)"
echo "    kvm_i386pae.c: PTE_: $nP2 (0), PG_: $nG2 (8)"
if [ "$nP1" -ne 0 ] || [ "$nP2" -ne 0 ] || [ "$nG1" -ne 8 ] || [ "$nG2" -ne 8 ]; then
  echo "    FAIL: finalni pocty PTE_/PG_ nesedi"
  FAIL=1
fi
if [ -n "$cm1" ]; then
  ( cd "$OBJD" && eval "$cm1" ) >/dev/null 2>/tmp/bu-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bu-b.err)
  _v=$(grep -c 'warning:' /tmp/bu-b.err)
  echo "    final compile kvm_i386.c: rc=$_rc, chyby: $_e, varoveni: $_v (0/0/0)"
  grep -E 'error:|warning:' /tmp/bu-b.err | head -5 | sed 's/^/      /'
  rm -f /tmp/bu-b.err
  if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ] || [ "$_v" -ne 0 ]; then
    echo "    FAIL: final compile kvm_i386.c"
    FAIL=1
  fi
fi
if [ -n "$cm2" ]; then
  ( cd "$OBJD" && eval "$cm2" ) >/dev/null 2>/tmp/bu-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bu-b.err)
  _v=$(grep -c 'warning:' /tmp/bu-b.err)
  echo "    final compile kvm_i386pae.c: rc=$_rc, chyby: $_e, varoveni: $_v (0/0/0)"
  grep -E 'error:|warning:' /tmp/bu-b.err | head -5 | sed 's/^/      /'
  rm -f /tmp/bu-b.err
  if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ] || [ "$_v" -ne 0 ]; then
    echo "    FAIL: final compile kvm_i386pae.c"
    FAIL=1
  fi
fi

echo ""
echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- kvm_i386.c: PG_ pouziti po fixu ---"
grep -n 'PG_' "$FK1" | sed 's/^/  /'
echo "--- kvm_i386pae.c: PG_ pouziti po fixu ---"
grep -n 'PG_' "$FK2" | sed 's/^/  /'
if [ -f "$FK1$SUF" ]; then
  echo ""
  echo "    diff kvm_i386.c proti zaloze $SUF:"
  diff "$FK1$SUF" "$FK1" | sed 's/^/      /'
fi
if [ -f "$FK2$SUF" ]; then
  echo ""
  echo "    diff kvm_i386pae.c proti zaloze $SUF:"
  diff "$FK2$SUF" "$FK2" | sed 's/^/      /'
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
