#!/bin/sh
# nbsd-fix-batch-cx: rtld.c — zastarale destdir hlavicky (unistd.h __fork, link_elf.h r_ldbase)
# + diag bloku "parameter name omitted" (rtld.c r. 2336-2343, fix v dalsi davce)
set -u
FAIL=0
TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
LOG=$TREE/nbsd-upgrade.log.build
RTLD=$TREE/libexec/ld.elf_so/rtld.c
UNISTD=$TREE/include/unistd.h
LINKE=$TREE/include/link_elf.h
UNISTD_D=$DEST/usr/include/unistd.h
LINKE_D=$DEST/usr/include/link_elf.h
OBJDIR=$TREE/../obj/libexec/ld.elf_so
TOOLDIR=$TREE/../obj/tooldir.FreeBSD-15.2-STABLE-amd64/bin
CLANGBIN=$TOOLDIR/i586-elf32-minix-clang
TMPALL=/tmp/cx-batch.$$
mkdir -p "$TMPALL"
cleanup() { rm -rf "$TMPALL"; }

echo "=== 0. overeni __minix v toolchainu ==="
if printf '#ifndef __minix\n#error __minix undefined\n#endif\nint x;\n' | "$CLANGBIN" --sysroot=nonexistent -fsyntax-only -x c - 2>/dev/null; then
  echo "__minix definovan OK (syntax-only)"
else
  echo "FAIL: __minix NENI definovan v $CLANGBIN"
  FAIL=$((FAIL+1))
fi

echo "=== 1. stav + diag ==="
echo "--- include/unistd.h: vyskyty __fork/_LIBC_INTERNAL ---"
if grep -q '__fork' "$UNISTD"; then grep -n '__fork\|_LIBC_INTERNAL' "$UNISTD"; else echo "(__fork chybi — zastarala hlavicka)"; fi
echo "--- include/unistd.h: poslednich 8 radku ---"
tail -8 "$UNISTD"
echo "--- include/link_elf.h: struct r_debug ---"
if grep -q 'r_ldbase' "$LINKE"; then
  grep -n 'r_ldbase' "$LINKE"
else
  awk 'index($0, "struct r_debug") > 0 { on = 1 }
       on { print NR ": " $0 }
       on && index($0, "};") == 1 { exit }' "$LINKE" || echo "(struct r_debug nenalezen)"
fi
echo "--- destdir kopie ---"
ls -la "$UNISTD_D" "$LINKE_D" 2>/dev/null || echo "(nejaka destdir kopie chybi)"
echo "--- rtld.c r. 2325-2350 (blok parameter name omitted) ---"
sed -n '2325,2350p' "$RTLD"
echo "--- rtld.c: vyskyty __minix (head 15) ---"
if grep -q '__minix' "$RTLD"; then grep -n '__minix' "$RTLD" | head -15; else echo "(zadne __minix guardy v rtld.c)"; fi

echo "=== 2. fix A: include/unistd.h — blok _LIBC_INTERNAL (__fork) ==="
if grep -q '__fork' "$UNISTD"; then
  echo "(idempotence: __fork jiz deklarovano)"
else
  NEND=$(awk 'index($0, "__END_DECLS") == 1 { n++ } END { print n + 0 }' "$UNISTD")
  if [ "$NEND" -ne 1 ]; then
    echo "FAIL: ocekavana presne 1 radka __END_DECLS, nalezeno $NEND"
    FAIL=$((FAIL+1))
  else
    cp "$UNISTD" "$UNISTD.pre-cx"
    awk '
BEGIN { done = 0 }
{
  if (!done && index($0, "__END_DECLS") == 1) {
    print "/* MINIX: _LIBC_INTERNAL fork decls (sync netbsd-11) */"
    print "#ifdef _LIBC_INTERNAL"
    print "pid_t\t__fork(void);"
    print "pid_t\t__locked_fork(int *) __weak;"
    print "#endif /* _LIBC_INTERNAL */"
    done = 1
  }
  print
}' "$UNISTD" > "$TMPALL/unistd.new" && mv "$TMPALL/unistd.new" "$UNISTD"
    echo "blok vlozen pred __END_DECLS (zaloha: include/unistd.h.pre-cx)"
    cp "$UNISTD" "$UNISTD_D"
    if cmp -s "$UNISTD" "$UNISTD_D"; then
      echo "destdir kopie shodna OK"
    else
      echo "FAIL: destdir unistd.h se neshoduje"
      FAIL=$((FAIL+1))
    fi
  fi
fi

echo "=== 3. fix B: include/link_elf.h — clen r_ldbase v struct r_debug ==="
if grep -q 'r_ldbase' "$LINKE"; then
  echo "(idempotence: r_ldbase jiz pritomen)"
else
  NDBG=$(awk 'index($0, "struct r_debug") > 0 { n++ } END { print n + 0 }' "$LINKE")
  if [ "$NDBG" -ne 1 ]; then
    echo "FAIL: ocekavana presne 1 definice struct r_debug, nalezeno $NDBG"
    FAIL=$((FAIL+1))
  else
    cp "$LINKE" "$LINKE.pre-cx"
    awk '
BEGIN { on = 0; done = 0 }
{
  if (!done && index($0, "struct r_debug") > 0) { on = 1 }
  if (on && !done && index($0, "};") == 1) {
    print "	/* MINIX: r_ldbase (sync netbsd-11) */"
    print "	void *r_ldbase;			/* base address of RTLD */"
    done = 1
  }
  print
}' "$LINKE" > "$TMPALL/linke.new" && mv "$TMPALL/linke.new" "$LINKE"
    echo "clen r_ldbase vlozen do struct r_debug (zaloha: include/link_elf.h.pre-cx)"
    cp "$LINKE" "$LINKE_D"
    if cmp -s "$LINKE" "$LINKE_D"; then
      echo "destdir kopie shodna OK"
    else
      echo "FAIL: destdir link_elf.h se neshoduje"
      FAIL=$((FAIL+1))
    fi
  fi
fi

echo "=== 4. aserce ==="
if grep -q 'MINIX: _LIBC_INTERNAL fork decls' "$UNISTD" && grep -q '__fork' "$UNISTD_D"; then
  echo "aserce A: unistd.h (strom + destdir) OK"
else
  echo "aserce A FAIL: unistd.h"
  FAIL=$((FAIL+1))
fi
if grep -q 'MINIX: r_ldbase' "$LINKE" && grep -q 'r_ldbase' "$LINKE_D"; then
  echo "aserce B: link_elf.h (strom + destdir) OK"
else
  echo "aserce B FAIL: link_elf.h"
  FAIL=$((FAIL+1))
fi

echo "=== 5. final: replay compile rtld.o z logu ==="
CMDLINE=$(awk '/^CC=/ && /rtld\.c/ && $0 !~ /nbmkdep/ { last=$0 } END { if (last != "") print last }' "$LOG")
SRCMODE="cmd-from-log"
if [ -z "$CMDLINE" ]; then
  CMDLINE=$(awk -v cb="$CLANGBIN" 'index($0, cb) > 0 && index($0, "rtld.c") > 0 && index($0, "nbmkdep") == 0 && index($0, " -c ") > 0 { last=$0 } END { if (last != "") print last }' "$LOG")
  SRCMODE="cmd-direct"
fi
if [ -z "$CMDLINE" ]; then
  REF=$(awk -v cb="$CLANGBIN" 'index($0, cb) > 0 && index($0, "ld.elf_so") > 0 && index($0, "nbmkdep") == 0 && index($0, " -c ") > 0 { last=$0 } END { if (last != "") print last }' "$LOG")
  if [ -n "$REF" ]; then
    CMDLINE=$(printf '%s' "$REF" | awk -v new="$RTLD" '{ if ($NF ~ /\.c$/) $(NF) = new; print }')
    SRCMODE="cmd-flagset-reuse"
  fi
fi
if [ -n "$CMDLINE" ]; then
  echo "--- replay compile ($SRCMODE, lekce 25: -o odstranit + append vlastni) ---"
  BASE=$(printf '%s' "$CMDLINE" | sed 's# -o [^ ]\{1,\}##' | tr -s ' ')
  TMPD="$TMPALL/replay"
  mkdir -p "$TMPD"
  CW="$OBJDIR"
  [ -d "$CW" ] || CW="$TMPD"
  {
    printf 'cd "%s"\n' "$CW"
    printf '%s -o "%s"\n' "$BASE" "$TMPD/rtld.o"
  } > "$TMPD/cmd.sh"
  sh "$TMPD/cmd.sh" > "$TMPD/out.log" 2>&1
  rc=$?
  if [ -s "$TMPD/out.log" ]; then
    echo "--- compile vystup ---"
    cat "$TMPD/out.log"
  fi
  HDRERR=0
  if grep -q 'r_ldbase' "$TMPD/out.log" || grep -q "implicit declaration of function '__fork'" "$TMPD/out.log"; then
    HDRERR=1
  fi
  if [ "$rc" -eq 0 ] && [ -s "$TMPD/rtld.o" ]; then
    echo "final OK: rtld.o zkompilovano (rc=0), hlavickove chyby odstraneny"
  elif [ "$HDRERR" -eq 1 ]; then
    echo "final FAIL: chyby hlavicek pretrvavaji"
    FAIL=$((FAIL+1))
  else
    echo "final CASTECNE OK: chyby r_ldbase/__fork odstraneny; zbyvaji chyby v rtld.c (viz vyse, nejcasteji blok parameter name omitted)"
  fi
else
  echo "final FAIL: v logu neni zadny pouzitelny cmd pro rtld.c"
  FAIL=$((FAIL+1))
  echo "--- diag logu: vyskyty rtld (pro dalsi iteraci) ---"
  if grep -q 'rtld' "$LOG"; then
    grep -n 'rtld' "$LOG" | head -30
  else
    echo "(log neobsahuje rtld vubec)"
  fi
fi

if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK — spustit build pres GUI; pak diag"
  cleanup
else
  echo "VYSLEDEK: FAIL ($FAIL) — poslat cely vystup"
fi
exit $FAIL
