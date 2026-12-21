#!/usr/bin/env python3
"""Check the real stdlib.h declaration in isolated feature profiles."""
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
header = (ROOT / "include/stdlib.h").read_text()
start = header.index("#ifdef _OPENBSD_SOURCE")
decl = header[start:header.index("int\t system(", start)]
source = "#include <stddef.h>\n" + decl

with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "probe.c"
    for profile in ("_NETBSD_SOURCE", "_OPENBSD_SOURCE"):
        path.write_text(source + """
void *(*allocation)(void *, size_t, size_t) = reallocarray;
""")
        subprocess.run(
            [os.environ.get("CC", "cc"), "-std=c99", "-Wall", "-Wextra",
             "-Werror", "-fsyntax-only", "-D" + profile, str(path)],
            check=True,
        )
    path.write_text(source)
    strict = subprocess.check_output(
        [os.environ.get("CC", "cc"), "-std=c99", "-E", "-P",
         "-D_POSIX_C_SOURCE=200809L", str(path)], text=True,
    )
    assert "reallocarray" not in strict, "unexpected strict POSIX exposure"
    path.write_text(source + """
long long (*convert)(const char *, long long, long long, const char **) = strtonum;
""")
    subprocess.run(
        [os.environ.get("CC", "cc"), "-std=c99", "-Werror", "-fsyntax-only",
         "-D_OPENBSD_SOURCE", str(path)], check=True,
    )

print("reallocarray declaration: NetBSD/OpenBSD and strict POSIX profiles OK")
