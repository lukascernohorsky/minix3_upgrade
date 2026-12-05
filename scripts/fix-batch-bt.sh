#!/bin/sh
# davka BT: build po BS — regcomp.o uz BUDI (objcopy -x regcomp.o v logu),
# BS fix funguje. "1 error" v libminc v tailu je collateral paralelniho make
# po selhani libsa (jedina error: hlaska v celem logu je subr_prf.c).
# Nova jedina chyba:
#   sys/lib/libsa/subr_prf.c:138:1: error: unused function 'null_sputchar'
#   [-Werror,-Wunused-function]
# Pricina: netbsd-11 subr_prf.c (v1.31, mlelstv 2024) pridal null_sputchar()
# pro vsnprintf(buf==NULL) netknute vetve. Minix vetev vsnprintf
# (#if defined(__minix)) pouziva vzdy sputchar (NULL sbuf si ohlida sam pres
# scount), takze null_sputchar se pod __minix nikdy nezavola → unused →
# -Werror. Minix master funkci vubec nedefinuje (base v1.27 ji jeste nema).
# Fix BT-1: definici null_sputchar obalit #if !defined(__minix)/#endif —
# pouziti v #else vetvi zustava netknute, chovani pod minixem beze zmeny.
# Baseline/final: presny compile prikaz z build logu (grep 'clang.* -c
# .*subr_prf.c'), spusteny v objdir libsa. POZN: log se pri dalsim buildu
# prepise; kdyz neni nalezen, baseline/final se preskoci s poznamkou.
# Zalohy .pre-bt, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
FSP=sys/lib/libsa/subr_prf.c
SUF=.pre-bt
FAIL=0

LOG=""
for cand in \
  "$TREE/../nbsd-upgrade.log.build" \
  "$TREE/nbsd-upgrade.log.build" \
  "$HOME/nbsd-upgrade.log.build" \
  "$HOME/Projekty/nbsd-upgrade.log.build"
do
  if [ -f "$cand" ]; then
    LOG="$cand"
    break
  fi
done

cd "$TREE" || { echo "CHYBA: neni $TREE"; exit 1; }

# objdir libsa (re-run compile prikazu; vypada, ze pravidlo .c.o nema -o,
# takze .o se zapise do cwd prikazu — proto spoustet v objdir)
OBJD="$TREE/../obj/sys/lib/libsa"
[ -d "$OBJD" ] || OBJD=/tmp

cmline=""
if [ -n "$LOG" ]; then
  cmline=$(grep -m1 -E 'clang.* -c .*subr_prf\.c' "$LOG")
  if [ -n "$cmline" ]; then
    echo "    log: $LOG"
  else
    echo "    POZN: log $LOG neobsahuje compile prikaz pro subr_prf.c"
  fi
else
  echo "    POZN: nbsd-upgrade.log.build nenalezen — baseline/final pres log preskoceny"
fi

guardval() {
  awk '{ L[NR]=$0 }
END {
  n=0
  for (i=1;i<=NR;i++) if (L[i] ~ /^null_sputchar\(int c\)$/ && L[i-1]=="static void") n=i
  if (n>1 && L[n-2]=="#if !defined(__minix)") print 1; else print 0
}' "$1"
}

echo "=== 1. pre-test: vzory + baseline (prikaz z logu) ==="
nD=$(grep -c 'null_sputchar' "$FSP")
guarded=$(guardval "$FSP")
echo "    subr_prf.c: null_sputchar vyskyty: $nD (2: definice + pouziti v #else), guard: $guarded (0/1)"
if [ "$nD" -lt 2 ]; then
  echo "    FAIL: null_sputchar definice+pouziti nenalezeny — struktura jina nez cekano"
  FAIL=1
fi
if [ "$guarded" = 0 ] && [ -n "$cmline" ]; then
  echo "--- baseline compile subr_prf.c (BEZ fixu; fail ocekavan) ---"
  echo "    $cmline" | cut -c1-200
  ( cd "$OBJD" && eval "$cmline" ) >/dev/null 2>/tmp/bt-b.err
  _rc=$?
  _e=$(grep -c "unused function 'null_sputchar'" /tmp/bt-b.err)
  echo "    rc=$_rc (1 ocekavano), unused null_sputchar: $_e (>=1)"
  grep -E 'error:' /tmp/bt-b.err | head -5 | sed 's/^/      /'
  rm -f /tmp/bt-b.err
  if [ "$_rc" -eq 0 ] || [ "$_e" -lt 1 ]; then
    echo "    FAIL: baseline nepotvrdil diagnizu (rc=$_rc, unused=$_e)"
    FAIL=1
  fi
fi

echo ""
echo "=== 2. fix ==="
if [ "$guarded" = 1 ]; then
  echo "    subr_prf.c: null_sputchar guard uz existuje"
else
  if awk '{ L[NR]=$0 }
END {
  n=0
  for (i=1;i<=NR;i++) if (L[i] ~ /^null_sputchar\(int c\)$/ && L[i-1]=="static void") n=i
  if (n==0) exit 1
  j=0
  for (i=n+1;i<=NR;i++) if (L[i]=="}") { j=i; break }
  if (j==0) exit 1
  for (i=1;i<=NR;i++) {
    if (i==n-1) print "#if !defined(__minix)"
    print L[i]
    if (i==j) print "#endif"
  }
}' "$FSP" > /tmp/bt-fsp.tmp; then
    if [ ! -f "$FSP$SUF" ]; then
      cp -p "$FSP" "$FSP$SUF"
      echo "    zaloha: subr_prf.c$SUF"
    fi
    mv /tmp/bt-fsp.tmp "$FSP"
    echo "    subr_prf.c: null_sputchar obalen #if !defined(__minix)/#endif"
  else
    echo "    FAIL: awk selhal — struktura souboru jina nez cekano"
    rm -f /tmp/bt-fsp.tmp
    FAIL=1
  fi
fi

echo ""
echo "=== 3. finalni testy + aserce ==="
guarded2=$(guardval "$FSP")
echo "    subr_prf.c: guard pritomen: $guarded2 (1)"
if [ "$guarded2" -ne 1 ]; then
  echo "    FAIL: guard nenalezen po fixu"
  FAIL=1
fi
nD2=$(grep -c 'null_sputchar' "$FSP")
echo "    null_sputchar vyskyty po fixu: $nD2 (2 — definice i pouziti zachovany)"
if [ "$nD2" -ne 2 ]; then
  echo "    FAIL: pocet vyskytu null_sputchar se zmenil"
  FAIL=1
fi
if [ -n "$cmline" ]; then
  ( cd "$OBJD" && eval "$cmline" ) >/dev/null 2>/tmp/bt-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bt-b.err)
  _v=$(grep -c 'warning:' /tmp/bt-b.err)
  echo "    final compile: rc=$_rc, chyby: $_e, varoveni: $_v (0/0/0)"
  grep -E 'error:|warning:' /tmp/bt-b.err | head -5 | sed 's/^/      /'
  rm -f /tmp/bt-b.err
  if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ] || [ "$_v" -ne 0 ]; then
    echo "    FAIL: final compile"
    FAIL=1
  fi
fi

echo ""
echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- subr_prf.c: oblast null_sputchar po fixu ---"
grep -n -B3 -A7 '^null_sputchar(int c)$' "$FSP" | sed 's/^/  /'
if [ -f "$FSP$SUF" ]; then
  echo ""
  echo "    diff subr_prf.c proti zaloze $SUF:"
  diff -u "$FSP$SUF" "$FSP" | sed 's/^/      /'
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
