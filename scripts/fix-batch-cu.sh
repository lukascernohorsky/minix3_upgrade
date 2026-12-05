#!/bin/sh
# CU: ciste diagnostika po CT (build dospel k bozohttpd linku + ld.elf_so):
# A) bozohttpd link: undefined reference to `madvise' — upstream netbsd-11 ma
#    volani jiz pod #ifdef MADV_SEQUENTIAL (r. 943-945); MINIX zrejme definuje
#    makro, ale nema funkci v libc.
# B) ld.elf_so arch/i386/mdreloc.c:63: machine/lwp_private.h not found —
#    netbsd-11 v1.48 include novou hlavicku (x86/lwp_private.h, 2024-11) s
#    static inline __lwp_getprivate_fast() pouzitou v ___tls_get_addr (r. 367).
# C) lutok/atf chyby — klasifikace real vs kolateralni z kontextu logu.
# Zadne zmeny stromu. FreeBSD sh, VYSLEDEK + exit $FAIL.

set -u
TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
FAIL=0

echo "=== A. bozohttpd: undefined madvise ==="
echo "--- hosti bozohttpd.c r. 940-948 (kontext madvise) ---"
sed -n '940,948p' "$TREE/libexec/httpd/bozohttpd.c"
echo "--- madvise vyskyty v libexec/httpd (zdroje, bez zaloh) ---"
grep -rn 'madvise' "$TREE/libexec/httpd" --include='*.c' --include='*.h' 2>/dev/null | grep -v '\.pre-'
echo "--- MINIX libc: madvise symbol v destdir libc.a ---"
if [ -f "$DEST/usr/lib/libc.a" ]; then
  if nm "$DEST/usr/lib/libc.a" 2>/dev/null | grep -w madvise; then :; else echo "(madvise v libc.a NENI — potvrzeno)"; fi
fi
echo "--- MADV_* v sys/mman.h (destdir + strom) ---"
grep -n 'MADV' "$DEST/usr/include/sys/mman.h" 2>/dev/null || echo "(destdir sys/mman.h: zadne MADV)"
grep -n 'MADV' "$TREE/sys/sys/mman.h" 2>/dev/null | head -5
echo "--- je __minix definovano? (strom sys) ---"
grep -rn 'define[[:space:]]*__minix' "$TREE/sys/sys" "$TREE/sys/arch/i386/include" 2>/dev/null | head -5

echo "=== B. ld.elf_so mdreloc.c: machine/lwp_private.h ==="
echo "--- identita hostiho mdreloc.c (r. 55-70, RCSID) ---"
sed -n '55,70p' "$TREE/libexec/ld.elf_so/arch/i386/mdreloc.c"
echo "--- __minix v hostim mdreloc.c ---"
grep -n '__minix' "$TREE/libexec/ld.elf_so/arch/i386/mdreloc.c" 2>/dev/null | head -10
echo "--- lwp/tls hlavicky ve strome (i386/x86 include) ---"
ls "$TREE/sys/arch/i386/include" 2>/dev/null | grep -i 'lwp\|tls' || echo "(i386/include: nic lwp/tls)"
ls "$TREE/sys/arch/x86/include" 2>/dev/null | grep -i 'lwp\|tls' || echo "(x86/include: nic lwp/tls, nebo adresar chybi)"
echo "--- sys/tls.h ve strome: struct tls_tcb / __lwp_* ---"
if [ -f "$TREE/sys/sys/tls.h" ]; then
  grep -n 'tls_tcb\|__lwp_settcb\|__lwp_getprivate' "$TREE/sys/sys/tls.h" | head -10
else
  echo "(sys/sys/tls.h ve strome NEEXISTUJE)"
fi
echo "--- kdo pouziva __lwp_settcb/__lwp_getprivate (libc, ld.elf_so) ---"
grep -rln '__lwp_settcb\|__lwp_getprivate' "$TREE/lib/libc" "$TREE/libexec/ld.elf_so" 2>/dev/null | head -10
echo "--- destdir includes (machine, sys/tls.h) ---"
ls "$DEST/usr/include/machine" 2>/dev/null | grep -i 'lwp\|tls' || echo "(destdir machine: nic lwp/tls)"
if [ -f "$DEST/usr/include/sys/tls.h" ]; then
  grep -n 'tls_tcb\|__lwp' "$DEST/usr/include/sys/tls.h" | head -10
else
  echo "(destdir sys/tls.h NEEXISTUJE)"
fi

echo "=== C. lutok/atf: real vs kolateralni (kontext logu) ==="
echo "--- log 24540-24600 (bozohttpd link + mdreloc) ---"
sed -n '24540,24600p' "$LOG"
echo "--- log 24600-24665 (liblutok, atf-c++) ---"
sed -n '24600,24665p' "$LOG"

echo "=== VYSLEDEK ==="
echo "VYSLEDEK: OK (ciste diagnostika) — poslat cely vystup"
exit "$FAIL"
