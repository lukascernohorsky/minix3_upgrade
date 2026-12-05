#!/bin/sh
# davka BR: build po BQ selhal jen na:
#   lib/libc/stdlib/malloc.c:284:12: error: unused variable 'malloc_hint'
#   [-Werror,-Wunused-variable]
# (localtime.o uz buildi — BQ fix funguje).
#
# PRICINA: blok kolem MADV_FREE je v netbsd-11 merge verze
#   #if !defined(__minix)
#   #ifndef MADV_FREE
#   #define MADV_FREE MADV_DONTNEED
#   #else
#   #undef MADV_FREE
#   #endif
#   #endif
# Na minixu se cely blok preskoci → MADV_FREE zustava definovane z
# netbsd-11 sys/mman.h → #if defined(MADV_FREE) deklaruje
# static int malloc_hint. Ale VSECHNA pouziti malloc_hint jsou mimo minix:
# case 'h' pod #if !defined(__minix), madvise ve free_pages pod
# #if !defined(__minix), a case 'H' je od BQ uvnitr vyrazene options
# smycky (MALLOC_NO_SYSCALLS) → v libminc (_LIBSYS) unused → -Werror.
# (V libc buildu se options smycka kompiluje → malloc_hint pouzito → OK.)
#
# Minix master (malloc.c v1.56) to resi: na __minix #undef MADV_FREE
# (→ malloc_hint vubec nedeclarovan) a guardem #if !defined(__minix)
# kolem OBou case 'h' i 'H'.
# Fix BR-1: #if defined(MADV_FREE) → #if defined(MADV_FREE) && !defined(__minix)
#           (malloc_hint se na minixu nedeclaruje; MADV_FREE makro zustava
#           definovane, ale makra -Wunused nesignalizuji)
# Fix BR-2: case 'H' obalit #if !defined(__minix) / #endif
#           (jinak by po BR-1 padal v libc buildu na undeclared)
# Obe upravy jsou prirozene idempotentni (vzory po zmene nematchuji /
# guard uz pritomne). Zalohy .pre-br. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"
NM="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-nm"

cd "$TREE" || { echo "CHYBA: neni $TREE"; exit 1; }

FMC=lib/libc/stdlib/malloc.c
SUF=.pre-br
FAIL=0

LF="-std=gnu99 --sysroot=$DEST -D_LIBMINC -I$TREE/lib/libc/include -I$TREE/lib/libc -I$TREE/lib/libc/gen -I$TREE/lib/libc/stdlib -I$TREE/lib/libc/time"
CSU="-I$TREE/lib/csu/common"
MNF="$CSU -D_LIBSYS -I$TREE/minix/include"

ctu() {
  "$CC" -O2 $2 -c "$1" -o /tmp/br-b.o 2>/tmp/br-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/br-b.err)
  _v=$(grep -c 'warning:' /tmp/br-b.err)
  echo "    $(basename "$1") [$3]: rc=$_rc, chyby: $_e, varoveni: $_v"
  grep -E 'error:|warning:' /tmp/br-b.err | sed 's/^/      /'
  rm -f /tmp/br-b.err
  if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ] || [ "$_v" -ne 0 ]; then
    return 1
  fi
  return 0
}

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

echo "=== 1. pre-test: vzory + baseline kompilace ==="
nA=$(grep -c '^#if defined(MADV_FREE)$' "$FMC")
nB=$(grep -c '^#if defined(MADV_FREE) && !defined(__minix)$' "$FMC")
nH=$(grep -c 'malloc_hint' "$FMC")
nHc=$(grep -c "case 'H': malloc_hint" "$FMC")
nHg=$(awk '/case .H.: malloc_hint/ { f = (L ~ /^#if !defined\(__minix\)$/) ? 1 : 0 } { L = $0 } END { if (f == "") f = 0; print f }' "$FMC")
echo "    malloc.c: MADV_FREE if: $nA (1), minix varianta: $nB (0), malloc_hint vyskytu: $nH (4)"
echo "    case 'H': pritomen: $nHc (1), guard pred nim: $nHg (0)"
if { [ "$nA" -ne 1 ] && [ "$nB" -ne 1 ]; } || [ "$nHc" -ne 1 ]; then
  echo "    FAIL: vzory nesedi (nA=$nA, nB=$nB, nHc=$nHc) — fixy se neprovedou"
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi
echo "--- baseline compile malloc.c (-D_LIBSYS; fail ocekavan: unused malloc_hint) ---"
"$CC" -O2 $LF $MNF -c "$FMC" -o /tmp/br-b0.o 2>/tmp/br-b0.err
_rc=$?
_e=$(grep -c 'error:' /tmp/br-b0.err)
echo "    rc=$_rc (1 ocekavano), chyby: $_e (1 na hostu)"
grep -E 'error:' /tmp/br-b0.err | sed 's/^/      /'
echo "--- baseline compile malloc.c (bez _LIBSYS; ok ocekavano) ---"
"$CC" -O2 $LF $CSU -c "$FMC" -o /tmp/br-b0.o 2>/tmp/br-b0.err
_rc=$?
_e=$(grep -c 'error:' /tmp/br-b0.err)
echo "    rc=$_rc (0 ocekavano), chyby: $_e (0)"
rm -f /tmp/br-b0.err /tmp/br-b0.o

echo ""
echo "=== 2. fixy ==="

# fix BR-1: malloc_hint nedeclarovat na minixu
if [ "$nB" -ge 1 ]; then
  echo "    malloc.c: MADV_FREE minix guard uz existuje"
else
  awk '
  { L[NR] = $0 }
  END {
    for (i = 1; i <= NR; i++) {
      if (L[i] ~ /^#if defined\(MADV_FREE\)$/) {
        print "#if defined(MADV_FREE) && !defined(__minix)"
        continue
      }
      print L[i]
    }
  }' "$FMC" > "$FMC.br" || { echo "CHYBA: awk fix BR-1 selhalo"; exit 1; }
  applyfix "$FMC" "$FMC.br"
fi

# fix BR-2: case 'H' pod guard (jako case 'h'; master styl)
awk '
{ L[NR] = $0 }
END {
  for (i = 1; i <= NR; i++) {
    if (L[i] ~ /^[[:space:]]*case .H.: malloc_hint[[:space:]]*=[[:space:]]*1; break;$/ &&
        L[i-1] !~ /^#if !defined\(__minix\)$/) {
      print "#if !defined(__minix)"
      print L[i]
      print "#endif /* !defined(__minix) */"
      continue
    }
    print L[i]
  }
}' "$FMC" > "$FMC.br2" || { echo "CHYBA: awk fix BR-2 selhalo"; exit 1; }
applyfix "$FMC" "$FMC.br2"

echo ""
echo "=== 3. finalni testy + aserce ==="
ctu "$FMC" "$LF $MNF" "libminc -D_LIBSYS"
mN=$("$NM" /tmp/br-b.o 2>/dev/null | grep -c '_malloc_message')
mP=$("$NM" /tmp/br-b.o 2>/dev/null | grep -c ' U panic$')
mX=$("$NM" /tmp/br-b.o 2>/dev/null | grep -cE ' U (getpagesize|readlink|issetugid|getenv|getuid|getgid)$')
mT=$("$NM" /tmp/br-b.o 2>/dev/null | grep -cE ' T (malloc|free|realloc|calloc|posix_memalign)$')
echo "    malloc.o(_LIBSYS): _malloc_message symboly=$mN (0), U panic=$mP (1), zakazane U=$mX (0), public T=$mT (5)"
if [ "$mN" -ne 0 ] || [ "$mP" -ne 1 ] || [ "$mX" -ne 0 ] || [ "$mT" -ne 5 ]; then
  echo "    FAIL: malloc.o(_LIBSYS) nm aserce"
  FAIL=1
fi
ctu "$FMC" "$LF $CSU" "bez _LIBSYS (netbsd/libc vetev)"
gA=$(grep -c '^#if defined(MADV_FREE) && !defined(__minix)$' "$FMC")
gH=$(awk '/case .H.: malloc_hint/ { f = (L ~ /^#if !defined\(__minix\)$/) ? 1 : 0 } { L = $0 } END { if (f == "") f = 0; print f }' "$FMC")
gHn=$(grep -c "case 'H': malloc_hint" "$FMC")
echo "    malloc.c: MADV_FREE minix guard: $gA (1), case 'H' guard: $gH (1), case 'H' pritomen: $gHn (1)"
if [ "$gA" -ne 1 ] || [ "$gH" -ne 1 ] || [ "$gHn" -ne 1 ]; then
  echo "    FAIL: grep aserce"
  FAIL=1
fi

echo ""
echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- malloc.c: MADV_FREE + malloc_hint region po fixu ---"
awk '/MADV_FREE|MADV_DONTNEED|malloc_hint/ {print NR": "$0}' "$FMC" | head -12 | sed 's/^/  /'
echo "--- malloc.c: case 'h'/'H' region po fixu ---"
awk "/case .h.:|case .H.:|__minix/ {print NR\": \"\$0}" "$FMC" | head -8 | sed 's/^/  /'
if [ -f "$FMC$SUF" ]; then
  echo ""
  echo "    diff malloc.c proti zaloze $SUF (stat):"
  diff -u "$FMC$SUF" "$FMC" | grep -E '^[-+]' | head -16 | sed 's/^/      /'
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
