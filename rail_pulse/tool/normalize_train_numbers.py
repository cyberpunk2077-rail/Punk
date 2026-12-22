"""Write every train number as 5 digits (1011 -> 01011, 107 -> 00107).

Indian Railways train numbers have five digits; some sources drop leading
zeros. This updates, in place and safely re-runnable:
  assets/data/trains.json            train rows
  assets/data/overlay.json           train keys and notice references
  assets/data/train_info.json        train keys
  assets/data/names/<lang>.json      train name keys

Usage:
    python tool/normalize_train_numbers.py
"""

from __future__ import annotations

import json
from pathlib import Path

DATA = Path(__file__).resolve().parents[1] / "assets" / "data"


def pad(number: str) -> str:
    n = str(number).strip()
    return n.zfill(5) if n.isdigit() and len(n) < 5 else n


def pad_keys(d: dict) -> tuple[dict, int]:
    out, changed = {}, 0
    for k, v in d.items():
        p = pad(k)
        changed += p != k
        if p in out and out[p] != v:
            raise SystemExit(f"two entries for train {p}: {k!r} and an existing one")
        out[p] = v
    return out, changed


def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def save(path: Path, doc, compact=True) -> None:
    text = json.dumps(doc, ensure_ascii=False, separators=(",", ":")) if compact \
        else json.dumps(doc, ensure_ascii=False, indent=2)
    path.write_text(text, encoding="utf-8")


def main() -> None:
    # trains.json
    p = DATA / "trains.json"
    doc = load(p)
    n = 0
    for t in doc["trains"]:
        new = pad(t[0])
        n += new != t[0]
        t[0] = new
    nums = [t[0] for t in doc["trains"]]
    if len(nums) != len(set(nums)):
        raise SystemExit("padding would give two trains the same number")
    doc["trains"].sort(key=lambda t: t[0])
    save(p, doc)
    print(f"trains.json: {n} numbers padded")

    # overlay.json (kept human-readable, as it is hand-maintained)
    p = DATA / "overlay.json"
    raw = p.read_text(encoding="utf-8")
    doc = load(p)
    doc["trains"], n = pad_keys(doc.get("trains", {}))
    for e in doc.get("exceptions", []):
        new = pad(e["train"])
        n += new != e["train"]
        e["train"] = new
    if n:
        save(p, doc, compact="\n" not in raw[:200])
    print(f"overlay.json: {n} numbers padded")

    # train_info.json
    p = DATA / "train_info.json"
    if p.exists():
        doc = load(p)
        doc["trains"], n = pad_keys(doc["trains"])
        save(p, doc)
        print(f"train_info.json: {n} numbers padded")

    # names/<lang>.json
    for p in sorted((DATA / "names").glob("*.json")):
        doc = load(p)
        doc["t"], n = pad_keys(doc["t"])
        save(p, doc)
        print(f"names/{p.name}: {n} numbers padded")


if __name__ == "__main__":
    main()
