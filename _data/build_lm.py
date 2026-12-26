import struct, math, collections, re, sys

TEXT = open("corpus_c4.txt", encoding="utf-8").read()
# 只留汉字，标点当句子边界
CJK = re.compile(r"[^\u4e00-\u9fff]+")
sentences = [s for s in CJK.split(TEXT) if len(s) >= 2]
print("sentences", len(sentences), file=sys.stderr)

uni = collections.Counter()
bi = collections.defaultdict(collections.Counter)
for s in sentences:
    for c in s:
        uni[c] += 1
    for a, b in zip(s, s[1:]):
        bi[a][b] += 1

TOP = 32
MIN_ROW = 20
records = []
for prev, cnt in bi.items():
    total = sum(cnt.values())
    if total < MIN_ROW:
        continue
    items = cnt.most_common(TOP)
    row = []
    for nxt, c in items:
        p = c / total
        q = int(round(math.log10(p) * 30))
        q = max(-127, min(0, q))
        row.append((nxt, q))
    records.append((ord(prev), row))

records.sort(key=lambda r: r[0])
print("records", len(records), file=sys.stderr)

with open("lm.bin", "wb") as f:
    f.write(b"PBLM")
    f.write(struct.pack("<B", 1))
    f.write(struct.pack("<I", len(records)))
    for prev, row in records:
        f.write(struct.pack("<IB", prev, len(row)))
        for nxt, q in row:
            f.write(struct.pack("<Ib", ord(nxt), q))

import os
print("bytes", os.path.getsize("lm.bin"), file=sys.stderr)
