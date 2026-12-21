#!/usr/bin/env python3
"""Compile/link the actual syslog_ss wrappers and public declarations on host.

The common logging backend is stubbed: this checks prototypes, existing
symbol names and forwarding, not native signal safety or logging I/O.
"""
import os
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
header = (ROOT / "sys/sys/syslog.h").read_text()
decl = header[header.index("__BEGIN_DECLS"):header.index("__END_DECLS") + len("__END_DECLS")]
namespace = (ROOT / "lib/libc/include/namespace.h").read_text()
aliases = "\n".join(re.findall(
    r"^#define\s+v?syslogp?_ss[^\n]*", namespace, flags=re.MULTILINE,
))
assert len(aliases.splitlines()) == 4
source = (ROOT / "lib/libc/gen/syslog_ss.c").read_text()
wrappers = source[source.index("void\nsyslog_ss("):]
shim = """
#include <assert.h>
#include <stdarg.h>
#include <stddef.h>
#include <string.h>
#undef __BEGIN_DECLS
#undef __END_DECLS
#undef __RENAME
#undef __printflike
#define __BEGIN_DECLS
#define __END_DECLS
#define __RENAME(x) __asm__(#x)
#define __printflike(a,b) __attribute__((format(printf,a,b)))
typedef va_list __va_list;
struct syslog_data { int count; };
"""
backend = """
struct syslog_fun { int dummy; };
struct syslog_fun _syslog_ss_fun;
static void _vxsyslogp_r(int pri, struct syslog_fun *fun,
    struct syslog_data *data, const char *msgid, const char *sdfmt,
    const char *fmt, va_list ap)
{
    assert(fun == &_syslog_ss_fun);
    assert(strcmp(fmt, "%d") == 0);
    assert(va_arg(ap, int) == 42);
    if (pri == 1) {
        assert(msgid == NULL && sdfmt == NULL);
    } else {
        assert(pri == 2);
        assert(strcmp(msgid, "id") == 0 && strcmp(sdfmt, "-") == 0);
    }
    ++data->count;
}
"""
caller = """
static void call_v(struct syslog_data *data, const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    vsyslog_ss(1, data, fmt, ap);
    va_end(ap);
    va_start(ap, fmt);
    vsyslogp_ss(2, data, "id", "-", fmt, ap);
    va_end(ap);
}
int main(void)
{
    struct syslog_data data = {0};
    syslog_ss(1, &data, "%d", 42);
    syslogp_ss(2, &data, "id", "-", "%d", 42);
    call_v(&data, "%d", 42);
    assert(data.count == 4);
    return 0;
}
"""

with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    impl, consumer = tmp / "impl.c", tmp / "consumer.c"
    impl.write_text(shim + aliases + "\n" + decl + "\n" + backend + wrappers)
    consumer.write_text(shim + decl + "\n" + caller)
    cc = os.environ.get("CC", "cc")
    subprocess.run(
        [cc, "-std=c99", "-Wall", "-Wextra", "-Werror",
         "-Wmissing-prototypes", "-D_NETBSD_SOURCE", str(impl),
         str(consumer), "-o", str(tmp / "probe")], check=True,
    )
    subprocess.run([str(tmp / "probe")], check=True)
    symbols = subprocess.check_output(["nm", str(tmp / "probe")], text=True)
    for symbol in ("_syslog_ss", "_vsyslog_ss", "_syslogp_ss", "_vsyslogp_ss"):
        assert re.search(r"\bT " + symbol + r"$", symbols, re.MULTILINE), symbol
    consumer.write_text(shim + decl)
    strict = subprocess.check_output(
        [cc, "-std=c99", "-E", "-P", str(consumer)], text=True,
    )
    assert not re.search(r"\bv?syslogp?_ss\(", strict)

print("syslog_ss prototypes, ABI and argument forwarding OK")
