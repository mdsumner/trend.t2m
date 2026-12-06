#!/bin/bash
## does the container (plus the trend.t2m R library) do everything this
## deployment needs? On a login node, from the repo root:
##   bash pawsey/check_container.sh
## Each line prints OK or FAIL; paste the lot back. "arrow then grist"
## fails until pawsey/setup.sh (run by onboard.sh) has installed grist
## main into T2M_LIB; R leaves T2M_LIB off .libPaths() until it exists.
source "$(dirname "$0")/config.sh"
echo "RUN=$RUN"; echo "R_LIBS_USER=${R_LIBS_USER:-}"
t() { local lab=$1; shift; if out=$("$@" 2>&1); then echo "OK   $lab: $(echo "$out" | tail -1)"; else echo "FAIL $lab: $(echo "$out" | tail -3 | tr '\n' ' ')"; fi; }
ZARR='ZARR:"/vsicurl/https://storage.googleapis.com/gcp-public-data-arco-era5/ar/full_37-1h-0p25deg-chunk-1.zarr-v3"'
t "singularity"        $RUN true
t "R + libpaths"       $RUN Rscript -e 'cat(.libPaths(), sep=" | ")'
t "arrow then grist"   $RUN Rscript -e 'library(arrow); library(grist); v <- format(packageVersion("grist")); if (!"chunk" %in% names(formals(backfill))) stop("grist ", v, " from ", dirname(find.package("grist")), " has no backfill(chunk=): setup.sh (run by onboard.sh) installs main into T2M_LIB"); cat("grist", v, "chunk: TRUE")'
t "grist source"       curl -fsSL -o /dev/null -w '%{http_code}' "https://github.com/${GRIST_REF%%@*}/archive/main.tar.gz"
t "R site export"      $RUN Rscript -e 'p <- c("s2", "jsonlite", "lubridate", "tibble"); cat(paste(p, vapply(p, function(x) format(packageVersion(x)), "")), sep = ", ")'
t "python gdal numpy"  $RUN python3 -c "from osgeo import gdal; import numpy; print('GDAL', gdal.__version__, 'numpy', numpy.__version__, 'Zarr', gdal.GetDriverByName('Zarr') is not None, 'COG', gdal.GetDriverByName('COG') is not None)"
## the read that matters: one hourly ERA5 chunk (blosc-compressed) through GDAL's Zarr driver
t "ARCO-ERA5 chunk"    $RUN python3 -c "
from osgeo import gdal; import numpy as np; gdal.UseExceptions()
gdal.SetConfigOption('GDAL_DISABLE_READDIR_ON_OPEN', 'EMPTY_DIR')
rg = gdal.OpenEx('$ZARR', gdal.OF_MULTIDIM_RASTER).GetRootGroup()
x = rg.OpenMDArray('2m_temperature').GetView('[1112400,:,:]').ReadAsArray()
print('2026-11-26T00Z', x.shape, 'finite', bool(np.isfinite(x).all()), 'mean K %.2f' % x.mean())"
t "COG write"          $RUN python3 -c "
from osgeo import gdal; import numpy as np; gdal.UseExceptions()
m = gdal.GetDriverByName('MEM').Create('', 1440, 721, 1, gdal.GDT_Float32); m.GetRasterBand(1).WriteArray(np.ones((721, 1440), 'float32'))
gdal.GetDriverByName('COG').CreateCopy('/vsimem/t.tif', m, options=['COMPRESS=DEFLATE', 'PREDICTOR=3', 'OVERVIEWS=NONE']); print('ok')"
t "Acacia public read" curl -fsS -o /dev/null -w '%{http_code}' "$REGISTRY_URL"
t "Acacia rclone"      rclone lsd "${BUCKET%%/*}"
