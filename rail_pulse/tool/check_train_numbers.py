"""Cross-check every train number in assets/data/trains.json.

Checks
  1. format    - exactly five digits
  2. scheme    - first digit fits the kind of train (Indian Railways numbering):
                 0 special, 1-2 long distance, 3/4/9 suburban, 5 passenger,
                 6 MEMU/EMU, 7 DEMU/railcar, 8 special/premium
  3. pairs     - the up/down partner (odd/even) runs the same route reversed
  4. sources   - the open dataset's train with the same number starts and ends
                 at the same stations (aliases such as PRYJ/ALD allowed)

Writes tool/cache/train_number_report.json and prints a summary. Nothing in
the app data is changed: the report is for review.

Usage:
    python tool/check_train_numbers.py
"""

from __future__ import annotations

import collections
import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "assets" / "data"
OPEN = ROOT.parent / "data" / "indian_railway_data" / "trains.json"
OUT = Path(__file__).resolve().parent / "cache" / "train_number_report.json"

LONG = {"Express", "Superfast", "Mail", "Rajdhani", "Shatabdi", "Jan Shatabdi", "Duronto", "Garib Rath",
        "Sampark Kranti", "Vande Bharat", "Double Decker", "Gatimaan"}
LOCAL = {"Passenger", "MEMU", "DEMU", "EMU", "Suburban"}
# Which train kinds each first digit is used for.
SCHEME = {
    "0": None,  # special trains of any kind
    "1": LONG | {"Special"}, "2": LONG | {"Special"},
    "3": {"Suburban", "EMU", "MEMU", "Passenger"}, "4": {"Suburban", "EMU", "MEMU", "Passenger"},
    # Heritage toy trains and some special runs use passenger numbers.
    "5": {"Passenger", "DEMU", "MEMU", "Heritage", "Special"},
    "6": {"MEMU", "EMU", "Passenger", "DEMU", "Suburban"},
    "7": {"DEMU", "Passenger", "MEMU"}, "8": None,
    "9": {"Suburban", "EMU", "MEMU", "Passenger", "Special"},
}


def main() -> None:
    data = json.loads((DATA / "trains.json").read_text(encoding="utf-8"))
    overlay = json.loads((DATA / "overlay.json").read_text(encoding="utf-8"))
    st = [c for c, _ in data["stations"]]
    aliases = overlay.get("aliases", {})
    # Codes renamed over the years, beyond the overlay's aliases.
    renamed = {"CSTM": "CSMT", "BCT": "MMCT", "ALD": "PRYJ", "MGS": "DDU", "HBJ": "RKMP", "JHS": "VGLJ"}
    same = collections.defaultdict(set)
    for a, b in list(aliases.items()) + list(renamed.items()):
        same[a].add(b)
        same[b].add(a)
    pos = {c: (v["lat"], v["lng"]) for c, v in overlay.get("stations", {}).items() if "lat" in v}

    def km(a: str, b: str) -> float:
        (la1, lo1), (la2, lo2) = pos[a], pos[b]
        p = math.pi / 180
        h = math.sin((la2 - la1) * p / 2) ** 2 + math.cos(la1 * p) * math.cos(la2 * p) * math.sin((lo2 - lo1) * p / 2) ** 2
        return 12742 * math.asin(math.sqrt(h))

    def eq(a: str, b: str) -> bool:
        """Same station, a renamed code, or another station in the same city (<= 25 km)."""
        if a == b or b in same[a]:
            return True
        return a in pos and b in pos and km(a, b) <= 25

    trains = {}
    for number, name, typ, flat in data["trains"]:
        typ = (overlay.get("trains", {}).get(number) or {}).get("type") or typ
        trains[number] = {"name": name, "type": typ, "from": st[flat[0]], "to": st[flat[-4]]}

    report = {"format": [], "scheme": [], "pairs": [], "sources": [], "checked": len(trains)}

    for n, t in trains.items():
        if len(n) != 5 or not n.isdigit():
            report["format"].append(n)
            continue
        allowed = SCHEME.get(n[0])
        if allowed is not None and t["type"] not in allowed:
            report["scheme"].append({"number": n, "type": t["type"], "name": t["name"]})

    # up/down partner: 12951 <-> 12952 (odd/even neighbours)
    for n, t in trains.items():
        if not n.isdigit() or int(n) % 2 == 0:
            continue
        p = str(int(n) + 1).zfill(5)
        if p in trains:
            u = trains[p]
            if not (eq(t["from"], u["to"]) and eq(t["to"], u["from"])):
                report["pairs"].append({"up": n, "route": f'{t["from"]}-{t["to"]}',
                                        "down": p, "down_route": f'{u["from"]}-{u["to"]}'})

    # open dataset: same number, same ends?
    matched = 0
    if OPEN.exists():
        for o in json.loads(OPEN.read_text(encoding="utf-8")):
            num = str(o.get("trainNumber", "")).strip()
            n = num.zfill(5) if num.isdigit() else num
            if n not in trains:
                continue
            matched += 1
            t = trains[n]
            src, dst = o["source"]["code"], o["destination"]["code"]
            if not (eq(t["from"], src) and eq(t["to"], dst)):
                report["sources"].append({"number": n, "ours": f'{t["from"]}-{t["to"]}', "open": f"{src}-{dst}",
                                          "name": t["name"], "open_name": o.get("trainName")})
    report["open_matched"] = matched

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"checked {len(trains)} trains")
    print(f"  format problems: {len(report['format'])}")
    print(f"  first digit does not fit the train kind: {len(report['scheme'])}")
    print(f"  up/down pairs whose routes do not mirror: {len(report['pairs'])}")
    print(f"  open dataset ({matched} same numbers) with different start/end: {len(report['sources'])}")
    print(f"report: {OUT}")


if __name__ == "__main__":
    main()
