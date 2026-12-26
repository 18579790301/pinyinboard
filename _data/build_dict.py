#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""构建输入法词库：pinyin key -> [word, freq]

数据来源：
  char_pinyin.txt   mozillazg/pinyin-data   单字多音
  phrase_pinyin.txt mozillazg/phrase-pinyin-data 词语拼音（含变调/多音字正确读音）
  jieba_dict.txt    fxsjy/jieba            词频
"""
import re, os, sys, unicodedata
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))

TONE_MAP = {
    'ā':'a','á':'a','ǎ':'a','à':'a','a':'a',
    'ē':'e','é':'e','ě':'e','è':'e','e':'e',
    'ī':'i','í':'i','ǐ':'i','ì':'i','i':'i',
    'ō':'o','ó':'o','ǒ':'o','ò':'o','o':'o',
    'ū':'u','ú':'u','ǔ':'u','ù':'u','u':'u',
    'ǖ':'v','ǘ':'v','ǚ':'v','ǜ':'v','ü':'v','v':'v',
    'ń':'n','ň':'n','ǹ':'n','n':'n',
    'ḿ':'m','m':'m','ê':'e','ế':'e',
}

def norm_syl(s):
    s = s.strip().lower()
    s = s.replace('u:', 'v')
    out = []
    for ch in s:
        if ch in TONE_MAP:
            out.append(TONE_MAP[ch])
        elif 'a' <= ch <= 'z':
            out.append(ch)
        elif ch == "'":
            continue
        else:
            return None
    r = ''.join(out)
    # 去掉非字母残留（如 儿化 er 正常保留）
    if not r or not re.fullmatch(r"[a-z]+", r):
        return None
    return r

try:
    import opencc
    _cc = opencc.OpenCC('t2s')
except Exception:
    _cc = None

EXTRA_S2S = {'妳': '你', '裡': '里', '麽': '么', '祕': '秘', '綫': '线', '牀': '床'}

def to_simp(w):
    if _cc is not None:
        w = _cc.convert(w)
    return ''.join(EXTRA_S2S.get(c, c) for c in w)

def is_han(ch):
    return '\u4e00' <= ch <= '\u9fff' or '\u3400' <= ch <= '\u4dbf'

# ---------- 1. 单字多音 ----------
char_readings = {}   # char -> [syllable, ...] 按常见度排序
with open(os.path.join(HERE, 'char_pinyin.txt'), encoding='utf-8') as f:
    for line in f:
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        m = re.match(r'^U\+([0-9A-Fa-f]{4,6}):\s*(.*?)\s*(?:#.*)?$', line)
        if not m:
            continue
        cp = int(m.group(1), 16)
        ch = chr(cp)
        if not is_han(ch):
            continue
        syls = []
        for part in m.group(2).split(','):
            s = norm_syl(part)
            if s and s not in syls:
                syls.append(s)
        if syls:
            char_readings[ch] = syls

# ---------- 2. 词语拼音 ----------
phrase_py = {}
with open(os.path.join(HERE, 'phrase_pinyin.txt'), encoding='utf-8') as f:
    for line in f:
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        if ':' not in line:
            continue
        w, py = line.split(':', 1)
        w = w.strip()
        py = py.split('#')[0].strip()
        if not w or not all(is_han(c) for c in w):
            continue
        syls = [norm_syl(p) for p in py.split()]
        if any(s is None for s in syls):
            continue
        if len(syls) != len(w):
            continue
        phrase_py[w] = syls

def compose(word):
    """逐字拼读音（主读音），失败返回 None"""
    syls = []
    for ch in word:
        r = char_readings.get(ch)
        if not r:
            return None
        syls.append(r[0])
    return syls

def compose_variants(word, limit=2):
    """逐字拼读音，多音字再给最多两个备选读音（银行 yin'xing / yin'hang 都能打）"""
    base = []
    for ch in word:
        r = char_readings.get(ch)
        if not r:
            return []
        base.append(r[0])
    out = [tuple(base)]
    poly_pos = [i for i, c in enumerate(word) if len(char_readings.get(c) or []) > 1]
    if len(poly_pos) > 1:
        return out
    for i, ch in enumerate(word):
        if i not in poly_pos:
            continue
        reads = char_readings.get(ch) or []
        for alt in reads[1:3]:
            v = list(base)
            v[i] = alt
            t = tuple(v)
            if t not in out:
                out.append(t)
            if len(out) >= limit:
                return out
    return out

# ---------- 3. 词频 ----------
entries = {}   # word -> freq
with open(os.path.join(HERE, 'jieba_dict.txt'), encoding='utf-8') as f:
    for line in f:
        parts = line.split()
        if len(parts) < 2:
            continue
        w = parts[0]
        try:
            fr = float(parts[1])
        except ValueError:
            continue
        if not w or len(w) > 8:
            continue
        if not all(is_han(c) for c in w):
            continue
        entries[w] = max(entries.get(w, 0.0), fr)

_simp = {}
for _w, _f in entries.items():
    _s = to_simp(_w)
    if not all(is_han(c) for c in _s):
        continue
    if _f > _simp.get(_s, 0.0):
        _simp[_s] = _f
entries = _simp
print('jieba words:', len(entries))
simp_chars = set()
for _w in entries:
    simp_chars.update(_w)
print('simp chars:', len(simp_chars))

# jieba 是分词词表，很多口语连写（很好 / 能不能 / 干什么）它按字切开，词表里没有；
# 再叠一份真正的输入法词表（rime essay，44 万条带频率），补齐这类常用词
essay_added = 0
if os.path.exists(os.path.join(HERE, 'essay.txt')):
    with open(os.path.join(HERE, 'essay.txt'), encoding='utf-8') as f:
        for line in f:
            parts = line.rstrip('\n').split('\t')
            if len(parts) < 2:
                continue
            w, fs = parts[0], parts[1]
            try:
                fr = float(fs)
            except ValueError:
                continue
            if not w or len(w) > 8 or not all(is_han(c) for c in w):
                continue
            if fr <= 0:
                continue
            w = to_simp(w)
            if not all(is_han(c) for c in w):
                continue
            if fr < 60:
                continue          # 低频长尾不要，词库要小、要准
            old = entries.get(w, 0.0)
            if fr > old:
                entries[w] = fr
            essay_added += 1
print('essay words:', essay_added)

# ---------- 3.2 字频统计：决定"常用字优先、生僻字靠后/剔除" ----------
char_freq = defaultdict(float)
for w, fr in entries.items():
    for ch in w:
        char_freq[ch] += fr
TOP_CHARS = 6500
common_chars = set(sorted(char_freq, key=lambda c: -char_freq[c])[:TOP_CHARS])
print('top chars:', len(common_chars))


# ---------- 3.5 补充高频口语组合（jieba 词表缺失） ----------
SUPPLEMENT = {
 "我的":90000,"你的":60000,"他的":40000,"她的":20000,"它的":8000,"我们的":20000,
 "你们的":8000,"他们的":10000,"好的":70000,"是的":60000,"对的":20000,"行的":6000,
 "我的车":2500,"我的手机":3000,"我的邮箱":2500,"我的电话":2000,"我的地址":1500,
 "我的名字":2500,"我的电脑":1800,"我的微信":1200,"你的车":1200,"他的车":800,"我们家":4000,
 "你们家":2500,"他们家":2000,"我自己":8000,"你自己":6000,"他自己":5000,
 "早上好":4000,"中午好":1500,"晚上好":2500,"晚安":6000,"生日快乐":2500,"新年快乐":2000,
 "我爱你":6000,"想你了":2500,"在干嘛":2500,"干嘛":9000,"怎么回事":4000,"在哪里":12000,
 "什么时候":12000,"多少钱":9000,"对不对":4000,"行不行":3500,"会不会":5000,"能不能":7000,
 "要不要":7000,"是不是":9000,"有没有":9000,"可不可以":3000,"好不好":4000,
 "发邮件":2500,"发消息":3000,"打电话":6000,"发微信":3000,"邮箱地址":2000,
 "微信":25000,"支付宝":9000,"淘宝":12000,"京东":6000,"快递":6000,"外卖":7000,
 "一会儿":6000,"一下子":4000,"有点儿":4000,"一点点":2500,"差不多":5000,
 "没关系":5000,"不好意思":6000,"谢谢你":5000,"请问一下":2000,"麻烦你":2500,
 "感觉":12000,"准备":9000,"帮忙":4000,"意思":9000,"办法":5000,"东西":15000,
 "号码":5000,"电话号码":2500,"身份证":3000,"银行卡":2500,"密码":4000,"地址":8000,
 "公司":12000,"老板":5000,"同事":4000,"客户":5000,"项目":6000,"会议":5000,

 "你好":30000,"你好吗":4000,"你们好":2000,"在吗":6000,"在不在":2500,"有空吗":2500,"您好":8000,"谢谢":25000,"谢谢你":8000,"再见":9000,"拜拜":5000,
 "对不起":8000,"抱歉":4000,"不客气":4000,"请问":8000,"麻烦":6000,"收到":6000,
 "爱你":8000,"想你":6000,"在吗":6000,"好吧":6000,"行吧":3000,"嗯嗯":3000,"哈哈":8000,
 "晚安":4000,"早":8000,"谢谢啦":2000,"辛苦了":3000,"好的呢":2000,"知道了":4000,
 "没事":5000,"算了":4000,"马上":5000,"等我":3000,"到了":3000,"好的好的":2000,
 "手机号":3000,"号码":5000,"密码":4000,"验证码":3000,"链接":5000,"图片":6000,
 "文件":8000,"邮件":6000,"回复":5000,"确认":5000,"可以吗":3000,"没问题":4000,
 "这个月":3000,"下个月":3000,"上个月":3000,"这周":3000,"下周":3500,"上周":3000,
 # 首字母高频整句（简拼 w/jttq 这类输入直接命中，不用靠拼接）
 "今天天气":14000,"明天天气":6000,"今天下午":7000,"今天晚上":9000,"今天上午":5000,
 "明天上午":4000,"明天下午":4000,"昨天下午":2500,"昨天上午":2000,
 "我知道了":6000,"我不知道":7000,"我也不知道":3000,"我在外面":3000,"我在家里":2500,
 "我们公司":5000,"你们公司":2500,"我们这边":3000,"我的手机号":4000,"我的身份证":2500,
 "我的银行卡":2000,"我的电话号码":2000,"现在几点":3500,"你在哪里":6000,"我在哪里":2500,
 "你在干什么":4000,"你在干嘛呢":2500,"没有什么":3000,"什么时候":12000,"怎么办":7000,
}
for w, fr in SUPPLEMENT.items():
    if w in entries:
        entries[w] = max(entries[w], fr)
    else:
        entries[w] = fr
print('after supplement:', len(entries))

# ---------- 4. 组装 pinyin key ----------
CH_MIN = 300      # 单字最低词频（保证常用字齐全）
WD_MIN = 50       # 多字词最低词频
MAXLEN = 6

rows = []         # (key, word, freq)
seen = set()

def add(key, word, freq):
    if (key, word) in seen:
        return
    seen.add((key, word))
    rows.append((key, word, freq))

poly_hits = 0
for w, fr in entries.items():
    L = len(w)
    if L == 1:
        if fr < CH_MIN or w not in common_chars:
            continue
        reads = char_readings.get(w)
        if not reads:
            continue
        # 首读音权重最高，其他读音降权但仍可被检索
        for i, s in enumerate(reads[:4]):
            add(s, w, fr if i == 0 else max(fr / (12.0 * (i + 1)), 1.0))
            if i > 0:
                poly_hits += 1
        continue
    if L > MAXLEN:
        continue
    if fr < WD_MIN:
        continue
    if any(c not in common_chars for c in w):
        continue
    syls = phrase_py.get(w)
    if syls is not None:
        add("'".join(syls), w, fr)
        continue
    variants = compose_variants(w) if fr >= 400 else []
    if not variants:
        syls = compose(w)
        if syls is None:
            continue
        variants = [tuple(syls)]
    for i, v in enumerate(variants):
        add("'".join(v), w, fr if i == 0 else max(fr / 8.0, 1.0))

print('rows:', len(rows), 'poly:', poly_hits)

# ---------- 5. 同一 key 内按词频排序 ----------
by_key = defaultdict(list)
for key, word, fr in rows:
    by_key[key].append((fr, word))

out_rows = []
for key in by_key:
    lst = sorted(by_key[key], key=lambda x: (-x[0], len(x[1])))
    # 长尾裁剪：每个 key 最多 24 个候选
    for fr, word in lst[:16]:
        out_rows.append((key, word, fr))

out_rows.sort(key=lambda r: (r[0], -r[2]))

path = os.path.join(HERE, 'dict.tsv')
with open(path, 'w', encoding='utf-8') as f:
    for key, word, fr in out_rows:
        f.write("%s\t%s\t%d\n" % (key, word, max(1, int(fr))))
print('final entries:', len(out_rows))
print('unique keys:', len(by_key))
print('size MB:', round(os.path.getsize(path) / 1048576.0, 2))

# ---------- 6. 抽查 ----------
def query(prefix, n=8):
    res = [(fr, w) for k, w, fr in out_rows if k == prefix]
    res.sort(key=lambda x: -x[0])
    return [w for fr, w in res[:n]]

for p in ['wo', 'de', 'ni', 'shi', 'zai', 'wo\'de', 'ni\'hao', 'wo\'men', 'jin\'tian',
          'hang', 'xing', 'che', 'wo\'de\'che', 'wei\'shen\'me']:
    print(p, '->', query(p))
