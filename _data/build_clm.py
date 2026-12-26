import struct, math, re, collections, sys
text = open("corpus_all.txt", encoding="utf-8").read()
text = re.sub(r"[^\u4e00-\u9fff]", "\n", text)
seg = text.split("\n")
uni = collections.Counter()
total_chars = 1
bi = collections.defaultdict(collections.Counter)
for s in seg:
    for c in s: uni[c] += 1
    for a, b in zip(s, s[1:]): bi[a][b] += 1
total_chars = sum(uni.values())
TOP = 64
rows = []
for a, cnt in bi.items():
    total = sum(cnt.values())
    if total < 5: continue
    items = cnt.most_common(TOP)
    row = []
    for b, c in items:
        p_cond = c / total
        p_b = uni[b] / total_chars
        # 只惩罚「比随便接还冷门」的组合；常见首字（的/了/是）不会被自身的熵压死
        pmi = math.log10(p_cond / p_b)
        # 取「条件概率」和「关联度」里较宽松的那个：常见字（的/了/是）不会被自身高熵压死，
        # 真冷门的组合仍然会被扣分
        raw = max(math.log10(p_cond), pmi)
        q = int(round(max(-1.8, min(0.0, raw)) * 30))
        row.append((ord(b), q))
    rows.append((ord(a), row))
rows.sort(key=lambda r: r[0])
with open("clm.bin", "wb") as f:
    f.write(b"PBCL"); f.write(struct.pack("<B", 1)); f.write(struct.pack("<I", len(rows)))
    for a, items in rows:
        f.write(struct.pack("<IB", a, len(items)))
        for b, q in items:
            f.write(struct.pack("<Ib", b, q))
import os
print("rows", len(rows), "bytes", os.path.getsize("clm.bin"), file=sys.stderr)
