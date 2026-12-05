#!/bin/sh
# davka BZ: libm — stary include/math.h (v1.63) nedeclaruje lgammal_r,
# sinpi familiu (sinpi/cospi/tanpi + f/l varianty) a sincos familiu,
# ktere netbsd-11 math.h (v1.72) pridal. libm wrappery (src/e_lgammal.c,
# src/e_lgammal_r.c, src/s_sinpil.c ...) includuji namespace.h PRED
# math.h, takze deklarace z math.h se remapnou stejne jako definice
# a volani (_lgammal_r, _sinpil, _sincos ...). Bez nich: implicitni
# deklarace pri volani (e_lgammal.c:27) a -Wmissing-prototypes u
# definici (ld80/e_lgammal_r.c:243; dale by padly s_sinpi/s_sinpif/
# s_sinpil/s_cospi/s_cospif/s_cospil/s_tanpi/s_tanpif/s_tanpil a
# s_sincos/s_sincosf/s_sincosl — vsechny jsou v COMMON_SRCS).
# Fix: aditivni blok deklaraci do include/math.h za radek lgamma_r —
# uvnitr bloku #if defined(_NETBSD_SOURCE) || defined(_REENTRANT),
# coz je v libm buildu aktivni (dukaz: _lgammaf_r mel prototyp, jinak
# by e_lgammaf_r.pico take spadlo na -Wmissing-prototypes). Kopie i do
# destdir/usr/include/math.h (sysroot), aby kompilace videla opravu
# hned. Per-file deklarace z davky BY v b_tgammal.c zustavaji (nekodne
# duplicity, shodne prototypy).
set -u

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
MATH=$TREE/include/math.h
DMATH=$DEST/usr/include/math.h
OBJDIR=$TREE/../obj/lib/libm
FAIL=0

echo "=== 1. pre-test: diag + baseline (prikazy z logu) ==="
if [ ! -f "$MATH" ]; then
    echo "FAIL: nenalezen: $MATH"
    FAIL=$((FAIL+1))
fi
CMD1=$(grep -m1 -E 'clang.* -c .*e_lgammal\.c' "$LOG" 2>/dev/null || true)
CMD2=$(grep -m1 -E 'clang.* -c .*e_lgammal_r\.c' "$LOG" 2>/dev/null || true)
NM=""
if [ -z "$CMD1" ] || [ -z "$CMD2" ]; then
    echo "FAIL: compile prikazy e_lgammal.c / e_lgammal_r.c v logu nenalezeny"
    FAIL=$((FAIL+1))
else
    CCPATH=$(echo "$CMD1" | awk '{ print $1 }')
    TOOLDIR=$(dirname "$CCPATH")
    NM=$TOOLDIR/i586-elf32-minix-nm
    CMD1=$(echo "$CMD1" | sed 's/[^ ]*implicit-int-float-conversion[^ ]*//g')
    CMD2=$(echo "$CMD2" | sed 's/[^ ]*implicit-int-float-conversion[^ ]*//g')
    echo "--- -I/sysroot flagy (resoluce math.h) ---"
    echo "$CMD1" | tr ' ' '\n' | grep -E '^-I|sysroot' | head -10
fi

patched=$(grep -c 'sinpi(double);' "$MATH" 2>/dev/null || true)
if [ "$patched" -gt 0 ]; then
    echo "--- baseline preskocen (math.h jiz opraveno) ---"
elif [ -n "$CMD1" ] && [ -n "$CMD2" ]; then
    mkdir -p "$OBJDIR"
    echo "--- baseline e_lgammal.c (BEZ fixu; fail ocekavan) ---"
    rm -f "$OBJDIR/e_lgammal.o" "$OBJDIR/e_lgammal.pico"
    ( cd "$OBJDIR" && eval "$CMD1" ) > /tmp/bz-base1.log 2>&1
    rc=$?
    n_impl=$(grep -cE 'implicit declaration of function ._*lgammal_r' /tmp/bz-base1.log || true)
    echo "    rc=$rc (1 ocekavano), implicit _lgammal_r: $n_impl (>=1)"
    if [ "$rc" -eq 1 ] && [ "$n_impl" -ge 1 ]; then
        sed -n '1,6p' /tmp/bz-base1.log | sed 's/^/      /'
    else
        echo "    FAIL: baseline e_lgammal"
        FAIL=$((FAIL+1))
        sed -n '1,10p' /tmp/bz-base1.log | sed 's/^/      /'
    fi
    echo "--- baseline e_lgammal_r.c (BEZ fixu; fail ocekavan) ---"
    rm -f "$OBJDIR/e_lgammal_r.o" "$OBJDIR/e_lgammal_r.pico"
    ( cd "$OBJDIR" && eval "$CMD2" ) > /tmp/bz-base2.log 2>&1
    rc=$?
    n_mp=$(grep -cE 'no previous prototype for function ._*lgammal_r' /tmp/bz-base2.log || true)
    echo "    rc=$rc (1 ocekavano), missing-prototype _lgammal_r: $n_mp (>=1)"
    if [ "$rc" -eq 1 ] && [ "$n_mp" -ge 1 ]; then
        sed -n '1,6p' /tmp/bz-base2.log | sed 's/^/      /'
    else
        echo "    FAIL: baseline e_lgammal_r"
        FAIL=$((FAIL+1))
        sed -n '1,10p' /tmp/bz-base2.log | sed 's/^/      /'
    fi
fi

echo "=== 2. fix: include/math.h aditivni blok ==="
if [ -f "$MATH" ] && [ ! -f "$MATH.pre-bz" ]; then
    cp "$MATH" "$MATH.pre-bz"
    echo "    zaloha: math.h.pre-bz"
fi
if grep -q 'sinpi(double);' "$MATH" 2>/dev/null; then
    echo "    math.h: blok jiz pritomny (idempotence)"
else
    awk '{ print }
$0 ~ /^double/ && $0 ~ /lgamma_r/ && !ins {
    print "long double\tlgammal_r(long double, int *);"
    print ""
    print "/*"
    print " * MINIX3: netbsd-11 math.h (v1.72) pridal lgammal_r, sinpi familiu"
    print " * (sinpi/cospi/tanpi + f/l varianty) a sincos familiu. Stary header"
    print " * (v1.63) je nema, takze libm pada na implicitnich deklaracich"
    print " * (_lgammal_r) a na -Wmissing-prototypes u definici (_sinpil,"
    print " * _cospil, _tanpil, _sincos ...). namespace.h se includuje PRED"
    print " * math.h, takze se deklarace remapnou stejne jako definice/volani."
    print " */"
    print "void\tsincos(double, double *, double *);"
    print "void\tsincosf(float, float *, float *);"
    print "void\tsincosl(long double, long double *, long double *);"
    print ""
    print "double\tsinpi(double);"
    print "float\tsinpif(float);"
    print "long double\tsinpil(long double);"
    print "double\tcospi(double);"
    print "float\tcospif(float);"
    print "long double\tcospil(long double);"
    print "double\ttanpi(double);"
    print "float\ttanpif(float);"
    print "long double\ttanpil(long double);"
    ins=1
}' "$MATH" > "$MATH.tmp" && mv "$MATH.tmp" "$MATH"
    echo "    math.h: blok vlozen za lgamma_r"
fi
n_lr=$(grep -c 'lgammal_r(long double, int \*);' "$MATH" 2>/dev/null || true)
n_sp=$(grep -c 'sinpi(double);' "$MATH" 2>/dev/null || true)
n_sc=$(grep -c 'sincos(double, double \*, double \*);' "$MATH" 2>/dev/null || true)
echo "    kontrola: lgammal_r: $n_lr (1), sinpi: $n_sp (1), sincos: $n_sc (1)"
if [ "$n_lr" -ge 1 ] && [ "$n_sp" -ge 1 ] && [ "$n_sc" -ge 1 ]; then
    :
else
    echo "    FAIL: vlozeni do math.h selhalo (anchor lgamma_r nenalezen?)"
    FAIL=$((FAIL+1))
fi
if [ -f "$DMATH" ]; then
    [ -f "$DMATH.pre-bz" ] || cp "$DMATH" "$DMATH.pre-bz"
    cp "$MATH" "$DMATH"
    echo "    kopie do destdir: usr/include/math.h (zaloha .pre-bz)"
else
    echo "    POZOR: $DMATH neexistuje — sysroot kopie preskocena (viz -I diag vyse)"
fi

echo "=== 3. finalni testy + aserce ==="
if [ -n "$CMD1" ] && [ -f "$MATH" ]; then
    rm -f "$OBJDIR/e_lgammal.o" "$OBJDIR/e_lgammal.pico"
    ( cd "$OBJDIR" && eval "$CMD1" ) > /tmp/bz-fin1.log 2>&1
    rc=$?
    n_err=$(grep -c 'error:' /tmp/bz-fin1.log || true)
    n_war=$(grep -c 'warning:' /tmp/bz-fin1.log || true)
    echo "    final e_lgammal.c: rc=$rc, chyby: $n_err, varoveni: $n_war (0/0/0)"
    if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ] && [ "$n_war" -eq 0 ]; then
        :
    else
        echo "    FAIL: final e_lgammal"
        FAIL=$((FAIL+1))
        sed -n '1,12p' /tmp/bz-fin1.log | sed 's/^/      /'
    fi
    OBJF=""
    [ -f "$OBJDIR/e_lgammal.o" ] && OBJF=$OBJDIR/e_lgammal.o
    if [ -z "$OBJF" ] && [ -f "$OBJDIR/e_lgammal.pico" ]; then OBJF=$OBJDIR/e_lgammal.pico; fi
    if [ -n "$OBJF" ]; then
        if [ -n "$NM" ] && [ -x "$NM" ]; then
            echo "    nm $(basename "$OBJF") (lgammal radky):"
            "$NM" "$OBJF" 2>/dev/null | grep -E 'lgammal' | sed 's/^/      /'
            n_u=$("$NM" "$OBJF" 2>/dev/null | grep -cE 'U +_?lgammal_r' || true)
            echo "    nm: U _lgammal_r: $n_u (>=1)"
            if [ "$n_u" -ge 1 ]; then
                :
            else
                echo "    FAIL: nm U reference"
                FAIL=$((FAIL+1))
            fi
        else
            echo "    POZOR: nm nenalezen ($NM)"
        fi
    else
        echo "    POZOR: vystupni objekt e_lgammal.o/.pico v objdir nenalezen (rc=0 — kompilace prosla)"
    fi
fi
if [ -n "$CMD2" ] && [ -f "$MATH" ]; then
    rm -f "$OBJDIR/e_lgammal_r.o" "$OBJDIR/e_lgammal_r.pico"
    ( cd "$OBJDIR" && eval "$CMD2" ) > /tmp/bz-fin2.log 2>&1
    rc=$?
    n_err=$(grep -c 'error:' /tmp/bz-fin2.log || true)
    n_war=$(grep -c 'warning:' /tmp/bz-fin2.log || true)
    echo "    final e_lgammal_r.c: rc=$rc, chyby: $n_err, varoveni: $n_war (0/0/0)"
    if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ] && [ "$n_war" -eq 0 ]; then
        :
    else
        echo "    FAIL: final e_lgammal_r"
        FAIL=$((FAIL+1))
        sed -n '1,12p' /tmp/bz-fin2.log | sed 's/^/      /'
    fi
    OBJF=""
    [ -f "$OBJDIR/e_lgammal_r.o" ] && OBJF=$OBJDIR/e_lgammal_r.o
    if [ -z "$OBJF" ] && [ -f "$OBJDIR/e_lgammal_r.pico" ]; then OBJF=$OBJDIR/e_lgammal_r.pico; fi
    if [ -n "$OBJF" ] && [ -n "$NM" ] && [ -x "$NM" ]; then
        echo "    nm $(basename "$OBJF") (lgammal radky):"
        "$NM" "$OBJF" 2>/dev/null | grep -E 'lgammal' | sed 's/^/      /'
        n_t=$("$NM" "$OBJF" 2>/dev/null | grep -cE '(T|W)[[:space:]]+_?lgammal_r' || true)
        echo "    nm: T/W _lgammal_r (definice): $n_t (>=1)"
        if [ "$n_t" -ge 1 ]; then
            :
        else
            echo "    FAIL: nm definice"
            FAIL=$((FAIL+1))
        fi
    fi
fi
echo "--- test-kompilace definicnich souboru (substituce zdroje v prikazu) ---"
for f in s_sinpi s_sinpif s_sinpil s_cospi s_cospif s_cospil s_tanpi s_tanpif s_tanpil s_sincos s_sincosf s_sincosl; do
    if [ -f "$TREE/lib/libm/src/$f.c" ] && [ -n "$CMD1" ]; then
        CMDF=$(echo "$CMD1" | sed "s|/e_lgammal\.c|/$f.c|" | sed 's/-o [^ ][^ ]*/-o \/tmp\/bz-wrap.o/')
        ( cd "$OBJDIR" && eval "$CMDF" ) > /tmp/bz-$f.log 2>&1
        rc=$?
        n_err=$(grep -c 'error:' /tmp/bz-$f.log || true)
        n_war=$(grep -c 'warning:' /tmp/bz-$f.log || true)
        echo "    $f.c: rc=$rc, chyby: $n_err, varoveni: $n_war (0/0/0)"
        if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ] && [ "$n_war" -eq 0 ]; then
            :
        else
            echo "    FAIL: $f.c"
            FAIL=$((FAIL+1))
            sed -n '1,8p' /tmp/bz-$f.log | sed 's/^/      /'
        fi
    else
        echo "    POZOR: $TREE/lib/libm/src/$f.c neexistuje (definice jinde? overit)"
    fi
done

echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- math.h: vlozeny blok (grep -n) ---"
grep -n 'MINIX3\|lgammal_r\|sincos\|sinpi\|cospi\|tanpi' "$MATH" 2>/dev/null | head -25
echo "--- diff math.h proti zaloze .pre-bz ---"
diff -u "$MATH.pre-bz" "$MATH" 2>/dev/null || true
if [ -f "$DMATH" ]; then
    echo "--- shoda strom vs destdir ---"
    if diff -q "$MATH" "$DMATH" > /dev/null 2>&1; then
        echo "    OK (identicke)"
    else
        echo "    FAIL: math.h v destdir se lisi"
        FAIL=$((FAIL+1))
    fi
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
