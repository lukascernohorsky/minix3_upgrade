#!/bin/sh
# davka CM: build po CL (v3) dospel v librefuse do refuse_signals.c:
#   lib/librefuse/refuse_signals.c:138/143/172/215: error: use of undeclared
#   identifier 'SA_SIGINFO' (-Werror) → refuse_signals.pico Error code 1
#   → dependall-librefuse → do-lib fail.
# PRICINA: sys/sys/signal.h v1.67 (MINIX strom) definuje SA_SIGINFO 0x0040
# POUZE pod #if !defined(__minix) — zamerne MINIX guards (MINIX kernel
# nepodporuje sigaction handlery se siginfo; hlaska "use of undeclared
# identifier" je tedy spravne chovani hlavicky). netbsd-11 refuse_signals.c
# (v1.1, 2022) flag normalne pouziva. definici v signal.h NIKDY neodblokovat.
# FIX (aditivni guardy v refuse_signals.c, 4 mista; signal.h se nemeni,
# destdir kopie NENI nutna — test bere .c zdroj ze stromu):
#   1) instalace: act.sa_flags = SA_SIGINFO; obalit guardem → na MINIX se
#      exit_handler instaluje jako plain handler (sa_flags=0), kernel doruci
#      signal cislem; exit_handler info/ctx nečte
#   2) vetve handler==NULL: test !(saved->sa_flags & SA_SIGINFO) &&
#      saved->sa_handler == SIG_DFL → na MINIX jen saved->sa_handler == SIG_DFL
#   3) restore: porovnani oact → na MINIX jen oact.sa_sigaction != handler
#      (podle pointeru; testem !(sa_flags & SA_SIGINFO) by s hodnotou 0
#      vyhovela vzdy "zmeneno" a puvodni handler by se nikdy neobnovil)
#   4) exit_handler dispatch: siginfo vetev pod guardem, else vetev
#      saved->sa_handler(sig) zustava (na MINIX jedina cesta)
# Zaloba .pre-cm. Idempotentni (4x guard). Test: compile prikaz
# refuse_signals.c z logu, baseline rc=1 + SA_SIGINFO >=1, final rc=0 0 chyb
# (varovani POZOR), nm aserce (__fuse_set_signal_handlers,
# __fuse_remove_signal_handlers, exit_handler).
set -u

TREE=/usr/home/cerluk/Projekty/minix3
LOG=$TREE/nbsd-upgrade.log.build
P=$TREE/lib/librefuse/refuse_signals.c
OBJDIR=$TREE/../obj/lib/librefuse
FAIL=0

echo "=== 1. pre-test: diag + baseline (compile refuse_signals.c z logu) ==="
if [ ! -f "$P" ]; then
    echo "FAIL: nenalezen: $P"
    FAIL=$((FAIL+1))
fi
CMD=$(grep -m1 'clang.*refuse_signals\.c' "$LOG" 2>/dev/null | sed 's/-o [^ ]*refuse_signals\.o/-o \/tmp\/cm-base.o/' || true)
if [ -z "$CMD" ]; then
    echo "FAIL: compile prikaz refuse_signals.c v logu nenalezen"
    FAIL=$((FAIL+1))
else
    echo "--- -I/sysroot flagy ---"
    echo "$CMD" | tr ' ' '\n' | grep -E '^-I|sysroot' | head -8
fi

already=0
n_minix=0
if [ -f "$P" ]; then
    n_minix=$(grep -cF '#if !defined(__minix)' "$P" 2>/dev/null || true)
    if [ "$n_minix" -ge 4 ]; then already=1; fi
    if [ "$already" -eq 0 ]; then
        # sanity pred fixem: file muze byt jen cisty upstream (0 guardu).
        if [ "$n_minix" -ne 0 ]; then
            echo "FAIL: refuse_signals.c jiz obsahuje $n_minix __minix guardu (4 ocekavano) — muj prior fix? proverit!"
            FAIL=$((FAIL+1))
        fi
        n_flag=$(grep -cF 'act.sa_flags = SA_SIGINFO;' "$P" 2>/dev/null || true)
        echo "    sanity pred fixem: act.sa_flags = SA_SIGINFO; $n_flag (1)" 
        if [ "$n_flag" -ne 1 ]; then
            echo "FAIL: neocekavany obsah refuse_signals.c (upstream v1.1 ocekavano)"
            FAIL=$((FAIL+1))
        fi
    fi
fi

if [ "$already" -eq 1 ]; then
    echo "--- baseline preskocen (refuse_signals.c jiz opraveno) ---"
elif [ -n "$CMD" ] && [ -f "$P" ]; then
    mkdir -p "$OBJDIR" /tmp 2>/dev/null
    echo "--- baseline refuse_signals.c (BEZ fixu; fail ocekavan) ---"
    rm -f /tmp/cm-base.o
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/cm-base.log 2>&1
    rc=$?
    n_sig=$(grep -c 'SA_SIGINFO' /tmp/cm-base.log || true)
    echo "    rc=$rc (1 ocekavano), SA_SIGINFO: $n_sig (>=1; na hostu 4)"
    if [ "$rc" -ne 0 ] && [ "$n_sig" -ge 1 ]; then
        sed -n '1,6p' /tmp/cm-base.log | sed 's/^/      /'
    else
        echo "    FAIL: baseline refuse_signals.c"
        FAIL=$((FAIL+1))
        sed -n '1,10p' /tmp/cm-base.log | sed 's/^/      /'
    fi
fi

echo "=== 2. fix: 4x __minix guard kolem SA_SIGINFO v refuse_signals.c ==="
cat > /tmp/cm-fix.awk << 'CMEOF'
{
    if (index($0, "        act.sa_flags = SA_SIGINFO;") == 1) {
        print "#if !defined(__minix)"
        print
        print "#endif /* !defined(__minix) */"
    } else if (index($0, "        if (!(saved->sa_flags & SA_SIGINFO) && saved->sa_handler == SIG_DFL)") == 1) {
        print "#if !defined(__minix)"
        print
        print "#else"
        print "        /* MINIX kernel does not support SA_SIGINFO; the saved"
        print "         * handler is always a plain one. */"
        print "        if (saved->sa_handler == SIG_DFL)"
        print "#endif /* !defined(__minix) */"
    } else if (index($0, "        if (!(oact.sa_flags & SA_SIGINFO) || oact.sa_sigaction != handler)") == 1) {
        print "#if !defined(__minix)"
        print
        print "#else"
        print "        /* MINIX kernel does not support SA_SIGINFO; compare the"
        print "         * handler pointer only. */"
        print "        if (oact.sa_sigaction != handler)"
        print "#endif /* !defined(__minix) */"
    } else if (index($0, "        if (saved->sa_flags & SA_SIGINFO)") == 1) {
        print "#if !defined(__minix)"
        print
        if ((getline l1) > 0) print l1
        if ((getline l2) > 0) {
            print l2
            if (index(l2, "else") == 0) print "!!cm: chybny tvary — else nenalezen"
        }
        print "#endif /* !defined(__minix) */"
    } else {
        print
    }
}
CMEOF
if [ -f "$P" ]; then
    if [ ! -f "$P.pre-cm" ]; then
        cp "$P" "$P.pre-cm"
        echo "    zaloba: refuse_signals.c.pre-cm"
    fi
    if [ "$already" -eq 1 ]; then
        echo "    refuse_signals.c: guardy jiz pritomny (idempotence)"
    else
        awk -f /tmp/cm-fix.awk "$P" > "$P.tmp" && mv "$P.tmp" "$P"
        echo "    refuse_signals.c: guardy vlozeny"
    fi
fi
if [ -f "$P" ]; then
    n_m2=$(grep -cF '#if !defined(__minix)' "$P" 2>/dev/null || true)
    n_e2=$(grep -cF '#endif /* !defined(__minix) */' "$P" 2>/dev/null || true)
    echo "    kontrola: #if !defined(__minix): $n_m2 (4), #endif: $n_e2 (4)"
    if [ "$n_m2" -ne 4 ] || [ "$n_e2" -ne 4 ]; then
        echo "    FAIL: pocty guardu neodpovidaji"
        FAIL=$((FAIL+1))
    fi
    if grep -q '!!cm:' "$P" 2>/dev/null; then
        echo "    FAIL: awk marker chyby v souboru"
        FAIL=$((FAIL+1))
    fi
fi

echo "=== 3. finalni test + aserce ==="
NM=$(echo "$CMD" | tr ' ' '\n' | grep '/clang$' | head -1 | sed 's/clang$/nm/')
if [ -n "$CMD" ] && [ -f "$P" ]; then
    rm -f /tmp/cm-fin.o
    echo "$CMD" | sed 's#/tmp/cm-base.o#/tmp/cm-fin.o#' > /tmp/cm-fin.cmd
    FIN=$(cat /tmp/cm-fin.cmd)
    ( cd "$OBJDIR" && eval "$FIN" ) > /tmp/cm-fin.log 2>&1
    rc=$?
    n_err=$(grep -c 'error:' /tmp/cm-fin.log || true)
    n_war=$(grep -c 'warning:' /tmp/cm-fin.log || true)
    echo "    final refuse_signals.c: rc=$rc, chyby: $n_err, varoveni: $n_war"
    if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ]; then
        :
    else
        echo "    FAIL: final refuse_signals.c"
        FAIL=$((FAIL+1))
        sed -n '1,12p' /tmp/cm-fin.log | sed 's/^/      /'
    fi
    [ "$n_war" -gt 0 ] && echo "    POZOR: varoveni (podrobnosti vyse) — posoudit"
fi
if [ -f /tmp/cm-fin.o ] && [ -n "$NM" ] && [ -x "$NM" ]; then
    n_sym1=$("$NM" /tmp/cm-fin.o 2>/dev/null | grep -c '__fuse_set_signal_handlers' || true)
    n_sym2=$("$NM" /tmp/cm-fin.o 2>/dev/null | grep -c '__fuse_remove_signal_handlers' || true)
    n_sym3=$("$NM" /tmp/cm-fin.o 2>/dev/null | grep -c 'exit_handler' || true)
    echo "    nm: __fuse_set_signal_handlers: $n_sym1 (>=1), __fuse_remove_signal_handlers: $n_sym2 (>=1), exit_handler: $n_sym3 (>=1)"
    if [ "$n_sym1" -lt 1 ] || [ "$n_sym2" -lt 1 ] || [ "$n_sym3" -lt 1 ]; then
        echo "    FAIL: nm symboly chybi"
        FAIL=$((FAIL+1))
    fi
else
    echo "    POZOR: nm aserce preskocena (NM=$NM, /tmp/cm-fin.o=$([ -f /tmp/cm-fin.o ] && echo ano || echo ne))"
fi

echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- refuse_signals.c: vsechny SA_SIGINFO s guardy ---"
grep -n -F 'SA_SIGINFO' "$P" 2>/dev/null
echo "--- context: ne-obalene SA_SIGINFO mimo #if !defined(__minix) ---"
awk '
    !__in_minix { if (index($0, "#if !defined(__minix)") == 1) __in_minix=1 }
    __in_minix { if (index($0, "#endif /* !defined(__minix) */") == 1) __in_minix=0; next }
    { if (index($0, "SA_SIGINFO") > 0) print "__minix vetev: " NR ": " $0 }
' "$P" 2>/dev/null
echo "--- census: kdo jeste pouziva SA_SIGINFO (lib, sbin, usr.sbin, libexec; POZOR vziti na vedomi pro budouci davky) ---"
find "$TREE/lib" "$TREE/sbin" "$TREE/usr.sbin" "$TREE/libexec" -type f -name '*.c' ! -name '*.pre-*' 2>/dev/null | xargs grep -l 'SA_SIGINFO' 2>/dev/null | head -15

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
