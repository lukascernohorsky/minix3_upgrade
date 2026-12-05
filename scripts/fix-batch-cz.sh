#!/bin/sh
# nbsd-fix-batch-cz: libc — chybejici symbol __fork pri linku ld.elf_so
# (undefined reference to '__fork' z __locked_fork v rtld.c).
# netbsd-11 i MINIX3 definuji __fork v lib/libc/arch/i386/sys/fork.S
# (_SYSCALL(__fork,fork), zarazeno v lib/libc/sys/Makefile.inc SRCS).
# Diag: zdroj + SYS.h + symbol v libc_pic.a (obj); fix: pripadna instalace
# fork.S (sync netbsd-11 v1.10) a/nebo touch pro vynuceny rebuild libc_pic.a.
set -u
FAIL=0
TREE=/usr/home/cerluk/Projekty/minix3
LOG=$TREE/nbsd-upgrade.log.build
ARCHDIR=$TREE/lib/libc/arch/i386
FORKS=$ARCHDIR/sys/fork.S
SYSH=$ARCHDIR/SYS.h
SRCSM=$TREE/lib/libc/sys/Makefile.inc
PIC_A=$TREE/../obj/lib/libc/libc_pic.a
LD_DIR=$TREE/../obj/libexec/ld.elf_so
TMPALL=/tmp/cz-batch.$$
mkdir -p "$TMPALL"
cleanup() { rm -rf "$TMPALL"; }

echo "=== 1. diag ==="
if [ -f "$FORKS" ]; then
  echo "--- fork.S existuje; vyskyty __fork ---"
  grep -n '__fork' "$FORKS" | head -5
  ls -la "$FORKS"
else
  echo "fork.S V STROMU CHYBI: $FORKS"
fi
if [ -f "$SYSH" ]; then
  echo "SYS.h OK: $SYSH"
else
  echo "POZOR: SYS.h chybi: $SYSH"
fi
if [ -f "$SRCSM" ]; then
  echo "--- lib/libc/sys/Makefile.inc: fork v SRCS ---"
  grep -n 'fork' "$SRCSM" | head -5
else
  echo "POZOR: $SRCSM chybi"
fi
echo "--- libc_pic.a (obj): archiv + symbol __fork ---"
if [ -f "$PIC_A" ]; then
  ls -la "$PIC_A"
  SYMF=$(nm "$PIC_A" 2>/dev/null | grep -w '__fork' | head -3)
  if [ -n "$SYMF" ]; then
    echo "$SYMF"
  else
    echo "(symbol __fork v libc_pic.a NENI)"
  fi
else
  echo "libc_pic.a CHYBI: $PIC_A"
fi
echo "--- log: fork.S / libc_pic zminky ---"
grep -n 'fork\.S\|fork\.o' "$LOG" | head -10
grep -n 'libc_pic' "$LOG" | head -5

echo "=== 2. rozhodnuti ==="
MISS_SRC=0
if [ ! -f "$FORKS" ] || ! grep -q '__fork' "$FORKS"; then
  MISS_SRC=1
fi
MISS_OBJ=0
if [ ! -f "$PIC_A" ] || ! nm "$PIC_A" 2>/dev/null | grep -q -w '__fork'; then
  MISS_OBJ=1
fi
echo "MISS_SRC=$MISS_SRC MISS_OBJ=$MISS_OBJ"

if [ "$MISS_SRC" -eq 1 ]; then
  echo "=== 3. fix A: instalace fork.S (sync netbsd-11 fork.S v1.10) ==="
  if [ -f "$FORKS" ]; then
    cp "$FORKS" "$FORKS.pre-cz"
    echo "zaloha: fork.S.pre-cz"
  fi
  cat > "$TMPALL/fork.S.new" <<'EOF'
/* MINIX: __fork syscall wrapper (sync netbsd-11 libc fork.S v1.10) */
/*	$NetBSD: fork.S,v 1.10 2014/05/23 02:34:19 uebayasi Exp $	*/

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
 *	from: @(#)fork.s	5.1 (Berkeley) 4/23/90
 */

#include <machine/asm.h>
#if defined(SYSLIBC_SCCS) && !defined(lint)
	RCSID("$NetBSD: fork.S,v 1.10 2014/05/23 02:34:19 uebayasi Exp $")
#endif /* SYSLIBC_SCCS and not lint */

#include "SYS.h"

_SYSCALL(__fork,fork)
	decl	%edx	/* from 1 to 0 in child, 0 to -1 in parent */
	andl	%edx,%eax
	ret		/* pid = fork(); */
END(__fork)
EOF
  mkdir -p "$ARCHDIR/sys"
  mv "$TMPALL/fork.S.new" "$FORKS"
  echo "fork.S nainstalovan"
else
  echo "=== 3. fix A: preskocen (fork.S s __fork jiz pritomen) ==="
fi

if [ "$MISS_OBJ" -eq 1 ]; then
  echo "=== 4. fix B: touch fork.S (vynuti rebuild libc_pic.a v pristim buildu) ==="
  if [ -f "$FORKS" ]; then
    touch "$FORKS"
    echo "touch proveden; libc_pic.a se rebuilduje pri pristim GUI buildu (dependall)"
  else
    echo "FAIL: fork.S po fix A chybi, touch nelze provest"
    FAIL=$((FAIL+1))
  fi
else
  echo "=== 4. fix B: preskocen (libc_pic.a uz __fork obsahuje) ==="
fi

echo "=== 5. final: replay link ld.elf_so z logu ==="
if [ "$MISS_OBJ" -eq 1 ]; then
  echo "final PRESKOCDEN: libc_pic.a neobsahuje __fork; spustte build pres GUI (rebuild libc), pak znovu sh fix-batch-cz.sh pro replay linku"
else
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
    if grep -q "undefined reference to '__fork'" "$TMPD/out.log"; then
      echo "final FAIL: __fork stale chybi (kontrola libc_pic.a, skutecny nm vystup vyse)"
      FAIL=$((FAIL+1))
    elif [ "$rc" -eq 0 ]; then
      echo "final OK: ld.elf_so slinkovano, symbol __fork vyresen"
    else
      echo "final CASTECNE OK: chyba __fork odstranena; zbyvaji jine chyby (poslat cely vystup)"
    fi
  else
    echo "final FAIL: v logu neni link cmd pro ld.elf_so"
    FAIL=$((FAIL+1))
  fi
fi

if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK, spustit build pres GUI; pak diag"
  cleanup
else
  echo "VYSLEDEK: FAIL ($FAIL), poslat cely vystup"
fi
exit $FAIL
