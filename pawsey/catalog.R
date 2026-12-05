## grist catalogs from a listing of the daily files: one Parquet per
## variable, grist's classic shape (date, dsn, band). Where a day has
## both a final (era5) and a preliminary (era5t) file, the final wins.
##
##   Rscript pawsey/catalog.R LISTING PREFIX OUTDIR
##
## LISTING  paths relative to the daily root, one per line
##          (rclone lsf -R --files-only <bucket>/daily/, or find -printf '%P\n')
## PREFIX   what those paths are read through: the dsn is PREFIX + path,
##          e.g. /vsicurl/https://projects.pawsey.org.au/aad-derived/trend-t2m/daily/
##          The dsn is the sums' provenance: a new prefix recomputes
##          every date, so keep it stable.
## OUTDIR   writes catalog-<var>.parquet (snappy: the container's R arrow
##          has no zstd)
args <- commandArgs(TRUE)
stopifnot(length(args) == 3L)
lst <- readLines(args[1])
prefix <- args[2]
outdir <- args[3]

re <- "^(t2m|tmax|tmin)/[0-9]{4}/(t2m|tmax|tmin)_([0-9]{4}-[0-9]{2}-[0-9]{2})_(era5t?)\\.tif$"
m <- regmatches(lst, regexec(re, lst))
ok <- lengths(m) == 5L
if (any(!ok & nzchar(lst)))
  message("ignored (not a daily file): ", paste(head(lst[!ok & nzchar(lst)], 5), collapse = ", "))
d <- as.data.frame(do.call(rbind, m[ok]), stringsAsFactors = FALSE)
names(d) <- c("path", "var", "var2", "date", "status")
stopifnot(nrow(d) > 0, all(d$var == d$var2))
d$date <- as.Date(d$date)

for (v in sort(unique(d$var))) {
  x <- d[d$var == v, ]
  ## final before preliminary, then one row per date
  x <- x[order(x$date, x$status != "era5"), ]
  x <- x[!duplicated(x$date), ]
  files <- data.frame(date = x$date, dsn = paste0(prefix, x$path), band = 1L)
  out <- file.path(outdir, sprintf("catalog-%s.parquet", v))
  arrow::write_parquet(files, out, compression = "snappy")
  dd <- as.integer(diff(files$date))
  gap <- which(dd > 1L)
  cat(sprintf("%s: %i dates, %s .. %s, %i final, %i preliminary%s\n", v,
              nrow(files), min(files$date), max(files$date),
              sum(x$status == "era5"), sum(x$status == "era5t"),
              if (length(gap)) paste0("; gaps after ", paste(format(files$date[gap]), collapse = " ")) else ""))
}
