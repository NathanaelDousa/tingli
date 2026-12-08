"""Turns the downloaded dictionary data in data/raw into compact files in
data/app that the app loads. Run: python3 -I scripts/build_data.py <project dir>"""
import json, re, sys, os, unicodedata

root = sys.argv[1]
raw = os.path.join(root, "data", "raw")
out = os.path.join(root, "data", "app")
os.makedirs(out, exist_ok=True)

TONES = {"a": "āáǎà", "e": "ēéěè", "i": "īíǐì", "o": "ōóǒò", "u": "ūúǔù", "ü": "ǖǘǚǜ"}

def mark(syllable):
    """'hao3' -> 'hǎo', 'lu:4' -> 'lǜ'. Leaves non-pinyin tokens alone."""
    m = re.fullmatch(r"([A-Za-z:]+)([1-5])", syllable)
    if not m:
        return syllable.replace("u:", "ü")
    body, tone = m.group(1).replace("u:", "ü").replace("U:", "Ü"), int(m.group(2))
    if tone == 5:
        return body
    lower = body.lower()
    # Tone mark placement: a/e first, then the o of 'ou', else the last vowel.
    if "a" in lower: i = lower.index("a")
    elif "e" in lower: i = lower.index("e")
    elif "ou" in lower: i = lower.index("o")
    else:
        i = max(lower.rfind(v) for v in "iouü")
        if i < 0:  # syllables without a vowel, like "m2" or "ng4"
            return body
    v = lower[i]
    marked = TONES[v][tone - 1]
    if body[i].isupper():
        marked = marked.upper()
    return body[:i] + marked + body[i + 1:]

# CC-CEDICT -> simplified \t traditional \t pinyin \t definitions
count = 0
with open(os.path.join(raw, "cedict_ts.u8"), encoding="utf-8") as f, \
     open(os.path.join(out, "cedict.tsv"), "w", encoding="utf-8") as o:
    for line in f:
        if line.startswith("#"):
            continue
        m = re.match(r"(\S+) (\S+) \[([^\]]*)\] /(.*)/\s*$", line)
        if not m:
            continue
        trad, simp, pin, defs = m.groups()
        pin = " ".join(mark(s) for s in pin.split())
        defs = " / ".join(d for d in defs.split("/") if d)
        o.write(f"{simp}\t{trad}\t{pin}\t{defs}\n")
        count += 1
print("cedict entries", count)

# HSK levels: new HSK 3.0 ("n", 7 = levels 7-9) with the old HSK 2.0 ("o") as fallback.
with open(os.path.join(raw, "hsk.json"), encoding="utf-8") as f:
    words = json.load(f)
with open(os.path.join(out, "hsk.tsv"), "w", encoding="utf-8") as o:
    for w in words:
        levels = w.get("l", [])
        new = [int(l[1:]) for l in levels if l.startswith("n")]
        old = [int(l[1:]) for l in levels if l.startswith("o")]
        level = min(new) if new else (min(old) if old else 0)
        o.write(f"{w['s']}\t{level}\t{w.get('q', 0)}\n")
print("hsk words", len(words))

# Character breakdowns (Make Me a Hanzi dictionary.txt)
n = 0
with open(os.path.join(raw, "mmah_dictionary.txt"), encoding="utf-8") as f, \
     open(os.path.join(out, "chars.tsv"), "w", encoding="utf-8") as o:
    for line in f:
        d = json.loads(line)
        ety = d.get("etymology") or {}
        hint = (ety.get("hint") or "").replace("\t", " ")
        kind = ety.get("type") or ""
        fields = [d["character"], d.get("decomposition", ""), d.get("radical", ""),
                  (d.get("definition") or "").replace("\t", " "), kind, hint]
        o.write("\t".join(fields) + "\n")
        n += 1
print("characters", n)

# Stroke outlines (Make Me a Hanzi graphics.txt), medians dropped.
n = 0
with open(os.path.join(raw, "mmah_graphics.txt"), encoding="utf-8") as f, \
     open(os.path.join(out, "strokes.tsv"), "w", encoding="utf-8") as o:
    for line in f:
        d = json.loads(line)
        o.write(d["character"] + "\t" + "|".join(d["strokes"]) + "\n")
        n += 1
print("stroke sets", n)
