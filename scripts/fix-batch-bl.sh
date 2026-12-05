#!/bin/sh
# davka BL: dokonceni BK — vysledky hostu:
#  1) SYSCTL.H DUPLICITY: BK-C vlozilo 4 makra (roundup/len/adv/NEXT_DESCR),
#     ale host sysctl.h uz roundup/adv/NEXT_DESCR mel (netbsd-10-era) — chybel
#     jen __sysc_desc_len → compile varoveni "__sysc_desc_adv macro redefined".
#     Fix: z MINIX3 bloku odebrat 3 duplicity, ponechat jen __sysc_desc_len
#     (jedina chybejici definice; hosti __sysc_desc_adv len nepouziva,
#     baseline grep = 0). Strom + destdir.
#  2) SYSLOG.H: host gen/xsyslog.c UZ JE netbsd-11 v1.7 (BK-F replace spravne
#     preskocil). Compile err LOG_PTRIM/LOG_NLOG (r.310/r.320): netbsd-11
#     sys/sys/syslog.h v1.44 ma za LOG_PERROR 0x20 nove
#     `#define LOG_PTRIM 0x40` (trim tag and pid from messages to stderr) a
#     `#define LOG_NLOG 0x80` (don't write to the system log). Host syslog.h
#     (strom + destdir) je stary. Fix: doplnit obe za LOG_PERROR.
#  3) RUNE.C: BK ctu selhal na chybejicim -Igen (locale/rune.c includuje
#     "ctype_guard.h" z gen/; netbsd-11 locale/Makefile.inc ma
#     CPPFLAGS.rune.c+= -I${LIBCDIR}/gen). Fix D uz je na miste; BL re-test
#     s -Igen + nm. Diag vypise host locale/Makefile.inc (pokud
#     CPPFLAGS.rune.c chybi, pristi davka doplni — build jinak selze).
# Final: sysctl 0/0 + -E len==0; rune 0/0 + U mprotect==0; ctype trio 0/0
# + U mprotect==0 + definice; xsyslog 0/0 + definice 4 symbolu; syslog.c +
# syslog_ss.c 0/0; LOG grepy >=1.
# Zalohy .pre-bl, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"
NM="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-nm"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

FSY1=$TREE/sys/sys/sysctl.h
FSY2=$DEST/usr/include/sys/sysctl.h
FSL1=$TREE/sys/sys/syslog.h
FSL2=$DEST/usr/include/sys/syslog.h
FSC=gen/sysctl.c
FRU=locale/rune.c
FXS=gen/xsyslog.c
FSY=gen/syslog.c
FSS=gen/syslog_ss.c
FCT=gen/ctype_.c
FCTL=gen/tolower_.c
FCTU=gen/toupper_.c
IGEN="-I$TREE/lib/libc/gen"
SUF=.pre-bl
FAIL=0

applyfix() {
  _file="$1"
  _tmp="$2"
  if diff -q "$_file" "$_tmp" >/dev/null 2>&1; then
    echo "    $(basename "$_file"): bez zmeny"
    rm -f "$_tmp"
  else
    if [ ! -f "$_file$SUF" ]; then
      cp -p "$_file" "$_file$SUF"
      echo "    zaloha: $(basename "$_file")$SUF"
    fi
    mv "$_tmp" "$_file"
    echo "    $(basename "$_file"): oprava provedena"
  fi
}

ctuv() {
  "$CC" -O2 $FLAGS $2 -c "$1" -o /tmp/bl-b.o 2>/tmp/bl-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bl-b.err)
  _v=$(grep -c 'warning:' /tmp/bl-b.err)
  echo "    $(basename "$1"): rc=$_rc, chyby: $_e, varoveni: $_v"
  grep -E 'error:|warning:' /tmp/bl-b.err | sed 's/^/      /'
  return 0
}

ctu() {
  "$CC" -O2 $FLAGS $2 -c "$1" -o /tmp/bl-b.o 2>/tmp/bl-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bl-b.err)
  _v=$(grep -c 'warning:' /tmp/bl-b.err)
  echo "    $(basename "$1"): rc=$_rc, chyby: $_e, varoveni: $_v"
  grep -E 'error:|warning:' /tmp/bl-b.err | sed 's/^/      /'
  rm -f /tmp/bl-b.err
  if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ] || [ "$_v" -ne 0 ]; then
    return 1
  fi
  return 0
}

nmu() {
  "$NM" /tmp/bl-b.o 2>/dev/null | grep -E "$1" | sed 's/^/      /'
}

nmd() {
  "$NM" /tmp/bl-b.o 2>/dev/null | grep -E "$1" | grep -cv ' U '
}

ppe() {
  rm -f /tmp/bl-pp.i
  "$CC" -E $FLAGS "$1" -o /tmp/bl-pp.i 2>/dev/null
  if [ -f /tmp/bl-pp.i ]; then
    grep -cE "$2" /tmp/bl-pp.i
  else
    echo 0
  fi
}

echo "=== 1. pre-test: vzory + baseline kompilace ==="
nL1=$(grep -c 'LOG_PERROR' "$FSL1"); nL2=$(grep -c 'LOG_PTRIM' "$FSL1"); nL3=$(grep -c 'LOG_NLOG' "$FSL1")
nL4=$(grep -c 'LOG_PERROR' "$FSL2"); nL5=$(grep -c 'LOG_PTRIM' "$FSL2"); nL6=$(grep -c 'LOG_NLOG' "$FSL2")
nM1=$(grep -c 'MINIX3: sysctldesc' "$FSY1"); nM2=$(grep -c 'MINIX3: sysctldesc' "$FSY2")
nR1=$(grep -cE '^#define[[:space:]]+__sysc_desc_roundup' "$FSY1")
nR2=$(grep -cE '^#define[[:space:]]+__sysc_desc_roundup' "$FSY2")
nX=$(grep -c '_vxsyslogp_r' "$FXS")
echo "    syslog.h strom: LOG_PERROR=$nL1 (>=1), LOG_PTRIM=$nL2 (0), LOG_NLOG=$nL3 (0)"
echo "    syslog.h destdir: LOG_PERROR=$nL4 (>=1), LOG_PTRIM=$nL5 (0), LOG_NLOG=$nL6 (0)"
echo "    sysctl.h MINIX3 blok: strom=$nM1 (>=1), destdir=$nM2 (>=1); roundup celkem: strom=$nR1 (2 = muj+hosti), destdir=$nR2 (2)"
echo "    xsyslog _vxsyslogp_r: $nX (2 = netbsd-11 v1.7 na miste)"
echo "--- baseline TU (ocekavano: sysctl var. macro-redefined, xsyslog err LOG_PTRIM/LOG_NLOG; rune 0/0) ---"
ctuv "$FSC" ""
ctuv "$FXS" ""
ctuv "$FRU" "$IGEN"
ctuv "$FSY" ""
ctuv "$FSS" ""

echo ""
echo "=== 2. kontexty pred fixem ==="
echo "--- sysctl.h (strom) MINIX3 blok + hosti makra ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /MINIX3: sysctldesc/) {for(k=i;k<=i+9;k++) if(k<=NR) print "  " k ": " L[k]}}' "$FSY1"
echo "--- sysctl.h (strom) hosti adv tělo ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /^#define[[:space:]]+__sysc_desc_adv/ && L[i-1] !~ /MINIX3/) {for(k=i;k<=i+3;k++) if(k<=NR) print "  " k ": " L[k]}}' "$FSY1"
echo "--- syslog.h (strom) option blok ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /LOG_PID[[:space:]]+0x01/) {for(k=i;k<=i+8;k++) if(k<=NR) print "  " k ": " L[k]}}' "$FSL1"
echo "--- xsyslog.c LOG_PTRIM/LOG_NLOG pouziti ---"
grep -n 'LOG_PTRIM\|LOG_NLOG' "$FXS" | sed 's/^/  /'
echo "--- syslog.c / syslog_ss.c LOG pouziti ---"
grep -n 'LOG_PTRIM\|LOG_NLOG' "$FSY" "$FSS" 2>/dev/null | sed 's/^/  /'
echo "--- locale/Makefile.inc: rune.c radky (CPPFLAGS -Igen kontrola) ---"
grep -n 'rune\.c' locale/Makefile.inc | sed 's/^/  /'

echo ""
echo "=== 3. fixy ==="

# fix BL-1: sysctl.h (strom + destdir) — odebrat 3 duplicity z MINIX3 bloku
for _sy in "$FSY1" "$FSY2"; do
  if ! grep -q 'MINIX3: sysctldesc' "$_sy"; then
    echo "    $(basename "$_sy"): nema MINIX3 blok, preskakuji"
  else
    awk '
    { L[NR] = $0 }
    END {
      inblk = 0
      for (i = 1; i <= NR; i++) {
        if (L[i] ~ /^\/\* MINIX3: sysctldesc helper macros/) {
          print L[i]
          inblk = 1
          continue
        }
        if (inblk == 1) {
          if (L[i] ~ /^$/) {
            inblk = 0
            print L[i]
            continue
          }
          if (L[i] ~ /^#define[[:space:]]+__sysc_desc_roundup\(/ ||
              L[i] ~ /^#define[[:space:]]+__sysc_desc_adv\(/ ||
              L[i] ~ /^#define[[:space:]]+NEXT_DESCR\(/) {
            continue
          }
          print L[i]
          continue
        }
        print L[i]
      }
    }' "$_sy" > "$_sy.bl" || { echo "CHYBA: awk fix BL-1 selhalo"; exit 1; }
    applyfix "$_sy" "$_sy.bl"
  fi
done

# fix BL-2: sys/sys/syslog.h (strom + destdir) — LOG_PTRIM + LOG_NLOG
for _sl in "$FSL1" "$FSL2"; do
  if grep -q 'LOG_NLOG' "$_sl"; then
    echo "    $(basename "$_sl"): uz ma LOG_NLOG, preskakuji"
  else
    awk '
    { L[NR] = $0 }
    END {
      ins = 0
      for (i = 1; i <= NR; i++) {
        print L[i]
        if (ins == 0 && L[i] ~ /^#define[[:space:]]+LOG_PERROR[[:space:]]+0x20/) {
          print "#define\tLOG_PTRIM\t0x40\t/* trim tag and pid from messages to stderr */"
          print "#define\tLOG_NLOG\t\t0x80\t/* don'"'"'t write to the system log */"
          ins = 1
        }
      }
    }' "$_sl" > "$_sl.bl" || { echo "CHYBA: awk fix BL-2 selhalo"; exit 1; }
    applyfix "$_sl" "$_sl.bl"
  fi
done

echo ""
echo "=== 4. finalni testy + aserce ==="
echo "--- sysctl: 0/0 + makro expanze ---"
ctu "$FSC" "" || FAIL=1
c1=$(ppe "$FSC" '__sysc_desc_len')
echo "    sysctl -E: __sysc_desc_len=$c1 (0)"
if [ "$c1" -ne 0 ]; then
  echo "    FAIL: sysctl makro se nerozvinulo"
  FAIL=1
fi
echo "--- rune: 0/0 + bez mprotect ---"
ctu "$FRU" "$IGEN" || FAIL=1
d1=$("$NM" /tmp/bl-b.o 2>/dev/null | grep -cE '^[[:space:]]+U mprotect$')
echo "    rune.o: U mprotect=$d1 (0)"
if [ "$d1" -gt 0 ]; then
  echo "    FAIL: rune stale ref mprotect"
  FAIL=1
fi
echo "--- ctype trio: 0/0 + bez mprotect + definice ---"
for _ct in "$FCT" "$FCTL" "$FCTU"; do
  ctu "$_ct" "-D_CTYPE_DYNAMIC" || FAIL=1
  _u=$("$NM" /tmp/bl-b.o 2>/dev/null | grep -cE '^[[:space:]]+U mprotect$')
  echo "      U mprotect=$_u (0)"
  if [ "$_u" -gt 0 ]; then
    echo "      FAIL: $_ct stale ref mprotect"
    FAIL=1
  fi
done
ctu "$FCT" "-D_CTYPE_DYNAMIC" || FAIL=1
a1=$(nmd '_C_ctype_tab_guarded_$')
a2=$(nmd '_C_compat_bsdctype_guarded$')
nmu '_C_ctype_tab_guarded_|_C_compat_bsdctype_guarded|_C_ctype_tab_$'
echo "    ctype_.o definice: tab_guarded=$a1 (>=1), compat_guarded=$a2 (>=1)"
if [ "$a1" -lt 1 ] || [ "$a2" -lt 1 ]; then
  echo "    FAIL: ctype definice zmizely"
  FAIL=1
fi
echo "--- xsyslog: 0/0 + definice ---"
ctu "$FXS" "" || FAIL=1
f1=$(nmd '_vxsyslogp_r')
f2=$(nmd '_openlog_unlocked_r')
f3=$(nmd '_closelog_unlocked_r')
f4=$(nmd 'setlogmask')
nmu '_vxsyslogp_r|_openlog_unlocked_r|_closelog_unlocked_r|setlogmask'
echo "    xsyslog.o definice: _vxsyslogp_r=$f1 (>=1), _openlog_unlocked_r=$f2 (>=1), _closelog_unlocked_r=$f3 (>=1), setlogmask=$f4 (>=1)"
if [ "$f1" -lt 1 ] || [ "$f2" -lt 1 ] || [ "$f3" -lt 1 ] || [ "$f4" -lt 1 ]; then
  echo "    FAIL: xsyslog nedefinuje pozadovane symboly"
  FAIL=1
fi
echo "--- syslog.c + syslog_ss.c: 0/0 ---"
ctu "$FSY" "" || FAIL=1
ctu "$FSS" "" || FAIL=1
echo "--- hlavicky po fixu ---"
g1=$(grep -c 'LOG_NLOG' "$FSL1"); g2=$(grep -c 'LOG_PTRIM' "$FSL1")
g3=$(grep -c 'LOG_NLOG' "$FSL2"); g4=$(grep -c 'LOG_PTRIM' "$FSL2")
g5=$(grep -cE '^#define[[:space:]]+__sysc_desc_roundup' "$FSY1")
echo "    syslog.h: strom NLOG=$g1 PTRIM=$g2 (>=1/>=1), destdir NLOG=$g3 PTRIM=$g4 (>=1/>=1)"
echo "    sysctl.h strom roundup po dedupu: $g5 (1)"
if [ "$g1" -lt 1 ] || [ "$g2" -lt 1 ] || [ "$g3" -lt 1 ] || [ "$g4" -lt 1 ]; then
  echo "    FAIL: LOG makra nedoplnena"
  FAIL=1
fi
if [ "$g5" -ne 1 ]; then
  echo "    FAIL: sysctl.h roundup dedup neprobehll"
  FAIL=1
fi

echo ""
echo "=== 5. sanity + diag (poslat cely vystup) ==="
echo "--- sysctl.h (strom) MINIX3 blok po dedupu ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /MINIX3: sysctldesc/) {for(k=i;k<=i+4;k++) if(k<=NR) print "  " k ": " L[k]}}' "$FSY1"
echo "--- syslog.h (strom) option blok po fixu ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /LOG_PID[[:space:]]+0x01/) {for(k=i;k<=i+9;k++) if(k<=NR) print "  " k ": " L[k]}}' "$FSL1"
for f in "$FSY1" "$FSY2" "$FSL1" "$FSL2"; do
  if [ -f "$f$SUF" ]; then
    echo ""
    echo "    diff $(basename "$f") proti zaloze:"
    diff -u "$f$SUF" "$f" | sed 's/^/      /' | head -25
  fi
done

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
