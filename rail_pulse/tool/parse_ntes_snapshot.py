"""Parse a manually saved NTES train_page_text_*.json snapshot into structured JSON.

Usage:
    python rail_pulse/tool/parse_ntes_snapshot.py train_page_text_1797742121112.json [output.json]
"""

import json
import re
import sys
from pathlib import Path

TRAIN_HDR_RE = re.compile(r"^(\d{4,5})\s+(.+)$")
CODE_PF_RE = re.compile(r"^([A-Z0-9]{1,5})\s+PF\s+([A-Za-z0-9*+-]+)\s+Coach Position")
KM_RE = re.compile(r"^(SRC|\d+)\s*(?:KMs)?", re.IGNORECASE)
TIME_RE = re.compile(r"^(\d{1,2}:\d{2})\s+(\d{1,2}-[A-Za-z]{3})\*?$|^(SRC|DSTN|--)$")


def parse_snapshot(path: Path) -> dict:
    raw = json.loads(path.read_text(encoding="utf-8"))
    lines = raw.get("lines", [])

    train_no = None
    train_name = None
    route_label = None
    start_date = None
    stops = []

    for i, line in enumerate(lines):
        if line == "Train No./Name" and i + 1 < len(lines):
            m = TRAIN_HDR_RE.match(lines[i + 1])
            if m:
                train_no, train_name = m.group(1), m.group(2).strip()
        if line.startswith("Start Date :") and len(line) > len("Start Date :"):
            start_date = line.split(":", 1)[1].strip()
            if "Current Position" in start_date:
                start_date = start_date.split("Current Position")[0].strip()
        if " - " in line and route_label is None and i > 10 and "NTES" not in line:
            if re.match(r"^[A-Z .()/-]+ - [A-Z .()/-]+$", line):
                route_label = line

        m_pf = CODE_PF_RE.match(line)
        if m_pf:
            code, pf = m_pf.group(1), m_pf.group(2)
            station_name = lines[i - 1] if i - 1 >= 0 else code

            km = 0
            if i + 1 < len(lines):
                mk = KM_RE.match(lines[i + 1])
                if mk:
                    km = 0 if mk.group(1).upper() == "SRC" else int(mk.group(1))

            # Collect scheduled/actual arrival lines just before station name
            arr_sched = arr_actual = None
            dep_sched = dep_actual = None
            for back in range(2, 6):
                idx = i - back
                if idx < 0:
                    break
                val = lines[idx]
                if val == "SRC":
                    arr_sched = None
                    break
                if TIME_RE.match(val) and arr_actual is None:
                    arr_actual = val
                elif TIME_RE.match(val) and arr_sched is None:
                    arr_sched = val
                    break

            for fwd in range(2, 5):
                idx = i + fwd
                if idx >= len(lines):
                    break
                val = lines[idx]
                if val == "DSTN":
                    dep_sched = None
                    break
                if TIME_RE.match(val) and dep_sched is None:
                    dep_sched = val
                elif TIME_RE.match(val) and dep_actual is None:
                    dep_actual = val
                    break

            stops.append({
                "seq": len(stops) + 1,
                "stationCode": code,
                "stationName": station_name,
                "platform": pf.rstrip("*"),
                "platformDynamic": pf.endswith("*"),
                "km": km,
                "arrScheduled": arr_sched,
                "arrActualOrExp": arr_actual,
                "depScheduled": dep_sched,
                "depActualOrExp": dep_actual,
            })

    return {
        "source": raw.get("url"),
        "capturedAt": raw.get("capturedAt"),
        "trainNumber": train_no,
        "trainName": train_name,
        "route": route_label,
        "startDate": start_date,
        "stopCount": len(stops),
        "stops": stops,
    }


def main() -> None:
    if len(sys.argv) < 2:
        raise SystemExit("Usage: python parse_ntes_snapshot.py <snapshot.json> [output.json]")
    src = Path(sys.argv[1])
    result = parse_snapshot(src)
    out = Path(sys.argv[2]) if len(sys.argv) >= 3 else src.with_name(src.stem + "_parsed.json")
    out.write_text(json.dumps(result, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"Parsed {result['trainNumber']} ({result['trainName']}): {result['stopCount']} stops -> {out}")


if __name__ == "__main__":
    main()
