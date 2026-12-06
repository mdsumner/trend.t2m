// trend.t2m site config, read by the shared kit (kit/, synced from
// AustralianAntarcticDivision/trend with tools/kit-sync). Units, metric
// scales and code-generator text for each record are in kit/records.js.
window.TREND_SITE = {
  record: "t2m",
  title: "trend.t2m",
  repo: "https://github.com/mdsumner/trend.t2m",
  tabs: [["index.html", "Explorer"], ["status.html", "Status"],
         ["method.html", "Method"], ["mechanics.html", "Mechanics"]],
  links: [{ href: "https://pulse.climate.copernicus.eu/",
            label: "check: Climate Pulse",
            title: "Copernicus's daily global ERA5 temperature, which this record's global mean equals" }],
  dataHint: "Run pawsey/export_site.R and commit docs/data/.",
  explorer: {
    // the daily mean, max and min, and the diurnal range (max - min)
    sources: ["era5-t2m", "era5-tmax", "era5-tmin", "dtr"],
    // the other records on the same cells, read from their own sites
    family: ["sst:oisst", "ice:cdr-sic"],
    view: "world",           // Equal Earth; every view is in the menu
    rotate: [-130, 25],      // centred on 130E: the Indian Ocean, Australia, the Pacific
    // transverse Mercator on 115E, framed on both polar caps: one map
    // pole to pole through the Indian Ocean, Australia and the AAT
    tmerc: { frame: "both", radius: 50, lon0: 115 },
    coast: true
  }
};
