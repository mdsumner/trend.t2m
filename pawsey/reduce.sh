#!/bin/bash --login
#SBATCH --job-name=t2m-reduce
#SBATCH --account=pawsey1362
#SBATCH --partition=work
#SBATCH --nodes=1 --ntasks=1 --cpus-per-task=32 --mem=64G
#SBATCH --time=24:00:00
#SBATCH --output=%x-%j.out
## ERA5 hourly -> daily files (t2m, tmax, tmin) for every day from START
## (config.sh) to the newest the store covers that the bucket lacks, or
## that has turned final since it was written; then publish them.
##   sbatch pawsey/reduce.sh                    # all of it; rerun until "0 days to do"
##   sbatch pawsey/reduce.sh 2026-11-14 2026-11-20
## Resumable: the bucket listing is the resume state, so a killed job
## loses only the days in flight. Local files are moved to the bucket
## (scratch keeps nothing), and preliminary files replaced by final ones
## are deleted from it after the move succeeds.
set -eu
cd "${SLURM_SUBMIT_DIR:-$PWD}"
source pawsey/config.sh
from=${1:-$START}
to=${2:-$(date -u +%F)}
D=$WORK/daily
mkdir -p "$D"
rclone lsf -R --files-only --include "*.tif" "$BUCKET/daily/" > "$WORK/daily-listing.txt" 2>/dev/null || : > "$WORK/daily-listing.txt"
echo "bucket holds $(wc -l < "$WORK/daily-listing.txt") daily files"
st=0
$RUN python3 "$REPO/pawsey/reduce_days.py" "$D" "$from" "$to" \
  --workers "$REDUCE_WORKERS" --have "$WORK/daily-listing.txt" || st=$?
## publish whatever was written, even after failed days (they rerun)
if rclone move --checksum --include "*.tif" "$D/" "$BUCKET/daily/"; then
  if [ -s "$D/superseded.txt" ]; then
    rclone delete --files-from "$D/superseded.txt" "$BUCKET/daily/" \
      && echo "deleted $(wc -l < "$D/superseded.txt") superseded preliminary files" \
      && rm -f "$D/superseded.txt" \
      || echo "WARNING: superseded delete FAILED (kept $D/superseded.txt)" >&2
  fi
else
  echo "WARNING: move to bucket FAILED; files stay in $D and are skipped next run" >&2
  st=1
fi
exit $st
