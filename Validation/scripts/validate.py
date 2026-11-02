"""Validate the UVCore clear-sky model.

A) Ground truth: ARPANSA 1-minute measured UV index (13 Australian stations, 2025),
   restricted to automatically detected cloud-free days.
B) Global: 500 cities vs. Copernicus CAMS UV index (Open-Meteo air-quality API),
   restricted to sunny days (CAMS all-sky ≥ 95 % of CAMS clear-sky around noon).

Usage:
  validate.py --cities data/cities.csv --cams cams.jsonl --arpansa DIR --geonames cities15000.txt --out results/
Requires the `uvbatch` tool: `swift build -c release` in Validation/.
"""
import argparse, csv, glob, json, math, os, subprocess
from collections import defaultdict
from datetime import datetime, timezone, timedelta

import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

HERE = os.path.dirname(os.path.abspath(__file__))
UVBATCH = os.path.join(HERE, "..", ".build", "release", "uvbatch")


# Optional "live" ozone: daily KNMI/TEMIS GOME-2C assimilated total-ozone fields (0.5°, 12 UTC).
OZONE = None


class DailyOzone:
    """Daily global ozone fields o3col_gome2c_YYYYMMDD12.hdf; bilinear in space, linear in time."""

    # GOME-2C NRT reads +1.3 % above MSR-2 (the climatology's source); same factor as the app
    # (TEMISOzone.msr2Harmonization).
    HARMONIZATION = 1.013

    def __init__(self, directory):
        from pyhdf.SD import SD, SDC
        self.fields = {}
        for path in glob.glob(os.path.join(directory, "o3col_gome2c_*12.hdf")):
            day = datetime.strptime(os.path.basename(path)[13:21], "%Y%m%d").replace(hour=12, tzinfo=timezone.utc)
            sd = SD(path, SDC.READ)
            at = sd.attributes()
            # Grid differs by period (2025: 1° × 1.5°, 2026: 0.5° × 0.5°) – read it from the file.
            self.fields[day.timestamp()] = (sd.select("O3_column").get().astype(float),
                                            float(at["Latitude_step"]), float(at["Longitude_step"]),
                                            float(at["Longitude_range"][0]))
        self.times = sorted(self.fields)

    def _at(self, entry, lat, lon):
        field, dlat, dlon, lon0 = entry
        nlat, nlon = field.shape
        y = (min(max(lat, -90), 90) + 90) / dlat
        j0 = min(int(y), nlat - 2); ty = y - j0
        x = ((lon - lon0) / dlon) % nlon
        i0 = int(x) % nlon; i1 = (i0 + 1) % nlon; tx = x - int(x)
        a = field[j0, i0] * (1 - tx) + field[j0, i1] * tx
        b = field[j0 + 1, i0] * (1 - tx) + field[j0 + 1, i1] * tx
        return a * (1 - ty) + b * ty

    def ozone(self, lat, lon, ts):
        """DU at time ts, or None outside the available days."""
        import bisect
        k = bisect.bisect_left(self.times, ts)
        if 0 < k < len(self.times) and self.times[k] - self.times[k - 1] <= 2 * 86400:
            t0, t1 = self.times[k - 1], self.times[k]
            w = (ts - t0) / (t1 - t0)
            v = self._at(self.fields[t0], lat, lon) * (1 - w) + self._at(self.fields[t1], lat, lon) * w
            return v / self.HARMONIZATION
        for t in (self.times[k - 1] if k > 0 else None, self.times[k] if k < len(self.times) else None):
            if t is not None and abs(ts - t) <= 12 * 3600:
                return self._at(self.fields[t], lat, lon) / self.HARMONIZATION
        return None


_oz_cache = {}


def ozone_for(lat, lon, ts):
    """Live ozone for one (place, day) – evaluated at local solar noon of that day and cached."""
    if OZONE is None:
        return None
    lat, lon = float(lat), float(lon)
    noon = (int((ts + lon / 15 * 3600) // 86400) * 86400) + 43200 - lon / 15 * 3600
    key = (round(lat, 3), round(lon, 3), noon)
    if key not in _oz_cache:
        _oz_cache[key] = OZONE.ozone(lat, lon, noon)
    return _oz_cache[key]


def run_model(rows):
    """rows: iterable of (id, lat, lon, alt, unix_ts). Returns dict (id, ts) -> (uvi, sza, ozone).
    Uses live ozone (if loaded) as the model's ozone override, else the built-in climatology."""
    def line(i, la, lo, al, t):
        oz = ozone_for(la, lo, t)
        return f"{i},{la},{lo},{al},{int(t)}" + (f",{oz:.1f}" if oz is not None else "") + "\n"
    inp = "".join(line(*r) for r in rows)
    res = subprocess.run([UVBATCH], input=inp, capture_output=True, text=True, check=True).stdout
    out = {}
    for line in res.splitlines():
        i, t, uvi, sza, oz = line.split(",")
        out[(i, int(t))] = (float(uvi), float(sza), float(oz))
    return out


def stats(pred, ref):
    pred, ref = np.asarray(pred), np.asarray(ref)
    d = pred - ref
    return {
        "n": int(len(d)),
        "bias": float(d.mean()),
        "mae": float(np.abs(d).mean()),
        "rmse": float(np.sqrt((d ** 2).mean())),
        "rel_bias_pct": float(100 * d.sum() / ref.sum()),
        "r": float(np.corrcoef(pred, ref)[0, 1]) if len(d) > 2 else float("nan"),
        "within_1_uvi_pct": float(100 * (np.abs(d) <= 1).mean()),
        "same_category_pct": float(100 * np.mean([cat(p) == cat(r) for p, r in zip(pred, ref)])),
    }


def cat(u):
    u = round(u)
    return 0 if u < 3 else 1 if u < 6 else 2 if u < 8 else 3 if u < 11 else 4


# ---------------------------------------------------------------- A) ARPANSA

def nearest_dem(lat, lon, geonames):
    best, be = 1e9, 0.0
    for la, lo, el in geonames:
        d = (la - lat) ** 2 + ((lo - lon) * math.cos(math.radians(lat))) ** 2
        if d < best:
            best, be = d, el
    return be


def load_geonames(path):
    g = []
    with open(path, encoding="utf-8") as f:
        for r in csv.reader(f, delimiter="\t", quoting=csv.QUOTE_NONE):
            if r[8] != "AU":
                continue
            el = r[15] or r[16]
            g.append((float(r[4]), float(r[5]), max(0.0, float(el)) if el not in ("", "-9999") else 0.0))
    return g


def validate_arpansa(directory, geonames_path, outdir):
    geo = load_geonames(geonames_path)
    results, per_station, timeseries = [], {}, {}
    for path in sorted(glob.glob(os.path.join(directory, "uv-*-2025.csv"))):
        station = os.path.basename(path)[3:-9].replace("-", " ").title()
        by_day = defaultdict(list)
        lat = lon = None
        with open(path, encoding="utf-8-sig") as f:
            for r in csv.DictReader(f):
                try:
                    u = float(r["UV_Index"])
                except ValueError:
                    continue
                lat, lon = float(r["Lat"]), float(r["Lon"])
                by_day[r["Date-Time"][:10]].append((r["Date-Time"], u))
        alt = nearest_dem(lat, lon, geo)

        # ARPANSA timestamps are local *standard* time. Find the offset from the measurements:
        # the hour offset whose measured-peak time best matches solar noon.
        def to_ts(s, offset_h):
            dt = datetime.strptime(s, "%Y-%m-%d %H:%M:%S").replace(tzinfo=timezone(timedelta(hours=offset_h)))
            return dt.timestamp()
        std_offset = round(lon / 15 * 2) / 2  # first guess
        cands = [std_offset - 1, std_offset - 0.5, std_offset, std_offset + 0.5, std_offset + 1]
        sample_days = sorted(by_day)[::15]
        best = None
        for off in cands:
            rows = [("s", lat, lon, alt, to_ts(s, off)) for d in sample_days for s, _ in by_day[d][::5]]
            m = run_model(rows)
            err = 0
            for d in sample_days:
                pts = by_day[d][::5]
                meas = np.array([u for _, u in pts])
                pred = np.array([m[("s", int(to_ts(s, off)))][0] for s, _ in pts])
                if meas.max() > 1 and pred.max() > 1:
                    err += abs(int(np.argmax(meas)) - int(np.argmax(pred)))
            if best is None or err < best[0]:
                best = (err, off)
        offset = best[1]

        rows = [(d, lat, lon, alt, to_ts(s, offset)) for d, pts in by_day.items() for s, _ in pts]
        model = run_model(rows)

        clear_days = []
        for d, pts in sorted(by_day.items()):
            if len(pts) < 1300:
                continue  # data gaps
            meas = np.array([u for _, u in pts])
            pred = np.array([model[(d, int(to_ts(s, offset)))][0] for s, _ in pts])
            sza = np.array([model[(d, int(to_ts(s, offset)))][1] for s, _ in pts])
            win = sza < 60
            if win.sum() < 120 or pred.max() < 1:
                continue
            # 5-min running mean to remove sensor noise
            k = np.ones(5) / 5
            ms = np.convolve(meas, k, mode="same")
            ratio = ms[win] / np.maximum(pred[win], 1e-3)
            scale = np.median(ratio)
            # Clear-day test (shape only, amplitude free): measured curve must follow the scaled
            # model curve closely and be smooth (no cloud dips or broken-cloud spikes).
            resid = ms[win] - scale * pred[win]
            line_meas = np.abs(np.diff(ms[win])).sum()
            line_pred = np.abs(np.diff(scale * pred[win])).sum()
            rms_rel = np.sqrt(np.mean(resid ** 2)) / (scale * pred[win].max())
            if rms_rel < 0.03 and line_meas < 1.25 * line_pred and np.std(ratio) / scale < 0.06:
                i_peak = int(np.argmax(pred))
                lo, hi = max(0, i_peak - 15), i_peak + 16
                meas_peak = float(np.mean(meas[lo:hi]))  # ±15 min around solar noon
                pred_peak = float(np.mean(pred[lo:hi]))
                oz = model[(d, int(to_ts(pts[i_peak][0], offset)))][2]
                clear_days.append((d, pred_peak, meas_peak, oz, float(sza[i_peak])))
        per_station[station] = {
            "lat": lat, "lon": lon, "alt_m": alt, "utc_offset_h": offset, "clear_days": len(clear_days),
            **(stats([c[1] for c in clear_days], [c[2] for c in clear_days]) if len(clear_days) > 2 else {}),
        }
        timeseries[station] = clear_days
        for c in clear_days:
            results.append((station, *c))
        print(f"ARPANSA {station:14s} offset {offset:+.1f} alt {alt:4.0f} m  clear days {len(clear_days)}")

    pred = [r[2] for r in results]
    meas = [r[3] for r in results]
    # Calibration check: median measured/predicted ratio, and leave-one-station-out errors
    # when the scale factor is re-fitted on the other 12 stations (honest out-of-sample estimate).
    st = np.array([r[0] for r in results])
    p_arr, m_arr = np.array(pred), np.array(meas)
    logr = np.log(m_arr / p_arr)
    loso_pred, loso_meas = [], []
    for s in sorted(set(st)):
        k = np.exp(np.median(logr[st != s]))
        loso_pred += list(k * p_arr[st == s]); loso_meas += list(m_arr[st == s])
    calibration = {"median_measured_over_predicted": float(np.exp(np.median(logr))),
                   "leave_one_station_out": stats(loso_pred, loso_meas)}
    summary = {"overall": stats(pred, meas), "calibration": calibration, "stations": per_station}
    with open(os.path.join(outdir, "arpansa_clear_days.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["station", "date", "predicted_noon_uvi", "measured_noon_uvi", "ozone_du", "sza_deg"])
        for r in results:
            w.writerow([r[0], r[1], f"{r[2]:.2f}", f"{r[3]:.2f}", f"{r[4]:.0f}", f"{r[5]:.1f}"])

    # plots
    fig, ax = plt.subplots(1, 2, figsize=(12, 5.2))
    stations = sorted(timeseries)
    cmap = plt.get_cmap("tab20")
    for i, s in enumerate(stations):
        cd = timeseries[s]
        ax[0].scatter([c[2] for c in cd], [c[1] for c in cd], s=8, alpha=0.7, color=cmap(i % 20), label=s)
    m = max(max(pred), max(meas)) + 1
    ax[0].plot([0, m], [0, m], "k-", lw=1)
    ax[0].plot([0, m], [0, 1.1 * m], "k:", lw=0.8)
    ax[0].plot([0, m], [0, 0.9 * m], "k:", lw=0.8)
    ax[0].set_xlabel("Measured noon UV index (ARPANSA)")
    ax[0].set_ylabel("Predicted clear-sky UV index (UVCore)")
    o = summary["overall"]
    ax[0].set_title(f"Cloud-free days, 13 stations, 2025 (n={o['n']})\n"
                    f"bias {o['bias']:+.2f}  RMSE {o['rmse']:.2f}  r={o['r']:.3f}")
    ax[0].legend(fontsize=7, markerscale=2, ncol=2)
    for s in ("Darwin", "Sydney", "Kingston"):
        if s in timeseries:
            cd = timeseries[s]
            dts = [datetime.strptime(c[0], "%Y-%m-%d") for c in cd]
            l, = ax[1].plot(dts, [c[1] for c in cd], "-", lw=1, label=f"{s} predicted")
            ax[1].scatter(dts, [c[2] for c in cd], s=8, color=l.get_color(), label=f"{s} measured")
    ax[1].set_ylabel("Noon UV index")
    ax[1].set_title("Seasonal cycle on cloud-free days")
    ax[1].legend(fontsize=7)
    fig.autofmt_xdate()
    fig.tight_layout()
    fig.savefig(os.path.join(outdir, "arpansa.png"), dpi=130)
    return summary


# ---------------------------------------------------------------- B) CAMS global

def validate_cams(cities_path, cams_path, outdir):
    cities = {c["id"]: c for c in csv.DictReader(open(cities_path))}
    cams = [json.loads(l) for l in open(cams_path)]

    rows = []
    for d in cams:
        c = cities[d["id"]]
        for t in d["time"]:
            ts = datetime.strptime(t, "%Y-%m-%dT%H:%M").replace(tzinfo=timezone.utc).timestamp()
            rows.append((d["id"], c["lat"], c["lon"], c["elevation_m"], ts))
    model = run_model(rows)

    sunny, allclear = [], []
    per_city = {}
    for d in cams:
        c = cities[d["id"]]
        days = defaultdict(list)
        for t, u, uc in zip(d["time"], d["uv"], d["uv_clear"]):
            if u is None or uc is None:
                continue
            ts = int(datetime.strptime(t, "%Y-%m-%dT%H:%M").replace(tzinfo=timezone.utc).timestamp())
            ours, sza, oz = model[(d["id"], ts)]
            # group by local solar day
            solar_day = datetime.fromtimestamp(ts + float(c["lon"]) / 15 * 3600, timezone.utc).date()
            days[solar_day].append((ts, u, uc, ours, sza, oz))
        city_sunny = []
        for day, hrs in days.items():
            if len(hrs) < 20:
                continue
            i = max(range(len(hrs)), key=lambda k: hrs[k][2])  # CAMS clear-sky peak hour
            if hrs[i][2] < 0.5:
                continue
            ours_peak = max(h[3] for h in hrs)
            cams_clear_peak = hrs[i][2]
            cams_peak = max(h[1] for h in hrs)
            allclear.append((d["id"], ours_peak, cams_clear_peak, hrs[i][5], float(c["lat"])))
            nb = [hrs[k] for k in (i - 1, i, i + 1) if 0 <= k < len(hrs)]
            if all(h[1] >= 0.95 * h[2] for h in nb if h[2] > 0.3):
                city_sunny.append((ours_peak, cams_peak))
                sunny.append((d["id"], ours_peak, cams_peak, hrs[i][5], float(c["lat"]), float(c["elevation_m"])))
        if city_sunny:
            per_city[d["id"]] = {"name": c["name"], "country": c["country"], "lat": float(c["lat"]),
                                 "lon": float(c["lon"]), "elev": float(c["elevation_m"]),
                                 "sunny_days": len(city_sunny),
                                 "bias": float(np.mean([a - b for a, b in city_sunny]))}

    s_sunny = stats([s[1] for s in sunny], [s[2] for s in sunny])
    s_clear = stats([s[1] for s in allclear], [s[2] for s in allclear])

    bands = {}
    edges = [-60, -40, -20, 0, 20, 40, 60, 75]
    for lo, hi in zip(edges, edges[1:]):
        sel = [s for s in sunny if lo <= s[4] < hi]
        if len(sel) > 10:
            bands[f"{lo}..{hi}"] = stats([s[1] for s in sel], [s[2] for s in sel])

    summary = {"sunny_days": s_sunny, "clear_sky_all_days": s_clear, "latitude_bands": bands,
               "cities_with_sunny_days": len(per_city), "cities": len(cams)}
    with open(os.path.join(outdir, "cams_city_bias.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["id", "name", "country", "lat", "lon", "elevation_m", "sunny_days", "mean_bias_uvi"])
        for i, v in sorted(per_city.items(), key=lambda kv: int(kv[0])):
            w.writerow([i, v["name"], v["country"], v["lat"], v["lon"], v["elev"], v["sunny_days"], f"{v['bias']:.2f}"])

    # plots
    fig, ax = plt.subplots(1, 2, figsize=(12, 5.2))
    x = np.array([s[2] for s in sunny]); y = np.array([s[1] for s in sunny])
    h = ax[0].hexbin(x, y, gridsize=45, cmap="viridis", mincnt=1, bins="log")
    m = max(x.max(), y.max()) + 1
    ax[0].plot([0, m], [0, m], "w-", lw=1)
    ax[0].set_xlabel("CAMS daily max UV index (sunny days)")
    ax[0].set_ylabel("UVCore clear-sky daily max")
    ax[0].set_title(f"{len(per_city)} cities, sunny days Aug–Oct 2026 (n={s_sunny['n']})\n"
                    f"bias {s_sunny['bias']:+.2f}  RMSE {s_sunny['rmse']:.2f}  r={s_sunny['r']:.3f}")
    fig.colorbar(h, ax=ax[0], label="days")
    lats = [v["lat"] for v in per_city.values()]
    lons = [v["lon"] for v in per_city.values()]
    b = [v["bias"] for v in per_city.values()]
    sc = ax[1].scatter(lons, lats, c=b, cmap="RdBu_r", vmin=-2, vmax=2, s=14)
    ax[1].set_xlim(-180, 180); ax[1].set_ylim(-60, 75)
    ax[1].set_xlabel("Longitude"); ax[1].set_ylabel("Latitude")
    ax[1].set_title("Mean bias per city (UVCore − CAMS), sunny days")
    ax[1].grid(alpha=0.3)
    fig.colorbar(sc, ax=ax[1], label="UV index")
    fig.tight_layout()
    fig.savefig(os.path.join(outdir, "cams.png"), dpi=130)
    return summary


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--cities", required=True)
    p.add_argument("--cams", required=True)
    p.add_argument("--arpansa", required=True)
    p.add_argument("--geonames", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--ozone-dir", help="daily GOME-2C ozone fields → use live ozone instead of climatology")
    a = p.parse_args()
    if a.ozone_dir:
        OZONE = DailyOzone(a.ozone_dir)
        print(f"live ozone: {len(OZONE.times)} daily fields")
    os.makedirs(a.out, exist_ok=True)
    result = {"arpansa": validate_arpansa(a.arpansa, a.geonames, a.out),
              "cams": validate_cams(a.cities, a.cams, a.out)}
    with open(os.path.join(a.out, "summary.json"), "w") as f:
        json.dump(result, f, indent=2)
    print(json.dumps({"arpansa": result["arpansa"]["overall"],
                      "cams_sunny": result["cams"]["sunny_days"],
                      "cams_clear_all": result["cams"]["clear_sky_all_days"],
                      "bands": result["cams"]["latitude_bands"]}, indent=1))
