#!/bin/sh
# davka BB: fix posix1e/acl_get.c:111:20 — use of undeclared
# identifier '_PC_ACL_NFS4'. Netbsd-11 (sys/sys/unistd.h v1.65)
# definuje za poslednim _PC_ define (_PC_MIN_HOLE_SIZE 15)
# blok:
#   #ifdef _NETBSD_SOURCE
#   #define _PC_ACL_PATH_MAX 16
#   #define _PC_ACL_NFS4 17
#   #endif
# Fix: insert tohoto bloku za POSLEDNI radek '#define _PC_*'
# v unistd.h (vitez i strom — durability), zalohy .pre-bb,
# idempotence pres _PC_ACL_NFS4, final test acl_get.c rc=0
# bez chyb i varoveni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

T=posix1e/acl_get.c
SUF=.pre-bb
FAIL=0

echo "=== 1. pre-test ==="
head -1 "$T" | sed 's/^/  ver: /'
out=$("$CC" -fsyntax-only -ferror-limit=500 $FLAGS "$T" 2>&1)
printf '%s\n' "$out" | grep -o "use of undeclared identifier '[^']*'" | sed -e "s/use of undeclared identifier '//" -e "s/'\$//" | sort -u | sed 's/^/    chybi: /'
printf '%s\n' "$out" | grep 'error:' | head -4 | sed 's/^/    /'

echo ""
echo "=== 2. unistd.h: _PC_ACL_NFS4 (+ _PC_ACL_PATH_MAX) ==="
for f in "$TREE/sys/sys/unistd.h" "$DEST/usr/include/sys/unistd.h"; do
  echo "--- $f ---"
  if [ ! -f "$f" ]; then
    echo "    neexistuje, preskakuji"
    continue
  fi
  echo "    ver: $(head -1 "$f" | tr -d '\t')"
  if grep -q '_PC_ACL_NFS4' "$f"; then
    echo "    _PC_ACL_NFS4 uz existuje, skip"
    continue
  fi
  ln=$(grep -nE '^#define[[:space:]]+_PC_' "$f" | tail -1 | cut -d: -f1)
  if [ -z "$ln" ]; then
    echo "    CHYBA: zadne _PC_ define nenalezeno"
    FAIL=1
    continue
  fi
  cp -p "$f" "$f$SUF"
  { head -n "$ln" "$f"
    printf '#ifdef _NETBSD_SOURCE\n#define\t_PC_ACL_PATH_MAX\t16\n#define\t_PC_ACL_NFS4\t17\n#endif\n'
    tail -n "+$((ln + 1))" "$f"; } > "$f.tmp" && mv "$f.tmp" "$f"
  echo "    blok pridan za posledni _PC_ define (r.$ln)"
done

echo ""
echo "=== 3. finalni test acl_get.c ==="
out=$("$CC" -fsyntax-only $FLAGS "$T" 2>&1)
rc=$?
err=$(printf '%s\n' "$out" | grep -c 'error:')
war=$(printf '%s\n' "$out" | grep -c 'warning:')
if [ "$rc" -eq 0 ] && [ "$err" -eq 0 ] && [ "$war" -eq 0 ]; then
  echo "  $T: syntax OK (bez chyb i varoveni)"
else
  echo "  $T: FAIL rc=$rc chyby=$err varoveni=$war"
  printf '%s\n' "$out" | grep 'error:' | head -4 | sed 's/^/      /'
  FAIL=1
fi

echo ""
echo "=== 4. sanity ==="
for f in "$TREE/sys/sys/unistd.h" "$DEST/usr/include/sys/unistd.h"; do
  if [ -f "$f" ]; then
    echo "  --- $f — posledni _PC_ region ---"
    ln=$(grep -nE '^#define[[:space:]]+_PC_' "$f" | tail -1 | cut -d: -f1)
    sed -n "${ln},$((ln + 4))p" "$f" | cat -A | sed 's/^/    /'
  fi
done

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK — build pres GUI + diag"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit "$FAIL"
