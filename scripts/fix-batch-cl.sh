#!/bin/sh
# davka CL: build po CK prosel libz (wholesale sync 1.3.1 + MINIX mod v
# zutil.h), dospel do dependall-librefuse:
# lib/librefuse/refuse.c:1019:3: error: implicit declaration of function
# 'statvfs_to_puffs_statvfs' is invalid in C99 [-Werror,-Wimplicit-function-declaration]
# → refuse.pico Error code 1 → do-lib fail.
# PRICINA: davka CF vlozila do sys/fs/puffs/puffs_msgif.h struct
# puffs_statvfs (upstream v1.87 text), ale konverzni helpery
# statvfs_to_puffs_statvfs / puffs_statvfs_to_statvfs zamerne NE — grep tehdy
# ukazal, ze libpuffs je nepouziva. Librefuse je vsak POUZIVA → -Werror.
# FIX (aditivní, upstream v1.87 text ř. 150-227): za konec struct
# puffs_statvfs (}; po f_mntfromname[_VFS_MNAMELEN]) vlozit blok:
#   #ifndef _KERNEL / #include <string.h> / #endif  (helpery pouzivaji
#   memcpy/memset)
#   static __inline void statvfs_to_puffs_statvfs(const struct statvfs *,
#   struct puffs_statvfs *)
#   static __inline void puffs_statvfs_to_statvfs(const struct puffs_statvfs *,
#   struct statvfs *)
# Zaloha .pre-cl (strom + destdir kopie), idempotentni (grep
# statvfs_to_puffs_statvfs). Test: compile prikaz refuse.c z logu, baseline
# rc=1 + implicit declaration >=1, final rc=0 0 chyb (varovani POZOR).
set -u

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
P=$TREE/sys/fs/puffs/puffs_msgif.h
PD=$DEST/usr/include/fs/puffs/puffs_msgif.h
OBJDIR=$TREE/../obj/lib/librefuse
FAIL=0

echo "=== 1. pre-test: diag + baseline (compile refuse.c z logu) ==="
if [ ! -f "$P" ]; then
    echo "FAIL: nenalezen: $P"
    FAIL=$((FAIL+1))
fi
CMD=$(grep -m1 -E 'clang.* -c .*librefuse/refuse\.c' "$LOG" 2>/dev/null | sed 's/[^ ]*implicit-int-float-conversion[^ ]*//g' || true)
if [ -z "$CMD" ]; then
    echo "FAIL: compile prikaz refuse.c v logu nenalezen"
    FAIL=$((FAIL+1))
else
    echo "--- -I/sysroot flagy ---"
    echo "$CMD" | tr ' ' '\n' | grep -E '^-I|sysroot' | head -8
fi

already=0
if [ -f "$P" ]; then
    n_h=$(grep -c 'statvfs_to_puffs_statvfs' "$P" 2>/dev/null || true)
    if [ "$n_h" -ge 1 ]; then already=1; fi
fi

if [ "$already" -eq 1 ]; then
    echo "--- baseline preskocen (puffs_msgif.h jiz opraveno) ---"
elif [ -n "$CMD" ] && [ -f "$P" ]; then
    mkdir -p "$OBJDIR"
    echo "--- baseline refuse.c (BEZ fixu; fail ocekavan) ---"
    rm -f "$OBJDIR/refuse.o" "$OBJDIR/refuse.pico"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/cl-base.log 2>&1
    rc=$?
    n_imp=$(grep -c "statvfs_to_puffs_statvfs" /tmp/cl-base.log || true)
    echo "    rc=$rc (1 ocekavano), statvfs_to_puffs_statvfs: $n_imp (>=1)"
    if [ "$rc" -ne 0 ] && [ "$n_imp" -ge 1 ]; then
        sed -n '1,6p' /tmp/cl-base.log | sed 's/^/      /'
    else
        echo "    FAIL: baseline refuse.c"
        FAIL=$((FAIL+1))
        sed -n '1,10p' /tmp/cl-base.log | sed 's/^/      /'
    fi
fi

echo "=== 2. fix: vlozit konverzni helpery za struct puffs_statvfs ==="
cat > /tmp/cl-helpers.txt << 'CLEOF'

#ifndef _KERNEL
#include <string.h>
#endif

static __inline void
statvfs_to_puffs_statvfs(const struct statvfs *s, struct puffs_statvfs *ps)
{
	ps->f_flag = s->f_flag;
	ps->f_bsize = s->f_bsize;
	ps->f_frsize = s->f_frsize;
	ps->f_iosize = s->f_iosize;

	ps->f_blocks = s->f_blocks;
	ps->f_bfree = s->f_bfree;
	ps->f_bavail = s->f_bavail;
	ps->f_bresvd = s->f_bresvd;

	ps->f_files = s->f_files;
	ps->f_ffree = s->f_ffree;
	ps->f_favail = s->f_favail;
	ps->f_fresvd = s->f_fresvd;

	ps->f_syncreads = s->f_syncreads;
	ps->f_syncwrites = s->f_syncwrites;

	ps->f_asyncreads = s->f_asyncreads;
	ps->f_asyncwrites = s->f_asyncwrites;

	ps->f_fsidx = s->f_fsidx;
	ps->f_fsid = s->f_fsid;
	ps->f_namemax = s->f_namemax;
	ps->f_owner = s->f_owner;

	memset(ps->f_spare, 0, sizeof(ps->f_spare));

	memcpy(ps->f_fstypename, s->f_fstypename, sizeof(ps->f_fstypename));
	memcpy(ps->f_mntonname, s->f_mntonname, sizeof(ps->f_mntonname));
	memcpy(ps->f_mntfromname, s->f_mntfromname, sizeof(ps->f_mntfromname));
}

static __inline void
puffs_statvfs_to_statvfs(const struct puffs_statvfs *ps, struct statvfs *s)
{
	s->f_flag = ps->f_flag;
	s->f_bsize = ps->f_bsize;
	s->f_frsize = ps->f_frsize;
	s->f_iosize = ps->f_iosize;

	s->f_blocks = ps->f_blocks;
	s->f_bfree = ps->f_bfree;
	s->f_bavail = ps->f_bavail;
	s->f_bresvd = ps->f_bresvd;

	s->f_files = ps->f_files;
	s->f_ffree = ps->f_ffree;
	s->f_favail = ps->f_favail;
	s->f_fresvd = ps->f_fresvd;

	s->f_syncreads = ps->f_syncreads;
	s->f_syncwrites = ps->f_syncwrites;

	s->f_asyncreads = ps->f_asyncreads;
	s->f_asyncwrites = ps->f_asyncwrites;

	s->f_fsidx = ps->f_fsidx;
	s->f_fsid = ps->f_fsid;
	s->f_namemax = ps->f_namemax;
	s->f_owner = ps->f_owner;

	memset(s->f_spare, 0, sizeof(s->f_spare));

	memcpy(s->f_fstypename, ps->f_fstypename, sizeof(s->f_fstypename));
	memcpy(s->f_mntonname, ps->f_mntonname, sizeof(s->f_mntonname));
	memcpy(s->f_mntfromname, ps->f_mntfromname, sizeof(s->f_mntfromname));
	memset(s->f_mntfromlabel, 0, sizeof(s->f_mntfromlabel));
}
CLEOF
if [ -f "$P" ]; then
    if [ ! -f "$P.pre-cl" ]; then
        cp "$P" "$P.pre-cl"
        echo "    zaloba: puffs_msgif.h.pre-cl"
    fi
    if [ "$already" -eq 1 ]; then
        echo "    puffs_msgif.h: helpery jiz pritomny (idempotence)"
    else
        awk '{
    print
    if (!done && $0 ~ /^[[:space:]]*char[[:space:]]+f_mntfromname\[_VFS_MNAMELEN\];/) {
        if ((getline nxt) > 0) {
            print nxt
            if (nxt ~ /^};$/) {
                while ((getline line < "/tmp/cl-helpers.txt") > 0) print line
                done = 1
            }
        }
    }
}' "$P" > "$P.tmp" && mv "$P.tmp" "$P"
        echo "    puffs_msgif.h: helpery vlozeny"
    fi
fi
if [ -f "$P" ]; then
    n_a=$(grep -c 'statvfs_to_puffs_statvfs' "$P" 2>/dev/null || true)
    n_b=$(grep -c 'puffs_statvfs_to_statvfs' "$P" 2>/dev/null || true)
    n_s=$(grep -c '#include <string.h>' "$P" 2>/dev/null || true)
    echo "    kontrola: statvfs_to_puffs_statvfs: $n_a (>=1), puffs_statvfs_to_statvfs: $n_b (>=1), string.h include: $n_s (>=1)"
    ok=1
    if [ "$n_a" -lt 1 ] || [ "$n_b" -lt 1 ] || [ "$n_s" -lt 1 ]; then ok=0; fi
    if [ "$ok" -eq 0 ]; then
        echo "    FAIL: po fixu neodpovida ocekavani"
        FAIL=$((FAIL+1))
    fi
fi
echo "=== 2a. odstranit f_mntfromlabel memset (MINIX struct statvfs tento clen nema; MAC labeling se na MINIX nepouziva; statvfs je kernel ABI — nezvetsovat) ==="
if [ -f "$P" ]; then
    n_lbl=$(grep -c 'f_mntfromlabel' "$P" 2>/dev/null || true)
    if [ "$n_lbl" -gt 0 ]; then
        if [ ! -f "$P.pre-cl3" ]; then
            cp "$P" "$P.pre-cl3"
            echo "    zaloba: puffs_msgif.h.pre-cl3"
        fi
        sed '/memset(s->f_mntfromlabel, 0, sizeof(s->f_mntfromlabel));/d' "$P" > "$P.tmp" && mv "$P.tmp" "$P"
        echo "    puffs_msgif.h: radek memset(s->f_mntfromlabel, ...) odstranen"
    else
        echo "    puffs_msgif.h: f_mntfromlabel jiz odstraneno (idempotence)"
    fi
    n_lbl=$(grep -c 'f_mntfromlabel' "$P" 2>/dev/null || true)
    echo "    kontrola: f_mntfromlabel v souboru: $n_lbl (0)"
    if [ "$n_lbl" -ne 0 ]; then
        echo "    FAIL: f_mntfromlabel stale pritomen"
        FAIL=$((FAIL+1))
    fi
fi
echo "=== 2b. destdir kopie (MUSI byt pred final testem — refuse.c bere hlavicku ze sysroot destdir) ==="
if [ -f "$P" ]; then
    if [ -f "$PD" ]; then
        if [ ! -f "$PD.pre-cl" ]; then
            cp "$PD" "$PD.pre-cl"
            echo "    zaloba: destdir puffs_msgif.h.pre-cl"
        fi
        if cmp -s "$P" "$PD"; then
            echo "    destdir kopie jiz shodna"
        else
            cp "$P" "$PD" && echo "    destdir kopie: usr/include/fs/puffs/puffs_msgif.h aktualizovana"
        fi
    else
        cp "$P" "$PD" && echo "    destdir kopie (nova): usr/include/fs/puffs/puffs_msgif.h"
    fi
    if cmp -s "$P" "$PD"; then
        echo "    kontrola cmp: shodne"
    else
        echo "    FAIL: destdir kopie se lisi"
        FAIL=$((FAIL+1))
    fi
fi

echo "=== 3. finalni test + aserce ==="
if [ -n "$CMD" ] && [ -f "$P" ]; then
    rm -f "$OBJDIR/refuse.o" "$OBJDIR/refuse.pico"
    ( cd "$OBJDIR" && eval "$CMD" ) > /tmp/cl-fin.log 2>&1
    rc=$?
    n_err=$(grep -c 'error:' /tmp/cl-fin.log || true)
    n_war=$(grep -c 'warning:' /tmp/cl-fin.log || true)
    echo "    final refuse.c: rc=$rc, chyby: $n_err, varoveni: $n_war"
    if [ "$rc" -eq 0 ] && [ "$n_err" -eq 0 ]; then
        :
    else
        echo "    FAIL: final refuse.c"
        FAIL=$((FAIL+1))
        sed -n '1,12p' /tmp/cl-fin.log | sed 's/^/      /'
    fi
    [ "$n_war" -gt 0 ] && echo "    POZOR: varoveni (podrobnosti vyse) — posoudit"
fi

echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- puffs_msgif.h: kontext vlozeni ---"
grep -n -B3 -A8 'statvfs_to_puffs_statvfs' "$P" 2>/dev/null | head -20
echo "--- census: kdo pouziva konverzni helpery (lib, sbin, usr.sbin, libexec) ---"
census_files=$(find "$TREE/lib" "$TREE/sbin" "$TREE/usr.sbin" "$TREE/libexec" -type f \( -name '*.c' -o -name '*.h' \) ! -name '*.pre-*' 2>/dev/null)
if [ -n "$census_files" ]; then
    echo "$census_files" | xargs grep -l 'statvfs_to_puffs_statvfs\|puffs_statvfs_to_statvfs' 2>/dev/null | head -10
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
    echo "VYSLEDEK: OK"
else
    echo "VYSLEDEK: FAIL ($FAIL)"
fi
exit "$FAIL"
