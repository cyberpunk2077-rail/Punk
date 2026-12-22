"""Download station names in Indian languages from Wikidata (CC0).

One SPARQL query per language, for items that carry an Indian Railways
station code (property P5696). The result is saved to
tool/cache/wikidata_station_labels.json so that build_names.py can run
offline and the output is reproducible.

Usage:
    python tool/fetch_wikidata_names.py
"""

import json
import time
import urllib.parse
import urllib.request
from pathlib import Path

LANGS = ["hi", "bn", "mr", "te", "ta", "gu", "kn", "ml", "or", "pa", "as"]
ENDPOINT = "https://query.wikidata.org/sparql"
OUT = Path(__file__).resolve().parent / "cache" / "wikidata_station_labels.json"

QUERY = """
SELECT ?code ?label WHERE {
  ?s wdt:P5696 ?code ;
     rdfs:label ?label .
  FILTER(LANG(?label) = "%s")
}
"""


def fetch(lang: str) -> dict[str, str]:
    url = ENDPOINT + "?" + urllib.parse.urlencode({"query": QUERY % lang})
    req = urllib.request.Request(url, headers={
        "Accept": "application/sparql-results+json",
        "User-Agent": "RailMateDataBuild/1.0 (offline asset build)",
    })
    with urllib.request.urlopen(req, timeout=120) as r:
        rows = json.load(r)["results"]["bindings"]
    out: dict[str, str] = {}
    for row in rows:
        code = row["code"]["value"].strip().upper()
        out.setdefault(code, row["label"]["value"].strip())
    return out


def main() -> None:
    OUT.parent.mkdir(parents=True, exist_ok=True)
    data = {
        "source": "Wikidata (https://www.wikidata.org), CC0 1.0. Labels of items with P5696.",
        "fetched": time.strftime("%Y-%m-%d"),
        "labels": {},
    }
    for lang in LANGS:
        labels = fetch(lang)
        data["labels"][lang] = labels
        print(f"{lang}: {len(labels)}")
        time.sleep(3)  # be polite to the public endpoint
    OUT.write_text(json.dumps(data, ensure_ascii=False, indent=0, sort_keys=True), encoding="utf-8")
    print("saved", OUT)


if __name__ == "__main__":
    main()
