# OGIad: Adjusted Old-Growth Indicator for European beech forests

R script and reference ranges for calculating the **Adjusted Old-Growth Indicator (OGIad)**, a customized assessment index based on the EU old-growth indicators and on Meyer et al. (2021).

**Citation:** Smith Metok et al. (2027). Tools for implementing EU old-growth indicators for conservation of European beech (*Fagus sylvatica* L.) forests: benchmark ranges and a customized assessment index. *Biological Conservation* 326, 112216. <https://doi.org/10.1016/j.biocon.2026.112216>

## What is in this repository

| File | Purpose |
|------------------------------------|------------------------------------|
| `OGIad_calculation.R` | Calculates the OGIad for your forest strata |
| `og_reference_ranges.csv` | Reference ranges (5th-95th percentile) from ten primary beech forest sites, by productivity class (Table 2 of the paper) |
| `example_plot_data_SYNTHETIC.csv` | **Synthetic** example input (invented numbers, for testing the script only) |

## Quick start

1.  Install R (\>= 4.1) and the tidyverse packages: `install.packages(c("dplyr", "tidyr", "purrr", "stringr", "readr", "tibble"))` (`stringr` \>= 1.5.0).
2.  Put the three files in one folder and set it as the working directory.
3.  Run `OGIad_calculation.R`. It reads the synthetic example by default and writes results to `output/`.
4.  To use your own data, set `path_plot_data` in section 0 of the script.

## Input data

One CSV row per plot, with these columns:

| Column | Description |
|------------------------------------|------------------------------------|
| `plot_id` | Unique plot identifier |
| `site_id` | Site identifier |
| `stratum` | Stratum label; plots with the same label are assessed together |
| `prod` | Productivity class: `high`, `medi` or `lowe` (one class per stratum) |
| `ha` | Plot area (ha) |
| `pnaut` | V1 Share of native tree species (%) |
| `vha_tg` | V2 Coarse woody debris volume (m3/ha) |
| `vha_ls` | V3 Volume of living trees (m3/ha) |
| `nha_gtree` | V4 Very large trees per ha (DBH \>= 80 / 70 / 60 cm for high / medium / low productivity) |
| `vwep` | V5 Development-stage variable (see Table 1 of the paper) |
| `diqr` | V6 Interquartile range of DBH of living trees (cm) |
| `nha_hoe` | V7 Trees with woodpecker cavities and/or rot holes per ha |
| `nha_pilz` | V8 Trees with perennial polypore fungi per ha |
| `sukdn` | V9 Mean successional status of the living stand (1 pioneer, 2 intermediate, 3 climax) |

The script does not derive these variables from raw inventory data; you supply them at plot level. Definitions and thresholds are in Section 2 and Table 1 of the paper.

## How the script works

1.  **Bootstrap.** Plots of each stratum are resampled with replacement (1000 iterations, seed 42), area-weighted means are calculated, and the 5th-95th percentile gives the stratum's comparison range. Strata need at least 10 plots and 0.5 ha in total.
2.  **Comparison.** Each comparison range is scored (0-1) against the reference range of the same productivity class. Scores combine the share of the reference range covered and the share of the comparison range lying inside it. Variables above the reference range score 1 where more is ecologically positive (DBH IQR, habitat trees, deadwood, living volume, very large trees); successional status scores 1 from a lower bound of 2.75.
3.  **Weighting.** The nine variable scores are weighted by the six EU indicator groups (native species, deadwood and indicator species 1/6 each; the other six variables 1/12 each) into one OGIad value per stratum, in column `mogiw`.

## Output

- `output/ogi_results_summary.csv`: one row per stratum. `mogiw` is the OGIad; `mogi` is the unweighted mean.
- `output/ogi_results_by_variable.csv`: per-variable scores (`ogi`, with components `ogii` and `ogia`), the comparison range (`lower`, `upper`), the reference range (`minog`, `maxog`) and the overlap case (`fall`).

## Notes

- Reference ranges exist for **high and medium** productivity only. Strata of the low class receive `NA`.
- `og_reference_ranges.csv` also lists variables that are not part of the OGIad; the script ignores them. Table 2 in the paper shows the same values rounded.
- The bootstrap is random but seeded, so results are reproducible. Other seeds or iteration numbers change results slightly.
- Primary-forest plots that contributed to the reference are not independent of it (see the Discussion of the paper).

## Data availability

Field plot data: Zenodo, <https://zenodo.org/records/14718750>. Plot-level summary data: Zenodo, <https://zenodo.org/records/15222927>. Access conditions are stated on the record pages. The full workflow that derives the plot-level variables from raw inventory data depends on restricted raw data and is not included here.

## License

(Add a license here, e.g. MIT for code.)
