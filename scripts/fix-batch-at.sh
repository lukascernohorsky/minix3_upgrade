#!/bin/sh
# davka AT: gen/syslog.c 2x warning: control may reach end of
# non-void function [-Wreturn-type] (r. 125:1, 137:1 po AS; cisla bran
# z vystupu compileru, ne hardcode). Trida minix-era guardu: mutex +
# return rv; v #if !defined(__minix), za #endif dalsi return rv; —
# v __minix vetvi jediny return visi jako if-telo (podmineny) →
# pro rv==0 funkce nema zadny return (runtime bug; warning ne
# error, ale opravujeme). Fix: "\treturn 0;" pred zaviraci zavorku
# funkce — v __minix vetvi vraci 0 pro pripad rv==0 (no-op
# lock/unlock), v ne-minix vetvi je dead code bez varovani
# (-Wunreachable-code neni default).
# Bezpecnost pred vlozenim:
#   a) radek L musi byt presne "}"
#   b) radek L-1 nesmi byt "return 0;" (idempotence)
#   c) teleso funkce musi obsahovat alespon jeden return
#      (nezavisle na guardu) — jinak jina trida, rucni fix
# return 0; na konci nemuze rozbít kompilaci ani zmenit chovani
# existujicich cest (bud doplni chybejici fall-through, nebo je
# dead code za bezpodminenym returnem) — clang -Wreturn-type sam
# garantuje, ze bezpodmineny return chybi. Zaloha + finalni test +
# restore jsou zachrana.
# Nesplneno → "rucni fix", soubor se nemeni. Po fixu finalni test;
# selhani → restore z gen/syslog.c.pre-at.
# Idempotentni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FAILED=""
FIXED_ANY=0

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

echo "=== 0. info ==="
echo "  soubor:"
head -1 gen/syslog.c | sed 's/^/    /'
ls gen/syslog*.c 2>/dev/null | sed 's/^/    /'
echo "  __minix vyskyty: $(grep -c '__minix' gen/syslog.c)"

echo ""
echo "=== 1. syntax test (zbirat -Wreturn-type pozice) ==="
out=$("$CC" -fsyntax-only $FLAGS gen/syslog.c 2>&1)
rc=$?
if [ $rc -ne 0 ]; then
  echo "  gen/syslog.c rc=$rc — chyby:"
  printf '%s\n' "$out" | grep 'error:' | head -10 | sed 's/^/    /'
  echo "  (AT neresi chyby — poslat cely vystup)"
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi
RET_LINES=$(printf '%s\n' "$out" | grep 'control may reach end of non-void' | sed 's/.*syslog\.c:\([0-9][0-9]*\):.*/\1/' | sort -rn)
if [ -z "$RET_LINES" ]; then
  echo "  zadne -Wreturn-type varoveni — nic ke fixu"
else
  echo "  funkce bez return (zaviraci zavorka na r.): $(printf '%s\n' "$RET_LINES" | tr '\n' ' ')"
fi

echo ""
echo "=== 2. fix (sestupne, aby cisla r. drzela) ==="
for L in $RET_LINES; do
  line=$(sed -n "${L}p" gen/syslog.c | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
  if [ "$line" != "}" ]; then
    echo "  r.$L: neni zaviraci zavorka ('$line') — rucni fix"
    FAILED="$FAILED syslog:L${L}-notbrace"
    continue
  fi
  prev=$(sed -n "$((L - 1))p" gen/syslog.c | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
  case "$prev" in
  "return 0;")
    echo "  r.$L: return 0; uz pritomno — skip"
    continue
    ;;
  esac
  S=$(awk -v l="$L" 'NR < l && /^[[:space:]]*\{[[:space:]]*$/ { s = NR } END { print s + 0 }' gen/syslog.c)
  if [ "$S" -eq 0 ]; then
    echo "  r.$L: nenalezen oteviraci '{' funkce — rucni fix"
    FAILED="$FAILED syslog:L${L}-noopen"
    continue
  fi
  if awk -v s="$S" -v l="$L" 'NR > s && NR < l {
      if ($0 ~ /^[[:space:]]*#[[:space:]]*if[[:space:]]*!defined\(__minix\)/) { g = 1 }
      if ($0 ~ /^[[:space:]]*#[[:space:]]*ifndef[[:space:]]+__minix([[:space:]]|$)/) { g = 1 }
      if ($0 ~ /^[[:space:]]*#[[:space:]]*endif/) { g = 0 }
      if (g == 0 && $0 ~ /return/) { found = 1 }
    } END { exit found ? 0 : 1 }' gen/syslog.c; then
    :
  else
    echo "  r.$L: teleso r.$S-$L nema zadny return — rucni fix"
    echo "  --- teleso r.$S-$L (cat -A) ---"
    sed -n "${S},${L}p" gen/syslog.c | cat -A | sed 's/^/    /'
    FAILED="$FAILED syslog:L${L}-nobodyreturn"
    continue
  fi
  if [ ! -f gen/syslog.c.pre-at ]; then
    cp gen/syslog.c gen/syslog.c.pre-at || { echo "  r.$L: zaloha selhala"; FAILED="$FAILED syslog:backup"; continue; }
  fi
  awk -v l="$L" 'NR == l { printf "\treturn 0;\n" } { print }' gen/syslog.c > gen/syslog.c.at-tmp && mv gen/syslog.c.at-tmp gen/syslog.c || { echo "  r.$L: zapis selhal"; FAILED="$FAILED syslog:write"; continue; }
  FIXED_ANY=1
  echo "  r.$L: + return 0; pred zaviraci zavorku (funkce zacina r.$S)"
done
if [ "$FIXED_ANY" != "1" ] && [ -z "$RET_LINES" ]; then
  echo "  nic ke fixu"
fi

echo ""
echo "=== 3. finalni test gen/syslog.c ==="
if [ -n "$FAILED" ] && [ "$FIXED_ANY" = "1" ] && [ -f gen/syslog.c.pre-at ]; then
  echo "  dilci fix + chyba v fix sekci — RESTAURACE z .pre-at"
  cp gen/syslog.c.pre-at gen/syslog.c || echo "  POZOR: restaurace selhala"
  FIXED_ANY=0
fi
out=$("$CC" -fsyntax-only $FLAGS gen/syslog.c 2>&1)
rc=$?
w=$(printf '%s\n' "$out" | grep -c 'warning:')
if [ $rc -eq 0 ] && [ "$w" -eq 0 ]; then
  echo "  gen/syslog.c: syntax OK (bez varoveni)"
else
  echo "  gen/syslog.c: rc=$rc, varoveni=$w"
  printf '%s\n' "$out" | grep -E 'error:|warning:' | head -10 | sed 's/^/    /'
  if [ "$FIXED_ANY" = "1" ] && [ -f gen/syslog.c.pre-at ]; then
    echo "  RESTAURACE gen/syslog.c z .pre-at"
    cp gen/syslog.c.pre-at gen/syslog.c
    FIXED_ANY=0
  fi
  if [ -z "$FAILED" ]; then
    FAILED="$FAILED syslog:final(rc=${rc},w=${w})"
  fi
fi

echo ""
echo "=== 4. info: opravene regiony (cat -A) ==="
if [ "$FIXED_ANY" = "1" ]; then
  for L in $RET_LINES; do
    a=$((L - 12)); if [ $a -lt 1 ]; then a=1; fi
    b=$((L + 2))
    echo "  --- r.${a}-${b} ---"
    sed -n "${a},${b}p" gen/syslog.c | cat -A | sed 's/^/    /'
  done
else
  echo "  zadne zmeny — nic k vypisu"
fi

echo ""
echo "=== sanity ==="
if [ -n "$FAILED" ]; then
  echo "  neprojdene polozky:$FAILED"
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi
echo "VYSLEDEK: OK — rerun fix-batch-as.sh (overeni idempotence + sanity), pak build pres GUI"
exit 0
