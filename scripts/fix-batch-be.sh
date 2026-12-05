#!/bin/sh
# davka BE: fix stdlib/_env.c:76 — RB_TREE_INITIALIZER neni nikde
# definovano (BD overil: grep -rn pres include graf i adresare
# = jen usage v _env.c:77). Kompilator bere RB_TREE_INITIALIZER
# jako implicitni deklaraci funkce → typ int → error inicializace
# rb_tree_t. Host rbtree.h v1.2 (strom + destdir identicke) ma
# strukturu netbsd vc. RB_TAILQ_* bloku #ifdef RBDEBUG (r.113-119)
# / #else (r.121-125) — chybi jen makra, ktera netbsd-11 (rbtree.h
# v1.12) pridala:
#   #ifdef RBDEBUG vetev za RB_TAILQ_INSERT_AFTER (1. vyskyt):
#     #define RBDEBUG_TREE_INITIALIZER(t) [backslash pokracovani]
#     .rbt_nodes = TAILQ_HEAD_INITIALIZER((t).rbt_nodes),
#   #else vetev za RB_TAILQ_INSERT_AFTER (2. vyskyt):
#     #define RBDEBUG_TREE_INITIALIZER(t)   (prazdne makro)
#   za '} rb_tree_t;':
#     #define RB_TREE_INIT_TYPECHECK(t) [backslash pokracovani]
#     0*sizeof(&(t) - (struct rb_tree *)0)
#     #define RB_TREE_INITIALIZER(t, ops) [backslash pokracovani]
#     { [.rbt_ops = (ops) + RB_TREE_INIT_TYPECHECK(t),
#     RBDEBUG_TREE_INITIALIZER(t)] }
# Zalohy .pre-be, idempotence pres RB_TREE_INIT_TYPECHECK, final
# test _env.c rc=0 bez chyb i VAROVENI (implicit declaration by
# odhalil). Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

T=stdlib/_env.c
SUF=.pre-be
FAIL=0

echo "=== 1. pre-test ==="
out=$("$CC" -fsyntax-only -ferror-limit=500 $FLAGS "$T" 2>&1)
printf '%s\n' "$out" | grep 'error:' | head -4 | sed 's/^/    /'
printf '%s\n' "$out" | grep 'warning:' | head -4 | sed 's/^/    var: /'

echo ""
echo "=== 2. rbtree.h: RB_TREE_INITIALIZER makra ==="
for f in "$TREE/sys/sys/rbtree.h" "$DEST/usr/include/sys/rbtree.h"; do
  echo "--- $f ---"
  if [ ! -f "$f" ]; then
    echo "    neexistuje, preskakuji"
    continue
  fi
  echo "    ver: $(head -1 "$f" | tr -d '\t')"
  if grep -q 'RB_TREE_INIT_TYPECHECK' "$f"; then
    echo "    makra uz existuji, skip"
    continue
  fi
  cp -p "$f" "$f$SUF"
  # a) #else vetev — prazdne makro za 2. RB_TAILQ_INSERT_AFTER
  ln=$(grep -n 'RB_TAILQ_INSERT_AFTER' "$f" | sed -n '2p' | cut -d: -f1)
  if [ -n "$ln" ]; then
    { head -n "$ln" "$f"
      printf '#define\tRBDEBUG_TREE_INITIALIZER(t)\n'
      tail -n "+$((ln + 1))" "$f"; } > "$f.tmp" && mv "$f.tmp" "$f"
    echo "    prazdne RBDEBUG_TREE_INITIALIZER za 2. RB_TAILQ_INSERT_AFTER (r.$ln)"
  else
    echo "    CHYBA: 2. RB_TAILQ_INSERT_AFTER nenalezen"
    FAIL=1
    continue
  fi
  # b) #ifdef RBDEBUG vetev — plne makro za 1. RB_TAILQ_INSERT_AFTER
  ln=$(grep -n 'RB_TAILQ_INSERT_AFTER' "$f" | sed -n '1p' | cut -d: -f1)
  if [ -n "$ln" ]; then
    { head -n "$ln" "$f"
      printf '#define\tRBDEBUG_TREE_INITIALIZER(t) \\\n\t.rbt_nodes = TAILQ_HEAD_INITIALIZER((t).rbt_nodes),\n'
      tail -n "+$((ln + 1))" "$f"; } > "$f.tmp" && mv "$f.tmp" "$f"
    echo "    plne RBDEBUG_TREE_INITIALIZER za 1. RB_TAILQ_INSERT_AFTER (r.$ln)"
  else
    echo "    CHYBA: 1. RB_TAILQ_INSERT_AFTER nenalezen"
    FAIL=1
    continue
  fi
  # c) TYPECHECK + RB_TREE_INITIALIZER za '} rb_tree_t;'
  ln=$(grep -n '^} rb_tree_t;' "$f" | head -1 | cut -d: -f1)
  if [ -n "$ln" ]; then
    { head -n "$ln" "$f"
      printf '#define\tRB_TREE_INIT_TYPECHECK(t) \\\n\t0*sizeof(\&(t) - (struct rb_tree *)0)\n\n#define\tRB_TREE_INITIALIZER(t, ops) \\\n{ \\\n\t.rbt_ops = (ops) + RB_TREE_INIT_TYPECHECK(t), \\\n\tRBDEBUG_TREE_INITIALIZER(t) \\\n}\n'
      tail -n "+$((ln + 1))" "$f"; } > "$f.tmp" && mv "$f.tmp" "$f"
    echo "    RB_TREE_INIT_TYPECHECK + RB_TREE_INITIALIZER za } rb_tree_t; (r.$ln)"
  else
    echo "    CHYBA: } rb_tree_t; nenalezen"
    FAIL=1
    continue
  fi
done

echo ""
echo "=== 3. finalni test _env.c ==="
out=$("$CC" -fsyntax-only $FLAGS "$T" 2>&1)
rc=$?
err=$(printf '%s\n' "$out" | grep -c 'error:')
war=$(printf '%s\n' "$out" | grep -c 'warning:')
if [ "$rc" -eq 0 ] && [ "$err" -eq 0 ] && [ "$war" -eq 0 ]; then
  echo "  $T: syntax OK (bez chyb i varoveni)"
else
  echo "  $T: FAIL rc=$rc chyby=$err varoveni=$war"
  printf '%s\n' "$out" | grep -E 'error:|warning:' | head -6 | sed 's/^/      /'
  FAIL=1
fi

echo ""
echo "=== 4. sanity ==="
for f in "$TREE/sys/sys/rbtree.h" "$DEST/usr/include/sys/rbtree.h"; do
  if [ -f "$f" ]; then
    echo "  --- $f — nova makra ---"
    ln=$(grep -n '^#define[[:space:]]*RB_TREE_INIT_TYPECHECK' "$f" | head -1 | cut -d: -f1)
    sed -n "${ln},$((ln + 7))p" "$f" | cat -A | sed 's/^/    /'
    echo "    RBDEBUG_TREE_INITIALIZER vyskyty:"
    grep -n 'RBDEBUG_TREE_INITIALIZER' "$f" | sed 's/^/      /'
  fi
done

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK — build pres GUI + diag"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit "$FAIL"
