#!/bin/sh
# nbsd-fix-batch-db: destdir/usr/lib/libc_pic.a — linker hleda -lc_pic od
# PRVNIHO -L na link radce, coz je destdir/usr/lib (pred -L obj/lib/libc),
# takze stale bere stary archiv bez __fork, i kdyz obj archiv uz symbol ma.
# Fix: doplnit pripadne obj archiv (fork.o od DA) a sync obj → destdir
# (zaloha .pre-db, cmp), pak replay link ld.elf_so.
set -u
FAIL=0
TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
OBJLIB=$TREE/../obj/lib/libc
PIC_O=$OBJLIB/libc_pic.a
PIC_D=$DEST/usr/lib/libc_pic.a
FORKO=$OBJLIB/fork.o
LD_DIR=$TREE/../obj/libexec/ld.elf_so
TMPALL=/tmp/db-batch.$$
mkdir -p "$TMPALL"
cleanup() { rm -rf "$TMPALL"; }

echo "=== 1. diag ==="
ls -la "$PIC_O" "$PIC_D" 2>/dev/null
SYMO=$(nm "$PIC_O" 2>/dev/null | grep -w '__fork' | head -3)
if [ -n "$SYMO" ]; then
  echo "obj archiv: $SYMO"
else
  echo "obj archiv: bez __fork"
fi
SYMD=$(nm "$PIC_D" 2>/dev/null | grep -w '__fork' | head -3)
if [ -n "$SYMD" ]; then
  echo "destdir archiv: $SYMD"
else
  echo "destdir archiv: bez __fork"
fi

echo "=== 2. fix A: obj archiv s __fork ==="
if [ -n "$SYMO" ]; then
  echo "obj archiv OK (DA uz probehla)"
else
  if [ -f "$FORKO" ] && nm "$FORKO" 2>/dev/null | grep -q -w '__fork'; then
    cp "$PIC_O" "$PIC_O.pre-db"
    echo "zaloha: libc_pic.a.pre-db (obj)"
    (cd "$OBJLIB" && ar r libc_pic.a fork.o && ranlib libc_pic.a) > "$TMPALL/ar.out" 2>&1
    if [ -s "$TMPALL/ar.out" ]; then
      echo "--- vystup ar/ranlib ---"
      cat "$TMPALL/ar.out"
    fi
    SYMO=$(nm "$PIC_O" 2>/dev/null | grep -w '__fork' | head -3)
    if [ -n "$SYMO" ]; then
      echo "obj archiv doplnen: $SYMO"
    else
      echo "FAIL: obj archiv stale bez __fork"
      FAIL=$((FAIL+1))
    fi
  else
    echo "FAIL: fork.o se symbolem chybi v obj (spustte sh fix-batch-da.sh)"
    FAIL=$((FAIL+1))
  fi
fi

echo "=== 3. fix B: sync obj -> destdir ==="
if [ "$FAIL" -eq 0 ]; then
  if [ -f "$PIC_D" ]; then
    cp "$PIC_D" "$PIC_D.pre-db"
    echo "zaloha: libc_pic.a.pre-db (destdir)"
  fi
  cp "$PIC_O" "$PIC_D"
  if cmp -s "$PIC_O" "$PIC_D"; then
    echo "destdir kopie shodna s obj OK"
  else
    echo "FAIL: destdir kopie se neshoduje s obj"
    FAIL=$((FAIL+1))
  fi
fi

echo "=== 4. final: replay link ld.elf_so z logu ==="
SYMD2=$(nm "$PIC_D" 2>/dev/null | grep -w '__fork' | head -1)
if [ -z "$SYMD2" ]; then
  echo "final PRESKOCDEN: destdir archiv stale bez __fork; poslat cely vystup"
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
    if grep -q "undefined reference to .__fork" "$TMPD/out.log"; then
      echo "final FAIL: __fork stale chybi (kontrola obou archivu vyse)"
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
