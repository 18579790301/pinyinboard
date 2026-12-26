import struct, math, re, collections, sys, jieba

# 1) 词库：词 -> 行号（同一词多条拼音时取词频最高的那条）
word2line = {}
with open("dict.tsv", encoding="utf-8") as f:
    for i, line in enumerate(f):
        parts = line.rstrip("\n").split("\t")
        if len(parts) < 3: continue
        w, fr = parts[1], int(parts[2])
        old = word2line.get(w)
        if old is None or fr > old[1]:
            word2line[w] = (i, fr)
line2word = {v[0]: k for k, v in word2line.items()}
print("dict words", len(word2line), file=sys.stderr)

# 2) 语料分词 -> 连续词对
text = open("corpus_all.txt", encoding="utf-8").read()
sents = [s for s in re.split(r"[^\u4e00-\u9fff]+", text) if s]
bigram = collections.Counter()
uni = collections.Counter()
for s in sents:
    ids = []
    for tok in jieba.cut(s):
        hit = word2line.get(tok)
        if hit: ids.append(hit[0])
    for a in ids: uni[a] += 1
    for a, b in zip(ids, ids[1:]):
        bigram[(a, b)] += 1
print("pairs", len(bigram), "uni", len(uni), file=sys.stderr)

# 3) 按前词归并，取条件概率最高的一批
rows = collections.defaultdict(collections.Counter)
for (a, b), c in bigram.items():
    if c >= 2:
        rows[a][b] += c

TOP = 16
MIN_ROW = 5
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
