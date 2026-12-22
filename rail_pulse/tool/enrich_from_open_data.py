"""Enrich rail_pulse/assets/data/overlay.json from the open Indian-Railway-Data JSON files.

Adds:
  - Station coordinates (lat, lng), state, zone, and clean names from stations.json
  - Train runningDays (ISO weekdays 1=Mon..7=Sun) and clean names from trains.json

Preserves all existing hand-maintained entries (heritage trains, aliases, exceptions).

Usage:
    python rail_pulse/tool/enrich_from_open_data.py
"""

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATA_DIR = ROOT / "data" / "indian_railway_data"
ASSETS_DIR = ROOT / "rail_pulse" / "assets" / "data"

TRAINS_ASSET = ASSETS_DIR / "trains.json"
OVERLAY_ASSET = ASSETS_DIR / "overlay.json"

OPEN_STATIONS = DATA_DIR / "stations.json"
OPEN_TRAINS = DATA_DIR / "trains.json"

WEEKDAY_MAP = {
    "MON": 1,
    "TUE": 2,
    "WED": 3,
    "THU": 4,
    "FRI": 5,
    "SAT": 6,
    "SUN": 7,
}


def main() -> None:
    if not OPEN_STATIONS.exists() or not OPEN_TRAINS.exists():
        raise SystemExit(f"Open dataset not found in {DATA_DIR}")

    trains_asset = json.loads(TRAINS_ASSET.read_text(encoding="utf-8"))
    overlay = json.loads(OVERLAY_ASSET.read_text(encoding="utf-8"))

    # Keep backup of original hand-maintained overlay once
    backup = OVERLAY_ASSET.with_suffix(".backup.json")
    if not backup.exists():
        backup.write_text(OVERLAY_ASSET.read_text(encoding="utf-8"), encoding="utf-8")

    open_stations = json.loads(OPEN_STATIONS.read_text(encoding="utf-8"))
    open_trains = json.loads(OPEN_TRAINS.read_text(encoding="utf-8"))

    # Index open stations by uppercase code
    st_by_code = {s["code"].strip().upper(): s for s in open_stations if s.get("code")}

    ov_stations = overlay.setdefault("stations", {})
    ov_trains = overlay.setdefault("trains", {})
    aliases = {k.upper(): v.upper() for k, v in (overlay.get("aliases") or {}).items()}
    rev_aliases = {v: k for k, v in aliases.items()}

    existing_st_count = len(ov_stations)
    added_st = 0
    updated_st_coords = 0

    for entry in trains_asset["stations"]:
        code = entry[0].strip().upper()
        src = st_by_code.get(code) or st_by_code.get(rev_aliases.get(code, ""))
        if not src:
            continue

        coords = src.get("coordinates") or {}
        lat = coords.get("latitude")
        lng = coords.get("longitude")
        state = (src.get("state") or "").strip()
        name = (src.get("name") or "").strip()

        if code in ov_stations:
            # Fill only missing fields; preserve hand-curated data
            cur = ov_stations[code]
            changed = False
            if cur.get("lat") is None and lat is not None:
                cur["lat"] = round(float(lat), 5)
                changed = True
            if cur.get("lng") is None and lng is not None:
                cur["lng"] = round(float(lng), 5)
                changed = True
            if not cur.get("state") and state:
                cur["state"] = state
                changed = True
            if changed:
                updated_st_coords += 1
        else:
            rec = {}
            if name:
                rec["name"] = name
            if state:
                rec["state"] = state
            if lat is not None and lng is not None:
                rec["lat"] = round(float(lat), 5)
                rec["lng"] = round(float(lng), 5)
            if rec:
                ov_stations[code] = rec
                added_st += 1

    # Index open trains by number
    tr_by_no = {str(t["trainNumber"]).strip(): t for t in open_trains if t.get("trainNumber")}
    # Also map known train numbers in trains.json asset
    asset_train_nos = {str(t[0]).strip() for t in trains_asset["trains"]}

    added_days = 0
    added_tr_names = 0

    for num in asset_train_nos:
        src = tr_by_no.get(num)
        if not src:
            continue

        rd = src.get("runningDays") or {}
        days = sorted(iso for key, iso in WEEKDAY_MAP.items() if rd.get(key))
        clean_name = (src.get("trainName") or "").strip()

        cur = ov_trains.get(num)
        if cur is None:
            rec = {}
            if clean_name:
                rec["name"] = clean_name
                added_tr_names += 1
            if days:
                rec["days"] = days
                added_days += 1
            if rec:
                ov_trains[num] = rec
        else:
            if "days" not in cur and days:
                cur["days"] = days
                added_days += 1
            if not cur.get("name") and clean_name:
                cur["name"] = clean_name
                added_tr_names += 1

    overlay["note"] = (
        "Hand-maintained additions + open data enrichment from "
        "prasenjit-27/Indian-Railway-Data (stations.json coords/states & trains.json runningDays). "
        "Original backup saved as overlay.backup.json."
    )

    OVERLAY_ASSET.write_text(
        json.dumps(overlay, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )

    total_stations = len(trains_asset["stations"])
    with_coords = sum(
        1 for s in trains_asset["stations"]
        if (ov_stations.get(s[0].upper()) or {}).get("lat") is not None
    )
    print(f"Stations in trains.json: {total_stations}")
    print(f"  Previously in overlay: {existing_st_count}")
    print(f"  Newly added:           {added_st}")
    print(f"  Filled missing fields: {updated_st_coords}")
    print(f"  Now with lat/lng:      {with_coords} ({with_coords / total_stations * 100:.1f}%)")
    print(f"Trains in trains.json:   {len(asset_train_nos)}")
    print(f"  Trains given days:     {added_days}")
    print(f"  Trains given name:     {added_tr_names}")
    print(f"Saved: {OVERLAY_ASSET} ({OVERLAY_ASSET.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
