#!/bin/sh
# davka AW: fix iconv.o conflicting types for '_iconv'/'__iconv'.
# Pricina (viz AV diag): iconv.c = netbsd-11 v1.14 (2019, char **
# signatury); vitezna iconv.h = minix-era v1.6 (2005, const char **
# signatury). Makro namespace.h `#define iconv _iconv` prejmenovava
# obe strany, takze konflikt = jen const vs. ne-const.
# Fix: vymena iconv.h za netbsd-11 v1.7 (2019/10/24 kamil — ze
#tezho commitu jako iconv.c v1.14; signatury `char **`, POSIX
# korektni) na dvou mistech:
#   - $DEST/usr/include/iconv.h (vitez buildu)
#   - $TREE/include/iconv.h (durability — zdroj instalace)
# Zalohy .pre-aw (jednou). Pre-test vypise stav, final test
# musi byt rc=0 bez varoveni. Idempotentni (v1.7 check).
# Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FAILED=""

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

echo "=== 1. pre-test ==="
echo "  iconv.c: $(head -1 iconv/iconv.c | tr -d '\t')"
out=$("$CC" -fsyntax-only $FLAGS iconv/iconv.c 2>&1)
rc=$?
e=$(printf '%s\n' "$out" | grep -c 'error:')
echo "  iconv.c: rc=$rc, chyby=$e"
printf '%s\n' "$out" | grep 'error:' | head -5 | sed 's/^/    /'
for h in "$DEST/usr/include/iconv.h" "$TREE/include/iconv.h"; do
  if [ -f "$h" ]; then
    echo "  $h: $(head -1 "$h" | tr -d '\t')"
  else
    echo "  $h: NEEXISTUJE"
    FAILED="$FAILED aw:miss:$h"
  fi
done

echo ""
echo "=== 2. vymena iconv.h na v1.7 (strom + destdir) ==="
write_iconv_h() {
  h=$1
  if grep -q 'iconv.h,v 1.7' "$h"; then
    echo "  $h: uz v1.7"
    return 0
  fi
  if [ ! -f "$h.pre-aw" ]; then
    cp "$h" "$h.pre-aw" || { echo "  $h: zaloha selhala"; FAILED="$FAILED aw:backup:$h"; return 1; }
  fi
  {
    printf '/*\t$NetBSD: iconv.h,v 1.7 2019/10/24 18:17:59 kamil Exp $\t*/\n'
    printf '\n'
    printf '/*-\n'
    printf ' * Copyright (c)2003 Citrus Project,\n'
    printf ' * All rights reserved.\n'
    printf ' *\n'
    printf ' * Redistribution and use in source and binary forms, with or without\n'
    printf ' * modification, are permitted provided that the following conditions\n'
    printf ' * are met:\n'
    printf ' * 1. Redistributions of source code must retain the above copyright\n'
    printf ' *    notice, this list of conditions and the following disclaimer.\n'
    printf ' * 2. Redistributions in binary form must reproduce the above copyright\n'
    printf ' *    notice, this list of conditions and the following disclaimer in the\n'
    printf ' *    documentation and/or other materials provided with the distribution.\n'
    printf ' *\n'
    printf ' * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND\n'
    printf ' * ANY EXPRESS OR IMPLIED WARRANTY, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED\n'
    printf ' * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE\n'
    printf ' * ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE\n'
    printf ' * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL\n'
    printf ' * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS\n'
    printf ' * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)\n'
    printf ' * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT\n'
    printf ' * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY\n'
    printf ' * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF\n'
    printf ' * SUCH DAMAGE.\n'
    printf ' *\n'
    printf ' */\n'
    printf '\n'
    printf '#ifndef _ICONV_H_\n'
    printf '#define _ICONV_H_\n'
    printf '\n'
    printf '#include <sys/cdefs.h>\n'
    printf '#include <machine/ansi.h>\n'
    printf '\n'
    printf '#ifdef\t_BSD_SIZE_T_\n'
    printf 'typedef\t_BSD_SIZE_T_\tsize_t;\n'
    printf '#undef\t_BSD_SIZE_T_\n'
    printf '#endif\n'
    printf '\n'
    printf 'struct __tag_iconv_t;\n'
    printf 'typedef\tstruct __tag_iconv_t\t*iconv_t;\n'
    printf '\n'
    printf '__BEGIN_DECLS\n'
    printf 'iconv_t\ticonv_open(const char *, const char *);\n'
    printf 'size_t\ticonv(iconv_t, char ** __restrict,\n'
    printf '\t\t     size_t * __restrict, char ** __restrict,\n'
    printf '\t\t     size_t * __restrict);\n'
    printf 'int\ticonv_close(iconv_t);\n'
    printf '/*\n'
    printf ' * non-portable interfaces for iconv\n'
    printf ' */\n'
    printf 'int\t__iconv_get_list(char ***, size_t *);\n'
    printf 'void\t__iconv_free_list(char **, size_t);\n'
    printf 'size_t\t__iconv(iconv_t, char **, size_t *, char **,\n'
    printf '\t\t     size_t *, __uint32_t, size_t *);\n'
    printf '#define __ICONV_F_HIDE_INVALID\t0x0001\n'
    printf '__END_DECLS\n'
    printf '\n'
    printf '#endif /* !_ICONV_H_ */\n'
  } > "$h" || { echo "  $h: zapis selhal"; FAILED="$FAILED aw:write:$h"; return 1; }
  echo "  $h: vymeneno na v1.7 (zaloha .pre-aw)"
  return 0
}
for h in "$DEST/usr/include/iconv.h" "$TREE/include/iconv.h"; do
  if [ -f "$h" ]; then
    write_iconv_h "$h" || FAILED="$FAILED aw:swap:$h"
  fi
done

echo ""
echo "=== 3. finalni test iconv/iconv.c ==="
out=$("$CC" -fsyntax-only $FLAGS iconv/iconv.c 2>&1)
rc=$?
e=$(printf '%s\n' "$out" | grep -c 'error:')
w=$(printf '%s\n' "$out" | grep -c 'warning:')
if [ $rc -eq 0 ] && [ "$e" -eq 0 ] && [ "$w" -eq 0 ]; then
  echo "  iconv/iconv.c: syntax OK (bez chyb i varoveni)"
else
  echo "  iconv/iconv.c: rc=$rc, chyby=$e, varoveni=$w"
  printf '%s\n' "$out" | grep -E 'error:|warning:' | head -10 | sed 's/^/    /'
  FAILED="$FAILED iconv:final(rc=${rc},e=${e},w=${w})"
fi

echo ""
echo "=== sanity ==="
ok=1
for h in "$DEST/usr/include/iconv.h" "$TREE/include/iconv.h"; do
  if [ -f "$h" ]; then
    grep -q 'iconv.h,v 1.7' "$h" && echo "  $h: v1.7 ok" || { echo "  $h: CHYBI v1.7"; ok=0; }
    grep -Eq 'iconv\(iconv_t, char \*\* __restrict' "$h" && echo "  $h: iconv signatura ok (char **)" || { echo "  $h: CHYBI nova iconv signatura"; ok=0; }
    grep -Eq '__iconv\(iconv_t, char \*\*' "$h" && echo "  $h: __iconv signatura ok (char **)" || { echo "  $h: CHYBI nova __iconv signatura"; ok=0; }
    if grep -Eq 'iconv\(iconv_t, const char' "$h"; then
      echo "  $h: POZOR — stale const char v iconv signature"
      ok=0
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
