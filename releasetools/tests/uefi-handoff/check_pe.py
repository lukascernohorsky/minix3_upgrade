#!/usr/bin/env python3
"""Reject PE/COFF layouts that firmware cannot map."""
import pathlib
import struct
import sys

def check(data):
    def u16(p):
        return struct.unpack_from("<H", data, p)[0]
    def u32(p):
        return struct.unpack_from("<I", data, p)[0]
    def require(ok, message):
        if not ok:
            raise ValueError(message)
    require(data[:2] == b"MZ", "missing DOS header")
    pe = u32(60)
    require(data[pe:pe+4] == b"PE\0\0", "missing PE signature")
    require(u16(pe+4) == 0x8664, "not x64")
    n = u16(pe+6)
    opt = pe+24
    optsize = u16(pe+20)
    require(optsize >= 112 and u16(opt) == 0x20b, "not PE32+")
    require(u16(opt+68) == 10, "not EFI application")
    entry = u32(opt+16)
    align = u32(opt+32)
    image = u32(opt+56)
    headers = u32(opt+60)
    require(align != 0 and image != 0, "invalid image alignment/size")
    require(opt+optsize+n*40 <= headers <= len(data), "invalid headers")
    ranges = []
    executable_entry = False
    for i in range(n):
        pos = opt+optsize+i*40
        name = data[pos:pos+8].split(b"\0")[0]
        vsize, rva, rawsize, rawpos = struct.unpack_from("<IIII", data, pos+8)
        flags = u32(pos+36)
        require(name != b".comment", "ELF metadata leaked into PE")
        span = max(vsize, rawsize)
        if span:
            require(rva >= headers and rva % align == 0 and rva+span <= image,
                    f"{name!r}: section outside image: {rva:#x}+{span:#x}")
            ranges.append((rva, rva+span))
        if rawsize:
            require(rawpos >= headers and rawpos+rawsize <= len(data),
                    f"{name!r}: raw section outside file")
        if flags & 0x20000000 and rva <= entry < rva+span:
            executable_entry = True
    ranges.sort()
    require(all(a[1] <= b[0] for a,b in zip(ranges,ranges[1:])),
            "overlapping image sections")
    require(executable_entry, "entry is not in executable section")

if __name__ == "__main__":
    check(pathlib.Path(sys.argv[1]).read_bytes())
    print("EFI PE/COFF image layout validated")
