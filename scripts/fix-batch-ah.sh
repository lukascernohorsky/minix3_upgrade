#!/bin/sh
# davka AH: build selhal na libc mkdep
#   lib/libc/net/sctp_sys_calls.c:46:
#   fatal error: 'netinet/sctp_uio.h' file not found
# Stromova libc je netbsd-11 vintage (sctp_sys_calls.c inkluduje
# netinet/sctp_uio.h r. 46 + netinet/sctp.h), ale stromove
# sys/netinet SCTP hlavicky neexistuji (minix-era strom SCTP
# nemel). Obe jsou samostatne (zadne dalsi sctp zavislosti):
#   sctp_uio.h -> sys/types.h + sys/socket.h
#   sctp.h     -> sys/types.h + sctp_uio.h
# Reseni: cp z wt do stromu sys/netinet (jen chybejici — minix
# mody existujicich souboru se NIKDY neprepisuji). Bez destdir
# zasahu — libc resolvuje <netinet/...> pres -I minix3/sys
# (source-tree), sysroot az pote.
# Navic: sctp_sys_calls.c inkluduje <net/if_dl.h> — overi se,
# jestli resolvuje (strom ci destdir); chybi-li vsude, cp z wt.
# Na konci informacni clang -fsyntax-only test na
# sctp_sys_calls.c s plnym flag setem z buildu — pokud v souboru
# chybi jeste jina hlavicka, vypise se jeste pred buildem.
# Idempotentni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
WT=/usr/home/cerluk/Projekty/nbsd-11
DEST=/usr/home/cerluk/Projekty/destdir
CC=/usr/home/cerluk/Projekty/minix3/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang

[ -x "$CC" ] || { echo "CHYBA: neni $CC"; exit 1; }
[ -f "$TREE/lib/libc/net/sctp_sys_calls.c" ] || { echo "CHYBA: neni sctp_sys_calls.c"; exit 1; }

echo "=== 1. cp sctp hlavicek do sys/netinet ==="
n=0
for f in sctp_uio.h sctp.h; do
  if [ ! -f "$WT/sys/netinet/$f" ]; then
    echo "CHYBA: wt nema sys/netinet/$f"
    exit 1
  fi
  if [ -f "$TREE/sys/netinet/$f" ]; then
    echo "  strom uz ma $f — nechavame"
  else
    cp "$WT/sys/netinet/$f" "$TREE/sys/netinet/$f" || { echo "CHYBA cp $f"; exit 1; }
    echo "  + sys/netinet/$f"
    n=$((n + 1))
  fi
done
echo "  zkopirovano: $n"

echo "=== 2. net/if_dl.h kontrola ==="
if [ -f "$TREE/sys/net/if_dl.h" ] || [ -f "$DEST/usr/include/net/if_dl.h" ]; then
  echo "  ok — resolvuje (strom nebo destdir)"
else
  if [ -f "$WT/sys/net/if_dl.h" ]; then
    cp "$WT/sys/net/if_dl.h" "$TREE/sys/net/if_dl.h" || { echo "CHYBA cp if_dl.h"; exit 1; }
    echo "  + sys/net/if_dl.h (chybel vsude)"
  else
    echo "  POZOR: if_dl.h neni ani ve wt — resit az vypise syntax test"
  fi
fi

echo "=== 3. sanity ==="
fail=0
for f in sctp_uio.h sctp.h; do
  [ -f "$TREE/sys/netinet/$f" ] || { echo "  CHYBI sys/netinet/$f"; fail=1; }
done
if [ -f "$TREE/sys/netinet/sctp.h" ]; then
  grep -q 'sctp_uio.h' "$TREE/sys/netinet/sctp.h" || echo "  POZOR: sctp.h neinkluduje sctp_uio.h (jina verze)"
fi

echo ""
echo "=== 4. informacni syntax test (nereknusujici) ==="
cd "$TREE/lib/libc" || { echo "CHYBA: cd lib/libc"; exit 1; }
FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -I$TREE/lib/libc -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008"
out=$("$CC" -fsyntax-only $FLAGS net/sctp_sys_calls.c 2>&1)
rc=$?
if [ "$rc" -eq 0 ]; then
  echo "  syntax OK — sctp_sys_calls.c kompletni"
else
  echo "  syntax SELHL (rc=$rc) — vypis (prvnich 25 radku):"
  echo "$out" | head -25 | sed 's/^/    /'
  echo "  POZNAMKA: pokud jde o jinou chybejici hlavicku, poslat cely vystup"
fi

echo ""
echo "  souhrn: sctp hlavicek zkopirovano $n, sanity fail=$fail"
if [ "$fail" -eq 1 ]; then
  echo "VYSLEDEK: FAIL"
  exit 1
fi
echo "VYSLEDEK: OK — pokracovat dalsim buildem"
