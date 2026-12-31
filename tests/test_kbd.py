#!/usr/bin/env python3
"""Offline checks of the keyboard tables (no VM needed): python3 tests/test_kbd.py"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, os.path.dirname(HERE))
import kbd

fails = 0
def check(name, ok):
    global fails
    print(('PASS  ' if ok else 'FAIL  ') + name); fails += not ok

def dump(lay):
    out = []
    chars = [bytes([b]).decode('cp1252') for b in range(256) if b not in (0x81, 0x8d, 0x8f, 0x90, 0x9d)] + ['\n', '\t', '\r']
    for ch in chars:
        try: c = ' '.join(f'{x:02x}' for x in lay.char_codes(ch))
        except ValueError: c = 'ERR'
        out.append(f'char U+{ord(ch):04X} {c}')
    specs = list(kbd.NAMED) + [f'ctrl+{k}' for k in 'abcdefghijklmnopqrstuvwxyz0123456789'] + ['alt+f4', 'win+r', 'ctrl+shift+end']
    for s in specs:
        try: c = ' '.join(f'{x:02x}' for x in lay.chord_codes(s))
        except ValueError: c = 'ERR'
        out.append(f'chord {s} {c}')
    return out

fr, us = kbd.Layout('fr-FR'), kbd.Layout('en-US')
golden = open(os.path.join(HERE, 'kbd_fr-FR_v0.1.0.golden')).read().splitlines()
check(f'fr-FR identical to v0.1.0 for {len(golden)} chars/chords', dump(fr) == golden)
ascii_ = [chr(c) for c in range(0x20, 0x7F)]
check('en-US: all printable ASCII typed directly', all(c in us.DIRECT for c in ascii_))
check('en-US: no AltGr', all(m != 'altgr' for _, m in us.DIRECT.values()))
keys = [v for k, v in us.DIRECT.items()]
check('en-US: one character per key+modifier', len(keys) == len(set(keys)))
check('en-US: ctrl+a is the QWERTY A key (0x1e)', us.chord_codes('ctrl+a') == [0x1d, 0x1e, 0x9e, 0x9d])
check('fr-FR: ctrl+a is the AZERTY A key (0x10)', fr.chord_codes('ctrl+a') == [0x1d, 0x10, 0x90, 0x9d])
check('en-US: é via Alt+0233', us.char_codes('é') == [0x38, 0x52, 0xd2, 0x50, 0xd0, 0x51, 0xd1, 0x51, 0xd1, 0xb8])
try: kbd.Layout('de-DE'); check('unknown layout refused', False)
except ValueError: check('unknown layout refused', True)
sys.exit(fails)
