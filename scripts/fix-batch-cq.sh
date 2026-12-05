#!/bin/sh
# fix-batch-cq v1 — ssl-bozo.c: aditivni MINIX guardy pro stare OpenSSL.
#   Root cause: po CP (wholesale sync libexec/httpd) se libbozohttpd stavi
#   z netbsd-11 ssl-bozo.c (v1.34.4.1) proti MINIX OpenSSL:
#   ssl-bozo.c:84 'use of undeclared identifier TLS1_3_VERSION' a :267
#   'implicit declaration of SSL_CTX_set_min_proto_version' → OpenSSL
#   bez TLS 1.3 a bez min-proto API (< 1.0.2; presnou verzi MINIX openssl
#   nelze overit fetchem — GitHub blokuje — chyby buildu jsou ground truth,
#   lekce 8). Ostatni soubory libbozohttpd prosly (objcopy auth/bozohttpd/
#   lua-bozo .o/.pico) — selhava jen ssl-bozo.c.
#   Fix (lekce 5, aditivni guardy v dist kodu):
#   (1) radek protos[] '{ TLS1_3_VERSION, "TLSv1.3" },' obalit
#   #ifdef TLS1_3_VERSION / #endif (TLS1_2/TLS1_1 v MINIX openssl jsou,
#   build je nenamita);
#   (2) volani SSL_CTX_set_min_proto_version obalit #ifdef (v OpenSSL 1.0.2+
#   JE to makro v ssl.h → #ifdef je validni test) s #else vetvi:
#   SSL_CTX_set_options(SSL_OP_NO_SSLv2 | SSL_OP_NO_SSLv3) + USE_ARG(proto)
#   (jinak -Wunused-but-set-variable pod -Wall -Werror).
#   Pozor: hostí revize ssl-bozo.c se mirne lisi od dnesniho upstreamu
#   (chyba na radku 84 vs upstream 85, 267 vs 270) → edit ciste na OBSAH,
#   ne na cisla radku; marker 'bozo_ssl_name(proto));' je unikatni (overeno),
#   USE_ARG(proto) a #ifdef TLS1_3_VERSION tam pred fixem nejsou (overeno).
#   Zadna destdir kopie (ssl-bozo.c se neinstaluje). Final replay compile
#   s -DNO_BLOCKLIST_SUPPORT (Makefile jej uz ma, duplicitni -D neskodi).
#   v2 (podle prvniho provozu v1: guardy 1+2 OK, final rc=1: ssl-bozo.c:105
#   'unused function bozo_ssl_name' -Werror): na MINIX vetvi se bozo_ssl_name
#   (jedine pouziti je v #ifdef vetvi min-proto, overeno unikat) stane
#   nepouzitou → (3) definice funkce (static const char * + bozo_ssl_name
#   unsigned version ... }) se take obali #ifdef SSL_CTX_set_min_proto_version.
#   awk s prev-bufferem (guard musi predchazet i radek 'static const char *'
#   pred podpisem). Marker G3: '#endif /* bozo_ssl_name'.
set -u

TREE=/usr/home/cerluk/Projekty/minix3
LOG=$TREE/nbsd-upgrade.log.build
F=$TREE/libexec/httpd/ssl-bozo.c
FAIL=0

echo "=== 1. pre-test: stav + baseline (compile ssl-bozo.o z logu) ==="
[ -f "$F" ] || { echo "FAIL: nenalezen $F"; exit 1; }
CMDS=$(grep -m1 -E 'clang .* -c .*ssl-bozo\.c' "$LOG")
if [ -z "${CMDS:-}" ]; then
  echo "ERR: compile cmd ssl-bozo.c nenalezen v logu ($LOG)"
  FAIL=$((FAIL+1)); echo "VYSLEDEK: FAIL ($FAIL)"; exit $FAIL
fi
CLANG=$(echo "$CMDS" | tr ' ' '\n' | grep -m1 'clang$')
NM=${CLANG%clang}nm
echo "CLANG=$CLANG"
echo "--- stav pred fixem (TLS1_3_VERSION + min_proto vyskyty) ---"
grep -n 'TLS1_3_VERSION\|min_proto_version' "$F" || true

G1=0
grep -q '#ifdef TLS1_3_VERSION' "$F" && G1=1
G2=0
grep -q 'USE_ARG(proto)' "$F" && G2=1
G3=0
grep -q 'bozo_ssl_name (MINIX' "$F" && G3=1

if [ "$G1" -eq 0 ]; then
  BASECMD=$(echo "$CMDS" | sed 's# -o [^ ]\{1,\}##')' -o /tmp/cq-baseline.o'
  $BASECMD >/tmp/cq-base.out 2>/tmp/cq-base.err
  brc=$?
  berr=$(grep -c 'error:' /tmp/cq-base.err)
  bt13=$(grep -c 'TLS1_3_VERSION' /tmp/cq-base.err)
  echo "baseline ssl-bozo.o rc=$brc (ocekavano !=0), errors=$berr (>=1), TLS1_3 err=$bt13 (>=1)"
  if [ "$brc" -eq 0 ]; then
    echo "POZOR: baseline prosel (treba fix jinde)"
  elif [ "$berr" -lt 1 ] || [ "$bt13" -lt 1 ]; then
    echo "FAIL: baseline neodpovida (ocekavany error TLS1_3_VERSION)"
    head -20 /tmp/cq-base.err
    FAIL=$((FAIL+1))
  fi
else
  echo "--- baseline preskocen (ssl-bozo.c jiz ma guardy) ---"
fi

echo "=== 2. fix: guardy TLS1_3_VERSION + SSL_CTX_set_min_proto_version ==="
if [ "$G1" -eq 0 ] || [ "$G2" -eq 0 ] || [ "$G3" -eq 0 ]; then
  cp "$F" "$F.pre-cq" || { echo "FAIL: zaloba"; FAIL=$((FAIL+1)); }
  awk -v g1="$G1" -v g2="$G2" -v g3="$G3" '
    g1 == 0 && !d1 && /[{] TLS1_3_VERSION/ {
      print "#ifdef TLS1_3_VERSION"
      print
      print "#endif /* TLS1_3_VERSION (MINIX: starsi OpenSSL) */"
      d1=1; next
    }
    g2 == 0 && !d2 && /SSL_CTX_set_min_proto_version[(]sslinfo->ssl_context, proto[)]/ {
      print "#ifdef SSL_CTX_set_min_proto_version"
      print
      d2=1; next
    }
    d2 == 1 && !d3 {
      print
      if ($0 ~ /[)];[[:space:]]*$/) {
        print "#else"
        print "\t/* MINIX: starsi OpenSSL nema min-proto API; omezeni pres SSL_OP */"
        print "\tSSL_CTX_set_options(sslinfo->ssl_context,"
        print "\t    SSL_OP_NO_SSLv2 | SSL_OP_NO_SSLv3);"
        print "\tUSE_ARG(proto);"
        print "#endif /* SSL_CTX_set_min_proto_version (MINIX) */"
        d3=1
      }
      next
    }
    g3 == 0 && !d4 && /^bozo_ssl_name\(unsigned version\)[[:space:]]*$/ {
      print "#ifdef SSL_CTX_set_min_proto_version"
      if (hold != "") { print hold; hold="" }
      print
      d4=1; next
    }
    d4 == 1 && /^[}][[:space:]]*$/ {
      print
      print "#endif /* bozo_ssl_name (MINIX: starsi OpenSSL) */"
      d4=0; next
    }
    d4 == 1 { print; next }
    { if (hold != "") print hold; hold=$0; next }
    END { if (hold != "") print hold }
  ' "$F" > "$F.tmp-cq" && mv "$F.tmp-cq" "$F" || { echo "FAIL: edit ssl-bozo.c"; FAIL=$((FAIL+1)); }
else
  echo "    guardy jiz pritomny (idempotence)"
fi
a1=$(grep -c '#ifdef TLS1_3_VERSION' "$F")
a2=$(grep -c 'USE_ARG(proto)' "$F")
a3=$(grep -c 'SSL_CTX_set_options' "$F")
a4=$(grep -c '#ifdef SSL_CTX_set_min_proto_version' "$F")
echo "kontrola: #ifdef TLS1_3_VERSION=$a1 (1), USE_ARG(proto)=$a2 (1), SSL_CTX_set_options=$a3 (1), #ifdef min_proto=$a4 (2: funkce+volani)"
[ "$a1" -eq 1 ] && [ "$a2" -eq 1 ] && [ "$a3" -eq 1 ] && [ "$a4" -eq 2 ] || FAIL=$((FAIL+1))

echo "=== 3. final test + aserce ==="
FINALSCMD=$(echo "$CMDS" | sed 's# -o [^ ]\{1,\}##')' -o /tmp/cq-ssl.o -DNO_BLOCKLIST_SUPPORT'
$FINALSCMD >/tmp/cq-ssl.out 2>/tmp/cq-ssl.err
src2=$?; serr=$(grep -c 'error:' /tmp/cq-ssl.err)
echo "final ssl-bozo.o: rc=$src2, chyby=$serr"
[ "$src2" -eq 0 ] && [ "$serr" -eq 0 ] || { echo "FAIL: final ssl-bozo.o"; head -20 /tmp/cq-ssl.err; FAIL=$((FAIL+1)); }
if [ "$src2" -eq 0 ]; then
  echo "--- nm aserce ---"
  "$NM" -g /tmp/cq-ssl.o 2>/dev/null | grep -q 'T bozo_ssl_init' || { echo "FAIL: nm chybi T bozo_ssl_init; vystup:"; "$NM" -g /tmp/cq-ssl.o 2>&1 | head -15; FAIL=$((FAIL+1)); }
  [ "$FAIL" -eq 0 ] && echo "nm aserce: T bozo_ssl_init OK"
fi

echo "=== 4. sanity + census (poslat cely vystup) ==="
echo "--- kontext protos[] po fixu ---"
grep -n -A1 -B1 'TLS1_3_VERSION' "$F"
echo "--- kontext min-proto po fixu ---"
grep -n -B1 -A8 'SSL_CTX_set_min_proto_version' "$F" | head -25
echo "--- dalsi pouziti novych SSL API v libexec/httpd a lib/lua (census) ---"
grep -rn --exclude='*.pre-*' 'TLS1_3_VERSION\|set_min_proto_version' "$TREE/libexec/httpd" "$TREE/lib/lua/bozohttpd" 2>/dev/null || echo "(zadna dalsi — OK)"

if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit $FAIL
