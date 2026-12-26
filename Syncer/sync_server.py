#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
拼音键盘 · 跨平台词库同步服务（Windows / macOS / Linux 通用，纯标准库）

运行： python sync_server.py
然后手机上：打开「拼音键盘」App → 同步 → 扫描屏幕上的二维码

作用：
  1. 收下 iPhone 学到的词、接续关系、常用片段（邮箱/电话/地址）
  2. 双向合并，回传给手机
  3. 导出成小狼毫（Rime）/ 搜狗 / QQ拼音 能直接用的词库文件，Windows 上打同样的字
"""

import json
import os
import random
import socket
import string
import sys
import threading
import time
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

BASE = os.path.dirname(os.path.abspath(__file__))
DATA_FILE = os.path.join(BASE, "syncer_data.json")
DICT_FILE = os.path.join(BASE, "pinyin_dict.tsv")
EXPORT_DIR = os.path.join(BASE, "exports")
QR_JS = os.path.join(BASE, "qrcode.min.js")

PORT = int(os.environ.get("PINYIN_SYNC_PORT", "8765"))
TOKEN = "".join(random.choice(string.ascii_uppercase + string.digits) for _ in range(6))

if hasattr(sys.stdout, "reconfigure"):
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

_lock = threading.Lock()
_word_key = None


# ---------------------------------------------------------------- 工具
def lan_ip():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))
        ip = s.getsockname()[0]
    except Exception:
        ip = "127.0.0.1"
    finally:
        s.close()
    return ip


def load_word_keys():
    """词 -> 拼音（取自 iPhone 用同一份词库），用于给小狼毫写编码"""
    global _word_key
    if _word_key is not None:
        return _word_key
    m = {}
    if os.path.exists(DICT_FILE):
        with open(DICT_FILE, "r", encoding="utf-8") as f:
            for line in f:
                parts = line.rstrip("\n").split("\t")
                if len(parts) < 3:
                    continue
                key, word, freq = parts[0], parts[1], parts[2]
                try:
                    fr = int(freq)
                except ValueError:
                    fr = 0
                if word not in m or m[word][0] < fr:
                    m[word] = (fr, key)
    _word_key = {w: k for w, (fr, k) in m.items()}
    return _word_key


def letters_key(text):
    return "".join(ch for ch in text.lower() if ch.isascii() and ch.isalnum())


def empty_model():
    return {"version": 1, "uni": {}, "bi": {}, "snippets": []}


def load_model():
    if os.path.exists(DATA_FILE):
        try:
            with open(DATA_FILE, "r", encoding="utf-8") as f:
                d = json.load(f)
            d.setdefault("version", 1)
            d.setdefault("uni", {})
            d.setdefault("bi", {})
            d.setdefault("snippets", [])
            return d
        except Exception:
            pass
    return empty_model()


def save_model(model):
    tmp = DATA_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(model, f, ensure_ascii=False)
    os.replace(tmp, DATA_FILE)


def merge_model(local, incoming):
    """合并：词频取大，片段按文本合并"""
    out = empty_model()
    for src in (local, incoming):
        for k, v in (src.get("uni") or {}).items():
            try:
                out["uni"][k] = max(out["uni"].get(k, 0.0), float(v))
            except (TypeError, ValueError):
                pass
        for k, v in (src.get("bi") or {}).items():
            try:
                out["bi"][k] = max(out["bi"].get(k, 0.0), float(v))
            except (TypeError, ValueError):
                pass
    by_text = {}
    for src in (local, incoming):
        for sn in (src.get("snippets") or []):
            t = (sn.get("text") or "").strip()
            if not t:
                continue
            item = by_text.get(t)
            if item is None:
                by_text[t] = {
                    "text": t,
                    "key": sn.get("key") or letters_key(t),
                    "count": int(sn.get("count") or 1),
                    "lastUsed": float(sn.get("lastUsed") or 0),
                }
            else:
                item["count"] = max(item["count"], int(sn.get("count") or 1))
                item["lastUsed"] = max(item["lastUsed"], float(sn.get("lastUsed") or 0))
    out["snippets"] = sorted(by_text.values(), key=lambda x: -x["count"])
    return out


# ---------------------------------------------------------------- 导出
def export_files(model):
    os.makedirs(EXPORT_DIR, exist_ok=True)
    wm = load_word_keys()

    words = sorted(model["uni"].items(), key=lambda kv: -kv[1])
    rime_lines, plain_lines = [], []

    for word, cnt in words:
        if len(word) < 1:
            continue
        py = wm.get(word)
        if not py:
            continue
        code = py.replace("'", " ")
        weight = int(max(1, min(9_000_000, 1000 + cnt * 20)))
        rime_lines.append("%s\t%s\t%d" % (word, code, weight))
        plain_lines.append("%s %s %d" % (word, code, weight))

    snippet_lines = []
    for sn in model["snippets"]:
        text = sn["text"]
        code = wm.get(text, "").replace("'", " ") or sn.get("key") or letters_key(text)
        if not code:
            continue
        weight = int(9_500_000)          # 短语优先级压到最高
        snippet_lines.append("%s\t%s\t%d" % (text, code, weight))

    def write(name, lines):
        p = os.path.join(EXPORT_DIR, name)
        with open(p, "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(lines))
        return p

    rime_all = snippet_lines + rime_lines
    write("rime_custom_phrase.txt", rime_all)
    write("user_words.txt", plain_lines)
    write("snippets.txt", snippet_lines)
    with open(os.path.join(EXPORT_DIR, "latest.json"), "w", encoding="utf-8") as f:
        json.dump(model, f, ensure_ascii=False, indent=1)
    return len(rime_all), len(plain_lines), len(snippet_lines)


# ---------------------------------------------------------------- 页面
PAGE = """<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>拼音键盘 · 词库同步</title>
<style>
 :root{{color-scheme:light dark}}
 body{{font-family:-apple-system,"Microsoft YaHei",sans-serif;margin:0;padding:28px;
       background:#f5f7fb;color:#111}}
 .card{{max-width:640px;margin:0 auto;background:#fff;border-radius:18px;padding:26px 28px;
        box-shadow:0 8px 30px rgba(20,60,140,.10)}}
 h1{{font-size:21px;margin:0 0 6px}}
 .sub{{color:#666;font-size:13px;margin-bottom:20px}}
 #qr{{display:flex;justify-content:center;margin:8px 0 14px}}
 .url{{font-family:ui-monospace,Consolas,monospace;background:#eef2ff;color:#123a9e;
       padding:10px 12px;border-radius:10px;font-size:13px;word-break:break-all;text-align:center}}
 .row{{display:flex;gap:12px;margin-top:18px;flex-wrap:wrap}}
 .stat{{flex:1;min-width:120px;background:#f7f9ff;border-radius:12px;padding:12px 14px}}
 .stat b{{font-size:20px;display:block}}
 .stat span{{font-size:12px;color:#666}}
 ol{{font-size:14px;line-height:1.9;color:#333;padding-left:20px}}
 code{{background:#f0f2f7;padding:1px 5px;border-radius:5px;font-size:12px}}
 .tip{{font-size:12px;color:#777;margin-top:14px;line-height:1.7}}
</style></head>
<body><div class="card">
  <h1>拼音键盘 · 词库同步</h1>
  <div class="sub">手机扫码 → 双向合并 → Windows 上打同样的字</div>
  <div id="qr"></div>
  <div class="url">{url}</div>
  <div class="row">
    <div class="stat"><b id="n-uni">{n_uni}</b><span>已同步词条</span></div>
    <div class="stat"><b id="n-bi">{n_bi}</b><span>接续关系</span></div>
    <div class="stat"><b id="n-sn">{n_sn}</b><span>常用片段</span></div>
  </div>
  <ol>
    <li>iPhone：打开「拼音键盘」App → 同步 → 扫描这张二维码</li>
    <li>同步完成后，本目录 <code>exports/</code> 会生成 Windows 词库</li>
    <li>小狼毫：把 <code>exports/</code> 里的文件复制到 <code>%APPDATA%\\Rime</code> 后重新部署（详见 README）</li>
  </ol>
  <div class="tip">同一 Wi-Fi 下才能连上；连不上就把手机热点打开，让电脑连手机热点再试。</div>
</div>
<script src="/qrcode.min.js"></script>
<script>
new QRCode(document.getElementById("qr"), {{text: "{url}", width: 232, height: 232,
  correctLevel: QRCode.CorrectLevel.M}});
setInterval(async () => {{
  try {{
    const r = await fetch("/api/state");
    const j = await r.json();
    document.getElementById("n-uni").textContent = j.uni;
    document.getElementById("n-bi").textContent = j.bi;
    document.getElementById("n-sn").textContent = j.snippets;
  }} catch (e) {{}}
}}, 2000);
</script>
</body></html>
"""


class Handler(BaseHTTPRequestHandler):
    server_version = "PinyinSync/1.0"

    def log_message(self, fmt, *args):
        sys.stdout.write("  · %s\n" % (fmt % args))

    def _send(self, code, body, ctype="application/json; charset=utf-8"):
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(body)

    def _token_ok(self, query):
        return (query.get("k") or [""])[0] == TOKEN

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.send_header("Access-Control-Allow-Methods", "POST, GET, OPTIONS")
        self.end_headers()

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path
        if path == "/":
            model = load_model()
            html = PAGE.format(
                url=PAIR_URL,
                n_uni=len(model["uni"]),
                n_bi=len(model["bi"]),
                n_sn=len(model["snippets"]),
            )
            self._send(200, html, "text/html; charset=utf-8")
        elif path == "/qrcode.min.js":
            if os.path.exists(QR_JS):
                with open(QR_JS, "rb") as f:
                    self._send(200, f.read(), "application/javascript; charset=utf-8")
            else:
                self._send(404, "missing qrcode.min.js", "text/plain; charset=utf-8")
        elif path == "/pair":
            self._send(200, "拼音键盘同步已就绪，请回到手机上的 App 完成同步。",
                       "text/html; charset=utf-8")
        elif path == "/api/state":
            model = load_model()
            self._send(200, json.dumps({
                "uni": len(model["uni"]),
                "bi": len(model["bi"]),
                "snippets": len(model["snippets"]),
            }))
        else:
            self._send(404, json.dumps({"error": "not found"}))

    def do_POST(self):
        parsed = urlparse(self.path)
        query = parse_qs(parsed.query)
        if parsed.path not in ("/api/sync", "/api/pull"):
            self._send(404, json.dumps({"error": "not found"}))
            return
        if not self._token_ok(query):
            self._send(403, json.dumps({"error": "配对码不对，重新扫码"}))
            return
        try:
            length = int(self.headers.get("Content-Length") or 0)
            raw = self.rfile.read(length) if length else b"{}"
            incoming = json.loads(raw.decode("utf-8") or "{}")
        except Exception as e:
            self._send(400, json.dumps({"error": "请求体解析失败: %s" % e}))
            return

        with _lock:
            local = load_model()
            merged = merge_model(local, incoming)
            save_model(merged)
            counts = export_files(merged)

        print("  · 同步完成：词 %d / 接续 %d / 片段 %d；导出 %d 行"
              % (len(merged["uni"]), len(merged["bi"]), len(merged["snippets"]), counts[0]))
        self._send(200, json.dumps(merged, ensure_ascii=False))


PAIR_URL = "http://%s:%d/pair?k=%s" % (lan_ip(), PORT, TOKEN)


def main():
    model = load_model()
    print("=" * 58)
    print(" 拼音键盘 · 词库同步服务")
    print("=" * 58)
    print(" 手机扫码地址 : %s" % PAIR_URL)
    print(" 已同步数据   : 词 %d / 接续 %d / 片段 %d"
          % (len(model["uni"]), len(model["bi"]), len(model["snippets"])))
    print(" 导出目录     : %s" % EXPORT_DIR)
    print(" 按 Ctrl+C 退出")
    print("=" * 58)

    server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    try:
        webbrowser.open("http://127.0.0.1:%d/" % PORT)
    except Exception:
        pass
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n已退出")


if __name__ == "__main__":
    main()
