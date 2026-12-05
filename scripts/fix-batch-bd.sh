#!/bin/sh
# davka BD: DIAGNOSTICKA, read-only — zadne zmeny souboru.
# Kontext: _env.c:76 init rb_tree_t z vyrazu typu int. BC ukazal:
# host rbtree.h = v1.2 (2012 yamt) strom + destdir IDENTICKE a
# RB_TREE_INITIALIZER / RB_TREE_INIT_TYPECHECK /
# RBDEBUG_TREE_INITIALIZER v nem NENI. Presto kompilator nehlasi
# undeclared identifier → definice RB_TREE_INITIALIZER existuje
# JINDE v include grafu _env.c (expanduje na int).
# netbsd-11 rbtree.h v1.12 (fetch overen):
#   #define RB_TREE_INIT_TYPECHECK(t)
#     0*sizeof(&(t) - (struct rb_tree *)0)
#   #define RB_TREE_INITIALIZER(t, ops)
#     { .rbt_ops = (ops) + RB_TREE_INIT_TYPECHECK(t),
#     RBDEBUG_TREE_INITIALIZER(t) }
#   RBDEBUG_TREE_INITIALIZER je soucast RB_TAILQ_* bloku:
#     #ifdef RBDEBUG → .rbt_nodes = TAILQ_HEAD_INITIALIZER((t).rbt_nodes),
#     #else → prazdne makro
# Cil davky: NAJT presnou definici RB_TREE_INITIALIZER v hostu:
#   1. includes _env.c (r.1-60)
#   2. komplet -M vitezne hlavicky _env.c
#   3. grep RB_TREE_INITIALIZER ve viteznych hlavickach (definice!)
#   4. grep -rn v kandidatnich adresarich (strom + destdir + libc)
#   5. RB_TAILQ_/RBDEBUG infrastruktura host rbtree.h v1.2
# Vystup poslat cely. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

T=stdlib/_env.c

echo "=== 1. includes _env.c (r.1-60) ==="
sed -n '1,60p' "$T" | sed 's/^/    /'

echo ""
echo "=== 2. komplet -M vitezne hlavicky _env.c ==="
MH=$("$CC" -M $FLAGS "$T" 2>/dev/null | tr ' ' '\n' | grep '[.]h$' | sort -u)
printf '%s\n' "$MH" | sed 's/^/    /'

echo ""
echo "=== 3. grep RB_TREE_INITIALIZER ve viteznych hlavickach ==="
for h in $MH; do
  grep -n 'RB_TREE_INITIALIZER' "$h" 2>/dev/null | sed "s|^|  $h: |"
done

echo ""
echo "=== 4. grep -rn RB_TREE_INITIALIZER v adresarich ==="
grep -rn 'RB_TREE_INITIALIZER' "$TREE/sys/sys" "$TREE/include" "$TREE/lib/libc/include" "$TREE/lib/libc/stdlib" "$DEST/usr/include" 2>/dev/null | head -25 | sed 's/^/    /'

echo ""
echo "=== 5. RB_TAILQ_/RBDEBUG infrastruktura host rbtree.h ==="
for f in "$TREE/sys/sys/rbtree.h" "$DEST/usr/include/sys/rbtree.h"; do
  echo "--- $f ---"
  grep -n 'RB_TAILQ\|TAILQ_HEAD' "$f" | head -12 | sed 's/^/    /'
done

echo ""
echo "VYSLEDEK: OK — poslat cely vystup (diagnostika, zadne zmeny)"
exit 0
