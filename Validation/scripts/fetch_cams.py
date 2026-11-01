"""Download hourly CAMS UV index (all-sky + clear-sky) for each city from the
Open-Meteo air-quality API (Copernicus CAMS global forecast, 0.4° grid).
Usage: fetch_cams.py data/cities.csv out.jsonl [past_days]
"""
import csv, json, sys, time, urllib.request, urllib.parse, os

cities = list(csv.DictReader(open(sys.argv[1])))
out_path = sys.argv[2]
past_days = int(sys.argv[3]) if len(sys.argv) > 3 else 92
done = set()
if os.path.exists(out_path):
    done = {json.loads(l)["id"] for l in open(out_path)}
BATCH = 25
with open(out_path, "a") as out:
    todo = [c for c in cities if c["id"] not in done]
    for i in range(0, len(todo), BATCH):
        batch = todo[i:i + BATCH]
        q = urllib.parse.urlencode({
            "latitude": ",".join(c["lat"] for c in batch),
            "longitude": ",".join(c["lon"] for c in batch),
            "hourly": "uv_index,uv_index_clear_sky",
            "domains": "cams_global", "timezone": "GMT",
            "past_days": past_days, "forecast_days": 1,
        })
        url = "https://air-quality-api.open-meteo.com/v1/air-quality?" + q
        for attempt in range(5):
            try:
                with urllib.request.urlopen(url, timeout=120) as r:
                    data = json.load(r)
                break
            except Exception as e:
                print("retry", i, e, file=sys.stderr); time.sleep(10 * (attempt + 1))
        else:
            sys.exit("giving up")
        if isinstance(data, dict): data = [data]
        for c, d in zip(batch, data):
            h = d["hourly"]
            out.write(json.dumps({"id": c["id"], "grid_elevation": d.get("elevation"),
                                  "time": h["time"], "uv": h["uv_index"], "uv_clear": h["uv_index_clear_sky"]}) + "\n")
        out.flush()
        print(f"{i + len(batch)}/{len(todo)}", file=sys.stderr)
        time.sleep(2)
