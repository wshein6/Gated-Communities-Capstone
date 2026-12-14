# =============================================================================
# Scraping of Zameen plot listings
#
# What this code does:
# 1. Finds each society with amenity data on Zameen, using the location ID in
#    its area-guide link.
# 2. Opens up to five "Plots for sale" pages per society and reads each listing:
#    title, price, plot size, location, date added and link.
# 3. Reads the total number of plots for sale in each society from the heading
#    of its first page (for example, "876 Plots for Sale in Citi Housing").
#    Where Zameen blocked the code, this number was read from the page in a browser.
# 4. Saves the raw listings, with the number of plots for sale in each society
#    (zameen__listings.csv).
# 5. Cleans the listings: converts prices to rupees and plot sizes to marla, marks
#    rental listings, and checks that each listing's location matches its society.
# 6. Drops rental listings, listings outside the society and listings below
#    1 lakh per marla, and saves zameen_listings__check.xlsx with three sheets:
#    society prices (with the number of plots for sale), listings used and
#    listings dropped.
# =============================================================================

library(tidyverse); library(rvest); library(httr); library(sf); library(writexl)

project_dir <- "C:/Gated comm"                                           # <-- CHANGE
setwd(project_dir)

TEST_MODE     <- TRUE      # TRUE = three societies only; FALSE for the full run
MAX_PAGES     <- 5         # about 25 listings per page
WAIT_SECONDS  <- 4         # pause between pages
listings_file <- "zameen__listings.csv"

society_file <- "society_data_shifted_minbounds_area_guides_public_goods_cleaned.geojson"
soc <- st_read(society_file, quiet = TRUE) %>% st_drop_geometry() %>% as_tibble()


# ---- 1. Societies and their Zameen location ID ---------------------------------
get_id <- function(url) str_match(url, "-(\\d+)/?$")[, 2]
soc <- soc %>%
  mutate(has_data   = !is.na(suppressWarnings(as.numeric(gate_restricted_entrance))),
         loc_id     = coalesce(get_id(area_guide_url),
                               as.character(suppressWarnings(as.integer(society_map_api_external_id)))),
         city_slug  = str_to_title(city),
         name_slug  = str_replace_all(str_squish(society_name_zameen_clean), "[^A-Za-z0-9]+", "_"),
         search_url = ifelse(is.na(loc_id), NA,
                             paste0("https://www.zameen.com/Plots/", city_slug, "_", name_slug, "-", loc_id)))

todo <- soc %>% filter(has_data, !is.na(search_url)) %>%
  select(assigned_id, city, society_name_zameen_clean, search_url)
if (TEST_MODE) todo <- head(todo, 3)

# skip societies already done, so the script can be restarted
done_ids <- if (file.exists(listings_file)) read_csv(listings_file, show_col_types = FALSE)$assigned_id else c()
todo <- todo %>% filter(!assigned_id %in% done_ids)
cat("Societies to scrape:", nrow(todo), "\n")


# ---- 2, 3 and 4. Read the listing pages and the number of plots for sale --------------
fetch <- function(url) {
  r <- tryCatch(GET(url, user_agent("Mozilla/5.0 (academic research; Boston University)"),
                    timeout(30)), error = function(e) NULL)
  if (is.null(r) || status_code(r) != 200) return(NULL)
  read_html(content(r, as = "text", encoding = "UTF-8"))
}
txt <- function(node, sel) html_text2(html_element(node, sel))

parse_page <- function(page) {
  cards <- html_elements(page, "li[role='article']")
  if (length(cards) == 0) cards <- html_elements(page, "article")
  if (length(cards) == 0) return(tibble())
  tibble(
    title      = txt(cards, "[aria-label='Title']"),
    price_text = txt(cards, "[aria-label='Price']"),
    area_text  = txt(cards, "[aria-label='Area']"),
    location   = txt(cards, "[aria-label='Location']"),
    added      = txt(cards, "[aria-label='Listing creation date']"),
    link       = html_attr(html_element(cards, "a[aria-label='Listing link'], a"), "href")
  ) %>% filter(!is.na(price_text) | !is.na(title))
}

plots_for_sale <- function(page) {          # "876 Plots for Sale in Citi Housing" -> 876
  h <- html_text2(html_element(page, "h1"))
  as.numeric(str_remove_all(str_match(h, "([\\d,]+)\\s+Plots? for Sale")[, 2], ","))
}

for (i in seq_len(nrow(todo))) {
  s <- todo[i, ]
  cat(sprintf("[%d/%d] %s, %s ... ", i, nrow(todo), s$society_name_zameen_clean, s$city))
  rows <- tibble(); n_for_sale <- NA_real_
  for (p in seq_len(MAX_PAGES)) {
    page <- fetch(paste0(s$search_url, "-", p, ".html"))
    Sys.sleep(WAIT_SECONDS)
    if (is.null(page)) break
    if (p == 1) n_for_sale <- plots_for_sale(page)
    got <- parse_page(page)
    if (nrow(got) == 0) break
    rows <- bind_rows(rows, mutate(got, page = p))
    if (nrow(got) < 20) break                 # last page reached
  }
  if (nrow(rows) > 0) {
    rows <- rows %>%
      mutate(assigned_id = s$assigned_id, city = s$city, society = s$society_name_zameen_clean,
             search_url = s$search_url, scraped_on = as.character(Sys.Date()),
             n_plots_for_sale = n_for_sale) %>%
      select(assigned_id, city, society, title, price_text, area_text, location, added,
             link, page, search_url, scraped_on, n_plots_for_sale)
    write_csv(rows, listings_file, append = file.exists(listings_file))
  }
  cat(nrow(rows), "listings,", n_for_sale, "plots for sale\n")
}


# ---- 5. Clean the listings ---------------------------------------------------------
unit_value <- c(arab = 1e9, crore = 1e7, crores = 1e7, lakh = 1e5, lakhs = 1e5,
                lac = 1e5, lacs = 1e5, million = 1e6, thousand = 1e3)
price_pkr <- function(s) {
  s <- str_to_lower(str_replace_all(s, ",", ""))
  mm <- str_match(s, "([0-9]+(?:\\.[0-9]+)?)\\s*(arab|crores?|lakhs?|lacs?|million|thousand)")
  ifelse(is.na(mm[, 1]), suppressWarnings(as.numeric(str_extract(s, "[0-9]{5,}"))),
         as.numeric(mm[, 2]) * unit_value[mm[, 3]])
}
size_marla <- function(s) {
  s <- str_to_lower(str_replace_all(s, ",", ""))
  mm <- str_match(s, "([0-9]+(?:\\.[0-9]+)?)\\s*(marla|kanal|sq\\.?\\s*yd|sq\\.?\\s*ft|sqft|square yards?|square feet)")
  v <- as.numeric(mm[, 2]); u <- mm[, 3]
  case_when(is.na(u) ~ NA_real_,
            str_detect(u, "marla") ~ v,
            str_detect(u, "kanal") ~ v * 20,
            str_detect(u, "yd|yard") ~ v / 25,
            TRUE ~ v / 225)
}

# location check: 1 if the listing's location contains the society's name
# (its first two words, or its first word if that word is distinctive);
# left blank (kept) when the society name has no distinctive word, e.g. "DHA Phase 1"
words   <- function(x) str_split(str_squish(str_replace_all(str_to_lower(x), "[^a-z0-9 ]", " ")), " ")[[1]]
generic <- c("housing", "scheme", "society", "town", "city", "phase", "sector", "extension", "block")
common  <- c("dha", "scheme", "gulshan", "gulberg", "north", "new", "city")
name_match <- function(society, location) {
  s <- words(society); l <- words(location)
  if (!any(nchar(s) >= 4 & !s %in% generic & !str_detect(s, "^[0-9]+$"))) return(NA_real_)
  if (str_detect(paste(l, collapse = " "), fixed(paste(head(s, 2), collapse = " ")))) return(1)
  as.numeric(nchar(s[1]) > 3 & !s[1] %in% common & s[1] %in% l)
}

L <- read_csv(listings_file, show_col_types = FALSE) %>%
  distinct(assigned_id, link, .keep_all = TRUE) %>%
  mutate(price_pkr = price_pkr(price_text), area_marla = size_marla(area_text),
         price_per_marla = price_pkr / area_marla,
         purpose = case_when(str_detect(str_to_lower(coalesce(title, "")), "rent") ~ "rent",
                             str_detect(str_to_lower(coalesce(title, "")), "sale") ~ "sale",
                             TRUE ~ "unknown"),
         name_match = map2_dbl(society, location, name_match))


# ---- 6. Keep, drop and save ----------------------------------------------------------
keep <- with(L, purpose != "rent" & coalesce(name_match, 1) != 0 &
               !is.na(price_per_marla) & price_per_marla >= 1e5)
used    <- L[keep, ]  %>% select(-n_plots_for_sale)
dropped <- L[!keep, ] %>% select(-n_plots_for_sale)

soc_prices <- used %>% group_by(assigned_id) %>%
  summarise(n_listings = n(),
            median_price_per_marla = median(price_per_marla),
            median_plot_marla      = median(area_marla), .groups = "drop") %>%
  left_join(L %>% distinct(assigned_id, n_plots_for_sale), by = "assigned_id")

write_xlsx(list("Society prices" = soc_prices, "Listings used" = used, "Listings dropped" = dropped),
           "zameen_listings__check.xlsx")
cat("\nListings used:", nrow(used), "| dropped:", nrow(dropped), "| societies:", nrow(soc_prices), "\n")
