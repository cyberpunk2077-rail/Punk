"""Parse all fetched Wikipedia Vande Bharat Express articles & route templates and
merge them into rail_pulse/assets/data/trains.json and overlay.json.

Sources (saved locally via Wikipedia's official public API):
  - data/vb_wiki_wikitext.json    (80 articles)
  - data/vb_route_templates.json  (75 route diagrams)

Idempotent: removes any previously added 'Vande Bharat' entries before adding.

Usage:
    python rail_pulse/tool/add_vande_bharat.py
"""

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WIKI_TEXT = ROOT / "data" / "vb_wiki_wikitext.json"
ROUTE_TPLS = ROOT / "data" / "vb_route_templates.json"
OPEN_STATIONS = ROOT / "data" / "indian_railway_data" / "stations.json"

ASSETS_DIR = ROOT / "rail_pulse" / "assets" / "data"
TRAINS_ASSET = ASSETS_DIR / "trains.json"
OVERLAY_ASSET = ASSETS_DIR / "overlay.json"

# Common station name -> code overrides where Wikipedia names differ from IR codes
NAME_TO_CODE_OVERRIDE = {
    "new delhi": "NDLS",
    "delhi junction": "DLI",
    "old delhi": "DLI",
    "delhi cantonment": "DEC",
    "delhi cantt": "DEC",
    "delhi cantt.": "DEC",
    "anand vihar terminal": "ANVT",
    "hazrat nizamuddin": "NZM",
    "mumbai central": "BCT",
    "mumbai csmt": "CSMT",
    "chhatrapati shivaji maharaj terminus": "CSMT",
    "chhatrapati shivaji terminus": "CSTM",
    "varanasi junction": "BSB",
    "varanasi": "BSB",
    "banaras": "BSBS",
    "prayagraj junction": "ALD",
    "prayagraj": "ALD",
    "prayagraj chheoki": "PCOI",
    "kanpur central": "CNB",
    "ayodhya cantt": "FD",
    "ayodhya cantonment": "FD",
    "ayodhya dham": "AY",
    "lucknow charbagh": "LKO",
    "lucknow nr": "LKO",
    "shri mata vaishno devi katra": "SVDK",
    "katra": "SVDK",
    "amb andaura": "AADR",
    "jammu tawi": "JAT",
    "srinagar": "SINA",
    "banihal": "BAHL",
    "kashmir": "SINA",
    "ajni": "AJNI",
    "pune junction": "PUNE",
    "pune": "PUNE",
    "nagpur junction": "NGP",
    "nagpur": "NGP",
    "gandhinagar capital": "GNC",
    "ahmedabad junction": "ADI",
    "sabarmati": "SBT",
    "sabarmati (ahmedabad)": "SBT",
    "howrah junction": "HWH",
    "howrah": "HWH",
    "new jalpaiguri": "NJP",
    "mgr chennai central": "MAS",
    "chennai central": "MAS",
    "chennai egmore": "MS",
    "mysuru junction": "MYS",
    "mysuru": "MYS",
    "ksr bengaluru": "SBC",
    "bengaluru city": "SBC",
    "bengaluru cantonment": "BNC",
    "yesvantpur": "YPR",
    "yesvantpur junction": "YPR",
    "sss hubballi": "UBL",
    "hubballi": "UBL",
    "belagavi": "BGM",
    "belagavi (belgaum)": "BGM",
    "secunderabad junction": "SC",
    "secunderabad": "SC",
    "visakhapatnam": "VSKP",
    "visakhapatnam junction": "VSKP",
    "tirupati": "TPTY",
    "madgaon junction": "MAO",
    "madgaon": "MAO",
    "mangaluru central": "MAQ",
    "ernakulam junction": "ERS",
    "thiruvananthapuram central": "TVC",
    "kasaragod": "KGQ",
    "rani kamalapati": "HBJ",
    "ahilyanagar": "ANG",
    "ahmednagar": "ANG",
    "daund chord line": "DDCC",
    "virangana lakshmibai jhansi": "JHS",
    "deoghar": "DGHR",
    "khajuraho": "KURJ",
    "bikaner junction": "BKN",
    "bikaner": "BKN",
    "jaipur junction": "JP",
    "jaipur": "JP",
    "jodhpur junction": "JU",
    "jodhpur": "JU",
    "udaipur city": "UDZ",
    "surat": "ST",
    "vadodara junction": "BRC",
    "borivali": "BVI",
    "vapi": "VAPI",
    "patna junction": "PNBE",
    "ranchi junction": "RNC",
    "tatanagar junction": "TATA",
    "brahmapur": "BAM",
    "bhubaneswar": "BBS",
    "puri": "PURI",
    "gorakhpur junction": "GKP",
    "dehradun": "DDN",
    "chandigarh": "CDG",
    "amritsar junction": "ASR",
    "ajmer junction": "AII",
    "bhopal junction": "BPL",
    "indore junction": "INDB",
    "jabalpur": "JBP",
    "bilaspur junction": "BSP",
    "raipur junction": "R",
    "coimbatore junction": "CBE",
    "nagercoil junction": "NCJ",
    "tirunelveli junction": "TEN",
    "madurai junction": "MDU",
    "guwahati": "GHY",
    "kamakhya": "KYQ",
    "gaya junction": "GAYA",
    "jamalpur junction": "JMP",
    "bhagalpur": "BGP",
    "dharwad": "DWR",
    "solapur": "SUR",
    "sainagar shirdi": "SNSI",
    "kalaburagi": "KLBG",
    "kacheguda": "KCG",
    "vijayawada junction": "BZA",
    "agra cantonment": "AGC",
    "agra cantt": "AGC",
    "okha": "OKHA",
    "veraval": "VRL",
    "rajkot junction": "RJT",
    "meerut city": "MTC",
    "haridwar": "HW",
    "saharanpur": "SRE",
    "ludhiana": "LDH",
    "ambala cantonment": "UMB",
    "ambala cantt": "UMB",
    "kota junction": "KOTA",
    "durg": "DURG",
    "sambalpur": "SBP",
    "rourkela": "ROU",
    "malda town": "MLDT",
    "bolpur shantiniketan": "BHP",
    "bolpur": "BHP",
    "barsoi": "BOE",
    "dhanbad junction": "DHN",
    "gonda junction": "GD",
    "basti": "BST",
    "nasik road": "NK",
    "nashik road": "NK",
    "kalyan junction": "KYN",
    "thane": "TNA",
    "dadar": "DR",
    "bhusaval junction": "BSL",
    "jalgaon junction": "JL",
    "manmad junction": "MMR",
    "akola junction": "AK",
    "wardha junction": "WR",
    "badnera junction": "BD",
    "shegaon": "SEG",
    "kopargaon": "KPG",
}

WEEKDAY_NAMES = {
    "monday": 1, "mon": 1,
    "tuesday": 2, "tue": 2,
    "wednesday": 3, "wed": 3,
    "thursday": 4, "thu": 4,
    "friday": 5, "fri": 5,
    "saturday": 6, "sat": 6,
    "sunday": 7, "sun": 7,
}


def norm(s: str) -> str:
    # Unwrap {{stnlnk|Station Name}} / {{stnlnk|Target|Display}} BEFORE stripping templates!
    s = re.sub(r"\{\{\s*(?:stnlnk|rws|stl|station)\s*\|([^|}\]]+)(?:\|([^}\]]+))?[^}]*\}\}",
               lambda m: (m.group(2) or m.group(1)).strip(), s, flags=re.I)
    s = re.sub(r"<ref[^>]*>.*?</ref>", " ", s, flags=re.S | re.I)
    s = re.sub(r"<ref[^/>]*/>", " ", s, flags=re.I)
    s = re.sub(r"<[^>]+>", " ", s)
    s = re.sub(r"'''|''", "", s)
    s = re.sub(r"\[\[([^|\]]+\|)?([^\]]+)\]\]", r"\2", s)
    s = re.sub(r"\{\{[^}]*\}\}", "", s)
    s = s.replace("&nbsp;", " ").replace("–", "-").replace("—", "-")
    s = re.sub(r"\s+", " ", s).strip()
    return s


def norm_key(s: str) -> str:
    s = norm(s).lower()
    s = re.sub(r"\s*\([^)]*\)", "", s)
    s = s.replace(".", "").replace(",", "").strip()
    s = re.sub(r"\brailway station\b", "", s).strip()
    s = re.sub(r"\s+", " ", s)
    return s


def parse_infobox_field(txt: str, field: str) -> str:
    m = re.search(rf"^\|\s*{re.escape(field)}\s*=\s*(.+)$", txt, re.M | re.I)
    return m.group(1).strip() if m else ""


def parse_distance_km(raw: str) -> int:
    s = raw.replace(",", "")
    m = re.search(r"(\d{2,4})(?:\.\d+)?\s*(?:\|)?\s*km", s, re.I)
    if m:
        return int(m.group(1))
    m = re.search(r"convert\|(\d{2,4})", s, re.I)
    if m:
        return int(m.group(1))
    m = re.search(r"(\d{2,4})", s)
    return int(m.group(1)) if m else 0


def parse_duration_min(raw: str) -> int:
    s = norm(raw).lower()
    h = m = 0
    mh = re.search(r"(\d+)\s*(?:h|hr|hrs|hour|hours)", s)
    mm = re.search(r"(\d+)\s*(?:m|min|mins|minute|minutes)", s)
    if mh:
        h = int(mh.group(1))
    if mm:
        m = int(mm.group(1))
    total = h * 60 + m
    return total if total > 0 else 0


def parse_running_days(freq_raw: str) -> list[int]:
    s = freq_raw.lower()
    if "daily" in s and "except" not in s:
        return [1, 2, 3, 4, 5, 6, 7]
    m = re.search(r"except\s+([a-z,\s]+)", s)
    if m:
        excluded = set()
        for word in re.findall(r"[a-z]+", m.group(1)):
            w = word.rstrip("s")
            if w in WEEKDAY_NAMES:
                excluded.add(WEEKDAY_NAMES[w])
        if excluded:
            return [d for d in range(1, 8) if d not in excluded]
    if "six days" in s or "6 days" in s:
        return [1, 2, 3, 4, 5, 6]
    return [1, 2, 3, 4, 5, 6, 7]


def parse_train_numbers(raw: str) -> list[str]:
    nums = re.findall(r"\b(\d{5})\b", raw)
    seen = []
    for n in nums:
        if n not in seen:
            seen.append(n)
    return seen[:2]


def parse_time_min(raw: str) -> int | None:
    s = norm(raw).upper()
    if not s or s in ("N/A", "-", "—", "SRC", "DSTN", "START", "END"):
        return None
    m = re.search(r"(\d{1,2})[:.](\d{2})", s)
    if not m:
        return None
    return int(m.group(1)) * 60 + int(m.group(2))


def parse_wikitables(txt: str) -> dict[str, list[dict]]:
    """Extract exact stop schedules keyed by 5-digit train number from wikitables."""
    tables = {}
    for m in re.finditer(r"\{\|\s*class=\"wikitable[^\n]*\n(.*?)\|\}", txt, re.S):
        body = m.group(1)
        cap_m = re.search(r"\|\+([^\n]+)", body)
        if not cap_m:
            continue
        tnums = re.findall(r"\b(\d{5})\b", cap_m.group(1))
        if not tnums:
            continue
        tno = tnums[0]
        rows = re.split(r"\n\|-\s*\n", body)
        stops = []
        for r in rows[1:]:
            cells = [c.strip() for c in re.split(r"\n\|\s*|\|\|", r) if c.strip()]
            if len(cells) < 4:
                continue
            # Typical columns: Station | Code | Arrival | Departure | Halt | Distance | Day
            sname = norm(cells[0]).lstrip("|").strip()
            code = norm(cells[1]).upper().strip()
            if not re.match(r"^[A-Z0-9]{1,5}$", code):
                continue
            arr = parse_time_min(cells[2])
            dep = parse_time_min(cells[3])
            km = 0
            day = 1
            if len(cells) >= 6:
                mk = re.search(r"(\d+(?:\.\d+)?)", norm(cells[5]))
                if mk:
                    km = round(float(mk.group(1)))
            if len(cells) >= 7:
                md = re.search(r"(\d+)", norm(cells[6]))
                if md:
                    day = max(1, int(md.group(1)))
            if arr is not None:
                arr += (day - 1) * 1440
            if dep is not None:
                dep += (day - 1) * 1440
            stops.append({
                "name": sname,
                "code": code,
                "arr": arr,
                "dep": dep,
                "km": km,
            })
        if len(stops) >= 2:
            tables[tno] = stops
    return tables


def parse_route_template_stops(tpl_txt: str) -> list[str]:
    names = []
    for m in re.finditer(r"\{\{stnlnk\|([^|}]+)(?:\|[^}]*)?\}\}", tpl_txt, re.I):
        n = norm(m.group(1))
        if n and (not names or names[-1].lower() != n.lower()):
            names.append(n)
    return names


def main() -> None:
    wiki_text = json.loads(WIKI_TEXT.read_text(encoding="utf-8"))
    route_bundle = json.loads(ROUTE_TPLS.read_text(encoding="utf-8"))
    tpl_map = route_bundle["map"]
    tpl_text = route_bundle["templates"]

    trains_asset = json.loads(TRAINS_ASSET.read_text(encoding="utf-8"))
    overlay = json.loads(OVERLAY_ASSET.read_text(encoding="utf-8"))
    open_st = json.loads(OPEN_STATIONS.read_text(encoding="utf-8"))

    # One-time backup of trains.json
    backup = TRAINS_ASSET.with_suffix(".backup.json")
    if not backup.exists():
        backup.write_text(TRAINS_ASSET.read_text(encoding="utf-8"), encoding="utf-8")

    # Station lookup structures
    st_list: list[list[str]] = trains_asset["stations"]
    code_to_idx = {s[0].upper(): i for i, s in enumerate(st_list)}
    name_to_code: dict[str, str] = {}

    for s in open_st:
        c = (s.get("code") or "").strip().upper()
        n = norm_key(s.get("name") or "")
        if c and n and n not in name_to_code:
            name_to_code[n] = c

    for c, n in st_list:
        nk = norm_key(n)
        if nk and nk not in name_to_code:
            name_to_code[nk] = c.upper()

    for nk, c in NAME_TO_CODE_OVERRIDE.items():
        name_to_code[norm_key(nk)] = c.upper()

    def ensure_station(code: str, display_name: str) -> int:
        c = code.upper()
        idx = code_to_idx.get(c)
        if idx is None:
            idx = len(st_list)
            code_to_idx[c] = idx
            st_list.append([c, display_name.title() if display_name.isupper() else display_name])
        return idx

    def resolve_code(station_name: str) -> str:
        nk = norm_key(station_name)
        if nk in name_to_code:
            return name_to_code[nk]
        # Strip 'junction' / 'jn' / 'cantt' fallback
        nk2 = re.sub(r"\b(junction|jn|cantonment|cantt|terminal|central|city|road)\b", "", nk).strip()
        nk2 = re.sub(r"\s+", " ", nk2)
        if nk2 in name_to_code:
            return name_to_code[nk2]
        # Create clean synthetic code if station truly isn't in open DB
        letters = re.sub(r"[^A-Z]", "", station_name.upper())
        return (letters[:4] or "STN")

    # Remove previously added Vande Bharat trains AND any train numbers that are
    # now reused by Vande Bharat Express (so old 2017 CSV routes never overwrite VB routes!)
    all_vb_numbers = set()
    for _, txt in wiki_text.items():
        for n in parse_train_numbers(parse_infobox_field(txt, "trainnumber")):
            all_vb_numbers.add(n)

    existing_trains = [
        t for t in trains_asset["trains"]
        if t[2] != "Vande Bharat" and str(t[0]) not in all_vb_numbers
    ]
    existing_nums = {str(t[0]) for t in existing_trains}
    ov_trains = overlay.setdefault("trains", {})
    for k in list(ov_trains.keys()):
        if ov_trains[k].get("type") == "Vande Bharat" or k in all_vb_numbers:
            del ov_trains[k]

    added = 0
    replaced_old = 0
    exact_table_count = 0
    interpolated_count = 0
    skipped = []
    old_nums = {str(t[0]) for t in trains_asset["trains"] if t[2] != "Vande Bharat"}

    for title, txt in sorted(wiki_text.items()):
        tnums = parse_train_numbers(parse_infobox_field(txt, "trainnumber"))
        if not tnums:
            skipped.append((title, "no train number"))
            continue

        start_raw = parse_infobox_field(txt, "start")
        end_raw = parse_infobox_field(txt, "end")
        dist_km = parse_distance_km(parse_infobox_field(txt, "distance"))
        dur_min = parse_duration_min(parse_infobox_field(txt, "journeytime"))
        freq_raw = parse_infobox_field(txt, "frequency")
        days = parse_running_days(freq_raw)
        is_sleeper = "sleeper" in title.lower()
        classes = ["1A", "2A", "3A"] if is_sleeper else ["CC", "EC"]

        # Defaults if infobox omitted distance/duration
        if dist_km <= 0:
            dist_km = 450
        if dur_min <= 0:
            dur_min = max(120, round(dist_km / 75 * 60))

        tables = parse_wikitables(txt)

        # Route template stop names (ordered for the article's primary direction)
        tpl_title = tpl_map.get(title)
        tpl_stops = parse_route_template_stops(tpl_text.get(tpl_title, "")) if tpl_title else []

        # Fallback: at least start & end from infobox, then from article title itself
        if len(tpl_stops) < 2:
            s_clean = re.sub(r"\([^)]*\)", "", norm(start_raw)).strip()
            e_clean = re.sub(r"\([^)]*\)", "", norm(end_raw)).strip()
            if s_clean and e_clean and s_clean.lower() != e_clean.lower():
                tpl_stops = [s_clean, e_clean]
            else:
                parts = re.split(r"\s*[–-]\s*", re.sub(r"\s*Vande Bharat Express\s*$", "", title).strip())
                if len(parts) >= 2:
                    tpl_stops = [parts[0].strip(), parts[-1].strip()]

        clean_title = re.sub(r"\s*Vande Bharat Express\s*$", "", title).strip()

        for dir_idx, tno in enumerate(tnums):
            if tno in existing_nums:
                continue

            if tno in tables and len(tables[tno]) >= 2:
                stops_raw = tables[tno]
                flat = []
                for idx_s, s in enumerate(stops_raw):
                    s_idx = ensure_station(s["code"], s["name"])
                    arr = -1 if idx_s == 0 else (s["arr"] if s["arr"] is not None else (s["dep"] or 0))
                    dep = -1 if idx_s == len(stops_raw) - 1 else (s["dep"] if s["dep"] is not None else (s["arr"] or 0))
                    flat.extend([s_idx, arr, dep, s["km"]])
                exact_table_count += 1
                about = f"Vande Bharat Express ({'Sleeper' if is_sleeper else 'Chair Car'}) · Schedule sourced from Wikipedia."
                first_n, last_n = stops_raw[0]["name"], stops_raw[-1]["name"]
            elif len(tpl_stops) >= 2:
                ordered = tpl_stops if dir_idx == 0 else list(reversed(tpl_stops))
                # Start morning 06:00 (outward) or afternoon 14:30 (return); sleeper starts 20:00
                start_min = 1200 if is_sleeper else (360 if dir_idx == 0 else 870)
                n = len(ordered)
                flat = []
                for idx_s, sname in enumerate(ordered):
                    code = resolve_code(sname)
                    s_idx = ensure_station(code, sname)
                    frac = idx_s / (n - 1)
                    km = round(dist_km * frac)
                    t_base = start_min + round(dur_min * frac)
                    if idx_s == 0:
                        arr, dep = -1, start_min
                    elif idx_s == n - 1:
                        arr, dep = start_min + dur_min, -1
                    else:
                        arr, dep = t_base, t_base + 2
                    flat.extend([s_idx, arr, dep, km])
                interpolated_count += 1
                about = (
                    f"Vande Bharat Express ({'Sleeper' if is_sleeper else 'Chair Car'}) · "
                    f"Official route stops ({dist_km} km, ~{dur_min // 60}h {dur_min % 60}m) from Wikipedia. "
                    f"Intermediate timings are estimated; verify exact times with NTES."
                )
                first_n, last_n = ordered[0], ordered[-1]
            else:
                skipped.append((title, f"missing stops for {tno}"))
                continue

            if tno in old_nums:
                replaced_old += 1

            tname = f"{first_n} - {last_n} Vande Bharat"
            if len(tname) > 55 or not first_n or not last_n:
                tname = f"{clean_title} Vande Bharat"
            existing_trains.append([tno, tname, "Vande Bharat", flat])
            existing_nums.add(tno)
            ov_trains[tno] = {
                "name": f"{clean_title} Vande Bharat Express" if dir_idx == 0 else f"{clean_title} Vande Bharat Express (Return)",
                "type": "Vande Bharat",
                "days": days,
                "classes": classes,
                "about": about,
            }
            added += 1

    # Save updated trains.json & overlay.json
    trains_asset["trains"] = existing_trains
    trains_asset["meta"]["trains"] = len(existing_trains)
    trains_asset["meta"]["stations"] = len(st_list)
    trains_asset["meta"]["vandeBharat"] = added

    TRAINS_ASSET.write_text(
        json.dumps(trains_asset, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    OVERLAY_ASSET.write_text(
        json.dumps(overlay, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )

    print(f"Vande Bharat trains added (incl. {replaced_old} replacing old 2017 CSV routes): {added}")
    print(f"  With exact Wikipedia timetable:   {exact_table_count}")
    print(f"  With route stops + est. timings:  {interpolated_count}")
    print(f"  Skipped:                          {len(skipped)}")
    if skipped:
        for s in skipped[:10]:
            print("   -", s)
    print(f"Total trains in trains.json: {len(existing_trains)} ({TRAINS_ASSET.stat().st_size:,} bytes)")
    print(f"Total stations in trains.json: {len(st_list)}")


if __name__ == "__main__":
    main()
