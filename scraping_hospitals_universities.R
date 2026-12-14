# =============================================================================
# Scraping of hospitals and universities
#
# What this code does:
# 1. Downloads hospitals, universities and colleges from OpenStreetMap within
#    about 50 km of each of the 14 city centres.
# 2. Assigns each place to its nearest city and records its distance from the
#    city centre.
# 3. Makes a first guess of who runs each place (government, military or
#    private) from its operator tag and the words in its name.
# 4. Saves the list as hospitals_universities_review.xlsx for checking. The
#    final classification was then completed by hand with AI assistance and
#    saved as gov_list_checked.xlsx.
# =============================================================================


# ---- 0. Packages -------------------------------------------------------------
options(install.packages.check.source = "no")
pkgs <- c("tidyverse", "sf", "osmdata", "writexl", "readxl")
missing_pkgs <- pkgs[!pkgs %in% rownames(installed.packages())]
if (length(missing_pkgs) > 0) install.packages(missing_pkgs, type = "binary")
library(tidyverse); library(sf); library(osmdata); library(writexl); library(readxl)
sf_use_s2(TRUE)


# ---- 1. Folders and files ----------------------------------------------------
project_dir  <- "C:/Gated comm"                                                         # <-- CHANGE
stopifnot(dir.exists(project_dir))
setwd(project_dir)


# ---- 2. Cities and search areas ----------------------------------------------
centers <- tribble(
  ~city,        ~lon,    ~lat,
  "lahore",     74.3436, 31.5497,  "karachi",    67.0011, 24.8607,
  "islamabad",  73.0479, 33.6844,  "rawalpindi", 73.0169, 33.5651,
  "faisalabad", 73.1350, 31.4504,  "multan",     71.5249, 30.1575,
  "peshawar",   71.5249, 34.0151,  "gujranwala", 74.1945, 32.1877,
  "sialkot",    74.5229, 32.4945,  "hyderabad",  68.3578, 25.3960,
  "gwadar",     62.3225, 25.1264,  "bahawalpur", 71.6911, 29.3544,
  "sargodha",   72.6861, 32.0740,  "sahiwal",    73.1114, 30.6682)


# ---- 3. Download from OpenStreetMap (cached per city) ------------------------
servers <- c("https://overpass-api.de/api/interpreter",
             "https://overpass.private.coffee/api/interpreter",
             "https://overpass.kumi.systems/api/interpreter",
             "https://maps.mail.ru/osm/tools/overpass/api/interpreter")
dir.create("osm_cache", showWarnings = FALSE)
keep <- c("osm_id", "name", "name:en", "operator", "operator:type", "amenity")

get_osm <- function(lon, lat, value, half = 0.5) {
  bb <- c(lon - half, lat - half, lon + half, lat + half)
  res <- NULL
  for (srv in servers) {
    options(overpass_url = srv)
    res <- tryCatch(opq(bbox = bb, timeout = 300) %>% add_osm_feature(key = "amenity", value = value) %>%
                      osmdata_sf() %>% unique_osmdata(),
                    error = function(e) { message("  ", srv, " failed: ", conditionMessage(e)); NULL })
    if (!is.null(res)) break
    Sys.sleep(10)
  }
  if (is.null(res)) return(NULL)
  pieces <- list(node = res$osm_points, way = res$osm_polygons, relation = res$osm_multipolygons)
  pieces <- compact(imap(pieces, function(x, type) {
    if (is.null(x) || nrow(x) == 0) return(NULL)
    for (k in setdiff(keep, names(x))) x[[k]] <- NA_character_
    pts <- suppressWarnings(st_point_on_surface(st_geometry(x)))      # one point per place
    st_sf(st_drop_geometry(x)[, keep], osm_type = type, geometry = pts)
  }))
  if (length(pieces) == 0) return(NULL)
  out <- do.call(rbind, pieces)
  out[!is.na(out$name) | !is.na(out$`name:en`), ]                   # drop unnamed places
}

download_all <- function(value) {
  parts <- map(seq_len(nrow(centers)), function(i) {
    cache <- file.path("osm_cache", paste0(value, "_", centers$city[i], ".rds"))
    if (file.exists(cache)) return(readRDS(cache))
    message("Downloading ", value, " around ", centers$city[i])
    x <- get_osm(centers$lon[i], centers$lat[i], value); Sys.sleep(5)
    if (is.null(x)) { message("  FAILED: run again later"); return(NULL) }
    saveRDS(x, cache); x
  })
  out <- do.call(rbind, compact(parts))
  out[!duplicated(out$osm_id), ]                                     # Islamabad/Rawalpindi overlap
}

hosp_raw <- download_all("hospital")
univ_raw <- rbind(download_all("university"), download_all("college"))
univ_raw <- univ_raw[!duplicated(univ_raw$osm_id), ]


# ---- 4. Nearest city and distance to its centre ------------------------------
centers_sf <- st_as_sf(centers, coords = c("lon", "lat"), crs = 4326)
assign_city <- function(x) {
  nn <- st_nearest_feature(x, centers_sf)
  x$city <- centers$city[nn]
  x$dist_city_center_km <- as.numeric(st_distance(x, centers_sf[nn, ], by_element = TRUE)) / 1000
  x
}
hosp <- assign_city(hosp_raw)
univ <- assign_city(univ_raw)


# ---- 5. First guess: government, military or private -------------------------
gov_operator  <- "govt|government|punjab|sindh|khyber|balochistan|federal|ministry|health department|public"
gov_hosp_name <- paste(
  "\\bgovt\\b|government|\\bdhq\\b|\\bthq\\b|district head ?quarters?|tehsil head ?quarters?",
  "teaching hospital|civil hospital|services hospital|\\bpims\\b|polyclinic|federal government",
  "\\brhc\\b|\\bbhu\\b|rural health|basic health|municipal|\\bkmc\\b|\\bcda\\b",
  # well-known public hospitals whose names carry no keyword
  "^civil\\b|civil dispensary|\\(civil\\)|allied hospital|jinnah hospital|holy family|lady aitchison|lady reading|nishtar",
  sep = "|")
gov_univ_name <- paste(
  "\\bgovt\\b|government",
  # public universities and their campuses (from the HEC public-sector list)
  "\\buet\\b|engineering and technology|\\bnust\\b|\\bnuml\\b|modern languages|comsats|virtual university",
  "allama iqbal open|\\bned\\b|mehran university|dawood university|king edward|fatima jinnah",
  "lahore college for women|arid agriculture|university of agriculture|university college of agriculture",
  "\\bmns\\b|nawaz shar[ie]e?f university|gc university|punjab university|information technology university",
  "international islamic|rachna college|sharif college of engineering|national agriculture research",
  sep = "|")
military     <- "\\bcmh\\b|combined military|military|army|\\bpaf\\b|navy|naval|\\bpns\\b|cantonment|\\bcantt\\b"
private_hint <- "\\bpvt\\b|private|clinic|international|medical (centre|center|complex)|\\bltd\\b|trust"

classify <- function(x, name_rule) {
  nm  <- str_to_lower(coalesce(x$`name:en`, x$name))
  op  <- str_to_lower(coalesce(x$operator, ""))
  opt <- str_to_lower(coalesce(x$`operator:type`, ""))
  x$gov_guess <- case_when(
    opt %in% c("government", "public")                     ~ "government (operator)",
    str_detect(op, gov_operator)                           ~ "government (operator)",
    str_detect(nm, military) | str_detect(op, military)    ~ "military (public)",
    str_detect(nm, name_rule)                              ~ "probably government (name)",
    opt %in% c("private", "ngo", "religious", "community") ~ opt,
    str_detect(nm, private_hint)                           ~ "probably private",
    TRUE                                                   ~ "unknown")
  x
}
hosp <- classify(hosp, gov_hosp_name)
univ <- classify(univ, gov_univ_name)


# ---- 6. Export for checking --------------------------------------------------
to_sheet <- function(x) {
  xy <- st_coordinates(x)
  st_drop_geometry(x) %>%
    mutate(name = coalesce(`name:en`, name), name_local = name, type = amenity,
           operator_type = `operator:type`, lat = xy[, 2], lon = xy[, 1],
           osm_link = paste0("https://www.openstreetmap.org/", osm_type, "/", osm_id),
           level = if_else(str_detect(str_to_lower(name), "universit"), "university", "college"),
           government_final = NA_character_) %>%     # filled in by the AI-assisted pass and hand check
    select(city, name, name_local, type, operator, operator_type, gov_guess, government_final,
           dist_city_center_km, lat, lon, osm_link, level) %>%
    arrange(city, gov_guess, name)
}
write_xlsx(list(Hospitals = select(to_sheet(hosp), -level), Universities = to_sheet(univ)),
           "hospitals_universities_review.xlsx")
st_write(hosp, "osm_hospitals.geojson", delete_dsn = TRUE, quiet = TRUE)
st_write(univ, "osm_universities.geojson", delete_dsn = TRUE, quiet = TRUE)

# The classification is completed outside R (AI-assisted pass and hand check)
# and saved as gov_list_checked.xlsx, which the distance code uses.
