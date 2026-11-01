"""Pick 500 geographically diverse cities from GeoNames cities15000.

Largest city of every country first, then fill by population with a per-country cap,
so all continents and latitude bands are represented.
Usage: select_cities.py cities15000.txt > data/cities.csv
"""
import csv, sys
from collections import defaultdict

rows = []
with open(sys.argv[1], encoding="utf-8") as f:
    for r in csv.reader(f, delimiter="\t", quoting=csv.QUOTE_NONE):
        name, lat, lon, country, pop = r[2], float(r[4]), float(r[5]), r[8], int(r[14] or 0)
        elev = r[15] or r[16]  # elevation, else SRTM/GTOPO DEM
        elev = max(0.0, float(elev)) if elev not in ("", "-9999") else 0.0
        rows.append((pop, name, country, lat, lon, elev))
rows.sort(reverse=True)

N, CAP = 500, 12
chosen, per_country, seen = [], defaultdict(int), set()
for r in rows:  # top city per country (skip tiny countries)
    if r[2] not in seen and r[0] >= 100_000:
        seen.add(r[2]); chosen.append(r); per_country[r[2]] += 1
for r in rows:
    if len(chosen) >= N: break
    if r in chosen or per_country[r[2]] >= CAP: continue
    # avoid near-duplicates (suburbs of the same metro)
    if any(abs(r[3] - c[3]) < 0.5 and abs(r[4] - c[4]) < 0.5 for c in chosen): continue
    chosen.append(r); per_country[r[2]] += 1

w = csv.writer(sys.stdout)
w.writerow(["id", "name", "country", "lat", "lon", "elevation_m", "population"])
for i, (pop, name, country, lat, lon, elev) in enumerate(chosen[:N]):
    w.writerow([i, name, country, f"{lat:.4f}", f"{lon:.4f}", f"{elev:.0f}", pop])
