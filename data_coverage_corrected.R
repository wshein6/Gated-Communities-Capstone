# =============================================================================
# Data coverage comparison
#
# What this code does:
# 1. Reads the society file with the corrected boundaries and marks which
#    societies have amenity data (a Zameen area guide).
# 2. Takes each society's area and distance to the city centre, and counts the
#    number of blocks in its parent society.
# 3. Compares societies with and without amenity data on size, distance to the
#    city centre and number of blocks.
# 4. Shows the share of societies with amenity data in each city.
# 5. Tests, within each city, whether larger or more distant societies are more
#    likely to have amenity data.
# 6. Counts how many boundaries were corrected.
# 7. Draws two box plots (size and distance) and saves all the tables in
#    data_coverage_comparison_corrected.xlsx.
# =============================================================================

options(install.packages.check.source = "no")
pkgs <- c("tidyverse", "sf", "writexl")
missing_pkgs <- pkgs[!pkgs %in% rownames(installed.packages())]
if (length(missing_pkgs) > 0) install.packages(missing_pkgs, type = "binary")
library(tidyverse); library(sf); library(writexl)

project_dir <- "C:/Gated comm"
fixed_file  <- file.path(project_dir, "society_data_fixed_boundaries.geojson")
if (!file.exists(fixed_file)) stop("Run fix_boundaries.R first: society_data_fixed_boundaries.geojson is missing.")
setwd(project_dir)

df <- st_read(fixed_file, quiet = TRUE) %>% st_drop_geometry() %>% as_tibble()
cat("Societies:", nrow(df), "\n")


# ---- 1. Variables -------------------------------------------------------
# area_km2 and dist_center_km come from fix_boundaries.R:
#  - wrong-city shapes and missing shapes have area = NA
#  - distance uses the area-guide lat/long when the shape was wrong/missing
df <- df %>% mutate(
  has_data       = !is.na(suppressWarnings(as.numeric(gate_restricted_entrance))),
  area_km2       = suppressWarnings(as.numeric(area_km2)),
  area_km2       = ifelse(!is.na(area_km2) & area_km2 > 0, area_km2, NA_real_),
  dist_center_km = suppressWarnings(as.numeric(dist_center_km)),
  parent = coalesce(na_if(as.character(society_map_parent_society_clean), ""),
                    as.character(society_name_zameen_clean))) %>%
  group_by(city, parent) %>% mutate(n_blocks = n()) %>% ungroup()

table(has_data = df$has_data)
summary(df$dist_center_km)     # max should be about 66 km now


# ---- 2. With vs without amenity data -----------------------------------
compare_one <- function(var) {
  x1 <- df[[var]][df$has_data];  x0 <- df[[var]][!df$has_data]
  tibble(variable         = var,
         n_with_data      = sum(!is.na(x1)),
         n_without        = sum(!is.na(x0)),
         mean_with_data   = mean(x1, na.rm = TRUE),
         mean_without     = mean(x0, na.rm = TRUE),
         median_with_data = median(x1, na.rm = TRUE),
         median_without   = median(x0, na.rm = TRUE),
         p_value_ttest    = t.test(x1, x0)$p.value,
         p_value_wilcoxon = wilcox.test(x1, x0)$p.value)
}
balance <- map_dfr(c("area_km2", "dist_center_km", "n_blocks"), compare_one) %>%
  mutate(across(where(is.numeric), ~ round(.x, 3)))
print(balance)


# ---- 3. Coverage by city -------------------------------------------------
by_city <- df %>% group_by(city) %>%
  summarise(n_total = n(), n_with_data = sum(has_data),
            share_with_data = round(mean(has_data), 3), .groups = "drop") %>%
  arrange(desc(n_total))
print(by_city)


# ---- 4. Within-city comparison (linear probability model) ---------------
m <- lm(has_data ~ log(area_km2) + dist_center_km + factor(city), data = df)
within_city <- as_tibble(summary(m)$coefficients[c("log(area_km2)", "dist_center_km"), ],
                         rownames = "term") %>%
  mutate(across(where(is.numeric), ~ round(.x, 4)), n_used = nobs(m))
print(within_city)


# ---- 5. What changed because of the boundary fix ------------------------
fix_summary <- df %>% count(boundary_flag, location_source)
print(fix_summary)


# ---- 6. Pictures ----------------------------------------------------------
lab <- c("FALSE" = "No amenity data", "TRUE" = "Has amenity data")
p1 <- ggplot(filter(df, !is.na(area_km2)), aes(has_data, area_km2, fill = has_data)) +
  geom_boxplot(outlier.alpha = 0.3) + scale_y_log10() +
  scale_fill_manual(values = c("grey70", "#2E6F73"), guide = "none") +
  scale_x_discrete(labels = lab) +
  labs(title = "Society size (corrected boundaries)", x = NULL, y = "Area (km², log scale)") +
  theme_minimal(base_size = 13)
p2 <- ggplot(filter(df, !is.na(dist_center_km)), aes(has_data, dist_center_km, fill = has_data)) +
  geom_boxplot(outlier.alpha = 0.3) +
  scale_fill_manual(values = c("grey70", "#2E6F73"), guide = "none") +
  scale_x_discrete(labels = lab) +
  labs(title = "Distance to city center (corrected)", x = NULL, y = "km") +
  theme_minimal(base_size = 13)
print(p1); print(p2)
ggsave("coverage_size_corrected.png", p1, width = 6, height = 5, dpi = 300)
ggsave("coverage_distance_corrected.png", p2, width = 6, height = 5, dpi = 300)


# ---- 7. Save -----------------------------------------------------------------
write_xlsx(list(
  "With vs without data" = balance,
  "Coverage by city"     = by_city,
  "Within-city test"     = within_city,
  "Boundary fixes"       = fix_summary,
  "Society measures"     = df %>%
    select(any_of(c("assigned_id", "society_name_zameen_clean", "city")), has_data,
           area_km2, dist_center_km, n_blocks, boundary_flag, location_source)
), "data_coverage_comparison_corrected.xlsx")
message("Saved data_coverage_comparison_corrected.xlsx in ", getwd())
