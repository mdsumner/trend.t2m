## pawsey/export_site.R -- the trend.t2m site data, in the schema every
## trend.* site reads with the shared kit (AustralianAntarcticDivision/
## trend kit/: explorer, status, mechanics pages).
##   Rscript pawsey/export_site.R WORK [OUT=docs/data] [CHECKMAP]
## WORK holds s2_registry.parquet, sums/era5-<var>/ and catalog-<var>.parquet
## (the Setonix work dir, or a local copy of aad-derived/trend-t2m/).
## Sources absent from sums/ are skipped. Writes OUT:
##   status.json        per source: span, gaps, preliminary (ERA5T) tail
##   series.json        daily area-weighted mean (degC) per region and source
##   cells-<src>.json   cell rings + per-cell metrics, preset regions, months
##   monthly-<src>.bin  Float32 cell x month mean (degC), cell-major
## and, given CHECKMAP (a .png path), a map of the preset regions to look at.
## Weights are cos(latitude) per pixel and every cell is covered every
## day, so a cell's w (its mean sumw per day) is fixed and the explorer's
## union sum(w * mean) / sum(w) is exact: no monthly weights file.
## Deliberately GDAL-free, as the sibling exporters: arrow, dplyr, s2,
## jsonlite, lubridate.
suppressPackageStartupMessages({ library(arrow); library(dplyr) })
args <- commandArgs(trailingOnly = TRUE)
work <- if (length(args) >= 1) args[1] else Sys.getenv("WORK")
out <- if (length(args) >= 2) args[2] else file.path("docs", "data")
checkmap <- if (length(args) >= 3) args[3] else ""
stopifnot(nzchar(work), dir.exists(file.path(work, "sums")))
dir.create(out, recursive = TRUE, showWarnings = FALSE)

BASELINE <- c(1991, 2020)   # the WMO normal Copernicus reports against
TREND_PER <- 10             # per decade
SRCS <- c(`era5-t2m` = "t2m", `era5-tmax` = "tmax", `era5-tmin` = "tmin")
sums <- function(s) file.path(work, "sums", s)
SRCS <- SRCS[dir.exists(sums(names(SRCS)))]
stopifnot(length(SRCS) > 0)
iso <- function(d) format(as.Date(d))
held <- function(p) sort(as.Date(sub("\\.parquet$", "", list.files(p, "\\.parquet$"))))
year_of <- function(d) as.integer(format(d, "%Y"))

reg <- arrow::read_parquet(file.path(work, "s2_registry.parquet"))
stopifnot(nrow(reg) == 6144L)
lon <- reg$lon; lat <- reg$lat

## ---------------------------------------------------------------- regions
## Every region is a selection of cells by cell CENTRE, as in the sibling
## records. Land is Natural Earth 1:110m (s2's countries); boundaries are
## approximate at the 290 km cell grain.
pts <- s2::s2_geog_point(lon, lat)
cn <- s2::s2_data_countries()
cname <- s2::s2_data_tbl_countries$name
on <- function(g) s2::s2_intersects(pts, g)
land <- on(s2::s2_union_agg(cn))
ocean <- !land
antarctica <- on(cn[cname == "Antarctica"])
australia <- on(cn[cname == "Australia"])
## the Australian Antarctic Territory: 45E-160E south of 60S, less Adelie
## Land (136E-142E, French); land cells only, as the claim is to land
aat <- antarctica & lat < -60 &
  ((lon >= 45 & lon < 136) | (lon >= 142 & lon < 160))
## Ocean basins from 60S to the Arctic (Bering Strait, 66N), after the
## IHO limits: 20E south of Africa, 146.9E south of Tasmania, the Cape
## Horn meridian (67.3W), the Central American isthmus. The Indonesian
## seas, the Arafura Sea and the Gulf of Carpentaria go to the Pacific;
## the Timor Sea and the waters south of Java and Sumatra to the Indian.
indian <- ocean & lat >= -60 & lat < 30 &
  ((lon >= 20 & lon < 100) |
   (lon >= 100 & lon < 106 & lat < 0) |
   (lon >= 106 & lon < 146.9 & lat < -8 & !(lon >= 129 & lat >= -30)))
## the Caribbean and the Gulf of Mexico (Atlantic), along the isthmus
## coast from the Gulf of Uraba to Tampico, closed at 31N and 60W
carib <- on(s2::s2_make_polygon(
  c(-98, -60, -60, -77.3, -79.5, -82.6, -83.6, -83.4, -88.2, -88.3, -87.5, -90.5, -91.5, -94.5, -96, -97.8),
  c(31, 31, 8, 8, 9.6, 9.6, 10.9, 15, 15.7, 18.5, 21.5, 21, 18.5, 18.2, 19, 22),
  oriented = FALSE))
pacific <- ocean & lat >= -60 & lat < 66 & !indian &
  (lon >= 100 |
   (lat < -55 & lon < -67.3) |
   (lat >= -55 & lat < 8 & lon < -70) |
   (lat >= 8 & lat < 31 & lon < -77 & !carib) |
   (lat >= 31 & lon < -114))
## the rest, with its marginal seas (Mediterranean, Baltic, Hudson Bay);
## not the Caspian
atlantic <- ocean & lat >= -60 & lat < 66 & !indian & !pacific &
  !(lat > 30 & lon > 45)

region_cells <- list(
  global = rep(TRUE, nrow(reg)),
  land = land, ocean = ocean,
  nh = lat >= 0, sh = lat < 0,
  tropics = abs(lat) <= 23.4,
  no60 = lat >= 60, so60 = lat <= -60,
  australia = australia,
  antarctica = antarctica, aat = aat,
  indian = indian, pacific = pacific, atlantic = atlantic,
  southern = ocean & lat < -60,
  nino34 = lat > -5 & lat < 5 & lon > -170 & lon < -120)
region_labels <- list(
  global = "Global", land = "Land", ocean = "Ocean",
  nh = "N hemisphere", sh = "S hemisphere", tropics = "Tropics 23S-23N",
  no60 = "North of 60N", so60 = "South of 60S",
  australia = "Australia", antarctica = "Antarctica",
  aat = "Australian Antarctic Territory (45E-160E, less Adelie Land)",
  indian = "Indian Ocean", pacific = "Pacific Ocean",
  atlantic = "Atlantic Ocean (with its marginal seas)",
  southern = "Southern Ocean (south of 60S)", nino34 = "Nino 3.4")
## a region that selects nothing is a typo in its rules, not data
stopifnot(identical(names(region_cells), names(region_labels)),
          all(vapply(region_cells, any, TRUE)))
message("regions: ", paste(sprintf("%s %i", names(region_cells),
                                   vapply(region_cells, sum, 0L)), collapse = ", "))

if (nzchar(checkmap)) {
  png(checkmap, width = 1400, height = 760)
  par(mar = c(3, 3, 3, 1))
  basin <- ifelse(indian, 2, ifelse(pacific, 3, ifelse(atlantic, 4, ifelse(ocean, 5, 1))))
  plot(lon, lat, pch = 15, cex = 1.1, col = c("grey75", "#eb6834", "#2a78d6", "#1baf7a", "#7b5ea7")[basin],
       asp = 1, xlab = "", ylab = "",
       main = "trend.t2m preset regions by cell centre: land (grey), Indian, Pacific, Atlantic, Southern (purple); Australia, AAT ringed")
  points(lon[australia], lat[australia], pch = 0, cex = 1.3, lwd = 2)
  points(lon[aat], lat[aat], pch = 0, cex = 1.3, lwd = 2, col = "#d4a000")
  points(lon[region_cells$nino34], lat[region_cells$nino34], pch = 3, cex = .8)
  dev.off()
  message("check map: ", checkmap)
}

## cells as disjoint atoms (one per distinct set of region memberships),
## so each source is scanned once for every region's daily series
M <- do.call(cbind, region_cells)
atom_key <- apply(M, 1, function(r) paste(as.integer(r), collapse = ""))
atoms <- unique(atom_key)
tag <- arrow::arrow_table(data.frame(cell = reg$cell, atom = match(atom_key, atoms)))
atomM <- M[match(atoms, atom_key), , drop = FALSE]    # atoms x regions

## ---------------------------------------------------------------- status
## per source: what is held, and the preliminary (ERA5T) tail, read from
## the catalog the sums were made from (its file names carry the status)
prelim <- function(var, d) {
  f <- file.path(work, sprintf("catalog-%s.parquet", var))
  if (!file.exists(f)) return(0L)
  ct <- arrow::read_parquet(f)
  sum(grepl("_era5t\\.tif$", ct$dsn) & as.Date(ct$date) %in% d)
}
status <- list(
  generated = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
  sources = lapply(names(SRCS), function(s) {
    d <- held(sums(s))
    list(first = iso(min(d)), last = iso(max(d)), n = length(d),
         gaps = as.list(iso(setdiff(seq(min(d), max(d), by = "1 day"), d))),
         provisional_days = prelim(SRCS[[s]], d))
  }) |> setNames(names(SRCS)))
jsonlite::write_json(status, file.path(out, "status.json"),
                     auto_unbox = TRUE, pretty = TRUE, na = "null")
message("status.json written")

## ---------------------------------------------------------------- series
## daily area-weighted mean (degC) per region: sums per (date, atom), one
## scan per source, then each region adds up its atoms
series <- lapply(names(SRCS), function(s) {
  a <- arrow::open_dataset(sums(s)) |>
    select(cell, date, sumw, sumwx) |>
    inner_join(tag, by = "cell") |>
    group_by(date, atom) |>
    summarise(sumw = sum(sumw), sumwx = sum(sumwx)) |>
    collect()
  dates <- sort(unique(a$date))
  di <- match(a$date, dates)
  o <- list(dates = iso(dates))
  for (r in names(region_cells)) {
    k <- atomM[a$atom, r]
    g <- factor(di[k], levels = seq_along(dates))
    ## NA on a date without the region's cells; a date has every cell
    ## or none, as grist writes a date whole
    o[[r]] <- round(unname(tapply(a$sumwx[k], g, sum) / tapply(a$sumw[k], g, sum)), 3)
  }
  o
}) |> setNames(names(SRCS))
jsonlite::write_json(list(regions = region_labels, sources = series),
                     file.path(out, "series.json"),
                     auto_unbox = TRUE, digits = NA, na = "null")
message(sprintf("series.json written (%i regions, %i atoms)", length(region_labels), length(atoms)))

## ---------------------------------------------- per-source cell exports
## slerp-densified ring per cell (edges are great-circle arcs), as the
## sibling exporters. No Spilhaus rings: that view is for the ocean.
xyz <- function(lon, lat) c(cos(lat * pi/180) * cos(lon * pi/180),
                            cos(lat * pi/180) * sin(lon * pi/180), sin(lat * pi/180))
slerp <- function(a, b, n = 8) {
  t <- seq(0, 1, length.out = n)
  ang <- acos(max(-1, min(1, sum(a * b))))
  w1 <- sin((1 - t) * ang) / sin(ang); w2 <- sin(t * ang) / sin(ang)
  cbind(w1 * a[1] + w2 * b[1], w1 * a[2] + w2 * b[2], w1 * a[3] + w2 * b[3])
}
ring_of <- function(cell) {
  vs <- lapply(0:3, function(k) {
    pt <- s2::s2_cell_vertex(s2::s2_cell(cell), k)
    xyz(s2::s2_x(pt), s2::s2_y(pt))
  })
  pts <- do.call(rbind, lapply(1:4, function(i) slerp(vs[[i]], vs[[i %% 4 + 1]])))
  ll <- cbind(atan2(pts[, 2], pts[, 1]) * 180/pi, asin(pmax(-1, pmin(1, pts[, 3]))) * 180/pi)
  ll <- ll[!duplicated(round(ll, 5)), , drop = FALSE]
  ## Each pole is a corner of four cells (the sibling records never hold
  ## the south polar ones: they are land). d3-geo measures a spherical
  ## polygon's inside from the south pole, so a ring through it draws as
  ## everything BUT the cell, over the whole map. Move a pole corner ~1 km
  ## into its own cell.
  pole <- abs(ll[, 2]) > 89.999
  if (any(pole)) {
    ctr <- s2::s2_cell_center(s2::s2_cell(cell))
    ll[pole, 1] <- s2::s2_x(ctr)
    ll[pole, 2] <- sign(ll[pole, 2]) * 89.99
  }
  round(ll, 2)
}
cells_sorted <- sort(reg$cell)
rings <- lapply(cells_sorted, ring_of)
region_sets <- Map(function(lab, k) list(label = lab, cells = which(cells_sorted %in% reg$cell[k]) - 1L),
                   region_labels, region_cells)

for (s in names(SRCS)) {
  d <- held(sums(s))
  ## full calendar years held, for means and trends
  y0 <- year_of(min(d)) + (format(min(d), "%m-%d") != "01-01")
  y1 <- year_of(max(d)) - (format(max(d), "%m-%d") != "12-31")
  years <- if (y1 >= y0) y0:y1 else integer()
  ## one scan: sums per cell and month (everything below but the last 12
  ## months is arithmetic on these)
  mon <- arrow::open_dataset(sums(s)) |>
    mutate(ym = lubridate::year(date) * 100L + lubridate::month(date)) |>
    group_by(cell, ym) |>
    summarise(nd = n(), sumw = sum(sumw), sumwx = sum(sumwx)) |>
    collect() |>
    mutate(year = ym %/% 100L)
  in_years <- mon |> filter(year %in% years)
  percell <- (if (nrow(in_years)) in_years else mon) |>
    group_by(cell) |>
    summarise(mean = sum(sumwx) / sum(sumw), w = sum(sumw) / sum(nd), .groups = "drop")
  ann <- in_years |> group_by(cell, year) |>
    summarise(m = sum(sumwx) / sum(sumw), .groups = "drop")
  trend <- ann |> group_by(cell) |>
    summarise(trend = if (n() >= 0.8 * length(years) && n() >= 10)
      coef(lm(m ~ year))[[2]] * TREND_PER else NA_real_, .groups = "drop")
  base <- mon |> filter(year >= BASELINE[1], year <= BASELINE[2]) |>
    group_by(cell) |>
    summarise(base = if (n_distinct(year) == diff(BASELINE) + 1) sum(sumwx) / sum(sumw) else NA_real_,
              .groups = "drop")
  a0 <- max(d) - 364   # the last 12 months, computed in R, not in the arrow query
  recent <- arrow::open_dataset(sums(s)) |> filter(date >= a0) |>
    group_by(cell) |> summarise(sumw = sum(sumw), sumwx = sum(sumwx)) |>
    collect() |> transmute(cell, recent = sumwx / sumw)
  percell <- tibble::tibble(cell = cells_sorted) |>
    left_join(percell, by = "cell") |>
    left_join(trend, by = "cell") |>
    left_join(base, by = "cell") |>
    left_join(recent, by = "cell") |>
    mutate(anom = recent - base) |>
    left_join(reg[c("cell", "lon", "lat")], by = "cell")
  stopifnot(!anyNA(percell$mean), !anyNA(percell$w))
  num <- function(x, k) round(x, k)   # NA stays NA, written as null
  cells_out <- lapply(seq_len(nrow(percell)), function(i)
    list(id = percell$cell[i], ring = rings[[i]],
         mean = num(percell$mean[i], 2), trend = num(percell$trend[i], 3),
         anom = num(percell$anom[i], 2), w = signif(percell$w[i], 4),
         lon = round(percell$lon[i], 2), lat = round(percell$lat[i], 2)))

  ## monthly means from the first full year (or the first month held)
  m0 <- if (length(years)) years[1] * 100L + 1L else min(mon$ym)
  mm <- mon |> filter(ym >= m0) |> mutate(m = sumwx / sumw)
  yms <- sort(unique(mm$ym))
  mat <- matrix(NaN, length(cells_sorted), length(yms))
  mat[cbind(match(mm$cell, cells_sorted), match(mm$ym, yms))] <- mm$m
  con <- file(file.path(out, sprintf("monthly-%s.bin", s)), "wb")
  writeBin(as.numeric(t(mat)), con, size = 4, endian = "little")
  close(con)

  jsonlite::write_json(
    list(source = s, years = if (length(years)) range(years) else NULL,
         months = sprintf("%04i-%02i", yms %/% 100L, yms %% 100L),
         baseline = paste(BASELINE, collapse = "-"),
         units = list(mean = "degC", trend = "degC / decade", anom = "degC",
                      w = "sum of cos(latitude) pixel weights per day"),
         regions = region_sets, cells = cells_out),
    file.path(out, sprintf("cells-%s.json", s)),
    auto_unbox = TRUE, digits = NA, na = "null")
  message(sprintf("[%s] cells-%s.json (%i cells, %i with a trend, %i with an anomaly; years %s) + monthly-%s.bin (%i months)",
                  s, s, nrow(percell), sum(!is.na(percell$trend)), sum(!is.na(percell$anom)),
                  if (length(years)) paste(range(years), collapse = "-") else "none full",
                  s, length(yms)))
}
