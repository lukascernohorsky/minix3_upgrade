#!/bin/sh
# davka BG: BF ukazal, ze $TREE/lib/libc/include/atexit.h UZ je
# netbsd-11 v1.2 (stdbool + __cxa_thread_atexit_used) a dlfcn.h
# v1.24 ma __dl_cxa_refcount — presto cxa_thread_atexit.c a
# exit.c stale failuji na bool/true/__cxa_thread_atexit_used.
# Zaver: TU includuji JINY atexit.h. "atexit.h" je quoted include
# (hleda se NEJDRI v adresari TU = lib/libc/stdlib/), v -I poradi
# je navic csu/common PRED libc/include. Vitez je tedy jedna ze
# starych kopii. Davka:
#   1. -M vitezny atexit.h pro exit.c (dukaz)
#   2. vypis vsech kandidatu (ver, stdbool/used grepy, cat -A
#      starych kopii)
#   3. vymena vsech starych kopii (bez stdbool) mimo compat/ na
#      netbsd-11 v1.2 (identicky obsah jako BF; v1.2 = superset
#      v1.1 — puvodni prototypy zachovany)
#   4. final test 2 TU rc=0 bez chyb i varoveni
# Zalohy .pre-bg, idempotence pres stdbool. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

TUS="stdlib/cxa_thread_atexit.c stdlib/exit.c"
SUF=.pre-bg
FAIL=0

echo "=== 1. -M vitezny atexit.h pro exit.c ==="
"$CC" -M $FLAGS stdlib/exit.c 2>/dev/null | tr ' ' '\n' | grep '/atexit[.]h$' | sort -u | sed 's/^/    /'

echo ""
echo "=== 2. kandidati atexit.h ==="
KAND="$TREE/lib/libc/stdlib/atexit.h $TREE/lib/csu/common/atexit.h $TREE/lib/libc/atexit.h $TREE/lib/libc/include/atexit.h $TREE/lib/libc/compat/stdlib/atexit.h"
for f in $KAND; do
  echo "--- $f ---"
  if [ ! -f "$f" ]; then
    echo "    neexistuje"
    continue
  fi
  echo "    ver: $(head -1 "$f" | tr -d '\t')"
  echo "    stdbool: $(grep -c 'stdbool' "$f"), used: $(grep -c '__cxa_thread_atexit_used' "$f")"
  if ! grep -q 'stdbool' "$f"; then
    echo "    cat -A (stara kopie):"
    cat -A "$f" | sed 's/^/      /'
  fi
done

echo ""
echo "=== 3. vymena starych kopii (bez stdbool, mimo compat/) ==="
for f in "$TREE/lib/libc/stdlib/atexit.h" "$TREE/lib/csu/common/atexit.h" "$TREE/lib/libc/atexit.h" "$TREE/lib/libc/include/atexit.h"; do
  if [ ! -f "$f" ]; then
    continue
  fi
  if grep -q 'stdbool' "$f"; then
    echo "--- $f: uz ma stdbool, skip"
    continue
  fi
  cp -p "$f" "$f$SUF"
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
  } > "$f"
  echo "--- $f: nahrazeno netbsd-11 v1.2"
done

echo ""
echo "=== 4. finalni test 2 TU ==="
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
echo "=== 5. sanity ==="
"$CC" -M $FLAGS stdlib/exit.c 2>/dev/null | tr ' ' '\n' | grep '/atexit[.]h$' | sort -u | sed 's/^/    vitez po fixu: /'
for f in $KAND; do
  if [ -f "$f" ]; then
    echo "  $f: stdbool=$(grep -c 'stdbool' "$f") used=$(grep -c '__cxa_thread_atexit_used' "$f")"
  fi
done

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK — build pres GUI + diag"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit "$FAIL"
