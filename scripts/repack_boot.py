#!/usr/bin/env python3
"""Repack an Android boot image (header v0/v1/v2) with a new kernel Image.

Keeps the stock ramdisk, second stage, recovery_dtbo and dtb, updates the boot
header (kernel_size, recovery_dtbo_offset) and, if the stock image carries the
unsigned AVB footer produced by avbtool (algorithm NONE, as in OnePlus OOS 12.1),
recomputes the "boot" hash descriptor digest and relocates the vbmeta block so
the result stays AVB self-consistent. Output is padded to the stock image size.

Usage:
  python3 scripts/repack_boot.py --stock boot_stock.img --image Image --out boot_new.img
"""
import argparse
import hashlib
import struct
import sys


def align(value, page):
    return (value + page - 1) // page * page


def parse_boot(data):
    if len(data) < 4096 or data[:8] != b"ANDROID!":
        raise SystemExit("not an Android boot image (bad magic)")

    (kernel_size, kernel_addr, ramdisk_size, ramdisk_addr,
     second_size, second_addr, tags_addr, page_size,
     header_version, os_version) = struct.unpack_from("<10I", data, 8)

    if page_size == 0 or page_size & (page_size - 1):
        raise SystemExit("unsupported page size: %d" % page_size)

    rec_size = rec_off = 0
    dtb_size = dtb_addr = 0
    header_size = 1632
    if header_version >= 1:
        rec_size, rec_off, header_size = struct.unpack_from("<IQI", data, 1632)
    if header_version >= 2:
        dtb_size, dtb_addr = struct.unpack_from("<IQ", data, 1648)

    k_off = page_size
    r_off = k_off + align(kernel_size, page_size)
    s_off = r_off + align(ramdisk_size, page_size)
    rec_off_calc = s_off + align(second_size, page_size)
    dtb_off = rec_off_calc + align(rec_size, page_size)
    data_end = dtb_off + align(dtb_size, page_size) if header_version >= 2 else rec_off_calc + align(rec_size, page_size)

    if header_version >= 1 and rec_off != rec_off_calc:
        raise SystemExit("recovery_dtbo_offset in header (%d) does not match layout (%d)" % (rec_off, rec_off_calc))
    if data_end > len(data):
        raise SystemExit("boot image is truncated (data_end %d > size %d)" % (data_end, len(data)))

    return {
        "kernel_size": kernel_size, "kernel_addr": kernel_addr,
        "ramdisk_size": ramdisk_size, "ramdisk_addr": ramdisk_addr,
        "second_size": second_size, "second_addr": second_addr,
        "tags_addr": tags_addr, "page_size": page_size,
        "header_version": header_version, "os_version": os_version,
        "header_size": header_size,
        "rec_size": rec_size, "rec_off": rec_off_calc,
        "dtb_size": dtb_size, "dtb_addr": dtb_addr,
        "k_off": k_off, "r_off": r_off, "s_off": s_off,
        "rec_off": rec_off_calc, "dtb_off": dtb_off, "data_end": data_end,
        "kernel": data[k_off:k_off + kernel_size],
        "ramdisk": data[r_off:r_off + ramdisk_size],
        "second": data[s_off:s_off + second_size],
        "recovery_dtbo": data[rec_off_calc:rec_off_calc + rec_size],
        "dtb": data[dtb_off:dtb_off + dtb_size],
    }


def parse_avb_footer(data):
    if len(data) < 64 or data[-64:-60] != b"AVBf":
        return None
    # AvbFooter: magic[4], version_major u32, version_minor u32,
    #            original_image_size u64, vbmeta_offset u64, vbmeta_size u64,
    #            reserved[28]  (all integers big-endian)
    ver_major, ver_minor, orig_size, vb_off, vb_size = struct.unpack_from(">IIQQQ", data, len(data) - 60)
    if vb_off + vb_size > len(data) or data[vb_off:vb_off + 4] != b"AVB0":
        raise SystemExit("AVB footer present but vbmeta block not found at %d" % vb_off)
    return {
        "ver_major": ver_major, "ver_minor": ver_minor, "orig_size": orig_size,
        "vb_off": vb_off, "vb_size": vb_size,
        "vbmeta": bytearray(data[vb_off:vb_off + vb_size]),
    }


def update_avb_hash(vbmeta, new_boot_data):
    """Update the 'boot' hash descriptor for an unsigned (algorithm NONE) vbmeta."""
    auth_size, aux_size = struct.unpack_from(">QQ", vbmeta, 12)
    algorithm = struct.unpack_from(">I", vbmeta, 28)[0]
    if algorithm != 0:
        raise SystemExit("AVB vbmeta is signed (algorithm_type=%d); cannot re-sign" % algorithm)

    pos = 256 + auth_size
    end = pos + aux_size
    updated = False
    while pos + 16 <= end:
        tag, num_bytes = struct.unpack_from(">QQ", vbmeta, pos)
        if tag == 2:  # AVB_DESCRIPTOR_TAG_HASH
            image_size = struct.unpack_from(">Q", vbmeta, pos + 16)[0]
            alg = bytes(vbmeta[pos + 24:pos + 56]).split(b"\0")[0]
            name_len, salt_len, digest_len, _flags = struct.unpack_from(">IIII", vbmeta, pos + 56)
            p = pos + 72 + 60
            name = bytes(vbmeta[p:p + name_len])
            p += name_len
            salt = bytes(vbmeta[p:p + salt_len])
            p += salt_len
            if name == b"boot" and alg == b"sha256":
                if digest_len != 32:
                    raise SystemExit("unexpected AVB digest length %d" % digest_len)
                struct.pack_into(">Q", vbmeta, pos + 16, len(new_boot_data))
                vbmeta[p:p + 32] = hashlib.sha256(salt + new_boot_data).digest()
                updated = True
        pos += 16 + num_bytes
    if not updated:
        raise SystemExit("AVB: no 'boot' sha256 hash descriptor found in vbmeta")
    return updated


def repack(stock_data, new_kernel, cmdline_append=None):
    hdr = parse_boot(stock_data)
    page = hdr["page_size"]
    stock_size = len(stock_data)

    new_header = bytearray(stock_data[:hdr["header_size"]])
    struct.pack_into("<I", new_header, 8, len(new_kernel))  # kernel_size

    if cmdline_append:
        raw = bytes(new_header[64:64 + 512])
        old_cmd = raw.split(b"\0", 1)[0]
        add = cmdline_append.encode("ascii")
        if old_cmd:
            new_cmd = old_cmd + b" " + add
        else:
            new_cmd = add
        if len(new_cmd) >= 512:
            raise SystemExit("cmdline too long (%d >= 512)" % len(new_cmd))
        new_header[64:64 + 512] = new_cmd + b"\0" * (512 - len(new_cmd))

    kernel_pad = align(len(new_kernel), page)
    ramdisk_pad = align(hdr["ramdisk_size"], page)
    second_pad = align(hdr["second_size"], page)
    rec_pad = align(hdr["rec_size"], page)
    dtb_pad = align(hdr["dtb_size"], page)

    k_off = page
    r_off = k_off + kernel_pad
    s_off = r_off + ramdisk_pad
    rec_off = s_off + second_pad
    dtb_off = rec_off + rec_pad

    if hdr["header_version"] >= 1:
        struct.pack_into("<Q", new_header, 1636, rec_off)  # recovery_dtbo_offset

    def pad(data, size):
        return data + b"\0" * (size - len(data))

    new_data = bytearray()
    new_data += pad(bytes(new_header), page)
    new_data += pad(new_kernel, kernel_pad)
    new_data += pad(hdr["ramdisk"], ramdisk_pad)
    if hdr["second_size"]:
        new_data += pad(hdr["second"], second_pad)
    if hdr["rec_size"]:
        new_data += pad(hdr["recovery_dtbo"], rec_pad)
    if hdr["header_version"] >= 2 and hdr["dtb_size"]:
        new_data += pad(hdr["dtb"], dtb_pad)
    new_data_end = len(new_data)

    avb = parse_avb_footer(stock_data)
    out = bytearray(new_data)
    if avb:
        vbmeta = avb["vbmeta"]
        update_avb_hash(vbmeta, bytes(new_data))
        if new_data_end + len(vbmeta) > stock_size - 64:
            raise SystemExit("repacked image does not fit into the stock image size")
        out += vbmeta
        out += b"\0" * (stock_size - 64 - len(out))
        footer = bytearray(stock_data[-64:])
        struct.pack_into(">IIQQQ", footer, 4, avb["ver_major"], avb["ver_minor"],
                         new_data_end, new_data_end, len(vbmeta))
        out += footer
    else:
        if new_data_end > stock_size:
            raise SystemExit("repacked image is larger than the stock image")
        out += b"\0" * (stock_size - len(out))

    info = {
        "kernel_size": len(new_kernel), "ramdisk_size": hdr["ramdisk_size"],
        "recovery_dtbo_size": hdr["rec_size"], "dtb_size": hdr["dtb_size"],
        "kernel_offset": k_off, "ramdisk_offset": r_off,
        "recovery_dtbo_offset": rec_off, "dtb_offset": dtb_off,
        "data_end": new_data_end, "avb": bool(avb), "size": len(out),
    }
    return bytes(out), info


def verify(stock_data, out_data, new_kernel):
    old = parse_boot(stock_data)
    new = parse_boot(out_data)
    problems = []

    if new["kernel"] != new_kernel:
        problems.append("kernel bytes in output differ from the input Image")
    if new["ramdisk"] != old["ramdisk"]:
        problems.append("ramdisk changed")
    if new["second"] != old["second"]:
        problems.append("second stage changed")
    if new["recovery_dtbo"] != old["recovery_dtbo"]:
        problems.append("recovery_dtbo changed")
    if new["dtb"] != old["dtb"]:
        problems.append("dtb changed")
    if len(out_data) != len(stock_data):
        problems.append("output size %d != stock size %d" % (len(out_data), len(stock_data)))

    avb = parse_avb_footer(out_data)
    if avb:
        vb = avb["vbmeta"]
        auth_size, aux_size = struct.unpack_from(">QQ", vb, 12)
        pos = 256 + auth_size
        end = pos + aux_size
        found = False
        while pos + 16 <= end:
            tag, num = struct.unpack_from(">QQ", vb, pos)
            if tag == 2:
                image_size = struct.unpack_from(">Q", vb, pos + 16)[0]
                name_len, salt_len, digest_len, _ = struct.unpack_from(">IIII", vb, pos + 56)
                p = pos + 72 + 60
                name = bytes(vb[p:p + name_len]); p += name_len
                salt = bytes(vb[p:p + salt_len]); p += salt_len
                digest = bytes(vb[p:p + digest_len])
                if name == b"boot":
                    found = True
                    if image_size != new["data_end"]:
                        problems.append("AVB image_size %d != data_end %d" % (image_size, new["data_end"]))
                    if avb["orig_size"] != new["data_end"] or avb["vb_off"] != new["data_end"]:
                        problems.append("AVB footer offsets do not match data_end")
                    calc = hashlib.sha256(salt + out_data[:image_size]).digest()
                    if calc != digest:
                        problems.append("AVB boot hash digest mismatch")
            pos += 16 + num
        if not found:
            problems.append("AVB boot hash descriptor not found")

    if problems:
        raise SystemExit("verification FAILED:\n  - " + "\n  - ".join(problems))
    return new


def main():
    ap = argparse.ArgumentParser(description="Repack Android boot.img with a new kernel Image")
    ap.add_argument("--stock", required=True, help="stock boot.img")
    ap.add_argument("--image", required=True, help="new raw kernel Image (arch/arm64/boot/Image)")
    ap.add_argument("--out", required=True, help="output boot.img")
    ap.add_argument("--cmdline-append", default=None,
                    help="text appended to the boot header cmdline (space-separated)")
    args = ap.parse_args()

    stock_data = open(args.stock, "rb").read()
    new_kernel = open(args.image, "rb").read()
    out_data, info = repack(stock_data, new_kernel, args.cmdline_append)
    verify(stock_data, out_data, new_kernel)
    open(args.out, "wb").write(out_data)

    print("OK: %s" % args.out)
    for key in ("size", "kernel_size", "ramdisk_size", "recovery_dtbo_size", "dtb_size",
                "kernel_offset", "ramdisk_offset", "recovery_dtbo_offset", "dtb_offset",
                "data_end", "avb"):
        print("  %-22s %s" % (key + ":", info[key]))
    print("  sha256:                %s" % hashlib.sha256(out_data).hexdigest())


if __name__ == "__main__":
    main()
