#!/usr/bin/env python3
"""把 dict.tsv 预编译成运行时索引 dict.idx。

目的：键盘扩展在第一次按键时才加载词库，原来要在设备上现建
94k 条简拼索引（几十万次 String 分配 + 一次大排序），既慢又会顶高内存，
在扩展的 60MB 上限里很危险。这里把所有索引离线算好，运行时只做
零解析的读入 + 二分查找。

dict.idx 布局（小端）：
  0   magic  "PBX1"
  4   u32 lineCount
  8   u32 syllBlobLen
  12  u32 abbrCount
  16  u32 lineStartsOff        (i32 * lineCount)
  20  u32 syllOff              (utf8 音节，\n 分隔)
  24  u32 abbrStartsOff        (u32 * (abbrCount+1)，指向 abbrBlob)
  28  u32 abbrLinesOff         (i32 * abbrCount，对应 dict.tsv 行号)
  32  u32 abbrBlobOff          (每个 abbr 以 \n 结尾)
  36  u32 abbrBlobLen
"""
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TSV = ROOT / "Keyboard/Resources/dict.tsv"
OUT = ROOT / "Keyboard/Resources/dict.idx"

EXTRA = ["n", "ng", "m", "hm", "hng", "o", "yo", "lo", "den", "nou",
         "fiao", "kei", "shei", "zhei", "cei", "rua", "chua", "eng"]


def main() -> int:
    raw = TSV.read_bytes()
    lines = raw.split(b"\n")
    if lines and lines[-1] == b"":
        lines.pop()
    n = len(lines)

    # 行首偏移
    starts = []
    off = 0
    for ln in lines:
        starts.append(off)
        off += len(ln) + 1
    assert off == len(raw), (off, len(raw))

    syllables = set()
    abbr_items = []
    for idx, ln in enumerate(lines):
        parts = ln.split(b"\t")
        if len(parts) < 3:
            continue
        key, _word, freq = parts[0], parts[1], parts[2]
        if not key:
            continue
        for syl in key.split(b"\x27"):
            if syl:
                syllables.add(syl.decode("utf-8"))
        # 简拼：每个音节取首字母
        ab = bytearray()
        first = True
        for b in key:
            if b == 39:            # '
                first = True
            elif first:
                ab.append(b)
                first = False
        if not ab:
            continue
        try:
            f = int(freq)
        except ValueError:
            f = 1
        abbr_items.append((bytes(ab), f, idx))

    syllables.update(EXTRA)
    abbr_items.sort(key=lambda x: (x[0], -x[1]))

    abbr_blob = bytearray()
    abbr_starts = []
    abbr_lines = []
    for ab, _f, idx in abbr_items:
        abbr_starts.append(len(abbr_blob))
        abbr_blob += ab + b"\n"
        abbr_lines.append(idx)
    abbr_starts.append(len(abbr_blob))

    syll_blob = ("\n".join(sorted(syllables))).encode("utf-8")

    hdr = 40
    line_off = hdr
    syll_off = line_off + 4 * n
    abbr_starts_off = syll_off + len(syll_blob)
    abbr_lines_off = abbr_starts_off + 4 * len(abbr_starts)
    abbr_blob_off = abbr_lines_off + 4 * len(abbr_lines)

    out = bytearray()
    out += b"PBX1"
    out += struct.pack("<IIIIIIIII", n, len(syll_blob), len(abbr_items),
                       line_off, syll_off, abbr_starts_off, abbr_lines_off,
                       abbr_blob_off, len(abbr_blob))
    out += struct.pack("<%di" % n, *starts)
    out += syll_blob
    out += struct.pack("<%dI" % len(abbr_starts), *abbr_starts)
    out += struct.pack("<%di" % len(abbr_lines), *abbr_lines)
    out += abbr_blob
    assert len(out) == abbr_blob_off + len(abbr_blob)
    OUT.write_bytes(bytes(out))

    print(f"dict.tsv  {len(raw):>9,} B  {n:,} 行")
    print(f"dict.idx  {len(out):>9,} B  音节 {len(syllables)}  简拼键 {len(abbr_items):,}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
