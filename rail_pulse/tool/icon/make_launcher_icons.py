"""Make every platform's app icon from tool/icon/out/*.png (render_icon_test.dart).

Android  mipmap-*/ic_launcher.png (older phones) and an adaptive icon
         (mipmap-anydpi-v26) built from separate background/foreground layers
Web      web/icons/*.png and web/favicon.png
iOS      every PNG already in AppIcon.appiconset, at its own size, no alpha
Store    tool/icon/out/play_store_512.png for the Play Console listing

Usage:
    python tool/icon/make_launcher_icons.py
"""

from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
SRC = Path(__file__).resolve().parent / "out"
RES = ROOT / "android" / "app" / "src" / "main" / "res"

DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}


def load(name: str) -> Image.Image:
    return Image.open(SRC / f"{name}.png").convert("RGBA")


def save(img: Image.Image, path: Path, size: int, flatten: bool = False) -> None:
    out = img.resize((size, size), Image.LANCZOS)
    if flatten:  # iOS icons must not have transparency
        bg = Image.new("RGB", out.size, (255, 255, 255))
        bg.paste(out, mask=out.split()[3])
        out = bg
    path.parent.mkdir(parents=True, exist_ok=True)
    out.save(path, optimize=True)


def main() -> None:
    legacy, square = load("icon_legacy"), load("icon_square")
    fg, bg = load("adaptive_foreground"), load("adaptive_background")

    for d, scale in DENSITIES.items():
        folder = RES / f"mipmap-{d}"
        save(legacy, folder / "ic_launcher.png", round(48 * scale))
        save(fg, folder / "ic_launcher_foreground.png", round(108 * scale))
        save(bg, folder / "ic_launcher_background.png", round(108 * scale))

    anydpi = RES / "mipmap-anydpi-v26"
    anydpi.mkdir(parents=True, exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<!-- Rail Mate icon: same design as the home page logo. -->\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@mipmap/ic_launcher_background" />\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
        '</adaptive-icon>\n',
        encoding="utf-8",
    )

    save(square, SRC / "play_store_512.png", 512)

    web = ROOT / "web"
    if web.exists():
        save(legacy, web / "icons" / "Icon-192.png", 192)
        save(legacy, web / "icons" / "Icon-512.png", 512)
        save(square, web / "icons" / "Icon-maskable-192.png", 192)
        save(square, web / "icons" / "Icon-maskable-512.png", 512)
        save(legacy, web / "favicon.png", 32)

    ios = ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    if ios.exists():
        for p in ios.glob("*.png"):
            with Image.open(p) as old:
                size = old.size[0]
            save(square, p, size, flatten=True)

    print("icons written")


if __name__ == "__main__":
    main()
