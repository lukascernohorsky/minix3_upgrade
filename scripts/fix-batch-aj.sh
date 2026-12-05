#!/bin/sh
# davka AJ: po fixu IPPROTO_SCTP (AI) zbyva v syntax testu jedina
# chyba: 'use of undeclared identifier SIOCPEELOFF' (1 vyskyt,
# r. ~970 sctp_peeloff). V netbsd-11 definuje SIOCPEELOFF
# sys/sys/sockio.h r. 48:
#   #define SIOCPEELOFF       _IOWR('s', 10, int)
# (SCTP merge rjs 2018; stromovy sockio.h je minix-era a nema to).
# sockio.h inkluduje sys/socket.h — vitez AI reportu je stromovy
# sys/sys/socket.h, takze resolvovany sockio.h bude stromovy nebo
# destdir.
# Davka:
#   1. clang -M s flag setem z buildu — vitezni cesta sys/sockio.h
#   2. chybi-li v nem SIOCPEELOFF → append guardovane definice
#      identicke netbsd-11 (zaloha .pre-aj). _IOWR dodava
#      sys/ioccom.h, ktery sockio.h inkluduje standardne — pokud
#      by chybel, ukaze syntax retest.
#   3. retest syntax sctp_sys_calls.c — ocekavan rc=0 (zustava jen
#      getsockopt2 implicit-decl varovani)
#   4. report: kde ve strome je getsockopt2 deklarovan/definovan
#      (informacne — minix glue, mozny -Werror problem v compile
#      fazi libc)
# Idempotentni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC=/usr/home/cerluk/Projekty/minix3/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang

[ -x "$CC" ] || { echo "CHYBA: neni $CC"; exit 1; }
[ -f "$TREE/lib/libc/net/sctp_sys_calls.c" ] || { echo "CHYBA: neni sctp_sys_calls.c"; exit 1; }

cd "$TREE/lib/libc" || { echo "CHYBA: cd lib/libc"; exit 1; }
FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -I$TREE/lib/libc -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008"

split_includes() {
  tr ' \\' '\n'
}

echo "=== 1. resolvovany sys/sockio.h (clang -M) ==="
SIOH=$("$CC" -M $FLAGS net/sctp_sys_calls.c 2>/dev/null | split_includes | grep 'sys/sockio\.h$' | head -1)
if [ -z "$SIOH" ]; then
  echo "CHYBA: sockio.h se neresolvuje (socket.h ho neinkluduje?) — rucni vystup:"
  "$CC" -M $FLAGS net/sctp_sys_calls.c 2>&1 | head -10
  exit 1
fi
echo "  vitez: $SIOH"

echo ""
echo "=== 2. SIOCPEELOFF ==="
if grep -q 'SIOCPEELOFF' "$SIOH"; then
  echo "  uz je definovan — nic needituji"
else
  cp "$SIOH" "$SIOH.pre-aj" || { echo "CHYBA: zaloha selhala"; exit 1; }
  {
    printf '\n#ifndef SIOCPEELOFF\n'
    printf "#define SIOCPEELOFF\t_IOWR('s', 10, int)\n"
    printf '#endif\n'
  } >> "$SIOH" || { echo "CHYBA: append selhal"; exit 1; }
  echo "  + SIOCPEELOFF doplnen (zaloha .pre-aj)"
  case "$SIOH" in
    "$DEST"*) echo "  POZOR: vitez je v destdir (build-artifact — po smazani destdir rerun davky)" ;;
  esac
fi

echo ""
echo "=== 3. retest syntax ==="
out=$("$CC" -fsyntax-only $FLAGS net/sctp_sys_calls.c 2>&1)
rc=$?
if [ "$rc" -eq 0 ]; then
  echo "  syntax OK — sctp_sys_calls.c kompletni (rc=0)"
else
  echo "  rc=$rc; unique chyby:"
  echo "$out" | grep 'error:' | sed 's/^.*error: //' | sort | uniq -c | sort -rn | head -15 | sed 's/^/    /'
fi
echo "  unique varovani:"
echo "$out" | grep 'warning:' | sed 's/^.*warning: //' | sort -u | head -10 | sed 's/^/    /'

echo ""
echo "=== 4. getsockopt2 report (informacne) ==="
echo "  vyskyty getsockopt2 ve stromu (lib, minix, sys):"
grep -rn --include='*.h' --include='*.c' 'getsockopt2' "$TREE/lib/libc" "$TREE/lib/libpthread" "$TREE/sys/sys" 2>/dev/null | head -10 | sed 's/^/    /'
if [ -d "$TREE/minix" ]; then
  grep -rn --include='*.h' --include='*.c' 'getsockopt2' "$TREE/minix/lib" 2>/dev/null | head -10 | sed 's/^/    /'
fi

echo ""
echo "=== sanity ==="
fail=0
grep -q 'define[[:space:]]\+SIOCPEELOFF' "$SIOH" || { echo "  CHYBI define SIOCPEELOFF v $SIOH"; fail=1; }
grep -q '_IOWR' "$SIOH" || echo "  POZOR: sockio.h nepouziva _IOWR — syntax retest rozhodne"
echo "  vitez sockio.h: $SIOH"
if [ "$fail" -eq 1 ]; then
  echo "VYSLEDEK: FAIL"
  exit 1
fi
echo "VYSLEDEK: OK — pokracovat dalsim buildem"
