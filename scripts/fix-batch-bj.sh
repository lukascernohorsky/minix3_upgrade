#!/bin/sh
# davka BJ: link libc.so.12.224 selhal (118 undefined + multiple defs).
# Diag proti upstreamu netbsd-11 (fetch strftime.c, localtime.c, private.h,
# acl.h, sysctl.h, Makefile.inc, gen/Makefile.inc) VYRESILA priciny:
#  1) STRFTIME EMBED: netbsd-11 strftime.c r.123-127 `#if MKTIME_MIGHT_OVERFLOW`
#     vklada `#include "localtime.c"` (timex_t). Na NetBSD gate pres
#     `!defined __NetBSD_Version__ || __NetBSD_Version__ < 600000000` NEPROJDE
#     (64-bit time_t od N6), na MINIX neni __NetBSD_Version__ definovane →
#     embed se PROVEDE → strftime.pico obsahuje 2. kopii tzgetgmtoff/tzgetname
#     (multiple def tzgetgmtoff, __tzgetname50). Fix A: `&& !defined(__minix)`
#     na r.123. Bezpecne: %s vola timeoff(); private.h definuje EXTERN_TIMEOFF
#     (STD_INSPIRED=1 v netbsd defaults bloku) → timeoff je exportovany
#     z localtime.o, takze bez embedu %s linkuje.
#  2) TZ GLOBALS: netbsd-11 localtime.c definuje tzname[2] za
#     `# if 2 <= HAVE_TZNAME + TZ_TIME_T || defined(__NetBSD__)` a
#     timezone/daylight za `# if 2 <= USG_COMPAT + TZ_TIME_T || defined(__NetBSD__)`.
#     MINIX nedefinuje __NetBSD__ → definice se vykompiluji PRYC, ale reference
#     (update_tzname_etc, settzname) zustavaji (#if HAVE_TZNAME / #if USG_COMPAT,
#     oboji =1) → _tzname/__timezone13/_daylight undefined. Fix B:
#     `|| defined(__minix)` na oba guardy.
#  3) COMPAT: vsechny multiple def (statvfs/statfs/getmntinfo rodina,
#     tzgetgmtoff, __tzgetname50) + ~60 undefined (verzovane syscally) pochazi
#     z lib/libc/compat — MINIX-era plne kopie. MINIX compat binarky neexistuji.
#     Fix C: .if !defined(__MINIX) okolo `.include "${.CURDIR}/compat/Makefile.inc"`
#     v lib/libc/Makefile (compat-43, rpc ani ARCH dir se netyka).
#  4) COMPILER_RT PROFILE: 8 souboru (GCDAProfiling.c, InstrProfiling*) je v
#     compiler_rt/Makefile.inc bezpodminene — MINIX profil runtime v libc nikdy
#     nemel (__llvm_profile_begin/end_* + __msync13 undefined). Fix D:
#     .if !defined(__MINIX) okolo bloku (POBJS/MKPROFILE se netyka).
#  5) POSIX1E ACL: acl_delete/get/set/valid.c volaji 12x __acl_* (prototypy
#     sys/sys/acl.h pod _ACL_PRIVATE, netbsd-11). MINIX nema ACL syscally.
#     Fix E: novy posix1e/acl_shim.c (12x errno=ENOSYS, return -1) +
#     SRCS+= acl_shim.c v posix1e/Makefile.inc.
#  Testy: -E semantika (strftime: tzgetgmtoff musí zmizet; localtime: definice
#  tzname/timezone/daylight musí být pritomny), 4 TU kompilace, diffy.
#  Sanity navic vypise diag pro davku BK (tls, xsyslog, sysctl.h, mprotect,
#  ctype machinery, objekty + nm) — poslat cely vystup.
# Zalohy .pre-bj, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"
NM="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-nm"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

FST=time/strftime.c
FLT=time/localtime.c
FSP=time/strptime.c
FMK=Makefile
FCR=compiler_rt/Makefile.inc
FP1=posix1e/Makefile.inc
SHIM=posix1e/acl_shim.c
SUF=.pre-bj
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

ctu() {
  "$CC" -O2 $FLAGS -c "$1" -o /tmp/bj-tu.o 2>/tmp/bj-tu.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bj-tu.err)
  _v=$(grep -c 'warning:' /tmp/bj-tu.err)
  echo "    $(basename "$1"): rc=$_rc, chyby: $_e, varoveni: $_v"
  grep 'error:' /tmp/bj-tu.err | sed 's/^/      /'
  grep 'warning:' /tmp/bj-tu.err | sed 's/^/      /'
  rm -f /tmp/bj-tu.o
  if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ] || [ "$_v" -ne 0 ]; then
    return 1
  fi
  return 0
}

ppe() {
  "$CC" -E $FLAGS "$1" -o /tmp/bj-pp.i 2>/dev/null
  grep -cE "$2" /tmp/bj-pp.i
}

echo "=== 1. pre-test: vzory + baseline kompilace + -E ==="
nA=$(grep -cE '^#[[:space:]]*if[[:space:]]+MKTIME_MIGHT_OVERFLOW[[:space:]]*$' "$FST")
nB1=$(grep -cE '^#[[:space:]]*if[[:space:]]+2[[:space:]]*<=[[:space:]]*HAVE_TZNAME[[:space:]]*\+[[:space:]]*TZ_TIME_T[[:space:]]*\|\|[[:space:]]*defined\(__NetBSD__\)[[:space:]]*$' "$FLT")
nB2=$(grep -cE '^#[[:space:]]*if[[:space:]]+2[[:space:]]*<=[[:space:]]*USG_COMPAT[[:space:]]*\+[[:space:]]*TZ_TIME_T[[:space:]]*\|\|[[:space:]]*defined\(__NetBSD__\)[[:space:]]*$' "$FLT")
nPP=$(grep -c 'EXTERN_TIMEOFF' time/private.h)
nC=$(grep -c 'compat/Makefile\.inc"' "$FMK")
nD=$(grep -c 'GCDAProfiling\.c' "$FCR")
nP1=$(grep -cE '^[[:space:]]*subr_acl_nfs4\.c[[:space:]]*$' "$FP1")
echo "    strftime embed-if: $nA (1), localtime guard tzname: $nB1 (1), guard timezone/daylight: $nB2 (1)"
echo "    private.h EXTERN_TIMEOFF: $nPP (>=1), Makefile compat include: $nC (1)"
echo "    compiler_rt GCDA blok: $nD (>=1), posix1e subr_acl_nfs4: $nP1 (1), acl_shim v Makefile.inc: $(grep -c 'acl_shim' "$FP1")"
if [ "$nPP" -lt 1 ] || [ "$nP1" -ne 1 ]; then
  echo "    FAIL: bezpecnostni podminky nesplneny (EXTERN_TIMEOFF / subr_acl_nfs4) — fixy se neprovedou"
  echo "VYSLEDEK: FAIL — poslat cely vystup"
  exit 1
fi
for tu in "$FST" "$FLT" "$FSP"; do
  ctu "$tu" || FAIL=1
done
eA=$(ppe "$FST" 'tzgetgmtoff')
eB=$(ppe "$FLT" '_?tzname\[2\][[:space:]]*=')
eC=$(ppe "$FLT" 'long[[:space:]]+_?timezone[[:space:]]*=[[:space:]]*0;')
eD=$(ppe "$FLT" 'int[[:space:]]+_?daylight[[:space:]]*=[[:space:]]*0;')
echo "    -E pred: strftime tzgetgmtoff: $eA (>=1), localtime tzname=: $eB (0), timezone=0: $eC (0), daylight=0: $eD (0)"

echo ""
echo "=== 2. kontexty pred fixem ==="
echo "--- strftime.c: MKTIME_MIGHT_OVERFLOW vyskyty ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /MKTIME_MIGHT_OVERFLOW/) {print "  " i ": " L[i]; if (L[i+1] ~ /localtime\.c/) print "  " i+1 ": " L[i+1]}}' "$FST"
echo "--- localtime.c guardy ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /HAVE_TZNAME \+ TZ_TIME_T/ || L[i] ~ /USG_COMPAT \+ TZ_TIME_T/) {for(k=i;k<=i+1;k++) print "  " k ": " L[k]; print "  ---"}}' "$FLT"
echo "--- libc Makefile: compat include ---"
grep -n 'compat/Makefile.inc' "$FMK" | sed 's/^/  /'
echo "--- compiler_rt: profile blok ---"
grep -n 'GCDAProfiling\|InstrProfilingWriter' "$FCR" | sed 's/^/  /'
echo "--- posix1e: subr_acl_nfs4 ---"
grep -n 'subr_acl_nfs4' "$FP1" | sed 's/^/  /'
ls -la "$SHIM" 2>/dev/null || echo "  acl_shim.c: neexistuje (vytvori se)"

echo ""
echo "=== 3. fixy A-E ==="

# fix A: strftime.c — zakazat localtime embed na MINIX
awk '
{ L[NR] = $0 }
END {
  for (i = 1; i <= NR; i++) {
    if (L[i] ~ /^#[[:space:]]*if[[:space:]]+MKTIME_MIGHT_OVERFLOW[[:space:]]*$/) {
      print "#if MKTIME_MIGHT_OVERFLOW && !defined(__minix)"
      continue
    }
    print L[i]
  }
}' "$FST" > "$FST.bj" || { echo "CHYBA: awk fix A selhalo"; exit 1; }
applyfix "$FST" "$FST.bj"

# fix B: localtime.c — emitovat tzname/timezone/daylight i na MINIX
awk '
{ L[NR] = $0 }
END {
  for (i = 1; i <= NR; i++) {
    if (L[i] ~ /^#[[:space:]]*if[[:space:]]+2[[:space:]]*<=[[:space:]]*HAVE_TZNAME[[:space:]]*\+[[:space:]]*TZ_TIME_T[[:space:]]*\|\|[[:space:]]*defined\(__NetBSD__\)[[:space:]]*$/) {
      print L[i] " || defined(__minix)"
      continue
    }
    if (L[i] ~ /^#[[:space:]]*if[[:space:]]+2[[:space:]]*<=[[:space:]]*USG_COMPAT[[:space:]]*\+[[:space:]]*TZ_TIME_T[[:space:]]*\|\|[[:space:]]*defined\(__NetBSD__\)[[:space:]]*$/) {
      print L[i] " || defined(__minix)"
      continue
    }
    print L[i]
  }
}' "$FLT" > "$FLT.bj" || { echo "CHYBA: awk fix B selhalo"; exit 1; }
applyfix "$FLT" "$FLT.bj"

# fix C: lib/libc/Makefile — compat mimo build na MINIX
awk '
{ L[NR] = $0 }
END {
  for (i = 1; i <= NR; i++) {
    if (L[i] ~ /^\.include/ && L[i] ~ /compat\/Makefile\.inc"[[:space:]]*$/ &&
        L[i-1] !~ /^\.if[[:space:]]*!defined\(__MINIX\)/) {
      print ".if !defined(__MINIX)"
      print L[i]
      print ".endif # !defined(__MINIX)"
      continue
    }
    print L[i]
  }
}' "$FMK" > "$FMK.bj" || { echo "CHYBA: awk fix C selhalo"; exit 1; }
applyfix "$FMK" "$FMK.bj"

# fix D: compiler_rt/Makefile.inc — profilovy runtime mimo build na MINIX
awk '
{ L[NR] = $0 }
END {
  openg = 0
  for (i = 1; i <= NR; i++) {
    if (L[i] ~ /^GENERIC_SRCS\+=/ && L[i] ~ /\\$/ &&
        L[i+1] ~ /GCDAProfiling\.c/ &&
        L[i-1] !~ /^\.if[[:space:]]*!defined\(__MINIX\)/) {
      print ".if !defined(__MINIX)"
      print L[i]
      openg = 1
      continue
    }
    if (L[i] ~ /^[[:space:]]*InstrProfilingWriter\.c[[:space:]]*$/ && openg == 1) {
      print L[i]
      print ".endif # !defined(__MINIX)"
      openg = 0
      continue
    }
    print L[i]
  }
}' "$FCR" > "$FCR.bj" || { echo "CHYBA: awk fix D selhalo"; exit 1; }
applyfix "$FCR" "$FCR.bj"

# fix E1: posix1e/acl_shim.c — 12 ACL stubu ENOSYS
if [ -f "$SHIM" ]; then
  echo "    acl_shim.c uz existuje, preskakuji"
else
  cat > "$SHIM" <<'AEOF'
/*
 * MINIX3 shim: posix1e ACL kod (acl_delete.c, acl_get.c, acl_set.c,
 * acl_valid.c) vola kernelove interni rozhrani __acl_* deklarovane
 * v sys/sys/acl.h (sekce _ACL_PRIVATE). MINIX nema ACL syscally;
 * stuby vraci -1 a nastavuji errno = ENOSYS, aby se libc s linkovala.
 */

#include <errno.h>
#include <sys/cdefs.h>
#include "namespace.h"
#include <sys/types.h>
#include <sys/acl.h>

__BEGIN_DECLS
int __acl_aclcheck_fd(int, acl_type_t, struct acl *);
int __acl_aclcheck_file(const char *, acl_type_t, struct acl *);
int __acl_aclcheck_link(const char *, acl_type_t, struct acl *);
int __acl_delete_fd(int, acl_type_t);
int __acl_delete_file(const char *, acl_type_t);
int __acl_delete_link(const char *, acl_type_t);
int __acl_get_fd(int, acl_type_t, struct acl *);
int __acl_get_file(const char *, acl_type_t, struct acl *);
int __acl_get_link(const char *, acl_type_t, struct acl *);
int __acl_set_fd(int, acl_type_t, struct acl *);
int __acl_set_file(const char *, acl_type_t, struct acl *);
int __acl_set_link(const char *, acl_type_t, struct acl *);
__END_DECLS

int
__acl_aclcheck_fd(int filedes, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_aclcheck_file(const char *path_p, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_aclcheck_link(const char *path_p, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_delete_fd(int filedes, acl_type_t type)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_delete_file(const char *path_p, acl_type_t type)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_delete_link(const char *path_p, acl_type_t type)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_get_fd(int filedes, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_get_file(const char *path_p, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_get_link(const char *path_p, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_set_fd(int filedes, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_set_file(const char *path_p, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_set_link(const char *path_p, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}
AEOF
  echo "    acl_shim.c vytvoren (12x ENOSYS)"
fi

# fix E2: posix1e/Makefile.inc — SRCS+= acl_shim.c
if grep -q 'acl_shim' "$FP1"; then
  echo "    posix1e/Makefile.inc uz ma acl_shim.c"
else
  awk '
  { L[NR] = $0 }
  END {
    done = 0
    for (i = 1; i <= NR; i++) {
      if (done == 0 && L[i] ~ /^[[:space:]]*subr_acl_nfs4\.c[[:space:]]*$/) {
        print L[i] " \\"
        print "\tacl_shim.c"
        done = 1
        continue
      }
      print L[i]
    }
  }' "$FP1" > "$FP1.bj" || { echo "CHYBA: awk fix E2 selhalo"; exit 1; }
  applyfix "$FP1" "$FP1.bj"
fi

echo ""
echo "=== 4. finalni test: 4 TU + -E po fixu ==="
for tu in "$FST" "$FLT" "$FSP" "$SHIM"; do
  ctu "$tu" || FAIL=1
done
fA=$(ppe "$FST" 'tzgetgmtoff')
fB=$(ppe "$FLT" '_?tzname\[2\][[:space:]]*=')
fC=$(ppe "$FLT" 'long[[:space:]]+_?timezone[[:space:]]*=[[:space:]]*0;')
fD=$(ppe "$FLT" 'int[[:space:]]+_?daylight[[:space:]]*=[[:space:]]*0;')
fE=$(ppe "$FST" 'timeoff')
echo "    -E po: strftime tzgetgmtoff: $fA (0), localtime tzname=: $fB (>=1), timezone=0: $fC (>=1), daylight=0: $fD (>=1)"
echo "    -E po: strftime vola timeoff: $fE (>=1)"
if [ "$fA" -ne 0 ]; then
  echo "    FAIL: strftime stale embeduje localtime"
  FAIL=1
fi
if [ "$fB" -lt 1 ] || [ "$fC" -lt 1 ] || [ "$fD" -lt 1 ]; then
  echo "    FAIL: localtime neemituje tz definice — poslat -E grep vystup"
  FAIL=1
fi

echo ""
echo "=== 5. sanity + diag BK (poslat cely vystup) ==="
echo "--- strftime.c MKTIME region po fixu ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /MKTIME_MIGHT_OVERFLOW/) {print "  " i ": " L[i]; if (L[i] ~ /^#if/ && L[i+1] ~ /USE_TIMEX_T/) print "  " i+1 ": " L[i+1]}}' "$FST"
echo "--- localtime.c guardy po fixu ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /HAVE_TZNAME \+ TZ_TIME_T/ || L[i] ~ /USG_COMPAT \+ TZ_TIME_T/) {print "  " i ": " L[i]}}' "$FLT"
echo "--- Makefile compat region po fixu ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /compat\/Makefile.inc/) {for(k=i-1;k<=i+1;k++) if(k>=1) print "  " k ": " L[k]}}' "$FMK"
echo "--- compiler_rt profile region po fixu ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /GCDAProfiling/) {print "  " i-1 ": " L[i-1]; print "  " i ": " L[i]}; if (L[i] ~ /InstrProfilingWriter/) {print "  " i ": " L[i]; print "  " i+1 ": " L[i+1]}}' "$FCR"
echo "--- posix1e SRCS konec po fixu ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /subr_acl_nfs4/) {for(k=i;k<=i+1;k++) print "  " k ": " L[k]}}' "$FP1"
for f in "$FST" "$FLT" "$FMK" "$FCR" "$FP1"; do
  if [ -f "$f$SUF" ]; then
    echo ""
    echo "    diff $(basename "$f") proti zaloze:"
    diff -u "$f$SUF" "$f" | sed 's/^/      /' | head -30
  fi
done

echo ""
echo "--- diag BK-1: tls v libc ---"
grep -n 'tls' "$FMK" | head -5 | sed 's/^/  Makefile:/'
if [ -d tls ]; then ls tls | sed 's/^/  tls\//'; else echo "  lib/libc/tls neexistuje"; fi
echo "--- diag BK-2: xsyslog ---"
for f in gen/xsyslog.c gen/syslog_ss.c gen/syslog_private.h; do
  if [ -f "$f" ]; then echo "  $f: OK"; else echo "  $f: CHYBI"; fi
done
grep -nE 'xsyslog|syslog_ss' gen/Makefile.inc | head -5 | sed 's/^/  /'
echo "  gen/syslog.c vola _vxsyslogp_r: $(grep -c '_vxsyslogp_r' gen/syslog.c)x"
grep -n '_vxsyslogp_r\|setlogmask_r\|_openlog_unlocked_r\|__setlogmask_r' gen/syslog.c | head -5 | sed 's/^/  syslog.c:/'
echo "--- diag BK-3: sysctl.h sysctldesc makra ---"
for h in "$TREE/sys/sys/sysctl.h" "$TREE/include/sys/sysctl.h" "$DEST/usr/include/sys/sysctl.h"; do
  if [ -f "$h" ]; then
    echo "  $h: __sysc_desc_len=$(grep -c '__sysc_desc_len' "$h"), sysctldesc=$(grep -c 'sysctldesc' "$h")"
  else
    echo "  $h: neexistuje"
  fi
done
echo "--- diag BK-4: mprotect guardy ---"
grep -n 'mprotect' gen/tolower_.c gen/toupper_.c locale/rune.c | sed 's/^/  /'
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /mprotect/) {for(k=i-2;k<=i+2;k++) if(k>=1) print "  rune.c:" k ": " L[k]; print "  ---"}}' locale/rune.c
echo "--- diag BK-5: ctype machinery ---"
grep -rn '_CTYPE_DYNAMIC' gen locale time Makefile 2>/dev/null | head -5 | sed 's/^/  /'
for v in "$DEST/usr/include/machine/vmparam.h" "$TREE/sys/arch/i386/include/vmparam.h"; do
  if [ -f "$v" ]; then echo "  $v:"; grep -n 'PAGE_SIZE' "$v" | head -4 | sed 's/^/    /'; else echo "  $v: neexistuje"; fi
done
echo "--- diag BK-6: objekty + symboly ---"
PICS=$(find /usr/home/cerluk/Projekty/obj /usr/home/cerluk/Projekty/minix3 -maxdepth 6 \( -name 'libc_pic.a' -o -name 'ctype_.pico' \) 2>/dev/null | head -5)
echo "$PICS" | sed '/^$/d' | sed 's/^/  nalezeno: /'
PICA=$(echo "$PICS" | grep 'libc_pic.a' | head -1)
if [ -n "$PICA" ]; then
  echo "  nm libc_pic.a (tz + ctype):"
  "$NM" -A "$PICA" 2>/dev/null | grep -E 'tzgetgmtoff|__tzgetname50|_tzname|__timezone13|_daylight' | head -12 | sed 's/^/  /'
  echo "  ---"
  "$NM" -A "$PICA" 2>/dev/null | grep -E '_C_ctype_tab|_C_tolower_tab|_C_toupper_tab|_C_compat_bsdctype' | head -15 | sed 's/^/  /'
fi
CTP=$(echo "$PICS" | grep 'ctype_.pico' | head -1)
if [ -n "$CTP" ] && [ -f "$CTP" ]; then
  echo "  nm ctype_.pico:"
  "$NM" "$CTP" 2>/dev/null | grep -E '_C_ctype_tab|_C_compat|_C_tolower|_C_toupper' | head -12 | sed 's/^/  /'
fi

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK — build pres GUI + diag"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit "$FAIL"
