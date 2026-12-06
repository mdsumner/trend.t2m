#!/usr/bin/env python3
"""ERA5 hourly -> daily fields: one COG per (variable, UTC day).

Reads ARCO-ERA5 (Google Cloud, anonymous HTTPS) with GDAL's Zarr driver
and numpy only; no xarray, zarr or gcsfs.

  t2m   mean of hourly 2m_temperature at 00..23 UTC (Climate Pulse's
        daily mean)
  tmax  max of the same 24 hourly values
  tmin  min of the same 24 hourly values

All three come from the hourly ANALYSED 2 m temperature, as ECMWF
recommends for daily extremes. ERA5's "maximum/minimum 2 m temperature
since previous post-processing" (mx2t, mn2t) are forecast fields: the
forecast's cold bias puts the analysed hourly value above the forecast
maximum (or below the minimum) at 15-40% of pixels in any hour (checked
2026-08-30), so they do not bound the field the mean is made of. Hourly
sampling misses sub-hourly peaks; within this record tmin <= t2m <= tmax
always holds.

Values are degC (K - 273.15 in float64, stored float32) on the native
ERA5 grid: 1440 x 721, pixel centres lon 0..359.75 and lat 90..-90, so
the extent is -0.125..359.875, -90.125..90.125 (EPSG:4326).

Status: a day is "era5" when its hours are final ERA5 (the store's
valid_time_stop), otherwise "era5t" (preliminary). The status is in the
file name, so when a day turns final its grist catalog row changes and
grist recomputes that date (plan_dates' provenance rule).

    reduce_days.py OUT START END [--workers N] [--have LISTING]

OUT/<var>/<YYYY>/<var>_<YYYY-MM-DD>_<status>.tif. END is clipped to the
last day the store covers (valid_time_stop_era5t; both stop dates are
inclusive to 23 UTC, checked 2026-12-05). A day is skipped when its
files exist under OUT or are named in LISTING (paths relative to OUT,
e.g. rclone lsf -R of the bucket). When a final day replaces preliminary
files, their paths are appended to OUT/superseded.txt for the publish
step to delete from the bucket. Failures write nothing; rerun to
continue.

Every hour read must be complete and finite (an hour the store has not
filled yet reads as NaN), and every value within PLAUSIBLE degC.
"""
import argparse
import datetime as dt
import json
import os
import sys
import time
import urllib.request
from multiprocessing import Pool

import numpy as np
from osgeo import gdal, osr

STORE = ("https://storage.googleapis.com/gcp-public-data-arco-era5/ar/"
         "full_37-1h-0p25deg-chunk-1.zarr-v3")
EPOCH = dt.datetime(1900, 1, 1)
T2M = "2m_temperature"
VARS = ("t2m", "tmax", "tmin")
NX, NY = 1440, 721
GT = (-0.125, 0.25, 0.0, 90.125, 0.0, -0.25)
K0 = 273.15
## Earth's 2 m air temperature records are about -89 and +57 degC
PLAUSIBLE = (-100.0, 70.0)
GDAL_CONFIG = {
    "GDAL_DISABLE_READDIR_ON_OPEN": "EMPTY_DIR",
    "GDAL_PAM_ENABLED": "NO",
    "GDAL_CACHEMAX": "64",
    "GDAL_HTTP_CONNECTTIMEOUT": "30",
    "GDAL_HTTP_TIMEOUT": "120",
    "GDAL_HTTP_MAX_RETRY": "5",
    "GDAL_HTTP_RETRY_DELAY": "5",
}


def store_attrs():
    with urllib.request.urlopen(STORE + "/.zattrs", timeout=60) as r:
        return json.load(r)


def hour_index(day, hour):
    t = dt.datetime.combine(day, dt.time()) + dt.timedelta(hours=hour)
    return int((t - EPOCH).total_seconds() // 3600)


def rel_path(var, day, status):
    return f"{var}/{day.year:04d}/{var}_{day.isoformat()}_{status}.tif"


_root = None


def root():
    global _root
    if _root is None:
        gdal.UseExceptions()
        for k, v in GDAL_CONFIG.items():
            gdal.SetConfigOption(k, v)
        ds = gdal.OpenEx(f'ZARR:"/vsicurl/{STORE}"', gdal.OF_MULTIDIM_RASTER)
        _root = (ds, ds.GetRootGroup())
    return _root[1]


def read_hour(arr, i):
    x = arr.GetView(f"[{i},:,:]").ReadAsArray()
    if x.shape != (NY, NX) or not np.isfinite(x).all():
        raise RuntimeError(f"{arr.GetName()} hour {i}: missing or partial field")
    return x.astype(np.float64)


def write_cog(path, x, tags):
    """Write under a temporary name of this process's own, read it back,
    and only then give it its real name. A reader (or rclone) never sees
    a partial file, and two writers of one day (two reduce runs at once,
    which reduce.sh's lock prevents) never write into the same file."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    v = (x - K0).astype(np.float32)
    mem = gdal.GetDriverByName("MEM").Create("", NX, NY, 1, gdal.GDT_Float32)
    mem.SetGeoTransform(GT)
    srs = osr.SpatialReference()
    srs.ImportFromEPSG(4326)
    mem.SetProjection(srs.ExportToWkt())
    mem.SetMetadata(tags)
    b = mem.GetRasterBand(1)
    b.WriteArray(v)
    b.SetUnitType("degC")
    tmp = f"{path}.{os.getpid()}.tmp"
    try:
        gdal.GetDriverByName("COG").CreateCopy(
            tmp, mem, options=["COMPRESS=DEFLATE", "PREDICTOR=3",
                               "BLOCKSIZE=512", "OVERVIEWS=NONE"]).Close()
        if not np.array_equal(gdal.Open(tmp).ReadAsArray(), v):
            raise RuntimeError(f"{os.path.basename(path)} does not read back as written")
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.remove(tmp)


def reduce_day(job):
    """One UTC day -> three COGs. Returns (day, status, message)."""
    day, status, out, updated = job
    t0 = time.time()
    try:
        rg = root()
        i0 = hour_index(day, 0)
        tc = rg.OpenMDArray("time").GetView(f"[{i0}:{i0 + 24}]").ReadAsArray()
        if not np.array_equal(tc, np.arange(i0, i0 + 24)):
            raise RuntimeError(f"time axis is not hourly from 1900 at {day}")
        a_t = rg.OpenMDArray(T2M)
        mean = np.zeros((NY, NX))
        mx = np.full((NY, NX), -np.inf)
        mn = np.full((NY, NX), np.inf)
        for h in range(24):
            x = read_hour(a_t, i0 + h)
            mean += x
            np.maximum(mx, x, out=mx)
            np.minimum(mn, x, out=mn)
        mean /= 24.0
        lo, hi = mn.min() - K0, mx.max() - K0
        if lo < PLAUSIBLE[0] or hi > PLAUSIBLE[1]:
            raise RuntimeError(f"implausible values {lo:.1f} .. {hi:.1f} degC")
        common = {"source": "ERA5 hourly 2m_temperature, ARCO-ERA5 " + STORE,
                  "era5_status": status, "date": day.isoformat(),
                  "day": "00..23 UTC", "arco_last_updated": updated,
                  "credit": "Contains modified Copernicus Climate Change "
                            "Service information (ERA5, Hersbach et al. 2020)"}
        defs = {"t2m": (mean, "mean"), "tmax": (mx, "max"), "tmin": (mn, "min")}
        for var, (x, how) in defs.items():
            write_cog(os.path.join(out, rel_path(var, day, status)), x,
                      dict(common, variable=var,
                           reduction=f"{how} of 24 hourly values"))
        return day, status, f"ok {time.time() - t0:.0f}s; {lo:.1f} .. {hi:.1f} degC"
    except Exception as e:  # reported, never fatal: rerun to continue
        return day, status, f"FAIL {e}"


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("out")
    p.add_argument("start", type=dt.date.fromisoformat)
    p.add_argument("end", type=dt.date.fromisoformat)
    p.add_argument("--workers", type=int, default=1)
    p.add_argument("--have", help="listing of files already published "
                   "(paths relative to OUT)")
    a = p.parse_args()

    at = store_attrs()
    stop_t = dt.date.fromisoformat(at["valid_time_stop_era5t"])
    stop_f = dt.date.fromisoformat(at["valid_time_stop"])
    last = min(a.end, stop_t)
    print(f"ARCO-ERA5 updated {at['last_updated']}: final to {stop_f}, "
          f"ERA5T to {stop_t}; days {a.start} .. {last}", flush=True)

    have = set()
    if a.have:
        with open(a.have) as f:
            have = {ln.strip() for ln in f if ln.strip()}

    def exists(rel):
        return rel in have or os.path.exists(os.path.join(a.out, rel))

    jobs, superseded = [], []
    day = a.start
    while day <= last:
        status = "era5" if day <= stop_f else "era5t"
        done = [all(exists(rel_path(v, day, s)) for v in VARS)
                for s in ("era5", status)]
        if not any(done):
            jobs.append((day, status, a.out, at["last_updated"]))
        day += dt.timedelta(days=1)
    print(f"{len(jobs)} days to do, {a.workers} workers", flush=True)

    nfail = 0
    if jobs:
        with Pool(min(a.workers, len(jobs))) as pool:
            for day, status, msg in pool.imap_unordered(reduce_day, jobs):
                print(f"{day} {status} {msg}", flush=True)
                if msg.startswith("FAIL"):
                    nfail += 1
                elif status == "era5":
                    for v in VARS:
                        rel = rel_path(v, day, "era5t")
                        if exists(rel):
                            superseded.append(rel)
                            local = os.path.join(a.out, rel)
                            if os.path.exists(local):
                                os.remove(local)
    if superseded:
        with open(os.path.join(a.out, "superseded.txt"), "a") as f:
            f.write("".join(s + "\n" for s in superseded))
    print(f"done: {len(jobs) - nfail} written, {nfail} failed, "
          f"{len(superseded)} preliminary files superseded", flush=True)
    return 1 if nfail else 0


if __name__ == "__main__":
    sys.exit(main())
