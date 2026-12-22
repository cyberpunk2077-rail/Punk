"""Enrich rail_pulse/assets/data/overlay.json with train coach classes
(1A, 2A, 3A, SL, CC, FC) from the public datameet/railways trains.json dataset.

Preserves all existing hand-maintained entries and Vande Bharat classes.

Usage:
    python rail_pulse/tool/enrich_classes.py
"""

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATAMEET_TRAINS = ROOT / "data" / "datameet_trains.json"
APP_TRAINS = ROOT / "rail_pulse" / "assets" / "data" / "trains.json"
APP_OVERLAY = ROOT / "rail_pulse" / "assets" / "data" / "overlay.json"

CLASS_FIELDS = [
    ("first_ac", "1A"),
    ("second_ac", "2A"),
    ("third_ac", "3A"),
    ("sleeper", "SL"),
    ("chair_car", "CC"),
    ("first_class", "FC"),
]


def main() -> None:
    if not DATAMEET_TRAINS.exists():
        raise SystemExit(f"Missing {DATAMEET_TRAINS}")

    dm = json.loads(DATAMEET_TRAINS.read_text(encoding="utf-8"))
    app_tr = json.loads(APP_TRAINS.read_text(encoding="utf-8"))
    overlay = json.loads(APP_OVERLAY.read_text(encoding="utf-8"))

    dm_by_no = {}
    for f in dm.get("features", []):
        p = f.get("properties") or {}
        num = str(p.get("number") or "").strip()
        if num:
            dm_by_no[num] = p

    ov_trains = overlay.setdefault("trains", {})
    added = 0
    preserved = 0
    class_counts: dict[str, int] = {}

    for tr in app_tr["trains"]:
        num = str(tr[0]).strip()
        cur = ov_trains.get(num)
        if cur and cur.get("classes"):
            preserved += 1
            for c in cur["classes"]:
                class_counts[c] = class_counts.get(c, 0) + 1
            continue

        p = dm_by_no.get(num)
        if not p:
            continue

        classes = [label for field, label in CLASS_FIELDS if p.get(field)]
        if not classes:
            continue

        if cur is None:
            ov_trains[num] = {"classes": classes}
        else:
            cur["classes"] = classes
        added += 1
        for c in classes:
            class_counts[c] = class_counts.get(c, 0) + 1

    # Also add standard default unreserved/general class label ONLY where already verified?
    # Keep strictly data-backed — do not invent classes we did not verify from a source.
    APP_OVERLAY.write_text(
        json.dumps(overlay, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )

    total_with_classes = sum(1 for x in app_tr["trains"] if (ov_trains.get(str(x[0])) or {}).get("classes"))
    total_with_days = sum(1 for x in app_tr["trains"] if (ov_trains.get(str(x[0])) or {}).get("days"))
    print(f"Trains updated with verified classes: {added} (preserved existing: {preserved})")
    print(f"Total trains WITH classes:      {total_with_classes} / {len(app_tr['trains'])} ({total_with_classes / len(app_tr['trains']) * 100:.1f}%)")
    print(f"Total trains WITH running days: {total_with_days} / {len(app_tr['trains'])} ({total_with_days / len(app_tr['trains']) * 100:.1f}%)")
    print(f"Class breakdown: {dict(sorted(class_counts.items()))}")
    print(f"Saved: {APP_OVERLAY} ({APP_OVERLAY.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
