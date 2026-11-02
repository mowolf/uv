#!/usr/bin/env bash
# Reproduce the validation. Needs: Swift 5.9+, Python 3 with numpy + matplotlib, internet.
set -euo pipefail
cd "$(dirname "$0")"
WORK=${WORK:-.work}
mkdir -p "$WORK/arpansa"

swift build -c release

# City list (GeoNames) – data/cities.csv is committed; regenerate with:
if [ ! -f "$WORK/cities15000.txt" ]; then
  curl -sSL -o "$WORK/cities15000.zip" https://download.geonames.org/export/dump/cities15000.zip
  python3 -c "import zipfile,sys;zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "$WORK/cities15000.zip" "$WORK"
fi
[ -f data/cities.csv ] || python3 scripts/select_cities.py "$WORK/cities15000.txt" > data/cities.csv

# ARPANSA 1-minute measured UV, 2025 (data.gov.au, CC-BY)
if [ -z "$(ls "$WORK/arpansa" 2>/dev/null)" ]; then
  curl -sS "https://data.gov.au/data/api/3/action/package_search?q=ultraviolet-radiation-index&rows=50" | python3 -c "
import json,sys
for p in json.load(sys.stdin)['result']['results']:
    if p['name'].startswith('ultraviolet-radiation-index'):
        for r in p['resources']:
            if '2025' in r['url']: print(r['url'])" | (cd "$WORK/arpansa" && xargs -n1 -P6 curl -sSLO)
fi

# CAMS hourly UV for the last 92 days (Open-Meteo air-quality API)
python3 scripts/fetch_cams.py data/cities.csv "$WORK/cams.jsonl" 92

python3 scripts/validate.py --cities data/cities.csv --cams "$WORK/cams.jsonl" \
  --arpansa "$WORK/arpansa" --geonames "$WORK/cities15000.txt" --out results

# Same test with live ozone: daily KNMI/TEMIS GOME-2C assimilated fields (needs `pip install pyhdf`)
mkdir -p "$WORK/o3daily"
python3 - "$WORK/cams.jsonl" <<'PY' | (cd "$WORK/o3daily" && xargs -n1 -P8 curl -sSfLO -C - 2>/dev/null || true)
import json, sys
from datetime import date, timedelta
days = {date(2025, 1, 1) + timedelta(i) for i in range(365)}           # ARPANSA year
t = json.loads(open(sys.argv[1]).readline())["time"]
d0, d1 = date.fromisoformat(t[0][:10]), date.fromisoformat(t[-1][:10])  # CAMS period
days |= {d0 + timedelta(i) for i in range(-1, (d1 - d0).days + 2)}
for d in sorted(days):
    print(f"https://d1qb6yzwaaq4he.cloudfront.net/protocols/o3field/gome2c/{d:%Y}/{d:%m}/o3col_gome2c_{d:%Y%m%d}12.hdf")
PY
python3 scripts/validate.py --cities data/cities.csv --cams "$WORK/cams.jsonl" \
  --arpansa "$WORK/arpansa" --geonames "$WORK/cities15000.txt" --ozone-dir "$WORK/o3daily" --out results_live
