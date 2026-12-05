#!/bin/sh
# davka AG: dist binutils 2.23.2 je rozpulkovany. O vere z buildu
# i rucniho testu:
#   - dist/bfd/configure chybi → tar extrakt neprobel cely
#   - dist/gold/yyscript.h a .c chybi → cp krok fetch.sh nikdy
#     nedobehl
#   - .orig soubory = normalni zalohy patche (NENI chyba), .rej by
#     byla chyba
# fetch.sh s dist pritomnym vraci exit 0 (telo preskoci) → .gitignore
# gate projde, ale pripadny rebuild binutils by narazil na chybejici
# soubory. Reseni: cisty re-extract + patch + cp od zacatku.
#   1. bzip2 -t — integrita tarballu; kdyz selze, tarball je
#      koruptni: stazet znovu z
#      http://ftp.gnu.org/gnu/binutils/binutils-2.23.2.tar.bz2
#      a ulozit jako external/gpl3/binutils/binutils-2.23.2.tar.bz2
#   2. rm -rf dist binutils-2.23.2; tar -oxjf; mv na dist;
#      kontrola bfd/configure hned po extraktu
#   3. cat patches/* aplikovane z dist (patch -p1); exit +
#      nulove .rej vyzadovano (vypis patche je videt)
#   4. cp files/yyscript.{h,c} do dist/gold/; rm ld/configdoc.texi
#   5. touch .gitignore → stamp novejsi nez fetch.sh, gate se
#      priste preskoci (resi opakovane spousteni receptu)
# Idempotentni: kdyz dist v poradku (bfd/configure + gold/yyscript
# + 0 .rej), nic neredela, jen dotkne stamp. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
B="$TREE/external/gpl3/binutils"

[ -d "$B" ] || { echo "CHYBA: neni $B"; exit 1; }
[ -f "$B/binutils-2.23.2.tar.bz2" ] || { echo "CHYBA: neni tarball $B/binutils-2.23.2.tar.bz2"; exit 1; }

cd "$B" || { echo "CHYBA: cd $B"; exit 1; }

echo "=== stav pred ==="
need=0
if [ ! -f dist/bfd/configure ]; then echo "  chybi dist/bfd/configure"; need=1; else echo "  ok dist/bfd/configure"; fi
if [ ! -f dist/gold/yyscript.h ] || [ ! -f dist/gold/yyscript.c ]; then echo "  chybi dist/gold/yyscript.{h,c}"; need=1; else echo "  ok dist/gold/yyscript.{h,c}"; fi
nrej=$(find dist -name '*.rej' 2>/dev/null | wc -l | tr -d ' ')
echo "  .rej: $nrej, .orig: $(find dist -name '*.orig' 2>/dev/null | wc -l | tr -d ' ')"
[ "$nrej" = "0" ] || { echo "  chybi: .rej soubory"; need=1; }
echo "  volne misto: $(df -h . | tail -1 | awk '{print $4}')"

if [ "$need" -eq 0 ]; then
  echo ""
  echo "dist v poradku — jen obnovuji stamp (.gitignore)"
  touch .gitignore
  echo "VYSLEDEK: OK — pokracovat dalsim buildem"
  exit 0
fi

echo ""
echo "=== 1. integrita tarballu ==="
bzip2 -t binutils-2.23.2.tar.bz2 || {
  echo "CHYBA: tarball koruptni. Stazet znovu:"
  echo "  ftp http://ftp.gnu.org/gnu/binutils/binutils-2.23.2.tar.bz2"
  echo "  ulozit jako $B/binutils-2.23.2.tar.bz2 a skript pustit znovu."
  exit 1
}
echo "  OK"

echo ""
echo "=== 2. cisty extrakt ==="
rm -rf dist binutils-2.23.2
tar -oxjf binutils-2.23.2.tar.bz2 || { echo "CHYBA: tar selhal"; exit 1; }
[ -f binutils-2.23.2/bfd/configure ] || { echo "CHYBA: extrakt neobsahuje bfd/configure — problem s tarballem"; exit 1; }
mv binutils-2.23.2 dist || { echo "CHYBA: mv na dist"; exit 1; }
echo "  OK — dist/ obnoven"

echo ""
echo "=== 3. patche ==="
cat patches/* | (cd dist && patch -p1) || {
  echo "CHYBA: patch selhal — .rej vypis:"
  find dist -name '*.rej' | head
  exit 1
}
nrej=$(find dist -name '*.rej' | wc -l | tr -d ' ')
[ "$nrej" = "0" ] || {
  echo "CHYBA: $nrej .rej souboru — .rej vypis:"
  find dist -name '*.rej' | head
  exit 1
}
echo "  OK — orig zalohy: $(find dist -name '*.orig' | wc -l | tr -d ' ')"

echo ""
echo "=== 4. yyscript do gold + uklid ==="
cp files/yyscript.h files/yyscript.c dist/gold/ || { echo "CHYBA: cp yyscript"; exit 1; }
rm -f dist/ld/configdoc.texi
echo "  OK"

echo ""
echo "=== sanity ==="
fail=0
[ -f dist/bfd/configure ] || { echo "  CHYBI dist/bfd/configure"; fail=1; }
{ [ -f dist/gold/yyscript.h ] && [ -f dist/gold/yyscript.c ]; } || { echo "  CHYBI dist/gold/yyscript.{h,c}"; fail=1; }
nrej=$(find dist -name '*.rej' | wc -l | tr -d ' ')
[ "$nrej" = "0" ] || { echo "  CHYBI: $nrej .rej"; fail=1; }
echo "  .orig: $(find dist -name '*.orig' | wc -l | tr -d ' ')"
touch .gitignore
echo ""
if [ "$fail" -eq 1 ]; then
  echo "VYSLEDEK: FAIL"
  exit 1
fi
echo "VYSLEDEK: OK — pokracovat dalsim buildem"
