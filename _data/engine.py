#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""候选引擎原型 v3（与 Swift 实现同一套常量与算法）"""
import math, os
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
LOG10 = math.log10
WORD_JOIN_LOG = 7.0     # 多切一个词的先验惩罚（log10 语料规模）
LEN_BONUS = 0.6         # 词内每个额外汉字的加成
EXT_PENALTY = 2.5       # 输入没打完就预测更多音节的惩罚
MAXSYL = 6
RAW_SCORE = 1.6
ABBR_PENALTY = 0.75     # 简拼每个未打出的音节扣分（首字母重码多，靠词频+学习压前）
ABBR_JOIN = 4.5         # 简拼多词拼接的惩罚
ABBR_SINGLE_PEN = 3.0   # 简拼里单字词的额外惩罚（否则我/没/有这类高频单字会拼出垃圾）
ABBR_FULL_BONUS = 2.5   # 整句输入恰好等于一个整词时的加成


class Lexicon:
    def __init__(self, path):
        self.entries = []
        with open(path, encoding='utf-8') as f:
            for line in f:
                k, w, fr = line.rstrip('\n').split('\t')
                self.entries.append((k, w, int(fr)))
        self.index = defaultdict(list)
        for k, w, fr in self.entries:
            self.index[k].append((w, fr))
        self.keys = [e[0] for e in self.entries]
        self.syllables = set(k for k in self.index if "'" not in k)
        for extra in ("n", "ng", "m", "hm", "hng", "o", "yo", "lo", "den", "nou",
                      "fiao", "kei", "shei", "zhei", "cei", "rua", "chua", "eng"):
            self.syllables.add(extra)
        self._c = {}

        # 简拼索引：每个音节取首字母（我的 -> wd，今天天气 -> jttq）
        ab = []
        for k, w, fr in self.entries:
            ab.append(("".join(s[0] for s in k.split("'") if s), k, w, fr))
        ab.sort(key=lambda x: (x[0], -x[3]))
        self.abbr = ab
        self.abbr_keys = [x[0] for x in ab]

    def exact(self, key):
        c = self._c.get(key)
        if c is None:
            c = self.index.get(key, [])
            self._c[key] = c
        return c

    def _lb(self, p):
        lo, hi = 0, len(self.keys)
        while lo < hi:
            m = (lo + hi) // 2
            if self.keys[m] < p:
                lo = m + 1
            else:
                hi = m
        return lo

    def extend(self, key, limit=40):
        out, i = [], self._lb(key)
        while i < len(self.keys) and len(out) < limit:
            k = self.keys[i]
            if k == key:
                out.append((k.count("'") + 1, k))
            elif k.startswith(key + "'"):
                out.append((k.count("'") + 1, k))
            elif not k.startswith(key):
                break
            i += 1
        return out

    def raw_extend(self, p, limit=120):
        out, i = [], self._lb(p)
        while i < len(self.keys) and len(out) < limit:
            k = self.keys[i]
            if not k.startswith(p):
                break
            out.append(k)
            i += 1
        return out

    # ---- 简拼（首字母）----
    def _alb(self, p):
        lo, hi = 0, len(self.abbr_keys)
        while lo < hi:
            m = (lo + hi) // 2
            if self.abbr_keys[m] < p:
                lo = m + 1
            else:
                hi = m
        return lo

    def _aub(self, p):
        q = p + "~"
        lo, hi = 0, len(self.abbr_keys)
        while lo < hi:
            m = (lo + hi) // 2
            if self.abbr_keys[m] < q:
                lo = m + 1
            else:
                hi = m
        return lo

    def abbr_range(self, p):
        return self.abbr[self._alb(p):self._aub(p)]

    def abbr_exact(self, p, limit=8):
        """abbr 恰好等于 p 的词条（连续且词频降序），取前 limit 条"""
        i, out = self._alb(p), []
        while i < len(self.abbr_keys) and len(out) < limit and self.abbr_keys[i] == p:
            out.append(self.abbr[i])
            i += 1
        return out


def segment(lex, letters, max_paths=8):
    n = len(letters)
    if not n:
        return []
    syl = lex.syllables
    results, path = [], []

    def dfs(i):
        if len(results) >= max_paths:
            return
        if i == n:
            results.append(list(path))
            return
        for L in range(min(MAXSYL, n - i), 0, -1):
            tok = letters[i:i + L]
            if tok in syl:
                path.append((tok, i, False))
                dfs(i + L)
                path.pop()
                if len(results) >= max_paths:
                    return
        for L in range(min(MAXSYL, n - i), 0, -1):
            tok = letters[i:i + L]
            if i + L == n and any(s.startswith(tok) for s in syl):
                path.append((tok, i, True))
                results.append(list(path))
                path.pop()
                return

    dfs(0)
    return results or [[(letters, 0, True)]]


def esc(f):
    return LOG10(f + 1)


class UserModel:
    def __init__(self):
        self.uni = defaultdict(float)
        self.bi = defaultdict(float)
        self.last = ""

    def learn(self, word, prev=""):
        if not word:
            return
        self.uni[word] += 1
        if prev:
            self.bi[(prev, word)] += 1
        self.last = word

    def uni_boost(self, w):
        c = self.uni.get(w, 0)
        if c <= 0:
            return 0.0
        if c < 2:
            return 0.5
        return 2.2 + min(2.0, 0.8 * LOG10(c))

    def bi_boost(self, prev, w):
        if not prev:
            return 0.0
        c = self.bi.get((prev, w), 0)
        if c <= 0:
            return 0.0
        return min(4.0, 1.8 + 0.9 * LOG10(c)) if c >= 2 else 1.0

    def continuations(self, w, k=2):
        out = sorted(((c, x) for (p, x), c in self.bi.items() if p == w), reverse=True)
        return [(x, c) for c, x in out[:k]]

    def next_words(self, prev, k=12):
        out = sorted(((c, x) for (p, x), c in self.bi.items() if p == prev), reverse=True)
        return [x for c, x in out[:k]]


class Engine:
    def __init__(self, lex, user, snippets=None):
        self.lex = lex
        self.user = user
        self.snippets = snippets or []     # (text, letterKey, count)

    def candidates(self, raw, prev="", limit=80):
        letters = "".join(ch for ch in raw.lower() if "a" <= ch <= "z")
        if not letters:
            return []
        res = {}

        def put(t, s, kind=0):
            if t and (t not in res or s > res[t][0]):
                res[t] = (s, kind)

        # 1) 词级 DAG n-best 整句/整词候选
        for text, score in self._paths(letters, prev):
            put(text, score)

        # 1.2) 简拼（首字母）：w -> 我的 / 我们，wd -> 我的，jttq -> 今天天气
        for text, score in self._abbr_cands(letters, prev):
            put(text, score, 1)

        # 1.3) 混输：前半段首字母 + 后半段全拼（wdche -> 我的车）
        for text, score in self._hybrid(letters, prev):
            put(text, score, 1)

        # 2) 前缀扩展（没打完就联想）
        for path in segment(self.lex, letters, 2):
            if any(p for _, _, p in path):
                continue
            key = "'".join(t for t, _, _ in path)
            nin = len(path)
            for sylc, k in self.lex.extend(key, 24):
                extra = max(0, sylc - nin)
                for w, f in self.lex.exact(k)[:3]:
                    ub = self.user.uni_boost(w)
                    pen = EXT_PENALTY * (0.35 if ub > 0 else 1.0) * extra
                    put(w, esc(f) + LEN_BONUS * (len(w) - 1) - pen
                        + ub + self.user.bi_boost(prev, w), 1)

        # 3) 片段记忆（邮箱/电话/地址/身份证）
        for text, lk, cnt in self.snippets:
            if lk and (lk.startswith(letters) or (len(letters) >= 3 and letters in lk)):
                put(text, 40.0 + min(3.0, LOG10(1 + cnt)), 2)

        # 4) 已学后续词拼接
        for t, (s, _k) in list(res.items()):
            for i, (nxt, cnt) in enumerate(self.user.continuations(t, 2)):
                put(t + nxt, s - 0.15 - 0.6 * i)

        # 5) 原始字母
        put(letters, RAW_SCORE, 3)

        out = sorted(res.items(), key=lambda x: -x[1][0])
        return [(t, s, k) for t, (s, k) in out[:limit]]

    # ---- 简拼：首字母逐字对齐，多词可拼接（jttq -> 今天+天气）----
    def _abbr_edges(self, letters, keep_per=6):
        n = len(letters)
        edges = defaultdict(dict)      # start -> {(end, word): (freq, extSyl)}
        alpha = "abcdefghijklmnopqrstuvwxyz"
        for i in range(n):
            for L in range(1, min(5, n - i) + 1):
                sub = letters[i:i + L]
                for ab, k, w, f in self.lex.abbr_exact(sub, keep_per):
                    key = (i + L, w)
                    old = edges[i].get(key)
                    if old is None or f > old[0]:
                        edges[i][key] = (f, 0)
                if i + L == n:
                    # 末位补一个首字母：w -> 我们 / 我的
                    for c in alpha:
                        for ab, k, w, f in self.lex.abbr_exact(sub + c, 2):
                            key = (n, w)
                            old = edges[i].get(key)
                            if old is None or f > old[0]:
                                edges[i][key] = (f, 1)
        return edges

    def _abbr_cands(self, letters, prev, nbest=6):
        n = len(letters)
        edges = self._abbr_edges(letters)
        if not edges:
            return []
        results = []

        def dfs(pos, text, score, depth):
            if len(results) >= 40 or depth > 4:
                return
            if pos >= n:
                results.append((text, score))
                return
            items = []
            for (end, w), (f, ext) in edges.get(pos, {}).items():
                s = (esc(f) + LEN_BONUS * (len(w) - 1) + self.user.uni_boost(w)
                     - ABBR_PENALTY * ext)
                if len(w) == 1 and not (depth == 0 and end == n):
                    s -= ABBR_SINGLE_PEN
                if depth == 0 and end == n:
                    s += ABBR_FULL_BONUS
                if depth == 0:
                    s += self.user.bi_boost(prev, w)
                else:
                    s -= ABBR_JOIN
                items.append((s, end, w))
            items.sort(key=lambda x: -x[0])
            for s, end, w in items[:3]:
                dfs(end, text + w, score + s, depth + 1)

        dfs(0, "", 0.0, 0)
        results.sort(key=lambda x: -x[1])
        seen, out = set(), []
        for t, s in results:
            if t in seen:
                continue
            seen.add(t)
            out.append((t, s))
            if len(out) >= nbest:
                break
        return out

    # ---- 混输：前半首字母 + 后半全拼 ----
    def _hybrid(self, letters, prev, keep=12):
        out, n = [], len(letters)
        if n < 3:
            return out
        for p in range(1, n - 1):
            heads = self._abbr_cands(letters[:p], prev, nbest=3)
            if not heads:
                continue
            tails = self._paths(letters[p:], "", nbest=3)
            if not tails:
                continue
            for hw, hs in heads[:3]:
                for tw, ts in tails[:3]:
                    if hw.endswith(tw) or tw.startswith(hw):
                        continue
                    out.append((hw + tw, hs + ts - WORD_JOIN_LOG))
        out.sort(key=lambda x: -x[1])
        return out[:keep]

    # ---- 词级 DAG ----
    def _edges(self, letters):
        n = len(letters)
        edges = defaultdict(dict)
        seen = set()
        for path in segment(self.lex, letters):
            m = len(path)
            for i in range(m):
                start = path[i][1]
                if path[i][2]:      # 半截音节
                    pref = [t for t, _, _ in path[:i]]
                    if pref:        # 优先整词补全：nih -> 你好
                        for k in self.lex.raw_extend(path[i][0], 40):
                            if "'" in k:
                                continue
                            full = "'".join(pref + [k])
                            for w, f in self.lex.exact(full)[:3]:
                                edges[path[0][1]][(n, w)] = max(edges[path[0][1]].get((n, w), 0), f)
                    for k in self.lex.raw_extend(path[i][0], 40):
                        if "'" in k:
                            continue
                        for w, f in self.lex.exact(k)[:2]:
                            edges[start][(n, w)] = max(edges[start].get((n, w), 0), f)
                    continue
                for j in range(i, min(i + 4, m)):
                    if path[j][2]:
                        break
                    end = path[j][1] + len(path[j][0])
                    key = "'".join(t for t, _, _ in path[i:j + 1])
                    if (start, end, key) in seen:
                        continue
                    seen.add((start, end, key))
                    for w, f in self.lex.exact(key)[:4]:
                        edges[start][(end, w)] = max(edges[start].get((end, w), 0), f)
        return edges

    def _paths(self, letters, prev, nbest=8):
        n = len(letters)
        edges = self._edges(letters)
        if not edges:
            return []
        first = min(edges)
        memo = {}

        def suffix_best(pos):
            if pos in memo:
                return memo[pos]
            best = -1e9
            for (end, w), f in edges.get(pos, {}).items():
                sc = esc(f) + LEN_BONUS * (len(w) - 1) + self.user.uni_boost(w)
                if end < n:
                    sc += suffix_best(end) - WORD_JOIN_LOG
                best = max(best, sc)
            memo[pos] = best
            return best

        results = []

        def dfs(pos, text, score, depth):
            if len(results) >= nbest * 4 or depth > 6:
                return
            if pos >= n:
                results.append((text, score, depth))
                return
            items = []
            for (end, w), f in edges.get(pos, {}).items():
                sc = esc(f) + LEN_BONUS * (len(w) - 1) + self.user.uni_boost(w)
                if depth == 0:
                    sc += self.user.bi_boost(prev, w)
                else:
                    sc -= WORD_JOIN_LOG
                rest = (suffix_best(end) - WORD_JOIN_LOG) if end < n else 0.0
                items.append((sc + rest, sc, end, w))
            items.sort(key=lambda x: -x[0])
            for _, sc, end, w in items[:3]:
                dfs(end, text + w, score + sc, depth + 1)

        dfs(first, "", 0.0, 0)
        results.sort(key=lambda x: -x[1])
        out, seen = [], set()
        for text, score, _d in results:
            if text in seen:
                continue
            seen.add(text)
            out.append((text, score))
            if len(out) >= nbest:
                break
        return out


if __name__ == "__main__":
    path = os.path.join(HERE, "dict.tsv")
    if not os.path.exists(path):
        path = os.path.join(HERE, "..", "Keyboard", "Resources", "dict.tsv")
    lex = Lexicon(path)
    print("词库:", len(lex.entries), "音节:", len(lex.syllables))
    user = UserModel()
    eng = Engine(lex, user)
    tests = ["wo", "ni", "de", "wode", "nihao", "nihaoma", "wodeche", "jintiantianqi",
             "zhege", "weishenme", "mingtian", "shouji", "womende", "nih", "xian",
             "zaijian", "womenyiqiqu", "woxiangni", "shenme", "duoshaoqian", "zainali",
             "woaini", "feichangganxie", "nizaiganma", "xiexie", "che", "wodetongxue"]
    for t in tests:
        print(t, "->", " | ".join(c[0] for c in eng.candidates(t)[:6]))
    print("--- 学习 3 次 我的 + 车")
    for _ in range(3):
        user.learn("我的", "")
        user.learn("车", "我的")
    for t in ["wo", "wode", "che"]:
        print(t, "->", " | ".join(c[0] for c in eng.candidates(t)[:6]))
    print("next:", user.next_words("我的"))
