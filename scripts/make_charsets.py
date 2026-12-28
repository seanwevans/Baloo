#!/usr/bin/env python3
"""Make include/charsets.db, the tables of iconv, from the iconv of glibc.

Usage: scripts/make_charsets.py [OUTPUT]

This has to run on Linux with glibc and all of its gconv modules. The result
is part of the repository, so it is only needed to add an encoding.

All numbers are little endian; offsets count from the start of the file.

  header    5 u32: offsets of the names, the encodings, the ranges of GB18030,
            and the replacements for //TRANSLIT; the number of encodings
  names     NAME, 0, u8 encoding; an empty one ends them
  encoding  u8 kind, u8 shape, u16 variant, then u32 offsets: single bytes,
            pairs, extras, table, changes, second table (0 when there is none)
            kind 0: the program knows it, variant says which it is
                 1: single bytes, and maybe pairs
                 2: also two bytes, with the shape and table
  single    u16 offset / 4 of the single bytes that it is like, 0 for none;
            u16 count; then count times u8 byte, u16 character
  pairs     u16 count; then u16 bytes (the first is the high one), u16 character;
            these come before the single bytes
  extras    u16 count; then u16 character, u32 bytes + 2^24: only for writing, and
            better than what the other tables say. 0: it cannot be written
  table     u16 characters, for all pairs of the shape
  changes   u16 count; then u16 index, u16 length, u16 character: what is not
            as in the table
  ranges    u16 count; then u16 number of the four bytes, u16 character
  translit  u16 character, u8 length, ASCII; a character 0 ends them

0xFFFF stands for no character.
"""

import ctypes
import multiprocessing
import struct
import subprocess
import sys
import unicodedata

libc = ctypes.CDLL(None, use_errno=True)
libc.iconv_open.restype = ctypes.c_void_p
libc.iconv.argtypes = [ctypes.c_void_p] * 5
libc.iconv.restype = ctypes.c_size_t
libc.iconv_close.argtypes = [ctypes.c_void_p]
FAILED = ctypes.c_size_t(-1).value
NONE = 0xFFFF

# What the program does without tables, and its number there
BUILT_IN = {
    "UTF-8": 1, "UTF-16": 2, "UTF-16BE": 3, "UTF-16LE": 4,
    "UTF-32": 5, "UTF-32BE": 6, "UTF-32LE": 7, "UCS-2": 8, "UCS-2BE": 9,
    "UCS-2LE": 10, "UTF-7": 11, "UTF-7-IMAP": 12, "ISO-2022-JP": 13,
    "ISO-2022-KR": 14, "UNICODE": 15,
}
MORE_NAMES = {
    "UTF-16": ["UTF16", "CSUTF16"], "UTF-16BE": ["UTF16BE"],
    "UTF-16LE": ["UTF16LE"], "UTF-32": ["UTF32"],
    "UTF-32BE": ["UTF32BE", "UCS-4", "UCS4", "UCS-4BE", "ISO-10646/UCS4",
                 "10646-1:1993/UCS4", "ISO-10646", "CSUCS4"],
    "UTF-32LE": ["UTF32LE", "UCS-4LE", "WCHAR_T", "INTERNAL"],
    "UCS-2": ["UCS2", "ISO-10646/UCS2"],
    "UCS-2BE": ["UNICODEBIG"], "UCS-2LE": ["UNICODELITTLE"],
    "UNICODE": ["CSUNICODE"], "UTF-7-IMAP": [], "UTF-7": ["UTF7"], "UTF-8": ["UTF8", "ISO-10646/UTF8",
                                                "ISO-10646/UTF-8", "ISO-IR-193"],
    "ISO-2022-JP": ["ISO2022JP", "CSISO2022JP"],
    "ISO-2022-KR": ["ISO2022KR", "CSISO2022KR"],
}

# The shapes: first and second bytes, in the order of the table
def span(*pairs):
    return [b for first, last in pairs for b in range(first, last + 1)]


SHAPES = {
    "big5": (0, span((0xA1, 0xF9)), span((0x40, 0x7E), (0xA1, 0xFE))),
    "gbk": (1, span((0x81, 0xFE)), span((0x40, 0x7E), (0x80, 0xFE))),
    "uhc": (2, span((0x81, 0xFE)), span((0x41, 0x5A), (0x61, 0x7A), (0x81, 0xFE))),
    "sjis": (3, span((0x81, 0x9F), (0xE0, 0xFC)), span((0x40, 0x7E), (0x80, 0xFC))),
    "euc": (4, span((0xA1, 0xFE)), span((0xA1, 0xFE))),
}
# Encoding, its shape, and the one with the base table (itself if it has one)
DOUBLE = [
    ("BIG5", "big5", "BIG5"), ("GBK", "gbk", "GBK"), ("GB18030", "gbk", "GBK"),
    ("EUC-CN", "gbk", "GBK"), ("CP949", "uhc", "CP949"),
    ("EUC-KR", "uhc", "CP949"), ("CP932", "sjis", "CP932"),
    ("SJIS", "sjis", "CP932"), ("IBM943", "sjis", "CP932"),
    ("IBM932", "sjis", "CP932"), ("EUC-JP", "euc", "CP932"),
    ("EUC-JP-MS", "euc", "CP932"),
]


def open_iconv(to, source):
    handle = libc.iconv_open(to.encode(), source.encode())
    return None if handle == ctypes.c_void_p(-1).value else handle


def convert(handle, data):
    """The converted bytes, or None when they are not all right."""
    libc.iconv(handle, None, None, None, None)
    source = ctypes.create_string_buffer(data, len(data))
    target = ctypes.create_string_buffer(64)
    in_ptr = ctypes.c_void_p(ctypes.addressof(source))
    out_ptr = ctypes.c_void_p(ctypes.addressof(target))
    in_left, out_left = ctypes.c_size_t(len(data)), ctypes.c_size_t(64)
    refs = [ctypes.byref(x) for x in (in_ptr, in_left, out_ptr, out_left)]
    if libc.iconv(handle, *refs) != 0 or in_left.value:
        return None
    if libc.iconv(handle, None, None, refs[2], refs[3]) == FAILED:
        return None
    return target.raw[: 64 - out_left.value]


def character(data):
    """The one character of the basic plane in UTF-32LE data, or None."""
    if data is None or len(data) != 4 or data[2] or data[3]:
        return None
    return data[0] | data[1] << 8


def probe(names):
    """Everything about an encoding, given all of its names."""
    name = names[0]
    down, up = open_iconv("UTF-32LE", name), open_iconv(name, "UTF-32LE")
    single = [character(convert(down, bytes([b]))) for b in range(256)]
    pairs = {}
    for first in range(256):
        for second in range(256):
            char = character(convert(down, bytes([first, second])))
            if char is not None:
                pairs[first << 8 | second] = char
    triples = {}
    if name.startswith("EUC-JP"):
        for pair in range(0xA1A1, 0xFEFF):
            char = character(convert(down, b"\x8F" + pair.to_bytes(2, "big")))
            if char is not None:
                triples[pair] = char
    codes = {}
    for char in range(0xFFFF):
        if not 0xD800 <= char < 0xE000:
            data = convert(up, char.to_bytes(4, "little"))
            if data:
                codes[char] = int.from_bytes(data, "big")
    four = {}
    if name == "GB18030":
        for number in range(39420):
            data = bytes([0x81 + number // 12600, 0x30 + number // 1260 % 10,
                          0x81 + number // 10 % 126, 0x30 + number % 10])
            char = character(convert(down, data))
            if char is not None:
                four[number] = char
    libc.iconv_close(down)
    libc.iconv_close(up)
    return names, single, pairs, triples, codes, four


def written(name):
    """All of the basic plane in this encoding, without what it does not have."""
    data = b"".join(c.to_bytes(4, "little") for c in range(1, 0xFFFF)
                    if not 0xD800 <= c < 0xE000)
    handle = open_iconv(name + "//IGNORE", "UTF-32LE")
    source = ctypes.create_string_buffer(data, len(data))
    target = ctypes.create_string_buffer(1 << 19)
    in_ptr = ctypes.c_void_p(ctypes.addressof(source))
    out_ptr = ctypes.c_void_p(ctypes.addressof(target))
    in_left, out_left = ctypes.c_size_t(len(data)), ctypes.c_size_t(1 << 19)
    refs = [ctypes.byref(x) for x in (in_ptr, in_left, out_ptr, out_left)]
    before = None
    while in_left.value and in_left.value != before:
        before = in_left.value
        libc.iconv(handle, *refs)
    libc.iconv_close(handle)
    return hash(target.raw[: (1 << 19) - out_left.value])


def groups():
    """The names that glibc knows, those of the same module together."""
    text = subprocess.run(["iconv", "-l"], capture_output=True, text=True,
                          check=True).stdout
    names = [n for n in (x.rstrip("/") for x in text.split()) if n]
    known = {n for more in MORE_NAMES.values() for n in more} | set(BUILT_IN)
    found = {}
    for name in names:
        if name in known:
            continue
        handle = open_iconv("UTF-32LE", name)
        if handle is None:
            continue
        key = (tuple(convert(handle, bytes([b])) for b in range(256)),
               tuple(convert(handle, bytes([a, b])) for a in range(0x80, 0x100, 5)
                     for b in range(0x20, 0x100, 9)))
        libc.iconv_close(handle)
        key += (written(name),)
        found.setdefault(key, []).append(name)
    wanted = {name for name, _, _ in DOUBLE}
    result = []
    for key, same in found.items():
        main = [n for n in same if n in wanted]
        if main:
            same.remove(main[0])
            result.append(main + same)
        elif any(key[0]) and all(c is None or len(c) == 4 for c in key[0]):
            result.append(same)
    return result


def is_simple(entry):
    """Whether single bytes and a few pairs are all there is to it."""
    names, _, pairs, _, codes, _ = entry
    if names[0] in {name for name, _, _ in DOUBLE}:
        return True
    return len(pairs) < 700 and max(codes.values()) < 1 << 24


def translit():
    """What to write for a character that an encoding does not have."""
    table = {
        "\u00a0": " ", "\u00a9": "(C)", "\u00ab": "<<", "\u00ad": "-",
        "\u00ae": "(R)", "\u00bb": ">>", "\u00c6": "AE", "\u00d0": "D",
        "\u00d7": "x", "\u00d8": "O", "\u00de": "TH", "\u00df": "ss",
        "\u00e6": "ae", "\u00f0": "d", "\u00f8": "o", "\u00fe": "th",
        "\u0110": "D", "\u0111": "d", "\u0131": "i", "\u0141": "L",
        "\u0142": "l", "\u0152": "OE", "\u0153": "oe", "\u2010": "-",
        "\u2011": "-", "\u2012": "-", "\u2013": "-", "\u2014": "-",
        "\u2015": "-", "\u2018": "'", "\u2019": "'", "\u201a": ",",
        "\u201b": "'", "\u201c": '"', "\u201d": '"', "\u201e": ",,",
        "\u201f": '"', "\u2022": "o", "\u2032": "'", "\u2033": '"',
        "\u2039": "<", "\u203a": ">", "\u2044": "/", "\u20ac": "EUR",
        "\u2190": "<-", "\u2192": "->", "\u21d0": "<=", "\u21d2": "=>",
        "\u2212": "-", "\u2215": "/", "\u2216": "\\", "\u2217": "*",
        "\u2223": "|", "\u2236": ":", "\u223c": "~", "\u2264": "<=",
        "\u2265": ">=", "\ufeff": "",
    }
    for code in range(0x80, 0xFFFF):
        char = chr(code)
        if char in table or 0xD800 <= code < 0xE000:
            continue
        text = "".join(c for c in unicodedata.normalize("NFKD", char)
                       if not unicodedata.combining(c)).replace("\u2044", "/")
        if text.isascii() and text.strip() and len(text) < 20:
            table[char] = text
    out = b""
    for char, text in sorted(table.items()):
        out += struct.pack("<HB", ord(char), len(text)) + text.encode()
    return out + b"\0\0"


def runs(base, target):
    """The changes that make target out of base."""
    changes, index = [], 0
    while index < len(target):
        value = target[index]
        if value == base[index]:
            index += 1
            continue
        length = last = 1                   # do not end in what is the same
        while index + length < len(target) and target[index + length] == value:
            length += 1
            if target[index + length - 1] != base[index + length - 1]:
                last = length
        changes.append((index, last, value))
        index += last
    return changes


def main():
    output = sys.argv[1] if len(sys.argv) > 1 else "include/charsets.db"
    with multiprocessing.Pool() as pool:
        entries = [e for e in pool.map(probe, groups(), 1) if is_simple(e)]
    by_name = {e[0][0]: e for e in entries}
    shapes = {name: shape for name, shape, _ in DOUBLE}
    bases = {name: base for name, _, base in DOUBLE}
    blob = bytearray(20)

    def add(data):
        while len(blob) % 4:
            blob.append(0)
        where = len(blob)
        blob.extend(data)
        return where

    def dense(entry, shape):
        _, firsts, seconds = SHAPES[shape]
        return [entry[2].get(a << 8 | b, NONE) for a in firsts for b in seconds]

    tables = {name: dense(by_name[name], shapes[name]) for name in set(bases.values())}
    table_at = {name: add(struct.pack("<%dH" % len(t), *t))
                for name, t in sorted(tables.items())}

    records, names, done = [], [], []
    for name, number in BUILT_IN.items():
        names += [(n, len(records)) for n in [name] + MORE_NAMES[name]]
        records.append(struct.pack("<BBH6I", 0, 0, number, *[0] * 6))

    order = [by_name[n] for n, _, _ in DOUBLE] + sorted(
        (e for e in entries if e[0][0] not in shapes), key=lambda e: e[0])
    for same, single, pairs, triples, codes, _ in order:
        name = same[0]
        single = [NONE if c is None else c for c in single]
        best, where = [(b, c) for b, c in enumerate(single) if c != NONE], 0
        for other, at in done:
            different = [(b, c) for b, c in enumerate(single) if c != other[b]]
            if len(different) < len(best):
                best, where = different, at
        at = add(struct.pack("<HH", where // 4, len(best))
                 + b"".join(struct.pack("<BH", *x) for x in best))
        assert at < 1 << 18
        done.append((single, at))

        decoded = {}                        # as the program makes it: the first wins
        for byte, char in enumerate(single):
            if char != NONE:
                decoded.setdefault(char, byte)
        kind, shape, table, change, second = 1, 0, 0, 0, 0
        if name in shapes:
            kind, base = 2, bases[name]
            shape, firsts, seconds = SHAPES[shapes[name]]
            mine = dense(by_name[name], shapes[name])
            changes = runs(tables[base][: len(mine)], mine)
            table = table_at[base]
            change = add(struct.pack("<H", len(changes))
                         + b"".join(struct.pack("<3H", *c) for c in changes))
            print(name, len(changes), "changes")
            for index, char in enumerate(mine):
                if char != NONE:
                    code = firsts[index // len(seconds)] << 8 | seconds[index % len(seconds)]
                    decoded.setdefault(char, code)
            left = {k: v for k, v in pairs.items() if k >> 8 not in firsts
                    or k & 0xFF not in seconds}
            if triples:
                second = add(struct.pack("<8836H", *(
                    triples.get(a << 8 | b, NONE) for a in seconds for b in seconds)))
                for code, char in sorted(triples.items()):
                    decoded.setdefault(char, 0x8F0000 | code)
            pairs = left
        pair = 0
        if pairs:
            pair = add(struct.pack("<H", len(pairs))
                       + b"".join(struct.pack("<HH", *p) for p in sorted(pairs.items())))
            for code, char in sorted(pairs.items()):
                decoded.setdefault(char, code)
        if name == "GB18030":
            codes = {c: v for c, v in codes.items() if v < 1 << 16 or c in decoded}
        extras = [(c, codes[c] | 1 << 24 if c in codes else 0) for c in sorted({*codes, *decoded})
                  if codes.get(c) != decoded.get(c)]
        extra = 0
        if extras:
            extra = add(struct.pack("<H", len(extras))
                        + b"".join(struct.pack("<HI", *x) for x in extras))
        if len(extras) + len(pairs) > 60:
            print(name, len(pairs), "pairs", len(extras), "extras")
        names += [(n, len(records)) for n in same]
        records.append(struct.pack("<BBH6I", kind, shape, 1 if name == "GB18030" else 0,
                                   at, pair, extra, table, change, second))

    four = by_name["GB18030"][5]
    ranges = [(n, c) for n, c in sorted(four.items()) if four.get(n - 1, -2) + 1 != c]
    ranges += [(n, NONE) for n in range(39420) if n not in four and (n - 1 in four or n == 0)]
    range_at = add(struct.pack("<H", len(ranges))
                   + b"".join(struct.pack("<HH", *r) for r in sorted(ranges)))
    print("GB18030", len(ranges), "ranges")
    translit_at = add(translit())
    name_at = add(b"".join(n.encode() + b"\0" + bytes([i]) for n, i in sorted(names)) + b"\0")
    encoding_at = add(b"".join(records))
    assert len(records) < 256
    struct.pack_into("<5I", blob, 0, name_at, encoding_at, range_at, translit_at, len(records))
    with open(output, "wb") as file:
        file.write(blob)
    print(len(records), "encodings", len(names), "names", len(blob), "bytes")


if __name__ == "__main__":
    main()
