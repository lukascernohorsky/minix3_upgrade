#!/bin/sh
# davka CD: lib/libpuffs/puffs.h (v1.130) pouziva typ __register_t
# (ops puffs_node_pathconf, r. 231; dale makro PUFFSOP_PROTOS →
# hlasky na r. 231 a 442). puffs.h includuje <sys/types.h> →
# <machine/types.h>. Hosti sys/arch/i386/include/types.h je v1.83
# (2015) a __register_t NEMA (jen 'typedef int register_t;');
# netbsd-11 v1.95 (2025) ho ma unconditional. Chyby: puffs.h:231:27
# + puffs.h:442:1 unknown type name '__register_t' →
# creds/callcontext/inode/link .pico Error code 1 → do-lib fail.
# Fix: aditivni typedef do sys/arch/i386/include/types.h (shodne
# s upstreamem v1.95) + kopie do destdir/usr/include/machine/types.h
# (sysroot). Idempotentni (marker __register_t), zalohy .pre-cd.
# Pozn. (po prvnim provozu na hostu): final kompilace ma 4 varoveni
# -Wvisibility 'struct puffs_statvfs' (puffs.h:171/442/568). Upstream
# netbsd-11 puffs.h v1.130 je totozny a forward deklaraci NEMA take —
# varovani je upstremove, neni fatalni (rc=0), nijak se neresi.
# Aserce final je proto rc=0 + 0 chyb (varovani jen hlasi).
set -u

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
H=$TREE/sys/arch/i386/include/types.h
DH=$DEST/usr/include/machine/types.h
OBJDIR=$TREE/../obj/lib/libpuffs
FAIL=0

echo "=== 1. pre-test: diag + baseline (prikaz z logu) ==="
if [ ! -f "$H" ]; then
    echo "FAIL: nenalezen: $H"
    FAIL=$((FAIL+1))
fi
CMD=$(grep -m1 -E 'clang.* -c .*creds\.c' "$LOG" 2>/dev/null || true)
if [ -z "$CMD" ]; then
    echo "FAIL: compile prikaz creds.c v logu nenalezen"
    FAIL=$((FAIL+1))
else
    CCPATH=$(echo "$CMD" | awk '{ print $1 }')
    TOOLDIR=$(dirname "$CCPATH")
    NM=$TOOLDIR/i586-elf32-minix-nm
    CMD=$(echo "$CMD" | sed 's/[^ ]*implicit-int-float-conversion[^ ]*//g')
    echo "--- -I/sysroot flagy (resoluce machine/types.h) ---"
    echo "$CMD" | tr ' ' '\n' | grep -E '^-I|sysroot' | head -10
fi

patched=0
if [ -f "$H" ]; then
    patched=$(grep -c '__register_t' "$H" 2>/dev/null || true)
fi
if [ "$patched" -gt 0 ]; then
    echo "--- baseline preskocen (types.h jiz opraveno) ---"
elif [ -n "$CMD" ] && [ -f "$H" ]; then
    mkdir -p "$OBJDIR"
    echo "--- baseline creds.c (BEZ fixu; fail ocekavan) ---"
    rm -f "$OBJDIR/creds.o" "$OBJDIR/creds.pico"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/cd-base.log 2>&1
    rc=$?
    n_unk=$(grep -c "unknown type name .__register_t" /tmp/cd-base.log || true)
    echo "    rc=$rc (1 ocekavano), unknown type __register_t: $n_unk (>=1)"
    if [ "$rc" -eq 1 ] && [ "$n_unk" -ge 1 ]; then
        sed -n '1,6p' /tmp/cd-base.log | sed 's/^/      /'
    else
        echo "    FAIL: baseline creds"
        FAIL=$((FAIL+1))
        sed -n '1,10p' /tmp/cd-base.log | sed 's/^/      /'
    fi
fi

echo "=== 2. fix: types.h aditivni typedef ==="
if [ -f "$H" ] && [ ! -f "$H.pre-cd" ]; then
    cp "$H" "$H.pre-cd"
    echo "    zaloha: types.h.pre-cd"
fi
if [ -f "$H" ]; then
    if grep -q '__register_t' "$H"; then
        echo "    types.h: typedef jiz pritomny (idempotence)"
    else
        awk '{
    print
}
$0 ~ /^#include <machine\/int_types.h>$/ && !ins {
    print "/*"
    print " * MINIX3: netbsd-11 i386 types.h (v1.95, 2025) pridal"
    print " * typedef __register_t; stary header (v1.83, 2015) ho"
    print " * nema, ale lib/libpuffs/puffs.h (v1.130) ho pouziva"
    print " * → unknown type name '"'"'__register_t'"'"'."
    print " */"
    print "typedef int\t\t__register_t;"
    print ""
    ins=1
}' "$H" > "$H.tmp" && mv "$H.tmp" "$H"
        echo "    types.h: typedef vlozen za #include <machine/int_types.h>"
    fi
fi
if [ -f "$H" ]; then
    n_td=$(grep -c '^typedef.*__register_t' "$H" 2>/dev/null || true)
    echo "    kontrola: typedef __register_t: $n_td (1)"
    if [ "$n_td" -ge 1 ]; then
        :
    else
        echo "    FAIL: vlozeni do types.h selhalo (anchor int_types.h nenalezen?)"
        FAIL=$((FAIL+1))
    fi
fi
if [ -f "$H" ]; then
    mkdir -p "$(dirname "$DH")"
    if [ -f "$DH" ] && [ ! -f "$DH.pre-cd" ]; then
        cp "$DH" "$DH.pre-cd"
    fi
    cp "$H" "$DH"
    echo "    kopie do destdir: usr/include/machine/types.h (zaloha .pre-cd)"
    if cmp -s "$H" "$DH"; then
        echo "    shoda strom vs destdir: OK"
    else
        echo "    FAIL: types.h v destdir se lisi"
        FAIL=$((FAIL+1))
    fi
fi

echo "=== 3. finalni test + aserce ==="
if [ -n "$CMD" ] && [ -f "$H" ]; then
    rm -f "$OBJDIR/creds.o" "$OBJDIR/creds.pico"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/cd-fin.log 2>&1
    rc=$?
    n_err=$(grep -c 'error:' /tmp/cd-fin.log || true)
    n_war=$(grep -c 'warning:' /tmp/cd-fin.log || true)
    n_vis=$(grep -c 'will not be visible outside of this function' /tmp/cd-fin.log || true)
    echo "    final creds.c: rc=$rc, chyby: $n_err (0), varoveni: $n_war (z toho -Wvisibility puffs_statvfs: $n_vis)"
    if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ]; then
        if [ "$n_war" -gt 0 ]; then
            echo "    POZOR: varoveni nejsou fatalni (rc=0); -Wvisibility 'struct puffs_statvfs' ma i upstream netbsd-11 puffs.h v1.130 (forward deklaraci nema) — nijak se neresi"
        fi
    else
        echo "    FAIL: final creds"
        FAIL=$((FAIL+1))
        sed -n '1,12p' /tmp/cd-fin.log | sed 's/^/      /'
    fi
    OBJF=""
    if [ -f "$OBJDIR/creds.o" ]; then OBJF=$OBJDIR/creds.o; fi
    if [ -z "$OBJF" ] && [ -f "$OBJDIR/creds.pico" ]; then OBJF=$OBJDIR/creds.pico; fi
    if [ -n "$OBJF" ]; then
        if [ -n "$NM" ] && [ -x "$NM" ]; then
            echo "    nm $(basename "$OBJF") (puffs radky):"
            "$NM" "$OBJF" 2>/dev/null | grep -E 'puffs' | sed 's/^/      /' | head -8
            n_sym=$("$NM" "$OBJF" 2>/dev/null | grep -c . || true)
            echo "    nm: celkem symbolu: $n_sym (>=1)"
            if [ "$n_sym" -ge 1 ]; then
                :
            else
                echo "    FAIL: nm nevrátil žádné symboly"
                FAIL=$((FAIL+1))
            fi
        else
            echo "    POZOR: nm nenalezen ($NM)"
        fi
    else
        echo "    POZOR: vystupni objekt creds.o/.pico v objdir nenalezen (rc=0 — kompilace prosla)"
    fi
fi

echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- types.h: vlozeny blok ---"
grep -n -B2 -A6 'MINIX3: netbsd-11 i386 types.h' "$H" 2>/dev/null | head -12
echo "--- diff types.h proti zaloze .pre-cd ---"
if [ -f "$H.pre-cd" ]; then
    diff -u "$H.pre-cd" "$H" 2>/dev/null || true
fi
echo "--- census: dalsi uziti __register_t (lib, sbin, usr.sbin, sys/lib) ---"
census_files=$(find "$TREE/lib" "$TREE/sbin" "$TREE/usr.sbin" "$TREE/sys/lib" -type f \( -name '*.c' -o -name '*.h' \) ! -name '*.pre-*' 2>/dev/null)
if [ -n "$census_files" ]; then
    echo "$census_files" | xargs grep -l '__register_t' 2>/dev/null | head -10
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
