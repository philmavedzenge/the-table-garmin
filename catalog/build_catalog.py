"""Build the sermon catalog JSON files the watch app reads.

Fetches each year's English audio list from branham.org's search endpoint
and writes small JSON files, grouped three ways:

  out/years.json     {"groups": [{"k": "65", "label": "1965", "n": 53, "p": 2}, ...]}
  out/letters.json   same, k = first letter of the title ignoring The/A/An
  out/lengths.json   same, k = start of a length band in minutes
  out/<prefix><k>-<page>.json  {"s": [...]} pages of up to PAGE_SIZE sermons,
                     prefix "" for years (65-1.json), "L-" letters, "M-" lengths
  out/hashes.txt     every audio hash, one per line (the relay's allowlist)

Each sermon: {"c": code, "t": title, "p": place, "m": minutes, "h": hash}
The audio URL is https://d21kl6o5a7faj0.cloudfront.net/repo/ + h[0:3] + "/" + h + ".m4a"
(the watch builds it the same way in Library.audioUrl).

Standard library only, so it runs in a bare GitHub Action.
"""
import html
import json
import os
import re
import sys
import time
import urllib.request

ENDPOINT = "https://branham.org/branham/messageaudio.aspx/wmSearchByYear"
# Same layout as relay/worker.js PATH_RE and Library.audioUrl on the watch.
AUDIO_RE = re.compile(r"https://d21kl6o5a7faj0\.cloudfront\.net/repo/([0-9a-f]{3})/([0-9a-f]{128})\.m4a")
YEARS = [f"{y:02d}" for y in range(47, 66)]
PAGE_SIZE = 30

ENTRY_RE = re.compile(
    r'<div class="messagebox">.*?<span class="prodtexttitle">(?P<title>.*?)</span>'
    r'.*?<div class="prodtext2">(?P<place>.*?)</div>'
    r'.*?<div class="prodtext2">(?P<mins>.*?)</div>'
    r'(?P<rest>.*?)<div style="clear:both">',
    re.S,
)
CODE_RE = re.compile(r'<div class="prodtext">\s*([0-9]{2}-[0-9]{4}[A-Z]*)\s*</div>')


def fetch_year(yy):
    body = json.dumps({"formVars": [{"name": "year", "value": yy + "-"}]}).encode()
    req = urllib.request.Request(
        ENDPOINT,
        data=body,
        headers={"Content-Type": "application/json", "User-Agent": "sermon-catalog/1.0"},
    )
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)["d"][0]


def clean(s):
    return html.unescape(re.sub(r"<[^>]+>", "", s)).strip()


def parse(block_html):
    sermons = []
    # Split into one chunk per sermon so a missing field can't bleed into the next.
    for chunk in block_html.split('<div class="messagebox">')[1:]:
        chunk = '<div class="messagebox">' + chunk
        code = CODE_RE.search(chunk)
        m = ENTRY_RE.search(chunk + '<div style="clear:both">')
        audio = AUDIO_RE.search(chunk)
        if not (code and m and audio):
            continue  # no audio (or unparseable): nothing to download
        if audio.group(2)[:3] != audio.group(1):
            continue
        mins = re.search(r"\d+", clean(m.group("mins")))
        sermons.append({
            "c": code.group(1),
            "t": clean(m.group("title")),
            "p": clean(m.group("place")),
            "m": int(mins.group()) if mins else 0,
            "h": audio.group(2),
        })
    return sermons


# Length bands (minutes, inclusive): sized so no list is too long for the watch.
BANDS = [(0, 29), (30, 49), (50, 59), (60, 69), (70, 79), (80, 89), (90, 99),
         (100, 109), (110, 119), (120, 129), (130, 139), (140, 9999)]
OUTPUT_RE = re.compile(r"((L-[A-Z]|M-\d+|\d{2})-\d+|years|letters|lengths)\.json|hashes\.txt")


def sort_title(title):
    return re.sub(r"^(the|a|an)\s+", "", title, flags=re.I)


def band_label(lo, hi):
    if lo == 0:
        return f"Under {hi + 1} min"
    if hi >= 9999:
        return f"{lo}+ min"
    return f"{lo}–{hi} min"


def write_groups(out_dir, index_name, prefix, groups):
    """groups: list of (key, label, sermons) in display order."""
    index = []
    for key, label, sermons in groups:
        if not sermons:
            continue
        pages = [sermons[i:i + PAGE_SIZE] for i in range(0, len(sermons), PAGE_SIZE)]
        for n, page in enumerate(pages, 1):
            with open(os.path.join(out_dir, f"{prefix}{key}-{n}.json"), "w", encoding="utf-8") as f:
                json.dump({"s": page}, f, ensure_ascii=False, separators=(",", ":"))
        index.append({"k": key, "label": label, "n": len(sermons), "p": len(pages)})
    with open(os.path.join(out_dir, index_name), "w", encoding="utf-8") as f:
        json.dump({"groups": index}, f, ensure_ascii=False, separators=(",", ":"))


def main(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    for name in os.listdir(out_dir):  # drop files left over from an earlier run
        if OUTPUT_RE.fullmatch(name):
            os.remove(os.path.join(out_dir, name))
    by_year = []
    everything = []
    for yy in reversed(YEARS):  # newest first, as the watch lists them
        sermons = parse(fetch_year(yy))
        sermons.sort(key=lambda s: s["c"])
        by_year.append((yy, "19" + yy, sermons))
        everything.extend(sermons)
        print(f"19{yy}: {len(sermons)} sermons")
        time.sleep(1)  # be gentle with branham.org
    if len(everything) < 1000:
        sys.exit(f"Only {len(everything)} sermons parsed; page layout may have changed. Not publishing.")

    write_groups(out_dir, "years.json", "", by_year)

    by_title = sorted(everything, key=lambda s: (sort_title(s["t"]).lower(), s["c"]))
    letters = {}
    for s in by_title:
        letter = sort_title(s["t"])[:1].upper()
        if "A" <= letter <= "Z":
            letters.setdefault(letter, []).append(s)
    write_groups(out_dir, "letters.json", "L-", [(k, k, letters[k]) for k in sorted(letters)])

    by_length = sorted(everything, key=lambda s: (s["m"], s["c"]))
    write_groups(out_dir, "lengths.json", "M-", [
        (str(lo), band_label(lo, hi), [s for s in by_length if lo <= s["m"] <= hi])
        for lo, hi in BANDS
    ])

    with open(os.path.join(out_dir, "hashes.txt"), "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(s["h"] for s in everything) + "\n")
    print(f"Total: {len(everything)}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "out")
