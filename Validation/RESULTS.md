# UV model validation

How close is the offline clear-sky prediction (UVCore) to reality on sunny days?
Two independent references were used:

| | Reference | What | Period |
|---|---|---|---|
| **A** | **ARPANSA** ground measurements (biometers, 1-min) | 13 Australian stations, 12°S–43°S, 13–583 m | all of 2025 |
| **B** | **Copernicus CAMS** UV index (Open-Meteo air-quality API, 0.4° grid) | 500 cities, 171 countries, 54°S–64°N, 0–3782 m | 1 Aug – 1 Nov 2026 |

Reproduce with `./run.sh` (≈ 10 min). Raw per-day/per-city results are in `results/`.

## Headline

| | Days | Bias | MAE | RMSE | within ±1 UVI | same WHO category |
|---|---:|---:|---:|---:|---:|---:|
| A — ARPANSA measured, cloud-free days | 898 | −0.02 | 0.37 | **0.49** | **95 %** | 87 % |
| A — same, leave-one-station-out calibration | 898 | −0.04 | 0.38 | 0.50 | 95 % | 87 % |
| B — CAMS, sunny days (466 cities) | 13 578 | −0.06 | 0.67 | 0.92 | 79 % | 77 % |
| B — CAMS clear-sky product, all days (500 cities) | 46 299 | +0.01 | 0.73 | 1.08 | 76 % | 78 % |

Peak (noon) UV index compared. Bias = UVCore − reference.

![ARPANSA](results/arpansa.png)
![CAMS](results/cams.png)

## The calibration finding

The first run used the published Madronich (2007) formula unchanged (`12.5 · μ^2.42 · (Ω/300)^-1.23`).
It overestimated by **+18 %** — against ARPANSA measurements (+18.1 %) *and* against CAMS (+17.5 %),
at every station and nearly independent of sun angle (+15 … +25 % across SZA 0–60°).
The formula describes an idealised aerosol-free atmosphere; real air always holds some aerosol.

Fix: a single scale factor fitted on ARPANSA → `scale = 12.5 × 0.844 = 10.55`. Nothing else changed.

* Leave-one-station-out (fit on 12, test on the 13th): RMSE 0.50, every station within ±8 %.
* **Out-of-sample check:** the factor was fitted on Australia only, yet the global CAMS bias went from
  +17.5 % to **−0.8 %**.
* No seasonal drift in the measurements: monthly bias stays within ±5 % (Jan–Dec).

## Where it is still off (CAMS map)

Mean bias per city on sunny days is small in Europe, North America, East Asia and Australia
(Berlin −0.2, London −0.2, New York −0.2, Cairo −0.4, Tokyo −0.7 UVI).
Larger deviations are regional and physically explainable:

* **Too high (red) — aerosol hotspots.** Sumatra/Malaysia (Malacca +4.2, Palembang +3.0, Singapore +2.8:
  Sep–Oct Indonesian fire-haze season), Central Africa (biomass burning), Sahel (dust), India
  (Mumbai +2.0, Kolkata +1.6, Delhi +1.0), Riyadh (dust). The app's *Haze / smoke* slider is meant for this.
* **Too low (blue) — high Andes and parts of the southern subtropics.** La Paz (3782 m) −2.6,
  Arequipa −2.4: the 7 %/km altitude gain is probably too small at very high altitude, and tropical
  ozone there is lower than the zonal climatology. Southern Africa / Brazil / Australia read 1–1.5 UVI
  lower than CAMS — but for Australia the *ground measurements* (A) show no such bias, which suggests
  CAMS itself reads high there.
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

1. Offline monthly **aerosol climatology** (e.g. 5° grid, MERRA-2/CAMS AOD) to fix the red regions.
2. A latitude/longitude **ozone climatology** instead of zonal means (Andes, Tibet).
3. Re-check the altitude gradient against high-altitude stations.
