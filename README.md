# trend.t2m

Part of the [trend family](https://australianantarcticdivision.github.io/trend/)
of climate records: daily near-surface (2 m) air temperature from ERA5,
summed onto S2 level-5 cells by [grist](https://github.com/hypertidy/grist)
as exact, mergeable statistics (`n`, `sumw`, `sumwx`, `sumwx2` per cell
and day). Any region is a cell selection, and any mean, variance or
rollup is arithmetic on the sums.

## Sources

Three grist sources on one grid, never pooled:

| source | daily value (UTC day) |
|---|---|
| `era5-t2m` | mean of the 24 hourly 2 m temperatures, 00..23 UTC |
| `era5-tmax` | max of the same 24 hourly values |
| `era5-tmin` | min of the same 24 hourly values |

All three come from ERA5's hourly *analysed* 2 m temperature
(`2m_temperature`), read from
[ARCO-ERA5](https://github.com/google-research/arco-era5) on Google Cloud.
The mean is the definition Copernicus uses for its daily global
temperature ([Climate Pulse](https://pulse.climate.copernicus.eu/)), and
the record is checked against it (below). ERA5's forecast fields
"maximum/minimum 2 m temperature since previous post-processing" are
not used. Because of the forecast's cold bias, the analysed hourly value
lies outside them at 15-40% of pixels in any hour, and ECMWF recommends
building daily extremes from the hourly analysed values. Hourly
sampling misses sub-hourly peaks; within the record `tmin <= t2m <= tmax`
always holds.

The record starts in 1979 (the satellite era) and can be extended to
1940 by lowering `START`. ERA5T (preliminary) days arrive about 6 days
behind real time and are replaced when final ERA5 arrives (about 3
months later), and grist then recomputes the day.

## Pipeline: what runs where

| where | what |
|---|---|
| Google Cloud, `gcp-public-data-arco-era5` (us-central1; read only, anonymous HTTPS) | input: ERA5 hourly Zarr, one global hour per chunk (~1.9 MB) |
| Setonix, `pawsey1362` (Slurm, scrontab via the hub's `tools/scron`) | every step below, in `gdal-r-python-extras_2026-10-25.sif` |
| Setonix scratch, `WORK` | working copies: staging, catalogs, mapping, sums, logs |
| Acacia, `aad-derived/trend-t2m/` (public read) | home of the daily files (`daily/`), sums, mapping, catalogs, manifest |
| GitHub, Pages | this code and the site (`docs/`, https://mdsumner.github.io/trend.t2m/) |

1. **Reduce** (`pawsey/reduce.sh` -> `pawsey/reduce_days.py`). Python 3,
   GDAL (Zarr driver with Blosc, `/vsicurl/`, COG driver) and numpy.
   Reads 24 hourly fields per UTC day and writes three COGs (degC,
   float32, DEFLATE) to
   `daily/<var>/<YYYY>/<var>_<date>_<era5|era5t>.tif` on the native ERA5
   grid (1440 x 721, lon 0..359.75, lat 90..-90). The status in the
   name means a day that turns final gets a new catalog row, and grist
   recomputes it. The files are moved to Acacia (`rclone`), and
   superseded preliminary files are deleted there.
2. **Catalog** (`pawsey/catalog.sh` -> `pawsey/catalog.R`). Lists the
   bucket and writes grist's classic catalog per variable
   (`catalog-<var>.parquet`: date, dsn, band). The dsn is
   `/vsicurl/https://projects.pawsey.org.au/aad-derived/trend-t2m/daily/...`.
   It is the sums' provenance, so keep it stable.
3. **Sum** (`pawsey/grist_run.R`). R with grist (main, in its own library
   `$MYSOFTWARE/r-lib-trend-t2m`), arrow, s2, vapour, vaster, dplyr and
   mirai. `pawsey/setup.sh` installs grist from GitHub's source archive
   (`GRIST_REF=owner/repo@ref` pins it), so no GitHub token is needed. Uses trend.sst's level-5 registry and cos-latitude weights; the
   pole rows weigh ~0, as in Copernicus's own means.
4. **Publish** (`pawsey/backfill.sh`). Sums, mapping, catalogs and
   `manifest.json` go to Acacia; then the whole record is checked against
   Climate Pulse.
5. **Site** (`pawsey/site.sh` -> `pawsey/export_site.R`). R with
   arrow, dplyr, s2, jsonlite and lubridate; no GDAL. Reads the sums and
   catalogs in `WORK` and writes `docs/data/` in the trend kit's data
   contract (status, daily regional series, per-cell metrics, monthly
   means), which `site.sh` commits and pushes. The pages are the
   family's shared kit (`docs/kit/`, synced from
   [AustralianAntarcticDivision/trend](https://github.com/AustralianAntarcticDivision/trend)
   with `tools/kit-sync`; the record's settings are its `t2m` entry in
   `kit/records.js`), plus `docs/site.js` and a method page.

Shared settings are in `pawsey/config.sh`. `LOCAL=1 WORK=...` runs the
same steps on a workstation, without modules or a container.

## Oracle

`grist_run.R oracle DATE...` sums each date and requires that:

- the grist global mean equals a direct read of the same daily file
  (< 1e-6 degC)
- the t2m global mean equals Climate Pulse to its 3 decimals

It also draws `oracle-era5-<var>-<date>.png` (cell means on a map) to
LOOK at. On 2026-11-20 a direct read of the hourly store gave 14.440
degC, which is Climate Pulse's value.

## Setonix: first run

    git clone https://github.com/mdsumner/trend.t2m.git $MYSOFTWARE/trend.t2m && cd $MYSOFTWARE/trend.t2m
    bash pawsey/check_container.sh      # login node; paste the OK/FAIL lines back
    sbatch pawsey/probe.sh              # read throughput from Google Cloud -> REDUCE_WORKERS
    sbatch pawsey/onboard.sh            # grist, registry, oracle days, mapping, oracle

Read the ORACLE lines in `t2m-onboard-<jobid>.out` and look at
`$WORK/oracle-era5-*.png`. Only then:

    sbatch pawsey/reduce.sh             # 1979 -> now; rerun until "0 days to do"
    sbatch pawsey/backfill.sh           # sums for every date, publish, Climate Pulse check

One reduce runs at a time on a `WORK`: a second (or the daily job)
reports the one running and stops, and the running one publishes the
days. `pawsey/check_daily.py` checks given days' files, staged or
published (every tile present and readable, values plausible).

Then the site. Its data are pushed from Setonix, unattended in the
daily job, so first give the clone a credential that needs no prompt: a
deploy key with write access and an SSH host alias, as the siblings
have (a key `~/.ssh/trendt2m`; a `Host github.com-trendt2m` entry in
`~/.ssh/config` with `HostName github.com` and that `IdentityFile`; the
remote `git@github.com-trendt2m:mdsumner/trend.t2m.git`). Then:

    sbatch pawsey/site.sh               # export docs/data, commit, push

and look at `$WORK/regions.png` (the preset regions by cell centre).
GitHub Pages serves `main` / `docs`. The daily scrontab fragment
(`pawsey/scrontab.txt`) then keeps everything current:

    scron enable 50-trend.t2m $MYSOFTWARE/trend.t2m/pawsey/scrontab.txt
    scron diff && scron install

## Next

- AGCD (Australia, 0.05 deg daily Tmax/Tmin) as a second source, with
  ACORN-SAT as the check on long-term trends
- finer S2 levels over Australia, the AAT sector and the nearby Indian
  and Pacific oceans; the regional sums roll up exactly to level 5
- Antarctic station checks (SCAR READER: Casey, Davis, Mawson,
  Macquarie Island); AAT AWS could be compared/folded in

## Credit

Contains modified Copernicus Climate Change Service information (ERA5;
Hersbach et al. 2020, <https://doi.org/10.1002/qj.3803>), read from
Google's ARCO-ERA5. This work uses resources of the Pawsey
Supercomputing Research Centre.
