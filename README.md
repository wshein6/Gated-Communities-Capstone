# Gated-Communities-Capstone
Repository for Capstone Code 

The code is in **R**, **Stata** and **Python**

## Repository layout

| File | Language | Stage |
|---|---|---|
| `scraping_zameen_listings.R` | R | Data collection |
| `scraping_hospitals_universities.R` | R | Data collection |
| `scraping_square_yards.R` | R | Data collection (India) |
| `data_coverage_corrected.R` | R | Data checks |
| `GatedComsSummaryStatsandRegs.do` | Stata | Analysis (early) |
| `OLS_Regs.do` | Stata | Analysis (early) |
| `updated_OLS_Regs.do` | Stata | Analysis (main Stata log) |
| `amenity_matrices.do` | Stata | Analysis |
| `amenity_matrices_by_city.do` | Stata | Analysis |
| `security_analysis.R` | R | Analysis |
| `distance_analysis.R` | R | Analysis |
| `hedonic_regression.R` | R | Analysis |
| `india_security_amenity_analysis.R` | R | Analysis (India) |
| `inout_points_rd.py` | Python | Count analysis |
| `inout_points_rd_dual.py` | Python | Count analysis |
| `facility_type_rd_v_final.py` | Python | Spatial RD |
| `points_to_gis.py` | Python | GIS utility |
| `points_to_gis_filter.py` | Python | GIS utility |
| `attach_flag_positional.py` | Python | GIS utility |
| `compare_by_binary.py` | Python | GIS utility |
| `DO_NOT_USE_compare_by_binary_csv_.py` | Python | Deprecated |
| `New Scrapings` | — | Empty placeholder file |

---

## 1. Data collection

### `scraping_zameen_listings.R`
Scrapes plot-for-sale listings from Zameen.com for every society that has amenity data.

1. Builds each society's Zameen search URL from the location ID in its area-guide link.
2. Visits up to five "Plots for sale" pages per society (about 25 listings each) and records title, price, plot size, location, date added and link. It also reads the total number of plots for sale from the page heading.
3. Writes raw listings to `zameen__listings.csv`. The script can be restarted and skips societies it has already scraped.
4. Cleans the listings. Prices are converted to rupees (lakh, crore, arab, etc.) and plot sizes to marla (kanal, square yards and square feet are converted). Rental listings are flagged, and the script checks that each listing's location matches its society name.
5. Drops rentals, listings outside the society and listings under 1 lakh per marla. Saves `zameen_listings__check.xlsx` with three sheets: *Society prices* (median price per marla, median plot size, number for sale), *Listings used* and *Listings dropped*.

Settings: `TEST_MODE` (three societies only), `MAX_PAGES`, `WAIT_SECONDS`. Input: the society GeoJSON.

### `scraping_hospitals_universities.R`
Downloads hospitals, universities and colleges from OpenStreetMap (Overpass API) within about 50 km of each of 14 Pakistani city centres.

1. Queries OSM city by city. It falls back across four Overpass servers and caches each city's results in `osm_cache/`.
2. Assigns each facility to its nearest city and records its distance to the city centre.
3. Makes a first guess at who runs each facility (*government*, *military* or *private*) from its OSM operator tags and keywords in its name. The keyword lists include well-known public hospitals and HEC public-sector universities.
4. Exports `hospitals_universities_review.xlsx` (sheets *Hospitals* and *Universities*) for manual checking, plus `osm_hospitals.geojson` and `osm_universities.geojson`.

The final government/private classification was completed by hand with AI assistance and saved as `gov_list_checked.xlsx`. `distance_analysis.R` and `hedonic_regression.R` read that file.

### `scraping_square_yards.R`
Scrapes housing projects in Gurgaon, Noida, Delhi and Mumbai from Square Yards for the India comparison.

1. Collects project links from the "new projects" and "ready to move" list pages (`sy_project_links.csv`).
2. Parses each project page for name, locality, RERA ID, land area, units, price per sq ft, status, possession date, coordinates, amenity list and nearby places (hospitals, schools, transport, shopping, with distances).
3. Writes `sy_projects.csv`, `sy_amenities_long.csv` (one row per project and amenity), `sy_nearby.csv` and a progress log `sy_log.csv`. The script can be restarted.
4. Maps the amenity labels onto the same amenity families used for Pakistan (security, recreation, water, electricity, residential utilities, quality of life, religious sites) using regex patterns, adds distances to the nearest hospital and school, and saves `sy_projects_families.csv`.

---

## 2. Data checks

### `data_coverage_corrected.R`
Checks whether societies **with** amenity data (a Zameen area guide) differ systematically from those **without** it, using corrected society boundaries.

- Compares the two groups on area, distance to the city centre and number of blocks in the parent society, using t-tests and Wilcoxon tests.
- Reports the share of societies with data in each city.
- Runs a within-city linear probability model: does size or distance predict having data, with city fixed effects?
- Tabulates how many boundaries were corrected.
- Saves box plots (`coverage_size_corrected.png`, `coverage_distance_corrected.png`) and all tables to `data_coverage_comparison_corrected.xlsx`.

Requires `society_data_fixed_boundaries.geojson`, which is produced by `fix_boundaries.R` (not included in this repository).

---

## 3. Stata analysis of amenities

The variables used in this section (amenity families, city dummies, DHA dummy, log area, mean imputation) are built in `updated_OLS_Regs.do`.

### `GatedComsSummaryStatsandRegs.do`
Early exploratory file.
- Summary statistics for all amenity indicators, exported to `summary_stats.csv` with `estpost`/`esttab`.
- Probit models of gated/restricted entrance on pairs of amenities (security and guards, healthcare and parks, healthcare and electricity backup, parks and religious sites, etc.), with marginal effects and predicted probabilities written to `probit_results.xlsx`.
- One logit model and several `marginsplot` visualisations.

### `OLS_Regs.do`
Short early file. Runs one linear probability model of gated entrance on all amenity indicators (main societies only, `society_map_subsociety == 0`) and writes coefficients, N, R² and adjusted R² to `OLS_Regs.xlsx` with `putexcel`.

### `updated_OLS_Regs.do`
The main Stata working file. It is organised in sections (`//#` bookmarks) and meant to be run section by section, not top to bottom.

- **Setup:** installs the required SSC packages (`reghdfe`, `ftools`, `outreg2`, `rdrobust`, `rddensity`, `heatplot`, `palettes`, `colrspace`) and imports the society data.
- **Variables:** builds the amenity "families" used throughout the project:
  - `has_security`: gate, general security, guards, wall, cameras, checkpoints or patrol
  - `has_rec`: parks, public amenities, commercial areas or community centres/clubs
  - `has_water`, `has_electricity`, `resid_util` (gas, sewage, general utilities) and `has_util`
  - `has_QOL`: healthcare, roads/transport, governance or education

  Also builds `ln_area`, 14 city dummies (`in_lahore` … `in_sialkot`), a `DHA` dummy and city fixed-effect identifiers.
- **Descriptive stats:** area, sub-society share, key amenities and observations by city, exported to CSV.
- **Regressions:** a long sequence of LPMs of gated entrance and `has_security` on amenities. Variants include main societies only vs including sub-societies, city dummies, `xtreg` fixed effects, post-LASSO selected regressors, DHA dummy and log area. Results are exported with `etable` (`present_results.xlsx`, `newdummyregs.xlsx`, `DHAdummyregs.xlsx`, `distanceregs.xlsx`, `intermediatepresentation.docx`, `familyregs.xlsx`).
- **Family regressions with city FE:** each amenity family regressed on the others with `reghdfe`, absorbing city and clustering by city (`newfes12.xlsx`).
- **Mean imputation:** replaces missing amenity indicators with their sample means. Replaces missing or zero areas with the city mean area and rebuilds `ln_area`. Builds the imputed families (`has_security_imp`, `has_rec_imp`, …) and runs the imputed family regression (`imputedamens.xlsx`).
- **Correlation matrices:** raw pairwise correlations (Panel A) and pairwise regressions with controls and city FE (Panel B), for imputed and non-imputed data. Heatmaps are saved as `corr_raw.png`, `corr_controls.png` and `corr_controls_sig.png`.
- **Heterogeneity (first attempt):** the same matrices city by city, plus a test of whether slopes differ across cities. Outputs are `corr_raw_by_city.png`, `corr_controls_by_city.png`, `heterogeneity_pvalues.png` and `city_pairs.csv`/`.xlsx`.

### `amenity_matrices.do`
Clean, standalone version of the amenity "probability matrix". **Run after the mean-imputation section of `updated_OLS_Regs.do`.**
- Covers 7 amenity families: religious, recreation, water, electricity, QOL, residential utilities and security.
- **Panel A:** raw correlations with p-values, lower triangle only.
- **Panel B:** each pair estimated once (row amenity on column amenity) with `reghdfe`. Controls are sub-society, DHA and log area, with city fixed effects and SEs clustered by city.
- Saves heatmaps (`heat_corr.png`, `heat_corr_sig.png`, `heat_b.png`, `heat_b_sig.png`; the `_sig` versions show only p < 0.10), `amenity_matrices.xlsx` (one sheet per matrix) and `amenity_matrix_cells.xlsx` (long format).

### `amenity_matrices_by_city.do`
Same design as `amenity_matrices.do`, estimated **separately for each city** with at least 30 sectors in the sample. Uses robust SEs because there is no FE within a single city.
- Adds a heterogeneity test for each pair: an interaction of the regressor with city and a joint F-test that slopes are equal across cities.
- Saves combined city heatmaps (`heat_bycity_*.png`), `heat_heterogeneity_pvalues.png` and `amenity_matrices_by_city.xlsx` (sheets *by_city* and *heterogeneity*).

---

## 4. R analysis

### `security_analysis.R`
Examines how "gated" is defined, using the 296 societies with a Zameen area guide.
- Counts how many of seven security features each society mentions: gated entrance, general security, guards, boundary wall, CCTV, checkpoints and patrol.
- Computes the share of societies counted as gated under four definitions, from the broadest (any feature) to the strictest (gate, wall and guards).
- Compares how often each other security feature appears in societies with and without a gated entrance.
- Outputs are written to `security_output/`: `security_feature_count.csv`, `gated_by_definition.csv`/`.png` and `features_with_without_gate.csv`/`.png`.

### `distance_analysis.R`
Tests whether societies are more likely to advertise healthcare or education when public facilities are far away.
1. Takes a point inside each society boundary and computes its distance to the city centre and its coordinates.
2. Reads `gov_list_checked.xlsx` and splits facilities into government and private. Private facilities are kept only if they lie outside every society.
3. Computes each society's distance to the nearest government hospital, private hospital, government university/college and private university/college. Distances over 50 km are set to missing.
4. Runs five `fixest` specifications each for healthcare and education. The specifications add, in turn: government distance alone; society controls with city FE; location controls; private distance; and both distances.
5. Saves LaTeX tables to `distance_output/healthcare_distance.tex` and `education_distance.tex`.

### `hedonic_regression.R`
Hedonic price regressions on the Zameen listings.
1. Repeats the society location and facility-distance steps from `distance_analysis.R`.
2. Adds the team's amenity families and controls, plus the log number of plots for sale as a proxy for society size.
3. Reads *Listings used* from `zameen_listings__check.xlsx`. It recovers the listing month from "Added: … ago" and codes nine plot features from the title: possession, corner, park facing, main road/boulevard, balloted, file, developed, disputed and instalment plan.
4. Regresses log price on amenity families, log plot size and plot features, with city and year×month fixed effects and SEs clustered by society. Column 2 adds society controls; column 3 adds the facility distances and the size proxy.
5. Saves `hedonic_output/hedonic_regression.xlsx` and `.tex`.

### `india_security_amenity_analysis.R`
Repeats the security and amenity-matrix analysis for India using the Square Yards output.
- Keeps projects with an amenity list (4,457) and codes the same seven security features from amenity labels.
- Reports the share counted as gated under the four Pakistan definitions (`india_gated_by_definition.csv`).
- Defines security as two or more features and builds six families (Square Yards has no religious sites).
- Panel A shows raw correlations. Panel B shows pairwise regressions with city FE and HC1 robust SEs (`india_pairwise_regressions.csv`).
- Draws `india_amenity_matrix.png`. All outputs go to `india_output/`.

---

## 5. Count analysis (Python)

These two scripts count facilities (hospitals, universities, …) on either side of society/sector borders and compare land just inside the borders with land just outside. The comparison is descriptive: it is not a regression discontinuity design and should not be read as a causal estimate.

The scripts run locally. Outputs hold counts, codes and estimates but **no coordinates**; city names are replaced by `city_k` codes, with the key written to `city_key.local.txt`, which should stay local. Each script accepts `--list-columns` to inspect inputs and `--plot` to draw figures.

Install the requirements with:
`pip install geopandas pandas numpy shapely scipy pyogrio openpyxl matplotlib`

### `inout_points_rd.py`
Compares facility density (facilities per km²) inside vs outside sector borders.
- Cuts land near the edge of the sector-covered area into grid cells (default 200 m). Cells crossing the border are split into inside and outside pieces.
- For each piece, computes facilities per km² and a signed distance to the border (+ inside, − outside). Only edges facing non-sector land count.
- Within a band around the border (default 1 km each side), fits a linear trend in distance on each side, weighted by land area. It reports the inside-minus-outside difference in density at the border, with SEs clustered by ~500 m border stretch.
- Variants:
  - main: border-stretch fixed effects
  - also: excluding land within 100 m of the border, city fixed effects, half and double the band
  - placebo borders on each side
  - one estimate per city
- Writes `results.csv`, `raw_density.csv` (facilities, land area and density on each side, with no fitting), `bins.csv`, `units.csv` and the figures `rdplot*.png`.

### `inout_points_rd_dual.py`
Extended version of `inout_points_rd.py`. (Its docstring still refers to itself as `inout_points_rd.py`.) It runs two comparisons:
1. **Density**: the same density comparison as above.
2. **Count**: the plain number of facilities inside vs outside within the band. Inside and outside counts are paired within each border stretch and tested with a t-test across stretches. It flags cases where land is unevenly split between the two sides, since the side with more land can hold more facilities.

It adds `--workers` and `--tile-cells` to speed up processing. Outputs are prefixed with the label, e.g. `hospitals_density_results.csv` and `hospitals_count_results.csv`.

---

## 6. Facility-type regression discontinuity (Python)

Same confidentiality rules and options (`--list-columns`, `--plot`) as the count analysis. It also needs `statsmodels` for the logit check.

### `facility_type_rd_v_final.py`
Facility-type RD: are facilities just inside sector borders more likely to be **private** than those just outside? (Its docstring refers to it as `facility_type_rd.py`.)
- Unit of observation: one row per facility. The outcome is 1 if private, from a yes/no government column (`--gov-col`).
- Model: `Private = a + tau*Inside + b*Dist + g*(Inside × Dist) [+ city FE]` within the band (default 1.5 km). `tau` is the jump.
- Specifications:
  - headline: city FE
  - variants: no FE, border-stretch FE, donut, half and double bandwidth, other polynomial order
  - checks: logit average marginal effect, placebo borders
  - one estimate per city
- Options: filter facility types (`--type-col`/`--keep`), drop rows (e.g. military) with `--drop-col`/`--drop`, set the polynomial order (`--poly`) and the kernel (`--kernel`).
- Writes `*_type_results.csv`, `*_type_coefficients.csv` (every coefficient), `*_type_regtable.csv`, `*_type_bins.csv`, `*_type_facilities.csv` and `*_type_rdplot*.png`.

---

## 7. GIS utilities (Python)

### `points_to_gis.py`
Converts a table of facility coordinates (Excel or CSV) into a point layer (GeoPackage or GeoJSON, EPSG:4326) that QGIS can open.
- Detects longitude and latitude columns automatically, and keeps every other column as an attribute.
- Optional `--type-col`/`--keep` filter.
- `--check-against sectors.geojson` checks that the points land near the sector layer and swaps lon/lat if the swapped version fits better. This matters in Pakistan, where longitudes below 90 still look like valid latitudes.

### `points_to_gis_filter.py`
Same as `points_to_gis.py`, but keeps only rows whose flag column matches a value (default `no`). For example, `--flag-col "In sector"` exports only facilities outside sectors. Blank cells never count as "no".

### `attach_flag_positional.py`
Adds one binary column from a CSV to a GeoJSON **by row order**: row 1 goes to feature 1, and so on. It edits the GeoJSON as raw JSON so existing properties, order and precision are untouched.

A positional join cannot catch rows that are out of order, so the script guards against that:
- It stops if the row count and feature count differ.
- It detects a header row by count.
- It offers `--verify-against`, which compares a shared ID column row by row.

It recognises common true/false/blank spellings. Output defaults to `with_flag.geojson`.

### `compare_by_binary.py`
General tool for comparing feature **size** between the two groups of a binary variable in any vector file (GeoJSON, GPKG, shapefile, …).
- `--inspect` describes an unfamiliar file and suggests which columns look like binary flags and which look like element types.
- Compares within strata, never across them. Strata are defined by geometry type (area for polygons, length for lines) and, optionally, by an element-type column (`--element-col`). It checks for compositional (Simpson's paradox) differences with a chi-square test.
- Recomputes sizes in an equal-area projection (EPSG:6933) rather than trusting existing area columns.
- The headline test is a Welch t-test on **log** sizes, reported as a ratio. It also runs Mann-Whitney and Kolmogorov-Smirnov tests and applies Benjamini-Hochberg q-values across strata.
- Writes `all_comparisons_{var}.csv`, `composition_{var}.csv`, per-stratum summaries and tests, and optional plots, to `output/comparisons/`.

### `DO_NOT_USE_compare_by_binary_csv_.py`
**Deprecated.** A CSV version of `compare_by_binary.py` that builds geometry from a coordinate column (e.g. bounding boxes like `[lon lat lon lat]`). It also supports grouping on several flags at once (`--vars`, `--min-true`). Its own notes explain why it should not be relied on: bounding-box areas can badly misstate size for elongated or rotated features. Use `compare_by_binary.py` on real geometry instead.

### `New Scrapings`
An empty file (a single blank line). It contains no code.

---

## Suggested run order

1. `scraping_hospitals_universities.R` → hand-check → `gov_list_checked.xlsx`
2. `scraping_zameen_listings.R`
3. `fix_boundaries.R` (not in repo) → `data_coverage_corrected.R`
4. `updated_OLS_Regs.do` (variables → mean imputation) → `amenity_matrices.do` → `amenity_matrices_by_city.do`
5. `security_analysis.R`, `distance_analysis.R`, `hedonic_regression.R`
6. `scraping_square_yards.R` → `india_security_amenity_analysis.R`
7. `points_to_gis*.py` to build facility layers → `inout_points_rd_dual.py` / `facility_type_rd_v_final.py`

## Before running

- **Paths are hard-coded.** The R scripts use `C:/Gated comm` (marked `# <-- CHANGE`) and the Stata files use `C:\Users\willi\Downloads`. Update them for your machine.
- **Missing helper scripts.** `distance_analysis.R` and `hedonic_regression.R` call `source("families.R")`, and `data_coverage_corrected.R` needs the output of `fix_boundaries.R`. Neither helper script is in this repository.
- **`updated_OLS_Regs.do` is a working log.** It contains scratch lines (e.g. `xi: reg y x i.city`) and multiple `import` commands at the top. Run the section you need rather than the whole file.
- **R packages:** `tidyverse`, `sf`, `fixest`, `readxl`, `writexl`, `rvest`, `httr`, `osmdata`.
- **Stata packages:** `reghdfe`, `ftools`, `estout`, `outreg2`, `heatplot`, `palettes`, `colrspace`.

---

## QGIS setup (for viewing the spatial data)

1. Download [QGIS](https://qgis.org/download/) and accept the recommended supplements. During setup, keep the default options. When asked which client to install, choose only QGIS.
2. From the project Dropbox, download:
   - the society GeoJSON file (data section)
   - `gadm_410-levels` (QGIS Project Files and Related Data section). It is large, but useful for country and district context.
   - the QGIS project file "Gated Communities Visualization" (same section)
3. Open the project in QGIS. When it asks for the source of each of the three layers, point it to the matching files. The country and county layers are both inside `gadm_410-levels.gpkg`.

