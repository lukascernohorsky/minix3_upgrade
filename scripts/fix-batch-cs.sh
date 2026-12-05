#!/bin/sh
# fix-batch-cs v1 — lib/libterminfo: odstranit prázdný hash.c ze zdrojového
#   stromu a zastaralý hash.* z objdir; make pak hash.c VYGENEROVÁ (genhash).
#   Root cause (diag CR + upstream analýza): -static link texinfo info proti
#   destdir libterminfo.a hlásí undefined _ti_flagid/_ti_numid/_ti_strid/
#   _ti_strindex/_ti_numindex/_ti_flagindex. VŠECH ŠEST funkcí generuje
#   genhash do hash.c (šablona genent: _ti_${name}id + _ti_${name}index pro
#   flag/num/str; hash.c je v SRCS). Ve zdrojovém stromě leží hash.c 0 bajtů
#   (30. říj, remnant po dřívější dávce — term.c/genterms mají tutéž časovou
#   značku) → přes .PATH jej make vzal jako zdroj, zkompiloval prázdný
#   hash.o a zarchivoval. Link .so to toleruje (undefined v .so jsou
#   povoleny) → do-lib prošla; odhalil to až -static link (texinfo info).
#   Upstream netbsd-11 hash.c ve zdrojovém stromě NENÍ (je v CLEANFILES,
#   generuje se do objdir) — odstranění je bezpečné (lekce 14).
#   Další krok: build GUI; v logu MUSÍ být nově "Generating terminfo hash"
#   (+ poprvé "Generating termcap hash" / "compiled terminfo descriptions" —
#   DPSRCS termcap_hash.c/compiled_terms.c ve stromě nejsou, make je
#   vygeneruje z genthash/genterms; genterms je již MINIX-upravený, 1815 B);
#   pak nm destdir libterminfo.a musí obsahovat _ti_flagid.
set -u

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
T=$TREE/lib/libterminfo
O=$TREE/../obj/lib/libterminfo
FAIL=0

echo "=== 1. stav pred fixem ==="
if [ -f "$T/hash.c" ]; then
  echo "hash.c ve strome: velikost=$(wc -c < "$T/hash.c") bajtu (0 = potvrzeny stin)"
else
  echo "hash.c ve strome neexistuje (fix jiz proveden — idempotence)"
fi
echo "--- ar t destdir libterminfo.a (objekty) ---"
if command -v ar >/dev/null 2>&1; then
  ar t "$DEST/usr/lib/libterminfo.a" 2>/dev/null || echo "POZN: ar selhal"
else
  echo "POZN: ar neni k dispozici (preskoceno)"
fi
echo "--- nm libterminfo.a: _ti_* definice (ocekavano zadne) ---"
CLANG=$(grep -m1 -E 'clang .* -c ' "$TREE/nbsd-upgrade.log.build" 2>/dev/null | tr ' ' '\n' | grep -m1 'clang$')
NM=${CLANG%clang}nm
if [ -n "${NM:-}" ] && [ -x "$NM" ]; then
  hits=$("$NM" "$DEST/usr/lib/libterminfo.a" 2>/dev/null | grep '_ti_flagid\|_ti_numid\|_ti_strid\|_ti_strindex\|_ti_numindex\|_ti_flagindex' | head -8)
  if [ -n "${hits:-}" ]; then echo "$hits"; else echo "(zadne _ti_* — potvrzen root cause)"; fi
else
  echo "POZN: NM nelze urcit z logu (preskoceno)"
fi

echo "=== 2. fix: odstranit stin + zastarale objekty ==="
if [ -f "$T/hash.c" ]; then
  cp "$T/hash.c" "$T/hash.c.pre-cs" 2>/dev/null || { echo "FAIL: zaloba hash.c"; FAIL=$((FAIL+1)); }
  rm -f "$T/hash.c" || { echo "FAIL: rm hash.c"; FAIL=$((FAIL+1)); }
  echo "hash.c odstranen ze zdrojoveho stromu (zaloha hash.c.pre-cs)"
else
  echo "    hash.c ve strome neni (idempotence)"
fi
if [ -d "$O" ]; then
  ls "$O"/hash.* 2>/dev/null || echo "(objdir bez hash.*)"
  rm -f "$O"/hash.c "$O"/hash.o "$O"/hash.po "$O"/hash.pico "$O"/hash.go "$O"/hash.ln 2>/dev/null
  [ -e "$O/hash.o" ] || [ -e "$O/hash.pico" ] || echo "objdir hash.* odstraneny"
else
  echo "POZN: objdir $O nenalezen (preskoceno — make jej vytvori)"
fi

echo "=== 3. aserce ==="
[ -f "$T/hash.c" ] && { echo "FAIL: hash.c jeste ve strome"; FAIL=$((FAIL+1)); }
echo "aserce: hash.c mimo strom OK"
echo "--- dalsi 0-bajtove .c v lib/ (census, jinych stinu) ---"
find "$TREE/lib" -name '*.c' -size 0 2>/dev/null || true
echo "(konec census — prazdno = OK)"
echo "--- kontrola generátorů ve stromě ---"
for g in genhash genthash genterms; do
  if [ -x "$T/$g" ]; then
    echo "$g: pritomen, $(wc -c < "$T/$g") bajtu"
  else
    echo "FAIL: $g chybi"; FAIL=$((FAIL+1))
  fi
done

if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK — spustit build pres GUI; v logu ocekavej 'Generating terminfo hash' (+ poprvé termcap/compiled terminfo), pak diag + nm destdir libterminfo.a (musi mit _ti_flagid)"
else
  echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit $FAIL
