import struct, math, re, collections, sys

# 词库
word2line = {}
line2word = {}
maxlen = 1
with open("dict.tsv", encoding="utf-8") as f:
    for i, line in enumerate(f):
        parts = line.rstrip("\n").split("\t")
        if len(parts) < 3: continue
        w, fr = parts[1], int(parts[2])
        old = word2line.get(w)
        if old is None or fr > old[1]:
            word2line[w] = (i, fr)
        if len(w) > maxlen: maxlen = len(w)
print("dict", len(word2line), "maxlen", maxlen, file=sys.stderr)

MAXW = 6
text = open("corpus_all.txt", encoding="utf-8").read()
sents = [s for s in re.split(r"[^\u4e00-\u9fff]+", text) if s]

bigram = collections.Counter()
for s in sents:
    ids = []
    i, n = 0, len(s)
    while i < n:
        hit = None
        for L in range(min(MAXW, n - i), 0, -1):
            w = s[i:i+L]
            v = word2line.get(w)
            if v is not None:
                hit = v[0]; i += L; break
        if hit is None:
            i += 1
            continue
        ids.append(hit)
    for a, b in zip(ids, ids[1:]):
        bigram[(a, b)] += 1
print("pairs", len(bigram), file=sys.stderr)

rows = collections.defaultdict(collections.Counter)
for (a, b), c in bigram.items():
    if c >= 2:
        rows[a][b] += c

TOP = 24
MIN_ROW = 3
out = []
for a, cnt in rows.items():
    total = sum(cnt.values())
    if total < MIN_ROW: continue
    out.append((a, [(b, c / total) for b, c in cnt.most_common(TOP)]))
out.sort(key=lambda r: r[0])
print("rows", len(out), file=sys.stderr)

with open("wlm.bin", "wb") as f:
    f.write(b"PBLW"); f.write(struct.pack("<B", 1)); f.write(struct.pack("<I", len(out)))
    for a, items in out:
        f.write(struct.pack("<IB", a, len(items)))
        for b, p in items:
            q = max(-127, min(0, int(round(math.log10(p) * 30))))
            f.write(struct.pack("<Ib", b, q))
import os
print("bytes", os.path.getsize("wlm.bin"), file=sys.stderr)
