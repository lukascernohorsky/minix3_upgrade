#!/bin/sh
# nbsd-fix-batch-da: libc_pic.a — symbol __fork stale chybi i po touch fork.S
# (make archiv mezi buildy nerebuildoval). Fix: fork.o zkompilovat primo
# toolchainem (3 varianty flagu, verifikace nm), vlozit do archivu
# (ar r + ranlib, zaloha libc_pic.a.pre-da), pak replay link ld.elf_so.
set -u
FAIL=0
TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
ARCHDIR=$TREE/lib/libc/arch/i386
FORKS=$ARCHDIR/sys/fork.S
OBJLIB=$TREE/../obj/lib/libc
PIC_A=$OBJLIB/libc_pic.a
LD_DIR=$TREE/../obj/libexec/ld.elf_so
TOOLDIR=$TREE/../obj/tooldir.FreeBSD-15.2-STABLE-amd64/bin
CLANGBIN=$TOOLDIR/i586-elf32-minix-clang
TMPALL=/tmp/da-batch.$$
mkdir -p "$TMPALL"
cleanup() { rm -rf "$TMPALL"; }

echo "=== 1. diag ==="
if [ -f "$FORKS" ] && grep -q '__fork' "$FORKS"; then
  echo "fork.S OK (obsahuje _SYSCALL(__fork,fork))"
else
  echo "FAIL: fork.S s __fork chybi (nejprve sh fix-batch-cz.sh / fix A)"
  FAIL=$((FAIL+1))
fi
echo "--- obsah obj/lib/libc (prvnich 15) ---"
ls -la "$OBJLIB" 2>/dev/null | head -15
echo "--- kontext vetve lib v logu ---"
grep -n -B8 'dependall-lib] Error code 2' "$LOG" | head -25
grep -n 'another branch' "$LOG" | head -5

echo "=== 2. stav symbolu v archivu ==="
HAVE=0
if [ -f "$PIC_A" ]; then
  ls -la "$PIC_A"
  SYMF=$(nm "$PIC_A" 2>/dev/null | grep -w '__fork' | head -3)
  if [ -n "$SYMF" ]; then
    HAVE=1
    echo "archiv uz __fork obsahuje:"
    echo "$SYMF"
  else
    echo "(symbol __fork v libc_pic.a NENI)"
  fi
else
  echo "FAIL: libc_pic.a chybi: $PIC_A"
  FAIL=$((FAIL+1))
fi

if [ "$HAVE" -eq 0 ] && [ "$FAIL" -eq 0 ]; then
  echo "=== 3. fix: kompilace fork.o + vlozeni do archivu ==="
  FOO=""
  if [ -f "$OBJLIB/fork.o" ]; then
    FOO=$(nm "$OBJLIB/fork.o" 2>/dev/null | grep -w '__fork' | head -1)
  fi
  OKO=0
  if [ -n "$FOO" ]; then
    echo "existujici fork.o uz __fork obsahuje, kompilace preskocena"
    OKO=1
  else
    VAR=1
    while [ "$VAR" -le 3 ] && [ "$OKO" -eq 0 ]; do
      rm -f "$OBJLIB/fork.o.new"
      case "$VAR" in
        1) (cd "$OBJLIB" && "$CLANGBIN" --sysroot="$DEST" -c -I"$ARCHDIR" -D_LIBC -D__PIC__ -o fork.o.new "$FORKS") > "$TMPALL/cc$VAR.out" 2>&1 ;;
        2) (cd "$OBJLIB" && "$CLANGBIN" --sysroot="$DEST" -c -I"$ARCHDIR" -I"$OBJLIB" -D_LIBC -D__PIC__ -o fork.o.new "$FORKS") > "$TMPALL/cc$VAR.out" 2>&1 ;;
        3) (cd "$OBJLIB" && "$CLANGBIN" --sysroot="$DEST" -c -I"$ARCHDIR" -I"$OBJLIB" -o fork.o.new "$FORKS") > "$TMPALL/cc$VAR.out" 2>&1 ;;
      esac
      rc=$?
      if [ -s "$TMPALL/cc$VAR.out" ]; then
        echo "--- vystup varianty $VAR ---"
        cat "$TMPALL/cc$VAR.out"
      fi
      if [ "$rc" -eq 0 ]; then
        FOO=$(nm "$OBJLIB/fork.o.new" 2>/dev/null | grep -w '__fork' | head -1)
        if [ -n "$FOO" ]; then
          OKO=1
          if [ -f "$OBJLIB/fork.o" ]; then
            cp "$OBJLIB/fork.o" "$OBJLIB/fork.o.pre-da"
            echo "zaloha: fork.o.pre-da"
          fi
          mv "$OBJLIB/fork.o.new" "$OBJLIB/fork.o"
          echo "varianta $VAR OK: fork.o obsahuje __fork"
        fi
      fi
      VAR=$((VAR+1))
    done
  fi
  if [ "$OKO" -eq 1 ]; then
    cp "$PIC_A" "$PIC_A.pre-da"
    echo "zaloha: libc_pic.a.pre-da"
    if (cd "$OBJLIB" && ar r libc_pic.a fork.o && ranlib libc_pic.a) > "$TMPALL/ar.out" 2>&1; then
      if [ -s "$TMPALL/ar.out" ]; then
        echo "--- vystup ar/ranlib ---"
        cat "$TMPALL/ar.out"
      fi
      SYMF2=$(nm "$PIC_A" 2>/dev/null | grep -w '__fork' | head -3)
      if [ -n "$SYMF2" ]; then
        echo "symbol vlozen do libc_pic.a OK:"
        echo "$SYMF2"
      else
        echo "FAIL: po ar r/ranlib symbol v archivu chybi"
        FAIL=$((FAIL+1))
      fi
    else
      echo "--- vystup ar/ranlib ---"
      cat "$TMPALL/ar.out"
      echo "FAIL: ar r / ranlib selhaly (zaloha: libc_pic.a.pre-da)"
      FAIL=$((FAIL+1))
    fi
  else
    echo "FAIL: fork.o se nepodarilo zkompilovat ani jednou variantou flagu"
    FAIL=$((FAIL+1))
  fi
fi

echo "=== 4. final: replay link ld.elf_so z logu ==="
HAVE2=0
SYMF3=$(nm "$PIC_A" 2>/dev/null | grep -w '__fork' | head -1)
if [ -n "$SYMF3" ]; then
  HAVE2=1
fi
if [ "$HAVE2" -eq 0 ]; then
  echo "final PRESKOCDEN: archiv stale bez __fork; poslat cely vystup"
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
      echo "final FAIL: __fork stale chybi (kontrola archivu vyse)"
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
