#!/usr/bin/env python3
"""bundle-manifest.py — rewrites bundle.manifest for another opkg architecture (run by
build/make-bundle-manifest.sh, inside the CI container).

Same packages as the current manifest (name = file name up to the first "_", feed = directory, optional
third column kept), with the file name and sha256 taken from the OpenWrt Packages indexes of the new
architecture. The indexes must have been checked with usign beforehand (done by the caller).
Usage: bundle-manifest.py --arch mipsel_24kc --indexes <dir with Packages.<feed>> --manifest <file>
"""
import argparse
import os
import sys

ap = argparse.ArgumentParser()
ap.add_argument("--arch", required=True)
ap.add_argument("--indexes", required=True)
ap.add_argument("--manifest", required=True)
a = ap.parse_args()


def index(feed):
    pkgs, cur = {}, {}
    with open(os.path.join(a.indexes, "Packages." + feed), encoding="utf-8") as fh:
        for line in fh.read().splitlines() + [""]:
            if not line.strip():
                if "Package" in cur:
                    pkgs[cur["Package"]] = cur
                cur = {}
            elif not line.startswith(" ") and ": " in line:
                k, v = line.split(": ", 1)
                cur[k] = v
    return pkgs


idx = {}
out, missing = [], []
for line in open(a.manifest, encoding="utf-8").read().splitlines():
    if line.startswith("#") or not line.strip():
        # comments: the architecture named in the header follows the new one
        out.append(line.replace("mips_24kc", a.arch) if "mipsel_24kc" not in line else line)
        continue
    f = line.split()
    feed, base = f[1].split("/", 1)
    name = base.split("_", 1)[0]
    idx.setdefault(feed, index(feed))
    p = idx[feed].get(name)
    if not p or not p.get("SHA256sum") or not p.get("Filename"):
        missing.append(f"{feed}/{name}")
        continue
    out.append(" ".join([p["SHA256sum"], f"{feed}/{p['Filename']}"] + f[2:]))
if missing:
    sys.exit("missing from the indexes: " + " ".join(missing))
open(a.manifest, "w", encoding="utf-8", newline="\n").write("\n".join(out) + "\n")
print(f"{len([l for l in out if l and not l.startswith('#')])} packages written for {a.arch}")
