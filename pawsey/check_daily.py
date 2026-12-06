#!/usr/bin/env python3
"""Check daily files: every tile present and readable, every value within
the reducer's plausible range.

    check_daily.py DAILY_DIR PUBLIC_DAILY_URL DATE...

e.g. (from the repo root, after source pawsey/config.sh)
    $RUN python3 pawsey/check_daily.py "$WORK/daily" "$PUBLIC/daily" 2000-02-26

Each day's files are looked for under DAILY_DIR (written, not yet moved
to the bucket), then at PUBLIC_DAILY_URL; final (era5) before
preliminary (era5t). One line per file: OK, BAD (unreadable, a tile
missing, or values out of range) or MISSING. Exits 1 if any is BAD or
MISSING. For days whose files may have been mangled, such as by two
reduce runs at once (which reduce.sh's lock now prevents).
"""
import datetime as dt
import math
import os
import sys

from osgeo import gdal

from reduce_days import PLAUSIBLE, VARS, rel_path


def find(loc, pub, var, day):
    for status in ("era5", "era5t"):
        rel = rel_path(var, day, status)
        if os.path.exists(os.path.join(loc, rel)):
            return os.path.join(loc, rel)
        if gdal.VSIStatL(f"/vsicurl/{pub}/{rel}") is not None:
            return f"/vsicurl/{pub}/{rel}"
    return None


def check(f):
    ds = gdal.Open(f)
    b = ds.GetRasterBand(1)
    bx, by = b.GetBlockSize()
    nx, ny = math.ceil(ds.RasterXSize / bx), math.ceil(ds.RasterYSize / by)
    empty = sum(not int(b.GetMetadataItem(f"BLOCK_SIZE_{i}_{j}", "TIFF") or 0)
                for i in range(nx) for j in range(ny))
    lo, hi = b.ComputeRasterMinMax(False)
    rng = f"{lo:.1f} .. {hi:.1f} degC"
    if empty:
        return False, f"{empty} of {nx * ny} tiles missing; {rng}"
    if lo < PLAUSIBLE[0] or hi > PLAUSIBLE[1]:
        return False, f"out of range: {rng}"
    return True, rng


def main():
    loc, pub, days = sys.argv[1], sys.argv[2].rstrip("/"), sys.argv[3:]
    gdal.UseExceptions()
    gdal.SetConfigOption("GDAL_DISABLE_READDIR_ON_OPEN", "EMPTY_DIR")
    gdal.SetConfigOption("GDAL_PAM_ENABLED", "NO")
    nbad = 0
    for d in days:
        day = dt.date.fromisoformat(d)
        for var in VARS:
            f = find(loc, pub, var, day)
            if f is None:
                print(f"{d} {var} MISSING", flush=True)
                nbad += 1
                continue
            try:
                ok, msg = check(f)
            except Exception as e:
                ok, msg = False, str(e).splitlines()[0][:100]
            print(f"{d} {var} {'OK ' if ok else 'BAD'} {msg}  {f}", flush=True)
            nbad += not ok
    return 1 if nbad else 0


if __name__ == "__main__":
    sys.exit(main())
