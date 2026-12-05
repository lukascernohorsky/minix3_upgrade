#!/bin/sh
# davka BA: fix 3 net TU (data z diag AZ):
#   gethnamaddr.c: T_DNAME chybi v nameser_compat.h v1.6 (strom
#     i destdir) — nameser.h v1.25 ma ns_t_dname = 39 (r.333).
#     Fix: #define T_DNAME ns_t_dname (append na konec souboru,
#     #ifndef guard). Vitez = destdir nameser_compat.h.
#   getpeereid.c: SOL_LOCAL chybi v sys/un.h v1.56 (LOCAL_CREDS/
#     CONNWAIT/PEEREID + unpcbid jsou). Netbsd-11: SOL_LOCAL=0.
#     Fix: insert pred LOCAL_CREDS (uvnitr _NETBSD_SOURCE bloku).
#     Vitez = strom sys/sys/un.h.
#   getifaddrs.c: ifa_addrflags chybi v struct ifaddrs (ifaddrs.h
#     v1.5, vitez = destdir; netbsd-11 = POSLEDNI member za
#     ifa_data) + ifam_addrflags chybi v struct ifa_msghdr
#     (vitez = STROM sys/net/if.h — kernel header, struktura
#     neznama z diag; proto insert na KONEC structu pred }; —
#     offsety stavajicich memberu se nemeni; kernel + libc
#     sdileji stejny header = ABI konzistentni).
# Vse: zalohy .pre-ba, idempotentni, final test 3 TU rc=0 bez
# chyb i varoveni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

TUS="net/gethnamaddr.c net/getpeereid.c net/getifaddrs.c"
SUF=.pre-ba
FAIL=0

echo "=== 1. pre-test ==="
for t in $TUS; do
  echo "--- $t ---"
  head -1 "$t" | sed 's/^/    ver: /'
  out=$("$CC" -fsyntax-only -ferror-limit=500 $FLAGS "$t" 2>&1)
  printf '%s\n' "$out" | grep -o "use of undeclared identifier '[^']*'" | sed -e "s/use of undeclared identifier '//" -e "s/'\$//" | sort -u | sed 's/^/    chybi: /'
  printf '%s\n' "$out" | grep 'error:' | head -4 | sed 's/^/    /'
done

echo ""
echo "=== 2. nameser_compat.h: T_DNAME ==="
for f in "$TREE/include/arpa/nameser_compat.h" "$DEST/usr/include/arpa/nameser_compat.h"; do
  echo "--- $f ---"
  if [ ! -f "$f" ]; then
    echo "    neexistuje, preskakuji"
    continue
  fi
  echo "    ver: $(head -1 "$f" | tr -d '\t')"
  if grep -q 'T_DNAME' "$f"; then
    echo "    T_DNAME uz existuje, skip"
  else
    cp -p "$f" "$f$SUF"
    printf '#ifndef T_DNAME\n#define\tT_DNAME\tns_t_dname\n#endif /* T_DNAME */\n' >> "$f"
    echo "    T_DNAME pridano (append na konec)"
  fi
done

echo ""
echo "=== 3. sys/un.h: SOL_LOCAL ==="
for f in "$TREE/sys/sys/un.h" "$DEST/usr/include/sys/un.h"; do
  echo "--- $f ---"
  if [ ! -f "$f" ]; then
    echo "    neexistuje, preskakuji"
    continue
  fi
  echo "    ver: $(head -1 "$f" | tr -d '\t')"
  if grep -q 'SOL_LOCAL' "$f"; then
    echo "    SOL_LOCAL uz existuje, skip"
    continue
  fi
  ln=$(grep -nE '^#define[[:space:]]+LOCAL_CREDS' "$f" | head -1 | cut -d: -f1)
  if [ -z "$ln" ]; then
    echo "    CHYBA: LOCAL_CREDS nenalezen"
    FAIL=1
    continue
  fi
  cp -p "$f" "$f$SUF"
  { head -n "$((ln - 1))" "$f"
    printf '#define\tSOL_LOCAL\t0\t\t/* options level for getsockopt(2) */\n'
    tail -n "+$ln" "$f"; } > "$f.tmp" && mv "$f.tmp" "$f"
  echo "    SOL_LOCAL=0 pridano pred LOCAL_CREDS (r.$ln)"
done

echo ""
echo "=== 4. ifaddrs.h: ifa_addrflags ==="
for f in "$TREE/include/ifaddrs.h" "$DEST/usr/include/ifaddrs.h"; do
  echo "--- $f ---"
  if [ ! -f "$f" ]; then
    echo "    neexistuje, preskakuji"
    continue
  fi
  echo "    ver: $(head -1 "$f" | tr -d '\t')"
  if grep -q 'ifa_addrflags' "$f"; then
    echo "    ifa_addrflags uz existuje, skip"
    continue
  fi
  ln=$(grep -nE 'void[[:space:]]+\*ifa_data' "$f" | head -1 | cut -d: -f1)
  if [ -z "$ln" ]; then
    echo "    CHYBA: ifa_data nenalezen"
    FAIL=1
    continue
  fi
  cp -p "$f" "$f$SUF"
  { head -n "$ln" "$f"
    printf '\tunsigned int\t ifa_addrflags;\n'
    tail -n "+$((ln + 1))" "$f"; } > "$f.tmp" && mv "$f.tmp" "$f"
  echo "    ifa_addrflags pridano za ifa_data (r.$ln)"
done

echo ""
echo "=== 5. if.h: ifam_addrflags ==="
for f in "$TREE/sys/net/if.h" "$DEST/usr/include/net/if.h"; do
  echo "--- $f ---"
  if [ ! -f "$f" ]; then
    echo "    neexistuje, preskakuji"
    continue
  fi
  echo "    ver: $(head -1 "$f" | tr -d '\t')"
  has=$(awk '/struct[[:space:]]+ifa_msghdr[[:space:]]*\{/{inb=1} inb && /ifam_addrflags/{print "y"; exit} inb && /^};/{inb=0}' "$f")
  if [ -n "$has" ]; then
    echo "    ifam_addrflags uz v ifa_msghdr, skip"
    continue
  fi
  s=$(grep -nE 'struct[[:space:]]+ifa_msghdr[[:space:]]*\{' "$f" | head -1 | cut -d: -f1)
  if [ -z "$s" ]; then
    echo "    CHYBA: struct ifa_msghdr nenalezen"
    FAIL=1
    continue
  fi
  e=$(awk -v s="$s" 'NR > s && /^};/ { print NR; exit }' "$f")
  if [ -z "$e" ]; then
    echo "    CHYBA: konec ifa_msghdr nenalezen"
    FAIL=1
    continue
  fi
  cp -p "$f" "$f$SUF"
  { head -n "$((e - 1))" "$f"
    printf '\tint\tifam_addrflags;\t/* family specific address flags */\n'
    tail -n "+$e" "$f"; } > "$f.tmp" && mv "$f.tmp" "$f"
  echo "    ifam_addrflags pridano na konec ifa_msghdr (r.$((e - 1)) za, pred }; r.$e)"
done

echo ""
echo "=== 6. finalni test 3 net TU ==="
for t in $TUS; do
  out=$("$CC" -fsyntax-only $FLAGS "$t" 2>&1)
  rc=$?
  err=$(printf '%s\n' "$out" | grep -c 'error:')
  war=$(printf '%s\n' "$out" | grep -c 'warning:')
  if [ "$rc" -eq 0 ] && [ "$err" -eq 0 ] && [ "$war" -eq 0 ]; then
    echo "  $t: syntax OK (bez chyb i varoveni)"
  else
    echo "  $t: FAIL rc=$rc chyby=$err varoveni=$war"
    printf '%s\n' "$out" | grep 'error:' | head -4 | sed 's/^/      /'
    FAIL=1
  fi
done

echo ""
echo "=== 7. sanity ==="
for f in "$TREE/include/arpa/nameser_compat.h" "$DEST/usr/include/arpa/nameser_compat.h"; do
  [ -f "$f" ] && echo "  $f: $(grep -c 'T_DNAME' "$f")x T_DNAME, $(grep -c 'ns_t_dname' "$f")x ns_t_dname"
done
for f in "$TREE/sys/sys/un.h" "$DEST/usr/include/sys/un.h"; do
  [ -f "$f" ] && echo "  $f: $(grep -c 'SOL_LOCAL' "$f")x SOL_LOCAL, $(grep -c 'LOCAL_PEEREID' "$f")x LOCAL_PEEREID"
done
echo "  --- struct ifaddrs (destdir vitez) ---"
sed -n '/struct[[:space:]]ifaddrs[[:space:]]*{/,/};/p' "$DEST/usr/include/ifaddrs.h" | cat -A | sed 's/^/    /'
for f in "$TREE/sys/net/if.h" "$DEST/usr/include/net/if.h"; do
  if [ -f "$f" ]; then
    echo "  --- ifa_msghdr: $f ---"
    grep -n 'ifam_addrflags' "$f" | head -2 | sed 's/^/    /'
    sed -n '/struct[[:space:]]ifa_msghdr[[:space:]]*{/,/};/p' "$f" | cat -A | sed 's/^/    /'
  fi
done

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK — build pres GUI + diag"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit "$FAIL"
