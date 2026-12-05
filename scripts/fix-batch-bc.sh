#!/bin/sh
# davka BC: DIAGNOSTICKA, read-only — zadne zmeny souboru.
# Cil: stdlib/_env.c:76:18 error: initializing 'rb_tree_t' (aka
# 'struct rb_tree') with an expression of incompatible type 'int'.
# netbsd-11 data (fetch overen):
#   _env.c v1.15 (2024 christos): static rb_tree_t env_tree =
#     RB_TREE_INITIALIZER(env_tree, &env_tree_ops);
#   rbtree.h v1.12 (2024 rillig):
#     #define RB_TREE_INIT_TYPECHECK(t)
#       0*sizeof(&(t) - (struct rb_tree *)0)
#     #define RB_TREE_INITIALIZER(t, ops)
#       { .rbt_ops = (ops) + RB_TREE_INIT_TYPECHECK(t),
#       RBDEBUG_TREE_INITIALIZER(t) }
#   rb_tree_ops_t: rbto_compare_nodes, rbto_compare_key,
#     rbto_node_offset, rbto_context
#   rb_tree_t: rbt_root, rbt_ops, rbt_minmax[2], RBDEBUG rbt_nodes,
#     RBSTATS rbt_count/...
# Host ma starsi rbtree.h s JINOU RB_TREE_INITIALIZER (expanduje
# na typ int). Data k fixu:
#   1. chyba + verze _env.c
#   2. cat -A region _env.c r.70-80 + uziti RB_TREE_INITIALIZER
#   3. vitezny rbtree.h (-M)
#   4. kandidati strom + destdir: verze, presne definice
#      RB_TREE_INITIALIZER + RB_TREE_INIT_TYPECHECK +
#      RBDEBUG_TREE_INITIALIZER (cat -A), rb_tree_t +
#      rb_tree_ops_t struktury (cat -A), RBDEBUG vyskyty
# Vystup poslat cely. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

T=stdlib/_env.c

echo "=== 1. chyba ==="
head -1 "$T" | sed 's/^/  ver: /'
out=$("$CC" -fsyntax-only -ferror-limit=500 $FLAGS "$T" 2>&1)
printf '%s\n' "$out" | grep -o "use of undeclared identifier '[^']*'" | sed -e "s/use of undeclared identifier '//" -e "s/'\$//" | sort -u | sed 's/^/    chybi: /'
printf '%s\n' "$out" | grep 'error:' | head -6 | sed 's/^/    /'

echo ""
echo "=== 2. cat -A region _env.c r.70-80 + uziti makra ==="
sed -n '70,80p' "$T" | cat -A | sed 's/^/    /'
grep -n 'RB_TREE_INITIALIZER' "$T" | head -5 | sed 's/^/    /'

echo ""
echo "=== 3. vitezny rbtree.h (-M) ==="
"$CC" -M $FLAGS "$T" 2>/dev/null | tr ' ' '\n' | grep '/rbtree[.]h$' | sort -u | sed 's/^/    /'

echo ""
echo "=== 4. kandidati strom + destdir ==="
for f in "$TREE/sys/sys/rbtree.h" "$DEST/usr/include/sys/rbtree.h"; do
  echo "--- $f ---"
  if [ ! -f "$f" ]; then
    echo "    neexistuje"
    continue
  fi
  echo "    ver: $(head -1 "$f" | tr -d '\t')"
  ln=$(grep -nE '^#define[[:space:]]+RB_TREE_INITIALIZER' "$f" | head -1 | cut -d: -f1)
  if [ -n "$ln" ]; then
    echo "    RB_TREE_INITIALIZER (r.$ln):"
    sed -n "${ln},$((ln + 7))p" "$f" | cat -A | sed 's/^/      /'
  else
    echo "    RB_TREE_INITIALIZER: NENALEZENO"
  fi
  ln=$(grep -nE '^#define[[:space:]]+RB_TREE_INIT_TYPECHECK' "$f" | head -1 | cut -d: -f1)
  if [ -n "$ln" ]; then
    echo "    RB_TREE_INIT_TYPECHECK (r.$ln):"
    sed -n "${ln},$((ln + 3))p" "$f" | cat -A | sed 's/^/      /'
  else
    echo "    RB_TREE_INIT_TYPECHECK: NENALEZENO"
  fi
  ln=$(grep -n 'RBDEBUG_TREE_INITIALIZER' "$f" | head -1 | cut -d: -f1)
  if [ -n "$ln" ]; then
    echo "    RBDEBUG_TREE_INITIALIZER (r.$ln):"
    sed -n "${ln},$((ln + 5))p" "$f" | cat -A | sed 's/^/      /'
  else
    echo "    RBDEBUG_TREE_INITIALIZER: NENALEZENO"
  fi
  echo "    rb_tree_ops_t:"
  sed -n '/rbto_compare_nodes_fn rbto_compare_nodes/,/} rb_tree_ops_t;/p' "$f" | cat -A | sed 's/^/      /'
  echo "    rb_tree_t:"
  sed -n '/typedef struct rb_tree {/,/} rb_tree_t;/p' "$f" | cat -A | sed 's/^/      /'
  echo "    RBDEBUG vyskyty:"
  grep -n 'RBDEBUG' "$f" | head -6 | sed 's/^/      /'
done

echo ""
echo "VYSLEDEK: OK — poslat cely vystup (diagnostika, zadne zmeny)"
exit 0
