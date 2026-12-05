#!/bin/sh
# davka AU: lib/libc/hash/hmac.c — 5 chyb: MD4_BLOCK_LENGTH,
# MD5_BLOCK_LENGTH, RMD160_BLOCK_LENGTH, SHA1_BLOCK_LENGTH
# (use of undeclared identifier) + kaskada 'sizeof' na r. 107
# (incomplete struct hmac[] — nasledek, po fixu konstant zmizi).
# Pricina: netbsd-11 ma *_BLOCK_LENGTH v sys/sys/{md4,md5,rmd160,
# sha1}.h (vsechny 64); minix-era vitezne hlavicky konstanty nemaji
# (md2.h/sha2.h uz ano — hmac.c prosly). Fix: append guardovanych
# #define do VITEZNYCH hlavicek (cesta zjistena pres -M, ne
# hardcode; vitezem muze byt i destdir/usr/include kopie — strom
# libc include md*.h nema) + durability append do vsech stromovych
# kopi (find) + destdir sync. Pozn.: fix v destdir je build
# artifact — pri reinstalaci destdir rerunnout davku.
# Idempotentni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FAILED=""

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

echo "=== 0. info ==="
ls hash/hmac*.c 2>/dev/null | sed 's/^/    /'
head -1 hash/hmac.c | sed 's/^/    /'

echo ""
echo "=== 1. pre-test: chybejici identifikatory ==="
out=$("$CC" -fsyntax-only -ferror-limit=500 $FLAGS hash/hmac.c 2>&1)
rc=$?
miss=$(printf '%s\n' "$out" | grep -o "use of undeclared identifier '[^']*'" | sed -e "s/use of undeclared identifier '//" -e "s/'\$//" | sort -u)
if [ -n "$miss" ]; then
  echo "  chybi:"
  printf '%s\n' "$miss" | sed 's/^/    /'
else
  echo "  zadne chybejici identifikatory — nic ke fixu"
fi
echo "  rc=$rc"

echo ""
echo "=== 2. vitezne hlavicky (-M) ==="
INC=$("$CC" -M $FLAGS hash/hmac.c 2>/dev/null | tr ' ' '\n' | grep -E '/(md4|md5|rmd160|sha1)[.]h$' | sort -u)
if [ -z "$INC" ]; then
  echo "  POZOR: -M nenasel zadnou z md4/md5/rmd160/sha1 hlavicek"
else
  printf '%s\n' "$INC" | sed 's/^/    /'
fi

echo ""
echo "=== 3. appends do viteznych hlavicek ==="
add_const() {
  h=$1
  name=$2
  if grep -Eq "#define[[:space:]]+$name([[:space:]]|$)" "$h"; then
    echo "  $h: $name uz definovano"
    return 0
  fi
  if [ ! -f "$h.pre-au" ]; then
    cp "$h" "$h.pre-au" || { echo "  $h: zaloha selhala"; FAILED="$FAILED au:backup:$h"; return 1; }
  fi
  {
    printf '\n'
    printf '/* fix-batch-au: %s (netbsd-11 sys/sys/%s) */\n' "$name" "$(basename "$h")"
    printf '#ifndef %s\n' "$name"
    printf '#define\t%s\t64\n' "$name"
    printf '#endif\n'
  } >> "$h" || { echo "  $h: append selhal"; FAILED="$FAILED au:append:$h"; return 1; }
  echo "  $h: + $name (zaloha .pre-au)"
  return 0
}
for h in $INC; do
  b=$(basename "$h")
  case "$b" in
  md4.h) add_const "$h" MD4_BLOCK_LENGTH || FAILED="$FAILED au:md4" ;;
  md5.h) add_const "$h" MD5_BLOCK_LENGTH || FAILED="$FAILED au:md5" ;;
  rmd160.h) add_const "$h" RMD160_BLOCK_LENGTH || FAILED="$FAILED au:rmd160" ;;
  sha1.h) add_const "$h" SHA1_BLOCK_LENGTH || FAILED="$FAILED au:sha1" ;;
  *) echo "  $h: neznama hlavicka — preskakuji" ;;
  esac
done
if [ -z "$INC" ]; then
  echo "  nic ke fixu (INC prazdny)"
fi

echo ""
echo "=== 4. durability: stromove kopie (find) ==="
DUR_PAIRS="md4.h:MD4_BLOCK_LENGTH md5.h:MD5_BLOCK_LENGTH rmd160.h:RMD160_BLOCK_LENGTH sha1.h:SHA1_BLOCK_LENGTH"
for pair in $DUR_PAIRS; do
  b=${pair%%:*}
  c=${pair##*:}
  found=$(find "$TREE" -name "$b" -not -path "*/obj/*" 2>/dev/null | sort)
  if [ -z "$found" ]; then
    echo "  $b: stromova kopie nenalezena (fix zustava jen ve vitezi/destdir)"
  else
    printf '%s\n' "$found" | sed 's/^/    nalezeno: /'
    for s in $found; do
      add_const "$s" "$c" || FAILED="$FAILED au:dur:$b"
    done
  fi
done

echo ""
echo "=== 5. destdir kopie ==="
for b in md4.h md5.h rmd160.h sha1.h; do
  d="$DEST/usr/include/$b"
  src=$(printf '%s\n' $INC | grep "/$b\$" | head -1)
  if [ -n "$src" ] && [ -f "$d" ]; then
    if [ "$src" = "$d" ]; then
      echo "  $b: zdroj je sam destdir — nic ke kopirovani"
      continue
    fi
    if [ ! -f "$d.pre-au" ]; then
      cp "$d" "$d.pre-au" || { echo "  $d: zaloha selhala"; FAILED="$FAILED au:dbak:$b"; continue; }
    fi
    cp "$src" "$d" && echo "  $d: aktualizovano z $src" || { echo "  $d: kopie selhala"; FAILED="$FAILED au:dcp:$b"; }
  else
    echo "  $b: destdir kopie neni (preskakuji)"
  fi
done

echo ""
echo "=== 6. finalni test hash/hmac.c ==="
out=$("$CC" -fsyntax-only $FLAGS hash/hmac.c 2>&1)
rc=$?
w=$(printf '%s\n' "$out" | grep -c 'warning:')
if [ $rc -eq 0 ] && [ "$w" -eq 0 ]; then
  echo "  hash/hmac.c: syntax OK (bez varoveni)"
else
  echo "  hash/hmac.c: rc=$rc, varoveni=$w"
  printf '%s\n' "$out" | grep -E 'error:|warning:' | head -10 | sed 's/^/    /'
  FAILED="$FAILED hmac:final(rc=${rc},w=${w})"
fi

echo ""
echo "=== sanity ==="
ok=1
for pair in md4.h:MD4_BLOCK_LENGTH md5.h:MD5_BLOCK_LENGTH rmd160.h:RMD160_BLOCK_LENGTH sha1.h:SHA1_BLOCK_LENGTH; do
  b=${pair%%:*}
  c=${pair##*:}
  h=$(printf '%s\n' $INC | grep "/$b\$" | head -1)
  if [ -n "$h" ]; then
    grep -q "#define[[:space:]]*$c" "$h" && echo "  $h: $c ok" || { echo "  $h: $c CHYBI"; ok=0; }
  fi
done
[ "$ok" -eq 1 ] || FAILED="$FAILED sanity"
if [ -n "$FAILED" ]; then
  echo "  neprojdene polozky:$FAILED"
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi
echo "VYSLEDEK: OK — build pres GUI + diag"
exit 0
