#!/bin/sh
# fix-batch-cp v2 — wholesale sync libexec/httpd z worktree netbsd-11.
#   Stav hosta (overeno fetchem): libexec/httpd = Stichting MINIX-era
#   (bozohttpd.h v1.36 2015: `bozo_init_prefs(bozoprefs_t *)` 1-param na r. 339,
#   `bozo_set_pref(bozoprefs_t *, const char *, const char *)` 3-param; glue.c
#   vymeneno v davce CO). netbsd-11 = bozohttpd.h v1.73.6.1 (2/4-param API,
#   blocklist, timeouts, qheaders, stdbool). Hostí lib/lua/bozohttpd (Makefile
#   netbsd-11 v1.1) proto nemuze jit: glue.c netbsd-11 proti stare hlavicce.
#   Code search: Stichting libexec/httpd neobsahuje ZADNE __minix mody —
#   wholesale sync neztraci nic (lekce 14).
#   MINIX nema libblocklist (lekce CH). Upstream knob NO_BLOCKLIST_SUPPORT
#   obaluje VSECHNY blocklist/pfilter bloky (overeno v netbsd-11 bozohttpd.c:
#   definice pfilter_notify i volani v bozo_http_error) → v Makefile PROG
#   odstranit -lblocklist/${LIBBLOCKLIST} a pridat -DNO_BLOCKLIST_SUPPORT do
#   CPPFLAGS; take do libbozohttpd/Makefile (jinak libbozohttpd.so definuje
#   pfilter_notify → undefined blocklist_open/blocklist_r pri linku .so).
#   Pozor: glue.o (lib/lua) se kompiluje BEZ tohoto define → bozohttpd.h include
#   <blocklist.h> — v destdir existuje (dokazano chybovym vystupem CO), glue.c
#   zadne pfilterNotify nevolá → link modulu je bez blocklist.
#   v2 opravy oproti v1 (znovu zverejneno): (1) marker syncu je VERZE 'bozohttpd.h,v 1.73', ne
#   BOZOHTTPD_H_ (guard je ve Stichting v1.36 take → v1 by sync spatne preskocil);
#   (2) sekce 2b: CELO-RADEKove nahrazy LDADD/DPADD misto krehkeho gsub
#   s [$]LIBBLOCKLIST, insert po exact-match `COPTS+=<ws>-DDO_HTPASSWD`
#   (v1 mel 'COPTS+' = COPT + S+ → nikdy nesezhodlo), zvlast marker pro oba
#   Makefile (self-heal castecneho stavu).
#   v3 oprava: compile cmd bozohttpd.c se v logu nemusi najit (libbozohttpd
#   se kompiluje pres .PATH s relativni cestou zdroje) → pri nenalezeni se
#   CMDB odvozi z CMDG (absolutni cesta, nahrazeni httpd/lua/glue.c →
#   httpd/bozohttpd.c, +DDO_HTPASSWD); pre-test pak neblokuje.
#   v4 opravy (podle prvniho provozu v3 na hostu: sync OK, nobl compile rc=0,
#   glue bez define FAIL na blocklist.h, nm aserce FAIL):
#   (a) blocklist.h v destdir NENI (predpoklad z CO chyb byl mylny — CO
#   kompilovala glue proti STARE hlavicce, ktera blocklist.h neincludeuje) →
#   nova sekce 2d: lib/lua/bozohttpd/Makefile dostane take
#   CPPFLAGS+= -DNO_BLOCKLIST_SUPPORT (reálny build kompiluje glue.c bez
#   define; jediný zbývající konzument bozohttpd.h);
#   (b) final testy: glue.o I bozohttpd.o se kompiluji S define (odpovida
#   realnemu buildu po 2b/2d); -o token se ze sourcove CMD ODSTRANI a VLASTNI
#   -o se appenduje (v logu nemusi byt -o → v3 nm aserce hledala objekt,
#   ktery vznikl v CWD);
#   (c) nm aserce maji DIAG vystup (ls objektu, head nm) pro diagnostiku.
# Poradi: sync strom → Makefile upravy (2b, 2d) → destdir kopie bozohttpd.h →
# final test (lekce 15). Zaloba: tar libexec-httpd.pre-cp.tar + Makefile.pre-cp. Idempotence: verze 1.73
# v bozohttpd.h (sync) a NO_BLOCKLIST_SUPPORT v obou Makefile (uprava).
set -u

TREE=/usr/home/cerluk/Projekty/minix3
WT=/usr/home/cerluk/Projekty/nbsd-11
LOG=$TREE/nbsd-upgrade.log.build
DEST=/usr/home/cerluk/Projekty/destdir
D=$TREE/libexec/httpd
W=$WT/libexec/httpd
FAIL=0

echo "=== 1. pre-test: stav + baseline (compile glue.o z logu) ==="
[ -d "$W" ] || { echo "FAIL: nenalezen worktree $W"; exit 1; }
CMDG=$(grep -m1 -E 'clang .* -c .*httpd/lua/glue\.c' "$LOG")
if [ -z "${CMDG:-}" ]; then
  echo "ERR: compile cmd glue.c nenalezen v logu ($LOG)"
  FAIL=$((FAIL+1)); echo "VYSLEDEK: FAIL ($FAIL)"; exit $FAIL
fi
CMDB=$(grep -m1 -E 'clang .* -c .*httpd/bozohttpd\.c' "$LOG")
if [ -z "${CMDB:-}" ]; then
  CMDB=$(echo "$CMDG" | sed 's#httpd/lua/glue\.c#httpd/bozohttpd.c#')' -DDO_HTPASSWD'
  echo "POZN: compile cmd bozohttpd.c v logu nenalezen — CMDB odvozen z CMDG (+DDO_HTPASSWD)"
fi
CLANG=$(echo "$CMDG" | tr ' ' '\n' | grep -m1 'clang$')
NM=${CLANG%clang}nm
echo "CLANG=$CLANG"

SYNCED=0
grep -q 'bozohttpd\.h,v 1\.73' "$D/bozohttpd.h" && SYNCED=1

if [ "$SYNCED" -eq 0 ]; then
  BASECMD=$(echo "$CMDG" | sed 's# -o [^ ]\{1,\}# -o /tmp/cp-baseline.o#')
  $BASECMD >/tmp/cp-base.out 2>/tmp/cp-base.err
  brc=$?
  berr=$(grep -c 'error:' /tmp/cp-base.err)
  btma=$(grep -c 'too many arguments' /tmp/cp-base.err)
  echo "baseline glue.o rc=$brc (ocekavano !=0), errors=$berr (>=1), too-many-args=$btma (>=1)"
  if [ "$brc" -eq 0 ]; then
    echo "POZOR: baseline prosel (treba uz sync mimo marker)"
  elif [ "$berr" -lt 1 ] || [ "$btma" -lt 1 ]; then
    echo "FAIL: baseline neodpovida (ocekavane 'too many arguments' proti stare hlavicce)"
    head -20 /tmp/cp-base.err
    FAIL=$((FAIL+1))
  fi
else
  echo "--- baseline preskocen (libexec/httpd jiz netbsd-11) ---"
fi

echo "=== 2. fix: sync libexec/httpd z worktree netbsd-11 ==="
if [ "$SYNCED" -eq 0 ]; then
  tar -cf "$TREE/libexec-httpd.pre-cp.tar" -C "$TREE" libexec/httpd || { echo "FAIL: zaloha tar"; FAIL=$((FAIL+1)); }
  for f in auth-bozo.c bozohttpd.8 bozohttpd.c bozohttpd.h cgi-bozo.c content-bozo.c daemon-bozo.c dir-index-bozo.c lua-bozo.c main.c Makefile Makefile.boot netbsd_queue.h ssl-bozo.c tilde-luzah-bozo.c; do
    cp "$W/$f" "$D/$f" || { echo "FAIL: cp $f"; FAIL=$((FAIL+1)); }
  done
  cp "$W"/libbozohttpd/* "$D/libbozohttpd/" || { echo "FAIL: cp libbozohttpd/*"; FAIL=$((FAIL+1)); }
  cp "$W"/lua/* "$D/lua/" || { echo "FAIL: cp lua/*"; FAIL=$((FAIL+1)); }
  echo "verze hlavicky: $(grep -m1 'NetBSD: bozohttpd.h' "$D/bozohttpd.h")"
  grep -q 'bozohttpd\.h,v 1\.73' "$D/bozohttpd.h" || { echo "FAIL: bozohttpd.h neni v1.73"; FAIL=$((FAIL+1)); }
  grep -q 'bozo_init_prefs(bozohttpd_t \*, bozoprefs_t' "$D/bozohttpd.h" || { echo "FAIL: nova API signature chybi"; FAIL=$((FAIL+1)); }
else
  echo "    sync jiz proveden (idempotence)"
fi

echo "=== 2b. MINIX uprava Makefile: NO_BLOCKLIST_SUPPORT (bez -lblocklist) ==="
MK1=0
grep -q 'CPPFLAGS+=[[:space:]]*-DNO_BLOCKLIST_SUPPORT' "$D/Makefile" && MK1=1
MK2=0
grep -q 'CPPFLAGS+=[[:space:]]*-DNO_BLOCKLIST_SUPPORT' "$D/libbozohttpd/Makefile" && MK2=1
if [ "$MK1" -eq 0 ]; then
  awk '
    /^COPTS\+=[[:space:]]*-DDO_HTPASSWD[[:space:]]*$/ && !i1 {
      print; print "CPPFLAGS+=\t-DNO_BLOCKLIST_SUPPORT"; i1=1; next
    }
    /^LDADD=/ && /-lblocklist/ { print "LDADD=\t-lcrypt -llua -lm"; next }
    /^DPADD=/ && /LIBBLOCKLIST/ { print "DPADD=\t${LIBCRYPT} ${LIBLUA} ${LIBM}"; next }
    { print }
  ' "$D/Makefile" > "$D/Makefile.tmp-cp" && mv "$D/Makefile.tmp-cp" "$D/Makefile" || { echo "FAIL: edit $D/Makefile"; FAIL=$((FAIL+1)); }
else
  echo "    prog Makefile jiz upraven (idempotence)"
fi
if [ "$MK2" -eq 0 ]; then
  awk '
    /^CPPFLAGS\+?=[[:space:]]*-DDO_HTPASSWD[[:space:]]*$/ && !i1 {
      print; print "CPPFLAGS+=\t-DNO_BLOCKLIST_SUPPORT"; i1=1; next
    }
    { print }
  ' "$D/libbozohttpd/Makefile" > "$D/libbozohttpd/Makefile.tmp-cp" && mv "$D/libbozohttpd/Makefile.tmp-cp" "$D/libbozohttpd/Makefile" || { echo "FAIL: edit libbozohttpd/Makefile"; FAIL=$((FAIL+1)); }
else
  echo "    libbozohttpd/Makefile jiz upraven (idempotence)"
fi
nb1=$(grep -c 'lblocklist' "$D/Makefile")
nb2=$(grep -c 'LIBBLOCKLIST' "$D/Makefile")
mk1=$(grep -c 'CPPFLAGS+=[[:space:]]*-DNO_BLOCKLIST_SUPPORT' "$D/Makefile")
mk2=$(grep -c 'CPPFLAGS+=[[:space:]]*-DNO_BLOCKLIST_SUPPORT' "$D/libbozohttpd/Makefile")
echo "kontrola: lblocklist=$nb1 (0), LIBBLOCKLIST=$nb2 (0), NO_BLOCKLIST_SUPPORT: prog=$mk1 (>=1), lib=$mk2 (>=1)"
[ "$nb1" -eq 0 ] && [ "$nb2" -eq 0 ] || FAIL=$((FAIL+1))
[ "$mk1" -ge 1 ] && [ "$mk2" -ge 1 ] || FAIL=$((FAIL+1))

echo "=== 2d. lib/lua/bozohttpd/Makefile: -DNO_BLOCKLIST_SUPPORT (blocklist.h v destdir neni) ==="
MK3=0
grep -q 'NO_BLOCKLIST_SUPPORT' "$TREE/lib/lua/bozohttpd/Makefile" && MK3=1
if [ "$MK3" -eq 0 ]; then
  cp "$TREE/lib/lua/bozohttpd/Makefile" "$TREE/lib/lua/bozohttpd/Makefile.pre-cp" || { echo "FAIL: zaloba lua Makefile"; FAIL=$((FAIL+1)); }
  awk '
    /^CPPFLAGS[+]?=/ && /EXTDIST/ && !i1 {
      print; print "CPPFLAGS+=\t-DNO_BLOCKLIST_SUPPORT"; i1=1; next
    }
    { print }
  ' "$TREE/lib/lua/bozohttpd/Makefile" > "$TREE/lib/lua/bozohttpd/Makefile.tmp-cp" && mv "$TREE/lib/lua/bozohttpd/Makefile.tmp-cp" "$TREE/lib/lua/bozohttpd/Makefile" || { echo "FAIL: edit lua Makefile"; FAIL=$((FAIL+1)); }
else
  echo "    lib/lua/bozohttpd/Makefile jiz upraven (idempotence)"
fi
grep -q 'NO_BLOCKLIST_SUPPORT' "$TREE/lib/lua/bozohttpd/Makefile" || { echo "FAIL: lua Makefile bez NO_BLOCKLIST_SUPPORT"; FAIL=$((FAIL+1)); }
grep -n 'CPPFLAGS\|NO_BLOCKLIST' "$TREE/lib/lua/bozohttpd/Makefile"

echo "=== 2c. destdir kopie bozohttpd.h (pred final testem) ==="
if [ -f "$DEST/usr/include/bozohttpd.h" ]; then
  cp "$D/bozohttpd.h" "$DEST/usr/include/bozohttpd.h"
  cmp -s "$D/bozohttpd.h" "$DEST/usr/include/bozohttpd.h" && echo "destdir bozohttpd.h aktualizovana + cmp shodne" || { echo "FAIL: cmp destdir bozohttpd.h"; FAIL=$((FAIL+1)); }
else
  echo "POZOR: destdir/usr/include/bozohttpd.h neexistuje (kopie preskocena)"
fi

echo "=== 3. final test + aserce (oba S -DNO_BLOCKLIST_SUPPORT, odpovida realnemu buildu po 2b/2d) ==="
FINALG=$(echo "$CMDG" | sed 's# -o [^ ]\{1,\}##')' -o /tmp/cp-glue.o -DNO_BLOCKLIST_SUPPORT'
FINALB=$(echo "$CMDB" | sed 's# -o [^ ]\{1,\}##')' -o /tmp/cp-bozo.o -DDO_HTPASSWD -DNO_BLOCKLIST_SUPPORT'
$FINALG >/tmp/cp-glue.out 2>/tmp/cp-glue.err
grc=$?; gerr=$(grep -c 'error:' /tmp/cp-glue.err)
echo "final glue.o (+NO_BLOCKLIST): rc=$grc, chyby=$gerr"
[ "$grc" -eq 0 ] && [ "$gerr" -eq 0 ] || { echo "FAIL: final glue.o"; head -20 /tmp/cp-glue.err; FAIL=$((FAIL+1)); }
$FINALB >/tmp/cp-bozo.out 2>/tmp/cp-bozo.err
brc=$?; berr=$(grep -c 'error:' /tmp/cp-bozo.err)
echo "final bozohttpd.o (+NO_BLOCKLIST): rc=$brc, chyby=$berr"
[ "$brc" -eq 0 ] && [ "$berr" -eq 0 ] || { echo "FAIL: final bozohttpd.o"; head -20 /tmp/cp-bozo.err; FAIL=$((FAIL+1)); }
echo "--- nm aserce ---"
[ -f /tmp/cp-glue.o ] || echo "DIAG: /tmp/cp-glue.o nevznikl"
[ -f /tmp/cp-bozo.o ] || echo "DIAG: /tmp/cp-bozo.o nevznikl"
"$NM" -g /tmp/cp-glue.o 2>/dev/null | grep -q 'T luaopen_bozohttpd' || { echo "FAIL: nm glue chybi T luaopen_bozohttpd; nm vystup:"; "$NM" -g /tmp/cp-glue.o 2>&1 | head -15; FAIL=$((FAIL+1)); }
"$NM" -g /tmp/cp-bozo.o 2>/dev/null | grep -q 'T bozo_process_request' || { echo "FAIL: nm bozo chybi T bozo_process_request; nm vystup:"; "$NM" -g /tmp/cp-bozo.o 2>&1 | head -15; FAIL=$((FAIL+1)); }
"$NM" -g /tmp/cp-bozo.o 2>/dev/null | grep -q 'pfilter_notify' && { echo "FAIL: nobl verze definuje pfilter_notify (knob nefunguje)"; FAIL=$((FAIL+1)); }
[ "$FAIL" -eq 0 ] && echo "nm aserce: glue (T luaopen_bozohttpd), bozo (T bozo_process_request, bez pfilter_notify)"

echo "=== 4. sanity + census (poslat cely vystup) ==="
echo "--- hlavicka bozohttpd.h ---"
grep -m1 'NetBSD: bozohttpd.h' "$D/bozohttpd.h"
echo "--- pfilter_notify vyskyty v bozohttpd.c (musi byt uvnitr NO_BLOCKLIST guardu) ---"
grep -n 'pfilter_notify\|NO_BLOCKLIST' "$D/bozohttpd.c"
echo "--- libbozohttpd/ obsah ---"
ls "$D/libbozohttpd/"
echo "--- blocklist zbytky v Makefilech ---"
grep -n 'blocklist' "$D/Makefile" "$D/libbozohttpd/Makefile" || echo "(zadne — OK)"
echo "--- Lua API census v libexec/httpd (struct luaL_reg / luaL_openlib = 0, luaL_newlib >= 1) ---"
grep -c 'struct luaL_reg' "$D/lua/glue.c" || true
grep -c 'luaL_openlib' "$D/lua/glue.c" || true
grep -c 'luaL_newlib' "$D/lua/glue.c" || true
echo "--- dalsi konzumenti bozohttpd.h mimo libexec/httpd (census, rezervni) ---"
grep -rln 'bozohttpd\.h' "$TREE/usr.bin" "$TREE/usr.sbin" "$TREE/sbin" 2>/dev/null || echo "(zadni — OK)"

if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit $FAIL
