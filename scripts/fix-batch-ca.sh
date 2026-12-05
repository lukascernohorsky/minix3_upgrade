#!/bin/sh
# davka CA: libm src/s_ilogbl.c — stub "#define feraiseexcept(a)" koliduje
# s remapem z namespace.h. Soubor includuje namespace.h (r.35), ktery od
# netbsd-11 (v1.24, 2024 riastradh) obsahuje "#define feraiseexcept
# _feraiseexcept"; na r.42 pak "#define feraiseexcept(a)" predefinovava
# objektove makro funkcim → -Werror,-Wmacro-redefined → s_ilogbl.pico
# Error code 1 → do-lib fail. Chyba: s_ilogbl.c:42:9 'feraiseexcept'
# macro redefined.
# Upstream netbsd-11 to resi tak, ze novy include/fenv.h definuje
# __HAVE_FENV (vetev "#else / # define __HAVE_FENV / #include
# <machine/fenv.h>"), takze se vetev #ifndef __HAVE_FENV v s_ilogbl.c
# vubec neaktivuje. Hosti stary include/fenv.h (v1.13, 2014) __HAVE_FENV
# nedefinuje — proto kolidace. Wholesale upgrade fenv.h odlozen (stejna
# zasada jako u math.h/stdlib.h) — minimalni per-file fix:
# pred stub vlozit guard "#ifdef feraiseexcept / #undef feraiseexcept /
# #endif". Stub tim vyhraje, volani feraiseexcept(FE_INVALID) se
# erasuji — puvodni MINIX sémantika, zadna link zavyslost na fenv.c.
# (Alternativa — nechat remap vyhrat a volat realni _feraiseexpect —
# by take sla, fenv.c se do libm na i386 buildi, ale meni to chovani.)
# s_ilogb.c a s_ilogbf.c maji tentyz stub, ALE namespace.h neincluduji,
# proto makro remap nemaji a kompilace prosla — fix netreba (census ve
# vystupu). Idempotentni (marker "#undef feraiseexcept"), zaloha .pre-ca.
set -u

TREE=/usr/home/cerluk/Projekty/minix3
LOG=$TREE/nbsd-upgrade.log.build
F=$TREE/lib/libm/src/s_ilogbl.c
OBJDIR=$TREE/../obj/lib/libm
FAIL=0

echo "=== 1. pre-test: diag + baseline (prikaz z logu) ==="
if [ ! -f "$F" ]; then
    echo "FAIL: nenalezen: $F"
    FAIL=$((FAIL+1))
fi
CMD=$(grep -m1 -E 'clang.* -c .*s_ilogbl\.c' "$LOG" 2>/dev/null || true)
if [ -z "$CMD" ]; then
    echo "FAIL: compile prikaz s_ilogbl.c v logu nenalezen"
    FAIL=$((FAIL+1))
else
    CCPATH=$(echo "$CMD" | awk '{ print $1 }')
    TOOLDIR=$(dirname "$CCPATH")
    NM=$TOOLDIR/i586-elf32-minix-nm
    CMD=$(echo "$CMD" | sed 's/[^ ]*implicit-int-float-conversion[^ ]*//g')
    echo "--- -I flagy (resoluce fenv.h/namespace.h) ---"
    echo "$CMD" | tr ' ' '\n' | grep -E '^-I' | head -10
fi

patched=0
if [ -f "$F" ]; then
    patched=$(grep -c '#undef feraiseexcept' "$F" 2>/dev/null || true)
fi
if [ "$patched" -gt 0 ]; then
    echo "--- baseline preskocen (s_ilogbl.c jiz opraven) ---"
elif [ -n "$CMD" ] && [ -f "$F" ]; then
    mkdir -p "$OBJDIR"
    echo "--- baseline s_ilogbl.c (BEZ fixu; fail ocekavan) ---"
    rm -f "$OBJDIR/s_ilogbl.o" "$OBJDIR/s_ilogbl.pico"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/ca-base.log 2>&1
    rc=$?
    n_redef=$(grep -c 'macro redefined' /tmp/ca-base.log || true)
    echo "    rc=$rc (1 ocekavano), macro redefined: $n_redef (>=1)"
    grep -E 'note: previous definition' /tmp/ca-base.log | sed 's/^/      /'
    if [ "$rc" -eq 1 ] && [ "$n_redef" -ge 1 ]; then
        sed -n '1,6p' /tmp/ca-base.log | sed 's/^/      /'
    else
        echo "    FAIL: baseline s_ilogbl"
        FAIL=$((FAIL+1))
        sed -n '1,10p' /tmp/ca-base.log | sed 's/^/      /'
    fi
fi

echo "=== 2. fix: s_ilogbl.c guard pred stub ==="
if [ -f "$F" ] && [ ! -f "$F.pre-ca" ]; then
    cp "$F" "$F.pre-ca"
    echo "    zaloha: s_ilogbl.c.pre-ca"
fi
if [ -f "$F" ]; then
    if grep -q '#undef feraiseexcept' "$F"; then
        echo "    s_ilogbl.c: guard jiz pritomny (idempotence)"
    else
        awk '$0 == "#define feraiseexcept(a)" && !ins {
            print "#ifdef feraiseexcept"
            print "#undef feraiseexcept"
            print "#endif"
            print $0
            ins=1
            next
        }
        { print }' "$F" > "$F.tmp" && mv "$F.tmp" "$F"
        echo "    s_ilogbl.c: guard vlozen pred stub"
    fi
fi
if [ -f "$F" ]; then
    n_guard=$(grep -c '#undef feraiseexcept' "$F" 2>/dev/null || true)
    n_stub=$(grep -c '^#define feraiseexcept(a)$' "$F" 2>/dev/null || true)
    echo "    kontrola: guard: $n_guard (1), stub: $n_stub (1)"
    if [ "$n_guard" -ge 1 ] && [ "$n_stub" -ge 1 ]; then
        :
    else
        echo "    FAIL: vlozeni guardu selhalo"
        FAIL=$((FAIL+1))
    fi
fi

echo "=== 3. finalni test + aserce ==="
if [ -n "$CMD" ] && [ -f "$F" ]; then
    rm -f "$OBJDIR/s_ilogbl.o" "$OBJDIR/s_ilogbl.pico"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/ca-fin.log 2>&1
    rc=$?
    n_err=$(grep -c 'error:' /tmp/ca-fin.log || true)
    n_war=$(grep -c 'warning:' /tmp/ca-fin.log || true)
    echo "    final s_ilogbl.c: rc=$rc, chyby: $n_err, varoveni: $n_war (0/0/0)"
    if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ] && [ "$n_war" -eq 0 ]; then
        :
    else
        echo "    FAIL: final s_ilogbl"
        FAIL=$((FAIL+1))
        sed -n '1,12p' /tmp/ca-fin.log | sed 's/^/      /'
    fi
    OBJF=""
    if [ -f "$OBJDIR/s_ilogbl.o" ]; then OBJF=$OBJDIR/s_ilogbl.o; fi
    if [ -z "$OBJF" ] && [ -f "$OBJDIR/s_ilogbl.pico" ]; then OBJF=$OBJDIR/s_ilogbl.pico; fi
    if [ -n "$OBJF" ]; then
        if [ -n "$NM" ] && [ -x "$NM" ]; then
            echo "    nm $(basename "$OBJF") (ilogb/feraiseexcept radky):"
            "$NM" "$OBJF" 2>/dev/null | grep -E 'ilogb|feraiseexcept' | sed 's/^/      /'
            n_t=$("$NM" "$OBJF" 2>/dev/null | grep -cE '(T|W)[[:space:]]+ilogbl' || true)
            n_u=$("$NM" "$OBJF" 2>/dev/null | grep -cE 'U[[:space:]]+_?feraiseexcept' || true)
            echo "    nm: T/W ilogbl: $n_t (>=1), U _feraiseexcept: $n_u (0 = stub aktivni; jen informational)"
            if [ "$n_t" -ge 1 ]; then
                :
            else
                echo "    FAIL: nm definice ilogbl"
                FAIL=$((FAIL+1))
            fi
        else
            echo "    POZOR: nm nenalezen ($NM)"
        fi
    else
        echo "    POZOR: vystupni objekt s_ilogbl.o/.pico v objdir nenalezen (rc=0 — kompilace prosla)"
    fi
fi

echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- s_ilogbl.c: upraveny blok ---"
grep -n -B1 -A5 'ifndef __HAVE_FENV' "$F" 2>/dev/null | head -12
echo "--- diff proti zaloze .pre-ca ---"
if [ -f "$F.pre-ca" ]; then
    diff -u "$F.pre-ca" "$F" 2>/dev/null || true
fi
echo "--- census: dalsi libm src soubory se stubem feraiseexcept ---"
for f in "$TREE"/lib/libm/src/*.c; do
    if [ -f "$f" ] && grep -q '^#define feraiseexcept(a)$' "$f" 2>/dev/null; then
        if grep -q 'namespace.h' "$f" 2>/dev/null; then
            echo "    $(basename "$f"): stub + namespace.h (riziko — sledovat)"
        else
            echo "    $(basename "$f"): stub bez namespace.h (OK)"
        fi
    fi
done

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
