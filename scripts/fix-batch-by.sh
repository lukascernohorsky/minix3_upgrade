#!/bin/sh
# davka BY: lib/libm b_tgammal.c — implicitni deklarace _sinpil/_cospil
#
# netbsd-11 b_tgammal.c vola v neg_gam() sinpil(z) a cospil(0.5 - z).
# Hosti include/math.h (v1.63, 2013) sinpi familiu nedeclaruje (pridala
# ji az netbsd-11 math.h v1.72 pod _NETBSD_SOURCE). Chyba hlasi
# '_sinpil'/'_cospil' — implicit-declaration chyby hlasia token az PO
# preprocesoru, takze remap z lib/libm/src/namespace.h (v1.24:
# #define sinpil _sinpil, #define cospil _cospil) je pri kompilaci
# b_tgammal.c aktivni (upstream b_tgammal.c namespace.h neincluduje,
# zdroj remapu na hostu je zatim neznamy — davka ho vypise).
#
# Fix: za #include "math_private.h" se vlozi deklarace sinpil/cospil
# (expanduji se stejne jako volani) i explicitne _sinpil/_cospil
# (pojistka pro pripad neaktivniho remapu). Definici _sinpil/_cospil
# dodava s_sinpil.o/s_cospil.o (kompiluji se s vlastnim namespace.h:
# strong _sinpil + weak alias sinpil), takze i link sedi.
# Pokud hosti b_tgammal.c ma #include "namespace.h" (upstream ho NEMA
# a radky volani by pak byly posunute o 1), odstrani se — jinak by se
# remapnulo i tgammal na _tgammal a libm by tgammal neexportovalo.
#
# Pozn.: log je jeste z buildu pred davkou BX, takze compile prikaz
# z logu obsahuje -Wno-error=implicit-int-float-conversion (Makefile
# uz opraven) — davka tento token z prikazu odstrani.
set -u

TREE=/usr/home/cerluk/Projekty/minix3
LOG=$TREE/nbsd-upgrade.log.build
TOOLDIR=$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin
CC=$TOOLDIR/i586-elf32-minix-clang
NM=$TOOLDIR/i586-elf32-minix-nm
SRC=$TREE/lib/libm/ld80/b_tgammal.c
OBJDIR=$TREE/../obj/lib/libm
FAIL=0

echo "=== 1. pre-test: diag + baseline (prikaz z logu) ==="
if [ ! -f "$LOG" ]; then
    echo "FAIL: log nenalezen: $LOG"
    FAIL=$((FAIL+1))
fi
if [ -f "$SRC" ]; then
    echo "--- b_tgammal.c: include/sinpil/cospil radky ---"
    grep -n 'include\|sinpil\|cospil' "$SRC" | head -25
else
    echo "FAIL: nenalezen: $SRC"
    FAIL=$((FAIL+1))
fi
echo "--- remap define sinpil/cospil v libm (zdroj remapu) ---"
grep -rn 'define sinpil\|define cospil' "$TREE/lib/libm" 2>/dev/null | grep -v '\.pre-' | head -5
if ! grep -rq 'define sinpil' "$TREE/lib/libm" 2>/dev/null; then
    echo "    POZOR: remap define sinpil v libm nenalezen — odkud remap prijde? (diag)"
fi

CMD=$(grep -m1 -E 'clang.* -c .*b_tgammal\.c' "$LOG" 2>/dev/null || true)
if [ -z "$CMD" ]; then
    echo "FAIL: compile prikaz pro b_tgammal.c v logu nenalezen"
    FAIL=$((FAIL+1))
else
    CMD=$(echo "$CMD" | sed 's/[^ ]*implicit-int-float-conversion[^ ]*//g')
    echo "--- -D/-include flagy v prikazu (po stripu implicit-int-float-conversion) ---"
    echo "$CMD" | tr ' ' '\n' | grep -E '^-D|^-include' || echo "    (zadne)"
fi

if [ -f "$SRC" ] && [ -n "$CMD" ] && ! grep -q 'sinpil(long double)' "$SRC"; then
    echo "--- baseline compile b_tgammal.c (BEZ fixu; fail ocekavan) ---"
    mkdir -p "$OBJDIR"
    rm -f "$OBJDIR/b_tgammal.o"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/by-baseline.log 2>&1
    rc=$?
    n_impl=$(grep -cE 'implicit declaration of function ._*sinpil|implicit declaration of function ._*cospil' /tmp/by-baseline.log || true)
    echo "    rc=$rc (1 ocekavano), implicit sinpil/cospil: $n_impl (>=1)"
    if [ "$rc" -eq 1 ] && [ "$n_impl" -ge 1 ]; then
        sed -n '1,8p' /tmp/by-baseline.log | sed 's/^/      /'
    else
        echo "    FAIL: baseline"
        FAIL=$((FAIL+1))
        sed -n '1,12p' /tmp/by-baseline.log | sed 's/^/      /'
    fi
elif grep -q 'sinpil(long double)' "$SRC" 2>/dev/null; then
    echo "--- baseline preskocen (jiz opraveno) ---"
fi

echo "=== 2. fixy ==="
if [ -f "$SRC" ] && [ ! -f "$SRC.pre-by" ]; then
    cp "$SRC" "$SRC.pre-by"
    echo "    zaloha: b_tgammal.c.pre-by"
fi

had_ns=$(grep -c '#include "namespace.h"' "$SRC" 2>/dev/null || true)
if [ "$had_ns" -gt 0 ]; then
    awk '{ if ($0 ~ /^#include "namespace\.h"[[:space:]]*$/) next; print }' "$SRC" > "$SRC.tmp" && mv "$SRC.tmp" "$SRC"
    echo "    b_tgammal.c: #include namespace.h odstranen ($had_ns x) — upstream ho nema, remapoval by i tgammal"
fi

if grep -q 'sinpil(long double)' "$SRC"; then
    echo "    b_tgammal.c: deklarace jiz pritomny (idempotence)"
else
    awk '{ print }
/^#include "math_private\.h"[[:space:]]*$/ && !ins {
    print ""
    print "/*"
    print " * MINIX3: hosti include/math.h (v1.63) jeste nedeclaruje sinpi familiu"
    print " * (pridala ji az netbsd-11 math.h v1.72). netbsd-11 b_tgammal.c proto"
    print " * nema deklarace pro sinpil/cospil a remap z libm namespace.h z volani"
    print " * dela _sinpil/_cospil (definice v s_sinpil.o/s_cospil.o, weak aliasy"
    print " * sinpil/cospil). Deklarace se expanduji stejne jako volani; explicitni"
    print " * _sinpil/_cospil jsou pojistka pro pripad neaktivniho remapu."
    print " */"
    print "long double sinpil(long double);"
    print "long double cospil(long double);"
    print "long double _sinpil(long double);"
    print "long double _cospil(long double);"
    ins=1
}' "$SRC" > "$SRC.tmp" && mv "$SRC.tmp" "$SRC"
    echo "    b_tgammal.c: deklarace sinpil/cospil + _sinpil/_cospil vlozeny za math_private.h"
fi

n_sin=$(grep -c 'sinpil(long double)' "$SRC" 2>/dev/null || true)
n_cos=$(grep -c 'cospil(long double)' "$SRC" 2>/dev/null || true)
echo "    kontrola: sinpil(long double): $n_sin (2), cospil(long double): $n_cos (2)"
if [ "$n_sin" -ge 2 ] && [ "$n_cos" -ge 2 ]; then
    :
else
    echo "    FAIL: deklarace po fixu chybi (vlozeni za math_private.h selhalo?)"
    FAIL=$((FAIL+1))
fi

echo "=== 3. finalni testy + aserce ==="
if [ -n "$CMD" ] && [ -f "$SRC" ]; then
    rm -f "$OBJDIR/b_tgammal.o"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/by-final.log 2>&1
    rc=$?
    n_err=$(grep -c 'error:' /tmp/by-final.log || true)
    n_war=$(grep -c 'warning:' /tmp/by-final.log || true)
    echo "    final compile b_tgammal.c: rc=$rc, chyby: $n_err, varoveni: $n_war (0/0/0)"
    if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ] && [ "$n_war" -eq 0 ]; then
        :
    else
        echo "    FAIL: final compile"
        FAIL=$((FAIL+1))
        sed -n '1,15p' /tmp/by-final.log | sed 's/^/      /'
    fi
    if [ -f "$OBJDIR/b_tgammal.o" ]; then
        echo "    nm b_tgammal.o (sinpil/cospil/tgammal radky):"
        "$NM" "$OBJDIR/b_tgammal.o" 2>/dev/null | grep -E 'sinpil|cospil|tgammal' | sed 's/^/      /'
        n_u=$("$NM" "$OBJDIR/b_tgammal.o" 2>/dev/null | grep -cE 'U +_?sinpil|U +_?cospil' || true)
        echo "    nm: U sinpil/_sinpil + cospil/_cospil: $n_u (>=2)"
        if [ "$n_u" -ge 2 ]; then
            :
        else
            echo "    FAIL: nm U reference"
            FAIL=$((FAIL+1))
        fi
    else
        echo "    FAIL: b_tgammal.o nevzniklo"
        FAIL=$((FAIL+1))
    fi
fi
echo "--- s_sinpil.o / s_cospil.o v objdir (diag link pairing) ---"
for o in s_sinpil.o s_cospil.o; do
    if [ -f "$OBJDIR/$o" ]; then
        echo "    nm $o:"
        "$NM" "$OBJDIR/$o" 2>/dev/null | grep -E 'sinpil|cospil' | sed 's/^/      /'
    else
        echo "    $o: v objdir zatim neni (link se overi pri buildu)"
    fi
done

echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- b_tgammal.c: oblast vlozeni po fixu (radky 50-78) ---"
awk 'NR>=50 && NR<=78 { printf "%5d-%s\n", NR, $0 }' "$SRC"
echo "--- diff b_tgammal.c proti zaloze .pre-by ---"
diff -u "$SRC.pre-by" "$SRC" 2>/dev/null || true
echo "--- dalsi soubory libm se sinpi/cospi/tanpi famili (census, diag) ---"
grep -rln 'sinpil\|cospil\|tanpil' "$TREE/lib/libm" 2>/dev/null | grep -v '\.pre-' | grep -v '\.o$' | head -15

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
