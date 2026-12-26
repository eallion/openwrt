#!/usr/bin/env python3
"""Convert gettext .po catalogs to LuCI .lmo binary catalogs.

This is a small dependency-free reimplementation of OpenWrt LuCI's po2lmo
(matching its on-disk format, order and hash function).
"""
from __future__ import annotations

import struct
import sys


def sfh_hash(data: bytes, init: int) -> int:
    length = len(data)
    if length <= 0:
        return 0
    mask = 0xFFFFFFFF
    h = init & mask
    rem = length & 3
    n = length >> 2
    pos = 0
    for _ in range(n):
        h = (h + (data[pos] | (data[pos + 1] << 8))) & mask
        tmp = (((data[pos + 2] | (data[pos + 3] << 8)) << 11) ^ h) & mask
        h = ((h << 16) ^ tmp) & mask
        pos += 4
        h = (h + (h >> 11)) & mask
    if rem == 3:
        h = (h + (data[pos] | (data[pos + 1] << 8))) & mask
        h ^= (h << 16) & mask
        signed = data[pos + 2] if data[pos + 2] < 128 else data[pos + 2] - 256
        h = (h ^ ((signed << 18) & mask)) & mask
        h = (h + (h >> 11)) & mask
    elif rem == 2:
        h = (h + (data[pos] | (data[pos + 1] << 8))) & mask
        h ^= (h << 11) & mask
        h = (h + (h >> 17)) & mask
    elif rem == 1:
        signed = data[pos] if data[pos] < 128 else data[pos] - 256
        h = (h + signed) & mask
        h ^= (h << 10) & mask
        h = (h + (h >> 1)) & mask
    h ^= (h << 3) & mask
    h = (h + (h >> 5)) & mask
    h ^= (h << 4) & mask
    h = (h + (h >> 17)) & mask
    h ^= (h << 25) & mask
    h = (h + (h >> 6)) & mask
    return h & mask


def parse_po_value(line: str) -> bytes:
    """Extract and unquote one PO string line, following po2lmo.c."""
    in_quote = False
    esc = False
    out = bytearray()
    for ch in line:
        if not in_quote:
            if ch == '"':
                in_quote = True
            continue
        if esc:
            if ch in ('"', '\\'):
                # po2lmo drops the backslash before quote/backslash
                out[-1:] = ch.encode('utf-8')
            else:
                out.extend(ch.encode('utf-8'))
            esc = False
        elif ch == '\\':
            out.extend(b'\\')
            esc = True
        elif ch == '"':
            break
        else:
            out.extend(ch.encode('utf-8'))
    if not in_quote:
        return b''
    return bytes(out)


def parse_po(path: str):
    messages = []
    msg = {'ctxt': None, 'id': None, 'id_plural': None, 'val': {}, 'field': None}
    last_field = None

    def flush():
        nonlocal msg
        if msg['id'] is not None or msg['val']:
            messages.append(msg)
        msg = {'ctxt': None, 'id': None, 'id_plural': None, 'val': {}, 'field': None}

    def set_field(field, data):
        nonlocal msg
        if field == 'ctxt':
            msg['ctxt'] = (msg['ctxt'] or b'') + data
        elif field == 'id':
            msg['id'] = (msg['id'] or b'') + data
        elif field == 'id_plural':
            msg['id_plural'] = (msg['id_plural'] or b'') + data
        else:
            idx = int(field[1:]) if field.startswith('v') else 0
            msg['val'][idx] = msg['val'].get(idx, b'') + data
        msg['field'] = field

    with open(path, 'r', encoding='utf-8') as fh:
        for raw in fh:
            line = raw.rstrip('\n').rstrip('\r')
            if line == '':
                if msg['id'] is not None or msg['val'] or msg['ctxt'] is not None:
                    flush()
                last_field = None
                continue
            if line.startswith('#'):
                continue
            if line.startswith('msgctxt '):
                if msg['id'] is not None or msg['val']:
                    flush()
                else:
                    msg['ctxt'] = None
                set_field('ctxt', parse_po_value(line[len('msgctxt '):]))
                last_field = 'ctxt'
            elif line.startswith('msgid_plural '):
                msg['id_plural'] = parse_po_value(line[len('msgid_plural '):])
                msg['field'] = 'id_plural'
                last_field = 'id_plural'
            elif line.startswith('msgid '):
                if msg['id'] is not None or msg['val']:
                    flush()
                else:
                    msg['id'] = None
                set_field('id', parse_po_value(line[len('msgid '):]))
                last_field = 'id'
            elif line.startswith('msgstr['):
                rb = line.find(']')
                idx = int(line[len('msgstr['):rb])
                msg['val'][idx] = parse_po_value(line[rb + 1:].lstrip())
                msg['field'] = ('v', idx)
                last_field = ('v', idx)
            elif line.startswith('msgstr '):
                msg['val'][0] = parse_po_value(line[len('msgstr '):])
                msg['field'] = ('v', 0)
                last_field = ('v', 0)
            elif line.lstrip().startswith('"'):
                if last_field is not None:
                    if isinstance(last_field, tuple):
                        idx = last_field[1]
                        msg['val'][idx] = msg['val'].get(idx, b'') + parse_po_value(line)
                    else:
                        if last_field == 'ctxt':
                            msg['ctxt'] = (msg['ctxt'] or b'') + parse_po_value(line)
                        elif last_field == 'id':
                            msg['id'] = (msg['id'] or b'') + parse_po_value(line)
                        elif last_field == 'id_plural':
                            msg['id_plural'] = (msg['id_plural'] or b'') + parse_po_value(line)
    flush()
    return messages


def compile_lmo(po_path: str, lmo_path: str) -> None:
    messages = parse_po(po_path)
    data = bytearray()
    entries = []  # (key_id, val_id, offset, length)

    def align4(buf: bytearray):
        while len(buf) % 4:
            buf.append(0)

    for msg in messages:
        ctxt = msg['ctxt']
        mid = msg['id']
        id_plural = msg['id_plural']
        vals = msg['val']
        if mid and vals.get(0):
            plural_max = max(vals.keys()) if vals else 0
            if id_plural is None:
                plural_max = 0
            for i in range(plural_max + 1):
                val = vals.get(i)
                if not val:
                    continue
                if ctxt is not None and id_plural is not None:
                    key = ctxt + b'\x01' + mid + b'\x02' + str(i).encode()
                elif ctxt is not None:
                    key = ctxt + b'\x01' + mid
                elif id_plural is not None:
                    key = mid + b'\x02' + str(i).encode()
                else:
                    key = mid
                key_id = sfh_hash(key, len(key))
                val_id = sfh_hash(val, len(val))
                if key_id == val_id:
                    continue
                val_id_field = (plural_max if id_plural is not None else 0) + 1
                entries.append((key_id, val_id_field, len(data), len(val)))
                data.extend(val)
                align4(data)
        elif vals.get(0):
            # Header: extract Plural-Forms line
            for part in vals[0].split(b'\\n'):
                if part.startswith(b'Plural-Forms: '):
                    formula = part[len(b'Plural-Forms: '):]
                    entries.append((0, 0, len(data), len(formula)))
                    data.extend(formula)
                    align4(data)
                    break

    index_offset = len(data)
    entries.sort(key=lambda e: e[0])
    for key_id, val_id, off, length in entries:
        data.extend(struct.pack('>IIII', key_id, val_id, off, length))
    data.extend(struct.pack('>I', index_offset))

    with open(lmo_path, 'wb') as out:
        out.write(data)


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit('usage: po2lmo.py input.po output.lmo')
    compile_lmo(sys.argv[1], sys.argv[2])
