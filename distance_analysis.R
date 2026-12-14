# =============================================================================
# Distance analysis
#
# What this code does:
# 1. Finds a point inside each society's boundary, its distance to the city
#    centre, and its latitude and longitude.
# 2. Reads the final list of hospitals and universities (gov_list_checked.xlsx)
#    and splits them into government and private. Private facilities are kept
#    only if they lie outside every society.
# 3. Measures the distance from each society to the nearest government hospital,
#    private hospital, government university or college, and private university
#    or college. Distances over 50 km are treated as missing.
# 4. Runs the healthcare regressions: does a society mention healthcare, by
#    distance to the nearest government and private hospital.
# 5. Runs the education regressions: does a society mention education, by
#    distance to the nearest government and private university or college.
# =============================================================================

library(tidyverse); library(sf); library(fixest); library(readxl)
sf_use_s2(TRUE)

project_dir <- "C:/Gated comm"                                           # <-- CHANGE
setwd(project_dir)
source("families.R")              # team file: sample, DHA, sub-society and society area
dir.create("distance_output", showWarnings = FALSE)


# ---- 1. A point inside each society, distance to the city centre ----------------
society_file <- "society_data_shifted_minbounds_area_guides_public_goods_cleaned.geojson"
fixed_file   <- "society_data_fixed_boundaries.geojson"
geo <- st_read(if (file.exists(fixed_file)) fixed_file else society_file, quiet = TRUE) %>% st_make_valid()

centers <- tribble(~city, ~lon, ~lat,
  "lahore", 74.3436, 31.5497, "karachi", 67.0011, 24.8607, "islamabad", 73.0479, 33.6844,
  "rawalpindi", 73.0169, 33.5651, "faisalabad", 73.1350, 31.4504, "multan", 71.5249, 30.1575,
  "peshawar", 71.5249, 34.0151, "gujranwala", 74.1945, 32.1877, "sialkot", 74.5229, 32.4945,
  "hyderabad", 68.3578, 25.3960, "gwadar", 62.3225, 25.1264, "bahawalpur", 71.6911, 29.3544,
  "sargodha", 72.6861, 32.0740, "sahiwal", 73.1114, 30.6682)
cs <- st_as_sf(centers, coords = c("lon", "lat"), crs = 4326)

empty <- st_is_empty(geo)
pts   <- suppressWarnings(st_point_on_surface(st_geometry(geo)))
m     <- match(geo$city, centers$city)
ok    <- !empty & !is.na(m)
xy    <- matrix(NA_real_, nrow(geo), 2)
xy[ok, ] <- st_coordinates(pts[ok])
dist  <- rep(NA_real_, nrow(geo))
dist[ok] <- as.numeric(st_distance(pts[ok], st_geometry(cs)[m[ok]], by_element = TRUE)) / 1000
usable <- ok & dist <= 80


# ---- 2. Government and private hospitals and universities ------------------------
polys <- geo[!empty, ]
load_places <- function(sheet) {
  read_excel("gov_list_checked.xlsx", sheet = sheet) %>%
    mutate(lat = suppressWarnings(as.numeric(lat)), lon = suppressWarnings(as.numeric(lon)),
           gf  = str_to_lower(str_trim(government_final)),
           not_real = str_detect(coalesce(`Sub-type`, ""),
                                 regex("not a hospital|not higher|building", ignore_case = TRUE)),
           group = case_when(gf == "yes" ~ "Government", gf == "military" ~ "Military",
                             !not_real ~ "Private", TRUE ~ "Not a facility")) %>%
    filter(!is.na(lat), !is.na(lon)) %>%
    st_as_sf(coords = c("lon", "lat"), crs = 4326) %>%
    mutate(inside_society = lengths(st_intersects(., polys)) > 0)
}
hosp <- load_places("Hospitals")
univ <- load_places("Universities")


# ---- 3. Distance to the nearest facility of each kind ---------------------------
nearest_km <- function(targets) {
  km <- rep(NA_real_, nrow(geo))
  nn <- st_nearest_feature(pts[usable], targets)
  km[usable] <- as.numeric(st_distance(pts[usable], st_geometry(targets)[nn], by_element = TRUE)) / 1000
  ifelse(km > 50, NA_real_, km)
}
geo$km_gov_hosp  <- nearest_km(filter(hosp, group == "Government"))
geo$km_priv_hosp <- nearest_km(filter(hosp, group == "Private", !inside_society))
geo$km_gov_univ  <- nearest_km(filter(univ, group == "Government"))
geo$km_priv_univ <- nearest_km(filter(univ, group == "Private", !inside_society))

soc <- geo %>% st_drop_geometry() %>% as_tibble() %>%
  mutate(dist_center_km = ifelse(usable, dist, NA_real_),
         soc_lon = ifelse(usable, xy[, 1], NA_real_), soc_lat = ifelse(usable, xy[, 2], NA_real_),
         assigned_id = as.character(assigned_id)) %>%
  add_team_families() %>% use_team_area(project_dir) %>%
  filter(team_sample) %>%
  filter(if_all(c(km_gov_hosp, km_priv_hosp, km_gov_univ, km_priv_univ), ~ !is.na(.x))) %>%
  mutate(healthcare = coalesce(as.numeric(healthcare), 0),
         education  = coalesce(as.numeric(education), 0))
cat(nrow(soc), "societies in the regressions\n")   # 179


# ---- 4 and 5. Regressions ---------------------------------------------------------
# (1) distance to the government facility only
# (2) + log area, DHA, sub-society, city fixed effects
# (3) + distance to city centre, latitude, longitude
# (4) distance to the private facility with all controls
# (5) both distances with all controls
controls <- "ln_area + DHA + subsoc"
location <- "dist_center_km + soc_lat + soc_lon"
run_set <- function(y, govt, priv) {
  list(
    "(1)" = feols(as.formula(paste(y, "~", govt)), soc, vcov = "iid"),
    "(2)" = feols(as.formula(paste(y, "~", govt, "+", controls, "| city")), soc, vcov = "iid"),
    "(3)" = feols(as.formula(paste(y, "~", govt, "+", controls, "+", location, "| city")), soc, vcov = "iid"),
    "(4)" = feols(as.formula(paste(y, "~", priv, "+", controls, "+", location, "| city")), soc, vcov = "iid"),
    "(5)" = feols(as.formula(paste(y, "~", govt, "+", priv, "+", controls, "+", location, "| city")), soc, vcov = "iid"))
}
health <- run_set("healthcare", "km_gov_hosp", "km_priv_hosp")
educ   <- run_set("education",  "km_gov_univ", "km_priv_univ")

labels <- c(healthcare = "Has healthcare", education = "Has education",
            km_gov_hosp = "Km to nearest govt hospital", km_priv_hosp = "Km to nearest private hospital",
            km_gov_univ = "Km to nearest govt university", km_priv_univ = "Km to nearest private university",
            ln_area = "Log area", DHA = "DHA", subsoc = "Sub-society",
            dist_center_km = "Km to city centre", soc_lat = "Latitude", soc_lon = "Longitude")
stars <- c("***" = 0.01, "**" = 0.05, "*" = 0.1)

etable(health, dict = labels, signif.code = stars)
etable(educ,   dict = labels, signif.code = stars)

etable(health, dict = labels, signif.code = stars, tex = TRUE,
       title = "Healthcare provision and distance to the nearest hospital",
       file = "distance_output/healthcare_distance.tex", replace = TRUE)
etable(educ, dict = labels, signif.code = stars, tex = TRUE,
       title = "Education provision and distance to the nearest university or college",
       file = "distance_output/education_distance.tex", replace = TRUE)

cat("\nSaved both regression tables in distance_output/\n")
