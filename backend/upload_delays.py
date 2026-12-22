"""Upload delays.json to a public Supabase Storage bucket for Rail Mate.

Reads credentials strictly from environment variables (never hard-code keys):
  - SUPABASE_URL          e.g. https://xyzcompany.supabase.co
  - SUPABASE_SERVICE_KEY  service_role key (Render Secret Env Var ONLY — never put in APK/web!)
  - SUPABASE_BUCKET       default: live
  - SUPABASE_OBJECT       default: delays.json
  - DELAYS_FILE           path to delays.json (default: ../railpull/data/out/delays.json)

Usage:
  python backend/upload_delays.py
"""

import json
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def upload_to_supabase(file_path: Path) -> None:
    url = os.environ.get("SUPABASE_URL", "").rstrip("/")
    key = os.environ.get("SUPABASE_SERVICE_KEY", "").strip()
    bucket = os.environ.get("SUPABASE_BUCKET", "live").strip()
    obj = os.environ.get("SUPABASE_OBJECT", "delays.json").strip()

    if not url or not key:
        raise SystemExit(
            "Missing SUPABASE_URL or SUPABASE_SERVICE_KEY environment variables.\n"
            "Set them in PowerShell or Render -> Environment Variables."
        )

    if not file_path.exists():
        raise SystemExit(f"delays.json not found at: {file_path}")

    raw = file_path.read_bytes()
    # Validate JSON before publishing so clients never receive a broken file.
    payload = json.loads(raw.decode("utf-8"))
    trains = payload.get("trains", {})
    if not isinstance(trains, dict):
        raise SystemExit("Invalid delays.json format: 'trains' must be an object.")

    endpoint = f"{url}/storage/v1/object/{bucket}/{obj}"
    req = urllib.request.Request(
        endpoint,
        data=raw,
        method="PUT",
        headers={
            "Authorization": f"Bearer {key}",
            "apikey": key,
            "Content-Type": "application/json",
            "Cache-Control": "public, max-age=60",
            "x-upsert": "true",
        },
    )

    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            status = resp.status
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", errors="replace")
        raise SystemExit(f"Supabase upload failed (HTTP {e.code}): {body}")

    late = sum(1 for v in trains.values() if isinstance(v, dict) and "d" in v)
    canc = sum(1 for v in trains.values() if isinstance(v, dict) and v.get("c"))
    print(f"Uploaded OK (HTTP {status}): {len(raw):,} bytes | {late} late, {canc} cancelled")
    print(f"Public URL: {url}/storage/v1/object/public/{bucket}/{obj}")


def main() -> None:
    default_file = ROOT / "railpull" / "data" / "out" / "delays.json"
    file_path = Path(os.environ.get("DELAYS_FILE", str(default_file)))
    upload_to_supabase(file_path)


if __name__ == "__main__":
    main()
