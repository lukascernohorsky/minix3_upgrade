#!/bin/sh
# fix-batch-co v1 — libexec/httpd/lua/glue.c: nahrazeni netbsd-11 verzi.
#   Build log (glue.o, lib/lua/bozohttpd):
#     173:30 error: too many arguments to function call, expected 1, have 2
#     251:38 error: array has incomplete element type 'const struct luaL_reg'
#     274:2  error: implicit declaration of function 'luaL_openlib' [-Werror]
#   Overeno fetchem: hostí glue.c = MINIX-era (Stichting, 277 r., Lua 5.1 API:
#   r.173 = `bozo_process_request(httpd, req);`, r.249 = `const struct luaL_reg
#   libluabozohttpd[]`, r.274 = luaL_openlib) proti hostí bozohttpd.h + libbozohttpd
#   = netbsd-11 (1-param bozo_process_request; libbozohttpd po dávce CN sestaven
#   čistě) a destdir Lua 5.4 (luaL_openlib tam neexistuje; luaL_newlib ano).
#   netbsd-11 glue.c (271 r.) má luaL_Reg + luaL_newlib/luaL_register podle
#   LUA_VERSION_NUM + nové bozo API (bozo_init_prefs(httpd, prefs),
#   bozo_set_pref(httpd, prefs, n, v), bozo_process_request(req)).
# Fix: přepsat glue.c z worktree netbsd-11. Záloha .pre-co. Bez destdir kopie
# (není instalovaná hlavička). Idempotentní marker: luaL_newlib v $SRC.
# Pozn.: Stichting glue.c neobsahuje žádné __minix úpravy (čistě starý NetBSD
# soubor), takže wholesale náhrada nic MINIX-specifického neztrácí.
set -u

TREE=/usr/home/cerluk/Projekty/minix3
WT=/usr/home/cerluk/Projekty/nbsd-11
LOG=$TREE/nbsd-upgrade.log.build
SRC=$TREE/libexec/httpd/lua/glue.c
NEW=$WT/libexec/httpd/lua/glue.c
BAK=$SRC.pre-co
FAIL=0

echo "=== 1. pre-test: diag + baseline (compile glue.o z logu) ==="
CMD=$(grep -m1 -E 'clang .* -c .*httpd/lua/glue\.c' "$LOG")
if [ -z "${CMD:-}" ]; then
  echo "ERR: compile glue.c nenalezen v logu $LOG"
  FAIL=$((FAIL+1)); echo "VYSLEDEK: FAIL ($FAIL)"; exit $FAIL
fi
CLANG=$(echo "$CMD" | tr ' ' '\n' | grep -m1 'clang$')
NM=${CLANG%clang}nm
echo "CLANG=$CLANG"
echo "NM=$NM"

FIXED=0
grep -q 'luaL_newlib' "$SRC" && FIXED=1

if [ "$FIXED" -eq 0 ]; then
  BASECMD=$(echo "$CMD" | sed 's# -o [^ ]\{1,\}# -o /tmp/co-baseline.o#')
  $BASECMD >/tmp/co-base.out 2>/tmp/co-base.err
  brc=$?
  berr=$(grep -c 'error:' /tmp/co-base.err)
  bopen=$(grep -c 'luaL_openlib' /tmp/co-base.err)
  echo "baseline rc=$brc (ocekavano !=0), errors=$berr (>=1), zminky luaL_openlib=$bopen (>=1)"
  if [ "$brc" -eq 0 ]; then
    echo "POZOR: baseline prosel bez chyby (treba uz fix mimo marker)"
  elif [ "$berr" -lt 1 ] || [ "$bopen" -lt 1 ]; then
    echo "FAIL: baseline neodpovida (ocekavane chyby glue.c: too many args / luaL_reg / luaL_openlib)"
    head -20 /tmp/co-base.err
    FAIL=$((FAIL+1))
  fi
else
  echo "--- baseline preskocen (glue.c jiz netbsd-11) ---"
fi

echo "=== 2. fix: nahrazeni glue.c netbsd-11 verzi ==="
if [ "$FIXED" -eq 0 ]; then
  if [ ! -f "$NEW" ]; then
    echo "FAIL: nenalezen $NEW (worktree netbsd-11)"
    FAIL=$((FAIL+1))
  else
    nnew=$(grep -c 'luaL_newlib' "$NEW")
    nold=$(grep -c 'luaL_openlib' "$NEW")
    echo "worktree sanity: luaL_newlib=$nnew (>=1), luaL_openlib=$nold (musi byt 0)"
    if [ "$nnew" -ge 1 ] && [ "$nold" -eq 0 ]; then
      cp -p "$SRC" "$BAK"
      cp "$NEW" "$SRC"
      echo "nahrazeno: $(wc -l < "$SRC") radku (predtim $(wc -l < "$BAK"))"
      echo "RCSID novy: $(grep -m1 '__RCSID\|\$NetBSD' "$SRC")"
    else
      echo "FAIL: worktree glue.c neodpovida netbsd-11 (necekany obsah)"
      head -5 "$NEW"
      FAIL=$((FAIL+1))
    fi
  fi
else
  echo "    fix jiz pritomen (idempotence)"
fi

echo "=== 3. final test + aserce ==="
if [ "$FAIL" -eq 0 ]; then
  FINALCMD=$(echo "$CMD" | sed 's# -o [^ ]\{1,\}# -o /tmp/co-final.o#')
  $FINALCMD >/tmp/co-final.out 2>/tmp/co-final.err
  frc=$?
  ferr=$(grep -c 'error:' /tmp/co-final.err)
  fwar=$(grep -c 'warning:' /tmp/co-final.err)
  echo "final glue.c: rc=$frc, chyby=$ferr, varoveni=$fwar"
  if [ "$frc" -ne 0 ] || [ "$ferr" -ne 0 ]; then
    echo "FAIL: final glue.c"
    head -30 /tmp/co-final.err
    FAIL=$((FAIL+1))
  else
    nreg=$(grep -c 'struct luaL_reg' "$SRC")
    nopen=$(grep -c 'luaL_openlib' "$SRC")
    nnew=$(grep -c 'luaL_newlib' "$SRC")
    echo "kontrola: luaL_reg=$nreg (0), luaL_openlib=$nopen (0), luaL_newlib=$nnew (>=1)"
    [ "$nreg" -eq 0 ] && [ "$nopen" -eq 0 ] && [ "$nnew" -ge 1 ] || FAIL=$((FAIL+1))
    echo "--- nm aserce (/tmp/co-final.o) ---"
    syms=$("$NM" -g /tmp/co-final.o 2>/dev/null)
    echo "$syms" | grep -q 'T luaopen_bozohttpd' || { echo "FAIL: nm chybi T luaopen_bozohttpd"; FAIL=$((FAIL+1)); }
    [ "$FAIL" -eq 0 ] && echo "nm aserce: luaopen_bozohttpd pritomny (T)"
  fi
fi

echo "=== 4. sanity + census (poslat cely vystup) ==="
echo "--- hlavicka noveho souboru ---"
head -10 "$SRC"
echo "--- uzivatele glue.c / luaopen_bozohttpd ---"
grep -rn 'glue\.c\|luaopen_bozohttpd' "$TREE/lib/lua" "$TREE/libexec/httpd" 2>/dev/null | grep -v 'Binary\|\.o:' | head -10

if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit $FAIL
