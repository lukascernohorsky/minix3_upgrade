#!/bin/sh
# nbsd-fix-batch-dd: __cerror v libc_pic.a. Archiv nema cerror clen, fork.o
# (od DA/DC) na nej odkazuje. Fix: zkompilovat cerror.S → cerror.o (instalace
# netbsd-11 v1.19, pokud ve stromu chybi), vlozit do archivu za fork.o a
# fork.o presunout na zacatek (jednorazovy pruchod linkeru: __fork → __cerror
# → __errno lezi pozdeji), sync obj → destdir, replay link ld.elf_so.
set -u
FAIL=0
TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
ARCHDIR=$TREE/lib/libc/arch/i386
CSRC=$ARCHDIR/sys/cerror.S
OBJLIB=$TREE/../obj/lib/libc
PIC_O=$OBJLIB/libc_pic.a
PIC_D=$DEST/usr/lib/libc_pic.a
LD_DIR=$TREE/../obj/libexec/ld.elf_so
TOOLDIR=$TREE/../obj/tooldir.FreeBSD-15.2-STABLE-amd64/bin
CLANGBIN=$TOOLDIR/i586-elf32-minix-clang
TMPALL=/tmp/dd-batch.$$
mkdir -p "$TMPALL"
cleanup() { rm -rf "$TMPALL"; }

echo "=== 1. diag ==="
ls -la "$PIC_O" "$PIC_D" 2>/dev/null
echo "--- cleni archivu err/fork ---"
ar t "$PIC_O" | grep -n -i 'err\|fork' | head -10
echo "--- symboly v archivu ---"
nm "$PIC_O" 2>/dev/null | grep -w '__fork' | head -1
nm "$PIC_O" 2>/dev/null | grep -w '__cerror' | head -1
if [ -f "$CSRC" ]; then
  echo "cerror.S OK: $CSRC"
else
  echo "cerror.S ve stromu CHYBI: $CSRC"
fi

echo "=== 2. rozhodnuti ==="
SYMF=$(nm "$PIC_O" 2>/dev/null | grep -w '__fork' | grep -v ' U ' | head -1)
SYMC=$(nm "$PIC_O" 2>/dev/null | grep -w '__cerror' | grep -v ' U ' | head -1)
if [ -z "$SYMF" ]; then
  echo "FAIL: obj archiv bez __fork (spustte sh fix-batch-da.sh)"
  FAIL=$((FAIL+1))
fi

NEEDC=0
if [ -z "$SYMC" ]; then
  NEEDC=1
  echo "__cerror v archivu chybi, bude vlozen (kompilace cerror.S)"
fi

if [ "$FAIL" -eq 0 ]; then
  if [ "$NEEDC" -eq 1 ]; then
    echo "=== 3. fix A: cerror.o ==="
    if [ ! -f "$CSRC" ] || ! grep -q 'CERROR' "$CSRC"; then
      if [ -f "$CSRC" ]; then
        cp "$CSRC" "$CSRC.pre-dd"
        echo "zaloha: cerror.S.pre-dd"
      fi
      cat > "$TMPALL/cerror.S.new" <<'EOF'
/* MINIX: __cerror (sync netbsd-11 libc cerror.S v1.19) */
/*	$NetBSD: cerror.S,v 1.19 2025/05/03 19:55:32 riastradh Exp $	*/

/*-
 * Copyright (c) 1990 The Regents of the University of California.
 * All rights reserved.
 *
 * This code is derived from software contributed to Berkeley by
 * William Jolitz.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 * 3. Neither the name of the University nor the names of its contributors
 *    may be used to endorse or promote products derived from this software
 *    without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE REGENTS AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL THE REGENTS OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 *
 *	from: @(#)cerror.s	5.1 (Berkeley) 4/23/90
 */

#include <machine/asm.h>
#if defined(SYSLIBC_SCCS) && !defined(lint)
	RCSID("$NetBSD: cerror.S,v 1.19 2025/05/03 19:55:32 riastradh Exp $")
#endif /* SYSLIBC_SCCS and not lint */

#include "SYS.h"

	.globl	_C_LABEL(__errno)
	.protected	CERROR

_ENTRY(CERROR)
	pushl	%eax
	PIC_PROLOGUE
	call	PIC_PLT(_C_LABEL(__errno))
	PIC_EPILOGUE
	popl	(%eax)
	movl	$-1,%eax
	movl	$-1,%edx
	ret
END(CERROR)
EOF
      mkdir -p "$ARCHDIR/sys"
      mv "$TMPALL/cerror.S.new" "$CSRC"
      echo "cerror.S nainstalovan (sync netbsd-11 v1.19)"
    fi
    OKC=0
    if [ -f "$OBJLIB/cerror.o" ] && nm "$OBJLIB/cerror.o" 2>/dev/null | grep -q -w '__cerror'; then
      echo "existujici cerror.o uz __cerror obsahuje, kompilace preskocena"
      OKC=1
    else
      VAR=1
      while [ "$VAR" -le 3 ] && [ "$OKC" -eq 0 ]; do
        rm -f "$OBJLIB/cerror.o.new"
        case "$VAR" in
          1) (cd "$OBJLIB" && "$CLANGBIN" --sysroot="$DEST" -c -I"$ARCHDIR" -D_LIBC -D__PIC__ -o cerror.o.new "$CSRC") > "$TMPALL/cc$VAR.out" 2>&1 ;;
          2) (cd "$OBJLIB" && "$CLANGBIN" --sysroot="$DEST" -c -I"$ARCHDIR" -I"$OBJLIB" -D_LIBC -D__PIC__ -o cerror.o.new "$CSRC") > "$TMPALL/cc$VAR.out" 2>&1 ;;
          3) (cd "$OBJLIB" && "$CLANGBIN" --sysroot="$DEST" -c -I"$ARCHDIR" -I"$OBJLIB" -o cerror.o.new "$CSRC") > "$TMPALL/cc$VAR.out" 2>&1 ;;
        esac
        rc=$?
        if [ -s "$TMPALL/cc$VAR.out" ]; then
          echo "--- vystup varianty $VAR ---"
          cat "$TMPALL/cc$VAR.out"
        fi
        if [ "$rc" -eq 0 ]; then
          if nm "$OBJLIB/cerror.o.new" 2>/dev/null | grep -q -w '__cerror'; then
            OKC=1
            if [ -f "$OBJLIB/cerror.o" ]; then
              cp "$OBJLIB/cerror.o" "$OBJLIB/cerror.o.pre-dd"
              echo "zaloha: cerror.o.pre-dd"
            fi
            mv "$OBJLIB/cerror.o.new" "$OBJLIB/cerror.o"
            echo "varianta $VAR OK: cerror.o obsahuje __cerror"
          fi
        fi
        VAR=$((VAR+1))
      done
    fi
    if [ "$OKC" -eq 0 ]; then
      echo "FAIL: cerror.o se nepodarilo zkompilovat ani jednou variantou flagu"
      FAIL=$((FAIL+1))
    fi
  fi
fi

if [ "$FAIL" -eq 0 ]; then
  echo "=== 4. fix B: poradi clenu v archivu ==="
  cp "$PIC_O" "$PIC_O.pre-dd"
  echo "zaloha: libc_pic.a.pre-dd (obj)"
  FIRST=$(ar t "$PIC_O" | head -1)
  if [ "$FIRST" != "fork.o" ]; then
    if ar mb "$FIRST" "$PIC_O" fork.o > "$TMPALL/ar1.out" 2>&1; then
      echo "fork.o presunut na zacatek archivu"
    else
      echo "--- vystup ar ---"
      cat "$TMPALL/ar1.out"
      echo "FAIL: ar mb (fork.o na zacatek) selhal"
      FAIL=$((FAIL+1))
    fi
  else
    echo "fork.o jiz na zacatku archivu"
  fi
  if [ "$FAIL" -eq 0 ] && [ "$NEEDC" -eq 1 ]; then
    if (cd "$OBJLIB" && ar r libc_pic.a cerror.o && ar ma fork.o libc_pic.a cerror.o) > "$TMPALL/ar2.out" 2>&1; then
      echo "cerror.o vlozen za fork.o"
    else
      echo "--- vystup ar ---"
      cat "$TMPALL/ar2.out"
      echo "FAIL: vlozeni cerror.o selhalo"
      FAIL=$((FAIL+1))
    fi
  fi
  if [ "$FAIL" -eq 0 ]; then
    FPOS=$(ar t "$PIC_O" | grep -n '^fork\.o$' | head -1 | cut -d: -f1)
    CPOS=$(ar t "$PIC_O" | grep -n '^cerror\.o$' | head -1 | cut -d: -f1)
    SYMF2=$(nm "$PIC_O" 2>/dev/null | grep -w '__fork' | grep -v ' U ' | head -1)
    SYMC2=$(nm "$PIC_O" 2>/dev/null | grep -w '__cerror' | grep -v ' U ' | head -1)
    if [ "$NEEDC" -eq 1 ]; then
      if [ -n "$FPOS" ] && [ -n "$CPOS" ] && [ "$FPOS" -lt "$CPOS" ] && [ -n "$SYMF2" ] && [ -n "$SYMC2" ]; then
        echo "poradi OK (fork.o=$FPOS, cerror.o=$CPOS), symboly v archivu"
      else
        echo "FAIL: verifikace archivu (fork.o=$FPOS, cerror.o=$CPOS, $SYMF2, $SYMC2)"
        FAIL=$((FAIL+1))
      fi
    else
      if [ -n "$FPOS" ] && [ -n "$SYMF2" ] && [ -n "$SYMC2" ]; then
        echo "poradi OK (fork.o=$FPOS), symboly v archivu"
      else
        echo "FAIL: verifikace archivu (fork.o=$FPOS, $SYMF2, $SYMC2)"
        FAIL=$((FAIL+1))
      fi
    fi
  fi
fi

echo "=== 5. sync obj -> destdir ==="
if [ "$FAIL" -eq 0 ]; then
  if [ -f "$PIC_D" ]; then
    cp "$PIC_D" "$PIC_D.pre-dd"
    echo "zaloha: libc_pic.a.pre-dc (destdir, jiz od DC; nyni .pre-dd)"
  fi
  cp "$PIC_O" "$PIC_D"
  if cmp -s "$PIC_O" "$PIC_D"; then
    echo "destdir kopie shodna s obj OK"
  else
    echo "FAIL: destdir kopie se neshoduje s obj"
    FAIL=$((FAIL+1))
  fi
fi

echo "=== 6. final: replay link ld.elf_so z logu ==="
if [ "$FAIL" -eq 0 ]; then
  CMDLINE=$(awk 'index($0, "-Wl,-e,.rtld_start") > 0 && index($0, " -o ld.elf_so ") > 0 { last = $0 } END { if (last != "") print last }' "$LOG")
  if [ -n "$CMDLINE" ]; then
    TMPD="$TMPALL/replay"
    mkdir -p "$TMPD"
    CW="$LD_DIR"
    [ -d "$CW" ] || CW="$TMPD"
    {
      printf 'cd "%s"\n' "$CW"
      printf '%s\n' "$CMDLINE"
    } > "$TMPD/cmd.sh"
    sh "$TMPD/cmd.sh" > "$TMPD/out.log" 2>&1
    rc=$?
    if [ -s "$TMPD/out.log" ]; then
      echo "--- link vystup ---"
      cat "$TMPD/out.log"
    fi
    if grep -q "undefined reference to .__fork" "$TMPD/out.log"; then
      echo "final FAIL: __fork stale chybi (kontrola archivu vyse)"
      FAIL=$((FAIL+1))
    elif grep -q "undefined reference to .__cerror" "$TMPD/out.log"; then
      echo "final FAIL: __cerror stale chybi (kontrola archivu a poradi vyse)"
      FAIL=$((FAIL+1))
    elif grep -q "undefined reference to .__errno" "$TMPD/out.log"; then
      echo "final FAIL: __errno stale chybi (clen s __errno lezi driv nez cerror.o; poslat cely vystup)"
      FAIL=$((FAIL+1))
    elif [ "$rc" -eq 0 ]; then
      echo "final OK: ld.elf_so slinkovano"
    else
      echo "final CASTECNE OK: chyby __fork/__cerror odstraneny; zbyvaji jine chyby (poslat cely vystup)"
    fi
  else
    echo "final FAIL: v logu neni link cmd pro ld.elf_so"
    FAIL=$((FAIL+1))
  fi
else
  echo "final PRESKOCDEN (predchozi FAIL)"
fi

if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK, spustit build pres GUI; pak diag"
  cleanup
else
  echo "VYSLEDEK: FAIL ($FAIL), poslat cely vystup"
fi
exit $FAIL
