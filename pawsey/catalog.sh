#!/bin/bash
## grist catalogs (WORK/catalog-<var>.parquet) from the daily files in
## the bucket, read through DAILY_PREFIX (config.sh). LOCAL=1 lists
## WORK/daily instead (no bucket).
set -eu
source "$(dirname "$0")/config.sh"
cd "$WORK"
if [ "$LOCAL" = 1 ]; then
  (cd daily && find . -name '*.tif' -printf '%P\n' | sort) > daily-listing.txt
else
  rclone lsf -R --files-only --include "*.tif" "$BUCKET/daily/" | sort > daily-listing.txt
fi
$RUN Rscript "$REPO/pawsey/catalog.R" daily-listing.txt "$DAILY_PREFIX" .
