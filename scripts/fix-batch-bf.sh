#!/bin/sh
# davka BF: fix 2 stdlib TU (data z build logu + fetch netbsd-11):
#   cxa_thread_atexit.c:38:14 unknown type name 'bool' + 76:29
#     'true' undeclared — TU je netbsd-11 v1.1 (2017 joerg),
#     neincluduje stdbool.h; bool/true dostava pres "atexit.h",
#     ktery v netbsd-11 (lib/libc/include/atexit.h v1.2 2017
#     joerg) includuje <stdbool.h> a deklaruje:
#       int __cxa_atexit(void (*)(void *), void *, void *);
#       void __cxa_finalize(void *);
#       void __cxa_thread_run_atexit(void);
#       int __cxa_thread_atexit(void (*)(void *), void *, void *);
#       #ifdef _LIBC
#       extern __dso_hidden bool __cxa_thread_atexit_used;
#       #endif
#     Host atexit.h = stara era (bez stdbool, bez thread_atexit).
#     Fix: vymena celeho atexit.h na netbsd-11 v1.2 (v1.2 je
#     superset v1.1 — puvodni 2 prototypy zachovany). Pouze strom
#     (lib/libc/include neni do destdir instalovano; existence
#     destdir kopie se vypise).
#   exit.c:58:6 '__cxa_thread_atexit_used' undeclared — exit.c je
#     netbsd-11 v1.17, deklarace prijde z atexit.h v1.2.
#   NAVIC (fetch overeno): cxa_thread_atexit.c vola
#     __dl_cxa_refcount(void *, ssize_t) — netbsd-11 deklaruje v
#     include/dlfcn.h (v1.26, #if defined(_NETBSD_SOURCE)).
#     Fix: insert pred __END_DECLS do dlfcn.h (strom + destdir):
#       #if defined(_NETBSD_SOURCE)
#       void __dl_cxa_refcount(void *, ssize_t);
#       #endif
# Zalohy .pre-bf, idempotence (atexit: stdbool v atexit.h; dlfcn:
# __dl_cxa_refcount), final test 2 TU rc=0 bez chyb i varoveni
# (implicit declaration __dl_cxa_refcount by odhalil).
# Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

TUS="stdlib/cxa_thread_atexit.c stdlib/exit.c"
SUF=.pre-bf
FAIL=0

echo "=== 1. pre-test ==="
for t in $TUS; do
  echo "--- $t ---"
  head -1 "$t" | sed 's/^/    ver: /'
  out=$("$CC" -fsyntax-only -ferror-limit=500 $FLAGS "$t" 2>&1)
  printf '%s\n' "$out" | grep -o "use of undeclared identifier '[^']*'" | sed -e "s/use of undeclared identifier '//" -e "s/'\$//" | sort -u | sed 's/^/    chybi: /'
  printf '%s\n' "$out" | grep 'error:' | head -4 | sed 's/^/    /'
done

echo ""
echo "=== 2. stav atexit.h (vypis puvodniho) ==="
AE="$TREE/lib/libc/include/atexit.h"
if [ -f "$AE" ]; then
  echo "    ver: $(head -1 "$AE" | tr -d '\t')"
  cat -A "$AE" | sed 's/^/    /'
else
  echo "    $AE: neexistuje"
fi
if [ -f "$DEST/usr/include/atexit.h" ]; then
  echo "    POZOR: existuje $DEST/usr/include/atexit.h (necekano, neresi se)"
fi

echo ""
echo "=== 3. vymena atexit.h na netbsd-11 v1.2 ==="
if [ -f "$AE" ] && grep -q 'stdbool' "$AE"; then
  echo "    atexit.h uz ma stdbool, skip"
elif [ -f "$AE" ]; then
  cp -p "$AE" "$AE$SUF"
  {
  printf '%b' '/*\t$NetBSD: atexit.h,v 1.2 2017/07/14 19:24:12 joerg Exp $\t*/\n'
  printf '%b' '\n'
  printf '%b' '/*-\n * Copyright (c) 2003 The NetBSD Foundation, Inc.\n * All rights reserved.\n *\n * This code is derived from software contributed to The NetBSD Foundation\n * by Jason R. Thorpe.\n *\n * Redistribution and use in source and binary forms, with or without\n * modification, are permitted provided that the following conditions\n * are met:\n * 1. Redistributions of source code must retain the above copyright\n *    notice, this list of conditions and the following disclaimer.\n * 2. Redistributions in binary form must reproduce the above copyright\n *    notice, this list of conditions and the following disclaimer in the\n *    documentation and/or other materials provided with the distribution.\n *\n * THIS SOFTWARE IS PROVIDED BY THE NETBSD FOUNDATION, INC. AND CONTRIBUTORS\n * ``AS IS'"'"''"'"' AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED\n * TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR\n * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE FOUNDATION OR CONTRIBUTORS\n * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR\n * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF\n * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS\n * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN\n * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)\n * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE\n * POSSIBILITY OF SUCH DAMAGE.\n */\n'
  printf '%b' '\n'
  printf '%b' '#include <stdbool.h>\n\n'
  printf '%b' 'int\t__cxa_atexit(void (*)(void *), void *, void *);\n'
  printf '%b' 'void\t__cxa_finalize(void *);\n'
  printf '%b' 'void\t__cxa_thread_run_atexit(void);\n'
  printf '%b' 'int\t__cxa_thread_atexit(void (*)(void *), void *, void *);\n'
  printf '%b' '\n'
  printf '%b' '#ifdef _LIBC\nextern __dso_hidden bool __cxa_thread_atexit_used;\n#endif\n'
  } > "$AE"
  echo "    atexit.h nahrazen netbsd-11 v1.2"
else
  echo "    CHYBA: $AE neexistuje"
  FAIL=1
fi

echo ""
echo "=== 4. dlfcn.h: __dl_cxa_refcount ==="
for f in "$TREE/include/dlfcn.h" "$DEST/usr/include/dlfcn.h"; do
  echo "--- $f ---"
  if [ ! -f "$f" ]; then
    echo "    neexistuje, preskakuji"
    continue
  fi
  echo "    ver: $(head -1 "$f" | tr -d '\t')"
  if grep -q '__dl_cxa_refcount' "$f"; then
    echo "    __dl_cxa_refcount uz existuje, skip"
    continue
  fi
  ln=$(grep -n '__END_DECLS' "$f" | head -1 | cut -d: -f1)
  if [ -z "$ln" ]; then
    echo "    CHYBA: __END_DECLS nenalezeno"
    FAIL=1
    continue
  fi
  cp -p "$f" "$f$SUF"
  { head -n "$((ln - 1))" "$f"
    printf '#if defined(_NETBSD_SOURCE)\nvoid\t__dl_cxa_refcount(void *, ssize_t);\n#endif\n'
    tail -n "+$ln" "$f"; } > "$f.tmp" && mv "$f.tmp" "$f"
  echo "    __dl_cxa_refcount pridano pred __END_DECLS (r.$ln)"
done

echo ""
echo "=== 5. finalni test 2 TU ==="
for t in $TUS; do
  out=$("$CC" -fsyntax-only $FLAGS "$t" 2>&1)
  rc=$?
  err=$(printf '%s\n' "$out" | grep -c 'error:')
  war=$(printf '%s\n' "$out" | grep -c 'warning:')
  if [ "$rc" -eq 0 ] && [ "$err" -eq 0 ] && [ "$war" -eq 0 ]; then
    echo "  $t: syntax OK (bez chyb i varoveni)"
  else
    echo "  $t: FAIL rc=$rc chyby=$err varoveni=$war"
    printf '%s\n' "$out" | grep -E 'error:|warning:' | head -6 | sed 's/^/      /'
    FAIL=1
  fi
done

echo ""
echo "=== 6. sanity ==="
echo "  --- atexit.h (novy) ---"
cat -A "$AE" | tail -12 | sed 's/^/    /'
for f in "$TREE/include/dlfcn.h" "$DEST/usr/include/dlfcn.h"; do
  if [ -f "$f" ]; then
    echo "  --- $f: region __dl_cxa_refcount ---"
    ln=$(grep -n '__dl_cxa_refcount' "$f" | head -1 | cut -d: -f1)
    sed -n "$((ln - 2)),$((ln + 2))p" "$f" | cat -A | sed 's/^/    /'
  fi
done

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK — build pres GUI + diag"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit "$FAIL"
