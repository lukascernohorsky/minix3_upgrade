#!/bin/sh
# davka AK: getsockopt2 — volano 6x sctp_sys_calls.c, ale ve
# strome NIKDE nedefinovano (AI/AJ grep). V netbsd-11 je
# getsockopt2 syscall (rjs, netbsd-9) deklarovany v
# sys/sys/socket.h r. 640 (prototyp IDENTICKY getsockopt) a jeho
# libc wrapper se GENERUJE ze sys/kern/syscalls.master — SRCS v
# net/Makefile.inc ho nema, v adresari .c neni. Strom pouziva
# rucne psane wrappery v minix/lib/libc/sys (sendto.c atd.),
# generovani nema → symbol ve stromove libc nikdy nevznikne →
# link selze.
# Vyznam: getsockopt2 pouziva JEN sctp kod; minix kernel SCTP
# nema, takze runtime je to mrtvy kod. Reseni = shim se stejnym
# prototypem, ktery zavola standardni getsockopt (jeho wrapper ve
# stromu existuje). SCTP sockopty pak selzou standardni cestou,
# nic jineho se nezmeni.
#   1. deklarace do stromoveho sys/sys/socket.h (vitez AI
#      reportu), jen chybi-li (zaloha .pre-ak) — zrusi
#      implicit-decl varovani
#   2. lib/libc/net/getsockopt2.c — shim volajici getsockopt
#   3. SRCS+= getsockopt2.c do stromoveho net/Makefile.inc, jen
#      chybi-li (zaloha .pre-ak; append na konec — SRCS se
#      akumuluje pred bsd.lib.mk)
#   4. retest syntax sctp_sys_calls.c (rc=0 BEZ varovani) +
#      syntax test getsockopt2.c + kontrola ze stromovy getsockopt
#      wrapper existuje (shim ho vola)
# Idempotentni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC=/usr/home/cerluk/Projekty/minix3/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang

SOCKH="$TREE/sys/sys/socket.h"
MKINC="$TREE/lib/libc/net/Makefile.inc"
G2="$TREE/lib/libc/net/getsockopt2.c"

[ -f "$SOCKH" ] || { echo "CHYBA: neni $SOCKH"; exit 1; }
[ -f "$MKINC" ] || { echo "CHYBA: neni $MKINC"; exit 1; }

echo "=== 1. deklarace getsockopt2 v socket.h ==="
if grep -q 'getsockopt2' "$SOCKH"; then
  echo "  uz je — nechavame"
else
  cp "$SOCKH" "$SOCKH.pre-ak" || { echo "CHYBA: zaloha selhala"; exit 1; }
  {
    printf '\n'
    printf 'int getsockopt2(int, int, int, void *__restrict, socklen_t * __restrict);\n'
  } >> "$SOCKH" || { echo "CHYBA: append selhal"; exit 1; }
  echo "  + deklarace pridana (zaloha socket.h.pre-ak)"
fi

echo ""
echo "=== 2. shim getsockopt2.c ==="
if [ -f "$G2" ]; then
  echo "  uz existuje — nechavame"
else
  {
    printf '#include <sys/cdefs.h>\n'
    printf '#include <sys/socket.h>\n'
    printf '\n'
    printf '__RCSID("$NetBSD: getsockopt2 shim (davka AK) $");\n'
    printf '\n'
    printf 'int\n'
    printf 'getsockopt2(int s, int level, int optname, void *__restrict buf,\n'
    printf '    socklen_t *__restrict bufsiz)\n'
    printf '{\n'
    printf '\treturn getsockopt(s, level, optname, buf, bufsiz);\n'
    printf '}\n'
  } > "$G2" || { echo "CHYBA: zapis getsockopt2.c"; exit 1; }
  echo "  + lib/libc/net/getsockopt2.c vytvoren"
fi

echo ""
echo "=== 3. SRCS v net/Makefile.inc ==="
if grep -q 'getsockopt2\.c' "$MKINC"; then
  echo "  uz je v SRCS — nechavame"
else
  cp "$MKINC" "$MKINC.pre-ak" || { echo "CHYBA: zaloha selhala"; exit 1; }
  printf 'SRCS+=\tgetsockopt2.c\n' >> "$MKINC" || { echo "CHYBA: append selhal"; exit 1; }
  echo "  + SRCS+= getsockopt2.c (zaloba Makefile.inc.pre-ak)"
fi

echo ""
echo "=== 4. syntax testy ==="
cd "$TREE/lib/libc" || { echo "CHYBA: cd lib/libc"; exit 1; }
FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -I$TREE/lib/libc -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008"

out1=$("$CC" -fsyntax-only $FLAGS net/sctp_sys_calls.c 2>&1)
rc1=$?
if [ "$rc1" -eq 0 ]; then
  echo "  sctp_sys_calls.c: syntax OK"
else
  echo "  sctp_sys_calls.c rc=$rc1:"
  echo "$out1" | grep -E 'error:|warning:' | head -10 | sed 's/^/    /'
fi
out2=$("$CC" -fsyntax-only $FLAGS net/getsockopt2.c 2>&1)
rc2=$?
if [ "$rc2" -eq 0 ]; then
  echo "  getsockopt2.c: syntax OK"
else
  echo "  getsockopt2.c rc=$rc2:"
  echo "$out2" | grep -E 'error:|warning:' | head -10 | sed 's/^/    /'
fi

echo ""
echo "=== 5. getsockopt wrapper kontrola (shim ho vola) ==="
gswrap=""
for c in "$TREE/minix/lib/libc/sys/getsockopt.c" "$TREE/lib/libc/net/getsockopt.c"; do
  if [ -f "$c" ]; then gswrap="$c"; fi
done
if [ -n "$gswrap" ]; then
  echo "  ok — getsockopt definovan v: $gswrap"
else
  echo "  POZOR: getsockopt.c wrapper nenalezen na beznych cestach"
  echo "  (hledat: grep -rn 'getsockopt' $TREE/minix/lib/libc/sys/)"
fi

echo ""
echo "=== sanity ==="
fail=0
grep -q 'getsockopt2' "$SOCKH" || { echo "  CHYBI deklarace v socket.h"; fail=1; }
[ -f "$G2" ] || { echo "  CHYBI getsockopt2.c"; fail=1; }
grep -q 'getsockopt2\.c' "$MKINC" || { echo "  CHYBI SRCS zaznam"; fail=1; }
if [ "$fail" -eq 1 ] || [ "$rc1" -ne 0 ] || [ "$rc2" -ne 0 ]; then
  echo "VYSLEDEK: FAIL"
  exit 1
fi
echo "VYSLEDEK: OK — pokracovat dalsim buildem"
