#!/bin/sh
# davka BQ: build po BP selhal v minix/lib/libminc na dvou souborech:
#
# 1) lib/libc/time/localtime.c:1609: error: implicit declaration of
#    'tzset_unlocked' + 1625: conflicting types.
#    PRICINA: netbsd-11 tzcode pridal tzset_unlocked(); private.h ji
#    deklaruje POUZE pod #ifdef _LIBC (s remapem na __tzset_unlocked50).
#    libc build ma -D_LIBC, libminc build ne (ma -D_LIBMINC) — deklarace
#    chybi. Fix BQ-1 (lib/libc/time/private.h): deklarace pro
#    __minix && !_LIBC. Ciste na jednom miste, pokryva i pripadne dalsi
#    importy time zdroju. Host-tools (zic/zdump na FreeBSD) __minix
#    nedefinuji, libc build ma _LIBC — oba nezasaženy.
#
# 2) lib/libc/stdlib/malloc.c:354+: "expected parameter declarator",
#    "static declaration of 'panic' follows non-static declaration",
#    "use of undeclared identifier 'p'"...
#    PRICINA: libminc kompiluje malloc.c s CPPFLAGS.malloc.c+= -D_LIBSYS.
#    Top-of-file _LIBSYS blok definuje makra
#      #define wrterror(w) panic("libminc malloc error: %s\n", w)
#      #define wrtwarning(w) printf("libminc malloc warning: %s\n", w)
#    a take #define MALLOC_NO_SYSCALLS. Minix master (malloc.c v1.56) ma
#    proto v tele #ifndef MALLOC_NO_SYSCALLS kolem definic
#    wrtmessage/_malloc_message/wrterror/wrtwarning a kolem options
#    smycky v malloc_init (readlink/getenv/_malloc_options), plus
#    PAGE_SIZE misto sysconf/getpagesize. Pri netbsd-11 merge (v1.60.10.1)
#    se tyto ochrany ZTRATILY: makra ted rozbiji staticke definice
#    wrterror/wrtwarning (r.354/363), a i po jejich oprave by malloc.o
#    referencoval readlink/getpagesize/issetugid, ktere libminc nema.
#    Fix BQ-2: vratit MALLOC_NO_SYSCALLS ochrany z masteru do netbsd-11
#    tela: 3x #ifndef + 3x #endif (2 s komentarem) + #else/PAGE_SIZE blok.
#
# Baseline: private.h guard 0x, malloc.c MALLOC_NO_SYSCALLS 1x (jen define).
# Po fixu: private.h guard 1x + deklarace, malloc.c MALLOC_NO_SYSCALLS 7x.
# Zalohy .pre-bq, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"
NM="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-nm"

cd "$TREE" || { echo "CHYBA: neni $TREE"; exit 1; }

FPH=lib/libc/time/private.h
FMC=lib/libc/stdlib/malloc.c
FLT=lib/libc/time/localtime.c
FMK=minix/lib/libminc/Makefile
SUF=.pre-bq
FAIL=0

LF="-std=gnu99 --sysroot=$DEST -D_LIBMINC -I$TREE/lib/libc/include -I$TREE/lib/libc -I$TREE/lib/libc/gen -I$TREE/lib/libc/stdlib -I$TREE/lib/libc/time"
CSU="-I$TREE/lib/csu/common"
MNF="$CSU -D_LIBSYS -I$TREE/minix/include"

ctu() {
  "$CC" -O2 $2 -c "$1" -o /tmp/bq-b.o 2>/tmp/bq-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bq-b.err)
  _v=$(grep -c 'warning:' /tmp/bq-b.err)
  echo "    $(basename "$1") [$3]: rc=$_rc, chyby: $_e, varoveni: $_v"
  grep -E 'error:|warning:' /tmp/bq-b.err | sed 's/^/      /'
  rm -f /tmp/bq-b.err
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
nPH=$(grep -c 'tzset_unlocked' "$FPH")
nPHg=$(grep -c '^#if defined(__minix) && !defined(_LIBC)$' "$FPH")
nMC=$(grep -c 'MALLOC_NO_SYSCALLS' "$FMC")
nMCw=$(grep -c '^#define wrterror(w) panic' "$FMC")
nLT=$(grep -c 'tzset_unlocked' "$FLT")
nMK=$(grep -c '^CPPFLAGS.malloc.c+= -D_LIBSYS$' "$FMK")
echo "    private.h tzset_unlocked: $nPH (3), minix guard: $nPHg (0)"
echo "    malloc.c MALLOC_NO_SYSCALLS: $nMC (1), wrterror macro: $nMCw (1)"
echo "    localtime.c tzset_unlocked: $nLT (6), libminc -D_LIBSYS: $nMK (1)"
if [ "$nMC" -ne 1 ] && [ "$nPHg" -eq 0 ]; then
  echo "    POZOR: malloc.c uz ma $nMC vyskytu MALLOC_NO_SYSCALLS (fix castecne?)"
fi
echo "--- baseline compile malloc.c (-D_LIBSYS; fail ocekavan: wrterror/panic) ---"
"$CC" -O2 $LF $MNF -c "$FMC" -o /tmp/bq-b0.o 2>/tmp/bq-b0.err
_rc=$?
_e=$(grep -c 'error:' /tmp/bq-b0.err)
echo "    rc=$_rc (1 ocekavano), chyby: $_e (9 na hostu)"
grep -E 'error:' /tmp/bq-b0.err | head -6 | sed 's/^/      /'
echo "--- baseline compile localtime.c (fail ocekavan: implicit tzset_unlocked) ---"
"$CC" -O2 $LF $CSU -c "$FLT" -o /tmp/bq-b0.o 2>/tmp/bq-b0.err
_rc=$?
_e=$(grep -c 'error:' /tmp/bq-b0.err)
echo "    rc=$_rc (1 ocekavano), chyby: $_e (1; bez -Werror je implicit-decl warning — real build ho ma jako error)"
grep -E 'error:' /tmp/bq-b0.err | head -4 | sed 's/^/      /'
rm -f /tmp/bq-b0.err /tmp/bq-b0.o

echo ""
echo "=== 2. fixy ==="

# fix BQ-1: private.h — deklarace tzset_unlocked pro __minix bez _LIBC
if [ "$nPHg" -ge 1 ]; then
  echo "    private.h: minix tzset_unlocked deklarace uz existuje"
else
  awk '
  { L[NR] = $0 }
  END {
    ins = 0
    for (i = 1; i <= NR; i++) {
      if (L[i] ~ /^#endif \/\* !defined PRIVATE_H \*\/[[:space:]]*$/ && ins == 0) {
        print "#if defined(__minix) && !defined(_LIBC)"
        print "/* MINIX3: netbsd-11 tzcode added tzset_unlocked(); declared above only"
        print " * under _LIBC (with __tzset_unlocked50 remap). libminc imports"
        print " * localtime.c without _LIBC and needs the plain declaration. */"
        print "void tzset_unlocked(void);"
        print "#endif"
        ins = 1
      }
      print L[i]
    }
  }' "$FPH" > "$FPH.bq" || { echo "CHYBA: awk fix BQ-1 selhalo"; exit 1; }
  applyfix "$FPH" "$FPH.bq"
fi

# fix BQ-2: malloc.c — vratit MALLOC_NO_SYSCALLS ochrany (jako minix master)
if [ "$nMC" -ge 7 ]; then
  echo "    malloc.c: MALLOC_NO_SYSCALLS ochrany uz existuji"
else
  awk '
  { L[NR] = $0 }
  END {
    skip2 = 0
    for (i = 1; i <= NR; i++) {
      if (skip2 == 1) { skip2 = 0; continue }
      # TA: otevrit guard pred definicemi wrt* funkci
      if (L[i] ~ /^static void \*irealloc\(void \*ptr, size_t size\);$/ &&
          L[i+2] ~ /^static void$/ && L[i+3] ~ /^wrtmessage\(/) {
        print L[i]
        print ""
        print "#ifndef MALLOC_NO_SYSCALLS"
        continue
      }
      # TB: uzavrit wrt* blok pred map_pages dokumentacnim komentar em
      if (L[i] ~ /^\/\*$/ && L[i+1] ~ /^ \* Allocate a number of pages from the OS$/) {
        print "#endif /* !MALLOC_NO_SYSCALLS */"
        print ""
        print L[i]
        continue
      }
      # TC: malloc_init — lokalni promenne options smycky pod guard
      if (L[i] ~ /^    const char \*p;$/ && L[i-2] ~ /^malloc_init\(void\)$/) {
        print "#ifndef MALLOC_NO_SYSCALLS"
        print L[i]
        continue
      }
      # TD: uzavrit promenne, otevrit guard pred pagesize blokem
      if (L[i] ~ /^    ssize_t j;$/ && L[i+1] ~ /^    int serrno = errno;$/) {
        print L[i]
        print "#endif"
        print L[i+1]
        print "#ifndef MALLOC_NO_SYSCALLS"
        skip2 = 1
        continue
      }
      # TE: getpagesize vs PAGE_SIZE
      if (L[i] ~ /^    malloc_pagesize = getpagesize\(\);$/) {
        print L[i]
        print "#else"
        print "    malloc_pagesize = PAGE_SIZE;"
        print "#endif"
        continue
      }
      # TF: options smycka (readlink/getenv/issetugid) pod guard
      if (L[i] ~ /^    for \(i = 0; i < 3; i\+\+\) \{$/) {
        print "#ifndef MALLOC_NO_SYSCALLS"
        print L[i]
        continue
      }
      # TG: uzavrit guard options smycky
      if (L[i] ~ /^    UTRACE\(0, 0, 0\);$/) {
        print "#endif /* !MALLOC_NO_SYSCALLS */"
        print ""
        print L[i]
        continue
      }
      print L[i]
    }
  }' "$FMC" > "$FMC.bq" || { echo "CHYBA: awk fix BQ-2 selhalo"; exit 1; }
  applyfix "$FMC" "$FMC.bq"
fi

echo ""
echo "=== 3. finalni testy + aserce ==="
ctu "$FLT" "$LF $CSU" "libminc"
tzS=$("$NM" /tmp/bq-b.o 2>/dev/null | grep -cE ' T (tzset|__tzset50)$')
tzV=$("$NM" /tmp/bq-b.o 2>/dev/null | grep -E ' T (tzset|__tzset50)$' | head -1)
tzU=$("$NM" /tmp/bq-b.o 2>/dev/null | grep -c ' U tzset_unlocked$')
tzD=$("$NM" /tmp/bq-b.o 2>/dev/null | grep -c ' T tzset_unlocked$')
"$NM" /tmp/bq-b.o 2>/dev/null | grep 'tzset' | sed 's/^/      /'
echo "    localtime.o: tzset export: [$tzV] (>=1; __tzset50 = netbsd-11 namespace.h remap, ok)"
echo "    localtime.o: U tzset_unlocked=$tzU (0), T tzset_unlocked=$tzD (1)"
if [ "$tzS" -lt 1 ] || [ "$tzU" -ne 0 ] || [ "$tzD" -ne 1 ]; then
  echo "    FAIL: localtime.o nm aserce"
  FAIL=1
fi
ctu "$FMC" "$LF $MNF" "libminc -D_LIBSYS"
mN=$("$NM" /tmp/bq-b.o 2>/dev/null | grep -c '_malloc_message')
mP=$("$NM" /tmp/bq-b.o 2>/dev/null | grep -c ' U panic$')
mX=$("$NM" /tmp/bq-b.o 2>/dev/null | grep -cE ' U (getpagesize|readlink|issetugid|getenv|getuid|getgid)$')
mT=$("$NM" /tmp/bq-b.o 2>/dev/null | grep -cE ' T (malloc|free|realloc|calloc|posix_memalign)$')
"$NM" /tmp/bq-b.o 2>/dev/null | grep -E 'U panic|T malloc|T free' | sed 's/^/      /'
echo "    malloc.o(_LIBSYS): _malloc_message symboly=$mN (0), U panic=$mP (1), zakazane U=$mX (0), public T=$mT (5)"
if [ "$mN" -ne 0 ] || [ "$mP" -ne 1 ] || [ "$mX" -ne 0 ] || [ "$mT" -ne 5 ]; then
  echo "    FAIL: malloc.o(_LIBSYS) nm aserce"
  FAIL=1
fi
ctu "$FMC" "$LF $CSU" "bez _LIBSYS (netbsd vetev)"
gPH1=$(grep -c '^#if defined(__minix) && !defined(_LIBC)$' "$FPH")
gPH2=$(grep -c 'void tzset_unlocked(void);' "$FPH")
gMC=$(grep -c 'MALLOC_NO_SYSCALLS' "$FMC")
echo "    private.h minix guard: $gPH1 (1), tzset_unlocked deklarace: $gPH2 (2)"
echo "    malloc.c MALLOC_NO_SYSCALLS: $gMC (7)"
if [ "$gPH1" -ne 1 ] || [ "$gPH2" -ne 2 ] || [ "$gMC" -ne 7 ]; then
  echo "    FAIL: grep aserce"
  FAIL=1
fi

echo ""
echo "=== 4. sanity + diag (poslat cely vystup) ==="
echo "--- private.h konec po fixu ---"
tail -10 "$FPH" | sed 's/^/  /'
echo "--- malloc.c: MALLOC_NO_SYSCALLS ochrany (grep -n) ---"
grep -n 'MALLOC_NO_SYSCALLS' "$FMC" | sed 's/^/  /'
echo "--- malloc.c: malloc_init po fixu ---"
awk '/^malloc_init\(void\)$/{f=1} f{print NR": "$0; c++} c>22{exit}' "$FMC" | sed 's/^/  /'
if [ -f "$FPH$SUF" ]; then
  echo ""
  echo "    diff private.h proti zaloze $SUF:"
  diff -u "$FPH$SUF" "$FPH" | sed 's/^/      /' | head -20
fi
if [ -f "$FMC$SUF" ]; then
  echo ""
  echo "    diff malloc.c proti zaloze $SUF (stat):"
  diff -u "$FMC$SUF" "$FMC" | grep -E '^[-+]' | head -24 | sed 's/^/      /'
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
