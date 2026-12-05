#!/bin/sh
# davka CK: navazuje na CJ (doplneny gzclose/gzlib/gzread/gzwrite/gzguts.h z
# worktree). Syntax check v CJ odhalil, ze MIX VERZI NEVYDRZI: nove gz* soubory
# (zlib 1.3.1) pouzivaji z_off64_t, ktery stary zconf.h/zlib.h (1.2.3) nedefinuje
# (66 chyb, napr. gzguts.h:142 unknown type name 'z_off64_t').
# Diff report CJ take ukazal: jediny soubor distu s MINIX modem je zutil.h
# (1 vyskyt __minix): stara MINIX uprava
#   #if (defined(__minix) || defined(__NetBSD__)) && (defined(_KERNEL) || defined(_STANDALONE))
#   #  include <lib/libkern/libkern.h>
# (netbsd-11 zutil.h v1.8, zlib 1.3.1, ma strukturu
#   #if defined(STDC) && !defined(Z_SOLO)
#   #  if defined(_KERNEL) || defined(_STANDALONE)
#   #    include <lib/libkern/libkern.h>
#   #  else ...)
# FIX: wholesale sync common/dist/zlib z worktree nbsd-11 (vsechny .c/.h,
# konzistentni 1.3.1), EXCEPT zutil.h, ktery se zkopiruje a re-aplikuje se
# MINIX mod: prvni vyskyt '#  if defined(_KERNEL) || defined(_STANDALONE)'
# (ten u libkern.h include) →
#   #  if (defined(__minix) || defined(__NetBSD__)) && (defined(_KERNEL) || defined(_STANDALONE))
# Pro userspace build (__minix bez _KERNEL) je chovani identicke — jde o
# zachovani MINIX guardu pro pripadny kernel build. Zalohy .pre-ck na
# prepisovane soubory. Idempotentni (ZLIB_VERSION 1.3.1 + __minix v zutil.h).
# Aserce: ZLIB_VERSION 1.3.1, zutil.h __minix >=1, SRCS existuji, syntax check
# vsech 15 SRCS rc=0 (z_off64_t resolvovano novym zconf.h/zlib.h).
set -u

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
WT=/usr/home/cerluk/Projekty/nbsd-11
P=$TREE/lib/libz/Makefile
D=$TREE/common/dist/zlib
W=$WT/common/dist/zlib
TOOLBIN=$TREE/../obj/tooldir.FreeBSD-15.2-STABLE-amd64/bin
CC=$TOOLBIN/i586-elf32-minix-clang
FAIL=0

echo "=== 1. pre-test: diag ==="
if [ ! -f "$P" ]; then
    echo "FAIL: nenalezen: $P"
    FAIL=$((FAIL+1))
fi
if [ ! -d "$W" ]; then
    echo "FAIL: worktree adresar nenalezen: $W"
    FAIL=$((FAIL+1))
fi
if [ ! -d "$D" ]; then
    echo "FAIL: stromovy adresar nenalezen: $D"
    FAIL=$((FAIL+1))
fi
cur_ver=$(grep -m1 'ZLIB_VERSION' "$D/zlib.h" 2>/dev/null || true)
new_ver=$(grep -m1 'ZLIB_VERSION' "$W/zlib.h" 2>/dev/null || true)
n_min=$(grep -c '__minix' "$D/zutil.h" 2>/dev/null || true)
echo "    strom ZLIB_VERSION: $cur_ver"
echo "    worktree ZLIB_VERSION: $new_ver"
echo "    strom zutil.h __minix vyskytu: $n_min (1 ocekavano pred syncem)"

already=0
case "$cur_ver" in
*1.3.1*)
    if [ "$n_min" -ge 1 ]; then already=1; fi
    ;;
esac

if [ "$already" -eq 0 ] && [ -d "$W" ] && [ -d "$D" ]; then
    echo "--- baseline syntax check gzlib.c (mix verzi; fail ocekavan) ---"
    if [ -x "$CC" ] && [ -f "$D/gzlib.c" ]; then
        ( cd "$D" && "$CC" --sysroot="$DEST" -fsyntax-only -I. gzlib.c ) > /tmp/ck-base.log 2>&1
        rc=$?
        n_z64=$(grep -c "z_off64_t" /tmp/ck-base.log || true)
        echo "    rc=$rc (1 ocekavano), z_off64_t chyby: $n_z64 (>=1)"
        if [ "$rc" -ne 0 ] && [ "$n_z64" -ge 1 ]; then
            sed -n '1,6p' /tmp/ck-base.log | sed 's/^/      /'
        else
            echo "    POZOR: baseline nepotvrdil mix-verzi fail (zlib jiz syncnuto?)"
        fi
    fi
fi

echo "=== 2. fix: wholesale sync common/dist/zlib z worktree + MINIX mod v zutil.h ==="
if [ -d "$W" ] && [ -d "$D" ]; then
    if [ "$already" -eq 1 ]; then
        echo "    jiz syncnuto (idempotence)"
    else
        for f in "$W"/*.c "$W"/*.h; do
            [ -f "$f" ] || continue
            b=$(basename "$f")
            if [ -f "$D/$b" ] && ! diff -q "$D/$b" "$f" >/dev/null 2>&1; then
                cp "$D/$b" "$D/$b.pre-ck"
            fi
            cp "$f" "$D/$b"
            echo "    cp: $b"
        done
        # re-aplikace MINIX modu do zutil.h (prvni _KERNEL vyskyt u libkern)
        if grep -q '__minix' "$D/zutil.h"; then
            echo "    zutil.h: __minix jiz pritomen (netreba)"
        else
            awk '{
    if (!done && $0 ~ /^#  if defined\(_KERNEL\) \|\| defined\(_STANDALONE\)$/) {
        print "#  if (defined(__minix) || defined(__NetBSD__)) && (defined(_KERNEL) || defined(_STANDALONE))"
        done = 1
        next
    }
    print
}' "$D/zutil.h" > "$D/zutil.h.tmp" && mv "$D/zutil.h.tmp" "$D/zutil.h"
            echo "    zutil.h: MINIX mod re-aplikovan"
        fi
    fi
fi
if [ -f "$D/zutil.h" ]; then
    n_min=$(grep -c '__minix' "$D/zutil.h" 2>/dev/null || true)
    kline=$(grep -n 'libkern' "$D/zutil.h" 2>/dev/null | head -1 || true)
    echo "    kontrola: zutil.h __minix: $n_min (>=1), libkern radka: $kline"
    if [ "$n_min" -lt 1 ]; then
        echo "    FAIL: zutil.h po fixu nema MINIX mod"
        FAIL=$((FAIL+1))
    fi
    n_ver=$(grep -c '1\.3\.1' "$D/zlib.h" 2>/dev/null || true)
    echo "    kontrola: zlib.h ZLIB_VERSION 1.3.1: $n_ver (>=1)"
    if [ "$n_ver" -lt 1 ]; then
        echo "    FAIL: zlib.h neni 1.3.1"
        FAIL=$((FAIL+1))
    fi
fi

echo "=== 3. finalni test + aserce ==="
if [ -f "$P" ] && [ -d "$D" ]; then
    srcs=$(awk '/^SRCS=/{f=1} f{print} f&&/[^\\]$/{f=0}' "$P" | grep -oE '[A-Za-z0-9_]+\.c' | sort -u)
    n_bad=0
    for s in $srcs; do
        if [ ! -f "$D/$s" ]; then
            echo "    FAIL: SRCS soubor chybi: $s"
            n_bad=$((n_bad+1))
        fi
    done
    echo "    SRCS souboru: $(echo $srcs | wc -w | tr -d ' '), chybi: $n_bad (0)"
    if [ "$n_bad" -ne 0 ]; then
        FAIL=$((FAIL+1))
    fi
    if [ -x "$CC" ]; then
        echo "--- syntax check vsech SRCS (ocekavan rc=0, 0 chyb) ---"
        args=""
        for s in $srcs; do
            args="$args $s"
        done
        ( cd "$D" && eval "\"$CC\" --sysroot=\"$DEST\" -fsyntax-only -I. $args" ) > /tmp/ck-syn.log 2>&1
        rc=$?
        n_err=$(grep -c 'error:' /tmp/ck-syn.log || true)
        n_war=$(grep -c 'warning:' /tmp/ck-syn.log || true)
        echo "    syntax SRCS: rc=$rc, chyby: $n_err, varoveni: $n_war"
        if [ "$rc" -ne 0 ] || [ "$n_err" -ne 0 ]; then
            echo "    FAIL: syntax check SRCS"
            FAIL=$((FAIL+1))
            sed -n '1,12p' /tmp/ck-syn.log | sed 's/^/      /'
        else
            [ "$n_war" -gt 0 ] && sed -n '1,8p' /tmp/ck-syn.log | sed 's/^/      /'
        fi
    else
        echo "    POZOR: clang nenalezen ($CC) — syntax check preskocen"
    fi
fi

echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- zutil.h: MINIX mod (kontext) ---"
grep -n -B2 -A4 '__minix' "$D/zutil.h" 2>/dev/null | head -12
echo "--- diff zutil.h proti worktree (ocekavan JEN __minix radek) ---"
diff -u "$W/zutil.h" "$D/zutil.h" 2>/dev/null || true
echo "--- zalohy .pre-ck ---"
ls "$D" | grep 'pre-ck' | sed 's/^/      /'
echo "--- verze zlib ve stromu ---"
grep -m1 'ZLIB_VERSION' "$D/zlib.h" 2>/dev/null | sed 's/^/      /'

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
