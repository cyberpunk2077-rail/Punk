"""Export all Indian Railways routes (including non-stopping cabins, huts, yards, halts)
to:
  1. data/Indian_Railways_All_Routes_Complete.xlsx  (Excel workbook: Summary + All_Route_Stations)
  2. rail_pulse/assets/data/passing_stops.json       (Compact JSON for expandable timeline rows)

Usage:
    python rail_pulse/tool/build_passing_and_excel.py
"""

import json
import re
from pathlib import Path
from openpyxl import Workbook

ROOT = Path(__file__).resolve().parents[2]
OPEN_DIR = ROOT / "data" / "indian_railway_data"
ASSETS_DIR = ROOT / "rail_pulse" / "assets" / "data"

OPEN_TRAINS = OPEN_DIR / "trains.json"
OPEN_STATIONS = OPEN_DIR / "stations.json"
OUT_XLSX = ROOT / "data" / "Indian_Railways_All_Routes_Complete.xlsx"
OUT_PASSING = ASSETS_DIR / "passing_stops.json"

TIME_RE = re.compile(r"^(\d{1,2}):(\d{2})(?::\d{2})?$")


def classify_station(name: str) -> str:
    up = name.upper()
    if "CABIN" in up or "C.B" in up:
        return "Cabin"
    if "HUT" in up:
        return "Hut"
    if "YARD" in up or "YD" in up.split():
        return "Yard"
    if "BLOCK" in up:
        return "Block"
    if "HALT" in up:
        return "Halt"
    if "JN" in up or "JUNCTION" in up:
        return "Junction"
    return "Station"


def to_min(t: str | None) -> int:
    if not t:
        return -1
    m = TIME_RE.match(t.strip())
    if not m:
        return -1
    return int(m.group(1)) * 60 + int(m.group(2))


def to_hm(t: str | None) -> str:
    if not t:
        return ""
    m = TIME_RE.match(t.strip())
    if not m:
        return t.strip()
    return f"{int(m.group(1)):02d}:{int(m.group(2)):02d}"


def days_str(rd: dict) -> str:
    order = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]
    active = [d[:3].title() for d in order if rd.get(d)]
    if len(active) == 7:
        return "Daily"
    return ", ".join(active)


def title_clean(name: str) -> str:
    out = []
    for w in name.strip().split():
        if len(w) <= 2 and w.isupper():
            out.append(w)
        else:
            out.append(w.capitalize())
    return " ".join(out)


def main() -> None:
    print("Loading open dataset...")
    stations_raw = json.loads(OPEN_STATIONS.read_text(encoding="utf-8"))
    trains_raw = json.loads(OPEN_TRAINS.read_text(encoding="utf-8"))

    st_meta = {}
    for s in stations_raw:
        code = (s.get("code") or "").strip().upper()
        if not code:
            continue
        c = s.get("coordinates") or {}
        st_meta[code] = (
            c.get("latitude"),
            c.get("longitude"),
            (s.get("state") or "").strip(),
            (s.get("zone") or "").strip(),
        )

    # Also build compact passing-stops index for Flutter app:
    # { "stations": [[code, name], ...], "segments": { trainNo: { "FROM>TO": [idx, arrMin, depMin, day, ...] } } }
    station_list = []
    station_idx = {}

    def get_st_idx(code: str, name: str) -> int:
        idx = station_idx.get(code)
        if idx is None:
            idx = len(station_list)
            station_idx[code] = idx
            station_list.append([code, title_clean(name)])
        return idx

    segments = {}

    wb = Workbook(write_only=True)
    ws_sum = wb.create_sheet("Summary")
    ws_sum.append([
        "Train No", "Train Name", "Type", "Source Code", "Source Name",
        "Destination Code", "Destination Name", "Running Days",
        "Total Route Entries", "Stopping Stations", "Non-Stopping Stations",
        "Total Distance (km)"
    ])

    ws_all = wb.create_sheet("All_Route_Stations")
    ws_all.append([
        "Train No", "Train Name", "Seq", "Station Code", "Station Name",
        "Stop Type", "Category", "Arrival", "Departure", "Day",
        "Lat", "Lng", "State", "Zone"
    ])

    total_rows = 0
    total_passing = 0
    trains_with_passing = 0

    for t in trains_raw:
        num = str(t.get("trainNumber") or "").strip()
        tname = (t.get("trainName") or "").strip()
        ttype = (t.get("type") or "").strip()
        src = t.get("source") or {}
        dst = t.get("destination") or {}
        rd = days_str(t.get("runningDays") or {})
        dist_km = t.get("overallDistanceKm") or 0
        route = t.get("completeOrderedRoute") or []
        if not route:
            continue

        n = len(route)
        stop_count = 0
        pass_count = 0
        t_segs = {}
        last_stop_code = None
        pending = []

        for i, s in enumerate(route):
            code = (s.get("stationCode") or "").strip().upper()
            sname = (s.get("stationName") or "").strip()
            arr = s.get("arrivalTime")
            dep = s.get("departureTime")
            day = s.get("journeyDay") or 1
            is_stop = (i == 0 or i == n - 1 or not (arr and dep and arr == dep))
            stop_type = "Stop" if is_stop else "Passing"
            cat = classify_station(sname)
            lat, lng, state, zone = st_meta.get(code, (None, None, "", ""))

            ws_all.append([
                num, tname, i + 1, code, sname, stop_type, cat,
                to_hm(arr), to_hm(dep), day, lat, lng, state, zone
            ])
            total_rows += 1

            if is_stop:
                stop_count += 1
                if last_stop_code and pending:
                    t_segs[f"{last_stop_code}>{code}"] = pending
                    pending = []
                last_stop_code = code
            else:
                pass_count += 1
                total_passing += 1
                idx = get_st_idx(code, sname)
                pending.extend([idx, to_min(arr), to_min(dep), int(day)])

        if t_segs:
            segments[num] = t_segs
            trains_with_passing += 1

        ws_sum.append([
            num, tname, ttype,
            (src.get("code") or "").strip(), (src.get("name") or "").strip(),
            (dst.get("code") or "").strip(), (dst.get("name") or "").strip(),
            rd, n, stop_count, pass_count, dist_km
        ])

    print(f"Saving Excel workbook ({total_rows:,} route rows)...")
    wb.save(OUT_XLSX)
    print(f"Saved: {OUT_XLSX} ({OUT_XLSX.stat().st_size:,} bytes)")

    print("Saving compact passing_stops.json for rail_pulse...")
    payload = {
        "meta": {
            "source": "prasenjit-27/Indian-Railway-Data (completeOrderedRoute)",
            "trainsWithPassing": trains_with_passing,
            "passingStations": len(station_list),
            "totalPassingEntries": total_passing,
        },
        "stations": station_list,
        "segments": segments,
    }
    OUT_PASSING.write_text(
        json.dumps(payload, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"Saved: {OUT_PASSING} ({OUT_PASSING.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
