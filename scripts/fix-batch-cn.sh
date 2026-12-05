#!/bin/sh
# fix-batch-cn v1 — lib/Makefile: SUBDIR+= ../libexec/httpd/libbozohttpd
#   Realny blocker z build logu: lib/lua/bozohttpd:
#     "don't know how to make .../libexec/httpd/libbozohttpd/libbozohttpd.so"
#   (gpio, sqlite, libm jsou kolateralni ztraty paralelniho make).
#   Mechanismus: bsd.lua.mk LUA_DPLIBS → LIBDO = `cd dir && print-objdir`
#   v libexec/httpd/libbozohttpd; ten se ve fazi do-lib NEbuildi, objdir
#   neexistuje, make fallback na zdrojovy adresar → DPADD ukazuje na
#   neexistujici libbozohttpd.so bez pravidla → "don't know how to make".
#   netbsd-11 lib/Makefile (v1.308) to resi: `SUBDIR+=
#   ../libexec/httpd/libbozohttpd  # depends on libssl & libcrypto` pred 3.
#   library dependency barrier; `lua` je zamerne posledni ("Lua bindings come
#   last") a mezi nimi stoji .WAIT bariery, takze .so existuje drive, nez se
#   lib/lua vubec parsuje.
# Fix: vlozit `SUBDIR+= ../libexec/httpd/libbozohttpd` pred radek
#   "#==================== 3rd library dependency barrier ===================="
#   (umisteni koresponduje s netbsd-11: po fetch/lib, pred 3. bariérou; tak
#   mezi libbozohttpd a lua vzdy 2 bariery .WAIT).
# Idempotentni marker: libbozohttpd v $MK. Zaloba .pre-cn. Bez destdir kopie
# (make soubor, ne instalovana hlavicka).
set -u

TREE=/usr/home/cerluk/Projekty/minix3
MK=$TREE/lib/Makefile
BAK=$MK.pre-cn
FAIL=0

echo "=== 1. pre-test: stav vstupu ==="
[ -f "$MK" ] || { echo "FAIL: chybi $MK"; exit 1; }
[ -f "$TREE/libexec/httpd/libbozohttpd/Makefile" ] || { echo "FAIL: chybi libexec/httpd/libbozohttpd/Makefile (nutno resit jinak)"; FAIL=$((FAIL+1)); }
if [ ! -f "$TREE/libexec/httpd/libbozohttpd/shlib_version" ]; then
  echo "POZOR: chybi libexec/httpd/libbozohttpd/shlib_version (bsd.lib.mk potrebuje SHLIB_MAJOR pro .so)"
fi
FIXED=0
grep -q 'libbozohttpd' "$MK" && FIXED=1

if [ "$FIXED" -eq 0 ]; then
  echo "--- ukotveni pred fixem ---"
  grep -n '3rd library dependency barrier\|fetch/lib\|Lua bindings' "$MK"
fi

echo "=== 2. fix: vlozeni SUBDIR polozky pred 3. bariérou ==="
if [ "$FIXED" -eq 0 ]; then
  cp -p "$MK" "$BAK"
  awk '
    !d1 && $0 ~ /^#==================== 3rd library dependency barrier =+/ {
      print "SUBDIR+=\t../libexec/httpd/libbozohttpd\t# depends on libssl & libcrypto"
      print ""
      print $0; d1=1; next
    }
    { print }' "$MK" > "$MK.tmp-cn" && mv "$MK.tmp-cn" "$MK" || { echo "FAIL: edit lib/Makefile"; FAIL=$((FAIL+1)); }
else
  echo "    polozka jiz pritomna (idempotence)"
fi

echo "=== 3. aserce ==="
nl=$(grep -c 'libexec/httpd/libbozohttpd' "$MK")
[ "$nl" -ge 1 ] || { echo "FAIL: SUBDIR polozka libbozohttpd chybi"; grep -n 'barrier\|lua' "$MK" | head -10; FAIL=$((FAIL+1)); }
if [ "$nl" -ge 1 ]; then
  lb=$(grep -n 'libexec/httpd/libbozohttpd' "$MK" | head -1 | cut -d: -f1)
  ba=$(grep -n '^#==================== 3rd library dependency barrier' "$MK" | head -1 | cut -d: -f1)
  lu=$(grep -n 'Lua bindings come last' "$MK" | head -1 | cut -d: -f1)
  echo "radky: libbozohttpd=$lb, 3rd barrier=$ba, lua-komentar=$lu"
  [ "$lb" -lt "$ba" ] || { echo "FAIL: libbozohttpd musi byt pred 3. bariérou"; FAIL=$((FAIL+1)); }
  if [ -n "$lu" ]; then
    [ "$lb" -lt "$lu" ] || { echo "FAIL: libbozohttpd musi byt pred lua"; FAIL=$((FAIL+1)); }
  else
    echo "POZOR: komentar 'Lua bindings come last' nenalezen (kontrola poradi vuci lua jen pres barrieru)"
  fi
fi

echo "=== 4. sanity (kontext vlozeni) ==="
if [ "$nl" -ge 1 ]; then
  lb=$(grep -n 'libexec/httpd/libbozohttpd' "$MK" | head -1 | cut -d: -f1)
  sed -n "$((lb-2)),$((lb+3))p" "$MK"
fi

if [ "$FAIL" -eq 0 ]; then echo "VYSLEDEK: OK"; else echo "VYSLEDEK: FAIL ($FAIL)"; fi
exit $FAIL
