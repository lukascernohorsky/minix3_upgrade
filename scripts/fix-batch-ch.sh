#!/bin/sh
# davka CH: build po CG prosel libutil, padl v dependall-libwrap (depend krok):
# lib/libwrap/hosts_access.c:40:10 fatal error: 'blocklist.h' file not found
# → hosts_access.d Error code 1 → do-lib fail.
# Hosti hosts_access.c odpovida upstreamu netbsd-11 v1.24 (stejny SHA).
# Blocklist API (blocklistd) pribyl v novejsim NetBSD; hlavicka je
# external/bsd/blocklist/include/blocklist.h v1.4 (instalovana do
# /usr/include/blocklist.h) a funkce blocklist_open/blocklist_r/
# blocklist_sa_r jsou v knihovne libblocklist, kterou MINIX strom
# nema (upstream lib/libwrap/Makefile navic LDADD+=-lblocklist).
# Hosti soubor pouziva blocklist na 3 mistech: include (r. 40),
# cela staticka funkce pfilter_notify (r. 107-123) a dve volani
# pfilter_notify(request, BLOCKLIST_AUTH_FAIL) uvnitr hosts_access().
# Fix (minimalni, aditivni):
#   1) #include <blocklist.h> obalit do
#      #if !defined(__minix) / #else / #endif, pricemz #else vetev
#      definuje #define BLOCKLIST_AUTH_FAIL 1 (= upstream enum hodnota),
#      aby volani pfilter_notify zustala kompatibilni.
#   2) celou definici pfilter_notify obalit do
#      #if !defined(__minix) / #else no-op stub (void)request;(void)b; / #endif.
#      Volani pfilter_notify zustavaji nedotcena a volaji stub.
# Zaloha .pre-ch, idempotentni (kontrola radku pred include).
# Test: nbmkdep prikaz z logu (depend krok; compile prikaz pro
# hosts_access.c v logu neni, build padl na depend) + vlastni plna
# kompilace sestavena z mkdep flagu pro nm aserci. Zadna kopie do
# destdir (zdroj lib, ne hlavicka).
set -u

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
P=$TREE/lib/libwrap/hosts_access.c
OBJDIR=$TREE/../obj/lib/libwrap
FAIL=0

echo "=== 1. pre-test: diag + baseline (prikaz z logu) ==="
if [ ! -f "$P" ]; then
    echo "FAIL: nenalezen: $P"
    FAIL=$((FAIL+1))
fi
CMD=$(grep -m1 -E 'nbmkdep.*libwrap/hosts_access\.c' "$LOG" 2>/dev/null | sed 's/[^ ]*implicit-int-float-conversion[^ ]*//g' || true)
if [ -z "$CMD" ]; then
    echo "FAIL: nbmkdep prikaz hosts_access.c v logu nenalezen"
    FAIL=$((FAIL+1))
else
    CCPATH=$(echo "$CMD" | sed 's/^CC=//' | awk '{ print $1 }')
    TOOLDIR=$(dirname "$CCPATH")
    NM=$TOOLDIR/i586-elf32-minix-nm
    echo "--- -I/sysroot flagy ---"
    echo "$CMD" | tr ' ' '\n' | grep -E '^-I|sysroot' | head -8
fi

already=0
if [ -f "$P" ]; then
    prev=$(grep -B1 '#include <blocklist.h>' "$P" 2>/dev/null | head -1 || true)
    case "$prev" in
    *__minix*) already=1 ;;
    esac
fi

if [ "$already" -eq 1 ]; then
    echo "--- baseline preskocen (hosts_access.c jiz opraveno) ---"
elif [ -n "$CMD" ] && [ -f "$P" ]; then
    mkdir -p "$OBJDIR"
    echo "--- baseline hosts_access.c (BEZ fixu; fail ocekavan) ---"
    rm -f "$OBJDIR/hosts_access.d" "$OBJDIR/hosts_access.d.tmp"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/ch-base.log 2>&1
    rc=$?
    n_bl=$(grep -c "fatal error.*blocklist" /tmp/ch-base.log || true)
    echo "    rc=$rc (1 ocekavano), blocklist.h not found: $n_bl (>=1)"
    if [ "$rc" -ne 0 ] && [ "$n_bl" -ge 1 ]; then
        sed -n '1,6p' /tmp/ch-base.log | sed 's/^/      /'
    else
        echo "    FAIL: baseline hosts_access"
        FAIL=$((FAIL+1))
        sed -n '1,10p' /tmp/ch-base.log | sed 's/^/      /'
    fi
fi

echo "=== 2. fix: blocklist include + pfilter_notify do #if !defined(__minix) ==="
if [ -f "$P" ] && [ ! -f "$P.pre-ch" ]; then
    cp "$P" "$P.pre-ch"
    echo "    zaloha: hosts_access.c.pre-ch"
fi
if [ -f "$P" ]; then
    if [ "$already" -eq 1 ]; then
        echo "    hosts_access.c: jiz opraveno (idempotence)"
    else
        if grep -q '^#include <blocklist\.h>$' "$P" && grep -q '^pfilter_notify(' "$P"; then
            awk 'BEGIN { pend=0; infn=0; donefn=0 }
{
    line=$0
    skip=0
    if (pend) {
        if (line ~ /^pfilter_notify\(/ && !donefn) {
            print "#if !defined(__minix)"
            print pendline
            print line
            infn=1
            pend=0
            skip=1
        } else {
            print pendline
            pend=0
        }
    }
    if (!skip && infn) {
        print line
        if (line ~ /^}$/) {
            print "#else"
            print "/* MINIX3: blocklistd/libblocklist v MINIX neni;"
            print " * pfilter_notify je no-op. */"
            print "static void"
            print "pfilter_notify(struct request_info *request, int b)"
            print "{"
            print "\t(void)request;"
            print "\t(void)b;"
            print "}"
            print "#endif /* !defined(__minix) */"
            infn=0
            donefn=1
        }
        skip=1
    }
    if (!skip && line == "static void" && !donefn) {
        pendline=line
        pend=1
        skip=1
    }
    if (!skip && line == "#include <blocklist.h>") {
        print "#if !defined(__minix)"
        print line
        print "#else"
        print "/* MINIX3: blocklistd/libblocklist v MINIX neni; akcni hodnota"
        print " * BLOCKLIST_AUTH_FAIL (=1, upstream enum) jen pro kompatibilitu volani. */"
        print "#define BLOCKLIST_AUTH_FAIL 1"
        print "#endif /* !defined(__minix) */"
        skip=1
    }
    if (!skip) print line
}
END { if (pend) print pendline }' "$P" > "$P.tmp" && mv "$P.tmp" "$P"
            echo "    hosts_access.c: include obalen + pfilter_notify stub vlozen"
        else
            echo "    FAIL: ocekavane radky v hosts_access.c nenalezeny (soubor jiny nez ocekavano?)"
            FAIL=$((FAIL+1))
        fi
    fi
fi
if [ -f "$P" ]; then
    n_g=$(grep -c '^#if !defined(__minix)$' "$P" 2>/dev/null || true)
    n_e=$(grep -c '^#endif /\* !defined(__minix) \*/$' "$P" 2>/dev/null || true)
    n_d=$(grep -c '^#define BLOCKLIST_AUTH_FAIL 1$' "$P" 2>/dev/null || true)
    n_s=$(grep -c '(void)request;' "$P" 2>/dev/null || true)
    incb4=$(grep -B1 '#include <blocklist.h>' "$P" 2>/dev/null | head -1 || true)
    echo "    kontrola: guardy: $n_g (>=2), endify: $n_e (>=2), BLOCKLIST_AUTH_FAIL: $n_d (1), stub: $n_s (1), radek pred include: '$incb4'"
    ok=1
    if [ "$n_g" -lt 2 ] || [ "$n_e" -lt 2 ] || [ "$n_d" -ne 1 ] || [ "$n_s" -ne 1 ]; then ok=0; fi
    case "$incb4" in
    *__minix*) : ;;
    *) ok=0 ;;
    esac
    if [ "$ok" -eq 1 ]; then
        :
    else
        echo "    FAIL: po fixu neodpovida ocekavani"
        FAIL=$((FAIL+1))
    fi
fi

echo "=== 3. finalni test + aserce ==="
if [ -n "$CMD" ] && [ -f "$P" ]; then
    rm -f "$OBJDIR/hosts_access.d" "$OBJDIR/hosts_access.d.tmp"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/ch-fin.log 2>&1
    rc=$?
    n_err=$(grep -c 'error:' /tmp/ch-fin.log || true)
    echo "    final mkdep hosts_access.c: rc=$rc, chyby: $n_err (0/0)"
    if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ] && [ -f "$OBJDIR/hosts_access.d" ]; then
        :
    else
        echo "    FAIL: final mkdep hosts_access"
        FAIL=$((FAIL+1))
        sed -n '1,12p' /tmp/ch-fin.log | sed 's/^/      /'
    fi
    if [ -n "$CCPATH" ] && [ -x "$CCPATH" ]; then
        FLAGS=$(echo "$CMD" | sed -e 's/[[:space:]]*&&[[:space:]]*mv [^ ]*\.d\.tmp [^ ]*\.d[[:space:]]*$//' -e 's/^CC=[^ ]* //' -e 's|[^ ]*nbmkdep ||' -e 's/-f [^ ]*d\.tmp //' -e 's/^[[:space:]]*--[[:space:]]*//' -e 's/[[:space:]]*[^ ]*hosts_access\.c$//')
        rm -f "$OBJDIR/hosts_access.o"
        ( cd "$OBJDIR" && eval "$CCPATH $FLAGS -c -o hosts_access.o $P" ) > /tmp/ch-comp.log 2>&1
        crc=$?
        cerr=$(grep -c 'error:' /tmp/ch-comp.log || true)
        cwar=$(grep -c 'warning:' /tmp/ch-comp.log || true)
        echo "    final compile hosts_access.c: rc=$crc, chyby: $cerr, varoveni: $cwar (0/0)"
        if [ "$crc" -eq 0 ] && [ "$cerr" -eq 0 ]; then
            :
        else
            echo "    FAIL: final compile hosts_access"
            FAIL=$((FAIL+1))
            sed -n '1,12p' /tmp/ch-comp.log | sed 's/^/      /'
        fi
        if [ -f "$OBJDIR/hosts_access.o" ] && [ -n "$NM" ] && [ -x "$NM" ]; then
            echo "    nm hosts_access.o (hosts_access radky):"
            "$NM" "$OBJDIR/hosts_access.o" 2>/dev/null | grep 'hosts_access' | sed 's/^/      /'
            n_t=$("$NM" "$OBJDIR/hosts_access.o" 2>/dev/null | grep -cE 'T[[:space:]]+hosts_access$' || true)
            echo "    nm: T hosts_access: $n_t (>=1)"
            if [ "$n_t" -ge 1 ]; then
                :
            else
                echo "    FAIL: nm definice hosts_access"
                FAIL=$((FAIL+1))
            fi
        else
            echo "    POZOR: hosts_access.o nebo nm nenalezen (compile rc=$crc)"
        fi
    else
        echo "    POZOR: clang z logu nenalezen ($CCPATH) — compile/nm aserce preskoceny"
    fi
fi

echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- hosts_access.c: include blok ---"
grep -n -A7 -B1 '#include <blocklist.h>' "$P" 2>/dev/null | head -12
echo "--- hosts_access.c: pfilter_notify blok (zacatek a stub) ---"
grep -n -A3 -B2 'pfilter_notify je no-op' "$P" 2>/dev/null | head -12
echo "--- diff hosts_access.c proti zaloze .pre-ch ---"
if [ -f "$P.pre-ch" ]; then
    diff -u "$P.pre-ch" "$P" 2>/dev/null || true
fi
echo "--- kontrola: lib/libwrap/Makefile LDADD blocklist (informace) ---"
if grep -n 'blocklist' "$TREE/lib/libwrap/Makefile" 2>/dev/null; then
    echo "    POZOR: Makefile odkazuje blocklist — pri linku libwrap muze selhat"
else
    echo "    OK: hosti Makefile blocklist neodkazuje"
fi
echo "--- census: dalsi 'blocklist' ve stromu (lib, sbin, usr.sbin, libexec) ---"
census_files=$(find "$TREE/lib" "$TREE/sbin" "$TREE/usr.sbin" "$TREE/libexec" -type f \( -name '*.c' -o -name '*.h' \) ! -name '*.pre-*' 2>/dev/null)
if [ -n "$census_files" ]; then
    echo "$census_files" | xargs grep -l 'blocklist' 2>/dev/null | head -10
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
