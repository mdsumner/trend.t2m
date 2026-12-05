#!/bin/bash --login
#SBATCH --job-name=t2m-probe
#SBATCH --account=pawsey1362
#SBATCH --partition=work
#SBATCH --nodes=1 --ntasks=1 --cpus-per-task=64 --mem=64G
#SBATCH --time=02:00:00
#SBATCH --output=%x-%j.out
## How fast does Setonix read ARCO-ERA5 from Google Cloud? Reduces W days
## with W workers for W in PROBE_WORKERS, into a throwaway directory, and
## prints days/hour and what the 1979- backfill (~17,500 days) would take.
## Pick REDUCE_WORKERS (config.sh) from the best line. ~5 GB read in all.
##   sbatch pawsey/probe.sh
set -eu
cd "${SLURM_SUBMIT_DIR:-$PWD}"
source pawsey/config.sh
PROBE_WORKERS=${PROBE_WORKERS:-"8 32 64"}
for w in $PROBE_WORKERS; do
  d=$WORK/probe-$w; rm -rf "$d"
  ## W consecutive days from 2001-01-01 (final ERA5, nothing special)
  end=$(date -u -d "2001-01-01 + $((w - 1)) days" +%F)
  t0=$(date +%s)
  $RUN python3 "$REPO/pawsey/reduce_days.py" "$d" 2001-01-01 "$end" --workers "$w" | tail -2
  s=$(( $(date +%s) - t0 ))
  awk -v w="$w" -v s="$s" 'BEGIN { r = w / s * 3600;
    printf "PROBE workers=%d: %d days in %d s = %.0f days/hour, ~%.0f MB/s; 1979- backfill ~%.1f h\n",
           w, w, s, r, w * 24 * 1.9 / s, 17500 / r }'
  rm -rf "$d"
done
