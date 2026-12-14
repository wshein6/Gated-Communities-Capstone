# =============================================================================
# Scraping of Square Yards projects (India)
#
# What this code does:
# 1. Collects the links to all new and ready-to-move housing projects listed on
#    Square Yards for Gurgaon, Noida, Delhi and Mumbai.
# 2. Opens each project page and records its name, locality, land area, units,
#    price, status, amenity list and nearby hospitals and schools.
# 3. Saves the projects (sy_projects.csv), one row per project and amenity
#    (sy_amenities_long.csv) and the nearby places (sy_nearby.csv).
# 4. Groups each project's amenities into the same families as the Pakistan
#    analysis and saves sy_projects_families.csv.
# =============================================================================

library(tidyverse); library(rvest); library(httr)

out_dir <- "C:/Gated comm/replication"                                   # <-- CHANGE
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
setwd(out_dir)

TEST_MODE    <- FALSE       # TRUE = one list page and five projects only
WAIT_SECONDS <- 4
MAX_PAGES    <- 60          # list pages per city and type (about 25 projects per page)
cities       <- c("gurgaon", "noida", "delhi", "mumbai")
list_types   <- c("new-projects-in", "ready-to-move-projects-in")
if (TEST_MODE) { cities <- cities[1:2]; MAX_PAGES <- 1 }


# ---- helpers ------------------------------------------------------------------
fetch <- function(url) {
  r <- tryCatch(GET(url, user_agent("Mozilla/5.0 (academic research; Boston University)"), timeout(30)),
                error = function(e) NULL)
  Sys.sleep(WAIT_SECONDS)
  if (is.null(r) || status_code(r) != 200) return(NULL)
  list(raw = content(r, as = "text", encoding = "UTF-8"))
}
first <- function(x) if (length(x) == 0 || all(is.na(x))) NA_character_ else x[!is.na(x)][1]
grab  <- function(txt, pattern) first(str_match(txt, regex(pattern, ignore_case = TRUE))[, 2])
num   <- function(x) suppressWarnings(as.numeric(str_replace_all(x, ",", "")))


# ---- Step 1: project links from city list pages ----------------------------------
links_file <- "sy_project_links.csv"
if (!file.exists(links_file) || TEST_MODE) {
  links <- tibble()
  for (city in cities) for (lt in list_types) for (p in seq_len(MAX_PAGES)) {
    url <- paste0("https://www.squareyards.com/", lt, "-", city, if (p > 1) paste0("?page=", p) else "")
    pg  <- fetch(url)
    if (is.null(pg)) break
    hrefs <- read_html(pg$raw) %>% html_elements("a") %>% html_attr("href")
    hrefs <- unique(str_subset(hrefs, "-residential-property/[^/]+/[0-9]+/project/?$"))
    hrefs <- ifelse(str_starts(hrefs, "http"), hrefs, paste0("https://www.squareyards.com", hrefs))
    new <- setdiff(hrefs, links$url)
    cat(sprintf("%s %s page %d: %d new projects\n", city, lt, p, length(new)))
    if (length(new) == 0) break
    links <- bind_rows(links, tibble(city = city, list_type = lt, url = new))
  }
  links <- links %>% distinct(url, .keep_all = TRUE) %>%
    mutate(project_id = str_match(url, "/([0-9]+)/project")[, 2])
  write_csv(links, links_file)
}
links <- read_csv(links_file, show_col_types = FALSE, col_types = cols(.default = "c"))
cat("Project links:", nrow(links), "\n")
if (TEST_MODE) links <- head(links, 5)


# ---- Step 2: parse one project page ----------------------------------------------
parse_project <- function(raw, url) {
  page <- read_html(raw)
  txt  <- html_text2(page)
  
  lat <- num(first(c(grab(raw, '"latitude"\\s*:\\s*"?([0-9]{1,2}\\.[0-9]+)'),
                     grab(raw, '"lat"\\s*:\\s*"?([0-9]{1,2}\\.[0-9]+)'),
                     grab(raw, '[?&@=,]([0-9]{1,2}\\.[0-9]{4,}),\\s*[0-9]{2}\\.[0-9]{4,}'))))
  lon <- num(first(c(grab(raw, '"longitude"\\s*:\\s*"?([0-9]{2}\\.[0-9]+)'),
                     grab(raw, '"(?:lng|lon)"\\s*:\\s*"?([0-9]{2}\\.[0-9]+)'),
                     grab(raw, '[?&@=,][0-9]{1,2}\\.[0-9]{4,},\\s*([0-9]{2}\\.[0-9]{4,})'))))
  if (!is.na(lat) && !(lat > 6 && lat < 37)) lat <- NA
  if (!is.na(lon) && !(lon > 68 && lon < 98)) lon <- NA
  
  amen <- page %>% html_elements("[class*='menit'] li, [class*='menit'] span, [class*='menit'] p") %>%
    html_text2() %>% str_squish()
  amen <- unique(amen[nchar(amen) >= 3 & nchar(amen) <= 40 &
                        !str_detect(amen, regex("amenit|show|more|view|^\\+|^[0-9]+$", ignore_case = TRUE))])
  
  lines  <- str_squish(str_split(txt, "\n")[[1]])
  near   <- str_match(lines, "^(.{3,80}?)\\s*[-:(]?\\s*([0-9]+(?:\\.[0-9]+)?)\\s*km\\b")
  nearby <- tibble(place = str_squish(near[, 2]), km = num(near[, 3])) %>%
    filter(!is.na(km), km <= 30) %>%
    mutate(type = case_when(
      str_detect(place, regex("hospital|clinic|medical|health|nursing", ignore_case = TRUE)) ~ "hospital",
      str_detect(place, regex("school|college|university|institute|academy", ignore_case = TRUE)) ~ "education",
      str_detect(place, regex("metro|station|bus|airport", ignore_case = TRUE)) ~ "transport",
      str_detect(place, regex("mall|market|plaza", ignore_case = TRUE)) ~ "shopping",
      TRUE ~ "other")) %>% distinct(place, .keep_all = TRUE)
  
  list(
    project = tibble(
      url = url,
      name = first(str_squish(html_text2(html_elements(page, "h1")))),
      locality = grab(txt, "\\n\\s*([^\\n]{3,60}?),\\s*(?:Gurgaon|Noida|Delhi|Mumbai|Pune|Bangalore|Bengaluru|Hyderabad|Chennai|Kolkata|Ahmedabad)"),
      rera_id = grab(txt, "RERA[^\\n]{0,25}?(?:ID|No\\.?|Number|Registration)?\\s*[:\\-]?\\s*\\n?\\s*([A-Z0-9][A-Z0-9/\\-]{7,})"),
      land_area_acres = num(grab(txt, "([0-9]+(?:\\.[0-9]+)?)\\s*Acres?")),
      units = num(first(c(grab(txt, "([0-9,]+)\\s*Units"), grab(txt, "Units\\s*\\n?\\s*([0-9,]+)")))),
      price_per_sqft = num(grab(txt, "(?:₹|Rs\\.?)\\s*([0-9,]+)\\s*(?:/|per)\\s*sq\\.?\\s*ft")),
      status = grab(txt, "(Under Construction|Ready to Move|New Launch)"),
      possession = grab(txt, "Possession[^\\n]{0,20}?((?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\\s*,?\\s*[0-9]{4})"),
      lat = lat, lon = lon, n_amenities = length(amen),
      description = str_trunc(grab(txt, "(?:About|Overview)[^\\n]{0,60}\\n+([^\\n]{80,})"), 1500)),
    amenities = tibble(url = url, amenity = amen),
    nearby = mutate(nearby, url = url, .before = 1))
}


# ---- Step 3: read every project page and save (restartable) -------------------------------------
files <- c(projects = "sy_projects.csv", amen = "sy_amenities_long.csv", near = "sy_nearby.csv", log = "sy_log.csv")
done  <- if (!TEST_MODE && file.exists(files["log"])) read_csv(files["log"], show_col_types = FALSE)$url else character()
todo  <- links %>% filter(!url %in% done)
if (TEST_MODE) for (f in files) if (file.exists(f)) file.remove(f)

for (i in seq_len(nrow(todo))) {
  u <- todo$url[i]
  cat(sprintf("[%d/%d] %s ... ", i, nrow(todo), u))
  pg <- fetch(u)
  ok <- !is.null(pg)
  if (ok) {
    res <- tryCatch(parse_project(pg$raw, u), error = function(e) NULL)
    ok  <- !is.null(res)
  }
  if (ok) {
    write_csv(mutate(res$project, city = todo$city[i], project_id = todo$project_id[i]),
              files["projects"], append = file.exists(files["projects"]))
    if (nrow(res$amenities)) write_csv(res$amenities, files["amen"], append = file.exists(files["amen"]))
    if (nrow(res$nearby))    write_csv(res$nearby, files["near"], append = file.exists(files["near"]))
  }
  write_csv(tibble(url = u, ok = ok, time = as.character(Sys.time())), files["log"], append = file.exists(files["log"]))
  cat(if (ok) paste(res$project$n_amenities, "amenities,", nrow(res$nearby), "nearby places\n") else "failed\n")
}


# ---- Step 4: amenity families (same groups as the Pakistan analysis) -------------
P <- read_csv(files["projects"], show_col_types = FALSE) %>% distinct(url, .keep_all = TRUE)
A <- read_csv(files["amen"], show_col_types = FALSE) %>% filter(url %in% P$url)
N <- read_csv(files["near"], show_col_types = FALSE) %>% filter(url %in% P$url)

fam_patterns <- c(
  has_security    = "security|cctv|camera|surveillance|intercom|gated|boundary wall|guard|access control|video door",
  has_rec         = "park|garden|club|pool|gym|sport|play|court|jogging|yoga|amphitheat|party|community hall|lawn|recreation",
  has_water       = "water|rain ?water|\\bro\\b|sewage treatment|stp",
  has_electricity = "power backup|power back|generator|electric|solar",
  resid_util      = "gas pipeline|piped gas|waste|garbage|sewage|maintenance staff|lift|elevator",
  has_QOL         = "school|hospital|clinic|medical|atm|shop|store|market|road|creche|day care",
  religious_sites = "temple|mosque|gurudwara|church|prayer|meditation")
A2 <- A %>% mutate(a = str_to_lower(amenity))
for (v in names(fam_patterns)) A2[[v]] <- as.integer(str_detect(A2$a, fam_patterns[[v]]))
fam <- A2 %>% select(url, all_of(names(fam_patterns))) %>%
  group_by(url) %>% summarise(across(everything(), max), .groups = "drop")

near_min <- N %>% filter(type %in% c("hospital", "education")) %>%
  group_by(url, type) %>% summarise(km = min(km), .groups = "drop") %>%
  pivot_wider(names_from = type, values_from = km, names_prefix = "km_nearest_")

out <- P %>% left_join(fam, by = "url") %>% left_join(near_min, by = "url") %>%
  mutate(across(all_of(names(fam_patterns)), ~ replace_na(.x, 0L)))
write_csv(out, "sy_projects_families.csv")
cat("Projects:", nrow(out), "| with an amenity list:", n_distinct(A$url), "\n")
