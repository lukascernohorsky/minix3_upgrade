#!/bin/sh
# davka AI: syntax test z AH ukazal dalsi vrstvu chyby v
# sctp_sys_calls.c — hlavicky uz resolvuji (zadne file not found),
# ale chybi definice IPPROTO_SCTP (IANA 132). Tu definuje
# netinet/in.h; stromova/destdir in.h je starsi a nema ji.
# Poznamka: mkdep fazi to neblokuje (preprocesor zastavi jen
# chybejici hlavicka) — vybuchlo by az v compile fazi libc
# .c -> .o. Davka to fixuje predem.
#   1. clang -M s flag setem z buildu — zjisti CESTU, kterou
#      clang skutecne resolvne pro netinet/in.h (jen jeden
#      vyherce, presne ten, co se kompiluje)
#   2. chybi-li v nem IPPROTO_SCTP → append guardovane definice
#      (zaloha .pre-ai). Pokud je vitez v destdir, vypise se
#      poznamka (build-artifact — po smazani destdir rerun).
#   3. znovu syntax test; vypis UNIQUE chybovych identifikatoru
#      a varovani (nikoli jen head — kompletne, grouped)
#   4. report: resolvovany sys/socket.h + zda deklaruje
#      getsockopt2 (informacne — minix-specific glue, dopad az
#      v compile/link fazi, zatim nechat)
# Idempotentni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC=/usr/home/cerluk/Projekty/minix3/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang

[ -x "$CC" ] || { echo "CHYBA: neni $CC"; exit 1; }
[ -f "$TREE/lib/libc/net/sctp_sys_calls.c" ] || { echo "CHYBA: neni sctp_sys_calls.c"; exit 1; }

cd "$TREE/lib/libc" || { echo "CHYBA: cd lib/libc"; exit 1; }
FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -I$TREE/lib/libc -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008"

split_includes() {
  tr ' \\' '\n'
}

echo "=== 1. resolvovany netinet/in.h (clang -M) ==="
INH=$("$CC" -M $FLAGS net/sctp_sys_calls.c 2>/dev/null | split_includes | grep 'netinet/in\.h$' | head -1)
if [ -z "$INH" ]; then
  echo "CHYBA: clang -M nenasel netinet/in.h — rucni vystup:"
  "$CC" -M $FLAGS net/sctp_sys_calls.c 2>&1 | head -10
  exit 1
fi
echo "  vitez: $INH"

echo ""
echo "=== 2. IPPROTO_SCTP ==="
if grep -q 'IPPROTO_SCTP' "$INH"; then
  echo "  uz je definovan — nic needituji"
  echo "  POZOR: pokud syntax test nahlasi stale undeclared, definice je"
  echo "  za feature guardem — poslat: grep -n -B3 -A3 IPPROTO_SCTP na soubor"
else
  cp "$INH" "$INH.pre-ai" || { echo "CHYBA: zaloha selhala"; exit 1; }
  {
    printf '\n#ifndef IPPROTO_SCTP\n'
    printf '#define IPPROTO_SCTP 132\n'
    printf '#endif\n'
  } >> "$INH" || { echo "CHYBA: append selhal"; exit 1; }
  echo "  + IPPROTO_SCTP 132 doplnen (zaloha .pre-ai)"
  case "$INH" in
    "$DEST"*) echo "  POZOR: vitez je v destdir (build-artifact — po smazani destdir rerun davky)" ;;
  esac
fi

echo ""
echo "=== 3. retest syntax (unique chyby + varovani) ==="
out=$("$CC" -fsyntax-only $FLAGS net/sctp_sys_calls.c 2>&1)
rc=$?
if [ "$rc" -eq 0 ]; then
  echo "  syntax OK — sctp_sys_calls.c kompletni (rc=0)"
else
  echo "  rc=$rc; unique chyby (pocet_vyskytu : typ):"
  echo "$out" | grep 'error:' | sed 's/^.*error: //' | sort | uniq -c | sort -rn | head -15 | sed 's/^/    /'
  echo "  unique varovani:"
  echo "$out" | grep 'warning:' | sed 's/^.*warning: //' | sort -u | head -10 | sed 's/^/    /'
fi

echo ""
echo "=== 4. socket.h + getsockopt2 report ==="
SOCKH=$("$CC" -M $FLAGS net/sctp_sys_calls.c 2>/dev/null | split_includes | grep 'sys/socket\.h$' | head -1)
if [ -n "$SOCKH" ]; then
  echo "  vitez: $SOCKH"
  if grep -q 'getsockopt2' "$SOCKH"; then
    echo "  getsockopt2 deklarovan — OK"
  else
    echo "  getsockopt2 NENI deklarovan — implicit-decl varovani zustava"
    echo "  (minix-specific glue; dopad az v compile/link fazi, zatim nechat)"
  fi
else
  echo "  socket.h se nepodarilo resolvovat (informacni, neblokuje)"
fi

echo ""
echo "=== sanity ==="
fail=0
grep -q 'define[[:space:]]\+IPPROTO_SCTP' "$INH" || { echo "  CHYBI define IPPROTO_SCTP v $INH"; fail=1; }
echo "  vitez in.h: $INH"
if [ "$fail" -eq 1 ]; then
  echo "VYSLEDEK: FAIL"
  exit 1
fi
echo "VYSLEDEK: OK — pokracovat dalsim buildem"
