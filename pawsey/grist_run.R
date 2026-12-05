## grist steps for the ERA5 daily sources, run from WORK (catalog-<var>.parquet,
## s2_registry.parquet, mapping/, sums/ all live there):
##
##   Rscript grist_run.R mapping           pixel -> cell mapping per source
##   Rscript grist_run.R oracle DATE...    sums for DATE(s) vs a direct read of
##                                         the daily file and vs Climate Pulse
##   Rscript grist_run.R backfill          every catalog date still to do
##   Rscript grist_run.R pulse             whole t2m record vs Climate Pulse
##
## Sources are era5-<var> for var in VARS (default "t2m tmax tmin").
## Values are degC on the ERA5 grid (1440 x 721, lon 0..359.75, lat
## 90..-90); weights cos(latitude), so the pole rows weigh ~0, as in
## Copernicus's own global means.
library(arrow)      # FIRST, before anything loads GDAL
library(grist)

args <- commandArgs(TRUE)
step <- args[1]
vars <- strsplit(Sys.getenv("VARS", "t2m tmax tmin"), " +")[[1]]
reg <- read_parquet("s2_registry.parquet")
pulse_url <- "https://sites.ecmwf.int/data/climatepulse/data/series/era5_daily_series_2t_global.csv"

source_for <- function(v) {
  files <- read_parquet(sprintf("catalog-%s.parquet", v))
  stat_source(paste0("era5-", v), files)
}

## Copernicus Climate Pulse: daily global mean 2 m temperature from ERA5,
## mean of hourly values 00..23 UTC, cos-latitude weighted, degC (3 dp)
climate_pulse <- function() {
  f <- "climate-pulse-2t-global.csv"
  if (!file.exists(f) || difftime(Sys.time(), file.mtime(f), units = "hours") > 12)
    utils::download.file(pulse_url, f, quiet = TRUE)
  x <- utils::read.csv(f, comment.char = "#")
  data.frame(date = as.Date(x[[1]]), pulse = x[[2]], pulse_status = x[[ncol(x)]])
}

if (step == "mapping") {
  for (v in vars) {
    src <- source_for(v)
    str(src$grid[c("dimension", "extent")])
    ## the ERA5 grid, as written by reduce_days.py: a different stamp is
    ## a different file layout, never a thing to map around
    stopifnot(identical(as.integer(src$grid$dimension), c(1440L, 721L)),
              isTRUE(all.equal(src$grid$extent, c(-0.125, 359.875, -90.125, 90.125))))
    build_mapping(src, reg)
  }

} else if (step == "oracle") {
  dates <- as.Date(args[-1])
  stopifnot(length(dates) > 0, !anyNA(dates))
  cp <- climate_pulse()
  res <- NULL
  for (v in vars) {
    src <- source_for(v)
    for (i in seq_along(dates)) {
      k <- match(dates[i], as.Date(src$files$date))
      if (is.na(k)) stop(v, ": no catalog row for ", dates[i])
      f <- accumulate_date(src$files$dsn[k], dates[i], src, reg, overwrite = TRUE)
      s <- read_parquet(f)
      grist_mean <- sum(s$sumwx) / sum(s$sumw)
      ## independent: the whole daily file through the plain band read
      ## (grist reads row windows through the warper), cos-latitude weighted
      x <- vapour::vapour_read_raster(src$files$dsn[k], native = TRUE)[[1]]
      lat <- rep(seq(90, -90, by = -0.25), each = 1440L)
      w <- cos(lat * pi / 180)
      direct <- sum(w * x) / sum(w)
      res <- rbind(res, data.frame(var = v, date = dates[i], cells = nrow(s),
                                   pixels = sum(s$n), grist = grist_mean,
                                   direct = direct))
      ## LOOK: cell means on the map (land where land is, no flip, no wrap)
      if (i == 1L) {
        m <- s$sumwx / s$sumw
        r <- reg[match(s$cell, reg$cell), ]
        lim <- range(m)
        pal <- grDevices::hcl.colors(64, "Blue-Red 3")
        grDevices::png(sprintf("oracle-era5-%s-%s.png", v, dates[i]), 1400, 760)
        graphics::par(mar = c(3, 3, 3, 1))
        plot(r$lon, r$lat, pch = 15, cex = 1.1, asp = 1,
             col = pal[1 + floor(63 * (m - lim[1]) / diff(lim))],
             main = sprintf("era5-%s %s: S2 level-5 cell means, %.1f .. %.1f degC",
                            v, dates[i], lim[1], lim[2]), xlab = "", ylab = "")
        grDevices::dev.off()
      }
    }
  }
  res <- merge(res, cp, all.x = TRUE)
  res$pulse[res$var != "t2m"] <- NA
  print(res, digits = 7, row.names = FALSE)
  ## gates: grist equals the direct read; the daily mean equals Climate
  ## Pulse to its 3 decimals (tolerance 0.0006 covers its rounding)
  stopifnot(all(abs(res$grist - res$direct) < 1e-6))
  t <- res[res$var == "t2m" & !is.na(res$pulse), ]
  stopifnot(nrow(t) > 0, all(abs(t$grist - t$pulse) < 6e-4))
  cat("ORACLE OK:", nrow(res), "sums match the direct read;", nrow(t),
      "t2m dates match Climate Pulse\n")

} else if (step == "backfill") {
  for (v in vars) {
    src <- source_for(v)
    backfill(src, reg, workers = as.integer(Sys.getenv("WORKERS", "8")),
             chunk = as.integer(Sys.getenv("CHUNK", "1000")))
  }

} else if (step == "pulse") {
  s <- series_stats(file.path("sums", "era5-t2m"))
  x <- merge(data.frame(date = as.Date(s$date), grist = s$mean), climate_pulse())
  x$diff <- x$grist - x$pulse
  bad <- abs(x$diff) >= 6e-4
  cat(sprintf("PULSE: %i dates compared, %s .. %s; max |diff| %.5f; %i beyond 0.0006\n",
              nrow(x), min(x$date), max(x$date), max(abs(x$diff)), sum(bad)))
  if (any(bad)) print(utils::head(x[bad, ], 20), row.names = FALSE)
  ## preliminary Climate Pulse values move when ERA5 turns final: report, not fail
  if (any(bad & x$pulse_status != "PRELIMINARY")) quit(status = 1)

} else stop("unknown step: ", step)
