#!/bin/sh
# CT v6: external/bsd/file — nbfile (hosti tool, FreeBSD libc) odmita v magdir
# regexech vsechny netextove escapes (GNU tridy \s\S\w\W\d\D, ASCII \t \r \n
# i \` — FreeBSD ERE umi escapovat jen specialni znaky .[]{}()*+?|^$).
# Fixy v2-v5 jiz na hostu aplikovany (commands, python, windows).
# CT v6: (a) census+aserce prepsany na awk sken znaku (FreeBSD grep odmitl vzor
# se zapornou tridou `[^][...]` — "brackets not balanced" — a bezel vakuove);
# (b) final replay hleda magdir.mgc: nbfile -C -m <dir> zapisuje <basename>.mgc
# (mkdbname strip=1; NetBSD Makefile pak dela `mv magdir.mgc magic.mgc`) —
# v5 test hledal magic.mgc a zmarene hlasil FAIL i pri rc=0.
# Zalohy MIMO magdir (lekce 30), existujici zaloha se NEprepise.
# FreeBSD sh, idempotentni, VYSLEDEK OK/FAIL + exit $FAIL.

set -u
TREE=/usr/home/cerluk/Projekty/minix3
MAGDIR=$TREE/external/bsd/file/dist/magic/magdir
NBFILE=$TREE/../obj/tooldir.FreeBSD-15.2-STABLE-amd64/bin/nbfile
BK=$MAGDIR/../.magdir.pre-ct-backup
FAIL=0

# awk sken: regex radky nesmi obsahovat zdvojeny zpetny \ + znak mimo
# sadu specialnich .[]{}()*+?|^$\ (ty by regcomp dostal jako \X -> REG_EESCAPE)
SCAN='
  $2 ~ /^regex/ || $0 ~ /[\t ]regex[\/ \t]/ {
    s = $0
    while ((i = index(s, "\\\\")) > 0) {
      ch = substr(s, i + 2, 1)
      if (ch != "" && index(".[]{}()*+?|^$\\", ch) == 0) {
        print FILENAME ":" FNR ":" $0
        break
      }
      s = substr(s, i + 2)
    }
  }
'

echo "=== 1. stav pred fixem ==="
if [ -f "$NBFILE" ]; then echo "nbfile pritomen: $NBFILE"; else echo "nbfile CHYBI"; FAIL=$((FAIL+1)); fi
if [ -d "$MAGDIR" ]; then echo "magdir pritomen: $MAGDIR"; else echo "magdir CHYBI — konec"; echo "VYSLEDEK: FAIL (1)"; exit 1; fi
echo "--- regex radky se zdvojenym \\. + nespecialnim znakem (pred fixem) ---"
flagged=$(awk "$SCAN" "$MAGDIR"/* 2>/dev/null)
n=$(printf '%s\n' "$flagged" | grep -c .)
if [ "$n" -gt 0 ]; then
  printf '%s\n' "$flagged"
  echo "celkem radku: $n"
else
  echo "(zadne — jiz opraveno / idempotence)"
fi

echo "=== 2. fix: GNU tridy + ASCII escapes -> POSIX tridy ==="
mkdir -p "$BK"
for f in "$MAGDIR"/*; do
  [ -f "$f" ] || continue
  awk '
    BEGIN { FS = "\t" }
    { isrx = 0 }
    $2 ~ /^regex/ { isrx = 1 }
    $0 ~ /[\t ]regex[\/ \t]/ { isrx = 1 }
    {
      if (isrx) {
        gsub(/\\\\s/, "[[:space:]]")
        gsub(/\\\\S/, "[^[:space:]]")
        gsub(/\\\\w/, "[[:alnum:]_]")
        gsub(/\\\\W/, "[^[:alnum:]_]")
        gsub(/\\\\d/, "[[:digit:]]")
        gsub(/\\\\D/, "[^[:digit:]]")
        gsub(/\(\\ \|\\\\t\)\{0,50\}/, "[[:space:]]{0,50}")
        gsub(/def\\ \{1,50\}/, "def[[:space:]]{1,50}")
        gsub(/\\\\r\\\\n/, "[[:cntrl:]]{2}")
        gsub(/\\\\`/, "`")
      }
      print
    }
  ' "$f" > "$f.ct-new" || { FAIL=$((FAIL+1)); continue; }
  if cmp -s "$f" "$f.ct-new"; then
    rm -f "$f.ct-new"
  else
    if [ ! -f "$BK/$(basename "$f")" ]; then cp -p "$f" "$BK/$(basename "$f")" || FAIL=$((FAIL+1)); fi
    mv "$f.ct-new" "$f" || { FAIL=$((FAIL+1)); continue; }
    echo "upraven: $f"
  fi
done

echo "=== 3. aserce ==="
flagged=$(awk "$SCAN" "$MAGDIR"/* 2>/dev/null)
n=$(printf '%s\n' "$flagged" | grep -c .)
if [ "$n" -gt 0 ]; then
  echo "aserce FAIL: zbyva $n regex radku se zdvojenym \\. + nespecialnim znakem:"
  printf '%s\n' "$flagged"
  FAIL=$((FAIL+1))
else
  echo "aserce: zadne regex radky se zdvojenym \\. + nespecialnim znakem OK"
fi
echo "--- polorozpadle magic.mgc/magdir.mgc ve strome/objdiru ---"
for p in $(find "$TREE/external/bsd/file" "$TREE/../obj/external/bsd/file" -name 'mag(ic|dir).mgc*' 2>/dev/null); do
  echo "nalezeno: $p ($(wc -c < "$p" 2>/dev/null) bajtu) — odstranuji"
  cp -p "$p" "$p.pre-ct" 2>/dev/null
  rm -f "$p" || FAIL=$((FAIL+1))
done

echo "=== 4. final: replay nbfile -C -m magdir v docasnem adresari ==="
TMPD=/tmp/ct-test.$$
if mkdir -p "$TMPD"; then
  ( cd "$TMPD" && "$NBFILE" -C -m "$MAGDIR" ) > "$TMPD/out.log" 2>&1
  rc=$?
  sed '/Warning:/d' "$TMPD/out.log" > "$TMPD/err.log"
  if [ -s "$TMPD/err.log" ]; then
    echo "--- nbfile vystup (bez warningu) ---"
    cat "$TMPD/err.log"
  fi
  MGCF=""
  if [ -s "$TMPD/magdir.mgc" ]; then MGCF="$TMPD/magdir.mgc"
  elif [ -s "$TMPD/magic.mgc" ]; then MGCF="$TMPD/magic.mgc"
  fi
  if [ "$rc" -eq 0 ] && [ -n "$MGCF" ]; then
    echo "final OK: $(basename "$MGCF") vytvoren, $(wc -c < "$MGCF") bajtu, rc=0"
    echo "POZN: nbfile -C -m <adresar> zapisuje <basename>.mgc (magdir.mgc); build Makefile pak dela mv magdir.mgc magic.mgc"
  else
    echo "final FAIL: rc=$rc, vystupni .mgc: $(ls -l "$TMPD" 2>/dev/null | tail -5 || echo 'zadny')"
    FAIL=$((FAIL+1))
  fi
  rm -rf "$TMPD"
else
  echo "final SKIP: nelze vytvorit $TMPD"
  FAIL=$((FAIL+1))
fi

echo "=== VYSLEDEK ==="
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK — spustit build pres GUI; v logu ocekavej '#    create  bin/magic.mgc' BEZ chyby; pak diag"
else
  echo "VYSLEDEK: FAIL ($FAIL) — poslat cely vystup"
fi
exit "$FAIL"
