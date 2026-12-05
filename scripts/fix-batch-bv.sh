n/sh
# davka BV: build po BU — kvm_i386.c i kvm_i386pae.c prosly (v logu zadne
# jejich chyby). Nova jedina chyba:
#   lib/libkvm/kvm_proc.c:616:20: error: implicit declaration of function
#   'P_WAITSTATUS' is invalid in C99 [-Werror,-Wimplicit-function-declaration]
# PRICINA: netbsd-11 kvm_proc.c (v1.100.2.2) v kvm_getproc2 dela
#   kp2p->p_xstat = P_WAITSTATUS(&kp->kp_proc);
# P_WAITSTATUS je makro z netbsd-11 sys/proc.h (v1.373):
#   #define P_WAITSTATUS(p) W_EXITCODE((p)->p_xexit, ((p)->p_xsig | ...
# — pracuje s p_xexit/p_xsig, na ktere se p_xstat rozdelil (~2017). Host
# sys/sys/proc.h je stara v1.323 (2015): p_xstat jeste existuje jako u_short
# ("Exit status for wait; also stop signal"), p_xexit/p_xsig NE a P_WAITSTATUS
# tam neni. I kdybych makro dodal, pole by neexistovala.
# Minix master kvm_proc.c (v1.90, r.641) dela na stejnem miste prostou kopii:
#   kp2p->p_xstat = kp->kp_proc.p_xstat;
# (minix kernel plni kp_proc.p_xstat primo jako wait status — stara sémantika).
# Ostatni netbsd-11 konstrukce v souboru jsou v poradku: P_ZOMBIE minix
# proc.h ma, kl[0] (kinfo_lwp) minix master take pouzival.
# Fix BV-1: r.616 P_WAITSTATUS(&kp->kp_proc) -> kp->kp_proc.p_xstat
# (presna forma z minix masteru).
# Baseline/final: presny compile prikaz z build logu (mechanismus BT/BU),
# objdir libkvm. Zalohy .pre-bv, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
FKP=lib/libkvm/kvm_proc.c
SUF=.pre-bv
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
if [ -n "$LOG" ]; then
  cm1=$(grep -m1 -E 'clang.* -c .*kvm_proc\.c' "$LOG")
fi

echo "=== 1. pre-test: vzory + baseline (prikaz z logu) ==="
if [ -n "$LOG" ]; then
  echo "    log: $LOG"
else
  echo "    POZN: nbsd-upgrade.log.build nenalezen — baseline/final pres log preskoceny"
fi
nW=$(grep -c 'P_WAITSTATUS' "$FKP")
nM=$(grep -c 'kp2p->p_xstat = kp->kp_proc\.p_xstat;' "$FKP")
echo "    kvm_proc.c: P_WAITSTATUS: $nW (1/0), minix forma: $nM (0/1)"
if { [ "$nW" -ne 1 ] && [ "$nW" -ne 0 ]; } || { [ "$nW" -eq 0 ] && [ "$nM" -ne 1 ]; }; then
  echo "    FAIL: neocekavany stav kvm_proc.c (P_WAITSTATUS=$nW, minix forma=$nM)"
  FAIL=1
fi
if [ "$nW" -gt 0 ] && [ -n "$cm1" ]; then
  echo "--- baseline compile kvm_proc.c (BEZ fixu; fail ocekavan) ---"
  echo "    $cm1" | cut -c1-200
  ( cd "$OBJD" && eval "$cm1" ) >/dev/null 2>/tmp/bv-b.err
  _rc=$?
  _e=$(grep -c "implicit declaration of function 'P_WAITSTATUS'" /tmp/bv-b.err)
  echo "    rc=$_rc (1 ocekavano), implicit P_WAITSTATUS: $_e (>=1)"
  grep -E 'error:' /tmp/bv-b.err | head -4 | sed 's/^/      /'
  rm -f /tmp/bv-b.err
  if [ "$_rc" -eq 0 ] || [ "$_e" -lt 1 ]; then
    echo "    FAIL: baseline nepotvrdil diagnizu"
    FAIL=1
  fi
fi

echo ""
echo "=== 2. fix ==="
if [ "$nW" -eq 0 ]; then
  echo "    kvm_proc.c: uz opraveno (P_WAITSTATUS nepritomny)"
else
  sed 's/kp2p->p_xstat = P_WAITSTATUS(&kp->kp_proc);/kp2p->p_xstat = kp->kp_proc.p_xstat;/' "$FKP" > /tmp/bv-f.tmp || { echo "    FAIL: sed selhal"; FAIL=1; }
  if [ -f /tmp/bv-f.tmp ]; then
    if [ ! -f "$FKP$SUF" ]; then
      cp -p "$FKP" "$FKP$SUF"
      echo "    zaloha: kvm_proc.c$SUF"
    fi
    mv /tmp/bv-f.tmp "$FKP"
    echo "    kvm_proc.c: P_WAITSTATUS -> primo p_xstat (minix master forma)"
  fi
fi

echo ""
echo "=== 3. finalni testy + aserce ==="
nW2=$(grep -c 'P_WAITSTATUS' "$FKP")
nM2=$(grep -c 'kp2p->p_xstat = kp->kp_proc\.p_xstat;' "$FKP")
echo "    kvm_proc.c: P_WAITSTATUS: $nW2 (0), minix forma: $nM2 (1)"
if [ "$nW2" -ne 0 ] || [ "$nM2" -ne 1 ]; then
  echo "    FAIL: finalni stav kvm_proc.c nesedi"
  FAIL=1
fi
if [ -n "$cm1" ]; then
  ( cd "$OBJD" && eval "$cm1" ) >/dev/null 2>/tmp/bv-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bv-b.err)
  _v=$(grep -c 'warning:' /tmp/bv-b.err)
  echo "    final compile kvm_proc.c: rc=$_rc, chyby: $_e, varoveni: $_v (0/0/0)"
  grep -E 'error:|warning:' /tmp/bv-b.err | head -5 | sed 's/^/      /'
  rm -f /tmp/bv-b.err
  if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ] || [ "$_v" -ne 0 ]; then
    echo "    FAIL: final compile kvm_proc.c"
    FAIL=1
  fi
fi

echo ""
echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- kvm_proc.c: p_xstat pouziti po fixu ---"
grep -n 'p_xstat' "$FKP" | sed 's/^/  /'
if [ -f "$FKP$SUF" ]; then
  echo ""
  echo "    diff kvm_proc.c proti zaloze $SUF:"
  diff -u "$FKP$SUF" "$FKP" | sed 's/^/      /'
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
