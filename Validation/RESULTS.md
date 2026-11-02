# UV model validation

How close is the offline clear-sky prediction (UVCore) to reality on sunny days?
Two independent references were used:

| | Reference | What | Period |
|---|---|---|---|
| **A** | **ARPANSA** ground measurements (biometers, 1-min) | 13 Australian stations, 12°S–43°S, 13–583 m | all of 2025 |
| **B** | **Copernicus CAMS** UV index (Open-Meteo air-quality API, 0.4° grid) | 500 cities, 171 countries, 54°S–64°N, 0–3782 m | 1 Aug – 1 Nov 2026 |

Reproduce with `./run.sh` (≈ 10 min). Raw per-day/per-city results are in `results/`.

## Headline (current model)

| | Days | Bias | MAE | RMSE | within ±1 UVI | same WHO category |
|---|---:|---:|---:|---:|---:|---:|
| A — ARPANSA measured, cloud-free days | 898 | −0.03 | 0.40 | **0.52** | **94 %** | 87 % |
| A — same, leave-one-station-out calibration | 898 | −0.04 | 0.41 | 0.55 | 94 % | 87 % |
| B — CAMS, sunny days (466 cities) | 13 578 | +0.07 | 0.61 | **0.84** | **82 %** | 79 % |
| B — CAMS clear-sky product, all days (500 cities) | 46 299 | +0.01 | 0.73 | 1.05 | 75 % | 78 % |

Peak (noon) UV index compared. Bias = UVCore − reference.

### Model history

| Version | Change | ARPANSA RMSE | CAMS sunny RMSE / r | La Paz (3782 m) bias |
|---|---|---:|---:|---:|
| v0 | Madronich 2007 as published, zonal ozone table | 1.52 (+18 %) | 1.78 / 0.940 | — |
| v1 | single scale factor ×0.844 | 0.49 | 0.92 / 0.940 | −2.55 |
| **v2** | **2.5° lat×lon ozone grid (MSR-2) + altitude-dependent aerosol** | 0.52 | **0.84 / 0.952** | **+0.12** |
| v2 + live ozone | daily satellite ozone instead of climatology (what the app uses when it has been online) | **0.50** | **0.80 / 0.957** | +1.20 |

![ARPANSA](results/arpansa.png)
![CAMS](results/cams.png)

## The calibration finding

The first run (v0) used the published Madronich (2007) formula unchanged (`12.5 · μ^2.42 · (Ω/300)^-1.23`).
It overestimated by **+18 %** — against ARPANSA measurements (+18.1 %) *and* against CAMS (+17.5 %),
at every station and nearly independent of sun angle (+15 … +25 % across SZA 0–60°).
The formula describes an idealised aerosol-free atmosphere; real air always holds some aerosol.

Fix: a single scale factor fitted on ARPANSA → `scale = 12.5 × 0.844 = 10.55`. Nothing else changed.

* Leave-one-station-out (fit on 12, test on the 13th): RMSE 0.50, every station within ±8 %.
* **Out-of-sample check:** the factor was fitted on Australia only, yet the global CAMS bias went from
  +17.5 % to **−0.8 %**.
* No seasonal drift in the measurements: monthly bias stays within ±5 % (Jan–Dec).

## v2: regional ozone + altitude-dependent aerosol

Triggered by a check for Namche Bazaar (Nepal, 3440 m) on 1 Nov 2026: v1 predicted a peak of 7.1
while every external forecast was higher — TEMIS 8.3, currentuvindex.com 9.8, WorldWeatherOnline 10–11,
CAMS 12.0, MET Norway 12.1. Two causes:

1. **Ozone.** The zonal table assumed 275 DU; satellites see ~245–255 DU over the Himalaya
   (Tibetan ozone low). Replaced by a 2.5° × 2.5° × 12-month grid of KNMI/TEMIS MSR-2 monthly means
   (2011–2025), 126 KB embedded in the app (`Validation/scripts/build_ozone_grid.py`).
2. **Aerosol vs. altitude.** The ×0.844 calibration is background aerosol, which lives in the lowest
   kilometres. Modelled now as `T(h) = 1 − a·exp(−h / 2 km)` with `a = 0.187` refitted on ARPANSA
   (T = 0.81 at sea level, 0.97 at 3.5 km).

Effect: Namche 7.1 → **8.9** (TEMIS 8.3, external median ≈ 10). High-altitude CAMS bias
La Paz −2.6 → +0.1, Arequipa −2.4 → −0.4; global correlation 0.940 → 0.952; 20–40°S band −13 % → −7 %.
ARPANSA ground truth stays within instrument uncertainty (RMSE 0.49 → 0.52; Canberra, 571 m, now +10 %).

## Live ozone vs. built-in climatology

When online, the app downloads the KNMI/TEMIS satellite ozone forecast and uses it instead of the
climatology. To test that path on the same days, `validate.py --ozone-dir` feeds the model the
**daily assimilated GOME-2C ozone fields** (TEMIS, 12 UTC, the analysis behind that forecast) for
every ARPANSA day of 2025 and every CAMS day of Aug–Oct 2026, instead of the climatology.
Results in `results_live/`.

| | Built-in climatology | Live daily ozone |
|---|---:|---:|
| **ARPANSA** (measured) RMSE / MAE | 0.52 / 0.40 | **0.50 / 0.36** |
| ARPANSA correlation / same WHO category | 0.988 / 87 % | **0.990 / 88 %** |
| ARPANSA bias | −0.4 % | −1.7 % |
| ARPANSA leave-one-station-out RMSE | 0.55 | **0.50** |
| **CAMS** sunny days RMSE / MAE | 0.84 / 0.61 | **0.80 / 0.57** |
| CAMS correlation / within ±1 / same category | 0.952 / 82 % / 79 % | **0.957 / 84 % / 81 %** |

* Ozone variability is a real error source: with the climatology, the remaining day-to-day error
  correlates r = 0.57 with the ozone anomaly. Live ozone reduces the spread of the error ratio from
  7.5 % to 6.2 %.
* **Harmonisation:** GOME-2C NRT reads a stable +1.3 % above MSR-2 (the climatology's source),
  every month and latitude band of 2025 (+1.0…+1.6 %). Forecast values are divided by 1.013 in the app
  (`TEMISOzone.msr2Harmonization`) and here, so forecast and climatology blend without a jump. The
  remaining −1.7 % ARPANSA bias is real: 2025 ozone over Australia was ~1.5 % above the 2011–2025 mean.
* Biggest gains where ozone deviates from its monthly mean: 20–40°S (RMSE 0.88 → 0.61), 40–60°N
  (0.43 → 0.35), Sydney −1.1 → −0.5, Brasília −0.8 → −0.0 vs CAMS.
* High-altitude cities move up vs CAMS (La Paz +0.1 → +1.2, Kathmandu +0.1 → +0.7). There is no
  high-altitude ground truth to tell which is right; for Namche the external forecasts (8.3–12.1,
  median ≈ 10) sit above both.
* The app uses a 0–5-day *forecast* rather than this analysis, so in practice the gain is slightly smaller.

## Where it is still off (CAMS map)

Mean bias per city on sunny days is small in Europe, North America, East Asia and Australia
(Berlin −0.2, London −0.2, New York −0.2, Cairo −0.4, Tokyo −0.7 UVI).
Larger deviations are regional and physically explainable:

* **Too high (red) — aerosol hotspots.** Sumatra/Malaysia (Malacca +3.6:
  Sep–Oct Indonesian fire-haze season), Central Africa (biomass burning), Sahel (dust), India
  (Mumbai +1.5), Riyadh (dust). The app's *Haze / smoke* slider is meant for this.
* **Too low (blue) — parts of the southern subtropics.** Brazil / Australia read ~1 UVI lower than
  CAMS (Sydney −1.1, Brasília −0.8) — but for Australia the *ground measurements* (A) show no such bias,
  which suggests CAMS itself reads high there. (The v1 high-Andes deficit is fixed in v2.)
* Tropics have the weakest day-to-day correlation (r ≈ 0.5–0.65): with the sun near zenith the clear-sky
  value barely changes, so CAMS's variability (aerosol, ozone, its own cloud-screening) dominates.

## Method notes

* **Cloud-free detection (A):** a day counts if, for solar zenith < 60°, the 5-min-smoothed measurement
  follows the *scaled* model curve within 3 % RMS, has ≤ 25 % extra line length (no cloud dips or
  broken-cloud spikes) and a stable measured/model ratio (CV < 6 %). The test is amplitude-free, so it
  does not favour days that agree in magnitude. Peak = mean of ±15 min around solar noon.
  ARPANSA timestamps are local standard time; the UTC offset is detected per station from the data
  (found +8 Perth, +9.5 Adelaide/Alice Springs/Darwin, +10 elsewhere — all correct).
* **Sunny days (B):** CAMS all-sky UV ≥ 95 % of CAMS clear-sky UV at the clear-sky peak hour and the
  hours either side. Both models are compared at the same hourly UTC timestamps.
* **Altitude:** station/city altitude from GeoNames (elevation or DEM).
* Limitations: ARPANSA instrument uncertainty is about ±5–10 %. CAMS is itself a model, not a
  measurement. 2026 CAMS data vs 2025 ARPANSA data (the model uses climatology, so the year does not matter).

## Possible next improvements

1. Offline monthly **aerosol climatology** (e.g. 5° grid, MERRA-2/CAMS AOD) to fix the red regions
   (Sumatra fire haze, India, Sahel).
2. Validate the altitude model against high-altitude *ground* stations (none in the ARPANSA set).
