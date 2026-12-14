# =============================================================================
# India: security and amenity analysis
#
# What this code does:
# 1. Keeps the 4,457 Square Yards projects that have an amenity list.
# 2. Codes the same seven security features as in Pakistan from the amenity
#    labels: gated entrance, general security, guards, boundary wall, CCTV,
#    checkpoints and patrols.
# 3. Calculates the share of projects counted as gated under the four
#    definitions used for Pakistan.
# 4. Defines security in India as listing two or more of the seven features and
#    builds six amenity families (no religious sites on Square Yards).
# 5. Builds the amenity probability matrix: raw correlations between families,
#    and one regression per pair of families with city fixed effects and robust
#    standard errors. Draws the figure.
# =============================================================================

library(readr); library(dplyr); library(tidyr); library(stringr); library(ggplot2)

setwd("C:/Gated comm/replication")                                       # <-- CHANGE
OUT <- "india_output"
dir.create(OUT, showWarnings = FALSE)


# ---- 1. Projects with an amenity list -----------------------------------------
proj <- read_csv("sy_projects_families.csv", show_col_types = FALSE)
am   <- read_csv("sy_amenities_long.csv", show_col_types = FALSE) %>%
  transmute(url, amenity = str_to_lower(str_squish(amenity))) %>%
  filter(!is.na(amenity), amenity != "")


# ---- 2. Seven security features -------------------------------------------------
SEC <- c(gated_entrance = "gated|\\bgate|entrance|boom barrier",
         general_sec    = "security",
         guards         = "guard|security cabin|watchman|security personnel",
         boundary_wall  = "boundary|compound wall|perimeter",
         cctv           = "cctv|camera|surveillance",
         checkpoints    = "check ?post|check ?point|access control|rfid",
         patrols        = "patrol")
feat <- am %>% distinct(url)
for (k in names(SEC)) {
  has_k <- am %>% filter(str_detect(amenity, SEC[[k]])) %>% distinct(url) %>% mutate(!!k := 1L)
  feat  <- feat %>% left_join(has_k, by = "url")
}
feat <- feat %>%
  mutate(across(all_of(names(SEC)), ~ coalesce(.x, 0L)),
         security_score = rowSums(across(all_of(names(SEC)))))

d <- proj %>% inner_join(feat, by = "url")
cat(nrow(d), "projects with an amenity list\n")                         # 4,457


# ---- 3. Share counted as gated under each definition ----------------------------
definitions <- d %>%
  summarise(`Any security feature`      = mean(security_score >= 1),
            `Gated entrance`            = mean(gated_entrance == 1),
            `Gate plus another feature` = mean(gated_entrance == 1 & security_score >= 2),
            `Gate, wall and guards`     = mean(gated_entrance == 1 & boundary_wall == 1 & guards == 1)) %>%
  pivot_longer(everything(), names_to = "definition", values_to = "share") %>%
  mutate(share = round(100 * share, 1))
print(definitions)
write_csv(definitions, file.path(OUT, "india_gated_by_definition.csv"))


# ---- 4. Security as two or more features, and the six families --------------------
fam <- d %>%
  transmute(city,
            Recreation  = as.integer(has_rec > 0),
            Water       = as.integer(has_water > 0),
            Electricity = as.integer(has_electricity > 0),
            QOL         = as.integer(has_QOL > 0),
            ResidUtil   = as.integer(resid_util > 0),
            Security    = as.integer(security_score >= 2))
FAMS <- c("Recreation", "Water", "Electricity", "QOL", "ResidUtil", "Security")
cat(sprintf("Projects listing two or more security features: %.0f%%\n", 100 * mean(fam$Security)))   # 64%


# ---- 5. Probability matrix ----------------------------------------------------------
pairs <- expand.grid(k = FAMS, l = FAMS, stringsAsFactors = FALSE) %>%
  filter(match(l, FAMS) < match(k, FAMS))

cor_m  <- cor(fam[, FAMS])
panelA <- pairs %>% mutate(value = mapply(function(a, b) cor_m[a, b], k, l))

robust_se <- function(fit, term) {                 # HC1 robust standard error
  X <- model.matrix(fit); e <- resid(fit); n <- nrow(X); p <- ncol(X)
  bread <- solve(crossprod(X))
  V <- bread %*% crossprod(X * e) %*% bread * n / (n - p)
  sqrt(diag(V))[term]
}
panelB <- pairs %>%
  rowwise() %>%
  mutate(fit  = list(lm(as.formula(paste(k, "~", l, "+ factor(city)")), data = fam)),
         coef = unname(coef(fit)[l]),
         se   = unname(robust_se(fit, l))) %>%
  ungroup() %>% select(-fit) %>%
  mutate(p = 2 * pnorm(-abs(coef / se)),
         stars = case_when(p < 0.01 ~ "***", p < 0.05 ~ "**", p < 0.10 ~ "*", TRUE ~ ""))
print(panelB, n = Inf)
write_csv(panelB, file.path(OUT, "india_pairwise_regressions.csv"))

plot_df <- bind_rows(
  panelA %>% transmute(k, l, value, label = sprintf("%.2f", value), panel = "A. Raw correlations"),
  panelB %>% transmute(k, l, value = ifelse(p < 0.10, coef, NA_real_),
                       label = ifelse(p < 0.10, sprintf("%.2f", coef), ""),
                       panel = "B. Pairwise regressions with city fixed effects")) %>%
  mutate(k = factor(k, levels = rev(FAMS)), l = factor(l, levels = FAMS))

p <- ggplot(plot_df, aes(x = l, y = k, fill = value)) +
  geom_tile(colour = "white", linewidth = 0.8) +
  geom_text(aes(label = label), size = 3.6) +
  facet_wrap(~ panel) +
  scale_fill_gradient2(low = "#3B6FB6", mid = "white", high = "#8B1E4B", midpoint = 0,
                       limits = c(-1, 1), na.value = "grey92", name = "Value") +
  labs(x = "Regressor", y = "Regressand", title = "India: how amenity families go together") +
  theme_minimal(base_size = 12) +
  theme(panel.grid = element_blank(), axis.text.x = element_text(angle = 40, hjust = 1))
ggsave(file.path(OUT, "india_amenity_matrix.png"), p, width = 11, height = 5.5, dpi = 200)

cat("\nSaved the table, the regressions and the figure in", OUT, "\n")
