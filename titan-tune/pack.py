#!/usr/bin/env python3
"""Packaging helpers for TitanTune (pure stdlib).

Usage:
  pack.py apk <base.apk> <classes.dex> <lib.so> <out.apk>
  pack.py module <staging_dir> <out.zip>
"""
import os
import stat
import sys
import zipfile


def pack_apk(base_apk, dex_path, so_path, out_apk):
    with zipfile.ZipFile(base_apk, "r") as zin:
        names = set(zin.namelist())
        with zipfile.ZipFile(out_apk, "w", zipfile.ZIP_DEFLATED) as zout:
            for item in zin.infolist():
                if item.filename in ("classes.dex",) or item.filename.startswith("lib/"):
                    continue
                data = zin.read(item.filename)
                zout.writestr(item, data)
            if "classes.dex" not in names:
                zout.write(dex_path, "classes.dex")
            zout.write(so_path, "lib/arm64-v8a/libtitan_tune.so")
    print("packed apk:", out_apk)


def pack_module(staging_dir, out_zip):
    base = os.path.abspath(staging_dir)
    entries = []
    for root, _dirs, files in os.walk(base):
        for f in files:
            full = os.path.join(root, f)
            rel = os.path.relpath(full, base).replace("\\", "/")
            entries.append((full, rel))
    entries.sort(key=lambda x: x[1])
    with zipfile.ZipFile(out_zip, "w", zipfile.ZIP_DEFLATED) as z:
        for full, rel in entries:
            mode = 0o644
            if rel.endswith(".sh") or rel.startswith("bin/"):
                mode = 0o755
            zi = zipfile.ZipInfo(rel)
            zi.create_system = 3  # Unix
            zi.external_attr = (stat.S_IFREG | mode) << 16
            zi.compress_type = zipfile.ZIP_DEFLATED
            with open(full, "rb") as fh:
                z.writestr(zi, fh.read())
    print("packed module:", out_zip, len(entries), "files")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    cmd = sys.argv[1]
    if cmd == "apk":
        pack_apk(*sys.argv[2:6])
    elif cmd == "module":
        pack_module(*sys.argv[2:4])
    else:
        print("unknown command", cmd)
        sys.exit(2)
