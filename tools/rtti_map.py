#!/usr/bin/env python3
"""Map FL Studio's published Free Pascal methods and fields to image offsets.

Reads FLEngine_x64.dylib (fat or thin), takes the arm64 slice and walks every FPC class VMT:
  VMT:          8-aligned pair (instance size, -instance size); class name PShortString at +24,
                method table at +40, field table at +48 (FPC 3.2.x layout).
  method table: u32 count, then packed 16-byte records {PShortString name; CodePointer code} from +4.
  field table:  u16 count, ClassTab pointer at +8, then 8-aligned entries from +16:
                {u64 offset; u16 type index; ShortString name}.
The arm64 slice uses LC_DYLD_INFO_ONLY, so pointers in the file are plain image offsets.

Output (TSV): "# build=<CFBundleVersion> sha256=<sha256 of the input file>", then
  class  method  code_off  entry_off   (entry_off = record start; the code pointer is at +8)
With --fields: class  field  offset.
Names related to licensing/activation are skipped on purpose.
"""
import argparse
import hashlib
import os
import plistlib
import re
import struct
import sys

CPU_ARM64 = 0x0100000C
LC_SEGMENT_64 = 0x19
LICENSING = re.compile(r"(?i)unlock|licen|regist|activat|serial|sharewar|redeem|inappshop|shop|cloudaccount|buyprogram|purchas|subscri")
IDENT = re.compile(rb"[A-Za-z_][A-Za-z0-9_]*\Z")


def arm64_slice(data):
    magic = struct.unpack_from(">I", data, 0)[0]
    if magic == 0xCAFEBABE:  # fat
        for i in range(struct.unpack_from(">I", data, 4)[0]):
            cpu, _sub, off, size, _align = struct.unpack_from(">IIIII", data, 8 + 20 * i)
            if cpu == CPU_ARM64:
                return data[off:off + size]
        raise SystemExit("no arm64 slice")
    if struct.unpack_from("<I", data, 0)[0] != 0xFEEDFACF or struct.unpack_from("<I", data, 4)[0] != CPU_ARM64:
        raise SystemExit("not an arm64 Mach-O")
    return data


class Image:
    def __init__(self, data):
        self.data = data
        self.segs = []
        self.text = None
        ncmds = struct.unpack_from("<I", data, 16)[0]
        off = 32
        for _ in range(ncmds):
            cmd, size = struct.unpack_from("<II", data, off)
            if cmd == LC_SEGMENT_64:
                name = data[off + 8:off + 24].rstrip(b"\0").decode()
                vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<QQQQ", data, off + 24)
                self.segs.append((name, vmaddr, vmsize, fileoff, filesize))
                nsects = struct.unpack_from("<I", data, off + 64)[0]
                for s in range(nsects):
                    so = off + 72 + 80 * s
                    sect = data[so:so + 16].rstrip(b"\0")
                    seg = data[so + 16:so + 32].rstrip(b"\0")
                    addr, ssize = struct.unpack_from("<QQ", data, so + 32)
                    if seg == b"__TEXT" and sect == b"__text":
                        self.text = (addr, addr + ssize)
            off += size
        if self.text is None:
            raise SystemExit("no __TEXT,__text")

    def off(self, va):
        for _name, vmaddr, _vmsize, fileoff, filesize in self.segs:
            if vmaddr <= va < vmaddr + filesize:
                return fileoff + va - vmaddr
        return None

    def data_ranges(self):
        return [(fo, fo + fs, va) for name, va, _vs, fo, fs in self.segs if name.startswith("__DATA")]

    def u16(self, va):
        o = self.off(va)
        return None if o is None else struct.unpack_from("<H", self.data, o)[0]

    def u32(self, va):
        o = self.off(va)
        return None if o is None else struct.unpack_from("<I", self.data, o)[0]

    def ptr(self, va):
        o = self.off(va)
        return None if o is None or o + 8 > len(self.data) else struct.unpack_from("<Q", self.data, o)[0]

    def shortstr(self, va):
        o = self.off(va)
        if o is None or o >= len(self.data):
            return None
        n = self.data[o]
        s = self.data[o + 1:o + 1 + n]
        return s.decode() if n and IDENT.match(s) else None

    def is_code(self, va):
        return self.text[0] <= va < self.text[1]


def find_vmts(img):
    """Yield (vmt_va, class_name) for every plausible FPC VMT in the data segments."""
    data = img.data
    for start, end, va0 in img.data_ranges():
        start8 = (start + 7) & ~7
        for o in range(start8, end - 56, 8):
            size, neg = struct.unpack_from("<qq", data, o)
            if size <= 0 or size > (1 << 24) or neg != -size:
                continue
            va = va0 + (o - start)
            name = img.shortstr(img.ptr(va + 24) or 0)
            if name:
                yield va, name


def methods(img, vmt):
    table = img.ptr(vmt + 40)
    if not table:
        return
    count = img.u32(table)
    if count is None or count > 10000:
        return
    for i in range(count):
        rec = table + 4 + 16 * i
        name_ptr, code = img.ptr(rec), img.ptr(rec + 8)
        name = img.shortstr(name_ptr or 0)
        if not name or not img.is_code(code or -1):
            return  # not a real table; stop rather than emit garbage
        yield name, code, rec


def fields(img, vmt):
    table = img.ptr(vmt + 48)
    if not table:
        return
    count = img.u16(table)
    if count is None or count > 20000:
        return
    entry = table + 16
    for _ in range(count):
        offset = img.ptr(entry)
        name = img.shortstr(entry + 10)
        if offset is None or not name:
            return
        yield name, offset
        entry = (entry + 11 + len(name) + 7) & ~7


def fl_build(engine_path):
    plist = os.path.join(os.path.dirname(os.path.dirname(engine_path)), "Info.plist")
    try:
        with open(plist, "rb") as f:
            return plistlib.load(f).get("CFBundleVersion", "unknown")
    except OSError:
        return "unknown"


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("engine")
    ap.add_argument("-o", "--output", required=True)
    ap.add_argument("--fields")
    args = ap.parse_args(argv)

    raw = open(args.engine, "rb").read()
    header = f"# build={fl_build(args.engine)} sha256={hashlib.sha256(raw).hexdigest()}"
    img = Image(arm64_slice(raw))

    mrows, frows = [], []
    for vmt, cls in find_vmts(img):
        if LICENSING.search(cls):
            continue
        for name, code, rec in methods(img, vmt):
            if not LICENSING.search(name):
                mrows.append(f"{cls}\t{name}\t{code:#x}\t{rec:#x}")
        if args.fields:
            for name, offset in fields(img, vmt):
                if not LICENSING.search(name):
                    frows.append(f"{cls}\t{name}\t{offset:#x}")

    with open(args.output, "w") as f:
        f.write(header + "\n" + "\n".join(mrows) + "\n")
    if args.fields:
        with open(args.fields, "w") as f:
            f.write(header + "\n" + "\n".join(frows) + "\n")
    print(f"{len(mrows)} methods, {len(frows)} fields", file=sys.stderr)


if __name__ == "__main__":
    main()
