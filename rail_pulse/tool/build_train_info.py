"""Fill in running days and coach classes for trains the overlay does not cover.

Inputs
  assets/data/trains.json, assets/data/overlay.json
  tool/cache/wikipedia_trains.json        (fetch_wikipedia_trains.py, CC BY-SA 4.0)
  ../data/indian_railway_data/trains.json (open dataset, MIT) - re-matched by number

Output
  assets/data/train_info.json
    {"meta": {...},
     "trains": {number: {"d": [1..7]?,      exact weekdays (1 = Monday)
                         "w": n?,           runs n days a week, days not known
                         "c": ["2A", ...]?, coach classes
                         "ct": 1?,          classes are only the usual ones for the type
                         "src": "wikipedia" | "open"?}}}

The app uses overlay.json first; this file only fills what is missing.

Usage:
    python tool/build_train_info.py
"""

from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "assets" / "data"
WIKI = Path(__file__).resolve().parent / "cache" / "wikipedia_trains.json"
OPEN = ROOT.parent / "data" / "indian_railway_data" / "trains.json"
OUT = DATA / "train_info.json"

DAYS = {"mon": 1, "tue": 2, "wed": 3, "thu": 4, "fri": 5, "sat": 6, "sun": 7}
DAY_RE = re.compile(r"\b(mon|tue|wed|thu|fri|sat|sun)[a-z]*\b")
WORD_N = {"once": 1, "one": 1, "bi": 2, "two": 2, "twice": 2, "tri": 3, "three": 3, "four": 4,
          "five": 5, "six": 6, "seven": 7}


def plain(text: str) -> str:
    """Wikitext to lower-case plain text: no refs, templates, links or tags."""
    t = re.sub(r"<ref[^>]*/>", " ", text)
    t = re.sub(r"<ref.*?</ref>", " ", t, flags=re.S)
    # keep the text of {{efn|...}} notes (they often say "Except Tuesdays")
    t = re.sub(r"\{\{\s*efn\s*\|([^{}]*)\}\}", r" \1 ", t, flags=re.I)
    for _ in range(3):
        t = re.sub(r"\{\{[^{}]*\}\}", " ", t)
    t = re.sub(r"\[\[(?:[^|\]]*\|)?([^\]]*)\]\]", r"\1", t)
    t = re.sub(r"<[^>]+>", " ", t)
    return re.sub(r"\s+", " ", t).strip().lower()


def parse_frequency(text: str, n_numbers: int):
    """Return (days, per_week): exact weekdays when the text allows it."""
    f = plain(text)
    if not f:
        return None, None
    if re.search(r"\bdaily\b|seven days|7 days|all days|every day", f):
        return [1, 2, 3, 4, 5, 6, 7], None
    m = re.search(r"except\s+(?:on\s+)?(mon|tue|wed|thu|fri|sat|sun)[a-z]*", f)
    if m and re.search(r"six|6", f):
        return [d for d in range(1, 8) if d != DAYS[m.group(1)]], None
    per = None
    m = re.search(r"\b(once|one|bi|two|twice|tri|three|four|five|six|seven|\d)\s*[- ]?\s*(?:days?\s+(?:a|in a|per)\s+week|weekly|times)", f)
    if m:
        w = m.group(1)
        per = int(w) if w.isdigit() else WORD_N[w]
    elif re.search(r"\bweekly\b|once a week", f):
        per = 1
    # Exact day names are trusted only when they cannot belong to the other
    # direction: one train number in the article, and as many days as stated.
    days = sorted({DAYS[d] for d in DAY_RE.findall(f)})
    if days and n_numbers == 1 and (per is None or per == len(days)):
        return days, None
    if per and 1 <= per <= 7:
        return ([1, 2, 3, 4, 5, 6, 7], None) if per == 7 else (None, per)
    return None, None


def parse_classes(text: str) -> list[str]:
    c = plain(text)
    c = c.replace("-", " ")
    found = []

    def has(pattern):
        return re.search(pattern, c) is not None

    if has(r"\bac (?:1|one|first)|first (?:class )?ac|\b1a\b|\b1ac\b|ac first"):
        found.append("1A")
    if has(r"\bac (?:2|two)|(?:2|two) tier ac|\b2a\b|\b2ac\b|ac ii\b"):
        found.append("2A")
    economy = r"(?:ac )?(?:3|three) tier economy|\b3e\b|ac 3 economy|ac economy"
    if has(economy):
        found.append("3E")
    if has(r"\bac (?:3|three)(?! tier economy| economy)|(?:3|three) tier ac|\b3a\b|\b3ac\b|ac iii\b"):
        found.append("3A")
    if has(r"sleeper"):
        found.append("SL")
    if has(r"executive"):
        found.append("EC")
    if has(r"(?<!executive )(?:ac )?chair car|\bcc\b"):
        found.append("CC")
    if has(r"second (?:class )?sitting|second seating|\b2s\b|reserved second"):
        found.append("2S")
    if has(r"unreserved|\bgeneral\b|\bgs\b|\bur\b"):
        found.append("GN")
    return found


# Usual classes by train type, shown as "usual for this type" in the app.
TYPICAL = {
    "Rajdhani": ["1A", "2A", "3A"],
    "Shatabdi": ["EC", "CC"],
    "Jan Shatabdi": ["CC", "2S"],
    "Vande Bharat": ["EC", "CC"],
    "Gatimaan": ["EC", "CC"],
    "Duronto": ["2A", "3A", "SL"],
    "Garib Rath": ["3A", "CC"],
    "Double Decker": ["CC"],
    "Superfast": ["2A", "3A", "SL", "GN"],
    "Express": ["2A", "3A", "SL", "GN"],
    "Mail": ["2A", "3A", "SL", "GN"],
    "Sampark Kranti": ["2A", "3A", "SL", "GN"],
    "Passenger": ["GN"],
    "MEMU": ["GN"],
    "DEMU": ["GN"],
    "EMU": ["GN"],
    "Suburban": ["GN"],
}


def main() -> None:
    data = json.loads((DATA / "trains.json").read_text(encoding="utf-8"))
    overlay = json.loads((DATA / "overlay.json").read_text(encoding="utf-8")).get("trains", {})
    wiki = json.loads(WIKI.read_text(encoding="utf-8"))["articles"]
    open_data = json.loads(OPEN.read_text(encoding="utf-8")) if OPEN.exists() else []

    ours = {t[0]: t for t in data["trains"]}
    by_int = {str(int(n)): n for n in ours if n.isdigit()}

    def ours_for(num: str):
        if num in ours:
            return num
        return by_int.get(str(int(num))) if num.isdigit() else None

    # ---- Wikipedia ----
    wiki_info: dict[str, dict] = {}
    for title, box in wiki.items():
        nums_text = box.get("trainnumber") or box.get("train_number") or ""
        nums = [n for n in (ours_for(x) for x in re.findall(r"\b\d{4,5}\b", plain(nums_text))) if n]
        if not nums:
            continue
        days, per = parse_frequency(box.get("frequency", ""), len(nums))
        classes = parse_classes(box.get("class") or box.get("classes") or "")
        for n in nums:
            info = wiki_info.setdefault(n, {})
            if days and "d" not in info:
                info["d"] = days
            if per and "w" not in info and "d" not in info:
                info["w"] = per
            if classes and "c" not in info:
                info["c"] = classes

    # ---- Open dataset, re-matched by number (e.g. 04853 -> 4853) ----
    open_days: dict[str, list[int]] = {}
    order = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]
    for t in open_data:
        n = ours_for(t.get("trainNumber", ""))
        rd = t.get("runningDays") or {}
        if n and rd:
            days = [i + 1 for i, k in enumerate(order) if rd.get(k)]
            if days:
                open_days[n] = days

    # ---- How well does Wikipedia agree with data we already trust? ----
    agree_d = total_d = agree_c = total_c = 0
    for n, info in wiki_info.items():
        o = overlay.get(n) or {}
        if "d" in info and o.get("days"):
            total_d += 1
            agree_d += sorted(o["days"]) == info["d"]
        if "c" in info and o.get("classes"):
            total_c += 1
            # GN is rarely listed in the overlay; compare reserved classes only
            agree_c += set(o["classes"]) - {"GN"} == set(info["c"]) - {"GN"}

    # ---- Merge: overlay > Wikipedia > open dataset > usual for type ----
    out: dict[str, dict] = {}
    counts = {"days_wiki": 0, "perweek_wiki": 0, "days_open": 0, "classes_wiki": 0, "classes_typical": 0}
    for n, t in ours.items():
        o = overlay.get(n) or {}
        w = wiki_info.get(n, {})
        rec: dict = {}
        if not o.get("days"):
            if "d" in w:
                rec["d"] = w["d"]; rec["src"] = "wikipedia"; counts["days_wiki"] += 1
            elif n in open_days:
                rec["d"] = open_days[n]; rec["src"] = "open"; counts["days_open"] += 1
            elif "w" in w:
                rec["w"] = w["w"]; rec["src"] = "wikipedia"; counts["perweek_wiki"] += 1
        if not o.get("classes"):
            if "c" in w:
                rec["c"] = w["c"]; rec["src"] = "wikipedia"; counts["classes_wiki"] += 1
            else:
                typ = o.get("type") or t[2]
                if "rajdhani" in ((o.get("name") or t[1]).lower()):
                    typ = "Rajdhani"
                if typ in TYPICAL:
                    rec["c"] = TYPICAL[typ]; rec["ct"] = 1; counts["classes_typical"] += 1
        if rec:
            out[n] = rec

    OUT.write_text(json.dumps({
        "meta": {
            "sources": {
                "wikipedia": "English Wikipedia infoboxes, CC BY-SA 4.0",
                "open": "Indian Railway Data (open dataset, MIT)",
            },
            "note": "Fills gaps only; overlay.json takes priority. 'ct' marks usual classes for the train type.",
        },
        "trains": out,
    }, ensure_ascii=False, separators=(",", ":"), sort_keys=True), encoding="utf-8")

    print(f"Wikipedia matched {len(wiki_info)} of our trains")
    print(f"agreement with overlay: days {agree_d}/{total_d}, classes {agree_c}/{total_c}")
    print("added:", counts)
    print(f"wrote {OUT} ({OUT.stat().st_size // 1024} KB, {len(out)} trains)")


if __name__ == "__main__":
    main()
