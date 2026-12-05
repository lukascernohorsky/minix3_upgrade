#!/bin/sh
# davka AR: build — posix_spawn_fileactions.c errory:
#   191:26: error: use of undeclared identifier 'FAE_CHDIR'
#   192:13: error: no member named 'fae_chdir_path' in
#     'struct posix_spawn_file_actions_entry'
#   212:26: error: use of undeclared identifier 'FAE_FCHDIR'
# Pricina: struct posix_spawn_file_actions_entry neni v .c souboru,
# ale v sys/spawn.h (resolvena pres -I$TREE/sys ze STROMU). Strom ma
# starou verzi (flat struct + #define FAE_OPEN 1 / FAE_DUP2 2 /
# FAE_CLOSE 3, bez chdir). netbsd-11 sys/sys/spawn.h v1.7 (2021):
#   enum fae_action { FAE_OPEN, FAE_DUP2, FAE_CLOSE, FAE_CHDIR,
#     FAE_FCHDIR };
#   + union fae_data, fae_chdir_path je MAKRO
#     (#define fae_chdir_path fae_data.chdir.path), clen fae_fildes.
# proto fix = sync sys/sys/spawn.h z wt nbsd-11 (ne append — struct
# se lisi celkove). include/spawn.h v1.5 ma navic prototypy
# addchdir/addfchdir (jinak jen -Wmissing-prototypes varovani) —
# sync take. netbsd-11 spawn.h includuje <sys/sigtypes.h> — kdyz
# ho strom nema, cp z wt (zavislosti jen featuretest + machine).
# Destdir build-artifact: nainstalovane kopie u destdir/usr/include
# (vitez <spawn.h> pro libc je destdir; <sys/spawn.h> strom pres
# -I$TREE/sys). Po AR: build (dalsi compile chyby libc nebo link).
# Idempotentni. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
WT=/usr/home/cerluk/Projekty/nbsd-11
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FAILED=""

[ -x "$CC" ] || { echo "CHYBA: neni $CC"; echo "VYSLEDEK: FAIL"; exit 1; }
for f in "$TREE/sys/sys/spawn.h" "$WT/sys/sys/spawn.h" "$TREE/include/spawn.h" "$WT/include/spawn.h"; do
  [ -f "$f" ] || { echo "CHYBA: neni $f"; echo "VYSLEDEK: FAIL"; exit 1; }
done

echo "=== 0. info: verze + __minix guarty ==="
for f in "$TREE/sys/sys/spawn.h" "$WT/sys/sys/spawn.h" "$TREE/include/spawn.h" "$WT/include/spawn.h"; do
  printf '    %s\n      %s\n' "$f" "$(head -1 "$f")"
  echo "      __minix vyskyty: $(grep -c '__minix' "$f")"
done
if [ -f "$TREE/sys/sys/sigtypes.h" ]; then
  echo "  strom sys/sys/sigtypes.h: $(head -1 "$TREE/sys/sys/sigtypes.h")"
else
  echo "  strom sys/sys/sigtypes.h: CHYBI (doplni se z wt v sekci 3)"
fi

sync_file() {
  src="$1"
  dst="$2"
  if cmp -s "$src" "$dst"; then
    echo "  $dst: identicke s wt — nic se nemeni"
    return 0
  fi
  if grep -q '__minix' "$dst" 2>/dev/null; then
    echo "  $dst: POZOR __minix guardy — NECP; diff (dst vs src):"
    diff "$dst" "$src" 2>/dev/null | head -30 | sed 's/^/    /'
    return 1
  fi
  cp "$dst" "$dst.pre-ar" || { echo "  $dst: zaloha selhala"; return 1; }
  cp "$src" "$dst" || { echo "  $dst: cp selhal"; return 1; }
  echo "  $dst: sync z wt (zaloha .pre-ar)"
  return 0
}

echo ""
echo "=== 1. sync sys/sys/spawn.h (struct/enum fix) ==="
diff "$TREE/sys/sys/spawn.h" "$WT/sys/sys/spawn.h" | head -20 | sed 's/^/    [diff] /'
sync_file "$WT/sys/sys/spawn.h" "$TREE/sys/sys/spawn.h" || FAILED="$FAILED sync:sys-spawn"

echo ""
echo "=== 2. sync include/spawn.h (prototypy addchdir/addfchdir) ==="
diff "$TREE/include/spawn.h" "$WT/include/spawn.h" | head -20 | sed 's/^/    [diff] /'
sync_file "$WT/include/spawn.h" "$TREE/include/spawn.h" || FAILED="$FAILED sync:inc-spawn"

echo ""
echo "=== 3. sigtypes.h (include netbsd-11 spawn.h) ==="
if [ -f "$TREE/sys/sys/sigtypes.h" ]; then
  echo "  strom ma sigtypes.h — nic"
else
  if [ -f "$WT/sys/sys/sigtypes.h" ]; then
    cp "$WT/sys/sys/sigtypes.h" "$TREE/sys/sys/sigtypes.h" || { echo "  CHYBA: cp sigtypes.h"; FAILED="$FAILED cp:sigtypes"; }
    echo "  + strom sys/sys/sigtypes.h doplnen z wt"
  else
    echo "  POZOR: neni ani ve wt — syntax test ukaze chybejici include"
  fi
fi

echo ""
echo "=== 4. destdir build-artifact (nainstalovane kopie) ==="
if [ -f "$DEST/usr/include/sys/spawn.h" ]; then
  sync_file "$TREE/sys/sys/spawn.h" "$DEST/usr/include/sys/spawn.h" || FAILED="$FAILED sync:destdir-sys"
else
  echo "  $DEST/usr/include/sys/spawn.h: neexistuje — preskakuji"
fi
if [ -f "$DEST/usr/include/spawn.h" ]; then
  sync_file "$TREE/include/spawn.h" "$DEST/usr/include/spawn.h" || FAILED="$FAILED sync:destdir-inc"
else
  echo "  $DEST/usr/include/spawn.h: neexistuje — preskakuji"
fi
if [ ! -f "$DEST/usr/include/sys/sigtypes.h" ] && [ -f "$TREE/sys/sys/sigtypes.h" ] && [ -d "$DEST/usr/include/sys" ]; then
  cp "$TREE/sys/sys/sigtypes.h" "$DEST/usr/include/sys/sigtypes.h"
  echo "  + destdir/usr/include/sys/sigtypes.h doplnen"
fi

echo ""
echo "=== 5. syntax testy ==="
cd "$TREE/lib/libc" || { echo "CHYBA: cd lib/libc"; echo "VYSLEDEK: FAIL"; exit 1; }
FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"
t() {
  out=$("$CC" -fsyntax-only $FLAGS "$1" 2>&1)
  rc=$?
  if [ "$rc" -eq 0 ]; then
    w=$(printf '%s\n' "$out" | grep -c 'warning:')
    if [ "$w" -eq 0 ]; then
      echo "  $1: syntax OK (bez varovani)"
    else
      echo "  $1: syntax OK, ale $w varovani:"
      printf '%s\n' "$out" | grep 'warning:' | head -5 | sed 's/^/    /'
      FAILED="$FAILED $1-warn"
    fi
  else
    echo "  $1 rc=$rc — chyby:"
    printf '%s\n' "$out" | grep -E 'error:|warning:' | head -10 | sed 's/^/    /'
    FAILED="$FAILED $1"
  fi
}
t gen/posix_spawn_fileactions.c
if [ -f gen/posix_spawn.c ]; then
  t gen/posix_spawn.c
else
  echo "  gen/posix_spawn.c: neexistuje (netbsd-11: posix_spawn() je kernel syscall, v gen/ nejsou) — preskakuji"
fi
if [ -f gen/posix_spawnattr.c ]; then
  t gen/posix_spawnattr.c
else
  echo "  gen/posix_spawnattr.c: neexistuje — preskakuji"
fi

echo ""
echo "=== sanity ==="
ok=1
grep -q 'FAE_CHDIR' "$TREE/sys/sys/spawn.h" || { echo "  CHYBI FAE_CHDIR ve strom sys/sys/spawn.h"; ok=0; }
grep -q 'fae_chdir_path' "$TREE/sys/sys/spawn.h" || { echo "  CHYBI fae_chdir_path ve strom sys/sys/spawn.h"; ok=0; }
grep -q 'posix_spawn_file_actions_addchdir' "$TREE/include/spawn.h" || { echo "  CHYBI prototyp addchdir ve strom include/spawn.h"; ok=0; }
if [ -n "$FAILED" ]; then
  echo "  neprojdene polozky:$FAILED"
  ok=0
fi
if [ "$ok" -eq 0 ]; then
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi
echo "VYSLEDEK: OK — dalsi build (compile libc pokracuje; pripadne dalsi chyby iterovat)"
