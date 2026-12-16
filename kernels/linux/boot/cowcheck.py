#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""cowcheck.py COW [COPY]: check the bitmap of a UML COW file (version 3) against its data.

Each allocated (SEEK_DATA), non-zero 4 KiB block of the data area must have
its 8 sector bits set in the bitmap on disk: the next boot reads a sector
with a clear bit from the backing file (GitHub #45). The check cannot see a
block that holds zeros or a hole.

With COPY, a copy of the backing file, it also writes each sector that is set
in the bitmap into COPY: COPY is then the disk that the next boot sees.

Output: the header fields, then "blocks=N bad=M". Exit codes: 0 no bad
block, 1 bad blocks, 2 not a COW file of version 3, 64 usage.
"""
import os
import struct
import sys

MAGIC = 0x4F4F4F4D  # "OOOM"
HDR_LEN = 4128  # struct cow_header_v3 (packed, big-endian)
BLOCK = 4096


def round_up(n, a):
    return (n + a - 1) // a * a


def main():
    if len(sys.argv) not in (2, 3):
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        return 64
    fd = os.open(sys.argv[1], os.O_RDONLY)
    hdr = os.pread(fd, HDR_LEN, 0)
    if len(hdr) < HDR_LEN:
        print("cowcheck: the file is shorter than a COW header", file=sys.stderr)
        return 2
    magic, version = struct.unpack(">II", hdr[:8])
    if magic != MAGIC or version != 3:
        print(f"cowcheck: magic {magic:#x} version {version}: not a COW file of version 3", file=sys.stderr)
        return 2
    # magic, version, mtime (u32), size (u64), sectorsize, alignment,
    # cow_format (u32 each), backing_file[4096].
    mtime, size, sectorsize, align, _fmt = struct.unpack(">IQIII", hdr[8:32])
    backing = hdr[32:HDR_LEN].split(b"\0", 1)[0].decode(errors="replace")
    sectors = (size + sectorsize - 1) // sectorsize
    bm_len = (sectors + 7) // 8
    bm_off = round_up(HDR_LEN, align)
    data_off = round_up(bm_off + bm_len, align)
    per_block = BLOCK // sectorsize
    print(f"backing={backing} size={size} mtime={mtime} sectorsize={sectorsize} "
          f"align={align} bitmap@{bm_off} data@{data_off}")
    bm = os.pread(fd, bm_len, bm_off)
    end = os.fstat(fd).st_size
    blocks = bad = 0
    off = data_off
    while off < end:
        try:
            d = os.lseek(fd, off, os.SEEK_DATA)
        except OSError:
            break
        h = os.lseek(fd, d, os.SEEK_HOLE)
        p = data_off + (d - data_off) // BLOCK * BLOCK
        while p < h:
            first = (p - data_off) // sectorsize
            if first < sectors:
                blocks += 1
                bits = all(bm[(first + i) // 8] >> ((first + i) % 8) & 1
                           for i in range(min(per_block, sectors - first)))
                if not bits and any(os.pread(fd, BLOCK, p)):
                    bad += 1
            p += BLOCK
        off = h
    if len(sys.argv) == 3:
        out = os.open(sys.argv[2], os.O_WRONLY)
        for s in range(sectors):
            if bm[s // 8] >> (s % 8) & 1:
                n = min(sectorsize, size - s * sectorsize)
                # A sector past the end of the file is a hole: zeros.
                os.pwrite(out, os.pread(fd, n, data_off + s * sectorsize).ljust(n, b"\0"), s * sectorsize)
        os.close(out)
    print(f"blocks={blocks} bad={bad}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
