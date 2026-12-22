"""Import OpenStreetMap station coordinates and real curved track geometry
from railpull/data/out/ into rail_pulse/assets/data/.

Outputs:
  1. Updates rail_pulse/assets/data/overlay.json (fills missing lat/lng only)
  2. Creates rail_pulse/assets/data/tracks.json (compact flat [lat, lng, ...] keyed by "A>B")

Usage:
    python rail_pulse/tool/import_osm_tracks.py
"""

import csv
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT_DIR = ROOT / "railpull" / "data" / "out"
STATIONS_CSV = OUT_DIR / "stations.csv"
TRACKS_GEOJSON = OUT_DIR / "tracks.geojson"

ASSETS_DIR = ROOT / "rail_pulse" / "assets" / "data"
OVERLAY_PATH = ASSETS_DIR / "overlay.json"
TRACKS_OUT = ASSETS_DIR / "tracks.json"


def main() -> None:
    # 1. Merge missing OSM station coordinates into overlay.json
    overlay = json.loads(OVERLAY_PATH.read_text(encoding="utf-8"))
    ov_st = overlay.setdefault("stations", {})
    added_coords = 0

    with STATIONS_CSV.open(encoding="utf-8") as f:
        for r in csv.DictReader(f):
            code = (r.get("code") or "").strip().upper()
            lat_s = (r.get("lat") or "").strip()
            lon_s = (r.get("lon") or "").strip()
            if not code or not lat_s or not lon_s:
                continue
            lat, lng = round(float(lat_s), 5), round(float(lon_s), 5)
            cur = ov_st.get(code)
            if cur is None:
                ov_st[code] = {"name": (r.get("name") or code).strip(), "lat": lat, "lng": lng}
                added_coords += 1
            elif cur.get("lat") is None or cur.get("lng") is None:
                cur["lat"] = lat
                cur["lng"] = lng
                added_coords += 1

    OVERLAY_PATH.write_text(
        json.dumps(overlay, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"overlay.json updated: +{added_coords} stations newly geocoded from OSM")

    # 2. Convert tracks.geojson -> compact tracks.json
    # Store each unordered pair once under "A>B" (A < B), as flat [lat, lng, lat, lng, ...] rounded to 4 decimals (~11m)
    gj = json.loads(TRACKS_GEOJSON.read_text(encoding="utf-8"))
    segments: dict[str, list[float]] = {}
    total_pts = 0

    for feat in gj.get("features", []):
        props = feat.get("properties") or {}
        a = (props.get("from") or "").strip().upper()
        b = (props.get("to") or "").strip().upper()
        geom = feat.get("geometry") or {}
        coords = geom.get("coordinates") or []
        if not a or not b or a == b or len(coords) < 2:
            continue

        # GeoJSON order is [lon, lat]; Flutter LatLng wants [lat, lng]
        if a < b:
            key = f"{a}>{b}"
            ordered = coords
        else:
            key = f"{b}>{a}"
            ordered = list(reversed(coords))

        flat = []
        for c in ordered:
            lon, lat = float(c[0]), float(c[1])
            flat.append(round(lat, 4))
            flat.append(round(lon, 4))
        if key not in segments or len(flat) > len(segments[key]):
            segments[key] = flat
            total_pts += len(ordered)

    TRACKS_OUT.write_text(
        json.dumps(segments, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"tracks.json created: {len(segments):,} real curved track segments ({total_pts:,} points)")
    print(f"Size: {TRACKS_OUT.stat().st_size:,} bytes (down from {TRACKS_GEOJSON.stat().st_size:,} bytes GeoJSON)")


if __name__ == "__main__":
    main()
