#!/bin/bash --login
#SBATCH --job-name=t2m-onboard
#SBATCH --account=pawsey1362
#SBATCH --partition=work
#SBATCH --nodes=1 --ntasks=1 --cpus-per-task=8 --mem=32G
#SBATCH --time=02:00:00
#SBATCH --output=%x-%j.out
## onboarding in one job, from the repo root, AFTER check_container.sh:
##   sbatch pawsey/onboard.sh
## setup (grist, registry) -> reduce the oracle days -> catalog ->
## mapping -> oracle. Then read the ORACLE lines in t2m-onboard-<jobid>.out
## and LOOK at $WORK/oracle-era5-*.png before any backfill.
## The oracle days: the first of the record, one mid-record, and the
## latest week (ERA5T), where Climate Pulse is checked as well.
set -eu
cd "${SLURM_SUBMIT_DIR:-$PWD}"
source pawsey/config.sh
ORACLE_DATES=${ORACLE_DATES:-"1979-01-01 2010-07-15"}
bash pawsey/setup.sh
REDUCE_WORKERS=8
for d in $ORACLE_DATES; do bash pawsey/reduce.sh "$d" "$d"; done
recent=$(date -u -d "-14 days" +%F)
bash pawsey/reduce.sh "$recent" "$(date -u +%F)"
bash pawsey/catalog.sh
cd "$WORK"
$RUN Rscript "$REPO/pawsey/grist_run.R" mapping
last=$($RUN Rscript -e 'cat(format(max(arrow::read_parquet("catalog-t2m.parquet")$date)))')
$RUN Rscript "$REPO/pawsey/grist_run.R" oracle $ORACLE_DATES "$last"
