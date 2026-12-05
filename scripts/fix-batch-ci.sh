#!/bin/sh
# davka CI: build po CH dospel v libwrap az k LINKU libwrap.so.1.0:
# i586-elf32-minix-ld: cannot find -lblocklist (r. 14463 logu)
# → clang: linker command failed → dependall-libwrap → do-lib fail.
# PRICINA: hosti lib/libwrap/Makefile (netbsd-11, r. 17) ma LDADD+=-lblocklist;
# libblocklist v MINIX stromu/destdir neexistuje. Upstream Makefile ji linkuje,
# protoze hosts_access.c v1.24 vola blocklist_* — ale na MINIXu jsou od davky
# CH vsechna volani presmerovana na no-op stub, takze v libwrap objektech
# ZADNE blocklist symboly nejsou → -lblocklist lze bezpecne odebrat.
# FIX: odstranit radek LDADD+=-lblocklist (a pojistne i DPADD+=*LIBBLOCKLIST*)
# z lib/libwrap/Makefile. Zaloha .pre-ci, idempotentni (grep blocklist == 0).
# Test: link prikaz z logu (grep -m1 'soname,libwrap.so.1'); baseline s
# -lblocklist → ocekavan rc=1 + "cannot find -lblocklist"; final s upravenym
# CMD (bez -lblocklist) → rc=0, libwrap.so.1.0 vznikne, nm T hosts_access >=1.
set -u

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
P=$TREE/lib/libwrap/Makefile
OBJDIR=$TREE/../obj/lib/libwrap
FAIL=0

echo "=== 1. pre-test: diag + baseline (link prikaz z logu) ==="
if [ ! -f "$P" ]; then
    echo "FAIL: nenalezen: $P"
    FAIL=$((FAIL+1))
fi
CMD=$(grep -m1 'soname,libwrap\.so\.1' "$LOG" 2>/dev/null || true)
if [ -z "$CMD" ]; then
    echo "FAIL: link prikaz libwrap.so.1.0 v logu nenalezen"
    FAIL=$((FAIL+1))
else
    echo "--- link prikaz (zkraceny) ---"
    echo "$CMD" | head -c 200
    echo " ..."
fi

if [ -f "$P" ]; then
    n_bl=$(grep -c 'blocklist' "$P" 2>/dev/null || true)
    echo "    Makefile blocklist radky: $n_bl (pred fixem 1-2 ocekavano)"
    grep -n 'blocklist' "$P" 2>/dev/null | sed 's/^/      /'
fi

already=0
if [ -f "$P" ] && [ "$(grep -c 'blocklist' "$P" 2>/dev/null || true)" -eq 0 ]; then
    already=1
fi

if [ "$already" -eq 1 ]; then
    echo "--- baseline preskocen (Makefile jiz opraveno) ---"
elif [ -n "$CMD" ] && [ -f "$P" ]; then
    mkdir -p "$OBJDIR"
    echo "--- baseline link libwrap.so.1.0 (BEZ fixu; fail ocekavan) ---"
    rm -f "$OBJDIR/libwrap.so.1.0"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/ci-base.log 2>&1
    rc=$?
    n_cf=$(grep -c "cannot find -lblocklist" /tmp/ci-base.log || true)
    echo "    rc=$rc (1 ocekavano), cannot find -lblocklist: $n_cf (>=1)"
    if [ "$rc" -ne 0 ] && [ "$n_cf" -ge 1 ]; then
        sed -n '1,4p' /tmp/ci-base.log | sed 's/^/      /'
    else
        echo "    FAIL: baseline link libwrap"
        FAIL=$((FAIL+1))
        sed -n '1,10p' /tmp/ci-base.log | sed 's/^/      /'
    fi
fi

echo "=== 2. fix: odstranit LDADD+=-lblocklist (+DPADD LIBBLOCKLIST) z Makefile ==="
if [ -f "$P" ] && [ ! -f "$P.pre-ci" ]; then
    cp "$P" "$P.pre-ci"
    echo "    zaloha: Makefile.pre-ci"
fi
if [ -f "$P" ]; then
    if [ "$already" -eq 1 ]; then
        echo "    Makefile: blocklist jiz odstraneno (idempotence)"
    else
        sed -e '/^LDADD+=-lblocklist$/d' -e '/^DPADD+=.*LIBBLOCKLIST/d' "$P" > "$P.tmp" && mv "$P.tmp" "$P"
        echo "    Makefile: blocklist radky odstraneny"
    fi
fi
if [ -f "$P" ]; then
    n_bl=$(grep -c 'blocklist' "$P" 2>/dev/null || true)
    echo "    kontrola: blocklist v Makefile: $n_bl (0)"
    if [ "$n_bl" -ne 0 ]; then
        echo "    FAIL: po fixu zustava blocklist v Makefile"
        FAIL=$((FAIL+1))
        grep -n 'blocklist' "$P" | sed 's/^/      /'
    fi
fi

echo "=== 3. finalni test + aserce ==="
if [ -n "$CMD" ] && [ -f "$P" ]; then
    CMD2=$(echo "$CMD" | sed 's/ -lblocklist//g')
    rm -f "$OBJDIR/libwrap.so.1.0"
    ( cd "$OBJDIR" && eval "$CMD2" ) > /tmp/ci-fin.log 2>&1
    rc=$?
    n_err=$(grep -c 'error:' /tmp/ci-fin.log || true)
    n_cf=$(grep -c "cannot find" /tmp/ci-fin.log || true)
    echo "    final link libwrap.so.1.0: rc=$rc, chyby: $n_err, cannot find: $n_cf (0/0/0)"
    if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ] && [ "$n_cf" -eq 0 ] && [ -f "$OBJDIR/libwrap.so.1.0" ]; then
        :
    else
        echo "    FAIL: final link libwrap"
        FAIL=$((FAIL+1))
        sed -n '1,12p' /tmp/ci-fin.log | sed 's/^/      /'
    fi
    if [ -f "$OBJDIR/libwrap.so.1.0" ]; then
        NM=$TREE/../obj/tooldir.FreeBSD-15.2-STABLE-amd64/bin/i586-elf32-minix-nm
        if [ -x "$NM" ]; then
            echo "    nm libwrap.so.1.0 (hosts_access radky):"
            "$NM" "$OBJDIR/libwrap.so.1.0" 2>/dev/null | grep 'hosts_access' | sed 's/^/      /'
            n_t=$("$NM" "$OBJDIR/libwrap.so.1.0" 2>/dev/null | grep -cE 'T[[:space:]]+hosts_access$' || true)
            n_b=$("$NM" "$OBJDIR/libwrap.so.1.0" 2>/dev/null | grep -c 'blocklist' || true)
            echo "    nm: T hosts_access: $n_t (>=1), blocklist symbolu: $n_b (0)"
            if [ "$n_t" -ge 1 ] && [ "$n_b" -eq 0 ]; then
                :
            else
                echo "    FAIL: nm aserce libwrap.so.1.0"
                FAIL=$((FAIL+1))
            fi
        else
            echo "    POZOR: nm nenalezen ($NM)"
        fi
    fi
fi

echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- diff Makefile proti zaloze .pre-ci ---"
if [ -f "$P.pre-ci" ]; then
    diff -u "$P.pre-ci" "$P" 2>/dev/null || true
fi
echo "--- Makefile cely (kontext) ---"
cat "$P" 2>/dev/null | head -40

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
