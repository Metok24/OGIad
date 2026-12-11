# =============================================================================
# Adjusted Old-Growth Indicator (OGIad) -- public-use script
#
# Calculates the OGIad for user-supplied forest plot data by comparing the
# bootstrapped value ranges of forest strata with the pooled primary-forest
# reference ranges (og_reference_ranges.csv, provided with this script).
#
# Method:
#   Smith Metok et al. (2027). Tools for implementing EU old-growth indicators
#   for conservation of European beech (Fagus sylvatica L.) forests: benchmark
#   ranges and a customized assessment index. Biological Conservation 326,
#   112216. https://doi.org/10.1016/j.biocon.2026.112216
#   Based on Meyer et al. (2021) Ecological Indicators 125:107575.
#
# WHAT THIS SCRIPT DOES
#   Step 4  Bootstrap the plots of each stratum (sampling with replacement,
#           area-weighted means) and take the 5th-95th percentile of the
#           bootstrapped means as the stratum's comparison range.
#   Step 5  Compare each comparison range with the reference range of the same
#           productivity class and score each variable between 0 and 1.
#   Step 6  Weight the nine variable scores (six EU indicator groups, equal
#           weight per group) into the overall OGIad of each stratum.
#
#   The reference ranges are NOT recomputed. They are read from
#   og_reference_ranges.csv (5th-95th percentile ranges of the ten primary
#   beech forest sites; Table 2 of the paper shows them rounded). Steps 1-3 of
#   the original workflow (compiling the plot-level variables from raw
#   inventory data) are not part of this script: you supply the plot-level
#   variables yourself.
#
# SOFTWARE: R >= 4.1.0 with the packages dplyr, tidyr, purrr, stringr (>= 1.5.0),
#           readr and tibble (all part of the tidyverse).
#
# INPUT FILES (edit the paths in section 0):
#   1. og_reference_ranges.csv  Columns: _name_, prod, ogl, ogu
#   2. Your plot data (CSV, one row per plot), see below.
#
# YOUR PLOT DATA (one row per plot)
#   plot_id    Unique plot identifier
#   site_id    Site identifier
#   stratum    Stratum label. All plots with the same label are bootstrapped
#              together. Suggested format: site_composition_tsa_age_prod,
#              e.g. "ab_be_man_evma_high". The script reads site from field 1
#              and the management-history code from field 3, for the output
#              table only.
#   prod       Productivity class: "high", "medi" or "lowe". All plots of a
#              stratum must have the same class.
#   ha         Plot area in hectares
#   plus the nine OGIad variables (per hectare unless stated otherwise):
#   pnaut      Share of native tree species, % of stems >= 10 cm DBH (V1)
#   vha_tg     Volume of coarse woody debris, m3/ha (V2; diameter thresholds
#              of 40/35/30 cm for high/medium/low productivity)
#   vha_ls     Volume of living trees >= 10 cm DBH, m3/ha (V3)
#   nha_gtree  Very large trees per ha (V4; DBH >= 80/70/60 cm for
#              high/medium/low productivity)
#   vwep       Development-stage variable (V5), derived from DBH classes that
#              differ by productivity class; see Table 1 of the paper
#   diqr       Interquartile range of DBH of the living stand, cm (V6)
#   nha_hoe    Trees with woodpecker cavities and/or rot holes per ha (V7)
#   nha_pilz   Trees with perennial polypore fungi per ha (V8)
#   sukdn      Mean successional status of the living stand (V9); stem-number
#              weighted mean of 1 = pioneer, 2 = intermediate, 3 = climax species
#
# STRATUM SIZE: strata with fewer than nmin plots or less than minha hectares in
#   total are excluded (the paper uses 10 plots and 0.5 ha).
# =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(purrr)
  library(stringr)
  library(readr)
  library(tibble)
})

# =============================================================================
# 0. CONFIGURATION -- edit these settings
# =============================================================================

path_og_reference <- "script/og_reference_ranges.csv"
path_plot_data    <- "script/example_plot_data.csv"   # replace with your data
output_dir        <- "output"

nlauf <- 1000   # bootstrap iterations (the paper describes 1000)
nmin  <- 10     # minimum number of plots per stratum
minha <- 0.5    # minimum total area per stratum (ha)
seed  <- 42     # random seed, so that results are reproducible

# The nine OGIad variables
ogi_vars <- c("pnaut", "vha_tg", "vha_ls", "nha_gtree", "vwep",
              "diqr", "nha_hoe", "nha_pilz", "sukdn")

# Variables for which exceeding the reference range is ecologically positive:
# the variable score is set to 1 when the lower bound of the comparison range
# is >= the upper bound of the reference range.
override_vars_high <- c("diqr", "nha_hoe", "nha_pilz", "vha_tg", "vha_ls",
                        "nha_gtree")

# Successional status: score set to 1 when the lower bound is >= this value
# (near-climax composition; consistent with the lower reference bound)
sukdn_override <- 2.75

# =============================================================================
# 1. LOAD AND CHECK DATA
# =============================================================================

og_reference <- read_csv(path_og_reference, show_col_types = FALSE)
plot_data    <- read_csv(path_plot_data,    show_col_types = FALSE)

stopifnot(
  "Reference file needs the columns _name_, prod, ogl, ogu" =
    all(c("_name_", "prod", "ogl", "ogu") %in% names(og_reference)),
  "Plot data needs the columns plot_id, site_id, stratum, prod, ha" =
    all(c("plot_id", "site_id", "stratum", "prod", "ha") %in% names(plot_data)),
  "All nine OGIad variables must be columns in the plot data" =
    all(ogi_vars %in% names(plot_data)),
  "prod must be one of high, medi, lowe" =
    all(plot_data$prod %in% c("high", "medi", "lowe")),
  "ha must be numeric and positive" =
    is.numeric(plot_data$ha) && all(plot_data$ha > 0, na.rm = TRUE),
  "plot_id must be unique" =
    !anyDuplicated(plot_data$plot_id)
)

# Each stratum must belong to one productivity class
prod_per_stratum <- plot_data %>% group_by(stratum) %>% summarise(n_prod = n_distinct(prod))
if (any(prod_per_stratum$n_prod > 1)) {
  stop("These strata mix productivity classes: ",
       paste(prod_per_stratum$stratum[prod_per_stratum$n_prod > 1], collapse = ", "))
}

# Reference ranges for the nine variables, by productivity class
ogr <- og_reference %>%
  filter(`_name_` %in% ogi_vars) %>%
  transmute(`_name_`, prod, minog = ogl, maxog = ogu)

cat("Loaded", nrow(plot_data), "plots in", n_distinct(plot_data$stratum), "strata\n")
cat("Reference ranges available for productivity class(es):",
    paste(sort(unique(ogr$prod)), collapse = ", "), "\n")

# =============================================================================
# STEP 4 -- Bootstrap the comparison range of each stratum
# =============================================================================
# For each stratum, plots are resampled with replacement (as many as the
# stratum contains), the area-weighted mean of each variable is calculated, and
# this is repeated nlauf times. The 5th and 95th percentile of the bootstrapped
# means give the stratum's comparison range [lower, upper].
# (Resampling plots and weighting each by its area is equivalent to weighting
# the original plots by area x number of times drawn.)

plot_data <- plot_data %>%
  group_by(stratum) %>%
  mutate(npfl_stratum = n(), hapfl_stratum = sum(ha, na.rm = TRUE)) %>%
  ungroup()

excluded <- plot_data %>%
  filter(npfl_stratum < nmin | hapfl_stratum < minha) %>%
  distinct(stratum, npfl_stratum, hapfl_stratum)

if (nrow(excluded) > 0) {
  message("Excluded strata (fewer than ", nmin, " plots or less than ", minha,
          " ha):\n",
          paste0("  ", excluded$stratum, ": ", excluded$npfl_stratum, " plots, ",
                 round(excluded$hapfl_stratum, 2), " ha", collapse = "\n"))
}

strata_data <- plot_data %>% filter(npfl_stratum >= nmin, hapfl_stratum >= minha)
if (nrow(strata_data) == 0) stop("No stratum meets the minimum size requirements.")

set.seed(seed)

bootstrap_stratum <- function(df_s) {
  X  <- as.matrix(df_s[, ogi_vars])
  ok <- !is.na(X)
  X0 <- replace(X, !ok, 0)
  w  <- df_s$ha
  n  <- nrow(X)
  # one column per replicate; each value is an area-weighted mean (NAs ignored)
  vapply(seq_len(nlauf), function(i) {
    idx <- sample.int(n, n, replace = TRUE)
    colSums(X0[idx, , drop = FALSE] * w[idx]) /
      colSums(ok[idx, , drop = FALSE] * w[idx])
  }, numeric(length(ogi_vars)))
}

comparison_ranges <- strata_data %>%
  group_split(stratum) %>%
  map_dfr(function(df_s) {
    boot <- bootstrap_stratum(df_s)          # variables x replicates
    tibble(
      stratum    = df_s$stratum[1],
      prod       = df_s$prod[1],
      `_name_`   = rownames(boot),
      lpl        = apply(boot, 1, quantile, probs = 0.05, na.rm = TRUE, names = FALSE),
      lpu        = apply(boot, 1, quantile, probs = 0.95, na.rm = TRUE, names = FALSE)
    )
  })

cat("Bootstrap complete:", n_distinct(comparison_ranges$stratum), "strata,",
    nlauf, "iterations\n")

# =============================================================================
# STEP 5 -- Compare comparison ranges with reference ranges
# =============================================================================
# Per variable: C = [lower, upper] (stratum), R = [minog, maxog] (reference).
#   ogii (OGIcom): share of the reference range covered by C
#   ogia (OGIexc): penalty for the part of C lying outside R
#   variable score ogi = (ogii + ogia) / 2, between 0 and 1
# 'fall' is the case number of the overlap logic (Meyer et al. 2021, Table 3).

calc_ogi_case <- function(var_name, lower, upper, minog, maxog, tol = 1e-4) {

  if (any(is.na(c(lower, upper, minog, maxog)))) {
    return(tibble(fall = NA_real_, ogii = NA_real_, ogia = NA_real_))
  }

  eq <- function(a, b) abs(a - b) <= tol
  if (eq(lower, upper)) upper <- lower
  if (eq(minog, maxog)) maxog <- minog

  # Case 7.3: both are identical points
  if (eq(lower, upper) && eq(minog, maxog) && eq(lower, minog)) {
    return(tibble(fall = 73, ogii = 1, ogia = 1))
  }
  # Cases 7.1/7.2: both are points, but different
  if (eq(lower, upper) && eq(minog, maxog) && !eq(lower, minog)) {
    return(tibble(fall = 71, ogii = 0, ogia = 0))
  }

  fall <- ogii <- ogia <- NA_real_
  comp_range <- upper - lower
  ref_range  <- maxog - minog
  comp_point <- eq(lower, upper)
  ref_point  <- eq(minog, maxog)

  if (comp_point && !ref_point) {
    # Case 6: comparison is a point, reference is a range
    if (upper < minog || upper > maxog) {
      fall <- 61; ogii <- 0; ogia <- 0
    } else {
      fall <- 62; ogii <- 0; ogia <- 1
    }

  } else if (!comp_point) {
    if ((upper < minog || lower > maxog) ||
        (eq(lower, 0) && eq(upper, 0) && minog > 0 && maxog > 0)) {
      # Case 1: no overlap
      fall <- 1; ogii <- 0; ogia <- 0

    } else if (upper <= maxog && lower >= minog) {
      # Case 2: comparison range lies within the reference range
      fall <- 2
      ogii <- if (ref_range > 0) comp_range / ref_range else NA_real_
      ogia <- 1

    } else if (upper >= maxog && lower <= minog) {
      # Case 3: reference range lies within the comparison range
      fall <- 3
      ogii <- 1
      ogia <- if (comp_range > 0) 1 - (comp_range - ref_range) / comp_range else NA_real_

    } else if (upper > maxog && lower <= maxog && lower >= minog) {
      # Case 4.1: partial overlap, comparison range extends above
      fall <- 41
      ogii <- if (ref_range > 0) (maxog - lower) / ref_range else NA_real_
      ogia <- if (comp_range > 0) 1 - (upper - maxog) / comp_range else NA_real_
      if (eq(lower, maxog)) ogii <- 0.5

    } else if (upper >= minog && upper <= maxog && lower < minog) {
      # Case 4.2: partial overlap, comparison range extends below
      fall <- 42
      ogii <- if (ref_range > 0) (upper - minog) / ref_range else NA_real_
      ogia <- if (comp_range > 0) 1 - (minog - lower) / comp_range else NA_real_
      if (eq(upper, minog)) ogii <- 0.5

    } else if (ref_point && (maxog < lower || maxog > upper)) {
      # Case 5.1: reference is a point outside the comparison range
      fall <- 51; ogii <- 0; ogia <- 0

    } else if (ref_point && maxog >= lower && maxog <= upper) {
      # Case 5.2: reference is a point inside the comparison range
      fall <- 52; ogii <- 0; ogia <- 1
    }
  }

  # Override 1: successional status close to the climax end scores 1
  if (var_name == "sukdn" && lower >= sukdn_override) {
    ogii <- 1; ogia <- 1
  }
  # Override 2: exceeding the reference range is ecologically positive
  if (var_name %in% override_vars_high && lower >= maxog) {
    ogii <- 1; ogia <- 1
  }

  tibble(fall = fall,
         ogii = pmin(pmax(ogii, 0), 1),
         ogia = pmin(pmax(ogia, 0), 1))
}

# Join by variable AND productivity class; round to one decimal as in the paper
ogi_calc <- comparison_ranges %>%
  transmute(stratum, prod, `_name_`, lower = lpl, upper = lpu) %>%
  left_join(ogr, by = c("_name_", "prod")) %>%
  mutate(
    across(c(lower, upper, minog, maxog), ~ round(.x, 1)),
    across(c(lower, upper, minog, maxog), ~ if_else(.x < 0.01, 0, .x))
  )

missing_ref <- ogi_calc %>% filter(is.na(minog)) %>% distinct(stratum, prod)
if (nrow(missing_ref) > 0) {
  warning("No reference range for the productivity class of these strata ",
          "(they get NA scores; the reference covers ",
          paste(sort(unique(ogr$prod)), collapse = ", "), "):\n",
          paste(missing_ref$stratum, " (", missing_ref$prod, ")", collapse = "\n"),
          call. = FALSE)
}

ogi_cases <- pmap(
  list(ogi_calc$`_name_`, ogi_calc$lower, ogi_calc$upper,
       ogi_calc$minog, ogi_calc$maxog),
  calc_ogi_case
) %>% bind_rows()

ogi_result <- bind_cols(ogi_calc, ogi_cases) %>%
  mutate(ogi = (ogii + ogia) / 2, var = `_name_`) %>%
  select(-`_name_`)

# =============================================================================
# STEP 6 -- Weighting: variable scores -> OGIad per stratum
# =============================================================================
# The nine variables belong to six EU indicator groups. Each group has weight
# 1/6; for groups with two variables each variable has weight 1/12.
#   Native species (pnaut), Deadwood (vha_tg), Indicator species (sukdn): 1/6
#   Old or large trees (vha_ls, nha_gtree), Structural complexity (diqr, vwep),
#   Habitat trees (nha_hoe, nha_pilz): 1/12 each
# The weights sum to exactly 1. The OGIad (mogiw) is the weighted sum of the
# nine variable scores. It is NA if any variable score is missing.

ogi_step6 <- ogi_result %>%
  mutate(
    grup = case_when(
      var == "pnaut"                   ~ "Native species",
      var == "vha_tg"                  ~ "Deadwood",
      var %in% c("vha_ls", "nha_gtree") ~ "Old or large trees",
      var %in% c("diqr", "vwep")        ~ "Structural complexity",
      var %in% c("nha_hoe", "nha_pilz") ~ "Habitat trees",
      var == "sukdn"                   ~ "Indicator species"
    ),
    gew  = if_else(var %in% c("pnaut", "vha_tg", "sukdn"), 1/6, 1/12),
    ogiw = ogi * gew
  ) %>%
  group_by(stratum) %>%
  mutate(
    mogi  = round(mean(ogi, na.rm = TRUE), 2),                 # unweighted mean
    mogiw = if (sum(!is.na(ogi)) == length(ogi_vars)) sum(ogiw) else NA_real_
  ) %>%
  ungroup() %>%
  mutate(
    site = str_split_i(stratum, "_", 1),
    tsa  = str_split_i(stratum, "_", 3)
  ) %>%
  select(stratum, site, tsa, prod, mogiw, mogi, grup, var,
         ogi, ogii, ogia, ogiw, lower, upper, minog, maxog, fall) %>%
  arrange(stratum, var)

# =============================================================================
# OUTPUT
# =============================================================================

ogi_summary <- ogi_step6 %>%
  distinct(stratum, site, tsa, prod, mogiw, mogi) %>%
  arrange(desc(mogiw))

cat("\nOGIad per stratum (mogiw = weighted OGIad; mogi = unweighted mean):\n")
print(as.data.frame(ogi_summary), row.names = FALSE)

dir.create(output_dir, showWarnings = FALSE)
write.csv(ogi_step6,  file.path(output_dir, "ogi_results_by_variable.csv"), row.names = FALSE)
write.csv(ogi_summary, file.path(output_dir, "ogi_results_summary.csv"),     row.names = FALSE)
cat("\nResults written to", output_dir, "/\n")

# =============================================================================
# NOTES FOR USERS
# =============================================================================
# 1. REFERENCE RANGES: og_reference_ranges.csv has ranges for the high and
#    medium productivity classes only (too few plots for the low class). Strata
#    of the low class receive NA scores unless you supply your own reference.
#    The file also holds ranges for variables that are not part of the OGIad;
#    these are ignored. To use another reference, provide a file with the same
#    columns (_name_, prod, ogl, ogu).
#
# 2. STRATIFICATION: bootstrapped comparison ranges of small strata are
#    narrower than the pooled reference range, which lowers the overlap
#    scores. For a homogeneous dataset you can use one stratum per stand
#    (stratum = stand identifier), as in the original OGI of Meyer et al.
#
# 3. REPRODUCIBILITY: the bootstrap is random. Results change slightly with
#    nlauf and seed.
