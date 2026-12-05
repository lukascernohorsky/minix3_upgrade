#!/bin/sh
# davka BH: build po BG selhal na malloc.o — malloc.c:832:5 a 834:5
# "expected expression". Caret vypis ukazuje roztrhany guard v imalloc:
#   #ifndef __minix
#       else if ((size + malloc_pagesize) >= (uintptr_t)page_dir)
#   #endif /* !__minix */
#   [tab]result = NULL;
# Na targetu (__minix definovane) guard vypusti jen podminku else-if,
# telo `result = NULL;` osiri a nasledujici `else if` (r. 832) ztrati
# predchudce => syntax error. Stejna trida vady jako db.c/madvise.
# Oprava A: presun telesa dovnitr guardu (pred #endif).
# Navic preventivne fix B: guard madvise (r. ~979). Pokud ma tvar
#   if (malloc_hint) / #if !defined(__minix) / madvise / #endif
# osiri na MINIX if a spolkne nasledujici prirazeni tail (tichá
# logicka chyba, kompilator ji neodhali). Fix B presune radku
# `if (malloc_hint)` dovnitr guardu (prohozeni 2 radku).
#   1. pre-test kompilace malloc.c (ocekavam 2 chyby expected expression)
#   2. vypis kontextu vsech __minix guardu
#   3. fix A + fix B (awk), zaloha .pre-bh, idempotence = bez zmeny
#   4. final test: rc=0/0 chyb/0 varoveni
#   5. sanity: kontrola zabohrani madvise, imalloc region, diff
# Pozor: warning wrterror -Wmissing-noreturn (r. 355) je benigni,
# ve FLAGS neni -Wmissing-noreturn, ve final testu se neobjevi.
# Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

F=stdlib/malloc.c
SUF=.pre-bh
FAIL=0

echo "=== 1. pre-test: kompilace malloc.c (ocekavam 2 chyby) ==="
"$CC" -O2 $FLAGS -c "$F" -o /tmp/bh-pre.o 2>/tmp/bh-pre.err
rc=$?
echo "    rc=$rc, chyby: $(grep -c 'error:' /tmp/bh-pre.err)"
grep 'error:' /tmp/bh-pre.err | sed 's/^/    /'
rm -f /tmp/bh-pre.o

echo ""
echo "=== 2. __minix guardy — kontexty pred fixem ==="
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /__minix/) {print "  " i ": " L[i]; for(k=1;k<=2;k++) if (i+k<=NR) print "  " (i+k) ": " L[i+k]; print "  ---"}}' "$F"

echo ""
echo "=== 3. fix A (imalloc else-if telo) + fix B (madvise if) ==="
awk '
{ L[NR] = $0 }
END {
  for (i = 1; i <= NR; i++) {
    # fix A: guard plni jen podminku else-if, telo osire pod #endif
    if (L[i] ~ /^#ifndef[[:space:]]__minix[[:space:]]*$/ &&
        L[i+1] ~ /else[[:space:]]if[[:space:]]*\(\(size[[:space:]]*\+[[:space:]]*malloc_pagesize\)[[:space:]]*>=[[:space:]]*\(uintptr_t\)page_dir\)/ &&
        L[i+2] ~ /^#endif/ &&
        L[i+3] ~ /^[[:space:]]*result[[:space:]]*=[[:space:]]*NULL;/) {
      print L[i]
      print L[i+1]
      print L[i+3]
      print L[i+2]
      i += 3
      continue
    }
    # fix B: if (malloc_hint) pred guardem osiri na MINIX
    if (L[i] ~ /^[[:space:]]*if[[:space:]]*\(malloc_hint\)[[:space:]]*$/ &&
        L[i+1] ~ /^#if[[:space:]]*!defined\(__minix\)/) {
      print L[i+1]
      print L[i]
      i += 1
      continue
    }
    print L[i]
  }
}' "$F" > "$F.bh" || { echo "CHYBA: awk selhalo"; exit 1; }

if diff -q "$F" "$F.bh" >/dev/null 2>&1; then
  echo "    bez zmeny (uz opraveno / pattern nenalezen)"
  rm -f "$F.bh"
else
  if [ ! -f "$F$SUF" ]; then
    cp -p "$F" "$F$SUF"
    echo "    zaloha: $F$SUF"
  fi
  mv "$F.bh" "$F"
  echo "    oprava provedena"
fi

echo ""
echo "=== 4. finalni test: kompilace malloc.c ==="
"$CC" -O2 $FLAGS -c "$F" -o /tmp/bh-fin.o 2>/tmp/bh-fin.err
rc=$?
echy=$(grep -c 'error:' /tmp/bh-fin.err)
var=$(grep -c 'warning:' /tmp/bh-fin.err)
echo "    rc=$rc, chyby: $echy, varoveni: $var"
grep 'error:' /tmp/bh-fin.err | sed 's/^/    /'
grep 'warning:' /tmp/bh-fin.err | sed 's/^/    /'
if [ "$rc" -ne 0 ] || [ "$echy" -ne 0 ] || [ "$var" -ne 0 ]; then
  FAIL=1
else
  echo "    syntax OK (bez chyb i varoveni)"
fi
rm -f /tmp/bh-fin.o

echo ""
echo "=== 5. sanity: madvise guard, imalloc region, diff ==="
awk '
{ L[NR] = $0 }
END {
  for (j = 1; j <= NR; j++) {
    if (L[j] ~ /madvise\(ptr, l, MADV_FREE\)/) {
      print "    kontext radku " j ":"
      for (k = j - 2; k <= j + 2; k++)
        if (k >= 1 && k <= NR)
          print "      " k ": " L[k]
      guard = 0
      if (L[j-1] ~ /^#if[[:space:]]*!defined\(__minix\)/) guard = 1
      if (L[j-1] ~ /if[[:space:]]*\(malloc_hint\)/ && L[j-2] ~ /^#if[[:space:]]*!defined\(__minix\)/) guard = 1
      end = 0
      if (L[j+1] ~ /^#endif/ || L[j+2] ~ /^#endif/ || L[j+3] ~ /^#endif/) end = 1
      if (guard == 0 || end == 0) {
        print "    FAIL: madvise neni spravne zabohrane"
        exit 1
      }
    }
  }
}' "$F" || FAIL=1

echo ""
echo "    imalloc po fixu:"
awk '/else if \(\(size \+ malloc_pagesize\) >= \(uintptr_t\)page_dir\)/ {found=NR} found && NR >= found-2 && NR <= found+3 {print "      " NR ": " $0}' "$F"

if [ -f "$F$SUF" ]; then
  echo ""
  echo "    diff proti zaloze:"
  diff -u "$F$SUF" "$F" | sed 's/^/      /' | head -30
else
  echo "    (zaloha neexistuje — beh bez zmeny)"
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK — build pres GUI + diag"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit "$FAIL"
