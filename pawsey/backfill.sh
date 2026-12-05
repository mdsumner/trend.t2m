#!/bin/bash --login
#SBATCH --job-name=t2m-backfill
#SBATCH --account=pawsey1362
#SBATCH --partition=work
#SBATCH --nodes=1 --ntasks=1 --cpus-per-task=24 --mem=96G
#SBATCH --time=12:00:00
#SBATCH --output=%x-%j.out
## catalog from the bucket -> grist sums for every date still to do
## (missing, or its daily file changed: preliminary -> final) -> publish
## sums, mapping, catalogs and manifest -> whole-record Climate Pulse check.
##   sbatch pawsey/backfill.sh     # AFTER the oracle passed and reduce.sh finished
## Resumable: rerun after any interruption.
set -eu
cd "${SLURM_SUBMIT_DIR:-$PWD}"
source pawsey/config.sh
bash pawsey/catalog.sh
cd "$WORK"
for v in $VARS; do
  [ -f "mapping/era5-$v/meta.rds" ] || { echo "no mapping for era5-$v: run pawsey/onboard.sh first" >&2; exit 1; }
done
$RUN Rscript "$REPO/pawsey/grist_run.R" backfill
rclone copy --checksum sums/ "$BUCKET/sums/" || echo "WARNING: sums copy FAILED" >&2
rclone copy --checksum mapping/ "$BUCKET/mapping/" || echo "WARNING: mapping copy FAILED" >&2
for f in s2_registry.parquet catalog-*.parquet; do
  rclone copyto --checksum "$f" "$BUCKET/$f" || echo "WARNING: $f copy FAILED" >&2
done
$RUN Rscript -e 'grist::write_manifest(".")' \
  && rclone copyto manifest.json "$BUCKET/manifest.json" \
  || echo "WARNING: manifest FAILED" >&2
$RUN Rscript "$REPO/pawsey/grist_run.R" pulse || echo "WARNING: Climate Pulse check FAILED (see PULSE lines)" >&2
