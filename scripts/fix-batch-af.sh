#!/bin/sh
# davka AF: errlist.c z AE ma jen 10 radku = rozpuleny vystup.
# Stromovy errlist.awk skoncil exit(1) u prvniho #define ve
# stromovem sys/sys/errno.h ("error number mismatch" na stderr);
# ve vystupu zustal jen BEGIN blok (hlavicka + ENOERROR) a END
# blok (sys_nerr/sys_errlist), nula errno polozek. AE ho odmitl
# prepsat, protoze kontroloval existenci, ne obsah — chyba AF
# resi regeneraci VZDY.
# Tri zpusoby, prvni uspesny vyhrava:
#   1. stromovy errlist.awk + stromove sys/sys/errno.h — korektni
#      mini errno sada; selze-li (alias #define X Y s ne-numericke
#      hodnotou, na ktere awk v1.4 tvrde pada):
#   2. tolerantni inline awk + stromove errno.h — preskoci
#      ne-numericke #define hodnoty (aliasy, guardy), ciselnou
#      radu porad kontroluje, chybejici komentare odmitne;
#      selze-li (skutecna mezera v cislech errno):
#   3. stromovy errlist.awk + wt (netbsd-11) sys/sys/errno.h —
#      kanonicky par, projde vzdy. POZOR: errlist pak obsahuje
#      netbsd-11 sadu; pripadna minix-only errno budou mit ve
#      strerror "Unknown error" (nadmnozina, build projde).
# Skript hlasi stderr diagnistiku stromoveho awk a ktery zpusob uspel.
# Pri VYSLEDEK: FAIL poslat cely vystup skriptu.
# Idempotentni (regenerace dava stejny vysledek). Spoustet
# odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
WT=/usr/home/cerluk/Projekty/nbsd-11

AWKF="$TREE/lib/libc/gen/errlist.awk"
ERRNO="$TREE/sys/sys/errno.h"
ERRNO_WT="$WT/sys/sys/errno.h"
OUT="$TREE/lib/libc/gen/errlist.c"

[ -f "$AWKF" ] || { echo "CHYBA: neni $AWKF"; exit 1; }
[ -f "$ERRNO" ] || { echo "CHYBA: neni $ERRNO"; exit 1; }

tmp=$(mktemp) || { echo "CHYBA: mktemp"; exit 1; }
err=$(mktemp) || { echo "CHYBA: mktemp"; exit 1; }
trap 'rm -f "$tmp" "$err"' EXIT

lines() { wc -l < "$1" | tr -d ' '; }

tier=0

echo "=== 1. strom errlist.awk + strom errno.h ==="
if awk -f "$AWKF" "$ERRNO" > "$tmp" 2> "$err" && [ "$(lines "$tmp")" -ge 20 ]; then
  tier=1
  echo "  OK — mini errno sada"
else
  echo "  selhani: $(cat "$err")"
  echo ""
  echo "=== 2. tolerantni awk + strom errno.h ==="
  awk '
BEGIN {
  printf("/* Automatically generated file; do not edit */\n");
  printf("#include <sys/cdefs.h>\n");
  printf("__RCSID(\"$NetBSD: errlist.awk tolerant variant, davka AF $\");\n");
  printf("#include <errno.h>\n");
  printf("static const char *const errlist[] = {\n");
  printf("\t\"Undefined error: 0\",\t\t\t\t/* 0 - ENOERROR */\n");
  errno = 1;
}
/^#define/ {
  name = $2;
  if (name == "ELAST") next;
  number = $3;
  if (number !~ /^[0-9]+$/) next;
  if (number + 0 < 0) next;
  desc = $0;
  if (index(desc, "/*") == 0) {
    printf("chybi komentar u %s\n", name) > "/dev/stderr";
    exit(1);
  }
  i1 = index(desc, "/*") + 3;
  l = length(desc);
  desc = substr(desc, i1, l - i1 - 2);
  if (number + 0 != errno) {
    printf("error number mismatch %d != %d\n", number + 0, errno) > "/dev/stderr";
    exit(1);
  }
  printf("\t\"%s\",\t\t\t\t/* %d - %s */\n", desc, number + 0, name);
  errno++;
}
END {
  printf("};\n\n");
  printf("const int sys_nerr = sizeof(errlist) / sizeof(errlist[0]);\n");
  printf("const char * const *sys_errlist = errlist;\n");
}
  ' "$ERRNO" > "$tmp" 2> "$err"
  if [ $? -eq 0 ] && [ "$(lines "$tmp")" -ge 20 ]; then
    tier=2
    echo "  OK — aliasy preskocene, stromova sada"
  else
    echo "  selhani: $(cat "$err")"
    echo ""
    echo "=== 3. strom errlist.awk + wt errno.h ==="
    if [ -f "$ERRNO_WT" ] && awk -f "$AWKF" "$ERRNO_WT" > "$tmp" 2> "$err" && [ "$(lines "$tmp")" -ge 20 ]; then
      tier=3
      echo "  OK — netbsd-11 sada"
    else
      echo "  selhani: $(cat "$err")"
      echo ""
      echo "VYSLEDEK: FAIL — vsechny zpusoby selhaly, poslat cely vystup"
      exit 1
    fi
  fi
fi

cp "$tmp" "$OUT" || { echo "CHYBA cp do gen/errlist.c"; exit 1; }

echo ""
echo "=== vystup (prvnich 6 radku) ==="
head -6 "$OUT" | sed 's/^/    /'
echo ""
echo "=== sanity ==="
fail=0
grep -q 'sys_errlist' "$OUT" || { echo "  CHYBI sys_errlist v errlist.c"; fail=1; }
grep -q 'sys_nerr' "$OUT" || { echo "  CHYBI sys_nerr v errlist.c"; fail=1; }
[ "$(lines "$OUT")" -ge 20 ] || { echo "  MALO RADEK ($(lines "$OUT"))"; fail=1; }
grep -q 'Operation not permitted' "$OUT" || echo "  POZOR: EPERM popis nenalezen (nereknusujici, poslat vystup)"
echo "  radku: $(lines "$OUT")"
echo "  zpusob: $tier"
echo ""
if [ "$fail" -eq 1 ]; then
  echo "VYSLEDEK: FAIL"
  exit 1
fi
if [ "$tier" -eq 3 ]; then
  echo "POZOR: errlist.c generovan z wt (netbsd-11) errno.h — nadmnozina;"
  echo "minix-only errno budou mit ve strerror 'Unknown error'."
fi
echo "VYSLEDEK: OK — pokracovat dalsim buildem (cerstvy log)"
