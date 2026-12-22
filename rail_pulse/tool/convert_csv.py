"""Convert an Indian Railways "Train details" CSV into the app's compact dataset.

Usage:
    python tool/convert_csv.py <train_details.csv> [assets/data/trains.json]

CSV columns: Train No, Train Name, SEQ, Station Code, Station Name, Arrival time,
Departure Time, Distance, Source Station, Source Station Name, Destination Station,
Destination Station Name.

Output (assets/data/trains.json):
    {"meta": {...},
     "stations": [[code, name], ...],
     "trains": [[number, name, type, [stationIdx, arr, dep, km, stationIdx, ...]], ...]}
arr/dep are minutes from midnight of the day the train leaves its origin
(so 1500 = 01:00 on day 2); -1 means none (origin arrival, destination departure).
"""

import collections
import csv
import json
import re
import sys
from datetime import date
from pathlib import Path

TIME = re.compile(r"^(\d{1,2}):(\d{2})(?::\d{2})?$")


def read_rows(path):
    """Read CSV rows, rejoining rows split by a line break inside a station name."""
    with open(path, encoding="utf-8", errors="replace", newline="") as f:
        lines = list(csv.reader(f))
    header, lines = lines[0], lines[1:]
    if len(header) < 12:
        sys.exit(f"Unexpected header: {header}")
    rows, i, repaired = [], 0, 0
    while i < len(lines):
        r = [c.strip() for c in lines[i]]
        nxt = lines[i + 1] if i + 1 < len(lines) else None
        if r[5] == "NA" and nxt and not nxt[2].strip().isdigit():
            n = [c.strip() for c in nxt]
            r = r[:4] + [r[4] + n[0]] + n[1:8]
            i += 2
            repaired += 1
        else:
            i += 1
        if len(r) >= 8 and r[2].isdigit():
            rows.append(r)
    return rows, repaired


def minutes(s):
    m = TIME.match(s or "")
    return int(m.group(1)) * 60 + int(m.group(2)) if m else None


def title(s):
    """'NEW DELHI' -> 'New Delhi', keeping short abbreviations like 'JN.'."""
    out = []
    for w in s.split():
        out.append(w.capitalize() if len(w) > 1 else w)
    return " ".join(out)


TYPE_RULES = [
    ("RAJD", "Rajdhani"), ("SHATAB", "Shatabdi"), ("SHTBDI", "Shatabdi"),
    ("JANSHAT", "Jan Shatabdi"), ("JAN SHAT", "Jan Shatabdi"), ("DURONT", "Duronto"),
    ("GARIB", "Garib Rath"), ("G RATH", "Garib Rath"), ("HUMSAF", "Humsafar"),
    ("GATIMAN", "Gatimaan"), ("TEJAS", "Tejas"), ("DOUBLE", "Double Decker"),
    ("SAMPARK", "Sampark Kranti"), ("ANTYODAYA", "Antyodaya"),
]


def train_type(number, name):
    up = name.upper()
    for key, t in TYPE_RULES:
        if key in up:
            return t
    if "MEMU" in up:
        return "MEMU"
    if "DEMU" in up:
        return "DEMU"
    if "EMU" in up or "LOCAL" in up:
        return "Suburban"
    if " SPL" in f" {up}" or "SPECIAL" in up:
        return "Special"
    if len(number) == 5:
        first = number[0]
        if first == "5":
            return "Passenger"
        if first == "6":
            return "MEMU"
        if first == "7":
            return "DEMU"
        if first in ("3", "4", "9"):
            # 3xxxx Kolkata, 4xxxx Chennai/Delhi/Secunderabad, 9xxxx Mumbai suburban
            return "Suburban"
        if first == "0":
            return "Special"
        if number[:2] in ("12", "22", "20"):
            return "Superfast"
    if "MAIL" in up:
        return "Mail"
    if len(number) < 5:
        return "Special"
    return "Express"


def build_stops(stops, station_index):
    """Turn CSV stops into a flat [idx, arrAbs, depAbs, km, ...] list, inferring days."""
    flat, prev, day = [], None, 0
    last = len(stops) - 1

    def absolute(clock):
        nonlocal prev, day
        val = day * 1440 + clock
        while prev is not None and val < prev:
            day += 1
            val += 1440
        prev = val
        return val

    for i, r in enumerate(stops):
        arr = None if i == 0 else minutes(r[5])
        dep = None if i == last else minutes(r[6])
        if i == 0 and dep is None:
            dep = minutes(r[5])
        a = absolute(arr) if arr is not None else -1
        d = absolute(dep) if dep is not None else -1
        km = int(float(r[7])) if r[7] not in ("", "NA") else 0
        flat += [station_index[r[3]], a, d, km]
    return flat


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    src = Path(sys.argv[1])
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else Path("assets/data/trains.json")
    rows, repaired = read_rows(src)

    by_train = collections.OrderedDict()
    names = {}
    for r in rows:
        by_train.setdefault(r[0], []).append(r)
        # Prefer the longer, untruncated names from the source/destination columns.
        for code, name in ((r[3], r[4]), (r[8] if len(r) > 8 else "", r[9] if len(r) > 9 else ""),
                           (r[10] if len(r) > 10 else "", r[11] if len(r) > 11 else "")):
            if code and code != "NA" and name and name != "NA":
                if len(name) > len(names.get(code, "")):
                    names[code] = name

    codes = sorted({r[3] for r in rows})
    station_index = {c: i for i, c in enumerate(codes)}
    stations = [[c, title(names.get(c, c))] for c in codes]

    trains, skipped = [], 0
    for number, stops in by_train.items():
        stops.sort(key=lambda r: int(r[2]))
        if len(stops) < 2:
            skipped += 1
            continue
        name = stops[0][1]
        # Train numbers have five digits; the CSV drops leading zeros (01011 -> 1011).
        # The type is still worked out from the number as written in the CSV.
        padded = number.zfill(5) if number.isdigit() else number
        trains.append([padded, name, train_type(number, name), build_stops(stops, station_index)])
    trains.sort(key=lambda t: t[0])

    data = {
        "meta": {
            "source": f"{src.name} (Indian Railways train details)",
            "note": "Timetable from the supplied CSV; it does not include running days, "
                    "classes or platforms. Check current timings with official sources.",
            "converted": date.today().isoformat(),
            "trains": len(trains),
            "stations": len(stations),
        },
        "stations": stations,
        "trains": trains,
    }
    out.parent.mkdir(parents=True, exist_ok=True)
    with open(out, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, separators=(",", ":"))

    types = collections.Counter(t[2] for t in trains)
    print(f"rows {len(rows)}  repaired {repaired}  trains {len(trains)}  skipped {skipped}  "
          f"stations {len(stations)}  -> {out} ({out.stat().st_size / 1e6:.1f} MB)")
    print("types:", ", ".join(f"{k} {v}" for k, v in types.most_common()))


if __name__ == "__main__":
    main()
