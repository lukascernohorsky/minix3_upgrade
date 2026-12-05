#!/bin/sh
# davka BI: build po BH selhal na 2 chybach:
#  1) lib/libc/time/strftime.c:757 duplicate case value '43' ('+' = 43).
#     Merge ponechal MINIX-era blok:
#       #if defined(__minix) / case '+' (c_fmt) / #endif
#     i netbsd-11 case '+' (date_fmt / "%a %b %e %H:%M:%S %Z %Y").
#     Fix A: MINIX-era blok (5 radku) smazan — zostava upstream
#     netbsd-11 chovani. Pozn.: meni to semantiku '+' z c_fmt na
#     date_fmt — runtime watch: vystup date(1).
#  2) destdir/usr/include/unistd.h:413 conflicting types for
#     '_syscall' (compile accept.c). namespace.h remapuje
#     `syscall` -> `_syscall`, takze prototyp `int syscall(int,...)`
#     koliduje s MINIX IPC primitivou `int _syscall(endpoint_t,
#     int, message *)` z lib.h. `__syscall` namespace.h NEREMAPUJE
#     (netbsd-11 namespace.h ma jen `#define syscall _syscall`),
#     tedy guardovat jen radek `int syscall(int, ...);`.
#     Fix B: #if !defined(__minix) okolo nej — stejny vzor jako
#     swapctl/swapon guard nad nim. Strom + destdir (identicke
#     kopie), durabilita: strom je zdroj pravdy pro make includes.
#   1. pre-test 2 TU (ocekavam 1 error u kazdeho)
#   2. vypis vadnych regionu
#   3. fix A (smazani MINIX-era bloku) + fix B (guard) — awk
#   4. final test 2 TU rc=0/0 chyb/0 varoveni
#   5. sanity: case '+' count == 1, regiony, diff, diag Makefile
# Zalohy .pre-bi, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

FS=time/strftime.c
FA="$TREE/minix/lib/libc/sys/accept.c"
FU="$TREE/include/unistd.h"
FD="$DEST/usr/include/unistd.h"
SUF=.pre-bi
FAIL=0

applyfix() {
  _file="$1"
  _tmp="$2"
  if diff -q "$_file" "$_tmp" >/dev/null 2>&1; then
    echo "    $(basename "$_file"): bez zmeny"
    rm -f "$_tmp"
  else
    if [ ! -f "$_file$SUF" ]; then
      cp -p "$_file" "$_file$SUF"
      echo "    zaloha: $(basename "$_file")$SUF"
    fi
    mv "$_tmp" "$_file"
    echo "    $(basename "$_file"): oprava provedena"
  fi
}

echo "=== 1. pre-test: 2 TU (ocekavam 1 error u kazdeho) ==="
for tu in "$FS" "$FA"; do
  "$CC" -O2 $FLAGS -c "$tu" -o /tmp/bi-pre.o 2>/tmp/bi-pre.err
  rc=$?
  echo "    $(basename "$tu"): rc=$rc, chyby: $(grep -c 'error:' /tmp/bi-pre.err)"
  grep 'error:' /tmp/bi-pre.err | sed 's/^/      /'
  rm -f /tmp/bi-pre.o
done

echo ""
echo "=== 2. vadne regiony pred fixem ==="
echo "--- strftime.c: kontext case '+' ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /case/ && L[i] ~ /\+/) {for(k=i-4;k<=i+4;k++) if(k>=1&&k<=NR) print "  " k ": " L[k]; print "  ---"}}' "$FS"
echo "--- include/unistd.h: kontext syscall ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /^int[[:space:]]+syscall\(/) {for(k=i-4;k<=i+4;k++) if(k>=1&&k<=NR) print "  " k ": " L[k]}}' "$FU"
echo "--- destdir/usr/include/unistd.h: kontext syscall ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /^int[[:space:]]+syscall\(/) {for(k=i-4;k<=i+4;k++) if(k>=1&&k<=NR) print "  " k ": " L[k]}}' "$FD"

echo ""
echo "=== 3. fix A (strftime MINIX-era blok) + fix B (unistd.h guard) ==="
awk '
{ L[NR] = $0 }
END {
  for (i = 1; i <= NR; i++) {
    # fix A: smazat MINIX-era blok case '+' (c_fmt), 5 radku
    if (L[i] ~ /^#if[[:space:]]defined\(__minix\)[[:space:]]*$/ &&
        L[i+1] ~ /case/ && L[i+1] ~ /\+/ &&
        L[i+2] ~ /_TIME_LOCALE/ &&
        L[i+3] ~ /^[[:space:]]*continue;[[:space:]]*$/ &&
        L[i+4] ~ /^#endif[[:space:]]\/\*[[:space:]]*defined\(__minix\)[[:space:]]*\*\/[[:space:]]*$/) {
      i += 4
      continue
    }
    print L[i]
  }
}' "$FS" > "$FS.bi" || { echo "CHYBA: awk fix A selhalo"; exit 1; }
applyfix "$FS" "$FS.bi"

for f in "$FU" "$FD"; do
  if [ ! -f "$f" ]; then
    echo "    $f: neexistuje, preskakuji"
    continue
  fi
  awk '
  { L[NR] = $0 }
  END {
    for (i = 1; i <= NR; i++) {
      # fix B: guard prototypu syscall — na MINIX neexistuje syscall(2)
      # a namespace.h remap ho na _syscall koliduje s lib.h
      if (L[i] ~ /^int[[:space:]]+syscall\(int,[[:space:]]*\.\.\.\);[[:space:]]*$/ &&
          L[i-1] !~ /^#if[[:space:]]*!defined\(__minix\)/) {
        print "#if !defined(__minix)"
        print L[i]
        print "#endif /* !defined(__minix) */"
        continue
      }
      print L[i]
    }
  }' "$f" > "$f.bi" || { echo "CHYBA: awk fix B selhalo"; exit 1; }
  applyfix "$f" "$f.bi"
done

echo ""
echo "=== 4. finalni test: 2 TU ==="
for tu in "$FS" "$FA"; do
  "$CC" -O2 $FLAGS -c "$tu" -o /tmp/bi-fin.o 2>/tmp/bi-fin.err
  rc=$?
  echy=$(grep -c 'error:' /tmp/bi-fin.err)
  var=$(grep -c 'warning:' /tmp/bi-fin.err)
  echo "    $(basename "$tu"): rc=$rc, chyby: $echy, varoveni: $var"
  grep 'error:' /tmp/bi-fin.err | sed 's/^/      /'
  grep 'warning:' /tmp/bi-fin.err | sed 's/^/      /'
  if [ "$rc" -ne 0 ] || [ "$echy" -ne 0 ] || [ "$var" -ne 0 ]; then
    FAIL=1
  else
    echo "    syntax OK (bez chyb i varoveni)"
  fi
  rm -f /tmp/bi-fin.o
done

echo ""
echo "=== 5. sanity ==="
nplus=$(grep -c "case '+'" "$FS")
echo "    strftime.c: pocet case '+' = $nplus (ocekavam 1)"
if [ "$nplus" -ne 1 ]; then
  echo "    FAIL: pocet case '+' != 1"
  FAIL=1
fi
echo "    strftime.c region po fixu:"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /case/ && L[i] ~ /\+/) {for(k=i-2;k<=i+3;k++) if(k>=1&&k<=NR) print "      " k ": " L[k]}}' "$FS"
echo ""
echo "    include/unistd.h region po fixu:"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /^int[[:space:]]+syscall\(/) {for(k=i-2;k<=i+2;k++) if(k>=1&&k<=NR) print "      " k ": " L[k]}}' "$FU"
echo "    destdir/usr/include/unistd.h region po fixu:"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /^int[[:space:]]+syscall\(/) {for(k=i-2;k<=i+2;k++) if(k>=1&&k<=NR) print "      " k ": " L[k]}}' "$FD"
if diff -q "$FU" "$FD" >/dev/null 2>&1; then
  echo "    strom a destdir unistd.h identicke"
else
  echo "    POZOR: strom a destdir unistd.h se LISI — poslat diff"
fi
for f in "$FS" "$FU" "$FD"; do
  if [ -f "$f$SUF" ]; then
    echo ""
    echo "    diff $(basename "$f") proti zaloze:"
    diff -u "$f$SUF" "$f" | sed 's/^/      /' | head -25
  fi
done
echo ""
echo "    diag: syscall v libc buildu (watch pro link fazi):"
grep -n 'syscall' "$TREE/lib/libc/Makefile" 2>/dev/null | sed 's/^/      Makefile: /'
ls "$TREE/lib/libc/sys" 2>/dev/null | grep 'syscall' | sed 's/^/      lib\/libc\/sys\/: /'
ls "$TREE/minix/lib/libc/sys" 2>/dev/null | grep 'syscall' | sed 's/^/      minix\/lib\/libc\/sys\/: /'

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK — build pres GUI + diag"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit "$FAIL"
