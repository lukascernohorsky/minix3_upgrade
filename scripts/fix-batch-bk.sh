#!/bin/sh
# davka BK: link libc.so — zbyvajici undefined po BJ (diag BK-1..6 z BJ vystupu).
#  A) CTYPE TABULKY (8 undefined _C_*): davka B odstranila mprotect C-reference
#     na static guarded tabulky; v ctype_guard.h guard-page vetvi chybi __used
#     (non-guard vetva ho ma: "Compiler can't see into __strong_alias").
#     clang -O2 global DCE tabulky zahodil, zbyly jen __asm rovnice
#     `name = guard + SIZE` s U referencemi (nm ctype_/tolower_/toupper_.pico
#     z BJ diag to potvrdilo). Fix: __used __aligned(...) pro __minix.
#  B) TZGETGMTOFF (strptime.c:142 implicit-decl → bare ref): netbsd-11
#     include/time.h ma za tzgetname radek
#     `long tzgetgmtoff(timezone_t __restrict, int) __RENAME(__tzgetgmtoff50);`
#     Host time.h (strom + destdir) deklaraci nema. Fix: vlozit za tzgetname.
#  C) __SYSC_DESC_LEN (gen/sysctl.c vola v CTL_DESCRIBE, implicit-decl →
#     undefined ref): netbsd-11 sys/sys/sysctl.h definuje za struct sysctldesc
#     makra __sysc_desc_roundup/__sysc_desc_len/__sysc_desc_adv/NEXT_DESCR;
#     host sysctl.h (strom + destdir) je nema. Fix: doplnit makra za struct.
#  D) MPROTECT locale/rune.c:96 (alloc_guarded else-if): guard
#     #if !defined(__minix) kolem else-if + goto fail (konzistentni s
#     ctype_ pristupem davky B; guard page proste nebude mprotect'ovana).
#  E) CXA_THREAD_ATEXIT (___tls_get_addr x2): stdlib/cxa_thread_atexit.c
#     pouziva __thread (i386 GD → ___tls_get_addr z tls.c); tls.c se na MINIXu
#     nebuildi (Makefile tls include r.113 je v netbsd vetve) a soubor ve
#     starem MINIX strome neexistoval. Fix: SRCS filter v stdlib/Makefile.inc.
#  F) XSYSLOG (census: _vxsyslogp_r x6, _openlog_unlocked_r x2,
#     _closelog_unlocked_r x2, __setlogmask_r60 x2): host gen/xsyslog.c je
#     stara verze; netbsd-11 v1.7 definuje _openlog_unlocked_r (r.104),
#     _closelog_unlocked_r (r.120), _vxsyslogp_r (r.139), setlogmask_r
#     (r.368) — DEC() je v gen/syslog_private.h (netbsd v1.4, host ji ma;
#     host syslog.c = netbsd-11 s ni kompiluje). Fix: nahradit gen/xsyslog.c
#     netbsd-11 obsahem (jen kdyz _vxsyslogp_r chybi).
# Baseline sekce bez FAIL aserci (ocekavane varoveni: strptime tzgetgmtoff,
# sysctl __sysc_desc_len); final testy s asercemi (ctu + nm + -E).
# Zalohy .pre-bk, idempotence = bez zmeny. Spoustet odkudkoliv.

TREE=/usr/home/cerluk/Projekty/minix3
DEST=/usr/home/cerluk/Projekty/destdir
CC="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-clang"
NM="$TREE/../obj/tooldir.FreeBSD-15.2-PRERELEASE-amd64/bin/i586-elf32-minix-nm"

FLAGS="-std=gnu99 --sysroot=$DEST -D_LIBC -I$TREE/lib/csu/common -I$TREE/lib/libc/include -I$TREE/lib/libc -I. -I$TREE/sys -I$TREE/lib/libc/compat/../locale -I$TREE/lib/libc/compat/stdlib -I$TREE/lib/libc/compat/../stdlib -D__BUILD_LEGACY -I$TREE/lib/libc/../../common/lib/libc/quad -I$TREE/lib/libc/../../common/lib/libc/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/string -I$TREE/lib/libc/../../common/lib/libc/arch/i386/atomic -I$TREE/lib/libc/../../common/lib/libc/hash/sha3 -D__DBINTERFACE_PRIVATE -I$TREE/libexec/ld.elf_so -I$TREE/lib/libc/dlfcn -I$TREE/lib/libc/gdtoa -I$TREE/lib/libc/locale -DHonor_FLT_ROUNDS -I$TREE/lib/libc/arch/i386/gdtoa -DWITH_RUNE -D_ACL_PRIVATE -DPOSIX_MISTAKE -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT -DUSG_COMPAT -DSUPPORT_POSIX2008 -I$TREE/lib/libc/compat -I$TREE/lib/libc/time -I$TREE/lib/libc/citrus"

cd "$TREE/lib/libc" || { echo "CHYBA: neni $TREE/lib/libc"; exit 1; }

FCG=gen/ctype_guard.h
FCT=gen/ctype_.c
FCTL=gen/tolower_.c
FCTU=gen/toupper_.c
FSP=time/strptime.c
FSC=gen/sysctl.c
FRU=locale/rune.c
FSL=stdlib/Makefile.inc
FXS=gen/xsyslog.c
FTH1=$TREE/include/time.h
FTH2=$DEST/usr/include/time.h
FSY1=$TREE/sys/sys/sysctl.h
FSY2=$DEST/usr/include/sys/sysctl.h
SUF=.pre-bk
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
  "$CC" -O2 $FLAGS $2 -c "$1" -o /tmp/bk-b.o 2>/tmp/bk-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bk-b.err)
  _v=$(grep -c 'warning:' /tmp/bk-b.err)
  echo "    $(basename "$1"): rc=$_rc, chyby: $_e, varoveni: $_v"
  grep -E 'error:|warning:' /tmp/bk-b.err | sed 's/^/      /'
  return 0
}

ctu() {
  "$CC" -O2 $FLAGS $2 -c "$1" -o /tmp/bk-b.o 2>/tmp/bk-b.err
  _rc=$?
  _e=$(grep -c 'error:' /tmp/bk-b.err)
  _v=$(grep -c 'warning:' /tmp/bk-b.err)
  echo "    $(basename "$1"): rc=$_rc, chyby: $_e, varoveni: $_v"
  grep -E 'error:|warning:' /tmp/bk-b.err | sed 's/^/      /'
  rm -f /tmp/bk-b.err
  if [ "$_rc" -ne 0 ] || [ "$_e" -ne 0 ] || [ "$_v" -ne 0 ]; then
    return 1
  fi
  return 0
}

nmu() {
  "$NM" /tmp/bk-b.o 2>/dev/null | grep -E "$1" | sed 's/^/      /'
}

nmd() {
  "$NM" /tmp/bk-b.o 2>/dev/null | grep -E "$1" | grep -cv ' U '
}

nmu1() {
  "$NM" /tmp/bk-b.o 2>/dev/null | grep -cE "^[[:space:]]+U $1\$"
}

ppe() {
  rm -f /tmp/bk-pp.i
  "$CC" -E $FLAGS "$1" -o /tmp/bk-pp.i 2>/dev/null
  if [ -f /tmp/bk-pp.i ]; then
    grep -cE "$2" /tmp/bk-pp.i
  else
    echo 0
  fi
}

echo "=== 1. pre-test: vzory + baseline kompilace + nm ==="
nA1=$(grep -cE '^#[[:space:]]*define[[:space:]]+__ctype_table[[:space:]]+__aligned\(_CTYPE_GUARD_SIZE\)[[:space:]]*$' "$FCG")
nA2=$(grep -cE '^#[[:space:]]*define[[:space:]]+__ctype_table[[:space:]]+__used' "$FCG")
nB1=$(grep -c 'tzgetname' "$FTH1"); nB2=$(grep -c 'tzgetgmtoff' "$FTH1")
nB3=$(grep -c 'tzgetname' "$FTH2"); nB4=$(grep -c 'tzgetgmtoff' "$FTH2")
nC1=$(grep -c 'descr_str\[1\]' "$FSY1"); nC2=$(grep -c '__sysc_desc_len' "$FSY1")
nC3=$(grep -c 'descr_str\[1\]' "$FSY2"); nC4=$(grep -c '__sysc_desc_len' "$FSY2")
nD1=$(grep -c 'mprotect' "$FRU")
nE1=$(grep -c 'cxa_thread_atexit' "$FSL")
nE2=$(grep -c ':Ncxa_thread_atexit' "$FSL")
nF1=$(grep -c '_vxsyslogp_r' "$FXS")
nF2=$(grep -c 'DEC' gen/syslog_private.h)
echo "    ctype_guard: __aligned vetv: $nA1 (1), __used vetv: $nA2 (1)"
echo "    time.h strom: tzgetname=$nB1 (>=1), tzgetgmtoff=$nB2 (0); destdir: tzgetname=$nB3 (>=1), tzgetgmtoff=$nB4 (0)"
echo "    sysctl.h strom: descr_str=$nC1 (>=1), desc_len=$nC2 (0); destdir: descr_str=$nC3 (>=1), desc_len=$nC4 (0)"
echo "    rune.c mprotect: $nD1 (1), stdlib cxa: $nE1 (>=1), cxa filtr: $nE2 (0)"
echo "    xsyslog _vxsyslogp_r: $nF1 (0 → replace), syslog_private DEC: $nF2 (>=1)"
echo "--- baseline TU (ocekavane varoveni: strptime tzgetgmtoff, sysctl __sysc_desc_len) ---"
ctuv "$FCT" "-D_CTYPE_DYNAMIC"
nmu '_C_ctype_tab_guarded_|_C_compat_bsdctype_guarded|_C_ctype_tab_$'
echo "      baseline definice: tab_guarded=$(nmd '_C_ctype_tab_guarded_$') (ocekavano 0 — DCE)"
ctuv "$FCTL" "-D_CTYPE_DYNAMIC"
nmu '_C_tolower_tab_guarded_$'
echo "      baseline definice: tolower_guarded=$(nmd '_C_tolower_tab_guarded_$') (ocekavano 0)"
ctuv "$FCTU" "-D_CTYPE_DYNAMIC"
nmu '_C_toupper_tab_guarded_$'
echo "      baseline definice: toupper_guarded=$(nmd '_C_toupper_tab_guarded_$') (ocekavano 0)"
ctuv "$FSP" ""
ctuv "$FSC" ""
eSC=$(ppe "$FSC" '__sysc_desc_len')
echo "      baseline -E sysctl __sysc_desc_len: $eSC (>=1 — neexpanovane volani)"
ctuv "$FRU" ""
ctuv "$FXS" ""

echo ""
echo "=== 2. kontexty pred fixem ==="
echo "--- ctype_guard.h __ctype_table regiony ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /__ctype_table/) print "  " i ": " L[i]}' "$FCG"
echo "--- time.h (strom + destdir) tzgetname/tzgetgmtoff ---"
grep -n 'tzgetname\|tzgetgmtoff' "$FTH1" | sed 's/^/  /'
grep -n 'tzgetname\|tzgetgmtoff' "$FTH2" | sed 's/^/  /'
echo "--- sysctl.h (strom) sysctldesc region ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /descr_str\[1\]/) {for(k=i;k<=i+2;k++) if(k<=NR) print "  " k ": " L[k]}}' "$FSY1"
echo "--- sysctl.h (destdir) sysctldesc region ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /descr_str\[1\]/) {for(k=i;k<=i+2;k++) if(k<=NR) print "  " k ": " L[k]}}' "$FSY2"
echo "--- rune.c alloc_guarded region ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /mprotect/) {for(k=i-3;k<=i+3;k++) if(k>=1&&k<=NR) print "  " k ": " L[k]}}' "$FRU"
echo "--- stdlib/Makefile.inc: cxa radky + konec ---"
grep -n 'cxa_thread_atexit' "$FSL" | sed 's/^/  /'
tail -6 "$FSL" | sed 's/^/  /'
echo "--- xsyslog.c: verze + _vxsyslogp_r + syslog.c zavislosti ---"
head -1 "$FXS" | sed 's/^/  /'
echo "  xsyslog _vxsyslogp_r: $nF1, syslog.c vola _vxsyslogp_r: $(grep -c '_vxsyslogp_r' gen/syslog.c)x"
echo "--- syslog_private.h: DEC + syslog_fun + _syslog_ss_fun ---"
grep -n 'DEC\|syslog_fun' gen/syslog_private.h | sed 's/^/  /'
echo "--- snprintf_ss dostupnost ---"
grep -ln 'snprintf_ss' gen/*.c 2>/dev/null | sed 's/^/  /' || echo "  snprintf_ss v gen/*.c nenalezeno"

echo ""
echo "=== 3. fixy A-F ==="

# fix A: gen/ctype_guard.h — __used pro __minix v guard-page vetvi
awk '
{ L[NR] = $0 }
END {
  for (i = 1; i <= NR; i++) {
    if (L[i] ~ /^#[[:space:]]*define[[:space:]]+__ctype_table[[:space:]]+__aligned\(_CTYPE_GUARD_SIZE\)[[:space:]]*$/ &&
        L[i-1] !~ /^#[[:space:]]*else[[:space:]]*$/) {
      print "#  if defined(__minix)"
      print "#    define __ctype_table __used __aligned(_CTYPE_GUARD_SIZE)"
      print "#  else"
      print L[i]
      print "#  endif"
      continue
    }
    print L[i]
  }
}' "$FCG" > "$FCG.bk" || { echo "CHYBA: awk fix A selhalo"; exit 1; }
applyfix "$FCG" "$FCG.bk"

# fix B: include/time.h (strom + destdir) — deklarace tzgetgmtoff
for _th in "$FTH1" "$FTH2"; do
  if grep -q 'tzgetgmtoff' "$_th"; then
    echo "    $(basename "$_th"): uz ma tzgetgmtoff, preskakuji"
  else
    awk '
    { L[NR] = $0 }
    END {
      ins = 0
      for (i = 1; i <= NR; i++) {
        print L[i]
        if (ins == 0 && L[i] ~ /tzgetname\(timezone_t __restrict, int\)[[:space:]]*__RENAME\(__tzgetname50\)/) {
          print "long\ttzgetgmtoff(timezone_t __restrict, int) __RENAME(__tzgetgmtoff50);"
          ins = 1
        }
      }
    }' "$_th" > "$_th.bk" || { echo "CHYBA: awk fix B selhalo"; exit 1; }
    applyfix "$_th" "$_th.bk"
  fi
done

# fix C: sys/sys/sysctl.h (strom + destdir) — sysctldesc makra
for _sy in "$FSY1" "$FSY2"; do
  if grep -q '__sysc_desc_len' "$_sy"; then
    echo "    $(basename "$_sy"): uz ma __sysc_desc_len, preskakuji"
  else
    awk '
    { L[NR] = $0 }
    END {
      seen = 0; done = 0
      for (i = 1; i <= NR; i++) {
        print L[i]
        if (L[i] ~ /descr_str\[1\]/) seen = 1
        if (done == 0 && seen == 1 && L[i] ~ /^};[[:space:]]*$/) {
          print ""
          print "/* MINIX3: sysctldesc helper macros (from netbsd-11 sys/sys/sysctl.h). */"
          print "#define __sysc_desc_roundup(x) ((((x) - 1) | (sizeof(int32_t) - 1)) + 1)"
          print "#define __sysc_desc_len(l) (offsetof(struct sysctldesc, descr_str) + __sysc_desc_roundup(l))"
          print "#define __sysc_desc_adv(d, l) (/*XXXUNCONST ptr cast*/(struct sysctldesc *) __UNCONST(((const char *)(d)) + __sysc_desc_len(l)))"
          print "#define NEXT_DESCR(d) __sysc_desc_adv((d), (d)->descr_len)"
          done = 1
        }
      }
    }' "$_sy" > "$_sy.bk" || { echo "CHYBA: awk fix C selhalo"; exit 1; }
    applyfix "$_sy" "$_sy.bk"
  fi
done

# fix D: locale/rune.c — mprotect guard v alloc_guarded
awk '
{ L[NR] = $0 }
END {
  openg = 0
  for (i = 1; i <= NR; i++) {
    if (L[i] ~ /else if \(mprotect\(p, page_size, PROT_NONE\) == -1\)/ &&
        L[i-1] !~ /^#if !defined\(__minix\)/) {
      print "#if !defined(__minix)"
      print L[i]
      openg = 1
      continue
    }
    if (openg == 1 && L[i] ~ /goto fail;/) {
      print L[i]
      print "#endif /* !defined(__minix) */"
      openg = 0
      continue
    }
    print L[i]
  }
}' "$FRU" > "$FRU.bk" || { echo "CHYBA: awk fix D selhalo"; exit 1; }
applyfix "$FRU" "$FRU.bk"

# fix E: stdlib/Makefile.inc — vyradit cxa_thread_atexit.c na MINIX
if grep -q ':Ncxa_thread_atexit' "$FSL"; then
  echo "    stdlib/Makefile.inc uz ma cxa filtr"
else
  if [ ! -f "$FSL$SUF" ]; then
    cp -p "$FSL" "$FSL$SUF"
    echo "    zaloha: Makefile.inc$SUF"
  fi
  cat >> "$FSL" <<'MEOF'

# MINIX3: cxa_thread_atexit.c uses __thread (i386 GD model needs
# ___tls_get_addr from libc tls.c); tls is not built on MINIX and this file
# did not exist in the old tree. Exclude it from the build.
.if defined(__MINIX)
SRCS:= ${SRCS:Ncxa_thread_atexit.c}
.endif
MEOF
  echo "    stdlib/Makefile.inc: cxa filtr pridan"
fi

# fix F: gen/xsyslog.c — nahradit netbsd-11 v1.7 obsahem
if grep -q '_vxsyslogp_r' "$FXS"; then
  echo "    xsyslog.c uz ma _vxsyslogp_r, nahrazeni preskakuji"
else
  if [ ! -f "$FXS$SUF" ]; then
    cp -p "$FXS" "$FXS$SUF"
    echo "    zaloha: xsyslog.c$SUF"
  fi
  cat > "$FXS" <<'XEOF'
/*      $NetBSD: xsyslog.c,v 1.7 2020/03/02 15:30:25 christos Exp $     */

/*
 * Copyright (c) 1983, 1988, 1993
 *      The Regents of the University of California.  All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 * 3. Neither the name of the University nor its contributors
 *    may be used to endorse or promote products derived from this software
 *    without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE REGENTS AND CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL THE REGENTS OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 */

#include <sys/cdefs.h>
#if defined(LIBC_SCCS) && !defined(lint)
#if 0
static char sccsid[] = "@(#)syslog.c    8.5 (Berkeley) 4/29/95";
#else
__RCSID("$NetBSD: xsyslog.c,v 1.7 2020/03/02 15:30:25 christos Exp $");
#endif
#endif /* LIBC_SCCS and not lint */

#include "namespace.h"
#include <sys/types.h>
#include <sys/param.h>
#include <sys/socket.h>
#include <sys/syslog.h>
#include <sys/uio.h>
#include <sys/un.h>

#include <errno.h>
#include <stdio.h>
#include <stdarg.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdlib.h>
#include <paths.h>
#include "syslog_private.h"
#include "reentrant.h"
#include "extern.h"

static void
disconnectlog_r(struct syslog_data *data)
{
        /*
         * If the user closed the FD and opened another in the same slot,
         * that's their problem.  They should close it before calling on
         * system services.
         */
        if (data->log_file != -1) {
                (void)close(data->log_file);
                data->log_file = -1;
        }
        data->log_connected = 0;                /* retry connect */
}

static void
connectlog_r(struct syslog_data *data)
{
        /* AF_UNIX address of local logger */
        static const struct sockaddr_un sun = {
                .sun_family = AF_LOCAL,
                .sun_len = sizeof(sun),
                .sun_path = _PATH_LOG,
        };

        if (data->log_file == -1 || fcntl(data->log_file, F_GETFL, 0) == -1) {
                if ((data->log_file = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC,
                    0)) == -1)
                        return;
                data->log_connected = 0;
        }
        if (!data->log_connected) {
                if (connect(data->log_file,
                    (const struct sockaddr *)(const void *)&sun,
                    (socklen_t)sizeof(sun)) == -1) {
                        (void)close(data->log_file);
                        data->log_file = -1;
                } else
                        data->log_connected = 1;
        }
}

void
_openlog_unlocked_r(const char *ident, int logstat, int logfac,
    struct syslog_data *data)
{
        if (ident != NULL)
                data->log_tag = ident;
        data->log_stat = logstat;
        if (logfac != 0 && (logfac &~ LOG_FACMASK) == 0)
                data->log_fac = logfac;

        if (data->log_stat & LOG_NDELAY)        /* open immediately */
                connectlog_r(data);

        data->log_opened = 1;
}

void
_closelog_unlocked_r(struct syslog_data *data)
{
        (void)close(data->log_file);
        data->log_file = -1;
        data->log_connected = 0;
}

static __sysloglike(6, 7) void
_xsyslogp_r(int pri, struct syslog_fun *fun,
    struct syslog_data *data, const char *msgid,
    const char *sdfmt, const char *msgfmt, ...)
{
        va_list ap;
        va_start(ap, msgfmt);
        _vxsyslogp_r(pri, fun, data, msgid, sdfmt, msgfmt, ap);
        va_end(ap);
}

void
_vxsyslogp_r(int pri, struct syslog_fun *fun,
    struct syslog_data *data, const char *msgid,
    const char *sdfmt, const char *msgfmt, va_list ap)
{
        static const char BRCOSP[] = "]: ";
        static const char CRLF[] = "\r\n";
        size_t cnt, prlen, tries;
        char ch, *p, *t;
        int fd, saved_errno;
#define TBUF_LEN        2048
#define FMT_LEN         1024
#define MAXTRIES        10
        char tbuf[TBUF_LEN], fmt_cpy[FMT_LEN], fmt_cat[FMT_LEN] = "";
        size_t tbuf_left, fmt_left, msgsdlen;
        char *fmt = fmt_cat;
        struct iovec iov[7];    /* prog + [ + pid + ]: + fmt + crlf */
        int opened, iovcnt;

        iovcnt = opened = 0;

#define INTERNALLOG     LOG_ERR|LOG_CONS|LOG_PERROR|LOG_PID
        /* Check for invalid bits. */
        if (pri & ~(LOG_PRIMASK|LOG_FACMASK)) {
                _xsyslogp_r(INTERNALLOG, &_syslog_ss_fun, data, NULL, NULL,
                    "Unknown facility/priority: %#x", pri);
                pri &= LOG_PRIMASK|LOG_FACMASK;
        }

        /* Check priority against setlogmask values. */
        if (!(LOG_MASK(LOG_PRI(pri)) & data->log_mask))
                return;

        saved_errno = errno;

        /* Set default facility if none specified. */
        if ((pri & LOG_FACMASK) == 0)
                pri |= data->log_fac;

        /* Build the message. */
        p = tbuf;
        tbuf_left = TBUF_LEN;

        prlen = snprintf_ss(p, tbuf_left, "<%d>1 ", pri);
        DEC();

        prlen = (*fun->timefun)(p, tbuf_left);

        (*fun->lock)(data);

        if (data->log_hostname[0] == '\0' && gethostname(data->log_hostname,
            sizeof(data->log_hostname)) == -1) {
                /* can this really happen? */
                data->log_hostname[0] = '-';
                data->log_hostname[1] = '\0';
        }

        DEC();
        prlen = snprintf_ss(p, tbuf_left, " %s ", data->log_hostname);

        if (data->log_tag == NULL)
                data->log_tag = getprogname();

        DEC();
        prlen = snprintf_ss(p, tbuf_left, "%s ",
            data->log_tag ? data->log_tag : "-");

        (*fun->unlock)(data);

        if (data->log_stat & (LOG_PERROR|LOG_CONS)) {
                iov[iovcnt].iov_base = p;
                iov[iovcnt].iov_len = prlen - 1;
                iovcnt++;
        }
        DEC();

        if (data->log_stat & LOG_PID) {
                prlen = snprintf_ss(p, tbuf_left, "%d ", getpid());
                if (data->log_stat & (LOG_PERROR|LOG_CONS)) {
                        iov[iovcnt].iov_base = __UNCONST("[");
                        iov[iovcnt].iov_len = 1;
                        iovcnt++;
                        iov[iovcnt].iov_base = p;
                        iov[iovcnt].iov_len = prlen - 1;
                        iovcnt++;
                        iov[iovcnt].iov_base = __UNCONST(BRCOSP);
                        iov[iovcnt].iov_len = 3;
                        iovcnt++;
                }
        } else {
                prlen = snprintf_ss(p, tbuf_left, "- ");
                if (data->log_stat & (LOG_PERROR|LOG_CONS)) {
                        iov[iovcnt].iov_base = __UNCONST(BRCOSP + 1);
                        iov[iovcnt].iov_len = 2;
                        iovcnt++;
                }
        }
        DEC();

        /*
         * concat the format strings, then use one vsnprintf()
         */
        if (msgid != NULL && *msgid != '\0') {
                strlcat(fmt_cat, msgid, FMT_LEN);
                strlcat(fmt_cat, " ", FMT_LEN);
        } else
                strlcat(fmt_cat, "- ", FMT_LEN);

        if (sdfmt != NULL && *sdfmt != '\0') {
                strlcat(fmt_cat, sdfmt, FMT_LEN);
        } else
                strlcat(fmt_cat, "-", FMT_LEN);

        if (data->log_stat & (LOG_PERROR|LOG_CONS))
                msgsdlen = strlen(fmt_cat) + 1;
        else
                msgsdlen = 0;   /* XXX: GCC */

        if (msgfmt != NULL && *msgfmt != '\0') {
                strlcat(fmt_cat, " ", FMT_LEN);
                strlcat(fmt_cat, msgfmt, FMT_LEN);
        }

        /*
         * We wouldn't need this mess if printf handled %m, or if
         * strerror() had been invented before syslog().
         */
        for (t = fmt_cpy, fmt_left = FMT_LEN; (ch = *fmt) != '\0'; ++fmt) {
                if (ch == '%' && fmt[1] == 'm') {
                        char buf[256];

                        if ((*fun->errfun)(saved_errno, buf, sizeof(buf)) != 0)
                                prlen = snprintf_ss(t, fmt_left, "Error %d",
                                    saved_errno);
                        else
                                prlen = strlcpy(t, buf, fmt_left);
                        if (prlen >= fmt_left)
                                prlen = fmt_left - 1;
                        t += prlen;
                        fmt++;
                        fmt_left -= prlen;
                } else if (ch == '%' && fmt[1] == '%' && fmt_left > 2) {
                        *t++ = '%';
                        *t++ = '%';
                        fmt++;
                        fmt_left -= 2;
                } else {
                        if (fmt_left > 1) {
                                *t++ = ch;
                                fmt_left--;
                        }
                }
        }
        *t = '\0';

        prlen = (*fun->prfun)(p, tbuf_left, fmt_cpy, ap);
        if (data->log_stat & (LOG_PERROR|LOG_CONS)) {
                iov[iovcnt].iov_base = p + msgsdlen;
                iov[iovcnt].iov_len = prlen - msgsdlen;
                iovcnt++;
        }

        DEC();
        cnt = p - tbuf;

        /* Output to stderr if requested. */
        if (data->log_stat & LOG_PERROR) {
                struct iovec *piov;
                int piovcnt;

                iov[iovcnt].iov_base = __UNCONST(CRLF + 1);
                iov[iovcnt].iov_len = 1;
                if (data->log_stat & LOG_PTRIM) {
                        piov = &iov[iovcnt - 1];
                        piovcnt = 2;
                } else {
                        piov = iov;
                        piovcnt = iovcnt + 1;
                }
                (void)writev(STDERR_FILENO, piov, piovcnt);
        }

        if (data->log_stat & LOG_NLOG)
                goto out;

        /* Get connected, output the message to the local logger. */
        (*fun->lock)(data);
        opened = !data->log_opened;
        if (opened)
                _openlog_unlocked_r(data->log_tag, data->log_stat, 0, data);
        connectlog_r(data);

        /*
         * If the send() failed, there are two likely scenarios:
         *  1) syslogd was restarted
         *  2) /dev/log is out of socket buffer space
         * We attempt to reconnect to /dev/log to take care of
         * case #1 and keep send()ing data to cover case #2
         * to give syslogd a chance to empty its socket buffer.
         */
        for (tries = 0; tries < MAXTRIES; tries++) {
                if (send(data->log_file, tbuf, cnt, 0) != -1)
                        break;
                if (errno != ENOBUFS) {
                        disconnectlog_r(data);
                        connectlog_r(data);
                } else
                        (void)usleep(1);
        }

        /*
         * Output the message to the console; try not to block
         * as a blocking console should not stop other processes.
         * Make sure the error reported is the one from the syslogd failure.
         */
        if (tries == MAXTRIES && (data->log_stat & LOG_CONS) &&
            (fd = open(_PATH_CONSOLE,
                O_WRONLY | O_NONBLOCK | O_CLOEXEC, 0)) >= 0) {
                iov[iovcnt].iov_base = __UNCONST(CRLF);
                iov[iovcnt].iov_len = 2;
                (void)writev(fd, iov, iovcnt + 1);
                (void)close(fd);
        }

out:
        if (!(*fun->unlock)(data) && opened)
                _closelog_unlocked_r(data);
}

int
setlogmask_r(int pmask, struct syslog_data *data)
{
        int omask;

        omask = data->log_mask;
        if (pmask != 0)
                data->log_mask = pmask;
        return omask;
}
XEOF
  echo "    xsyslog.c: nahrazen netbsd-11 v1.7 (376 radku)"
fi

echo ""
echo "=== 4. finalni testy + aserce ==="
echo "--- A: ctype trio (compile + nm definice) ---"
ctu "$FCT" "-D_CTYPE_DYNAMIC" || FAIL=1
a1=$(nmd '_C_ctype_tab_guarded_$')
a2=$(nmd '_C_compat_bsdctype_guarded$')
a3=$(nmd '_C_ctype_tab_$')
nmu '_C_ctype_tab_guarded_|_C_compat_bsdctype_guarded|_C_ctype_tab_$'
echo "    ctype_.o definice: tab_guarded=$a1 (>=1), compat_guarded=$a2 (>=1), tab=$a3 (>=1)"
if [ "$a1" -lt 1 ] || [ "$a2" -lt 1 ] || [ "$a3" -lt 1 ]; then
  echo "    FAIL: A — guarded tabulky se nedefinuji (DCE stale) — poslat nm vystup"
  FAIL=1
fi
ctu "$FCTL" "-D_CTYPE_DYNAMIC" || FAIL=1
a4=$(nmd '_C_tolower_tab_guarded_$')
nmu '_C_tolower_tab_guarded_|_C_tolower_tab_$'
echo "    tolower_.o definice: tolower_guarded=$a4 (>=1)"
if [ "$a4" -lt 1 ]; then
  echo "    FAIL: A — tolower guarded nedefinovana"
  FAIL=1
fi
ctu "$FCTU" "-D_CTYPE_DYNAMIC" || FAIL=1
a5=$(nmd '_C_toupper_tab_guarded_$')
nmu '_C_toupper_tab_guarded_|_C_toupper_tab_$'
echo "    toupper_.o definice: toupper_guarded=$a5 (>=1)"
if [ "$a5" -lt 1 ]; then
  echo "    FAIL: A — toupper guarded nedefinovana"
  FAIL=1
fi
echo "--- B: strptime (0 varoveni + rename ref) ---"
ctu "$FSP" "" || FAIL=1
b1=$("$NM" /tmp/bk-b.o 2>/dev/null | grep -cE '^[[:space:]]+U __tzgetgmtoff50$')
b2=$("$NM" /tmp/bk-b.o 2>/dev/null | grep -cE '^[[:space:]]+U tzgetgmtoff$')
echo "    strptime.o: U __tzgetgmtoff50=$b1 (>=1), U tzgetgmtoff bare=$b2 (0)"
if [ "$b1" -lt 1 ] || [ "$b2" -gt 0 ]; then
  echo "    FAIL: B — rename nefunguje"
  FAIL=1
fi
echo "--- C: sysctl (0 varoveni + makro expanze) ---"
ctu "$FSC" "" || FAIL=1
c1=$(ppe "$FSC" '__sysc_desc_len')
echo "    sysctl -E po: __sysc_desc_len=$c1 (0; baseline=$eSC)"
if [ "$c1" -ne 0 ]; then
  echo "    FAIL: C — makro se neexpanovalo"
  FAIL=1
fi
echo "--- D: rune (0/0 + bez mprotect ref) ---"
ctu "$FRU" "" || FAIL=1
d1=$("$NM" /tmp/bk-b.o 2>/dev/null | grep -cE '^[[:space:]]+U mprotect$')
echo "    rune.o: U mprotect=$d1 (0)"
if [ "$d1" -gt 0 ]; then
  echo "    FAIL: D — rune stale ref mprotect"
  FAIL=1
fi
echo "--- F: xsyslog (compile + definice) ---"
ctu "$FXS" "" || FAIL=1
f1=$(nmd '_vxsyslogp_r')
f2=$(nmd '_openlog_unlocked_r')
f3=$(nmd '_closelog_unlocked_r')
f4=$(nmd 'setlogmask')
nmu '_vxsyslogp_r|_openlog_unlocked_r|_closelog_unlocked_r|setlogmask'
echo "    xsyslog.o definice: _vxsyslogp_r=$f1 (>=1), _openlog_unlocked_r=$f2 (>=1), _closelog_unlocked_r=$f3 (>=1), setlogmask=$f4 (>=1)"
if [ "$f1" -lt 1 ] || [ "$f2" -lt 1 ] || [ "$f3" -lt 1 ] || [ "$f4" -lt 1 ]; then
  echo "    FAIL: F — xsyslog nedefinuje pozadovane symboly"
  FAIL=1
fi
echo "--- B/C hlavicky po fixu ---"
g1=$(grep -c 'tzgetgmtoff' "$FTH1")
g2=$(grep -c 'tzgetgmtoff' "$FTH2")
g3=$(grep -c '__sysc_desc_len' "$FSY1")
g4=$(grep -c '__sysc_desc_len' "$FSY2")
echo "    time.h tzgetgmtoff: strom=$g1 (>=1), destdir=$g2 (>=1); sysctl.h desc_len: strom=$g3 (>=1), destdir=$g4 (>=1)"
if [ "$g1" -lt 1 ] || [ "$g2" -lt 1 ] || [ "$g3" -lt 1 ] || [ "$g4" -lt 1 ]; then
  echo "    FAIL: B/C — hlavicky nebyly opravene"
  FAIL=1
fi

echo ""
echo "=== 5. sanity + diag (poslat cely vystup) ==="
echo "--- ctype_guard.h __ctype_table region po fixu ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /__ctype_table[[:space:]]+__aligned/) {for(k=i-1;k<=i+1;k++) if(k>=1) print "  " k ": " L[k]}}' "$FCG"
echo "--- time.h vlozeny radek (strom) ---"
grep -n 'tzgetgmtoff' "$FTH1" | sed 's/^/  /'
echo "--- sysctl.h vlozena makra (strom) ---"
grep -n '__sysc_desc_len\|NEXT_DESCR' "$FSY1" | sed 's/^/  /'
echo "--- rune.c guard region po fixu ---"
awk '{L[NR]=$0} END{for(i=1;i<=NR;i++) if (L[i] ~ /mprotect/) {for(k=i-1;k<=i+3;k++) if(k>=1&&k<=NR) print "  " k ": " L[k]}}' "$FRU"
echo "--- stdlib/Makefile.inc konec po fixu ---"
tail -12 "$FSL" | sed 's/^/  /'
echo "--- tls struktura: Makefile r.100-120 + types.h TLS_VARIANT + tls.pico ---"
sed -n '100,120p' Makefile | sed 's/^/  /'
grep -n '__HAVE_TLS_VARIANT_II' "$TREE/sys/arch/i386/include/types.h" | sed 's/^/  /'
PICA=$(find /usr/home/cerluk/Projekty/obj -name 'libc_pic.a' 2>/dev/null | head -1)
if [ -n "$PICA" ]; then
  "$NM" -A "$PICA" 2>/dev/null | grep 'tls.pico' | head -5 | sed 's/^/  /'
  echo "  (prazdny vypis = tls.pico v archivu neni — ocekavano na MINIXu)"
else
  echo "  libc_pic.a nenalezeno"
fi
for f in "$FCG" "$FRU" "$FSL" "$FXS" "$FTH1" "$FTH2" "$FSY1" "$FSY2"; do
  if [ -f "$f$SUF" ]; then
    echo ""
    echo "    diff $(basename "$f") proti zaloze:"
    diff -u "$f$SUF" "$f" | sed 's/^/      /' | head -40
  fi
done

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo "VYSLEDEK: OK"
else
  echo "VYSLEDEK: FAIL — poslat cely vystup"
fi
exit $FAIL
