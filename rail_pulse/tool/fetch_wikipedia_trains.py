"""Download the infobox facts of Indian train articles from English Wikipedia.

Uses the official MediaWiki API: a search for articles with
{{Infobox rail service}} that mention India, fetched 50 at a time with a
pause between requests. Only the infobox fields we need are kept:
train numbers, frequency (running days) and classes, plus the article title
and revision date for attribution.

Wikipedia text is CC BY-SA 4.0; the app credits it as the source.

Output: tool/cache/wikipedia_trains.json

Usage:
    python tool/fetch_wikipedia_trains.py
"""

from __future__ import annotations

import json
import re
import time
import urllib.parse
import urllib.request
from pathlib import Path

API = "https://en.wikipedia.org/w/api.php"
UA = "RailMateDataBuild/1.0 (offline asset build)"
OUT = Path(__file__).resolve().parent / "cache" / "wikipedia_trains.json"
QUERIES = [
    'hastemplate:"Infobox rail service" insource:"trainnumber" "India"',
    'hastemplate:"Infobox rail service" "Indian Railways"',
]
FIELDS = ("trainnumber", "train_number", "frequency", "class", "classes", "name", "type")


def api(params: dict) -> dict:
    params = {**params, "format": "json", "formatversion": "2"}
    url = API + "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    for attempt in range(4):
        try:
            with urllib.request.urlopen(req, timeout=90) as r:
                return json.load(r)
        except Exception:  # network hiccup or rate limit: back off and retry
            time.sleep(5 * (attempt + 1))
    raise RuntimeError("Wikipedia API not reachable")


def infobox(text: str) -> dict[str, str]:
    """Return the top-level fields of the first {{Infobox rail service}}."""
    m = re.search(r"\{\{\s*Infobox rail service", text, re.I)
    if not m:
        return {}
    depth, i, start = 0, m.start(), m.start()
    while i < len(text):
        if text.startswith("{{", i):
            depth += 1
            i += 2
            continue
        if text.startswith("}}", i):
            depth -= 1
            i += 2
            if depth == 0:
                break
            continue
        i += 1
    body = text[start + 2: i - 2]
    # split on | at nesting depth 0 (ignore | inside [[...]] and {{...}})
    parts, buf, d_curly, d_square, k = [], [], 0, 0, 0
    while k < len(body):
        two = body[k:k + 2]
        if two == "{{":
            d_curly += 1; buf.append(two); k += 2; continue
        if two == "}}":
            d_curly -= 1; buf.append(two); k += 2; continue
        if two == "[[":
            d_square += 1; buf.append(two); k += 2; continue
        if two == "]]":
            d_square -= 1; buf.append(two); k += 2; continue
        if body[k] == "|" and d_curly == 0 and d_square == 0:
            parts.append("".join(buf)); buf = []; k += 1; continue
        buf.append(body[k]); k += 1
    parts.append("".join(buf))
    out = {}
    for p in parts[1:]:
        if "=" in p:
            key, val = p.split("=", 1)
            key = key.strip().lower()
            if key in FIELDS and val.strip():
                out[key] = val.strip()
    return out


def main() -> None:
    OUT.parent.mkdir(parents=True, exist_ok=True)
    articles: dict[str, dict] = {}
    for q in QUERIES:
        cont: dict = {}
        while True:
            data = api({
                "action": "query",
                "generator": "search",
                "gsrsearch": q,
                "gsrlimit": 50,
                "gsrnamespace": 0,
                "prop": "revisions",
                "rvprop": "content|timestamp",
                "rvslots": "main",
                **cont,
            })
            for page in data.get("query", {}).get("pages", []):
                if page["title"] in articles or not page.get("revisions"):
                    continue
                rev = page["revisions"][0]
                box = infobox(rev["slots"]["main"]["content"])
                if box:
                    articles[page["title"]] = {"revised": rev["timestamp"][:10], **box}
            print(f"{len(articles)} articles", end="\r")
            if "continue" not in data:
                break
            cont = data["continue"]
            time.sleep(1.5)  # be gentle with the public API
    OUT.write_text(json.dumps({
        "source": "English Wikipedia (https://en.wikipedia.org), CC BY-SA 4.0. Infobox rail service fields.",
        "fetched": time.strftime("%Y-%m-%d"),
        "articles": articles,
    }, ensure_ascii=False, indent=0, sort_keys=True), encoding="utf-8")
    print(f"\nsaved {len(articles)} articles to {OUT}")


if __name__ == "__main__":
    main()
