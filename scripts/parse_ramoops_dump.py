#!/usr/bin/env python3
"""Parse a raw ramoops dump (e.g. /data/local/tmp/ramoops_prev.bin produced by
the DIAG-ONLY kernel driver from patches/4.14/0005-diag-ramoops-dump.patch).

The raw image is the 4 MiB ramoops reserved memory (guacamole:
0xa9800000 + 0x400000) snapshotted by the diag kernel at core_initcall, before
the ramoops driver zaps anything. Layout of every zone (fs/pstore/ram_core.c):

    struct persistent_ram_buffer {
        uint32_t sig;    /* PERSISTENT_RAM_SIG = 0x43474244 ("DBGC") */
        int32_t  start;  /* next write position */
        int32_t  size;   /* valid bytes (<= buffer_size) */
        uint8_t  data[0];
    };

Valid payload = data[start:size] + data[0:start] (see
persistent_ram_save_old()).  The dmesg (oops/panic) record payload starts with
"====<sec>.<usec>-C\\n" (zlib, windowBits=12) or "-D\\n" (plain); the console
zone holds the raw console ring.

Usage:
    python parse_ramoops_dump.py ramoops_prev.bin [-o out_prefix]
"""

import argparse
import re
import struct
import sys
import zlib

SIG = 0x43474244
HDR_RE = re.compile(rb"====(\d+)\.(\d+)-([CD])\n")
PRINTABLE_RE = re.compile(rb"[\x09\x0a\x0d\x20-\x7e]")


def printable_ratio(b):
    if not b:
        return 0.0
    return len(PRINTABLE_RE.findall(b)) / float(len(b))


def find_zones(raw):
    zones = []
    for off in range(0, len(raw) - 12, 0x1000):
        if struct.unpack_from("<I", raw, off)[0] != SIG:
            continue
        start, size = struct.unpack_from("<ii", raw, off + 4)
        if start < 0 or size < 0 or start > 0x1000000 or size > 0x1000000:
            continue
        zones.append((off, start, size))
    return zones


def zone_payload(raw, off, start, size, next_off):
    zone_size = (next_off if next_off else len(raw)) - off
    buffer_size = zone_size - 12
    if size == 0 or size > buffer_size or start > buffer_size:
        return None, buffer_size
    data = raw[off + 12:off + 12 + buffer_size]
    payload = data[start:size] + data[0:start]
    if len(payload) != size:
        payload = data[0:size]
    return payload, buffer_size


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dump")
    ap.add_argument("-o", "--out-prefix", default=None,
                    help="write decoded records to <prefix>.dmesg.txt / .console.txt")
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args()

    raw = open(args.dump, "rb").read()
    print("dump size: %d bytes (0x%x)" % (len(raw), len(raw)))
    zones = find_zones(raw)
    if not zones:
        print("no persistent_ram zone headers found")
        return 1

    for i, (off, start, size) in enumerate(zones):
        next_off = zones[i + 1][0] if i + 1 < len(zones) else None
        payload, buffer_size = zone_payload(raw, off, start, size, next_off)
        desc = "zone @0x%06x start=0x%x size=0x%x (buffer=0x%x)" % (
            off, start, size, buffer_size)
        if payload is None:
            print(desc + " -> empty/invalid")
            continue
        print(desc + " -> %d bytes" % len(payload))

        m = HDR_RE.match(payload)
        if m:
            sec, usec, kind = int(m.group(1)), int(m.group(2)), m.group(3)
            body = payload[m.end():]
            if kind == b"C":
                for wbits in (15, -15):
                    try:
                        body = zlib.decompress(body, wbits)
                        break
                    except zlib.error:
                        continue
                else:
                    print("  !! zlib decompress failed (header %s, %d bytes)"
                          % (m.group(0).strip(), len(payload) - m.end()))
            text = body
            print("  dmesg record: time=%d.%06d compressed=%s, %d bytes text"
                  % (sec, usec, kind == b"C", len(text)))
            if args.out_prefix:
                path = args.out_prefix + ".dmesg.txt"
                open(path, "wb").write(text)
                print("  written: " + path)
            if not args.quiet:
                lines = text.decode("utf-8", "replace").splitlines()
                print("  --- first 15 lines ---")
                for ln in lines[:15]:
                    print("  | " + ln)
                print("  --- last 40 lines ---")
                for ln in lines[-40:]:
                    print("  | " + ln)
        elif printable_ratio(payload) > 0.85:
            # console ring (or similar raw text)
            text = payload
            print("  text payload (%d bytes, printable %.2f)"
                  % (len(text), printable_ratio(text)))
            if args.out_prefix:
                path = args.out_prefix + ".console.txt"
                open(path, "wb").write(text)
                print("  written: " + path)
            if not args.quiet:
                lines = text.decode("utf-8", "replace").splitlines()
                print("  --- last 40 lines ---")
                for ln in lines[-40:]:
                    print("  | " + ln)
        else:
            print("  binary payload (pmsg/ftrace/...): first bytes %r"
                  % payload[:16])
    return 0


if __name__ == "__main__":
    sys.exit(main())
