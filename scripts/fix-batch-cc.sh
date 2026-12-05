#!/bin/sh
# davka CC: libpci/pci_drvname.c (v1.3) definuje i pci_drvnameonbus(),
# ktera pouziva struct pciio_drvnameonbus a PCI_IOC_DRVNAMEONBUS. Hosti
# sys/dev/pci/pciio.h je v1.4 (2014) a tyto veci NEMA; pridala je az
# netbsd-11 v1.5 (2016). Chyby: pci_drvname.c:71:28 variable has
# incomplete type 'struct pciio_drvnameonbus' + :78:17 use of undeclared
# identifier 'PCI_IOC_DRVNAMEONBUS' → pci_drvname.pico/.o Error code 1
# → do-lib fail.
# Fix: aditivni blok do sys/dev/pci/pciio.h pred vetev #if
# defined(__minix) (shodne s upstreamem v1.5: struct bus/device/function/
# name[PCI_IO_DRVNAME_LEN] + #define PCI_IOC_DRVNAMEONBUS _IOWR('P', 5,
# ...)). Kompilace bere hlavicku ze sysrootu (--sysroot=destdir), takze
# kopie i do destdir/usr/include/dev/pci/pciio.h (zalohy .pre-cc).
# Idempotentni (marker PCI_IOC_DRVNAMEONBUS), zalohy .pre-cc.
set -u

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
H=$TREE/sys/dev/pci/pciio.h
DH=$DEST/usr/include/dev/pci/pciio.h
OBJDIR=$TREE/../obj/lib/libpci
FAIL=0

echo "=== 1. pre-test: diag + baseline (prikaz z logu) ==="
if [ ! -f "$H" ]; then
    echo "FAIL: nenalezen: $H"
    FAIL=$((FAIL+1))
fi
CMD=$(grep -m1 -E 'clang.* -c .*pci_drvname\.c' "$LOG" 2>/dev/null || true)
if [ -z "$CMD" ]; then
    echo "FAIL: compile prikaz pci_drvname.c v logu nenalezen"
    FAIL=$((FAIL+1))
else
    CCPATH=$(echo "$CMD" | awk '{ print $1 }')
    TOOLDIR=$(dirname "$CCPATH")
    NM=$TOOLDIR/i586-elf32-minix-nm
    CMD=$(echo "$CMD" | sed 's/[^ ]*implicit-int-float-conversion[^ ]*//g')
    echo "--- -I/sysroot flagy (resoluce pciio.h) ---"
    echo "$CMD" | tr ' ' '\n' | grep -E '^-I|sysroot' | head -10
fi

patched=0
if [ -f "$H" ]; then
    patched=$(grep -c 'PCI_IOC_DRVNAMEONBUS' "$H" 2>/dev/null || true)
fi
if [ "$patched" -gt 0 ]; then
    echo "--- baseline preskocen (pciio.h jiz opraveno) ---"
elif [ -n "$CMD" ] && [ -f "$H" ]; then
    mkdir -p "$OBJDIR"
    echo "--- baseline pci_drvname.c (BEZ fixu; fail ocekavan) ---"
    rm -f "$OBJDIR/pci_drvname.o" "$OBJDIR/pci_drvname.pico"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/cc-base.log 2>&1
    rc=$?
    n_inc=$(grep -c "incomplete type .struct pciio_drvnameonbus" /tmp/cc-base.log || true)
    n_und=$(grep -c "undeclared identifier .PCI_IOC_DRVNAMEONBUS" /tmp/cc-base.log || true)
    echo "    rc=$rc (1 ocekavano), incomplete type: $n_inc (>=1), undeclared: $n_und (>=1)"
    if [ "$rc" -eq 1 ] && [ "$n_inc" -ge 1 ] && [ "$n_und" -ge 1 ]; then
        sed -n '1,6p' /tmp/cc-base.log | sed 's/^/      /'
    else
        echo "    FAIL: baseline pci_drvname"
        FAIL=$((FAIL+1))
        sed -n '1,10p' /tmp/cc-base.log | sed 's/^/      /'
    fi
fi

echo "=== 2. fix: pciio.h aditivni blok ==="
if [ -f "$H" ] && [ ! -f "$H.pre-cc" ]; then
    cp "$H" "$H.pre-cc"
    echo "    zaloha: pciio.h.pre-cc"
fi
if [ -f "$H" ]; then
    if grep -q 'PCI_IOC_DRVNAMEONBUS' "$H"; then
        echo "    pciio.h: blok jiz pritomny (idempotence)"
    else
        awk '{ print }
$0 == "#if defined(__minix)" && !ins {
    print "/*"
    print " * MINIX3: netbsd-11 pciio.h (v1.5, 2016) pridal struct"
    print " * pciio_drvnameonbus a PCI_IOC_DRVNAMEONBUS; stary header"
    print " * (v1.4, 2014) je nema, ale libpci/pci_drvname.c (v1.3) je"
    print " * pouziva → incomplete type + undeclared identifier."
    print " */"
    print "struct pciio_drvnameonbus {"
    print "\tu_int\tbus;\t\t\t/* in: (autoconf) bus number */"
    print "\tu_int\tdevice;\t\t\t/* in: device number */"
    print "\tu_int\tfunction;\t\t/* in: function number */"
    print "\tchar\tname[PCI_IO_DRVNAME_LEN];"
    print "};"
    print "#define\tPCI_IOC_DRVNAMEONBUS\t_IOWR('"'"'P'"'"', 5, struct pciio_drvnameonbus)"
    print ""
    ins=1
}' "$H" > "$H.tmp" && mv "$H.tmp" "$H"
        echo "    pciio.h: blok vlozen pred #if defined(__minix)"
    fi
fi
if [ -f "$H" ]; then
    n_st=$(grep -c 'struct pciio_drvnameonbus {' "$H" 2>/dev/null || true)
    n_io=$(grep -c "define.PCI_IOC_DRVNAMEONBUS" "$H" 2>/dev/null || true)
    echo "    kontrola: struct: $n_st (1), ioctl: $n_io (1)"
    if [ "$n_st" -ge 1 ] && [ "$n_io" -ge 1 ]; then
        :
    else
        echo "    FAIL: vlozeni do pciio.h selhalo (anchor __minix nenalezen?)"
        FAIL=$((FAIL+1))
    fi
fi
if [ -f "$H" ]; then
    mkdir -p "$(dirname "$DH")"
    if [ -f "$DH" ] && [ ! -f "$DH.pre-cc" ]; then
        cp "$DH" "$DH.pre-cc"
    fi
    cp "$H" "$DH"
    echo "    kopie do destdir: usr/include/dev/pci/pciio.h (zaloha .pre-cc)"
    if cmp -s "$H" "$DH"; then
        echo "    shoda strom vs destdir: OK"
    else
        echo "    FAIL: pciio.h v destdir se lisi"
        FAIL=$((FAIL+1))
    fi
fi

echo "=== 3. finalni test + aserce ==="
if [ -n "$CMD" ] && [ -f "$H" ]; then
    rm -f "$OBJDIR/pci_drvname.o" "$OBJDIR/pci_drvname.pico"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/cc-fin.log 2>&1
    rc=$?
    n_err=$(grep -c 'error:' /tmp/cc-fin.log || true)
    n_war=$(grep -c 'warning:' /tmp/cc-fin.log || true)
    echo "    final pci_drvname.c: rc=$rc, chyby: $n_err, varoveni: $n_war (0/0/0)"
    if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ] && [ "$n_war" -eq 0 ]; then
        :
    else
        echo "    FAIL: final pci_drvname"
        FAIL=$((FAIL+1))
        sed -n '1,12p' /tmp/cc-fin.log | sed 's/^/      /'
    fi
    OBJF=""
    if [ -f "$OBJDIR/pci_drvname.o" ]; then OBJF=$OBJDIR/pci_drvname.o; fi
    if [ -z "$OBJF" ] && [ -f "$OBJDIR/pci_drvname.pico" ]; then OBJF=$OBJDIR/pci_drvname.pico; fi
    if [ -n "$OBJF" ]; then
        if [ -n "$NM" ] && [ -x "$NM" ]; then
            echo "    nm $(basename "$OBJF") (pci_drvname radky):"
            "$NM" "$OBJF" 2>/dev/null | grep -E 'pci_drvname' | sed 's/^/      /'
            n_t=$("$NM" "$OBJF" 2>/dev/null | grep -cE 'T[[:space:]]+pci_drvnameonbus' || true)
            echo "    nm: T pci_drvnameonbus: $n_t (>=1)"
            if [ "$n_t" -ge 1 ]; then
                :
            else
                echo "    FAIL: nm definice pci_drvnameonbus"
                FAIL=$((FAIL+1))
            fi
        else
            echo "    POZOR: nm nenalezen ($NM)"
        fi
    else
        echo "    POZOR: vystupni objekt pci_drvname.o/.pico v objdir nenalezen (rc=0 — kompilace prosla)"
    fi
fi

echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- pciio.h: vlozeny blok ---"
grep -n -B2 -A9 'MINIX3: netbsd-11 pciio.h' "$H" 2>/dev/null | head -16
echo "--- diff pciio.h proti zaloze .pre-cc ---"
if [ -f "$H.pre-cc" ]; then
    diff -u "$H.pre-cc" "$H" 2>/dev/null || true
fi
echo "--- census: dalsi uziti PCI_IOC_DRVNAMEONBUS ve stromu (lib, sbin, usr.sbin) ---"
grep -rl 'PCI_IOC_DRVNAMEONBUS' "$TREE/lib" "$TREE/sbin" "$TREE/usr.sbin" 2>/dev/null | head -10

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
