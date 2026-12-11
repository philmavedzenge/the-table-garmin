"""Build the sermon catalog JSON files the watch app reads.

Fetches each year's English audio list from branham.org's search endpoint
and writes small JSON files:

  out/years.json            {"ps": 30, "years": [{"y": "65", "n": 53, "p": 2}, ...]}
  out/65-1.json, 65-2.json  {"s": [...]} pages of up to PAGE_SIZE sermons
  out/hashes.txt            every audio hash, one per line (the relay's allowlist)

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


def main(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    for name in os.listdir(out_dir):  # drop pages left over from a bigger year
        if re.fullmatch(r"(\d{2}-\d+|years)\.json|hashes\.txt", name):
            os.remove(os.path.join(out_dir, name))
    years = []
    hashes = []
    total = 0
    for yy in reversed(YEARS):  # newest first, as the watch lists them
        sermons = parse(fetch_year(yy))
        sermons.sort(key=lambda s: s["c"])
        pages = [sermons[i:i + PAGE_SIZE] for i in range(0, len(sermons), PAGE_SIZE)]
        for n, page in enumerate(pages, 1):
            with open(os.path.join(out_dir, f"{yy}-{n}.json"), "w", encoding="utf-8") as f:
                json.dump({"s": page}, f, ensure_ascii=False, separators=(",", ":"))
        if sermons:
            years.append({"y": yy, "n": len(sermons), "p": len(pages)})
        total += len(sermons)
        hashes.extend(s["h"] for s in sermons)
        print(f"19{yy}: {len(sermons)} sermons, {len(pages)} pages")
        time.sleep(1)  # be gentle with branham.org
    if total < 1000:
        sys.exit(f"Only {total} sermons parsed; page layout may have changed. Not publishing.")
    with open(os.path.join(out_dir, "hashes.txt"), "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(hashes) + "\n")
    with open(os.path.join(out_dir, "years.json"), "w", encoding="utf-8") as f:
        json.dump({"ps": PAGE_SIZE, "years": years}, f, separators=(",", ":"))
    print(f"Total: {total}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "out")
