# UV Index (iOS, offline-first)

Calculates the UV index on-device from **time/date + GPS position (lat, lon, altitude)**, no network needed.
When online, the app only shares an approximate area (0.25° grid) to download the ozone forecast and a
~1 km-rounded position to look up the town name; see [PRIVACY.md](PRIVACY.md).

```
Validation/        Accuracy test vs. ARPANSA measurements + CAMS (500 cities), ./run.sh
Packages/UVCore/   Pure-Swift calculation library (Foundation only, unit-tested, runs on Linux too)
App/               SwiftUI iOS 26 app (Liquid Glass, Swift Charts, CoreLocation), XcodeGen spec
```

## Build

```sh
# Core library + tests (macOS or Linux)
cd Packages/UVCore && swift test
swift run uvdemo 48.14 11.58 520 2025-06-21        # prints a day's curve in the terminal

# iOS app (Xcode 26+, iOS 26 deployment target)
brew install xcodegen
cd App && xcodegen && open UVIndex.xcodeproj
```

## App design
- Brand colours from the app icon (`App/IconSource`): night-sky navy and sun amber. Dark mode uses
  the navy sky; light mode a pale sky with navy text (readable in bright sun). Both carry a glow in
  the current UV risk colour (`BrandBackground`, shared with the widget). Accent: deep blue (light) /
  amber (dark). The launch screen uses the background colour.
- App icon: white "UV" inside a gauge in the UV-scale colours with the sun as marker; standard, dark
  and tinted variants.
- Main screen: the icon's gauge (`UVGauge`, shared with the widgets) around the whole-number UV,
  filled up to the current value. It sweeps up on launch and moves when conditions or the day change.
  Content sits directly on the background plus one quiet card (chart + key times); Liquid Glass is
  only used for floating controls (toolbar, day bar with a date popover). The chart draws itself
  left to right when the day changes. All motion respects Reduce Motion.
- Widgets (home screen small/medium, lock screen circular/rectangular/inline): gauge with the current
  UV, daily max and the UV ≥ 3 time range; medium adds the day curve. The widget takes a coarse location fix itself (`NSWidgetWantsLocation`,
  falls back to the last known position) and computes everything offline; 15-min timeline; after
  sunset it shows tomorrow.
- Hero answers "do I need protection, and when?": whole-number UV now (WHO reporting), risk badge,
  what it assumes ("Assuming clear sky · Adjust"), the UV ≥ 3 window relative to now and the peak time.
  After sunset it offers tomorrow's peak.
- Conditions sheet: presets (Sunny / Partly cloudy / Overcast / Rain) and surroundings; cloud sliders,
  haze, ozone override and daily dose under *Advanced*. Conditions belong to one calendar day; today's
  are saved and reset at midnight.
- Location: GPS (town name via Apple's geocoder when online), or a manual place from a built-in list of
  500 cities (offline, with elevation), online search, or typed-in coordinates. Works with location
  access denied.
- Chart spans daylight ± 1 h; gridlines sit on the rounded-UV category boundaries (2.5 → "3", …).
- Chart: current UV marked at "now"; dragging shows time, UV level, clear-sky value and sun angle
  (haptic tick per UV level). Hours without leading zeros, UV scale on the right, curve and fill in
  a smooth WHO-colour gradient (fill fades out downwards).
- Settings (gear): UV alerts – local notifications when the UV index reaches a chosen level (1–11)
  and/or drops below it again. Planned on-device for the next 14 days (today with today's conditions,
  later days clear sky) and re-planned on every app start, when position, conditions, ozone or
  settings change, and every morning by a `BGAppRefreshTask` (earliest 06:30; iOS picks the time)
  that uses the system's last known position (or the manual place) and refreshes ozone when online.
  Settings lists the next alerts. About moved into Settings.
- About: disclaimer, privacy summary, data sources. `PrivacyInfo.xcprivacy` is shared by app
  and widget.

## How the UV index is calculated

1. **Sun position** – `SolarCalculator` (NOAA solar calculator / Meeus). Gives zenith angle,
   azimuth, declination, equation of time and Earth–sun distance. Accuracy ≪ 0.1°.
2. **Ozone** – `OzoneClimatology`: embedded 2.5° × 2.5° monthly total-ozone grid (KNMI/TEMIS MSR-2,
   2011–2025, 126 KB), bilinear in space and linear in time. Captures the Tibetan ozone low and the
   Antarctic ozone hole.
   **Live refinement:** when online, the app and widget download the KNMI/TEMIS satellite ozone forecast
   (today + 5 days) for the current position (at most every 12 h or after moving > 50 km) and cache it
   (`OzoneForecast`). Inside the forecast window it replaces the climatology; afterwards its anomaly fades
   out (e-folding 3 days). Offline → cache → climatology. Priority: manual override > forecast > climatology.
   Tested with daily satellite ozone: RMSE vs. ARPANSA 0.52 → 0.50, vs. CAMS 0.84 → 0.80.
3. **Clear-sky UV (V1)** – Madronich (2007), calibrated against ground measurements:
   `UVI = 12.5 · cos(SZA)^2.42 · (O₃/300 DU)^-1.23`
   × `(1 AU / r)²` (Earth–sun distance, ±3.4 %)
   × `(1 + 0.07 · altitude_km)` (thinner air column)
   × `(1 − 0.187 · exp(−altitude / 2 km))` (background aerosol, fitted on ARPANSA; less of it at altitude).
4. **Weather (V2)** – multiplicative factors from user input (`WeatherConditions`):
   | Input | Factor |
   |---|---|
   | Cloud cover `c` + type | `1 − a·c^2.5`, a = 0.20 thin / 0.55 medium / 0.85 thick |
   | Haze (aerosol optical depth τ) | `exp(−0.25·τ)` |
   | Surroundings (albedo A) | `(1 − 0.02·0.3)/(1 − A·0.3)`: snow ≈ +30 %, sand ≈ +4 % |
   | Ozone override | replaces climatology |
5. **Daily curve** – `DailyUVForecast` samples the local calendar day every 5 min (DST-safe) and
   derives peak / solar noon, sunrise/sunset (polar day/night aware), UV ≥ 3 protection windows
   and the daily erythemal dose (SED).

Validated on sunny days against 898 cloud-free days of ARPANSA ground measurements (RMSE 0.5 UVI,
94 % within ±1) and CAMS for 500 cities worldwide (bias +0.9 %, r 0.95): see [Validation/RESULTS.md](Validation/RESULTS.md).

## Limitations / next steps
- No cloud forecast: conditions are user input; the widget always assumes a clear sky.
- Cloud factors are empirical averages – broken cumulus can briefly *enhance* UV above clear sky.
- Uses the device time zone for "today", also for a manually chosen place in another time zone.

## Install on your iPhone

**Option A – Mac + cable (fastest):** `cd App && xcodegen`, open `UVIndex.xcodeproj`, select your team
under *Signing & Capabilities*, plug in the iPhone (Developer Mode on) and press Run.

**Option B – TestFlight via GitHub Actions (no Mac needed):** every push to `main` builds the app on a
macOS runner and uploads it to TestFlight (`.github/workflows/ios.yml`). One-time setup:

1. [App Store Connect](https://appstoreconnect.apple.com) → *Apps* → **+ New App**: platform iOS,
   bundle ID `com.moritzwolf.uvindex` (register it first under *Certificates, IDs & Profiles → Identifiers*
   if it isn't listed), any name/SKU.
2. *Users and Access → Integrations → App Store Connect API* → generate a **Team key** with the
   **Admin** role (needed for cloud-managed signing). Download the `.p8` file once.
3. GitHub repo → *Settings → Secrets and variables → Actions*, add:
   | Secret | Value |
   |---|---|
   | `APPLE_TEAM_ID` | 10-character Team ID (developer.apple.com → Membership) |
   | `ASC_KEY_ID` | Key ID of the API key |
   | `ASC_ISSUER_ID` | Issuer ID shown above the key list |
   | `ASC_KEY_P8` | full contents of the `.p8` file, including the BEGIN/END lines |
4. Re-run the workflow (*Actions → iOS → Run workflow*). After processing (~5–15 min) the build appears
   in App Store Connect → TestFlight. Add yourself as an internal tester and install via the TestFlight app.

CI archives unsigned and signs only during export, with a cloud-managed *Apple Distribution*
certificate, so runs don't create certificates. If signing ever fails with "maximum number of
certificates", revoke the unused *Apple Development* certificates (created "via API" by earlier CI
runs) under *Certificates, IDs & Profiles → Certificates*.
