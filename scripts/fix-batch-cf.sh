#!/bin/sh
# davka CF: build po CE dospel do libpuffs (kompilace .pico). Dve chyby:
# (1) puffs.c:60:2 use of undeclared identifier 'MNT_AUTOMOUNTED' —
#     expanze MOPT_STDOPTS (include/mntopts.h v1.15 ma MOPT_AUTOMOUNTED),
#     ale hosti sys/sys/fstypes.h v1.33 (2015) MNT_AUTOMOUNTED nema.
#     Upstream netbsd-11 fstypes.h v1.41 (2021): #define MNT_AUTOMOUNTED
#     0x10000000 — bit ZAMERNE sdileny s MNT_EXPUBLIC 0x10000000 (jako
#     MNT_POSIX1EACLS sdili s MNT_EXKERB), aditivni definice bez konfliktu.
# (2) subr.c:102:1 conflicting types 'puffs_fsnop_statvfs' + :105+11x
#     incomplete definition of type 'struct puffs_statvfs' + :145:1
#     conflicting types 'puffs_zerostatvfs' — hosti sys/fs/puffs/
#     puffs_msgif.h v1.84 (2015) struct puffs_statvfs NEMA; upstream
#     v1.87 (2021) ji definuje ("really statvfs90"). Neuplny typ →
#     prototyp (puffs.h:568) a definice vidi ruzne scope tagy.
# Fix: (a) aditivni #define MNT_AUTOMOUNTED do fstypes.h za MNT_NOATIME;
# (b) aditivni definice struct puffs_statvfs do puffs_msgif.h za
# PUFFS_NAMELEN (co nejblize upstream pozici). Cleny pa_svfsb/pvfsr_sb
# (struct statvfs) se NEMENI — kernel ABI nedotceno; konverzni helpery
# statvfs_to_puffs_statvfs libpuffs nepouziva, vkladaji se jen struktura.
# Kopie obou do destdir (usr/include/sys/, usr/include/fs/puffs/).
# Idempotentni (markery MNT_AUTOMOUNTED / 'struct puffs_statvfs {'),
# zalohy .pre-cf.
set -u

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
FT=$TREE/sys/sys/fstypes.h
DFT=$DEST/usr/include/sys/fstypes.h
PM=$TREE/sys/fs/puffs/puffs_msgif.h
DPM=$DEST/usr/include/fs/puffs/puffs_msgif.h
OBJDIR=$TREE/../obj/lib/libpuffs
FAIL=0

echo "=== 1. pre-test: diag + baseline (prikazy z logu) ==="
for f in "$FT" "$PM"; do
    if [ ! -f "$f" ]; then
        echo "FAIL: nenalezen: $f"
        FAIL=$((FAIL+1))
    fi
done
CMD1=$(grep -m1 -E 'clang.* -c .*libpuffs/puffs\.c' "$LOG" 2>/dev/null || true)
CMD2=$(grep -m1 -E 'clang.* -c .*libpuffs/subr\.c' "$LOG" 2>/dev/null || true)
if [ -z "$CMD1" ]; then
    echo "FAIL: compile prikaz puffs.c v logu nenalezen"
    FAIL=$((FAIL+1))
fi
if [ -z "$CMD2" ]; then
    echo "FAIL: compile prikaz subr.c v logu nenalezen"
    FAIL=$((FAIL+1))
fi
CMD1=$(echo "$CMD1" | sed 's/[^ ]*implicit-int-float-conversion[^ ]*//g')
CMD2=$(echo "$CMD2" | sed 's/[^ ]*implicit-int-float-conversion[^ ]*//g')

ft_done=0
if [ -f "$FT" ] && grep -q 'MNT_AUTOMOUNTED' "$FT"; then ft_done=1; fi
pm_done=0
if [ -f "$PM" ] && grep -q 'struct puffs_statvfs {' "$PM"; then pm_done=1; fi

if [ "$ft_done" -eq 1 ] && [ "$pm_done" -eq 1 ]; then
    echo "--- baseline preskocen (fstypes.h i puffs_msgif.h jiz opraveny) ---"
else
    mkdir -p "$OBJDIR"
    if [ -n "$CMD1" ] && [ "$ft_done" -eq 0 ]; then
        echo "--- baseline puffs.c (BEZ fixu; fail ocekavan) ---"
        rm -f "$OBJDIR/puffs.o" "$OBJDIR/puffs.pico"
        ( cd "$OBJDIR" && eval "$CMD1" ) > /tmp/cf-base1.log 2>&1
        rc=$?
        n_und=$(grep -c "undeclared identifier .MNT_AUTOMOUNTED" /tmp/cf-base1.log || true)
        echo "    rc=$rc (1 ocekavano), undeclared MNT_AUTOMOUNTED: $n_und (>=1)"
        if [ "$rc" -ne 0 ] && [ "$n_und" -ge 1 ]; then
            sed -n '1,4p' /tmp/cf-base1.log | sed 's/^/      /'
        else
            echo "    FAIL: baseline puffs"
            FAIL=$((FAIL+1))
            sed -n '1,10p' /tmp/cf-base1.log | sed 's/^/      /'
        fi
    fi
    if [ -n "$CMD2" ] && [ "$pm_done" -eq 0 ]; then
        echo "--- baseline subr.c (BEZ fixu; fail ocekavan) ---"
        rm -f "$OBJDIR/subr.o" "$OBJDIR/subr.pico"
        ( cd "$OBJDIR" && eval "$CMD2" ) > /tmp/cf-base2.log 2>&1
        rc=$?
        n_con=$(grep -c "conflicting types for .puffs_fsnop_statvfs" /tmp/cf-base2.log || true)
        n_inc=$(grep -c "incomplete definition of type .struct puffs_statvfs" /tmp/cf-base2.log || true)
        echo "    rc=$rc (1 ocekavano), conflicting: $n_con (>=1), incomplete: $n_inc (>=1)"
        if [ "$rc" -ne 0 ] && [ "$n_con" -ge 1 ] && [ "$n_inc" -ge 1 ]; then
            sed -n '1,4p' /tmp/cf-base2.log | sed 's/^/      /'
        else
            echo "    FAIL: baseline subr"
            FAIL=$((FAIL+1))
            sed -n '1,10p' /tmp/cf-base2.log | sed 's/^/      /'
        fi
    fi
fi

echo "=== 2. fix a: fstypes.h aditivni MNT_AUTOMOUNTED ==="
if [ -f "$FT" ]; then
    if [ ! -f "$FT.pre-cf" ]; then
        cp "$FT" "$FT.pre-cf"
        echo "    zaloha: fstypes.h.pre-cf"
    fi
    if grep -q 'MNT_AUTOMOUNTED' "$FT"; then
        echo "    fstypes.h: MNT_AUTOMOUNTED jiz pritomny (idempotence)"
    else
        awk '{
    print
}
$0 ~ /^#define[[:space:]]+MNT_NOATIME/ && !ins {
    print "/*"
    print " * MINIX3: netbsd-11 fstypes.h (v1.41, 2021) pridal"
    print " * MNT_AUTOMOUNTED (0x10000000, bit zamerne sdileny s"
    print " * MNT_EXPUBLIC — shodne s upstreamem); stary header"
    print " * (v1.33, 2015) ho nema, ale mntopts.h MOPT_AUTOMOUNTED"
    print " * ho pouziva (expanze MOPT_STDOPTS v libpuffs/puffs.c)."
    print " */"
    print "#define\tMNT_AUTOMOUNTED 0x10000000\t/* mounted by automountd(8) */"
    print ""
    ins=1
}' "$FT" > "$FT.tmp" && mv "$FT.tmp" "$FT"
        echo "    fstypes.h: MNT_AUTOMOUNTED vlozen za MNT_NOATIME"
    fi
    n_ma=$(grep -c 'define.*MNT_AUTOMOUNTED' "$FT" 2>/dev/null || true)
    echo "    kontrola: MNT_AUTOMOUNTED: $n_ma (1)"
    if [ "$n_ma" -ge 1 ]; then
        :
    else
        echo "    FAIL: vlozeni do fstypes.h selhalo (anchor MNT_NOATIME nenalezen?)"
        FAIL=$((FAIL+1))
    fi
fi

echo "=== 2. fix b: puffs_msgif.h aditivni struct puffs_statvfs ==="
cat > /tmp/cf-struct.txt <<'CF_STRUCT_EOF'
/*
 * MINIX3: netbsd-11 puffs_msgif.h (v1.87, 2021) definuje struct
 * puffs_statvfs ("really statvfs90"); stary header (v1.84, 2015)
 * ji nema, ale libpuffs (puffs.h v1.130, subr.c v1.28) ji pouziva
 * → incomplete type + conflicting types.
 */

/* really statvfs90 */
struct puffs_statvfs {
	unsigned long	f_flag;		/* copy of mount exported flags */
	unsigned long	f_bsize;	/* file system block size */
	unsigned long	f_frsize;	/* fundamental file system block size */
	unsigned long	f_iosize;	/* optimal file system block size */

	/* The following are in units of f_frsize */
	fsblkcnt_t	f_blocks;	/* number of blocks in file system, */
	fsblkcnt_t	f_bfree;	/* free blocks avail in file system */
	fsblkcnt_t	f_bavail;	/* free blocks avail to non-root */
	fsblkcnt_t	f_bresvd;	/* blocks reserved for root */

	fsfilcnt_t	f_files;	/* total file nodes in file system */
	fsfilcnt_t	f_ffree;	/* free file nodes in file system */
	fsfilcnt_t	f_favail;	/* free file nodes avail to non-root */
	fsfilcnt_t	f_fresvd;	/* file nodes reserved for root */

	uint64_t 	f_syncreads;	/* count of sync reads since mount */
	uint64_t 	f_syncwrites;	/* count of sync writes since mount */

	uint64_t 	f_asyncreads;	/* count of async reads since mount */
	uint64_t 	f_asyncwrites;	/* count of async writes since mount */

	fsid_t		f_fsidx;	/* NetBSD compatible fsid */
	unsigned long	f_fsid;		/* Posix compatible fsid */
	unsigned long	f_namemax;	/* maximum filename length */
	uid_t		f_owner;	/* user that mounted the file system */

	uint32_t	f_spare[4];	/* spare space */

	char	f_fstypename[_VFS_NAMELEN]; /* fs type name */
	char	f_mntonname[_VFS_MNAMELEN];  /* directory on which mounted */
	char	f_mntfromname[_VFS_MNAMELEN];  /* mounted file system */
};

CF_STRUCT_EOF
if [ -f "$PM" ]; then
    if [ ! -f "$PM.pre-cf" ]; then
        cp "$PM" "$PM.pre-cf"
        echo "    zaloha: puffs_msgif.h.pre-cf"
    fi
    if grep -q 'struct puffs_statvfs {' "$PM"; then
        echo "    puffs_msgif.h: struct jiz pritomna (idempotence)"
    else
        awk -v insf=/tmp/cf-struct.txt '{
    print
}
$0 ~ /^#define[[:space:]]+PUFFS_NAMELEN/ && !ins {
    while ((getline line < insf) > 0) print line
    close(insf)
    ins=1
}' "$PM" > "$PM.tmp" && mv "$PM.tmp" "$PM"
        echo "    puffs_msgif.h: struct puffs_statvfs vlozena za PUFFS_NAMELEN"
    fi
    n_ps=$(grep -c 'struct puffs_statvfs {' "$PM" 2>/dev/null || true)
    echo "    kontrola: struct puffs_statvfs: $n_ps (1)"
    if [ "$n_ps" -ge 1 ]; then
        :
    else
        echo "    FAIL: vlozeni do puffs_msgif.h selhalo (anchor PUFFS_NAMELEN nenalezen?)"
        FAIL=$((FAIL+1))
    fi
fi

echo "=== 2b. kopie do destdir ==="
for pair in "$FT:$DFT" "$PM:$DPM"; do
    SRC=${pair%%:*}
    DSTD=${pair##*:}
    if [ -f "$SRC" ]; then
        mkdir -p "$(dirname "$DSTD")"
        if [ -f "$DSTD" ] && [ ! -f "$DSTD.pre-cf" ]; then
            cp "$DSTD" "$DSTD.pre-cf"
        fi
        cp "$SRC" "$DSTD"
        if cmp -s "$SRC" "$DSTD"; then
            echo "    OK: ${DSTD#$DEST/}"
        else
            echo "    FAIL: kopie ${DSTD#$DEST/} se lisi"
            FAIL=$((FAIL+1))
        fi
    fi
done

echo "=== 3. finalni test + aserce ==="
if [ -n "$CMD1" ] && [ -f "$FT" ]; then
    rm -f "$OBJDIR/puffs.o" "$OBJDIR/puffs.pico"
    ( cd "$OBJDIR" && eval "$CMD1" ) > /tmp/cf-fin1.log 2>&1
    rc=$?
    n_err=$(grep -c 'error:' /tmp/cf-fin1.log || true)
    n_war=$(grep -c 'warning:' /tmp/cf-fin1.log || true)
    echo "    final puffs.c: rc=$rc, chyby: $n_err (0), varoveni: $n_war"
    if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ]; then
        if [ "$n_war" -gt 0 ]; then
            echo "    POZOR: varoveni nejsou fatalni (rc=0):"
            grep 'warning:' /tmp/cf-fin1.log | sed 's/^/      /' | head -6
        fi
    else
        echo "    FAIL: final puffs"
        FAIL=$((FAIL+1))
        sed -n '1,12p' /tmp/cf-fin1.log | sed 's/^/      /'
    fi
fi
if [ -n "$CMD2" ] && [ -f "$PM" ]; then
    rm -f "$OBJDIR/subr.o" "$OBJDIR/subr.pico"
    ( cd "$OBJDIR" && eval "$CMD2" ) > /tmp/cf-fin2.log 2>&1
    rc=$?
    n_err=$(grep -c 'error:' /tmp/cf-fin2.log || true)
    n_war=$(grep -c 'warning:' /tmp/cf-fin2.log || true)
    echo "    final subr.c: rc=$rc, chyby: $n_err (0), varoveni: $n_war"
    if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ]; then
        if [ "$n_war" -gt 0 ]; then
            echo "    POZOR: varoveni nejsou fatalni (rc=0):"
            grep 'warning:' /tmp/cf-fin2.log | sed 's/^/      /' | head -6
        fi
    else
        echo "    FAIL: final subr"
        FAIL=$((FAIL+1))
        sed -n '1,12p' /tmp/cf-fin2.log | sed 's/^/      /'
    fi
    OBJF=""
    if [ -f "$OBJDIR/subr.o" ]; then OBJF=$OBJDIR/subr.o; fi
    if [ -z "$OBJF" ] && [ -f "$OBJDIR/subr.pico" ]; then OBJF=$OBJDIR/subr.pico; fi
    if [ -n "$OBJF" ]; then
        NM=""
        CCPATH=$(echo "$CMD2" | awk '{ print $1 }')
        if [ -n "$CCPATH" ]; then
            NM=$(dirname "$CCPATH")/i586-elf32-minix-nm
        fi
        if [ -n "$NM" ] && [ -x "$NM" ]; then
            n_t1=$("$NM" "$OBJF" 2>/dev/null | grep -cE 'T[[:space:]]+puffs_fsnop_statvfs' || true)
            n_t2=$("$NM" "$OBJF" 2>/dev/null | grep -cE 'T[[:space:]]+puffs_zerostatvfs' || true)
            echo "    nm: T puffs_fsnop_statvfs: $n_t1 (>=1), T puffs_zerostatvfs: $n_t2 (>=1)"
            if [ "$n_t1" -ge 1 ] && [ "$n_t2" -ge 1 ]; then
                :
            else
                echo "    FAIL: nm definice statvfs funkci"
                FAIL=$((FAIL+1))
            fi
        else
            echo "    POZOR: nm nenalezen ($NM)"
        fi
    else
        echo "    POZOR: vystupni objekt subr.o/.pico v objdir nenalezen (rc=0 — kompilace prosla)"
    fi
fi

echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- fstypes.h: vlozeny blok ---"
grep -n -B2 -A2 'MNT_AUTOMOUNTED' "$FT" 2>/dev/null | head -12
echo "--- diff fstypes.h proti zaloze .pre-cf ---"
if [ -f "$FT.pre-cf" ]; then
    diff -u "$FT.pre-cf" "$FT" 2>/dev/null || true
fi
echo "--- puffs_msgif.h: vlozeny blok (prvni radky) ---"
grep -n -A8 'MINIX3: netbsd-11 puffs_msgif.h' "$PM" 2>/dev/null | head -12
echo "--- diff puffs_msgif.h proti zaloze .pre-cf (stat) ---"
if [ -f "$PM.pre-cf" ]; then
    diff -u "$PM.pre-cf" "$PM" 2>/dev/null | head -20 || true
fi
echo "--- census: uziti MNT_AUTOMOUNTED a puffs_statvfs (lib, sbin, usr.sbin) ---"
census_files=$(find "$TREE/lib" "$TREE/sbin" "$TREE/usr.sbin" -type f \( -name '*.c' -o -name '*.h' \) ! -name '*.pre-*' 2>/dev/null)
if [ -n "$census_files" ]; then
    echo "$census_files" | xargs grep -l 'MNT_AUTOMOUNTED\|puffs_statvfs' 2>/dev/null | head -10
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
