#!/bin/bash
## one-off: install grist (GRIST_REF, default main) into the trend.t2m R
## library and fetch the S2 level-5 registry (trend.sst's, shared by the
## family) into WORK.
##   bash pawsey/setup.sh     (login node is fine)
set -eu
source "$(dirname "$0")/config.sh"
if [ "$LOCAL" != 1 ]; then
  mkdir -p "$T2M_LIB"
  $RUN Rscript -e "remotes::install_github('$GRIST_REF', lib = Sys.getenv('T2M_LIB'), upgrade = 'never', force = TRUE)"
fi
cd "$WORK"
if [ ! -f s2_registry.parquet ]; then
  if [ -f "$REPO/../trend.sst/s2_registry.parquet" ]; then cp "$REPO/../trend.sst/s2_registry.parquet" .
  else curl -fsS -o s2_registry.parquet "$REGISTRY_URL"; fi
fi
$RUN Rscript -e 'r <- arrow::read_parquet("s2_registry.parquet"); stopifnot(nrow(r) == 6144L, !anyDuplicated(r$cell)); cat("registry: level", r$level[1], nrow(r), "cells\n")'
