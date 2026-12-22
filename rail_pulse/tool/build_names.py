"""Build station and train names in each Indian language the app supports.

Inputs
  assets/data/trains.json, assets/data/overlay.json   (English names)
  tool/cache/wikidata_station_labels.json             (from fetch_wikidata_names.py, CC0)

Output
  assets/data/names/<lang>.json = {"s": {code: name}, "t": {number: name}}

How a station name is chosen, per language
  1. Its Wikidata label in that language, without "railway station" words.
  2. Otherwise its Hindi label, converted to the language's script.
     (Indic scripts share one layout in Unicode, so this is reliable.)
  3. Otherwise a phonetic spelling of the English name.

Train names are put together from the station and city names they contain,
a small dictionary of railway words, and phonetic spelling for the rest.

Usage:
    python tool/build_names.py
"""

from __future__ import annotations

import json
import re
import unicodedata
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "assets" / "data"
LABELS = Path(__file__).resolve().parent / "cache" / "wikidata_station_labels.json"
OUT = DATA / "names"

LANGS = ["hi", "bn", "mr", "te", "ta", "gu", "kn", "ml", "or", "pa", "as"]

# --------------------------------------------------------------------------
# Cleaning Wikidata labels
# --------------------------------------------------------------------------

# Words that mean "railway station" (and similar) in each language.
_SUFFIX = {
    "hi": ["रेलवे स्टेशन", "रेल्वे स्टेशन", "स्टेशन"],
    "mr": ["रेल्वे स्थानक", "रेल्वे स्टेशन", "स्थानक"],
    "bn": ["রেলওয়ে স্টেশন", "রেল স্টেশন", "স্টেশন"],
    "as": ["ৰেলৱে ষ্টেচন", "ৰেল ষ্টেচন", "ৰেল স্টেশন", "ষ্টেচন"],
    "gu": ["રેલ્વે સ્ટેશન", "રેલવે સ્ટેશન", "સ્ટેશન"],
    "pa": ["ਰੇਲਵੇ ਸਟੇਸ਼ਨ", "ਰੇਲਵੇ ਸ਼ਟੇਸ਼ਨ", "ਸਟੇਸ਼ਨ"],
    "or": ["ରେଳ ଷ୍ଟେସନ", "ରେଳଷ୍ଟେସନ", "ରେଳ ଷ୍ଟ୍ରେସନ", "ଷ୍ଟେସନ"],
    "te": ["రైల్వే స్టేషను", "రైల్వే స్టేషన్", "రైల్వేస్టేషను", "రైల్వేస్టేషన్", "స్టేషను", "స్టేషన్"],
    "kn": ["ರೈಲ್ವೆ ನಿಲ್ದಾಣ", "ರೈಲ್ವೇ ನಿಲ್ದಾಣ", "ರೈಲು ನಿಲ್ದಾಣ", "ನಿಲ್ದಾಣ"],
    "ml": ["റെയിൽവേ സ്റ്റേഷൻ", "റയിൽവേ സ്റ്റേഷൻ", "തീവണ്ടി നിലയം", "തീവണ്ടിനിലയം", "റെയിൽ നിലയം", "സ്റ്റേഷൻ"],
    "ta": ["தொடருந்து நிலையம்", "தாெடருந்து நிலையம்", "தொடர்வண்டி நிலையம்", "இரயில் நிலையம்",
           "ரயில் நிலையம்", "ரயில்வே நிலையம்", "புகைவண்டி நிலையம்", "வண்டி நிலையம்", "நிலையம்"],
    "ur": ["ریلوے اسٹیشن", "ریلوے سٹیشن", "اسٹیشن"],
}
# Labels of things that are not passenger stations of the main network.
_SKIP = re.compile(r"मेट्रो|आरआरटीएस|केविन|केबिन|মেট্রো|আরআরটিএস|মেট্ৰো|ମେଟ୍ରୋ|మెట్రో|ಮೆಟ್ರೋ|മെട്രോ|மெட்ரோ|میٹرو|મેટ્રો|ਮੈਟਰੋ|metro|cabin", re.I)
_LATIN = re.compile(r"[A-Za-z]")


def clean_label(lang: str, label: str) -> str | None:
    s = re.sub(r"\s*\(.*?\)\s*", " ", label)       # "(Kolkata)", "(जं)"
    s = re.sub(r",.*$", "", s)                         # ", Mumbai"
    s = s.replace("\u200c", "").replace("\u200d", "")
    s = re.sub(r"\s+", " ", s).strip()
    if not s or _SKIP.search(s) or _LATIN.search(s):
        return None
    for suf in _SUFFIX.get(lang, []):
        if s.endswith(suf) and len(s) > len(suf):
            s = s[: -len(suf)].strip()
            break
    if lang == "ta" and len(s) > 3 and s[-2] in "கசதப" and s[-1] == "்" and s[-3] == s[-2]:
        pass  # a real doubled consonant, e.g. ...த்த்
    elif lang == "ta" and len(s) > 3 and s[-2] in "கசதப" and s[-1] == "்" and 0xB95 <= ord(s[-3]) <= 0xBB9:
        s = s[:-2]  # sandhi consonant left by "...த் தொடருந்து நிலையம்"
    return s or None


# --------------------------------------------------------------------------
# Devanagari -> other scripts
# --------------------------------------------------------------------------

VIRAMA, NUKTA = "\u094d", "\u093c"
CONS = set(chr(c) for c in range(0x915, 0x93A)) | set(chr(c) for c in range(0x958, 0x960))
MATRAS = set(chr(c) for c in range(0x93E, 0x94D)) | {"\u0962", "\u0963"}
SIGNS = {"\u0901", "\u0902", "\u0903"}


def _syllables(word: str):
    """Split a Devanagari word into [cluster, vowel, signs] units.

    cluster is a list of consonants (with nukta), vowel is a matra, '' for the
    inherent a, VIRAMA for a written dead consonant, or an independent vowel
    letter when the cluster is empty.
    """
    out, i, n = [], 0, len(word)
    while i < n:
        ch = word[i]
        if ch in CONS:
            cluster = []
            while i < n and word[i] in CONS:
                c = word[i]
                i += 1
                if i < n and word[i] == NUKTA:
                    c += NUKTA
                    i += 1
                cluster.append(c)
                if i < n and word[i] == VIRAMA and i + 1 < n and word[i + 1] in CONS:
                    i += 1
                    continue
                break
            vowel = ""
            if i < n and (word[i] in MATRAS or word[i] == VIRAMA):
                vowel = word[i]
                i += 1
            signs = ""
            while i < n and word[i] in SIGNS:
                signs += word[i]
                i += 1
            out.append([cluster, vowel, signs])
        elif 0x904 <= ord(ch) <= 0x914 or ch in "ॠॡ":
            i += 1
            signs = ""
            while i < n and word[i] in SIGNS:
                signs += word[i]
                i += 1
            out.append([[], ch, signs])
        else:
            out.append([None, ch, ""])
            i += 1
    return out


def _schwa_delete(sylls, loan=False):
    """Mark the inherent vowels Hindi speakers do not pronounce (कानपुर = kānpur)."""
    real = [k for k, s in enumerate(sylls) if s[0] is not None]
    if len(real) < 2:
        return
    last = real[-1]
    fin = sylls[last][0]
    if fin and sylls[last][1] == "" and not sylls[last][2] and (len(fin) == 1 or fin[-1] not in "रयव"):
        sylls[last][1] = VIRAMA

    def has_vowel(k):
        return 0 <= k < len(sylls) and sylls[k][0] is not None and sylls[k][1] != VIRAMA

    for k in range(len(sylls) - 2, 0, -1):  # right to left (Ohala's rule)
        s = sylls[k]
        if s[0] and (loan or len(s[0]) == 1) and s[1] == "" and not s[2] and has_vowel(k - 1) and has_vowel(k + 1) \
                and sylls[k + 1][0] and sylls[k - 1][0] is not None:
            s[1] = VIRAMA


def _join(sylls) -> str:
    out = []
    for cluster, vowel, signs in sylls:
        if cluster is None:
            out.append(vowel)
        else:
            out.append(VIRAMA.join(cluster) + vowel + signs)
    return "".join(out)


def _words(text: str):
    return re.split(r"(\s+|[-/.,()])", text)


def with_dead_consonants(text: str, loan=False) -> str:
    """Write the silent inherent vowels as virama, as Dravidian scripts need."""
    parts = []
    for w in _words(text):
        if any(c in CONS for c in w):
            sy = _syllables(w)
            _schwa_delete(sy, loan)
            w = _join(sy)
        parts.append(w)
    return "".join(parts)


def _offset(text: str, base: int, fixes: dict[str, str]) -> str:
    out = []
    for ch in text:
        if ch in fixes:
            out.append(fixes[ch])
        elif 0x900 <= ord(ch) <= 0x97F:
            out.append(chr(ord(ch) - 0x900 + base))
        else:
            out.append(ch)
    return "".join(out)


_SHORT_TO_LONG = {"ऎ": "ए", "ऒ": "ओ", "\u0946": "\u0947", "\u094a": "\u094b",
                  "ऑ": "आ", "\u0949": "\u093e", "\u0945": "\u0947", "ऍ": "ए",
                  "ऩ": "न", "ऱ": "र", "ऴ": "ळ"}


def _common(text: str, keep_short=False) -> str:
    for k, v in _SHORT_TO_LONG.items():
        if keep_short and k in ("ऎ", "ऒ", "\u0946", "\u094a"):
            continue
        text = text.replace(k, v)
    return text


def _medial_ya(text: str, mark: str) -> str:
    """Replace a ya that is not word-initial and not in a conjunct with [mark]."""
    out = []
    for w in _words(text):
        chars = list(w)
        for k, ch in enumerate(chars):
            if ch == "य" and k > 0 and chars[k - 1] != VIRAMA and (k + 1 >= len(chars) or chars[k + 1] != NUKTA):
                chars[k] = mark
        out.append("".join(chars))
    return "".join(out)


def to_bengali(text: str, assamese=False) -> str:
    t = re.sub("(?<=[^डढ])" + NUKTA, "", _common(text))   # keep only ড় ঢ়
    t = _medial_ya(t, "\x01")
    fixes = {"व": "ব", "ळ": "ল", "\x01": "য়"}
    if assamese:
        fixes.update({"र": "ৰ", "व": "ৱ"})
    return _offset(t, 0x980, fixes)


def to_gujarati(text: str) -> str:
    t = text.replace("ऎ", "ए").replace("ऒ", "ओ").replace("\u0946", "\u0947").replace("\u094a", "\u094b")
    t = t.replace("ऩ", "न").replace("ऱ", "र").replace("ऴ", "ळ")
    return _offset(t, 0xA80, {})


def to_odia(text: str) -> str:
    t = re.sub("(?<=[^डढ])" + NUKTA, "", _common(text))
    t = _medial_ya(t, "\x01")   # Odia writes medial and final ya as ୟ
    return _offset(t, 0xB00, {"व": "ବ", "\x01": "ୟ"})


def to_gurmukhi(text: str) -> str:
    t = _common(text)
    t = t.replace("ड" + NUKTA, "\x01").replace("ढ" + NUKTA, "ढ").replace("क" + NUKTA, "क").replace("य" + NUKTA, "य")
    t = t.replace("ष", "श").replace("ऋ", "रि").replace("\u0943", "्रि")
    # Gurmukhi writes few conjuncts: doubled consonants take addak, ra/va/ha
    # join below, and other clusters are written without a virama.
    t = re.sub("([\u093e\u0940\u0942\u0947\u0948\u094b\u094c])(.)्\\2", "\\1\\2", t)  # no addak after long vowels
    t = re.sub("(.)्\\1", "ੱ\\1", t)
    # nasal: tippi after short vowels, bindi after long ones
    t = re.sub("(?<=[क-ह\u093f\u0941])\u0902", "ੰ", t)
    t = re.sub("्(?=[^रवह])", "", t)
    fixes = {"\x01": "ੜ", "श": "ਸ਼", "ळ": "ਲ਼", "ੱ": "ੱ", "ੰ": "ੰ"}
    return _offset(t, 0xA00, fixes)


_LOAN = [False]


def to_telugu(text: str, base=0xC00) -> str:
    t = _common(with_dead_consonants(text, _LOAN[0]), keep_short=True).replace(NUKTA, "")
    return _offset(t, base, {})


def to_kannada(text: str) -> str:
    return to_telugu(text, base=0xC80)


_CHILLU = {"ण": "ൺ", "न": "ൻ", "र": "ർ", "ल": "ൽ", "ळ": "ൾ"}


def to_malayalam(text: str) -> str:
    t = _common(with_dead_consonants(text, _LOAN[0]), keep_short=True).replace(NUKTA, "")
    # Final dead n, ṇ, r, l, ḷ are written as chillu letters; so is a dead r.
    t = re.sub("([णनरलळ])्(?=$|[\\s\\-/.,()])", lambda m: "\x00" + m.group(1), t)
    t = re.sub("र्(?=[क-ह])", "\x00र", t)
    out, k = [], 0
    while k < len(t):
        if t[k] == "\x00":
            out.append(_CHILLU[t[k + 1]])
            k += 2
        else:
            out.append(t[k])
            k += 1
    return _offset("".join(out), 0xD00, {})


_TA_CONS = {
    "क": "க", "ख": "க", "ग": "க", "घ": "க", "ङ": "ங",
    "च": "ச", "छ": "ச", "ज": "ஜ", "झ": "ஜ", "ञ": "ஞ",
    "ट": "ட", "ठ": "ட", "ड": "ட", "ढ": "ட", "ण": "ண",
    "त": "த", "थ": "த", "द": "த", "ध": "த", "न": "ன",
    "प": "ப", "फ": "ப", "ब": "ப", "भ": "ப", "म": "ம",
    "य": "ய", "र": "ர", "ल": "ல", "व": "வ", "श": "ஷ", "ष": "ஷ",
    "स": "ஸ", "ह": "ஹ", "ळ": "ள",
}
for _k, _v in {"ड": "ட", "ढ": "ட", "ज": "ஜ", "फ": "ஃப", "क": "க", "ख": "க", "ग": "க", "य": "ய"}.items():
    _TA_CONS[_k + NUKTA] = _v
_TA_NASAL = [("कखगघ", "ங"), ("चछजझ", "ஞ"), ("टठडढ", "ண"), ("तथदध", "ந"), ("पफबभ", "ம")]


def to_tamil(text: str) -> str:
    t = with_dead_consonants(_common(text, keep_short=True), _LOAN[0])
    t = t.replace("ऋ", "रु").replace("\u0943", "्रु")
    out = []
    for w in _words(t):
        chars = []
        k = 0
        while k < len(w):
            ch = w[k]
            if k + 1 < len(w) and w[k + 1] == NUKTA:
                ch += NUKTA
                k += 1
            chars.append(ch)
            k += 1
        res = []
        for k, ch in enumerate(chars):
            nxt = chars[k + 1] if k + 1 < len(chars) else ""
            if ch in ("\u0902", "\u0901"):
                after = chars[k + 1] if k + 1 < len(chars) else ""
                nasal = "ம"
                for group, n in _TA_NASAL:
                    if after and after[0] in group:
                        nasal = n
                res.append(nasal + "்")
            elif ch == "\u0903":
                res.append("ஃ")
            elif ch in _TA_CONS:
                c = _TA_CONS[ch]
                if ch == "न" and (k == 0 or nxt == VIRAMA and k + 2 < len(chars) and chars[k + 2] in "तथदध"):
                    c = "ந"
                res.append(c)
            elif ch == VIRAMA:
                res.append("்")
            elif 0x900 <= ord(ch[0]) <= 0x97F:
                res.append(chr(ord(ch[0]) - 0x900 + 0xB80))
            else:
                res.append(ch)
        out.append("".join(res))
    return "".join(out)


_UR_CONS = {
    "क": "ک", "ख": "کھ", "ग": "گ", "घ": "گھ", "ङ": "ن", "च": "چ", "छ": "چھ", "ज": "ج", "झ": "جھ",
    "ञ": "ن", "ट": "ٹ", "ठ": "ٹھ", "ड": "ڈ", "ढ": "ڈھ", "ण": "ن", "त": "ت", "थ": "تھ", "द": "د",
    "ध": "دھ", "न": "ن", "प": "پ", "फ": "پھ", "ब": "ب", "भ": "بھ", "म": "م", "य": "ی", "र": "ر",
    "ल": "ل", "व": "و", "श": "ش", "ष": "ش", "स": "س", "ह": "ہ", "ळ": "ل",
}
for _k, _v in {"क": "ق", "ख": "خ", "ग": "غ", "ज": "ز", "फ": "ف", "ड": "ڑ", "ढ": "ڑھ", "य": "ی"}.items():
    _UR_CONS[_k + NUKTA] = _v
_UR_INIT = {"अ": "ا", "आ": "آ", "इ": "ا", "ई": "ای", "उ": "ا", "ऊ": "او", "ए": "ای", "ऐ": "اے",
            "ओ": "او", "औ": "او", "ऋ": "رِ", "ऑ": "آ", "ऍ": "ای"}
_UR_MATRA = {"\u093e": "ا", "\u093f": "", "\u0940": "ی", "\u0941": "", "\u0942": "و", "\u0943": "ر",
             "\u0947": "ی", "\u0948": "ی", "\u094b": "و", "\u094c": "و", "\u0949": "ا", "\u0945": "ی",
             "\u0946": "ی", "\u094a": "و", VIRAMA: "", "": ""}


def to_urdu(text: str) -> str:
    out = []
    for w in _words(text):
        if not any(c in CONS or 0x904 <= ord(c) <= 0x914 for c in w):
            out.append(w)
            continue
        sy = _syllables(_common(w))
        res = []
        for k, (cluster, vowel, signs) in enumerate(sy):
            final = k == len(sy) - 1
            if cluster is None:
                res.append(vowel)
                continue
            if not cluster:
                res.append(_UR_INIT.get(vowel, ""))
            else:
                res.append("".join(_UR_CONS.get(c, "") for c in cluster))
                m = _UR_MATRA.get(vowel, "")
                if final and vowel in ("\u0947", "\u0948"):
                    m = "ے"
                elif final and vowel == "\u093f":
                    m = "ی"
                elif final and vowel == "\u0941":
                    m = "و"
                res.append(m)
            if signs:
                res.append("ں" if final else "ن")
        out.append("".join(res))
    return "".join(out)


DRAVIDIAN = {"te", "kn", "ml", "ta"}


def convert(hindi: str, lang: str, loan=False) -> str:
    hindi = unicodedata.normalize("NFD", hindi)
    if lang in ("hi", "mr"):
        return unicodedata.normalize("NFC", hindi)
    if loan and lang in DRAVIDIAN:
        # English loan words take short e and o in South Indian scripts (సెంట్రల్).
        hindi = hindi.replace("ए", "ऎ").replace("\u0947", "\u0946").replace("ओ", "ऒ").replace("\u094b", "\u094a")
    _LOAN[0] = loan
    return {
        "bn": to_bengali,
        "as": lambda t: to_bengali(t, assamese=True),
        "gu": to_gujarati,
        "or": to_odia,
        "pa": to_gurmukhi,
        "te": to_telugu,
        "kn": to_kannada,
        "ml": to_malayalam,
        "ta": to_tamil,
        "ur": to_urdu,
    }[lang](hindi)


# --------------------------------------------------------------------------
# English -> Devanagari (phonetic, used only when no Hindi name exists)
# --------------------------------------------------------------------------

_EN_CONS = [
    ("chh", "छ"), ("ksh", "क्ष"), ("kh", "ख"), ("gh", "घ"), ("ch", "च"), ("jh", "झ"), ("th", "थ"),
    ("dh", "ध"), ("ph", "फ"), ("bh", "भ"), ("sh", "श"), ("ng", "ङ्ग"), ("k", "क"), ("g", "ग"),
    ("j", "ज"), ("t", "ट"), ("d", "द"), ("n", "न"), ("p", "प"), ("b", "ब"), ("m", "म"), ("y", "य"),
    ("r", "र"), ("l", "ल"), ("v", "व"), ("w", "व"), ("s", "स"), ("h", "ह"), ("f", "फ़"), ("z", "ज़"),
    ("q", "क"), ("x", "क्स"), ("c", "क"),
]
_EN_VOW = [
    ("aa", "आ", "\u093e"), ("ai", "ऐ", "\u0948"), ("au", "औ", "\u094c"), ("ee", "ई", "\u0940"),
    ("ii", "ई", "\u0940"), ("oo", "ऊ", "\u0942"), ("ou", "औ", "\u094c"), ("ei", "ई", "\u0940"),
    ("a", "अ", ""), ("i", "इ", "\u093f"), ("u", "उ", "\u0941"), ("e", "ए", "\u0947"), ("o", "ओ", "\u094b"),
]


def en_to_hindi(word: str) -> str:
    w = word.lower()
    out, i, prev_cons = [], 0, False
    while i < len(w):
        for key, ind, matra in _EN_VOW:
            if w.startswith(key, i):
                end = i + len(key) == len(w)
                if key == "a" and end and prev_cons:
                    matra = "\u093e"            # Patna -> पटना
                if key == "i" and end:
                    ind, matra = "ई", "\u0940"   # Bareilli -> ...ली
                out.append(matra if prev_cons else ind)
                prev_cons = False
                i += len(key)
                break
        else:
            for key, dev in _EN_CONS:
                if w.startswith(key, i):
                    nxt = w[i + len(key): i + len(key) + 1]
                    if key in ("c",) and nxt in ("e", "i"):
                        dev = "स"
                    if key in ("n", "m") and prev_cons is False and out and nxt and nxt in "kgcjtdpbs" \
                            and not w.startswith("ng", i):
                        out.append("\u0902")       # nasal before a consonant: anusvara
                        prev_cons = False
                        i += len(key)
                        break
                    if prev_cons and out:
                        # doubled letters and onsets with r/y/v form conjuncts
                        last = out[-1]
                        if dev == last or dev in ("र", "य", "व") or i - len(key) <= 1:
                            out.append(VIRAMA)
                    out.append(dev)
                    prev_cons = True
                    i += len(key)
                    break
            else:
                out.append(w[i])
                prev_cons = False
                i += 1
    return "".join(out)


# --------------------------------------------------------------------------
# Train names
# --------------------------------------------------------------------------

# Railway words, in Hindi; other languages get them through convert().
WORDS = {
    "express": "एक्सप्रेस", "exp": "एक्सप्रेस", "expr": "एक्सप्रेस", "expres": "एक्सप्रेस", "exprs": "एक्सप्रेस",
    "mail": "मेल", "superfast": "सुपरफास्ट", "sf": "सुपरफास्ट", "s/f": "सुपरफास्ट", "fast": "फास्ट",
    "passenger": "पैसेंजर", "pass": "पैसेंजर", "pas": "पैसेंजर", "passr": "पैसेंजर",
    "local": "लोकल", "loc": "लोकल", "special": "स्पेशल", "spl": "स्पेशल", "spcl": "स्पेशल",
    "janshatabdi": "जन शताब्दी", "janmabhoomi": "जन्मभूमि", "janmabhumi": "जन्मभूमि",
    "rajdhani": "राजधानी", "shatabdi": "शताब्दी", "jan": "जन", "duronto": "दुरंतो",
    "garib": "गरीब", "rath": "रथ", "humsafar": "हमसफ़र", "antyodaya": "अंत्योदय", "vande": "वंदे",
    "bharat": "भारत", "tejas": "तेजस", "intercity": "इंटरसिटी", "int": "इंटरसिटी", "sampark": "संपर्क",
    "kranti": "क्रांति", "uday": "उदय", "double": "डबल", "decker": "डेकर", "ac": "एसी",
    "weekly": "साप्ताहिक", "bi-weekly": "द्वि-साप्ताहिक", "biweekly": "द्वि-साप्ताहिक", "daily": "दैनिक",
    "memu": "मेमू", "demu": "डेमू", "emu": "ईएमयू", "dmu": "डीएमयू", "mmts": "एमएमटीएस",
    "yuva": "युवा", "sadharan": "साधारण", "link": "लिंक", "queen": "क्वीन", "toy": "टॉय", "train": "ट्रेन",
    "heritage": "हेरिटेज", "mountain": "माउंटेन", "railway": "रेलवे", "rail": "रेल", "festival": "त्योहार",
    "holiday": "हॉलिडे", "summer": "समर", "tourist": "पर्यटक", "suvidha": "सुविधा", "premium": "प्रीमियम",
    "amrit": "अमृत", "namo": "नमो", "rapid": "रैपिड", "sleeper": "स्लीपर", "chair": "चेयर", "car": "कार",
    "junction": "जंक्शन", "jn": "जंक्शन", "central": "सेंट्रल", "road": "रोड", "city": "सिटी",
    "cantt": "कैंट", "cantonment": "कैंटोनमेंट", "terminus": "टर्मिनस", "terminal": "टर्मिनल",
    "town": "टाउन", "nagar": "नगर", "new": "न्यू", "old": "ओल्ड", "halt": "हॉल्ट", "east": "पूर्व",
    "west": "पश्चिम", "north": "उत्तर", "south": "दक्षिण", "port": "पोर्ट", "harbour": "हार्बर",
    "and": "और", "via": "वाया", "ladies": "महिला", "only": "केवल", "jcn": "जंक्शन", "jct": "जंक्शन",
    # Big cities that appear in train names on their own.
    "mumbai": "मुंबई", "delhi": "दिल्ली", "kolkata": "कोलकाता", "chennai": "चेन्नई",
    "bengaluru": "बेंगलुरु", "bangalore": "बेंगलुरु", "hyderabad": "हैदराबाद", "pune": "पुणे",
    "ahmedabad": "अहमदाबाद", "lucknow": "लखनऊ", "jaipur": "जयपुर", "patna": "पटना",
    "howrah": "हावड़ा", "varanasi": "वाराणसी", "amritsar": "अमृतसर", "bhopal": "भोपाल",
    "indore": "इंदौर", "nagpur": "नागपुर", "kanpur": "कानपुर", "agra": "आगरा", "guwahati": "गुवाहाटी",
    "bhubaneswar": "भुवनेश्वर", "puri": "पुरी", "goa": "गोवा", "kerala": "केरल", "karnataka": "कर्नाटक",
    "tamil": "तमिल", "nadu": "नाडु", "andhra": "आंध्र", "pradesh": "प्रदेश", "telangana": "तेलंगाना",
    "gujarat": "गुजरात", "rajasthan": "राजस्थान", "punjab": "पंजाब", "bihar": "बिहार", "bengal": "बंगाल",
    "odisha": "ओडिशा", "assam": "असम", "jammu": "जम्मू", "tawi": "तवी", "kashmir": "कश्मीर",
    "himachal": "हिमाचल", "uttar": "उत्तर", "madhya": "मध्य", "ganga": "गंगा", "yamuna": "यमुना",
    "kaveri": "कावेरी", "godavari": "गोदावरी", "narmada": "नर्मदा", "sabarmati": "साबरमती",
    "trivandrum": "त्रिवेंद्रम", "thiruvananthapuram": "तिरुवनंतपुरम", "mangalore": "मंगलौर",
    "mysore": "मैसूर", "mysuru": "मैसूरु", "secunderabad": "सिकंदराबाद", "visakhapatnam": "विशाखापत्तनम",
    "vijayawada": "विजयवाड़ा", "tirupati": "तिरुपति", "madurai": "मदुरै", "coimbatore": "कोयंबटूर",
    "ernakulam": "एर्नाकुलम", "kochuveli": "कोचुवेली", "dehradun": "देहरादून", "haridwar": "हरिद्वार",
    "rishikesh": "ऋषिकेश", "ajmer": "अजमेर", "jodhpur": "जोधपुर", "udaipur": "उदयपुर",
    "bikaner": "बीकानेर", "gwalior": "ग्वालियर", "jabalpur": "जबलपुर", "raipur": "रायपुर",
    "ranchi": "रांची", "dhanbad": "धनबाद", "gorakhpur": "गोरखपुर", "prayagraj": "प्रयागराज",
    "allahabad": "इलाहाबाद", "ayodhya": "अयोध्या", "darbhanga": "दरभंगा", "muzaffarpur": "मुजफ्फरपुर",
    "siliguri": "सिलीगुड़ी", "darjeeling": "दार्जिलिंग", "shimla": "शिमला", "kalka": "कालका",
    "ooty": "ऊटी", "nilgiri": "नीलगिरि", "matheran": "माथेरान", "chandigarh": "चंडीगढ़",
    "kota": "कोटा", "surat": "सूरत", "vadodara": "वडोदरा", "rajkot": "राजकोट", "okha": "ओखा",
    "dwarka": "द्वारका", "somnath": "सोमनाथ", "nanded": "नांदेड़", "shirdi": "शिरडी", "nashik": "नासिक",
    "aurangabad": "औरंगाबाद", "kolhapur": "कोल्हापुर", "solapur": "सोलापुर", "hubli": "हुबली",
    "belgaum": "बेलगाम", "karwar": "कारवार", "madgaon": "मडगांव", "sealdah": "सियालदह",
    "asansol": "आसनसोल", "kharagpur": "खड़गपुर", "tatanagar": "टाटानगर", "rourkela": "राउरकेला",
    "sambalpur": "संबलपुर", "jammutawi": "जम्मूतवी", "katra": "कटरा", "udhampur": "उधमपुर",
    "firozpur": "फिरोजपुर", "ludhiana": "लुधियाना", "jalandhar": "जालंधर", "ambala": "अंबाला",
    "bathinda": "बठिंडा", "hisar": "हिसार", "rewari": "रेवाड़ी", "meerut": "मेरठ", "moradabad": "मुरादाबाद",
    "bareilly": "बरेली", "jhansi": "झांसी", "itarsi": "इटारसी", "bilaspur": "बिलासपुर", "durg": "दुर्ग",
    "korba": "कोरबा", "barauni": "बरौनी", "saharsa": "सहरसा", "purnia": "पूर्णिया", "katihar": "कटिहार",
    "jaynagar": "जयनगर", "raxaul": "रक्सौल", "dibrugarh": "डिब्रूगढ़", "silchar": "सिलचर",
    "agartala": "अगरतला", "kamakhya": "कामाख्या", "kanyakumari": "कन्याकुमारी", "rameswaram": "रामेश्वरम",
    "thanjavur": "तंजावुर", "tiruchchirappalli": "तिरुचिरापल्ली", "trichy": "त्रिची",
    "puducherry": "पुडुचेरी", "pondicherry": "पांडिचेरी", "salem": "सेलम", "erode": "ईरोड",
    "palakkad": "पालक्काड", "kozhikode": "कोझिकोड", "kannur": "कन्नूर", "kollam": "कोल्लम",
    "alappuzha": "अलप्पुझा", "kochi": "कोच्चि", "cochin": "कोचीन", "guruvayur": "गुरुवायूर",
    "kacheguda": "काचीगुडा", "lingampalli": "लिंगमपल्ली", "warangal": "वारंगल", "guntur": "गुंटूर",
    "nellore": "नेल्लोर", "kurnool": "कुर्नूल", "anantapur": "अनंतपुर", "dadar": "दादर",
    "bandra": "बांद्रा", "borivali": "बोरीवली", "thane": "ठाणे", "kalyan": "कल्याण", "panvel": "पनवेल",
    "lokmanya": "लोकमान्य", "tilak": "तिलक", "chhatrapati": "छत्रपति", "shivaji": "शिवाजी",
    "maharaj": "महाराज", "hazrat": "हज़रत", "nizamuddin": "निज़ामुद्दीन", "anand": "आनंद", "vihar": "विहार",
    "sarai": "सराय", "rohilla": "रोहिल्ला", "ghaziabad": "गाज़ियाबाद", "gaya": "गया",
}

# English words, spelled as loans; everything else in WORDS is an Indian word.
LOAN = {"express", "exp", "expr", "expres", "exprs", "mail", "superfast", "sf", "s/f", "fast", "passenger",
        "pass", "pas", "passr", "local", "loc", "special", "spl", "spcl", "intercity", "int", "double", "decker",
        "ac", "memu", "demu", "emu", "dmu", "mmts", "link", "queen", "toy", "train", "heritage", "mountain",
        "railway", "rail", "holiday", "summer", "premium", "rapid", "sleeper", "chair", "car", "junction", "jn",
        "central", "road", "city", "cantt", "cantonment", "terminus", "terminal", "town", "new", "old", "halt",
        "port", "harbour", "jcn", "jct", "via"}

# Prefixes that a 12-letter cut leaves at the end of old train names.
_CUT = ["express", "passenger", "local", "superfast", "special", "memu", "demu", "weekly",
        "intercity", "mail", "fast"]


def build_station_names(stations, labels, alias_of):
    """Return {lang: {code: name}} and the English->Hindi phrase table."""
    hi_labels = labels["hi"]
    names = {lang: {} for lang in LANGS}
    for code, en in stations:
        hi = clean_label("hi", hi_labels.get(code) or hi_labels.get(alias_of.get(code, ""), ""))
        if hi is None:
            words = [w.lower().rstrip(".") for w in en.split()]
            parts = [(WORDS.get(w) or en_to_hindi(w), w in LOAN) for w in words]
        else:
            parts = [(hi, False)]
        for lang in LANGS:
            native = labels[lang].get(code) or labels[lang].get(alias_of.get(code, ""), "")
            native = clean_label(lang, native) if native else None
            names[lang][code] = native or " ".join(convert(p, lang, loan=l) for p, l in parts)
    return names


def build_train_names(trains, station_en, station_hi, lang_station):
    """Return {lang: {number: name}} built word by word."""
    phrase = {}  # lowercased English phrase -> station code
    for code, en in station_en.items():
        phrase.setdefault(en.lower(), code)
    max_len = 5
    out = {lang: {} for lang in LANGS}
    # "Howrah" in a train name is the station "Howrah Junction": reuse its
    # name in each language, without the word for junction.
    city_station = {}
    for code, en in station_en.items():
        w = en.split()
        if len(w) == 2 and w[1].lower().rstrip(".") in ("junction", "jn", "central", "city", "cantt", "terminus"):
            city_station.setdefault(w[0].lower(), code)

    def city_name(code, lang):
        name = lang_station[lang][code]
        parts = name.split()
        if len(parts) > 3:  # long official names read badly inside a train name
            return None
        return " ".join(parts[:-1]) if len(parts) > 1 else name

    for number, en, ttype in trains:
        tokens = re.findall(r"[A-Za-z]+(?:/[A-Za-z]+)?|\d+|[^\sA-Za-z\d]+", en)
        pieces = []  # (kind, value) kind: 'st' code, 'hi' hindi word, 'raw' text
        k = 0
        while k < len(tokens):
            tok = tokens[k]
            if not re.match(r"[A-Za-z]", tok):
                pieces.append(("raw", tok))
                k += 1
                continue
            # longest run of words that is a station name
            matched = False
            for n in range(max_len, 0, -1):
                words = tokens[k: k + n]
                if len(words) < n or not all(re.match(r"[A-Za-z]", w) for w in words):
                    continue
                key = " ".join(words).lower()
                if key in phrase and (n > 1 or key not in WORDS):
                    pieces.append(("st", phrase[key]))
                    k += n
                    matched = True
                    break
            if matched:
                continue
            low = tok.lower()
            is_last = k == len(tokens) - 1
            if low in city_station and low not in LOAN:
                pieces.append(("city", city_station[low]))
            elif low in WORDS:
                pieces.append(("loan" if low in LOAN else "hi", WORDS[low]))
            elif tok.isupper() and tok in station_hi and len(tok) >= 2:
                pieces.append(("st", tok))                       # station code: "PNBE"
            elif is_last and tok.isupper() and len(en) >= 11 and any(c.startswith(low) for c in _CUT):
                cands = [c for c in _CUT if c.startswith(low)]
                pick = next((c for c in cands if c.startswith(ttype.lower()[:3])), cands[0])
                pieces.append(("loan", WORDS[pick]))
            elif len(tok) >= 4 and re.search(r"[aeiouAEIOU]", tok):
                pieces.append(("hi", en_to_hindi(tok)))
            else:
                pieces.append(("raw", tok))
            k += 1

        for lang in LANGS:
            res = []
            for kind, v in pieces:
                if kind == "st":
                    res.append(lang_station[lang][v])
                elif kind == "city":
                    city = city_name(v, lang)
                    if city is None:
                        en_word = station_en[v].split()[0].lower()
                        hi = WORDS.get(en_word) or en_to_hindi(en_word)
                        city = convert(hi, lang)
                    res.append(city)
                elif kind in ("hi", "loan"):
                    res.append(convert(v, lang, loan=kind == "loan"))
                else:
                    res.append(v)
            s = ""
            for k2, part in enumerate(res):
                prev = pieces[k2 - 1] if k2 else None
                if k2 and not (pieces[k2][0] == "raw" and not pieces[k2][1].isalnum() and pieces[k2][1] not in "-&") \
                        and not (prev and prev[0] == "raw" and prev[1] in "(/"):
                    s += " "
                s += part
            out[lang][number] = re.sub(r"\s+", " ", s).strip()
    return out


def main() -> None:
    data = json.loads((DATA / "trains.json").read_text(encoding="utf-8"))
    overlay = json.loads((DATA / "overlay.json").read_text(encoding="utf-8"))
    labels = json.loads(LABELS.read_text(encoding="utf-8"))["labels"]

    st_extra = overlay.get("stations", {})
    stations = [(c, (st_extra.get(c) or {}).get("name") or n) for c, n in data["stations"]]
    alias_of = {}
    for new, old in overlay.get("aliases", {}).items():
        alias_of[old] = new
        alias_of[new] = old

    st_names = build_station_names(stations, labels, alias_of)
    station_en = dict(stations)
    tr_extra = overlay.get("trains", {})
    trains = [(t[0], (tr_extra.get(t[0]) or {}).get("name") or t[1], t[2]) for t in data["trains"]]
    tr_names = build_train_names(trains, station_en, st_names["hi"], st_names)

    OUT.mkdir(parents=True, exist_ok=True)
    for lang in LANGS:
        doc = {"s": st_names[lang], "t": tr_names[lang]}
        (OUT / f"{lang}.json").write_text(json.dumps(doc, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
        size = (OUT / f"{lang}.json").stat().st_size
        native = sum(1 for c, _ in stations if labels[lang].get(c))
        print(f"{lang}: {len(st_names[lang])} stations ({native} native labels), "
              f"{len(tr_names[lang])} trains, {size // 1024} KB")


if __name__ == "__main__":
    main()
