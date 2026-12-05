#!/bin/sh
# davka AY: fix locale TU (mbrtoc16/c16rtomb/c8rtomb/mbrtoc8) —
# NBBY + uintmax_t undeclared v expanzi __BITS. Pricina (viz AX):
# strom sys/sys/cdefs.h = netbsd v1.126 (2015, era v1.121):
#   __BIT(__n) = ((uintmax_t)(__n) >= NBBY * sizeof(uintmax_t)) ...
# Locale TU neincluduji sys/param.h (NBBY) ani stdint.h
# (uintmax_t; c8rtomb.c stdint.h ma → chybi mu jen NBBY —
# konzistentni s error outputem). Netbsd-11 (v1.166) __BIT
# pouziva compiler vestavene __UINTMAX_TYPE__ + __CHAR_BIT__ —
# zadne externi zavislosti. Fix: replace definic __BIT + __BITS
# ve strom sys/sys/cdefs.h a destdir/usr/include/sys/cdefs.h
# (vitez <sys/cdefs.h> = strom pres -I$TREE/sys; destdir kopie
# pouzivaji aplikace bez -I) na netbsd-11 verze:
#   __BIT: builtin verze (jednoradkova, netbsd-11 semantika)
#   __BITS: __MAX/__MIN verze (pokud cdefs __MAX/__MIN ma;
#   jinak inline ternary fallback bez zavislosti)
# Zalohy .pre-ay. Idempotence: __UINTMAX_TYPE__ v __BIT bloku
# = uz nove → skip. Replace sestupne (__BITS dřiv, __BIT pak —
# cisla radku drži). Final test 4 TU: rc=0, 0 chyb, 0 varoveni.
# Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FAILED=""

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

TUS="locale/mbrtoc16.c locale/c16rtomb.c locale/c8rtomb.c locale/mbrtoc8.c"

echo "=== 1. pre-test ==="
for t in $TUS; do
  out=$("$CC" -fsyntax-only -ferror-limit=500 $FLAGS "$t" 2>&1)
  rc=$?
  e=$(printf '%s\n' "$out" | grep -c 'error:')
  m=$(printf '%s\n' "$out" | grep -o "use of undeclared identifier '[^']*'" | sed -e "s/use of undeclared identifier '//" -e "s/'\$//" | sort -u | tr '\n' ' ')
  echo "  $t: rc=$rc, chyby=$e, chybi: ${m:-nic}"
done

echo ""
echo "=== 2. replace __BIT + __BITS v cdefs.h (strom + destdir) ==="
replace_defs() {
  h=$1
  echo "  --- $h ---"
  if [ ! -f "$h" ]; then
    echo "    neexistuje — preskakuji"
    return 0
  fi
  echo "    ver: $(head -1 "$h" | tr -d '\t')"
  bitstart=$(grep -n "#define[[:space:]]*__BIT(" "$h" | head -1 | cut -d: -f1)
  if [ -z "$bitstart" ]; then
    echo "    definice __BIT nenalezena — rucni fix"
    FAILED="$FAILED ay:nobitdef:$h"
    return 1
  fi
  bitend=$(awk -v s="$bitstart" 'NR >= s { print NR; if ($0 !~ /\\$/) exit }' "$h" | tail -1)
  if sed -n "${bitstart},${bitend}p" "$h" | grep -q '__UINTMAX_TYPE__'; then
    echo "    __BIT uz builtin verze — skip"
    return 0
  fi
  if grep -Eq "#define[[:space:]]*__MAX\(" "$h"; then
    havemaxmin=1
    echo "    __MAX/__MIN: ano → __BITS netbsd-11 tvar"
  else
    havemaxmin=0
    echo "    __MAX/__MIN: NE → __BITS inline ternary fallback"
  fi
  if [ ! -f "$h.pre-ay" ]; then
    cp "$h" "$h.pre-ay" || { echo "    zaloha selhala"; FAILED="$FAILED ay:backup:$h"; return 1; }
  fi
  # sestupne: __BITS (nize v souboru) dřiv, pak __BIT
  bitsstart=$(grep -n "#define[[:space:]]*__BITS(" "$h" | head -1 | cut -d: -f1)
  if [ -n "$bitsstart" ]; then
    bitsend=$(awk -v s="$bitsstart" 'NR >= s { print NR; if ($0 !~ /\\$/) exit }' "$h" | tail -1)
    head -n $((bitsstart - 1)) "$h" > "$h.ay-tmp"
    if [ "$havemaxmin" = "1" ]; then
      printf '#define\t__BITS(__m, __n)\t((__BIT(__MAX((__m), (__n)) + 1) - 1) ^ (__BIT(__MIN((__m), (__n))) - 1))\n' >> "$h.ay-tmp"
    else
      printf '#define\t__BITS(__m, __n)\t\\\n' >> "$h.ay-tmp"
      printf '\t((__BIT((((__m) >= (__n)) ? (__m) : (__n)) + 1) - 1) ^ \\\n' >> "$h.ay-tmp"
      printf '\t(__BIT(((__m) < (__n)) ? (__m) : (__n)) - 1))\n' >> "$h.ay-tmp"
    fi
    tail -n +$((bitsend + 1)) "$h" >> "$h.ay-tmp" && mv "$h.ay-tmp" "$h" || { echo "    zapis __BITS selhal"; FAILED="$FAILED ay:writebits:$h"; return 1; }
    echo "    __BITS: nahrazeno (r.${bitsstart}-${bitsend})"
  else
    echo "    definice __BITS nenalezena — jen __BIT"
  fi
  bitstart=$(grep -n "#define[[:space:]]*__BIT(" "$h" | head -1 | cut -d: -f1)
  bitend=$(awk -v s="$bitstart" 'NR >= s { print NR; if ($0 !~ /\\$/) exit }' "$h" | tail -1)
  head -n $((bitstart - 1)) "$h" > "$h.ay-tmp"
  printf '#define\t__BIT(__n)\t(((__UINTMAX_TYPE__)(__n) >= __CHAR_BIT__ * sizeof(__UINTMAX_TYPE__)) ? 0 : ((__UINTMAX_TYPE__)1 << (__UINTMAX_TYPE__)((__n) & (__CHAR_BIT__ * sizeof(__UINTMAX_TYPE__) - 1))))\n' >> "$h.ay-tmp"
  tail -n +$((bitend + 1)) "$h" >> "$h.ay-tmp" && mv "$h.ay-tmp" "$h" || { echo "    zapis __BIT selhal"; FAILED="$FAILED ay:writebit:$h"; return 1; }
  echo "    __BIT: nahrazeno builtin verzi (r.${bitstart}-${bitend})"
  return 0
}
replace_defs "$TREE/sys/sys/cdefs.h"
replace_defs "$DEST/usr/include/sys/cdefs.h"

echo ""
echo "=== 3. finalni test 4 locale TU ==="
allok=1
for t in $TUS; do
  out=$("$CC" -fsyntax-only $FLAGS "$t" 2>&1)
  rc=$?
  e=$(printf '%s\n' "$out" | grep -c 'error:')
  w=$(printf '%s\n' "$out" | grep -c 'warning:')
  if [ $rc -eq 0 ] && [ "$e" -eq 0 ] && [ "$w" -eq 0 ]; then
    echo "  $t: syntax OK (bez chyb i varoveni)"
  else
    echo "  $t: rc=$rc, chyby=$e, varoveni=$w"
    printf '%s\n' "$out" | grep -E 'error:|warning:' | head -8 | sed 's/^/    /'
    allok=0
    FAILED="$FAILED final:$t"
  fi
done
if [ "$allok" != "1" ]; then
  echo "  POZOR: finalni testy neprosly — puvodni soubory v zalohach .pre-ay"
fi

echo ""
echo "=== sanity ==="
ok=1
for h in "$TREE/sys/sys/cdefs.h" "$DEST/usr/include/sys/cdefs.h"; do
  if [ -f "$h" ]; then
    b=$(grep -n "#define[[:space:]]*__BIT(" "$h" | head -1 | cut -d: -f1)
    if [ -n "$b" ]; then
      bend=$(awk -v s="$b" 'NR >= s { print NR; if ($0 !~ /\\$/) exit }' "$h" | tail -1)
      if sed -n "${b},${bend}p" "$h" | grep -q '__UINTMAX_TYPE__'; then
        echo "  $h: __BIT builtin ok"
      else
        echo "  $h: __BIT CHYBI builtin verze"
        ok=0
      fi
      if sed -n "${b},${bend}p" "$h" | grep -q 'NBBY'; then
        echo "  $h: __BIT stale NBBY!"
        ok=0
      fi
    fi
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
