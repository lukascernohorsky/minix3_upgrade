#!/bin/sh
# davka CB: nasledek vady davky BZ. Jeji test-kompilace 12 definicnich
# wrapperu substitucovala v compile prikazu CMD1 jen cestu ke zdroji,
# ale NECHALA tam "-o e_lgammal.pico" — kazdy wrapper se tudiz kompiloval
# do e_lgammal.pico; posledni v cyklu (s_sincosl.c) tam zanechal svuj
# kod (nm: T _sincosl + W sincosl, zadne lgammal). Nasledne buildy
# e_lgammal.pico znovu nekompilovaly (razitko novejsi nez zdroj — v logu
# neni "compile libm/e_lgammal.pico") a archivovaly korumpovany objekt
# do libm_pic.a → link libm.so.0.14 padl: multiple definition of
# _sincosl (libm_pic.a(e_lgammal.pico) vs. libm_pic.a(s_sincosl.pico)).
# Fix: smazat korumpovany e_lgammal.pico — build ho znovu kompiluje
# (zdroj e_lgammal.c je OK, BZ ho overila; .pico pravidlo prida -fPIC)
# a archivy se delaji vzdy po rm -f (cerstve). Overit e_lgammal.o
# (T _lgammal, U _lgammal_r, BEZ _sincosl; pripadna rekompilace pres
# prikaz z logu), e_lgammal_r.pico (T _lgammal_r) a census 12 wrapper
# .pico — kazdy musi obsahovat vlastni symbol. Idempotentni.
# Zdrojova vada v davce BZ je opravena v canvasu (wrapper cyklus pise do
# /tmp/bz-wrap.o) — pokud byste davku BZ znovu spousteli, pouzijte
# aktualni canvas, nikoli drive ulozeny skript.
set -u

TREE=/usr/home/cerluk/Projekty/minix3
LOG=$TREE/nbsd-upgrade.log.build
OBJDIR=$TREE/../obj/lib/libm
FAIL=0

CMD=$(grep -m1 -E 'clang.* -c .*e_lgammal\.c' "$LOG" 2>/dev/null || true)
if [ -n "$CMD" ]; then
    CCPATH=$(echo "$CMD" | awk '{ print $1 }')
    NM=$(dirname "$CCPATH")/i586-elf32-minix-nm
else
    NM=$TREE/../obj/tooldir.FreeBSD-15.2-STABLE-amd64/bin/i586-elf32-minix-nm
fi
if [ ! -x "$NM" ]; then
    echo "FAIL: nm nenalezen ($NM)"
    FAIL=$((FAIL+1))
fi

symcnt() {
    if [ -x "$NM" ] && [ -f "$1" ]; then
        "$NM" "$1" 2>/dev/null | grep -cE "$2" || true
    else
        echo 0
    fi
}

echo "=== 1. diag: e_lgammal.pico pred opravou ==="
PICO=$OBJDIR/e_lgammal.pico
if [ -f "$PICO" ]; then
    ls -l "$PICO"
    n_sc=$(symcnt "$PICO" 'T[[:space:]]+_sincosl')
    n_lg=$(symcnt "$PICO" 'T[[:space:]]+_lgammal')
    echo "    nm: T _sincosl: $n_sc, T _lgammal: $n_lg"
    if [ "$n_sc" -ge 1 ] && [ "$n_lg" -eq 0 ]; then
        echo "    POTVRZENA KORUPCE (obsah = kod s_sincosl.c)"
    elif [ "$n_lg" -ge 1 ] && [ "$n_sc" -eq 0 ]; then
        echo "    obsah OK (e_lgammal) — mazani netreba"
    else
        echo "    POZOR: necekany obsah — nm head:"
        "$NM" "$PICO" 2>/dev/null | head -10 | sed 's/^/      /'
    fi
else
    echo "    e_lgammal.pico neexistuje (jiz smazano nebo jeste nebuildeno)"
fi

echo "=== 2. fix: mazani korumpovaneho objektu ==="
if [ -f "$PICO" ]; then
    n_sc=$(symcnt "$PICO" 'T[[:space:]]+_sincosl')
    n_lg=$(symcnt "$PICO" 'T[[:space:]]+_lgammal')
    if [ "$n_sc" -ge 1 ] && [ "$n_lg" -eq 0 ]; then
        rm -f "$PICO"
        echo "    smazano: e_lgammal.pico (dalsi build ho znovu kompiluje a archivoval)"
    else
        echo "    zachovano (obsah nevypada korumpovane)"
    fi
else
    echo "    nic k mazani"
fi

echo "=== 3. overeni e_lgammal.o ==="
OBJ=$OBJDIR/e_lgammal.o
if [ ! -f "$OBJ" ]; then
    echo "    e_lgammal.o neexistuje — rekompilace pres prikaz z logu"
    if [ -n "$CMD" ]; then
        mkdir -p "$OBJDIR"
        rm -f "$OBJ"
        ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/cb-obj.log 2>&1
        rc=$?
        n_err=$(grep -c 'error:' /tmp/cb-obj.log || true)
        echo "    rc=$rc, chyby: $n_err (0/0)"
        if [ "$rc" -ne 0 ] || [ "$n_err" -ne 0 ]; then
            echo "    FAIL: rekompilace e_lgammal.o"
            FAIL=$((FAIL+1))
            sed -n '1,8p' /tmp/cb-obj.log | sed 's/^/      /'
        fi
    else
        echo "    FAIL: compile prikaz e_lgammal.c v logu nenalezen"
        FAIL=$((FAIL+1))
    fi
fi
if [ -f "$OBJ" ]; then
    n_lg=$(symcnt "$OBJ" 'T[[:space:]]+_lgammal')
    n_ur=$(symcnt "$OBJ" 'U[[:space:]]+_lgammal_r')
    n_sc=$(symcnt "$OBJ" 'T[[:space:]]+_sincosl')
    echo "    nm e_lgammal.o: T _lgammal: $n_lg (>=1), U _lgammal_r: $n_ur (>=1), T _sincosl: $n_sc (0)"
    if [ "$n_lg" -ge 1 ] && [ "$n_ur" -ge 1 ] && [ "$n_sc" -eq 0 ]; then
        :
    else
        echo "    FAIL: e_lgammal.o obsah"
        FAIL=$((FAIL+1))
    fi
fi

echo "=== 4. overeni e_lgammal_r.pico + census 12 wrapper .pico ==="
RPICO=$OBJDIR/e_lgammal_r.pico
if [ -f "$RPICO" ]; then
    n_lr=$(symcnt "$RPICO" '(T|W)[[:space:]]+_lgammal_r')
    n_sc=$(symcnt "$RPICO" 'T[[:space:]]+_sincosl')
    echo "    e_lgammal_r.pico: T/W _lgammal_r: $n_lr (>=1), T _sincosl: $n_sc (0)"
    if [ "$n_lr" -ge 1 ] && [ "$n_sc" -eq 0 ]; then
        :
    else
        echo "    FAIL: e_lgammal_r.pico obsah"
        FAIL=$((FAIL+1))
    fi
else
    echo "    e_lgammal_r.pico neexistuje (build ho vytvori) — OK"
fi
echo "--- census 12 wrapper .pico (kazdy vlastni symbol) ---"
for f in s_sinpi s_sinpif s_sinpil s_cospi s_cospif s_cospil s_tanpi s_tanpif s_tanpil s_sincos s_sincosf s_sincosl; do
    sym=${f#s_}
    W=$OBJDIR/$f.pico
    if [ -f "$W" ]; then
        n_own=0
        if "$NM" "$W" 2>/dev/null | grep -qE "(T|W)[[:space:]]+_?$sym\$"; then
            n_own=1
        fi
        echo "    $f.pico: vlastni symbol _$sym: $n_own (>=1)"
        if [ "$n_own" -ge 1 ]; then
            :
        else
            echo "    FAIL: $f.pico bez vlastniho symbolu (korupce?)"
            FAIL=$((FAIL+1))
        fi
    else
        echo "    $f.pico: zatim nebuilden (build ho vytvori) — OK"
    fi
done

echo "=== 5. sanity (poslat cely vystup) ==="
echo "--- objdir soubory e_lgammal/s_sincosl ---"
ls -l "$OBJDIR" 2>/dev/null | grep -E 'e_lgammal|s_sincos' || true

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
