#!/bin/sh
# davka AZ: DIAGNOSTICKA, read-only — zadne zmeny souboru.
# Cil: 3 net TU fail: gethnamaddr.c T_DNAME undeclared (r.362),
# getpeereid.c SOL_LOCAL undeclared (r.60), getifaddrs.c chybi
# ifa_addrflags (struct ifaddrs) + ifam_addrflags (struct
# ifa_msghdr) (r.228). netbsd-11 data (overeno fetchem):
#   T_DNAME je v arpa/nameser_compat.h: #define T_DNAME ns_t_dname
#     (nameser.h enum ns_type: ns_t_dname = 39)
#   SOL_LOCAL je v sys/un.h (#if defined(_NETBSD_SOURCE)):
#     SOL_LOCAL=0, LOCAL_OCREDS=0x0001, LOCAL_CONNWAIT=0x0002,
#     LOCAL_PEEREID=0x0003, LOCAL_CREDS=0x0004 + struct unpcbid;
#     getpeereid.c v1.4 pouziva SOL_LOCAL + LOCAL_PEEREID
#   ifaddrs.h v1.8: ifa_addrflags = POSLEDNI member struct ifaddrs
#   net/if.h v1.308.2.1: ifa_msghdr = msglen/version/type/index/
#     flags/addrs/pid/addrflags/metric — INE poradi nez stara era;
#     pro fix rozhodne presna struktura host if.h (ABI offsety)
# Data k fixu:
#   1. chyby + identifikatory per TU
#   2. cat -A regiony kolem error radku
#   3. vitezne hlavicky per TU (-M)
#   4. kandidati strom + destdir: verze, T_DNAME/ns_t_dname,
#      SOL_LOCAL+LOCAL_*, struct ifaddrs + ifa_msghdr cat -A
# Vystup poslat cely. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

TUS="net/gethnamaddr.c net/getpeereid.c net/getifaddrs.c"

echo "=== 1. chyby per TU ==="
for t in $TUS; do
  echo "--- $t ---"
  head -1 "$t" | sed 's/^/    ver: /'
  out=$("$CC" -fsyntax-only -ferror-limit=500 $FLAGS "$t" 2>&1)
  printf '%s\n' "$out" | grep -o "use of undeclared identifier '[^']*'" | sed -e "s/use of undeclared identifier '//" -e "s/'\$//" | sort -u | sed 's/^/    chybi: /'
  printf '%s\n' "$out" | grep 'error:' | head -8 | sed 's/^/    /'
done

echo ""
echo "=== 2. cat -A regiony kolem error radku ==="
for t in $TUS; do
  out=$("$CC" -fsyntax-only $FLAGS "$t" 2>&1)
  L=$(printf '%s\n' "$out" | grep 'error:' | head -1 | sed "s/.*\([a-z0-9_]*\.c\):\([0-9][0-9]*\):.*/\2/" | head -1)
  if [ -n "$L" ] && [ "$L" -gt 2 ] 2>/dev/null; then
    echo "--- $t r.$((L - 2))-$((L + 2)) ---"
    sed -n "$((L - 2)),$((L + 2))p" "$t" | cat -A | sed 's/^/    /'
  else
    echo "--- $t: zadny error radek ---"
  fi
done

echo ""
echo "=== 3. vitezne hlavicky per TU (-M) ==="
for t in $TUS; do
  echo "--- $t ---"
  "$CC" -M $FLAGS "$t" 2>/dev/null | tr ' ' '\n' | grep -E '(/arpa/nameser_compat[.]h|/arpa/nameser[.]h$|/sys/un[.]h$|/ifaddrs[.]h$|/net/if[.]h$|/sys/socket[.]h$)' | sort -u | sed 's/^/    /'
done

echo ""
echo "=== 4. kandidati strom + destdir ==="

echo "--- arpa/nameser_compat.h ---"
for p in "$TREE/include/arpa/nameser_compat.h" "$DEST/usr/include/arpa/nameser_compat.h"; do
  if [ -f "$p" ]; then
    echo "  $p — ver: $(head -1 "$p" | tr -d '\t')"
    grep -n 'T_DNAME' "$p" | head -3 | sed 's/^/    /'
    echo "    (prazdny grep = T_DNAME chybi)"
  else
    echo "  $p: neexistuje"
  fi
done

echo "--- arpa/nameser.h: ns_t_dname v enum ---"
for p in "$TREE/include/arpa/nameser.h" "$DEST/usr/include/arpa/nameser.h"; do
  if [ -f "$p" ]; then
    echo "  $p — ver: $(head -1 "$p" | tr -d '\t')"
    grep -n 'ns_t_dname' "$p" | head -3 | sed 's/^/    /'
    echo "    (prazdny grep = ns_t_dname chybi)"
  else
    echo "  $p: neexistuje"
  fi
done

echo "--- sys/un.h: SOL_LOCAL + LOCAL_* + unpcbid ---"
for p in "$TREE/sys/sys/un.h" "$DEST/usr/include/sys/un.h"; do
  if [ -f "$p" ]; then
    echo "  $p — ver: $(head -1 "$p" | tr -d '\t')"
    grep -nE 'SOL_LOCAL|LOCAL_PEEREID|LOCAL_OCREDS|LOCAL_CREDS|LOCAL_CONNWAIT|unpcbid|unp_euid' "$p" | head -14 | sed 's/^/    /'
  else
    echo "  $p: neexistuje"
  fi
done

echo "--- ifaddrs.h: struct ifaddrs ---"
for p in "$TREE/include/ifaddrs.h" "$DEST/usr/include/ifaddrs.h"; do
  if [ -f "$p" ]; then
    echo "  $p — ver: $(head -1 "$p" | tr -d '\t')"
    sed -n '/struct[[:space:]]ifaddrs[[:space:]]*{/,/};/p' "$p" | head -14 | cat -A | sed 's/^/    /'
  else
    echo "  $p: neexistuje"
  fi
done

echo "--- net/if.h: struct ifa_msghdr + ifam_addrflags ---"
for p in "$TREE/include/net/if.h" "$DEST/usr/include/net/if.h"; do
  if [ -f "$p" ]; then
    echo "  $p — ver: $(head -1 "$p" | tr -d '\t')"
    grep -n 'ifam_addrflags' "$p" | head -3 | sed 's/^/    /'
    echo "    ifa_msghdr:"
    sed -n '/struct[[:space:]]ifa_msghdr[[:space:]]*{/,/};/p' "$p" | head -16 | cat -A | sed 's/^/    /'
  else
    echo "  $p: neexistuje"
  fi
done

echo ""
echo "VYSLEDEK: OK — poslat cely vystup (diagnostika, zadne zmeny)"
exit 0
