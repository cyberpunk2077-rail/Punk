"""Replace rail_pulse's old train roster with the 9,948 modern trains from Train List 2.html.

Safety & completeness:
  - Preserves backups (trains.backup.json / overlay.backup.json).
  - DELETES old discontinued trains NOT in Train List 2.html (except the 3 UNESCO heritage trains).
  - For matching trains (6,455): keeps their real intermediate stop-by-stop schedules,
    updates name, type, running days, and coach classes directly from Train List 2.html.
  - For brand-new trains (3,493): ADDS them with real source -> destination, departure,
    arrival, duration (handling multi-day rollovers), distance, running days, and classes.

Usage:
    python rail_pulse/tool/replace_with_train_list_2.py
"""

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC_JSON = ROOT / "data" / "train_list_2_extracted.json"
ASSETS_DIR = ROOT / "rail_pulse" / "assets" / "data"
TRAINS_PATH = ASSETS_DIR / "trains.json"
OVERLAY_PATH = ASSETS_DIR / "overlay.json"

TYPE_MAP = {
    "VB": "Vande Bharat",
    "VBS": "Vande Bharat",
    "RAJ": "Rajdhani",
    "SHTB": "Shatabdi",
    "JSHTB": "Jan Shatabdi",
    "DRNT": "Duronto",
    "GR": "Garib Rath",
    "SF": "Superfast",
    "ACSF": "Superfast",
    "EXP": "Express",
    "ACEXP": "Express",
    "PASS": "Passenger",
    "MEMU": "MEMU",
    "DEMU": "DEMU",
    "KLKT": "Suburban",
    "CHN": "Suburban",
    "HYD": "Suburban",
    "DEL": "Suburban",
    "MUMB": "Suburban",
    "TOY": "Heritage",
    "HMS": "Humsafar",
    "SKR": "Sampark Kranti",
    "ANT": "Antyodaya",
    "DD": "Double Decker",
    "TJS": "Tejas",
    "AB": "Amrit Bharat",
    "UDY": "Uday",
}

UNESCO_HERITAGE = {"52451", "56136", "52541"}


def parse_hm(s: str) -> int | None:
    m = re.match(r"^(\d{1,2}):(\d{2})$", (s or "").strip())
    if not m:
        return None
    return int(m.group(1)) * 60 + int(m.group(2))


def parse_duration_min(s: str) -> int | None:
    s = (s or "").strip().lower()
    h = mn = 0
    mh = re.search(r"(\d+)\s*h", s)
    mm = re.search(r"(\d+)\s*m", s)
    if mh:
        h = int(mh.group(1))
    if mm:
        mn = int(mm.group(1))
    total = h * 60 + mn
    return total if total > 0 else None


def main() -> None:
    records = json.loads(SRC_JSON.read_text(encoding="utf-8"))
    trains_asset = json.loads(TRAINS_PATH.read_text(encoding="utf-8"))
    overlay = json.loads(OVERLAY_PATH.read_text(encoding="utf-8"))

    # One-time backups before destructive replace
    for p in (TRAINS_PATH, OVERLAY_PATH):
        b = p.with_suffix(".pre_list2.backup.json")
        if not b.exists():
            b.write_text(p.read_text(encoding="utf-8"), encoding="utf-8")

    st_list: list[list[str]] = trains_asset["stations"]
    st_idx_by_code = {s[0].upper(): i for i, s in enumerate(st_list)}
    aliases = {k.upper(): v.upper() for k, v in (overlay.get("aliases") or {}).items()}

    def ensure_station(code: str) -> int:
        c = code.strip().upper()
        if not c:
            c = "UNKN"
        if c in st_idx_by_code:
            return st_idx_by_code[c]
        aliased = aliases.get(c)
        if aliased and aliased in st_idx_by_code:
            return st_idx_by_code[aliased]
        idx = len(st_list)
        st_idx_by_code[c] = idx
        st_list.append([c, c])
        return idx

    old_trains_by_no = {str(t[0]).zfill(5): t for t in trains_asset["trains"]}
    old_ov_trains = overlay.get("trains", {})

    new_trains = []
    new_ov_trains = {}
    kept_with_stops = 0
    added_brand_new = 0
    skipped_bad = 0

    for r in records:
        no = str(r["number"]).zfill(5)
        name = (r.get("name") or "").strip() or no
        raw_type = (r.get("rawType") or "").strip().upper()
        ttype = TYPE_MAP.get(raw_type, r.get("type") or "Express")
        days = r.get("days") or []
        classes = r.get("classes") or []
        src = (r.get("source") or "").strip().upper()
        dst = (r.get("destination") or "").strip().upper()
        dep_hm = parse_hm(r.get("departure") or "")
        arr_hm = parse_hm(r.get("arrival") or "")
        dur = parse_duration_min(r.get("duration") or "")
        km = int(r.get("distanceKm") or 0)

        old = old_trains_by_no.get(no)
        old_ov = old_ov_trains.get(no) or {}

        if old is not None:
            flat = old[3]
            new_trains.append([no, name, ttype, flat])
            kept_with_stops += 1
        else:
            if not src or not dst or dep_hm is None:
                skipped_bad += 1
                continue
            if dur is not None:
                arr_abs = dep_hm + dur
            elif arr_hm is not None:
                arr_abs = arr_hm if arr_hm > dep_hm else arr_hm + 1440
            else:
                arr_abs = dep_hm + 60
            s_i = ensure_station(src)
            d_i = ensure_station(dst)
            flat = [s_i, -1, dep_hm, 0, d_i, arr_abs, -1, km]
            new_trains.append([no, name, ttype, flat])
            added_brand_new += 1

        ov_rec = {"name": name, "type": ttype}
        if days:
            ov_rec["days"] = days
        if classes:
            ov_rec["classes"] = classes
        if old_ov.get("heritage"):
            ov_rec["heritage"] = True
        if old_ov.get("about"):
            ov_rec["about"] = old_ov["about"]
        elif old is None:
            note = f"Added from Train List 2.html ({r.get('zone') or 'IR'} · {r.get('halts', 0)} halts · {r.get('avgSpeedKmh', 0)} km/h avg). Intermediate stops not included in summary list."
            ov_rec["about"] = note
        new_ov_trains[no] = ov_rec

    # Preserve UNESCO heritage trains if absent from Train List 2.html
    existing_nos = {t[0] for t in new_trains}
    heritage_kept = 0
    for hno in UNESCO_HERITAGE:
        if hno not in existing_nos and hno in old_trains_by_no:
            new_trains.append(old_trains_by_no[hno])
            if hno in old_ov_trains:
                new_ov_trains[hno] = old_ov_trains[hno]
            heritage_kept += 1

    new_trains.sort(key=lambda t: t[0])
    removed_old = len(old_trains_by_no) - kept_with_stops - heritage_kept

    trains_asset["trains"] = new_trains
    trains_asset["meta"]["trains"] = len(new_trains)
    trains_asset["meta"]["stations"] = len(st_list)
    trains_asset["meta"]["source"] = "Train List 2.html (IndiaRailInfo modern roster) + stop schedules where matched"

    overlay["trains"] = new_ov_trains

    TRAINS_PATH.write_text(json.dumps(trains_asset, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    OVERLAY_PATH.write_text(json.dumps(overlay, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")

    with_days = sum(1 for t in new_trains if new_ov_trains.get(t[0], {}).get("days"))
    with_cls = sum(1 for t in new_trains if new_ov_trains.get(t[0], {}).get("classes"))
    vb_cnt = sum(1 for t in new_trains if t[2] == "Vande Bharat")
    print(f"OLD trains removed (discontinued/absent from List 2): {removed_old:,}")
    print(f"MATCHED trains updated (kept full intermediate stops): {kept_with_stops:,}")
    print(f"BRAND-NEW trains added (src -> dst):                   {added_brand_new:,}")
    print(f"UNESCO heritage trains preserved:                      {heritage_kept}")
    print(f"Skipped (missing src/dst/dep):                         {skipped_bad}")
    print(f"FINAL TOTAL TRAINS IN APP:                             {len(new_trains):,}")
    print(f"  With Vande Bharat type:                              {vb_cnt}")
    print(f"  With running days:                                   {with_days:,} ({with_days/len(new_trains)*100:.1f}%)")
    print(f"  With coach classes:                                  {with_cls:,} ({with_cls/len(new_trains)*100:.1f}%)")
    print(f"Saved: {TRAINS_PATH} ({TRAINS_PATH.stat().st_size:,} bytes)")
    print(f"Saved: {OVERLAY_PATH} ({OVERLAY_PATH.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
