#!/bin/sh
# fix-batch-cr v1 — POUZE DIAGNOSTIKA (zadne zmeny souboru).
#   Kontext: do-lib PROSLA (libbozohttpd + lib/lua vcetne linku hotovy),
#   build dospel do do-build. Realna chyba: link s undefined referencemi
#   _ti_flagid/_ti_numid/_ti_strid (termcap.c) a _ti_strindex/_ti_numindex/
#   _ti_flagindex (compile.c) — vse z lib/libterminfo. Zbytek v diag (texinfo,
#   bind, libdns, libcrypto, gnu, include) je pravdepodobne kolateralni
#   ztrata paralelniho make ("A failure has been detected in another branch").
#   Upstream fakta (fetch netbsd-11): term.c _ti_* Nedefinuje (jen
#   _ti_readterm/_ti_checkname/_ti_dbgetterm/_ti_dbgettermp/_ti_findterm/
#   _ti_getterm); termcap.c r.45 #include "termcap_map.c" (tabulky _ti_cap_*);
#   funkce _ti_flagid/_ti_numid/_ti_strid/_ti_*index jsou v GENEROVANEM
#   termcap_hash.c (genthash z termcap_map.c), dale hash.c (genhash z term.h)
#   a compiled_terms.c (genterms + share/terminfo/terminfo + TOOL_TIC) —
#   vse pres Makefile.hash (DPSRCS). Minerova revize se muze lisit.
#   Tento skript jen vypise stav: kontext selhavsiho linku v logu, stav
#   lib/libterminfo ve strome, objdir archivy + nm, destdir, generatory.
set -u

TREE=/usr/home/cerluk/Projekty/minix3
LOG=$TREE/nbsd-upgrade.log.build
DEST=/usr/home/cerluk/Projekty/destdir
FAIL=0

CLANG=$(grep -m1 -E 'clang .* -c ' "$LOG" | tr ' ' '\n' | grep -m1 'clang$')
NM=${CLANG%clang}nm
echo "NM=$NM"

echo "=== 1. kontext selhavsiho linku (45 radku pred 1. undefined ref) ==="
L=$(grep -n -m1 'undefined reference' "$LOG" | cut -d: -f1)
if [ -n "${L:-}" ]; then
  start=$((L-45)); [ "$start" -lt 1 ] && start=1
  end=$((L+25))
  sed -n "${start},${end}p" "$LOG"
else
  echo "POZN: 'undefined reference' v logu nenalezeno"
fi

echo "=== 2. stav lib/libterminfo ve strome ==="
T=$TREE/lib/libterminfo
ls -la "$T" 2>/dev/null || { echo "FAIL: $T neexistuje"; FAIL=$((FAIL+1)); }
for f in term.c ti.c setupterm.c curterm.c tparm.c tputs.c termcap.c compile.c termcap_map.c hash.c termcap_hash.c compiled_terms.c term.h term_private.h termcap.h; do
  if [ -f "$T/$f" ]; then
    v=$(grep -m1 'NetBSD:' "$T/$f" 2>/dev/null) || v=''
    echo "$f: ${v:-(bez verze / generovany)}"
  else
    echo "$f: CHYBI"
  fi
done
echo "--- Makefile: SRCS/DPSRCS/Makefile.hash/SMALLPROG ---"
grep -n 'SRCS\|DPSRCS\|Makefile.hash\|SMALLPROG\|TERMINFO_\|termcap_map\|include' "$T/Makefile" | head -25
echo "--- __minix mody v lib/libterminfo ---"
grep -rn '__minix' "$T" 2>/dev/null || echo "(zadne)"
echo "--- shlib_version ---"
cat "$T/shlib_version" 2>/dev/null || echo "(chybi)"

echo "=== 3. objdir libterminfo (archivy + nm _ti_*) ==="
OBJS=$(find "$TREE/../obj" -maxdepth 5 -type d -name 'terminfo' 2>/dev/null)
if [ -z "${OBJS:-}" ]; then echo "POZN: objdir terminfo nenalezen (find)"; fi
for O in $OBJS; do
  echo "objdir: $O"
  ls "$O" 2>/dev/null | head -40
  for A in "$O/libterminfo.a" "$O/libterminfo_pic.a"; do
    if [ -f "$A" ]; then
      echo "--- nm $(basename "$A") (relevantni _ti_* + T pocet) ---"
      "$NM" "$A" 2>/dev/null | grep -c ' T ' || true
      "$NM" "$A" 2>/dev/null | grep '_ti_flagid\|_ti_numid\|_ti_strid\|_ti_strindex\|_ti_numindex\|_ti_flagindex' | head -12 || echo "(zadne _ti_* symboly!)"
    fi
  done
done

echo "=== 4. destdir stav ==="
ls "$DEST/usr/lib" 2>/dev/null | grep -i 'terminfo\|termcap\|termlib' || echo "(zadne terminfo/termcap knihovny)"
if [ -f "$DEST/usr/include/term.h" ]; then
  echo "destdir term.h: $(grep -m1 'NetBSD:' "$DEST/usr/include/term.h" || echo '(bez verze)')"
else
  echo "destdir/usr/include/term.h CHYBI"
fi

echo "=== 5. generatory a share/terminfo ==="
ls "$TREE/share/terminfo" 2>/dev/null | head -5 || echo "share/terminfo CHYBI"
echo "--- generovani v logu (hash/termcap_hash/compiled_terms/tic) ---"
grep -n 'Generating\|genhash\|genthash\|genterms\|termcap_hash\|compiled_terms\|/tic' "$LOG" | head -25

echo "=== 6. co se v tomto buildu kompilovalo z libterminfo ==="
grep -n 'libterminfo' "$LOG" | head -30

if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK (diagnostika — poslat cely vystup)"
else
  echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit $FAIL
