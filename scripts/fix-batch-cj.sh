#!/bin/sh
# davka CJ: build po CI prosel libwrap (i librmt/libtelnet/libterminfo/libutil),
# padl v dependall-libz: nbmake[5]: don't know how to make gzclose.c. Stop.
# PRICINA: netbsd-11 lib/libz/Makefile v1.28 nebuildi lokalni soubory —
# ZLIBDIR=${NETBSDSRCDIR}/common/dist/zlib, .PATH: ${ZLIBDIR}, SRCS zahrnuje
# gzwrite.c gzlib.c gzread.c gzclose.c (zlib 1.2.4+, 2011) + INCS zconf.h
# zlib.h. Stromovy common/dist/zlib je stary MINIX-era import (zlib 1.2.3
# era, gz* soubory implementoval gzio.c) — nove gz* soubory nemá.
# FIX (minimální, aditivní): doplnit z worktree nbsd-11
# (~/Projekty/nbsd-11/common/dist/zlib) VSECHNY .c/.h soubory, ktere ve
# stromovem common/dist/zlib CHYBI (gzclose.c gzlib.c gzread.c gzwrite.c
# gzguts.h prip. dalsi). Existujici soubory se NEPREPISUJI (minimální zásah);
# diff report existujících vs worktree jen jako informace. Pojistka: kdyby
# existujici stromovy soubor obsahoval __minix/__MINIX, diff report to ukaze
# (necpe se, takze zadne MINIX mody se neztrati).
# Aserce: vsechny .c soubory ze SRCS bloku hostiho Makefile existuji v
# common/dist/zlib; syntax check novych gz*.c pres tooldir clang
# (--sysroot destdir, -I distdir). Build pak potvrdi pres GUI.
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
else
    echo "--- hosti Makefile: ZLIBDIR/.PATH/SRCS ---"
    grep -n 'ZLIBDIR\|^\.PATH\|^SRCS' "$P" | sed 's/^/      /'
fi
if [ ! -d "$W" ]; then
    echo "FAIL: worktree adresar nenalezen: $W"
    FAIL=$((FAIL+1))
fi
if [ ! -d "$D" ]; then
    echo "FAIL: stromovy adresar nenalezen: $D"
    FAIL=$((FAIL+1))
fi

missing=""
if [ -d "$W" ] && [ -d "$D" ]; then
    echo "--- soubory v worktree, ktere ve stromu CHYBI ---"
    for f in "$W"/*.c "$W"/*.h; do
        [ -f "$f" ] || continue
        b=$(basename "$f")
        if [ ! -f "$D/$b" ]; then
            echo "      MISSING: $b"
            missing="$missing $b"
        fi
    done
    n_missing=$(echo $missing | wc -w | tr -d ' ')
    echo "    chybí: $n_missing souboru (>=1 ocekavano, gzclose.c mezi nimi)"
    if [ "$n_missing" -lt 1 ]; then
        echo "    (zadne chybejici — jiz doplneno? idempotence cesta)"
    fi
    case "$missing" in
    *gzclose.c*) : ;;
    *) echo "    POZOR: gzclose.c mezi chybejicimi neni — overit variantu Makefile" ;;
    esac
    echo "--- existujici soubory, ktere se lisi od worktree (informace, NEPREPISOVAT) ---"
    for f in "$W"/*.c "$W"/*.h; do
        [ -f "$f" ] || continue
        b=$(basename "$f")
        if [ -f "$D/$b" ]; then
            if ! diff -q "$D/$b" "$f" >/dev/null 2>&1; then
                m=$(grep -c '__minix\|__MINIX' "$D/$b" 2>/dev/null || true)
                echo "      DIFF: $b (starý obsahuje __minix: $m)"
            fi
        fi
    done
fi

echo "=== 2. fix: cp chybejicich .c/.h z worktree do common/dist/zlib ==="
if [ -d "$W" ] && [ -d "$D" ]; then
    for f in "$W"/*.c "$W"/*.h; do
        [ -f "$f" ] || continue
        b=$(basename "$f")
        if [ ! -f "$D/$b" ]; then
            cp "$f" "$D/$b"
            echo "    cp: $b"
        fi
    done
    n_after=0
    for f in "$W"/*.c "$W"/*.h; do
        [ -f "$f" ] || continue
        b=$(basename "$f")
        [ -f "$D/$b" ] || n_after=$((n_after+1))
    done
    echo "    kontrola: po fixu stale chybi: $n_after (0)"
    if [ "$n_after" -ne 0 ]; then
        echo "    FAIL: cp neprobehl kompletne"
        FAIL=$((FAIL+1))
    fi
fi

echo "=== 3. finalni test + aserce ==="
if [ -f "$P" ] && [ -d "$D" ]; then
    srcs=$(awk '/^SRCS=/{f=1} f{print} f&&/[^\\]$/{f=0}' "$P" | grep -oE '[A-Za-z0-9_]+\.c' | sort -u)
    n_ok=0
    n_bad=0
    for s in $srcs; do
        if [ -f "$D/$s" ]; then
            n_ok=$((n_ok+1))
        else
            echo "    FAIL: SRCS soubor chybi: $s"
            n_bad=$((n_bad+1))
        fi
    done
    echo "    SRCS souboru: $((n_ok+n_bad)), existuje: $n_ok, chybi: $n_bad (0)"
    if [ "$n_bad" -ne 0 ]; then
        FAIL=$((FAIL+1))
    fi
    if [ -x "$CC" ]; then
        echo "--- syntax check novych gz*.c (ocekavan rc=0) ---"
        ( cd "$D" && "$CC" --sysroot="$DEST" -fsyntax-only -I. gzclose.c gzlib.c gzread.c gzwrite.c ) > /tmp/cj-syn.log 2>&1
        rc=$?
        n_err=$(grep -c 'error:' /tmp/cj-syn.log || true)
        n_war=$(grep -c 'warning:' /tmp/cj-syn.log || true)
        echo "    syntax gz*: rc=$rc, chyby: $n_err, varoveni: $n_war"
        if [ "$rc" -ne 0 ] || [ "$n_err" -ne 0 ]; then
            echo "    FAIL: syntax check gz*"
            FAIL=$((FAIL+1))
            sed -n '1,12p' /tmp/cj-syn.log | sed 's/^/      /'
        else
            [ "$n_war" -gt 0 ] && sed -n '1,6p' /tmp/cj-syn.log | sed 's/^/      /'
        fi
    else
        echo "    POZOR: clang nenalezen ($CC) — syntax check preskocen"
    fi
    echo "--- verze zlib ve stromu (informace) ---"
    grep -m1 'ZLIB_VERSION' "$D/zlib.h" 2>/dev/null | sed 's/^/      /'
    grep -m1 'ZLIB_VERSION' "$W/zlib.h" 2>/dev/null | sed 's/^/      /'
fi

echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- nové soubory v common/dist/zlib (gz*) ---"
ls -la "$D" 2>/dev/null | grep -E 'gz' | sed 's/^/      /'
echo "--- census: kdo jeste odkazuje common/dist/zlib (informace) ---"
census=$(find "$TREE/lib" "$TREE/tools" "$TREE/common" -name Makefile -o -name '*.mk' 2>/dev/null | xargs grep -l 'common/dist/zlib' 2>/dev/null | head -10)
echo "$census" | sed 's/^/      /'

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
