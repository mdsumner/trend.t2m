#!/bin/bash
## one-off: install grist (GRIST_REF: owner/repo[@ref], default main) into
## the trend.t2m R library and fetch the S2 level-5 registry (trend.sst's,
## shared by the family) into WORK.
##   bash pawsey/setup.sh     (login node is fine)
## grist is pure R and its imports are on CRAN (in the container), so it
## installs from GitHub's source archive with R CMD INSTALL: no GitHub
## API, no token, no rate limit (remotes::install_github needs all three).
set -eu
source "$(dirname "$0")/config.sh"
if [ "$LOCAL" != 1 ]; then
  mkdir -p "$T2M_LIB"
  repo=${GRIST_REF%%@*}; ref=main; [[ $GRIST_REF == *@* ]] && ref=${GRIST_REF#*@}
  tgz=$WORK/grist-src.tar.gz src=$WORK/grist-src     # in WORK: the container sees them
  curl -fsSL --retry 3 -o "$tgz" "https://github.com/$repo/archive/$ref.tar.gz"
  echo "grist: $repo@$ref, commit $(gzip -dc "$tgz" | git get-tar-commit-id 2>/dev/null || echo unknown)"
  rm -rf "$src"; mkdir -p "$src"; tar xzf "$tgz" --strip-components=1 -C "$src"
  $RUN R CMD INSTALL --library="$T2M_LIB" "$src"
  rm -rf "$tgz" "$src"
  $RUN Rscript -e 'library(grist, lib.loc = Sys.getenv("T2M_LIB")); stopifnot("chunk" %in% names(formals(backfill))); cat("grist", format(packageVersion("grist")), "in", Sys.getenv("T2M_LIB"), "\n")'
fi
cd "$WORK"
if [ ! -f s2_registry.parquet ]; then
  if [ -f "$REPO/../trend.sst/s2_registry.parquet" ]; then cp "$REPO/../trend.sst/s2_registry.parquet" .
  else curl -fsS -o s2_registry.parquet "$REGISTRY_URL"; fi
fi
$RUN Rscript -e 'r <- arrow::read_parquet("s2_registry.parquet"); stopifnot(nrow(r) == 6144L, !anyDuplicated(r$cell)); cat("registry: level", r$level[1], nrow(r), "cells\n")'
