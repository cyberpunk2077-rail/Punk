"""Parse Train List.html (saved manually in the workspace) into:
  1. data/Train_List_Extracted.xlsx  (Excel workbook with all extracted fields)
  2. data/train_list_extracted.json  (structured JSON)
  3. Enriches rail_pulse/assets/data/overlay.json with modern names, EXACT running days,
     and EXACT coach classes (1A, 2A, 3A, 3E, SL, CC, EC, 2S, FC, etc.).

Usage:
    python rail_pulse/tool/parse_train_list_html.py
"""

import html as html_lib
import json
import re
from pathlib import Path
from openpyxl import Workbook

import sys
ROOT = Path(__file__).resolve().parents[2]
SRC_HTML = Path(sys.argv[1]) if len(sys.argv) > 1 else (ROOT / "Train List 2.html")
OUT_XLSX = ROOT / "data" / "Train_List_2_Extracted.xlsx"
OUT_JSON = ROOT / "data" / "train_list_2_extracted.json"
APP_TRAINS = ROOT / "rail_pulse" / "assets" / "data" / "trains.json"
APP_OVERLAY = ROOT / "rail_pulse" / "assets" / "data" / "overlay.json"

# Column order in deparrgrid: Sun, Mon, Tue, Wed, Thu, Fri, Sat -> ISO weekday (Sun=7, Mon=1..Sat=6)
GRID_TO_ISO = [7, 1, 2, 3, 4, 5, 6]
ISO_NAMES = {1: "Mon", 2: "Tue", 3: "Wed", 4: "Thu", 5: "Fri", 6: "Sat", 7: "Sun"}

DIV_RE = re.compile(r'<div[^>]*>(.*?)</div>', re.S)
TD_RE = re.compile(r'<td([^>]*)>(.*?)</td>', re.S)
TAG_RE = re.compile(r'<[^>]+>')

TYPE_MAP = {
    "RAJ": "Rajdhani",
    "SHT": "Shatabdi",
    "JSHT": "Jan Shatabdi",
    "JS": "Jan Shatabdi",
    "VB": "Vande Bharat",
    "VNDB": "Vande Bharat",
    "VBS": "Vande Bharat",
    "DUR": "Duronto",
    "GR": "Garib Rath",
    "SKR": "Sampark Kranti",
    "SF": "Superfast",
    "EXP": "Express",
    "MAIL": "Mail",
    "PASS": "Passenger",
    "MEMU": "MEMU",
    "DEMU": "DEMU",
    "EMU": "Suburban",
    "SUB": "Suburban",
    "SPL": "Special",
    "TEJ": "Tejas",
    "GAT": "Gatimaan",
    "DD": "Double Decker",
    "HUM": "Humsafar",
    "ANT": "Antyodaya",
}


def strip_tags(s: str) -> str:
    return re.sub(r"\s+", " ", html_lib.unescape(TAG_RE.sub(" ", s))).strip()


def parse_days(row_html: str) -> list[int]:
    m = re.search(r'<table[^>]*class="deparrgrid[^"]*"[^>]*>.*?<tbody><tr>(.*?)</tr></tbody>', row_html, re.S)
    if not m:
        return []
    tds = TD_RE.findall(m.group(1))
    if len(tds) != 7:
        return []
    active = []
    for idx, (attrs, _) in enumerate(tds):
        if "opacity:0.2" not in attrs.replace(" ", "").lower():
            active.append(GRID_TO_ISO[idx])
    return sorted(active)


def format_days(days: list[int]) -> str:
    if not days:
        return ""
    if len(days) == 7:
        return "Daily"
    return ", ".join(ISO_NAMES[d] for d in days)


def parse_html(path: Path) -> list[dict]:
    raw = path.read_text(encoding="utf-8", errors="replace")
    parts = raw.split('<div style="line-height:20px;">')
    by_no: dict[str, dict] = {}

    for p in parts[1:]:
        end = p.find('</div><div class="reg trnsumm')
        if end == -1:
            end = p.find('</div></div>')
        row = p[:end] if end != -1 else p[:2200]

        # Extract train number first
        m_no = re.search(r'<div[^>]*class="tdborderfirsthighlight"[^>]*>\s*(\d{4,5})\s*</div>', row)
        if not m_no:
            continue
        no = m_no.group(1).zfill(5)

        days = parse_days(row)

        # Strip nested deparrgrid table so top-level divs align cleanly
        row_clean = re.sub(r'<table[^>]*class="deparrgrid[^"]*"[^>]*>.*?</table>', '', row, flags=re.S)
        cells = [strip_tags(c) for c in DIV_RE.findall(row_clean)]
        # Expected cells (16–17):
        # 0: trainNo, 1: trainName, 2: type, 3: zone, 4: ontime, 5: delayed,
        # 6: srcCode, 7: dep, 8: dstCode, 9: arr, 10: duration, 11: halts,
        # 12: (empty days placeholder), 13: classes, 14: distance, 15: avgSpeed, 16: returnNo
        if len(cells) < 15:
            continue

        name = cells[1]
        raw_type = cells[2]
        zone = cells[3]
        src = cells[6]
        dep = cells[7]
        dst = cells[8]
        arr = cells[9]
        dur = cells[10]
        halts = cells[11]
        cls_raw = cells[13] if len(cells) > 13 else ""
        dist_raw = cells[14] if len(cells) > 14 else ""
        speed_raw = cells[15] if len(cells) > 15 else ""
        ret_no = cells[16] if len(cells) > 16 else ""

        classes = [c.strip().upper() for c in cls_raw.split() if re.match(r"^[A-Z0-9]{1,3}$", c.strip().upper())]
        km_m = re.search(r"(\d+)", dist_raw)
        km = int(km_m.group(1)) if km_m else 0
        sp_m = re.search(r"(\d+)", speed_raw)
        speed = int(sp_m.group(1)) if sp_m else 0
        halt_m = re.search(r"(\d+)", halts)
        halt_n = int(halt_m.group(1)) if halt_m else 0

        rec = {
            "number": no,
            "name": name,
            "rawType": raw_type,
            "type": TYPE_MAP.get(raw_type.upper(), ""),
            "zone": zone,
            "source": src,
            "departure": dep,
            "destination": dst,
            "arrival": arr,
            "duration": dur,
            "halts": halt_n,
            "days": days,
            "daysLabel": format_days(days),
            "classes": classes,
            "distanceKm": km,
            "avgSpeedKmh": speed,
            "returnTrain": ret_no,
        }
        # Keep the richer record if duplicate train number appears
        prev = by_no.get(no)
        if prev is None or (len(rec["classes"]) + len(rec["days"])) > (len(prev["classes"]) + len(prev["days"])):
            by_no[no] = rec

    return sorted(by_no.values(), key=lambda x: x["number"])


def main() -> None:
    if not SRC_HTML.exists():
        raise SystemExit(f"Not found: {SRC_HTML}")

    records = parse_html(SRC_HTML)
    print(f"Extracted {len(records):,} unique trains from {SRC_HTML.name}")

    # 1. Save JSON
    OUT_JSON.parent.mkdir(parents=True, exist_ok=True)
    OUT_JSON.write_text(json.dumps(records, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"Saved JSON: {OUT_JSON} ({OUT_JSON.stat().st_size:,} bytes)")

    # 2. Save Excel
    wb = Workbook(write_only=True)
    ws = wb.create_sheet("Trains")
    ws.append([
        "Train No", "Train Name", "Type", "Zone", "Source", "Departure",
        "Destination", "Arrival", "Duration", "Halts", "Running Days",
        "Classes", "Distance (km)", "Avg Speed (km/h)", "Return Train"
    ])
    for r in records:
        ws.append([
            r["number"], r["name"], r["rawType"], r["zone"], r["source"], r["departure"],
            r["destination"], r["arrival"], r["duration"], r["halts"], r["daysLabel"],
            " ".join(r["classes"]), r["distanceKm"], r["avgSpeedKmh"], r["returnTrain"]
        ])
    wb.save(OUT_XLSX)
    print(f"Saved Excel: {OUT_XLSX} ({OUT_XLSX.stat().st_size:,} bytes)")

    # 3. Merge into rail_pulse/assets/data/overlay.json
    app_tr = json.loads(APP_TRAINS.read_text(encoding="utf-8"))
    overlay = json.loads(APP_OVERLAY.read_text(encoding="utf-8"))
    app_nums = {str(x[0]).strip().zfill(5) for x in app_tr["trains"]}
    ov_trains = overlay.setdefault("trains", {})

    matched = 0
    upd_days = 0
    upd_cls = 0
    upd_name = 0
    cls_counts: dict[str, int] = {}

    for r in records:
        no = r["number"]
        if no not in app_nums:
            continue
        matched += 1
        cur = ov_trains.setdefault(no, {})
        if r["days"]:
            cur["days"] = r["days"]
            upd_days += 1
        if r["classes"]:
            cur["classes"] = r["classes"]
            upd_cls += 1
            for c in r["classes"]:
                cls_counts[c] = cls_counts.get(c, 0) + 1
        # Keep existing heritage/Vande Bharat names; update others with cleaner modern names
        if r["name"] and not cur.get("heritage") and cur.get("type") != "Vande Bharat":
            cur["name"] = r["name"]
            upd_name += 1

    APP_OVERLAY.write_text(json.dumps(overlay, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")

    total_days = sum(1 for x in app_tr["trains"] if (ov_trains.get(str(x[0])) or {}).get("days"))
    total_cls = sum(1 for x in app_tr["trains"] if (ov_trains.get(str(x[0])) or {}).get("classes"))
    print(f"\nMerged into overlay.json:")
    print(f"  Matched with app trains: {matched:,} / {len(app_nums):,}")
    print(f"  Updated running days:    {upd_days:,}  (total in app: {total_days:,} / {len(app_nums):,})")
    print(f"  Updated coach classes:   {upd_cls:,}  (total in app: {total_cls:,} / {len(app_nums):,})")
    print(f"  Updated train names:     {upd_name:,}")
    print(f"  Class breakdown (HTML):  {dict(sorted(cls_counts.items()))}")
    print(f"  Saved: {APP_OVERLAY} ({APP_OVERLAY.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
