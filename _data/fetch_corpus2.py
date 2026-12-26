import json, time, urllib.request, sys

BASE = "https://datasets-server.huggingface.co/rows?dataset=shjwudp%2Fchinese-c4&config=default&split=train"
out = []
want = 12000
step = 100
off = 4000
while off < want:
    url = f"{BASE}&offset={off}&length={step}"
    for attempt in range(3):
        try:
            with urllib.request.urlopen(url, timeout=60) as r:
                d = json.load(r)
            break
        except Exception as e:
            print("retry", off, e, file=sys.stderr); time.sleep(2)
    else:
        break
    rows = d.get("rows", [])
    if not rows: break
    for r in rows:
        t = r["row"].get("text") or ""
        if t: out.append(t)
    off += step
    if off % 500 == 0: print("fetched", off, file=sys.stderr)
with open("corpus_c4b.txt", "w", encoding="utf-8") as f:
    f.write("\n".join(out))
print("pages", len(out), file=sys.stderr)
