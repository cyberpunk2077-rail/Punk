"""Import railpull/data/out/ (trains.csv, stops.csv, stations.csv, schedules.jsonl)
into rail_pulse/assets/data/trains.json and overlay.json.

Features:
  - Filters out PEXP (Parcel Express) freight/parcel services.
  - Maps modern NTES type codes (VNDB, VNDS, VNDM, SUF, AMTB, RAJ, SHT, DRNT, etc.).
  - Handles the NTES 'Day is departure day' rule cleanly (e.g. arr 23:55 / dep 00:05).
  - Enforces monotonic time & distance so Rail Mate's estimator and tests stay 100% consistent.
  - Preserves existing station GPS coordinates/states, coach classes, heritage notes, aliases & exceptions.

Usage:
    python rail_pulse/tool/import_railpull.py [railpull/data/out]
"""

import csv
import json
import re
import sys
from collections import defaultdict
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_IN = ROOT / "railpull" / "data" / "out"
ASSETS_DIR = ROOT / "rail_pulse" / "assets" / "data"
TRAINS_PATH = ASSETS_DIR / "trains.json"
OVERLAY_PATH = ASSETS_DIR / "overlay.json"

TIME_RE = re.compile(r"^(\d{1,2}):(\d{2})(?::\d{2})?$")
WEEKDAY_MAP = {"Mon": 1, "Tue": 2, "Wed": 3, "Thu": 4, "Fri": 5, "Sat": 6, "Sun": 7}

TYPE_MAP = {
    "RAJ": "Rajdhani",
    "SHT": "Shatabdi",
    "JSH": "Jan Shatabdi",
    "DRNT": "Duronto",
    "GBR": "Garib Rath",
    "TEJ": "Tejas",
    "GT": "Gatimaan",
    "VNDB": "Vande Bharat",
    "VNDS": "Vande Bharat",
    "VNDM": "Namo Bharat",
    "SUF": "Superfast",
    "AMTB": "Amrit Bharat",
    "SKR": "Sampark Kranti",
    "HUM": "Humsafar",
    "ANT": "Antyodaya",
    "SUV": "Special",
    "YPR": "Express",
    "MEX": "Express",
    "EXP": "Express",
    "TOD": "Special",
    "TRST": "Special",
    "SPL": "Special",
    "SUB": "Suburban",
    "PAS": "Passenger",
    "MEMU": "MEMU",
    "DEMU": "DEMU",
    "DMU": "DEMU",
    "EMU": "Suburban",
    "MMTS": "Suburban",
    "TOY": "Heritage",
}


def parse_hm(s: str) -> int | None:
    m = TIME_RE.match((s or "").strip())
    if not m:
        return None
    h, mn = int(m.group(1)), int(m.group(2))
    if h >= 24 or mn >= 60:
        return None
    return h * 60 + mn


def parse_days(s: str) -> list[int]:
    s = (s or "").strip()
    if not s or s.lower() == "unknown":
        return []
    if s.lower() == "daily":
        return [1, 2, 3, 4, 5, 6, 7]
    out = []
    for part in s.split(","):
        d = WEEKDAY_MAP.get(part.strip()[:3].title())
        if d:
            out.append(d)
    return sorted(set(out))


def title_clean(s: str) -> str:
    out = []
    for w in (s or "").strip().split():
        if len(w) <= 2 and w.isupper():
            out.append(w)
        else:
            out.append(w.capitalize())
    return " ".join(out)


def main() -> None:
    in_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_IN
    trains_csv = in_dir / "trains.csv"
    stops_csv = in_dir / "stops.csv"
    stations_csv = in_dir / "stations.csv"

    for p in (trains_csv, stops_csv, stations_csv):
        if not p.exists():
            raise SystemExit(f"Missing required file: {p}")

    # Load existing overlay to preserve GPS coords, states, coach classes, heritage notes, aliases, exceptions
    old_overlay = json.loads(OVERLAY_PATH.read_text(encoding="utf-8"))
    old_ov_st = old_overlay.get("stations", {})
    old_ov_tr = old_overlay.get("trains", {})

    # One-time backup before replacing assets
    for p in (TRAINS_PATH, OVERLAY_PATH):
        b = p.with_suffix(".pre_railpull.backup.json")
        if not b.exists():
            b.write_text(p.read_text(encoding="utf-8"), encoding="utf-8")

    # 1. Load stations
    station_list: list[list[str]] = []
    st_idx: dict[str, int] = {}

    def ensure_station(code: str, name: str = "") -> int:
        c = code.strip().upper()
        if not c:
            c = "UNKN"
        i = st_idx.get(c)
        if i is None:
            i = len(station_list)
            st_idx[c] = i
            clean = title_clean(name) if name else c
            station_list.append([c, clean])
        return i

    with stations_csv.open(encoding="utf-8", errors="replace") as f:
        for r in csv.DictReader(f):
            code = (r.get("code") or "").strip().upper()
            name = (r.get("name") or "").strip()
            if code:
                ensure_station(code, name)

    # 2. Load stops grouped by train number
    stops_by_no: dict[str, list[dict]] = defaultdict(list)
    with stops_csv.open(encoding="utf-8", errors="replace") as f:
        for r in csv.DictReader(f):
            no = (r.get("train_number") or "").strip().zfill(5)
            code = (r.get("station_code") or "").strip().upper()
            if not code:
                continue
            stops_by_no[no].append(r)

    # 3. Build trains.json and updated overlay['trains']
    trains_out: list[list] = []
    new_ov_tr: dict[str, dict] = {}
    skipped_parcel = 0
    skipped_short = 0
    total_stops = 0

    with trains_csv.open(encoding="utf-8", errors="replace") as f:
        for r in csv.DictReader(f):
            raw_type = (r.get("type") or "").strip().upper()
            if raw_type == "PEXP":
                skipped_parcel += 1
                continue

            no = (r.get("number") or "").strip().zfill(5)
            raw_stops = stops_by_no.get(no) or []
            if len(raw_stops) < 2:
                skipped_short += 1
                continue

            # Sort stops by numeric sequence
            def seq_key(row: dict) -> int:
                s = (row.get("seq") or "").strip()
                return int(s) if s.isdigit() else 0

            raw_stops.sort(key=seq_key)

            flat: list[int] = []
            prev_dep: int | None = None
            prev_km = 0
            n = len(raw_stops)

            for i, st_row in enumerate(raw_stops):
                code = (st_row.get("station_code") or "").strip().upper()
                sname = (st_row.get("station_name") or "").strip()
                si = ensure_station(code, sname)

                day_s = (st_row.get("day") or "").strip()
                day = int(day_s) if day_s.isdigit() and int(day_s) >= 1 else 1
                arr_c = parse_hm(st_row.get("arrival") or "")
                dep_c = parse_hm(st_row.get("departure") or "")

                km_s = (st_row.get("distance_km") or "").strip()
                try:
                    km = max(prev_km, round(float(km_s))) if km_s else prev_km
                except ValueError:
                    km = prev_km
                prev_km = km

                # NTES 'Day' is the DEPARTURE day. If arr > dep, arrival was the day before.
                arr_abs = (day - 1) * 1440 + arr_c if arr_c is not None else None
                dep_abs = (day - 1) * 1440 + dep_c if dep_c is not None else None

                if arr_abs is not None and dep_abs is not None and arr_abs > dep_abs:
                    arr_abs -= 1440

                if i == 0:
                    if dep_abs is None:
                        dep_abs = arr_abs if arr_abs is not None else 0
                    while dep_abs < 0:
                        dep_abs += 1440
                    flat.extend([si, -1, dep_abs, km])
                    prev_dep = dep_abs
                elif i == n - 1:
                    if arr_abs is None:
                        arr_abs = dep_abs if dep_abs is not None else (prev_dep or 0)
                    while prev_dep is not None and arr_abs < prev_dep:
                        arr_abs += 1440
                    flat.extend([si, arr_abs, -1, km])
                    prev_dep = arr_abs
                else:
                    if arr_abs is None and dep_abs is None:
                        arr_abs = dep_abs = prev_dep or 0
                    elif arr_abs is None:
                        arr_abs = dep_abs
                    elif dep_abs is None:
                        dep_abs = arr_abs
                    while prev_dep is not None and arr_abs < prev_dep:
                        arr_abs += 1440
                        if dep_abs < arr_abs:
                            dep_abs += 1440
                    if dep_abs < arr_abs:
                        dep_abs = arr_abs
                    flat.extend([si, arr_abs, dep_abs, km])
                    prev_dep = dep_abs
                total_stops += 1

            tname = title_clean(r.get("name") or "") or no
            ttype = TYPE_MAP.get(raw_type, "Express")
            # Keep heritage tag if previously marked
            prev_ov = old_ov_tr.get(no) or {}
            if prev_ov.get("heritage"):
                ttype = "Heritage"

            trains_out.append([no, tname, ttype, flat])

            days = parse_days(r.get("runs_days") or "")
            ov_rec: dict = {"name": tname, "type": ttype}
            if days:
                ov_rec["days"] = days
            if prev_ov.get("classes"):
                ov_rec["classes"] = prev_ov["classes"]
            if prev_ov.get("heritage"):
                ov_rec["heritage"] = True
            if prev_ov.get("about") and prev_ov.get("heritage"):
                ov_rec["about"] = prev_ov["about"]
            new_ov_tr[no] = ov_rec

    trains_out.sort(key=lambda t: t[0])

    trains_payload = {
        "meta": {
            "source": f"railpull NTES export ({date.today().isoformat()})",
            "note": "Current schedule exported from NTES via railpull; coach classes merged from local overlay.",
            "converted": date.today().isoformat(),
            "trains": len(trains_out),
            "stations": len(station_list),
        },
        "stations": station_list,
        "trains": trains_out,
    }

    old_overlay["trains"] = new_ov_tr
    old_overlay["stations"] = old_ov_st
    old_overlay["note"] = (
        f"Enriched overlay merged with railpull NTES export ({date.today().isoformat()}). "
        "Preserves GPS coordinates, coach classes, heritage notes, aliases, and exceptions."
    )

    TRAINS_PATH.write_text(json.dumps(trains_payload, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    OVERLAY_PATH.write_text(json.dumps(old_overlay, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")

    with_days = sum(1 for t in trains_out if new_ov_tr.get(t[0], {}).get("days"))
    with_cls = sum(1 for t in trains_out if new_ov_tr.get(t[0], {}).get("classes"))
    with_coords = sum(1 for c, _ in station_list if (old_ov_st.get(c) or {}).get("lat") is not None)
    vb_cnt = sum(1 for t in trains_out if t[2] == "Vande Bharat")

    print(f"Imported trains:             {len(trains_out):,} (skipped {skipped_parcel} PEXP, {skipped_short} <2 stops)")
    print(f"Total stops:                 {total_stops:,}")
    print(f"Total stations:              {len(station_list):,} (with GPS coords: {with_coords:,}, {with_coords/len(station_list)*100:.1f}%)")
    print(f"Vande Bharat trains:         {vb_cnt}")
    print(f"Trains with running days:    {with_days:,} ({with_days/len(trains_out)*100:.1f}%)")
    print(f"Trains with coach classes:   {with_cls:,} ({with_cls/len(trains_out)*100:.1f}%)")
    print(f"Saved: {TRAINS_PATH} ({TRAINS_PATH.stat().st_size:,} bytes)")
    print(f"Saved: {OVERLAY_PATH} ({OVERLAY_PATH.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
