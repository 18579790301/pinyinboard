#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""清理 dict.tsv 里的「多音字瞎猜」污染：

现象：zhu 下面跑出「之」，zhou'fu 下面跑出「祝福」，de 下面跑出「登」「底」。
原因：build_dict.py 会给单字最多 4 个读音、给词最多 2 组读音变体（降权复制），
      这些生僻读音在真实语言里根本没人这么读，却会在候选里排到前面。

规则：
  1. 单字：只保留「首读音」+「在真实词语里被验证过的读音」
     （验证源 = phrase_pinyin.txt 的多字词逐字读音，如 银行 → 行=hang）
  2. 多字词：phrase_pinyin 里有标准读音的，只认那一个键；
     没有的，只保留词频最高的那个键（扔掉降权复制的变体）
不改词频、不改其他行，只做删除，行序总体保持（按 key 重排）。
"""
import os, sys
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
TSV = os.path.join(ROOT, 'Keyboard/Resources/dict.tsv')
OUT = TSV + '.tmp'

TONE = {
    'ā':'a','á':'a','ǎ':'a','à':'a','ē':'e','é':'e','ě':'e','è':'e',
    'ī':'i','í':'i','ǐ':'i','ì':'i','ō':'o','ó':'o','ǒ':'o','ò':'o',
    'ū':'u','ú':'u','ǔ':'u','ù':'u','ǖ':'v','ǘ':'v','ǚ':'v','ǜ':'v','ü':'v',
    'ń':'n','ň':'n','ǹ':'n','ḿ':'m','ê':'e',
}

def norm(s):
    s = s.strip().lower().replace('u:', 'v')
    out = []
    for ch in s:
        if ch in TONE:
            out.append(TONE[ch])
        elif 'a' <= ch <= 'z':
            out.append(ch)
    return ''.join(out)

# 单字读音（顺序 = 常见度）
readings = {}
with open(os.path.join(HERE, 'char_pinyin.txt'), encoding='utf-8') as f:
    import re
    for line in f:
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        m = re.match(r'^U\+([0-9A-Fa-f]{4,6}):\s*(.*?)\s*(?:#.*)?$', line)
        if not m:
            continue
        ch = chr(int(m.group(1), 16))
        syls = [norm(p) for p in m.group(2).split(',')]
        syls = [s for s in syls if s]
        if syls:
            readings[ch] = syls

# 词语标准读音 + 逐字验证表
phrase_py = {}
attested = set()
with open(os.path.join(HERE, 'phrase_pinyin.txt'), encoding='utf-8') as f:
    for line in f:
        line = line.strip()
        if not line or line.startswith('#') or ':' not in line:
            continue
        w, py = line.split(':', 1)
        w = w.strip()
        py = py.split('#')[0].strip()
        syls = [norm(p) for p in py.split()]
        if any(not s for s in syls) or len(syls) != len(w) or len(w) < 2:
            continue
        phrase_py[w] = syls
        for i, ch in enumerate(w):
            attested.add((ch, syls[i]))
print('短语拼音:', len(phrase_py), '逐字验证:', len(attested))

rows = []
with open(TSV, encoding='utf-8') as f:
    for line in f:
        parts = line.rstrip('\n').split('\t')
        if len(parts) != 3:
            continue
        key, word, fr = parts[0], parts[1], int(parts[2])
        rows.append((key, word, fr))

drop = defaultdict(int)
keep_first = {}   # word -> 已保留的最高频行（多字词用）

# 多字词先决定每个词只留哪个键
best_key = {}
for key, word, fr in rows:
    if len(word) == 1:
        continue
    std = phrase_py.get(word)
    if std is not None:
        best_key[word] = "'".join(std)
    else:
        cur = best_key.get(word)
        if cur is None or fr > keep_first.get(word, -1):
            best_key[word] = key
            keep_first[word] = fr

out = []
for key, word, fr in rows:
    if len(word) == 1:
        prim = (readings.get(word) or [None])[0]
        if key == prim or (word, key) in attested:
            out.append((key, word, fr))
        else:
            drop['单字生僻读音'] += 1
    else:
        if key == best_key.get(word):
            out.append((key, word, fr))
        else:
            drop['词语重音变体'] += 1

out.sort(key=lambda r: (r[0], -r[2]))
with open(OUT, 'w', encoding='utf-8') as f:
    for key, word, fr in out:
        f.write('%s\t%s\t%d\n' % (key, word, fr))
print('保留', len(out), '行；删除：', dict(drop))
os.replace(OUT, TSV)
print('已写回', TSV)
