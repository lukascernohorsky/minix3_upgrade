#!/bin/sh
# nbsd-fix-batch-cw: map_object.c — guard deklarace clear_page pod !__minix
# Kontext: hybridni strom (deklarace z netbsd-11, MINIX pouziti bez mprotect tance)
# zpusobil -Werror,-Wunused-variable na clear_page (map_object.c r. 102).
set -u
FAIL=0
TREE=/usr/home/cerluk/Projekty/minix3
LOG=$TREE/nbsd-upgrade.log.build
MO=$TREE/libexec/ld.elf_so/map_object.c
OBJDIR=$TREE/../obj/libexec/ld.elf_so
TOOLDIR=$TREE/../obj/tooldir.FreeBSD-15.2-STABLE-amd64/bin
CLANG=$TOOLDIR/i586-elf32-minix-clang
NBMKDEP=$TOOLDIR/nbmkdep
TMPALL=/tmp/cw-batch.$$
mkdir -p "$TMPALL"
cleanup() { rm -rf "$TMPALL"; }

echo "=== 0. overeni __minix v toolchainu ==="
if printf '#ifndef __minix\n#error __minix undefined\n#endif\nint x;\n' | "$CLANG" --sysroot=nonexistent -fsyntax-only -x c - 2>/dev/null; then
  echo "__minix definovan OK (syntax-only)"
else
  echo "FAIL: __minix NENI definovan v $CLANG"
  FAIL=$((FAIL+1))
fi

echo "=== 1. stav + diag ==="
if [ ! -f "$MO" ]; then
  echo "FAIL: nenalezen $MO"
  FAIL=$((FAIL+1))
  echo "VYSLEDEK: FAIL ($FAIL) — poslat cely vystup"
  cleanup
  exit $FAIL
fi
echo "--- vyskyty clear_page v map_object.c ---"
grep -n 'clear_page' "$MO" || echo "(zadny vyskyt — FAIL)"
echo "--- vyskyty __minix v map_object.c (head 20) ---"
grep -n '__minix' "$MO" | head -20 || echo "(zadne __minix guardy)"
echo "--- map_object.c r. 95-115 (deklarace) ---"
sed -n '95,115p' "$MO"
echo "--- map_object.c r. 355-435 (BSS setup) ---"
sed -n '355,435p' "$MO"

echo "=== 2. fix: guard deklarace clear_page ==="
if grep -q 'MINIX: clear_page' "$MO"; then
  echo "(idempotence: guard jiz pritomen)"
else
  # Bezpecnostni podminka v2: vsechna pouziti clear_page (radek s '=' nebo '(')
  # musi byt uvnitri #if !defined(__minix) bloku (hlidani zasobnik direktiv, lekce 23/26).
  GUARDSTAT=$(awk '
  {
    line = $0
    if (substr(line, 1, 1) == "#") {
      if (index(line, "#if") == 1) {
        sp++
        if (index(line, "!defined(__minix)") > 0) type[sp] = "M"; else type[sp] = "N"
      } else if (index(line, "#endif") == 1) {
        if (sp > 0) { delete type[sp]; sp-- }
      }
      next
    }
    if (index(line, "clear_page") > 0 && (index(line, "(") > 0 || index(line, "=") > 0)) {
      enc = 0
      for (j = 1; j <= sp; j++) if (type[j] == "M") enc = 1
      if (enc) g++; else b++
    }
  }
  END { printf "GUARDED=%d UNGUARDED=%d\n", g + 0, b + 0 }
  ' "$MO")
  echo "analyza pouziti: $GUARDSTAT"
  USES_UNGUARDED=$(printf '%s' "$GUARDSTAT" | sed 's/.*UNGUARDED=//')
  DECLS=$(awk 'index($0,"caddr_t")>0 && index($0,"clear_page;")>0 {n++} END{print n+0}' "$MO")
  if [ "$USES_UNGUARDED" -ne 0 ]; then
    echo "FAIL: clear_page ma nechrana pouziti ($USES_UNGUARDED mimo !__minix) — neopravuji naslepo"
    FAIL=$((FAIL+1))
  elif [ "$DECLS" -ne 1 ]; then
    echo "FAIL: ocekavana 1 deklarace 'caddr_t ... clear_page;', nalezeno $DECLS"
    FAIL=$((FAIL+1))
  else
    cp "$MO" "$MO.pre-cw"
    awk '
BEGIN { done = 0 }
{
  if (!done && index($0, "caddr_t") > 0 && index($0, "clear_page;") > 0) {
    print "#if !defined(__minix)	/* MINIX: clear_page unused (bss zeroing via clear_addr; MINIX maps writable, no mprotect) */"
    print $0
    print "#endif /* !defined(__minix) */"
    done = 1
  } else {
    print $0
  }
}' "$MO" > "$TMPALL/mo.new" && mv "$TMPALL/mo.new" "$MO"
    echo "guard vlozen (zaloha: map_object.c.pre-cw)"
  fi
fi

echo "=== 3. aserce ==="
if grep -q 'MINIX: clear_page' "$MO"; then
  echo "aserce 1: marker pritomen OK"
else
  echo "aserce 1 FAIL: marker MINIX: clear_page chybi"
  FAIL=$((FAIL+1))
fi
# deklarace musi byt uvnitr #if !defined(__minix) ... #endif (awk stavovy automat)
awk '
index($0, "MINIX: clear_page") > 0 { guard = 1; next }
guard == 1 && index($0, "caddr_t") > 0 && index($0, "clear_page;") > 0 { decl_in = 1 }
guard == 1 && substr($0, 1, 6) == "#endif" { guard = 0; closed = 1 }
END { exit !(guard == 0 && decl_in == 1 && closed == 1) }
' "$MO" && echo "aserce 2: deklarace uvnitř guardu OK" || { echo "aserce 2 FAIL: struktura guardu"; FAIL=$((FAIL+1)); }
# bilance: oproti zaloze +1 x "#if ..." a +1 x "#endif"
if [ -f "$MO.pre-cw" ]; then
  IFB=$(awk 'substr($0,1,3)=="#if" {n++} END{print n+0}' "$MO.pre-cw")
  IFA=$(awk 'substr($0,1,3)=="#if" {n++} END{print n+0}' "$MO")
  EDB=$(awk 'substr($0,1,6)=="#endif" {n++} END{print n+0}' "$MO.pre-cw")
  EDA=$(awk 'substr($0,1,6)=="#endif" {n++} END{print n+0}' "$MO")
  echo "aserce 3: #if $IFB->$IFA, #endif $EDB->$EDA"
  if [ "$((IFA-IFB))" -eq 1 ] && [ "$((EDA-EDB))" -eq 1 ]; then
    echo "aserce 3 OK (balancovane +1/+1)"
  else
    echo "aserce 3 FAIL: nesouhlasny prirustek direktiv"
    FAIL=$((FAIL+1))
  fi
fi

echo "=== 4. final: replay compile map_object.o z logu ==="
# Retez zdroju prikazu (lekce 23/25/42/43): 1) ^CC= s map_object.c, 2) CC= s map_object.c,
# 3) primy compile radek (zacina cestou clang binarky, bez CC= prefixu — hosti log r. 16346),
# 4) primy compile radek jineho souboru ld.elf_so (prevzata sada prepinacu, vymena zdrojaku),
# 5) mkdep replay, 6) diag dump logu.
CLANGBIN=$TOOLDIR/i586-elf32-minix-clang
CMDLINE=$(awk '/^CC=/ && /map_object\.c/ && $0 !~ /nbmkdep/ { last=$0 } END { if (last != "") print last }' "$LOG")
SRCMODE="cmd-from-log"
if [ -z "$CMDLINE" ]; then
  CMDLINE=$(awk '/CC=/ && /map_object\.c/ && $0 !~ /nbmkdep/ { last=$0 } END { if (last != "") print last }' "$LOG")
  SRCMODE="cmd-loose"
fi
if [ -z "$CMDLINE" ]; then
  CMDLINE=$(awk -v cb="$CLANGBIN" 'index($0, cb) > 0 && index($0, "map_object.c") > 0 && index($0, "nbmkdep") == 0 && index($0, " -c ") > 0 { last=$0 } END { if (last != "") print last }' "$LOG")
  SRCMODE="cmd-direct"
fi
if [ -z "$CMDLINE" ]; then
  REF=$(awk -v cb="$CLANGBIN" 'index($0, cb) > 0 && index($0, "ld.elf_so") > 0 && index($0, "nbmkdep") == 0 && index($0, " -c ") > 0 { last=$0 } END { if (last != "") print last }' "$LOG")
  if [ -n "$REF" ]; then
    CMDLINE=$(printf '%s' "$REF" | awk -v new="$MO" '{ if ($NF ~ /\.c$/) $(NF) = new; print }')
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
  # replay pres docasny skript (ekvivalentni eval; robustni i pro dlouhe radky)
  {
    printf 'cd "%s"\n' "$CW"
    printf '%s -o "%s"\n' "$BASE" "$TMPD/map_object.o"
  } > "$TMPD/cmd.sh"
  sh "$TMPD/cmd.sh" > "$TMPD/out.log" 2>&1
  rc=$?
  if [ -s "$TMPD/out.log" ]; then
    echo "--- compile vystup ---"
    cat "$TMPD/out.log"
  fi
  if [ "$rc" -eq 0 ] && [ -s "$TMPD/map_object.o" ]; then
    echo "final OK: map_object.o zkompilovano (rc=0), clear_page se resi bez warningu"
  else
    echo "final FAIL: compile rc=$rc"
    FAIL=$((FAIL+1))
  fi
else
  MKDEPLINE=$(awk '/^CC=/ && /nbmkdep/ && /map_object\.c/ { last=$0 } END { if (last != "") print last }' "$LOG")
  if [ -n "$MKDEPLINE" ]; then
    echo "--- fallback: mkdep replay ---"
    mkdir -p "$TMPALL/replay"
    {
      printf 'cd "%s"\n' "$OBJDIR"
      printf '%s\n' "$MKDEPLINE"
    } > "$TMPALL/replay/cmd.sh"
    sh "$TMPALL/replay/cmd.sh" > "$TMPALL/replay/out.log" 2>&1
    rc=$?
    if [ -s "$TMPALL/replay/out.log" ]; then
      echo "--- mkdep vystup ---"
      cat "$TMPALL/replay/out.log"
    fi
    if [ "$rc" -eq 0 ] && [ -s "$OBJDIR/map_object.d.tmp" ]; then
      echo "final OK (fallback): mkdep rc=0, map_object.d.tmp vzniklo"
    else
      echo "final FAIL (fallback): mkdep rc=$rc"
      FAIL=$((FAIL+1))
    fi
  else
    echo "final FAIL: v logu neni zadny pouzitelny cmd pro map_object.c"
    FAIL=$((FAIL+1))
    echo "--- diag logu: vyskyty map_object (pro dalsi iteraci) ---"
    if grep -q 'map_object' "$LOG"; then
      grep -n 'map_object' "$LOG" | head -30
    else
      echo "(log neobsahuje map_object vubec)"
    fi
    echo "--- diag logu: posledni 3 radky zacinajici CC= ---"
    grep -n '^CC=' "$LOG" | tail -3 || echo "(zadne radky ^CC=)"
  fi
fi

if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK — spustit build pres GUI; pak diag"
  cleanup
else
  echo "VYSLEDEK: FAIL ($FAIL) — poslat cely vystup"
fi
exit $FAIL
