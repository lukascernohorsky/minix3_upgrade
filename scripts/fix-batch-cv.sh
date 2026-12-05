#!/bin/sh
# CV v3: po CV v2 build dospel k mdreloc.o: destdir machine/mcontext.h:149
# "redefinition of '__lwp_getprivate_fast'" — MINIX jiz funkci definuje ve
# svem mcontext.h, takze x86/lwp_private.h nesmi mit vlastni definici pod
# __minix. Fix: x86/lwp_private.h = pod __minix jen #include <machine/mcontext.h>,
# mimo __minix upstream definice (verbatim). CV v2 final test zpetne opraven:
# nbmkdep -f vytvari mdreloc.d.tmp (mv dela make), takze final je replay
# SKUTECNE compile mdreloc.o z logu (lekce 8, 23, 25).
# FreeBSD sh, idempotentni, zalohy .pre-cv3, VYSLEDEK OK/FAIL + exit $FAIL.

set -u
TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
TOOLDIR=$TREE/../obj/tooldir.FreeBSD-15.2-STABLE-amd64
CLANG=$TOOLDIR/bin/i586-elf32-minix-clang
NBMKDEP=$TOOLDIR/bin/nbmkdep
MDRELOC=$TREE/libexec/ld.elf_so/arch/i386/mdreloc.c
X86INC=$TREE/sys/arch/x86/include
I386INC=$TREE/sys/arch/i386/include
OBJDIR=$TREE/../obj/libexec/ld.elf_so
FAIL=0

echo "=== 0. overeni __minix v toolchainu ==="
if printf '#ifndef __minix\n#error __minix undefined\n#endif\nint x;\n' | "$CLANG" --sysroot="$DEST" -fsyntax-only -x c - 2>/dev/null; then
  echo "__minix definovan OK (syntax-only s --sysroot)"
else
  echo "FAIL: __minix NENI definovan"
  FAIL=$((FAIL+1))
fi

echo "=== 1. stav + diag ==="
echo "--- destdir machine/mcontext.h r. 140-160 (kde definuje __lwp_getprivate_fast) ---"
sed -n '140,160p' "$DEST/usr/include/machine/mcontext.h" 2>/dev/null || echo "(nelze cist)"
echo "--- ld.elf_so/tls.c r. 45-60 (kontext include lwp_private.h) ---"
sed -n '45,60p' "$TREE/libexec/ld.elf_so/tls.c" 2>/dev/null
echo "--- libc/tls/tls.c r. 45-60 ---"
sed -n '45,60p' "$TREE/lib/libc/tls/tls.c" 2>/dev/null
echo "--- aktualni x86/lwp_private.h: MINIX vetev? ---"
if [ -f "$X86INC/lwp_private.h" ]; then
  if grep -q 'MINIX: machine/mcontext.h already provides' "$X86INC/lwp_private.h"; then
    echo "(jiz MINIX verze — idempotence)"
  else
    echo "(podle upstream definice — potreba fix)"
  fi
fi
echo "--- uzivatele machine/lwp_private.h (census) ---"
grep -rn 'lwp_private\.h' "$TREE/libexec/ld.elf_so" "$TREE/lib/libc/tls" 2>/dev/null | grep -v '\.pre-' | head -20
echo "--- objdir ld.elf_so existuje? ---"
[ -d "$OBJDIR" ] && echo "OK: $OBJDIR" || echo "chybi: $OBJDIR (final pak pouzije TMPD)"

echo "=== 2. fix: x86/lwp_private.h s MINIX vetvi ==="
if [ -f "$X86INC/lwp_private.h" ] && grep -q 'MINIX: machine/mcontext.h already provides' "$X86INC/lwp_private.h"; then
  echo "(idempotence)"
else
  mkdir -p "$X86INC" || FAIL=$((FAIL+1))
  [ -f "$X86INC/lwp_private.h" ] && cp -p "$X86INC/lwp_private.h" "$X86INC/lwp_private.h.pre-cv3"
  cat > "$X86INC/lwp_private.h" << 'X86EOF'
/*	$NetBSD: lwp_private.h,v 1.1 2024/11/30 01:04:16 christos Exp $	*/

/*-
 * Copyright (c) 1999 The NetBSD Foundation, Inc.
 * All rights reserved.
 *
 * This code is derived from software contributed to The NetBSD Foundation
 * by Klaus Klein.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE NETBSD FOUNDATION, INC. AND CONTRIBUTORS
 * ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED
 * TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL THE FOUNDATION OR CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

#ifndef _X86_LWP_PRIVATE_H_
#define _X86_LWP_PRIVATE_H_

#ifdef __minix
/* MINIX: machine/mcontext.h already provides __lwp_getprivate_fast() */
#include <machine/mcontext.h>
#else
#include <sys/cdefs.h>
#include <sys/tls.h>

__BEGIN_DECLS

static __inline void *
__lwp_getprivate_fast(void)
{
	void *__tmp;

#ifdef _LP64
	__asm volatile("movq %%fs:0, %0" : "=r" (__tmp));
#else
	__asm volatile("movl %%gs:0, %0" : "=r" (__tmp));
#endif

	return __tmp;
}

__END_DECLS
#endif	/* __minix */

#endif	/* !_X86_LWP_PRIVATE_H_ */
X86EOF
  echo "prepsana: $X86INC/lwp_private.h"
fi
if [ -f "$I386INC/lwp_private.h" ] && grep -q 'include <x86/lwp_private.h>' "$I386INC/lwp_private.h"; then
  echo "(machine shim jiz OK — idempotence)"
else
  mkdir -p "$I386INC" || FAIL=$((FAIL+1))
  cat > "$I386INC/lwp_private.h" << 'I386EOF'
/*	$NetBSD: lwp_private.h,v 1.1 2024/11/30 01:04:10 christos Exp $	*/

#include <x86/lwp_private.h>
I386EOF
  echo "vytvorena: $I386INC/lwp_private.h"
fi
mkdir -p "$DEST/usr/include/x86" || FAIL=$((FAIL+1))
cp -p "$X86INC/lwp_private.h" "$DEST/usr/include/x86/lwp_private.h" || FAIL=$((FAIL+1))
cp -p "$I386INC/lwp_private.h" "$DEST/usr/include/machine/lwp_private.h" || FAIL=$((FAIL+1))
cmp -s "$X86INC/lwp_private.h" "$DEST/usr/include/x86/lwp_private.h" && cmp -s "$I386INC/lwp_private.h" "$DEST/usr/include/machine/lwp_private.h" && echo "destdir kopie shodne OK" || { echo "FAIL: destdir kopie se neshoduji"; FAIL=$((FAIL+1)); }

echo "=== 3. aserce ==="
grep -q 'MINIX: machine/mcontext.h already provides' "$X86INC/lwp_private.h" && grep -q 'include <machine/mcontext.h>' "$X86INC/lwp_private.h" && grep -q 'include <x86/lwp_private.h>' "$I386INC/lwp_private.h" && echo "aserce: hlavicky OK" || { echo "aserce FAIL"; FAIL=$((FAIL+1)); }

echo "=== 4. final: replay compile mdreloc.o z logu (fallback mkdep) ==="
TMPD=/tmp/cv-test.$$
mkdir -p "$TMPD" || { echo "FAIL: mkdir $TMPD"; FAIL=$((FAIL+1)); }
CMDLINE=$(awk '/^CC=/ && /mdreloc\.c/ && $0 !~ /nbmkdep/ { last=$0 } END { if (last != "") print last }' "$LOG" 2>/dev/null)
rc=1
if [ -n "${CMDLINE:-}" ]; then
  echo "--- replay compile (cmd z logu, lekce 25: -o odstranit + append vlastni) ---"
  BASE=$(printf '%s' "$CMDLINE" | sed 's# -o [^ ]\{1,\}##')
  CW=$OBJDIR
  [ -d "$CW" ] || CW="$TMPD"
  ( cd "$CW" && eval "$BASE -o $TMPD/mdreloc.o" ) > "$TMPD/out.log" 2>&1
  rc=$?
  if [ -s "$TMPD/out.log" ]; then echo "--- compile vystup ---"; sed -n '1,20p' "$TMPD/out.log"; fi
  if [ "$rc" -eq 0 ] && [ -s "$TMPD/mdreloc.o" ]; then
    echo "final OK: mdreloc.o zkompilovano (rc=0), hlavicky se resi bez redefinice"
  else
    echo "final FAIL: compile rc=$rc"
    FAIL=$((FAIL+1))
  fi
else
  echo "--- compile cmd v logu nenalezen, fallback: mkdep replay ---"
  ( cd "$TMPD" && CC="$CLANG" "$NBMKDEP" -f mdreloc.d.tmp -- -std=gnu99 --sysroot="$DEST" -fpic -DELFSIZE=32 -DRTLD_COMMON_CALL_IFUNC_REL -DLIBDIR='"/usr/lib"' -D_PATH_RTLD='"/usr/libexec/ld.elf_so"' -I"$TREE/libexec/ld.elf_so" -I. -D_KERNTYPES -DRTLD_LOADER -D_LIBC_INTERNAL -DGNU_RELRO -D_RTLD_SOURCE -DHAVE_INITFINI_ARRAY "$MDRELOC" ) > "$TMPD/out.log" 2>&1
  rc=$?
  if [ -s "$TMPD/out.log" ]; then echo "--- mkdep vystup ---"; cat "$TMPD/out.log"; fi
  if [ "$rc" -eq 0 ] && [ -s "$TMPD/mdreloc.d.tmp" ]; then
    echo "final OK (fallback): mkdep rc=0, mdreloc.d.tmp vzniklo"
  else
    echo "final FAIL (fallback): mkdep rc=$rc"
    FAIL=$((FAIL+1))
  fi
fi
rm -rf "$TMPD"

echo "=== VYSLEDEK ==="
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK — spustit build pres GUI; pak diag"
else
  echo "VYSLEDEK: FAIL ($FAIL) — poslat cely vystup"
fi
exit "$FAIL"
