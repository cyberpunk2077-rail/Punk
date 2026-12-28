"""Builds the Rail Mate website into website/dist, ready to upload.

  website/index.html, img, fonts, css, js  ->  dist/
  website/page.html                        ->  dist/trains.html, train.html, ... one per page
  the app's own data and texts             ->  dist/data/
  newest APKs in rail_pulse/release        ->  dist/download/, with version.json for the app's update check

Everything shown on the website comes from the app's files, so run this again
after any change to the app's train data or texts and both show the same.

Usage:  python website/build_site.py
Check:  node website/tests/same_as_app.mjs   (compares answers with the app's)

If the app is built with a live delay feed (DELAYS_URL), set the same
DELAYS_URL environment variable here.
"""
import hashlib
import json
import os
import re
import shutil
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
APP = HERE.parent / "rail_pulse"
DIST = HERE / "dist"

# File name: title. The page itself is drawn by js/pages.js (map: js/map.js).
PAGES = {
    "trains": "Trains between stations", "train": "Live train status", "map": "Live map",
    "station": "Station timetable", "stations": "All stations", "live": "Live train status",
    "alarm": "Station alarm", "exceptions": "Train exceptions", "heritage": "Heritage trains", "more": "More",
    "pnr": "PNR status", "fare": "Train fares",
}


def read(name):
    return json.loads((APP / "assets/data" / name).read_text(encoding="utf-8"))


def write(name, content):
    path = DIST / "data" / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(content, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")


def pad(number):
    return number.zfill(5) if number.isdigit() else number


def rail_data():
    """Puts the app's data files together the way the app does when it starts."""
    raw, over = read("trains.json"), read("overlay.json")
    info = {pad(n): v for n, v in read("train_info.json")["trains"].items()}
    extras = {pad(n): v for n, v in over["trains"].items()}
    stations = []
    for code, name in raw["stations"]:
        x = over["stations"].get(code) or {}
        stations.append([code, x.get("name") or name, x.get("state") or "", x.get("lat"), x.get("lng")])
    types, trains = [], []
    for number, name, kind, flat in (t[:4] for t in raw["trains"]):
        number = pad(number)
        x, i = extras.get(number) or {}, info.get(number) or {}
        kind = x.get("type") or kind
        if kind not in types:
            types.append(kind)
        days = x.get("days") if x.get("days") is not None else i.get("d")
        usual = not x.get("classes") and i.get("c") is not None
        row = [number, x.get("name") or name, types.index(kind), None if days is None else "".join(map(str, days)), flat,
               i["c"] if usual else x.get("classes") or [], int(usual and i.get("ct") == 1),
               i.get("w") or 0 if x.get("days") is None else 0, i.get("src") or "",
               int(bool(x.get("heritage"))), x.get("about") or ""]
        while not row[-1] and len(row) > 5:
            row.pop()
        trains.append(row)
    return {"stations": stations, "types": types, "trains": trains, "aliases": over.get("aliases") or {},
            "exceptions": over.get("exceptions") or []}


def app_texts():
    """The app's texts, read from its lang_*.dart files: {language: {key: text}}."""
    out = {}
    for file in (APP / "lib/l10n").glob("lang_*.dart"):
        code = re.sub(r"^\s*//.*$", "", file.read_text(encoding="utf-8"), flags=re.M)
        string = r"""(?:'(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*")"""
        texts = {}
        for key, value in re.findall(rf"({string})\s*:\s*((?:{string}\s*)+)", code):
            parts = re.findall(string, value)
            texts[key[1:-1]] = "".join(re.sub(r"\\(.)", lambda m: "\n" if m[1] == "n" else m[1], p[1:-1]) for p in parts)
        out[file.stem[5:]] = texts
    missing = {lang: set(out["en"]) - set(t) for lang, t in out.items() if set(out["en"]) - set(t)}
    if len(out) != 12 or missing:
        raise SystemExit(f"Could not read every text of the app: {len(out)} languages, missing {missing}")
    return out


def main():
    DIST.mkdir(exist_ok=True)
    for folder in ("img", "fonts", "js", "css"):
        shutil.copytree(HERE / folder, DIST / folder, dirs_exist_ok=True)
    # The middle server for live data (Vercel runs dist/api/*.js). Its key is
    # a Vercel setting; website/.env.local is never copied.
    shutil.copytree(HERE / "api", DIST / "api", dirs_exist_ok=True)
    (DIST / "package.json").write_text('{"private": true, "type": "module"}\n', encoding="utf-8")

    rail = rail_data()
    calls = Counter(i for t in rail["trains"] for i in t[4][0::4])
    # For the home page's search box: busiest stations first.
    order = sorted(range(len(rail["stations"])), key=lambda i: -calls[i])
    write("stations.json", [rail["stations"][i][:2] for i in order])
    write("trains.json", [t[:2] for t in rail["trains"]])
    write("rail.json", rail)
    texts = app_texts()
    for lang, t in texts.items():
        write(f"text/{lang}.json", t)
        if lang != "en":
            names = read(f"names/{lang}.json")
            write(f"names/{lang}.json", {"s": names["s"], "t": {pad(n): v for n, v in names["t"].items()}})
    for name in ("passing_stops.json", "tracks.json", "india_boundary.json"):
        shutil.copyfile(APP / "assets/data" / name, DIST / "data" / name)

    # Newest version that has both APKs.
    apks = {}
    for f in (APP / "release").glob("Rail Mate v*.apk"):
        if m := re.fullmatch(r"Rail Mate v([\d.]+)( \(older phones\))?\.apk", f.name):
            apks.setdefault(tuple(map(int, m[1].split("."))), {})["old" if m[2] else "main"] = f
    version = max(v for v, files in apks.items() if len(files) == 2)
    (DIST / "download").mkdir(exist_ok=True)
    shutil.copyfile(apks[version]["main"], DIST / "download/rail-mate.apk")
    shutil.copyfile(apks[version]["old"], DIST / "download/rail-mate-older-phones.apk")
    # What the app checks for updates: the newest version, where its APKs are
    # (the version in the address, so no old copy is served from a cache) and
    # their SHA-256, which the app checks before installing.
    def sha256(f):
        h = hashlib.sha256()
        with open(f, "rb") as fh:
            for block in iter(lambda: fh.read(1 << 20), b""):
                h.update(block)
        return h.hexdigest()
    v = ".".join(map(str, version))
    write_json = lambda path, data: (DIST / path).write_text(json.dumps(data, indent=1), encoding="utf-8")
    write_json("download/version.json", {
        "version": v,
        "apk": f"/download/rail-mate.apk?v={v}", "sha256": sha256(apks[version]["main"]), "size": apks[version]["main"].stat().st_size,
        "apkOld": f"/download/rail-mate-older-phones.apk?v={v}", "sha256Old": sha256(apks[version]["old"]), "sizeOld": apks[version]["old"].stat().st_size,
    })

    # Changes whenever anything changes, so browsers never mix old and new files.
    stamp = hashlib.sha1()
    for file in sorted(f for d in ("js", "css", "fonts", "data") for f in (DIST / d).rglob("*") if f.is_file()):
        stamp.update(file.read_bytes())
    values = {
        "{{TRAINS}}": f"{len(rail['trains']):,}",
        "{{STATIONS}}": f"{len(rail['stations']):,}",
        "{{VERSION}}": ".".join(map(str, version)),
        "{{SIZE}}": f"{apks[version]['main'].stat().st_size / 1e6:.0f} MB",
        "{{BUILD}}": stamp.hexdigest()[:10],
        "{{DELAYS_URL}}": os.environ.get("DELAYS_URL", ""),
    }

    def finish(text):
        for key, value in values.items():
            text = text.replace(key, value)
        return text

    def save(name, text):
        (DIST / name).write_text(text, encoding="utf-8", newline="\n")

    save("index.html", finish((HERE / "index.html").read_text(encoding="utf-8")))
    page = (HERE / "page.html").read_text(encoding="utf-8")
    for name, title in PAGES.items():
        save(f"{name}.html", finish(page.replace("{{PAGE}}", name).replace("{{TITLE}}", title)))
    for file in (DIST / "js").glob("*.js"):
        text = re.sub(r"(from |import\()'(\./\w+\.js)'", rf"\1'\2?v={values['{{BUILD}}']}'", file.read_text(encoding="utf-8"))
        save(f"js/{file.name}", finish(text))
    print(f"{len(rail['trains'])} trains, {len(rail['stations'])} stations, {len(texts)} languages, APK {version} -> {DIST}")


if __name__ == "__main__":
    main()
