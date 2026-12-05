#!/bin/sh
# nbsd-fix-batch-dc: poradi clena fork.o v libc_pic.a. Linker scanuje archiv
# jednim pruchodem: fork.o (pridan ar r na konec) se extrahuje kvuli __fork,
# ale jeho undefined __cerror jiz nemuze zavinit clen cerror.o, ktery lezi
# driv v archivu. Fix: presunout fork.o PRED cerror.o (ar mb), sync do
# destdir (zaloha .pre-dc, cmp), pak replay link ld.elf_so.
set -u
FAIL=0
TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
OBJLIB=$TREE/../obj/lib/libc
PIC_O=$OBJLIB/libc_pic.a
PIC_D=$DEST/usr/lib/libc_pic.a
LD_DIR=$TREE/../obj/libexec/ld.elf_so
TMPALL=/tmp/dc-batch.$$
mkdir -p "$TMPALL"
cleanup() { rm -rf "$TMPALL"; }

echo "=== 1. diag ==="
ls -la "$PIC_O" "$PIC_D" 2>/dev/null
echo "--- cleni archivu fork/cerror (ar t, cisla = pozice) ---"
ar t "$PIC_O" | grep -n 'fork\|cerror'
SYMO=$(nm "$PIC_O" 2>/dev/null | grep -w '__fork' | head -1)
if [ -n "$SYMO" ]; then
  echo "obj archiv: $SYMO"
else
  echo "obj archiv: bez __fork"
fi

echo "=== 2. rozhodnuti ==="
if [ -z "$SYMO" ]; then
  echo "FAIL: obj archiv bez __fork (spustte sh fix-batch-da.sh, pak sh fix-batch-db.sh)"
  FAIL=$((FAIL+1))
else
  CMEM=$(ar t "$PIC_O" | grep 'cerror' | head -1)
  FPOS=$(ar t "$PIC_O" | grep -n '^fork\.o$' | head -1 | cut -d: -f1)
  if [ -z "$CMEM" ]; then
    echo "FAIL: clen cerror v archivu nenalezen (poslat cely vystup, diag vyse)"
    FAIL=$((FAIL+1))
  elif [ -z "$FPOS" ]; then
    echo "FAIL: clen fork.o v archivu nenalezen (spustte sh fix-batch-da.sh)"
    FAIL=$((FAIL+1))
  else
    CPOS=$(ar t "$PIC_O" | grep -n "^$CMEM\$" | head -1 | cut -d: -f1)
    echo "pozice: fork.o=$FPOS, $CMEM=$CPOS"
    if [ "$FPOS" -lt "$CPOS" ]; then
      echo "poradi jiz OK, presun preskocen"
    else
      echo "=== 3. fix: presun fork.o pred $CMEM ==="
      cp "$PIC_O" "$PIC_O.pre-dc"
      echo "zaloha: libc_pic.a.pre-dc (obj)"
      if ar mb "$CMEM" "$PIC_O" fork.o > "$TMPALL/ar.out" 2>&1; then
        if [ -s "$TMPALL/ar.out" ]; then
          echo "--- vystup ar ---"
          cat "$TMPALL/ar.out"
        fi
        FPOS2=$(ar t "$PIC_O" | grep -n '^fork\.o$' | head -1 | cut -d: -f1)
        CPOS2=$(ar t "$PIC_O" | grep -n "^$CMEM\$" | head -1 | cut -d: -f1)
        SYMO2=$(nm "$PIC_O" 2>/dev/null | grep -w '__fork' | head -1)
        if [ -n "$FPOS2" ] && [ -n "$CPOS2" ] && [ "$FPOS2" -lt "$CPOS2" ] && [ -n "$SYMO2" ]; then
          echo "poradi upraveno OK (fork.o=$FPOS2, $CMEM=$CPOS2), symbol zachovan"
        else
          echo "FAIL: presun se nepovedl (fork.o=$FPOS2, $CMEM=$CPOS2, nm: $SYMO2)"
          FAIL=$((FAIL+1))
        fi
      else
        echo "--- vystup ar ---"
        cat "$TMPALL/ar.out"
        echo "FAIL: ar mb selhal (zaloha: libc_pic.a.pre-dc)"
        FAIL=$((FAIL+1))
      fi
    fi
  fi
fi

echo "=== 4. sync obj -> destdir ==="
if [ "$FAIL" -eq 0 ]; then
  if [ -f "$PIC_D" ]; then
    cp "$PIC_D" "$PIC_D.pre-dc"
    echo "zaloha: libc_pic.a.pre-dc (destdir)"
  fi
  cp "$PIC_O" "$PIC_D"
  if cmp -s "$PIC_O" "$PIC_D"; then
    echo "destdir kopie shodna s obj OK"
  else
    echo "FAIL: destdir kopie se neshoduje s obj"
    FAIL=$((FAIL+1))
  fi
fi

echo "=== 5. final: replay link ld.elf_so z logu ==="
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
      echo "final FAIL: __cerror stale chybi (poradi clenu, poslat cely vystup)"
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
