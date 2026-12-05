## shared settings for trend.t2m, sourced by every script in pawsey/.
## Work files (daily staging, catalogs, mapping, sums) live in WORK,
## outside the repo; the repo holds code and site outputs.
##
## LOCAL=1 runs on a workstation: no modules, no container, your own R
## and Python (they need what check_container.sh checks).
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
LOCAL=${LOCAL:-0}
if [ "$LOCAL" = 1 ]; then
  WORK=${WORK:?LOCAL=1 needs WORK set}
else
  WORK=${WORK:-/scratch/pawsey1362/$USER/trend-t2m}
fi
mkdir -p "$WORK"

## the record: three daily variables from ERA5, each a grist source
## era5-<var> (sums/era5-<var>/). The backfill starts at START; to go
## further back later, lower START and rerun: everything resumes.
VARS=${VARS:-"t2m tmax tmin"}
START=${START:-1979-01-01}

## Acacia: the bucket is the home of the daily files and the sums.
## The catalog's dsn (DAILY_PREFIX + path) is the sums' provenance:
## changing it recomputes every date.
BUCKET=${BUCKET:-pawsey1197:aad-derived/trend-t2m}
PUBLIC=${PUBLIC:-https://projects.pawsey.org.au/aad-derived/trend-t2m}
if [ "$LOCAL" = 1 ]; then
  DAILY_PREFIX=${DAILY_PREFIX:-$WORK/daily/}
else
  DAILY_PREFIX=${DAILY_PREFIX:-/vsicurl/$PUBLIC/daily/}
fi
REGISTRY_URL=${REGISTRY_URL:-https://projects.pawsey.org.au/aad-derived/trend-sst/s2_registry.parquet}

## parallelism. The reduction is network-bound (24 hourly chunks of
## ~1.9 MB per day from Google Cloud, us-central1): set REDUCE_WORKERS
## from probe.sh. grist workers each hold R + arrow + GDAL (trend.ice:
## ~350 MB each); CHUNK dates per fresh set of workers.
REDUCE_WORKERS=${REDUCE_WORKERS:-32}
WORKERS=${WORKERS:-16}
CHUNK=${CHUNK:-1000}

if [ "$LOCAL" = 1 ]; then
  RUN=${RUN:-}
else
  ## Setonix modules: singularity/4.1.0-slurm needs pawseyenv/2024.05, and
  ## a non-login shell needs Lmod first (as trend.sst, trend.ice)
  if ! type module >/dev/null 2>&1; then _u=${-//[^u]/}; set +u; source /etc/profile; [ -n "$_u" ] && set -u; fi
  module load pawseyenv/2024.05 singularity/4.1.0-slurm rclone/1.68.1
  command -v singularity >/dev/null || { echo "singularity not found after module load" >&2; exit 1; }
  RUN=${RUN:-"singularity exec $MYSOFTWARE/sif_lib/gdal-r-python-extras_2026-10-25.sif"}
  ## grist (main >= 0.0.2) in its OWN library, first on the path, so the
  ## other deployments keep the grist they were validated with
  export T2M_LIB=${T2M_LIB:-$MYSOFTWARE/r-lib-trend-t2m}
  export R_LIBS_USER=$T2M_LIB:${R_LIBS_USER_BASE:-$MYSOFTWARE/r-lib}
fi
GRIST_REF=${GRIST_REF:-hypertidy/grist}

## per-worker GDAL limits (lessons from trend.sla, trend.ice)
export GDAL_CACHEMAX=256
export GDAL_PAM_ENABLED=NO
export GDAL_DISABLE_READDIR_ON_OPEN=EMPTY_DIR
export GDAL_HTTP_CONNECTTIMEOUT=30 GDAL_HTTP_TIMEOUT=120 GDAL_HTTP_MAX_RETRY=5 GDAL_HTTP_RETRY_DELAY=5

export REPO LOCAL WORK VARS START BUCKET PUBLIC DAILY_PREFIX REGISTRY_URL REDUCE_WORKERS WORKERS CHUNK RUN
