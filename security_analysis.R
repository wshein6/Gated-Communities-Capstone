# =============================================================================
# Security analysis
#
# What this code does:
# 1. Keeps the 296 societies that have a Zameen area guide.
# 2. Codes seven security features from the area guides: gated entrance,
#    general security, guards, boundary wall, CCTV, checkpoints and patrols.
# 3. Counts how many features each society mentions.
# 4. Calculates the share of societies counted as gated under four definitions,
#    from the broadest (any security feature) to the strictest (gate, wall and
#    guards together), and draws the first graph.
# 5. Compares how often each other security feature is mentioned in societies
#    with and without a gated entrance, and draws the second graph.
# =============================================================================

library(readr); library(dplyr); library(tidyr); library(ggplot2)

setwd("C:/Gated comm")                                                   # <-- CHANGE
SOCIETY <- "society_data_shifted_minbounds_area_guides_public_goods_cleaned_2.csv"
dir.create("security_output", showWarnings = FALSE)


# ---- 1. Societies with an area guide ------------------------------------------
soc <- read_csv(SOCIETY, show_col_types = FALSE) %>% filter(!is.na(parks))
cat(nrow(soc), "societies with an area guide\n")


# ---- 2. Seven security features -----------------------------------------------
features <- c("Gated entrance"   = "gate_restricted_entrance",
              "General security" = "general_security",
              "Guards"           = "guards",
              "Boundary wall"    = "wall",
              "CCTV / cameras"   = "camera_based_surveillance",
              "Check points"     = "check_points",
              "Patrol"           = "patrol")
sec <- soc %>% select(assigned_id, all_of(unname(features))) %>%
  mutate(across(all_of(unname(features)), ~ coalesce(as.numeric(.x), 0)))


# ---- 3. Number of security features per society -------------------------------
sec$n_features <- rowSums(sec[unname(features)])
dist_n <- sec %>% count(n_features) %>% mutate(share = round(100 * n / sum(n), 1))
print(dist_n)
write_csv(dist_n, "security_output/security_feature_count.csv")
cat(sprintf("No security feature: %.0f%% | four or more: %.0f%%\n",
            100 * mean(sec$n_features == 0), 100 * mean(sec$n_features >= 4)))


# ---- 4. Share counted as gated under each definition ---------------------------
g <- sec$gate_restricted_entrance == 1
definitions <- tibble(
  definition = c("Any security feature", "Gated entrance", "Gate + one other feature",
                 "Gate + wall + guards"),
  gated = c(mean(sec$n_features >= 1), mean(g), mean(g & sec$n_features >= 2),
            mean(g & sec$wall == 1 & sec$guards == 1))) %>%
  mutate(share = round(100 * gated, 1), societies = round(gated * nrow(sec)))
print(definitions)
write_csv(definitions, "security_output/gated_by_definition.csv")

p1 <- ggplot(definitions, aes(x = reorder(definition, share), y = share)) +
  geom_col(fill = "#2E6F73", width = 0.6) +
  geom_text(aes(label = paste0(share, "%")), hjust = -0.15, size = 3.5) +
  coord_flip() + expand_limits(y = 60) +
  labs(x = NULL, y = "Share of societies counted as gated (%)",
       title = "How many societies count as gated depends on the definition") +
  theme_minimal(base_size = 12) + theme(plot.title.position = "plot", plot.title = element_text(size = 13))
ggsave("security_output/gated_by_definition.png", p1, width = 7, height = 3.5, dpi = 200)


# ---- 5. Other features with and without a gated entrance ----------------------
with_without <- sec %>%
  mutate(gate = if_else(g, "With a gate (%)", "Without a gate (%)")) %>%
  pivot_longer(all_of(unname(features[-1])), names_to = "var", values_to = "has") %>%
  group_by(var, gate) %>% summarise(share = round(100 * mean(has), 1), .groups = "drop") %>%
  pivot_wider(names_from = gate, values_from = share) %>%
  mutate(feature = names(features)[match(var, features)]) %>%
  select(feature, `With a gate (%)`, `Without a gate (%)`) %>%
  arrange(desc(`With a gate (%)`))
print(with_without)
write_csv(with_without, "security_output/features_with_without_gate.csv")

p2 <- with_without %>%
  pivot_longer(-feature, names_to = "group", values_to = "share") %>%
  ggplot(aes(x = reorder(feature, share), y = share, fill = group)) +
  geom_col(position = position_dodge(width = 0.75), width = 0.7) +
  coord_flip() +
  scale_fill_manual(values = c("With a gate (%)" = "#2E6F73", "Without a gate (%)" = "#9E9E9E"), name = NULL) +
  labs(x = NULL, y = "Share mentioning the feature (%)",
       title = "Security features cluster in gated societies") +
  theme_minimal(base_size = 12) + theme(legend.position = "bottom")
ggsave("security_output/features_with_without_gate.png", p2, width = 7, height = 4.5, dpi = 200)

cat("\nSaved tables and both graphs in security_output/\n")
