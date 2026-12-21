#!/usr/bin/env python3
"""Run the fetched/patched GAS i386 offset helpers with 32- and 64-bit offsetT."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
path = Path(sys.argv[1]) if len(sys.argv) > 1 else (
    ROOT / "external/gpl3/binutils/dist/gas/config/tc-i386.c"
)
src = path.read_text()
helpers = src[src.index("static INLINE int\nfits_in_signed_long"):
              src.index("static INLINE int\nfits_in_imm4")]
assert "sign_extend_32 (i.op[op].imms->X_add_number)" in src
assert "sign_extend_32 (op_disp)" in src
probe = """
int main(void)
{
    assert(fits_in_signed_long(0));
    assert(fits_in_signed_long(INT32_MAX));
    assert(fits_in_signed_long(INT32_MIN));
    assert(sign_extend_32(0) == 0);
    assert(sign_extend_32(INT32_MAX) == INT32_MAX);
    assert(sign_extend_32(INT32_MIN) == INT32_MIN);
    assert(sign_extend_32(-1) == -1);
#ifdef BFD64
    assert(fits_in_unsigned_long(INT64_C(0xffffffff)));
    assert(!fits_in_unsigned_long(-1));
    assert(!fits_in_unsigned_long(INT64_C(0x100000000)));
    assert(!fits_in_signed_long(INT64_C(0x80000000)));
    assert(!fits_in_signed_long(-INT64_C(0x80000001)));
    assert(sign_extend_32(INT64_C(0x80000000)) == INT32_MIN);
    assert(sign_extend_32(INT64_C(0xffffffff)) == -1);
    assert(sign_extend_32(INT64_C(0x1234567880000000)) == INT32_MIN);
#else
    assert(fits_in_unsigned_long(INT32_MIN));
    assert(fits_in_unsigned_long(-1));
#endif
    return 0;
}
"""
with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    for bits in (32, 64):
        shim = """
#include <assert.h>
#include <stdint.h>
#define INLINE inline
#define ATTRIBUTE_UNUSED __attribute__((unused))
""" + ("#define BFD64 1\n" if bits == 64 else "")
        shim += f"typedef int{bits}_t offsetT;\ntypedef uint{bits}_t addressT;\n"
        source = tmp / "probe.c"
        source.write_text(shim + helpers + probe)
        subprocess.run(
            [os.environ.get("CC", "cc"), "-std=gnu99", "-Wall", "-Wextra",
             "-Werror", "-fsanitize=undefined", "-fno-sanitize-recover=all",
             str(source), "-o", str(tmp / "probe")], check=True,
        )
        subprocess.run([str(tmp / "probe")], check=True)
print("GAS signed/unsigned i386 offsets and sign extension (32/64-bit) OK")
