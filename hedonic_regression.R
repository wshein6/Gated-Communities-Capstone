# =============================================================================
# Hedonic regression
#
# What this code does:
# 1. Finds a point inside each society, its distance to the city centre, its
#    latitude and longitude, and its distance to the nearest government and
#    private hospital and university or college.
# 2. Builds the amenity families, DHA, sub-society and log area for the team
#    sample, and adds the log number of plots for sale in each society as a
#    proxy for society size.
# 3. Reads the listings used from zameen_listings__check.xlsx and, from each listing, takes the month it
#    was listed (from "Added: 3 weeks ago") and nine plot features from its title
#    (possession, corner, park facing, main road or boulevard, balloted, file,
#    developed, disputed, instalment plan).
# 4. Regresses the log price of each plot on the amenity families, log plot
#    size and the plot features, with city and listing-month fixed effects and
#    standard errors clustered by society. Column 2 adds society controls;
#    column 3 adds the distances and the size proxy.
# 5. Saves the regression table.
# =============================================================================

library(tidyverse); library(sf); library(fixest); library(readxl); library(writexl)
sf_use_s2(TRUE)

project_dir <- "C:/Gated comm"                                           # <-- CHANGE
setwd(project_dir)
source("families.R")              # team file: amenity families, sample, DHA, sub-society, area
dir.create("hedonic_output", showWarnings = FALSE)


# ---- 1. Society location and distances ----------------------------------------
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


# ---- 2. Society variables and the size proxy -------------------------------------
team <- geo %>% st_drop_geometry() %>% as_tibble() %>%
  mutate(dist_center_km = ifelse(usable, dist, NA_real_),
         soc_lon = ifelse(usable, xy[, 1], NA_real_), soc_lat = ifelse(usable, xy[, 2], NA_real_),
         assigned_id = as.character(assigned_id)) %>%
  add_team_families() %>% use_team_area(project_dir) %>%
  filter(team_sample)

counts <- read_excel("zameen_listings__check.xlsx", sheet = "Society prices") %>%
  transmute(assigned_id = as.character(assigned_id), ln_for_sale = log(n_plots_for_sale))
team <- team %>% left_join(counts, by = "assigned_id")


# ---- 3. Listings: listing month and plot features ----------------------------------
fam_vars  <- c("has_security", "has_rec", "has_water", "has_electricity", "resid_util", "has_QOL", "religious_sites")
ctrl      <- c("ln_area", "dist_center_km", "DHA", "subsoc", "soc_lat", "soc_lon")
dist_v    <- c("km_gov_hosp", "km_priv_hosp", "km_gov_univ", "km_priv_univ")
features  <- c(possession     = "possess?ion",
               corner         = "corner",
               park_facing    = "park ?facing|facing park|near park|park view|park ?face",
               main_boulevard = "main road|boulevard|main avenue|commercial facing",
               balloted       = "balloted",
               file           = "\\bfiles?\\b|allocation|affidavit",
               developed      = "develop|dues (clear|paid)|ready|transfer",
               disputed       = "disput|non[- ]?possession",
               installment    = "install?ments?|instalments?")
plot_feat <- names(features)

L <- read_excel("zameen_listings__check.xlsx", sheet = "Listings used") %>%
  mutate(assigned_id = as.character(assigned_id), scraped_on = as.Date(scraped_on),
         link = ifelse(str_starts(link, "http"), link, paste0("https://www.zameen.com", link)))

# month listed: scrape date minus the age shown in "Added: ... ago"
age  <- str_match(L$added, "(\\d+)\\s+(minute|hour|day|week|month)")
days <- round(as.numeric(age[, 2]) * c(minute = 0, hour = 0, day = 1, week = 7, month = 30.44)[age[, 3]])
listed <- as.Date(L$scraped_on) - days
L <- L %>% mutate(list_year = as.integer(format(listed, "%Y")), list_month = as.integer(format(listed, "%m")))

# plot features: 1 if the title mentions them
title <- str_to_lower(coalesce(L$title, ""))
for (f in plot_feat) L[[f]] <- as.integer(str_detect(title, features[[f]]))

L <- L %>%
  select(-any_of("city")) %>%
  inner_join(team %>% select(assigned_id, city, ln_for_sale, all_of(c(fam_vars, ctrl, dist_v))), by = "assigned_id") %>%
  mutate(log_price = log(price_pkr), log_plot = log(area_marla)) %>%
  filter(is.finite(log_price), price_pkr > 0, is.finite(log_plot), area_marla > 0,
         !is.na(list_year), !is.na(list_month), if_all(all_of(ctrl), ~ !is.na(.x)))
L3 <- L %>% filter(if_all(all_of(c(dist_v, "ln_for_sale")), ~ !is.na(.x)))
cat("Listings:", nrow(L), "| societies:", n_distinct(L$assigned_id), "\n")     # 11,680 and 171


# ---- 4. Regressions ------------------------------------------------------------------
fe <- "city + list_year^list_month"
f  <- function(rhs) as.formula(paste("log_price ~", paste(rhs, collapse = " + "), "|", fe))
res <- list(
  "(1)" = feols(f(c(fam_vars, "log_plot", plot_feat)), L, cluster = ~assigned_id),
  "(2)" = feols(f(c(fam_vars, "log_plot", plot_feat, ctrl)), L, cluster = ~assigned_id),
  "(3)" = feols(f(c(fam_vars, "log_plot", plot_feat, ctrl, dist_v, "ln_for_sale")), L3, cluster = ~assigned_id))

dict <- c(fam_labels, log_price = "Log plot price", log_plot = "Log plot size (marla)",
          ln_area = "Log society area", dist_center_km = "Km to city centre", DHA = "DHA",
          subsoc = "Sub-society", soc_lat = "Latitude", soc_lon = "Longitude",
          km_gov_hosp = "Km to govt hospital", km_priv_hosp = "Km to private hospital",
          km_gov_univ = "Km to govt university", km_priv_univ = "Km to private university",
          ln_for_sale = "Log plots per society (proxy)",
          possession = "Possession", corner = "Corner plot", park_facing = "Park facing",
          main_boulevard = "Main road / boulevard", balloted = "Balloted",
          file = "File (not yet allotted)", developed = "Developed / dues clear",
          disputed = "Disputed", installment = "Instalment plan",
          city = "City", "list_year^list_month" = "Year x month")
stars <- c("***" = 0.01, "**" = 0.05, "*" = 0.1)
etable(res, dict = dict, signif.code = stars, fitstat = ~ n + r2)


# ---- 5. Save ----------------------------------------------------------------------------
tab <- as.data.frame(etable(res, dict = dict, signif.code = stars, fitstat = ~ n + r2))
names(tab) <- make.unique(ifelse(names(tab) == "", "term", names(tab)))
write_xlsx(list("Hedonic regression" = tab), "hedonic_output/hedonic_regression.xlsx")
etable(res, dict = dict, signif.code = stars, fitstat = ~ n + r2, tex = TRUE,
       title = "Hedonic regressions: log plot price",
       file = "hedonic_output/hedonic_regression.tex", replace = TRUE)
cat("\nSaved the regression table in hedonic_output/\n")
