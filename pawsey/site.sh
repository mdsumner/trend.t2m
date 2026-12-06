#!/bin/bash --login
#SBATCH --job-name=t2m-site
#SBATCH --account=pawsey1362
#SBATCH --partition=work
#SBATCH --nodes=1 --ntasks=1 --cpus-per-task=8 --mem=32G
#SBATCH --time=02:00:00
#SBATCH --output=%x-%j.out
## the site data: export docs/data from the sums and catalogs in WORK,
## then commit and push if anything changed. Run by daily.sh; by hand
## after the first backfill, from the repo root:
##   sbatch pawsey/site.sh          # also draws $WORK/regions.png to LOOK at
## The push needs a credential that works without a prompt: a deploy key
## with write access and an SSH host alias, as the siblings have (remote
## git@github.com-trendt2m:mdsumner/trend.t2m.git), not https.
set -u
cd "${SLURM_SUBMIT_DIR:-$PWD}"
source pawsey/config.sh
## a failed export commits nothing (the next run rewrites every file)
$RUN Rscript pawsey/export_site.R "$WORK" docs/data "$WORK/regions.png" \
  || { echo "export FAILED" >&2; exit 1; }
git add docs/data
if git diff --cached --quiet; then echo "site unchanged"; exit 0; fi
## pull before pushing: commits made elsewhere (merges, site edits) would
## otherwise make every unattended push a rejected non-fast-forward
git commit -q -m "site data: regenerated from sums ($(date -u +%F))" \
  && git pull -q --rebase --autostash origin main && git push -q origin main \
  && echo "site pushed" || { echo "push FAILED" >&2; exit 1; }
