#!/bin/bash --login
## daily refresh of trend.t2m (run by scrontab.txt, or by hand from the
## repo root): new days and days that turned final are reduced and
## published, then summed and published. A failed step is reported and
## the next one still runs. (Site export joins here once the site exists.)
cd "${SLURM_SUBMIT_DIR:-$PWD}"
export SLURM_SUBMIT_DIR="$PWD"
echo "trend.t2m daily: $(date -u +%FT%TZ) in $PWD"
status=0
bash pawsey/reduce.sh   || { echo "reduce FAILED" >&2; status=1; }
bash pawsey/backfill.sh || { echo "backfill FAILED" >&2; status=1; }
echo "trend.t2m daily: done $(date -u +%FT%TZ), status $status"
exit $status
