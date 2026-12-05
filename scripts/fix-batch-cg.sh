#!/bin/sh
# davka CG: build po CF prosel libpuffs, padl v dependall-libutil:
# lib/libutil/pty.c:76:16 error: unused variable 'pt'
# [-Werror,-Wunused-variable]. Hosti pty.c (v1.32, MINIX upraveny)
# deklaruje 'struct ptmget pt;' unconditional, ale JEDINE pouziti pt
# (ioctl TIOCPTMGET) je ve vetvi #if !defined(__minix); MINIX vetev
# pouziva Unix98 PTYs (posix_openpt/grantpt/unlockpt/ptsname) a pt
# nepotrebuje. Novy toolchain s -Werror na to pada.
# Fix: obalit deklaraci 'struct ptmget pt;' do
# #if !defined(__minix) / #endif (shodne s vetvi pouziti). Zadne
# (void)pt hacky. Zaloha .pre-cg, idempotentni (kontrola, ze radek
# pred deklaraci je #if !defined(__minix)). Kompilace bere zdroj ze
# stromu (-I$TREE/lib/libutil), destdir kopie netreba.
set -u

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
P=$TREE/lib/libutil/pty.c
OBJDIR=$TREE/../obj/lib/libutil
FAIL=0

echo "=== 1. pre-test: diag + baseline (prikaz z logu) ==="
if [ ! -f "$P" ]; then
    echo "FAIL: nenalezen: $P"
    FAIL=$((FAIL+1))
fi
CMD=$(grep -m1 -E 'clang.* -c .*libutil/pty\.c' "$LOG" 2>/dev/null || true)
if [ -z "$CMD" ]; then
    echo "FAIL: compile prikaz pty.c v logu nenalezen"
    FAIL=$((FAIL+1))
else
    CCPATH=$(echo "$CMD" | awk '{ print $1 }')
    TOOLDIR=$(dirname "$CCPATH")
    NM=$TOOLDIR/i586-elf32-minix-nm
    CMD=$(echo "$CMD" | sed 's/[^ ]*implicit-int-float-conversion[^ ]*//g')
    echo "--- -I/sysroot flagy ---"
    echo "$CMD" | tr ' ' '\n' | grep -E '^-I|sysroot' | head -8
fi

already=0
if [ -f "$P" ]; then
    prev=$(grep -B1 'struct ptmget pt;' "$P" 2>/dev/null | head -1 || true)
    case "$prev" in
    *__minix*) already=1 ;;
    esac
fi

if [ "$already" -eq 1 ]; then
    echo "--- baseline preskocen (pty.c jiz opraveno) ---"
elif [ -n "$CMD" ] && [ -f "$P" ]; then
    mkdir -p "$OBJDIR"
    echo "--- baseline pty.c (BEZ fixu; fail ocekavan) ---"
    rm -f "$OBJDIR/pty.o" "$OBJDIR/pty.pico"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/cg-base.log 2>&1
    rc=$?
    n_unu=$(grep -c "unused variable .pt" /tmp/cg-base.log || true)
    echo "    rc=$rc (1 ocekavano), unused variable pt: $n_unu (>=1)"
    if [ "$rc" -ne 0 ] && [ "$n_unu" -ge 1 ]; then
        sed -n '1,6p' /tmp/cg-base.log | sed 's/^/      /'
    else
        echo "    FAIL: baseline pty"
        FAIL=$((FAIL+1))
        sed -n '1,10p' /tmp/cg-base.log | sed 's/^/      /'
    fi
fi

echo "=== 2. fix: obalit struct ptmget pt do #if !defined(__minix) ==="
if [ -f "$P" ] && [ ! -f "$P.pre-cg" ]; then
    cp "$P" "$P.pre-cg"
    echo "    zaloha: pty.c.pre-cg"
fi
if [ -f "$P" ]; then
    if [ "$already" -eq 1 ]; then
        echo "    pty.c: deklarace jiz obalena (idempotence)"
    else
        if grep -q 'struct ptmget pt;' "$P"; then
            awk '{
    if ($0 ~ /^[[:space:]]*struct ptmget pt;[[:space:]]*$/ && !ins) {
        print "#if !defined(__minix)"
        print $0
        print "#endif /* !defined(__minix) */"
        ins = 1
        next
    }
    print
}' "$P" > "$P.tmp" && mv "$P.tmp" "$P"
            echo "    pty.c: deklarace obalena do #if !defined(__minix)"
        else
            echo "    FAIL: 'struct ptmget pt;' v pty.c nenalezen (soubor jiny nez ocekavano?)"
            FAIL=$((FAIL+1))
        fi
    fi
fi
if [ -f "$P" ]; then
    n_pt=$(grep -c 'struct ptmget pt;' "$P" 2>/dev/null || true)
    b4=$(grep -B1 'struct ptmget pt;' "$P" 2>/dev/null | head -1 || true)
    aft=$(grep -A1 'struct ptmget pt;' "$P" 2>/dev/null | tail -1 || true)
    echo "    kontrola: struct ptmget pt;: $n_pt (1), radek pred: '$b4', radek po: '$aft'"
    ok=1
    if [ "$n_pt" -ne 1 ]; then ok=0; fi
    case "$b4" in
    *__minix*) : ;;
    *) ok=0 ;;
    esac
    case "$aft" in
    *"#endif"*) : ;;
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
    rm -f "$OBJDIR/pty.o" "$OBJDIR/pty.pico"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/cg-fin.log 2>&1
    rc=$?
    n_err=$(grep -c 'error:' /tmp/cg-fin.log || true)
    n_war=$(grep -c 'warning:' /tmp/cg-fin.log || true)
    echo "    final pty.c: rc=$rc, chyby: $n_err, varoveni: $n_war (0/0/0)"
    if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ] && [ "$n_war" -eq 0 ]; then
        :
    else
        echo "    FAIL: final pty"
        FAIL=$((FAIL+1))
        sed -n '1,12p' /tmp/cg-fin.log | sed 's/^/      /'
    fi
    OBJF=""
    if [ -f "$OBJDIR/pty.o" ]; then OBJF=$OBJDIR/pty.o; fi
    if [ -z "$OBJF" ] && [ -f "$OBJDIR/pty.pico" ]; then OBJF=$OBJDIR/pty.pico; fi
    if [ -n "$OBJF" ]; then
        if [ -n "$NM" ] && [ -x "$NM" ]; then
            echo "    nm $(basename "$OBJF") (openpty/forkpty radky):"
            "$NM" "$OBJF" 2>/dev/null | grep -E 'openpty|forkpty' | sed 's/^/      /'
            n_t=$("$NM" "$OBJF" 2>/dev/null | grep -cE 'T[[:space:]]+(openpty|forkpty)' || true)
            echo "    nm: T openpty/forkpty: $n_t (>=2)"
            if [ "$n_t" -ge 2 ]; then
                :
            else
                echo "    FAIL: nm definice openpty/forkpty"
                FAIL=$((FAIL+1))
            fi
        else
            echo "    POZOR: nm nenalezen ($NM)"
        fi
    else
        echo "    POZOR: vystupni objekt pty.o/.pico v objdir nenalezen (rc=0 — kompilace prosla)"
    fi
fi

echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- pty.c: obalena deklarace (kontext) ---"
grep -n -B2 -A2 'struct ptmget pt;' "$P" 2>/dev/null | head -10
echo "--- diff pty.c proti zaloze .pre-cg ---"
if [ -f "$P.pre-cg" ]; then
    diff -u "$P.pre-cg" "$P" 2>/dev/null || true
fi
echo "--- census: dalsi 'struct ptmget pt;' ve stromu (lib, sbin, usr.sbin) ---"
census_files=$(find "$TREE/lib" "$TREE/sbin" "$TREE/usr.sbin" -type f \( -name '*.c' -o -name '*.h' \) ! -name '*.pre-*' 2>/dev/null)
if [ -n "$census_files" ]; then
    echo "$census_files" | xargs grep -l 'struct ptmget pt;' 2>/dev/null | head -10
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
