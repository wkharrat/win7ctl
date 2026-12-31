"""Text -> PS/2 set-1 scancodes for VBoxManage keyboardputscancode, per guest keyboard layout.

VirtualBox sends physical key positions; the guest's active keyboard layout turns them into
characters. The layout configured in win7ctl (`keyboard = fr-FR | en-US`) must therefore be
the one active in the guest window that receives the keys.

Characters not on the layout table are sent as Alt+numpad ANSI codes (Alt+0nnn, cp1252),
which requires NumLock ON in the guest (win7ctl checks the LEDs before typing).
"""

LSHIFT, LCTRL, LALT = 0x2A, 0x1D, 0x38
ALTGR = (0xE0, 0x38)  # right Alt

NUMPAD = {'0': 0x52, '1': 0x4F, '2': 0x50, '3': 0x51, '4': 0x4B,
          '5': 0x4C, '6': 0x4D, '7': 0x47, '8': 0x48, '9': 0x49}

# Named keys / chords for `win7ctl key` (layout independent)
NAMED = {
    'enter': 0x1C, 'return': 0x1C, 'esc': 0x01, 'escape': 0x01, 'tab': 0x0F, 'space': 0x39,
    'backspace': 0x0E, 'bksp': 0x0E, 'delete': (0xE0, 0x53), 'del': (0xE0, 0x53),
    'insert': (0xE0, 0x52), 'home': (0xE0, 0x47), 'end': (0xE0, 0x4F),
    'pgup': (0xE0, 0x49), 'pageup': (0xE0, 0x49), 'pgdn': (0xE0, 0x51), 'pagedown': (0xE0, 0x51),
    'up': (0xE0, 0x48), 'down': (0xE0, 0x50), 'left': (0xE0, 0x4B), 'right': (0xE0, 0x4D),
    'ctrl': LCTRL, 'shift': LSHIFT, 'alt': LALT, 'altgr': ALTGR, 'win': (0xE0, 0x5B),
    'menu': (0xE0, 0x5D), 'numlock': 0x45, 'capslock': 0x3A,
    **{f'f{i}': 0x3A + i for i in range(1, 11)}, 'f11': 0x57, 'f12': 0x58,
}
MODIFIERS = {'ctrl', 'shift', 'alt', 'altgr', 'win'}


def _fr_fr():
    """French AZERTY (Windows 0000040C). Unchanged from win7ctl 0.1.0 (tests/kbd_fr-FR_v0.1.0.golden)."""
    d = {}

    def row(keys, codes, mod=None):
        for ch, sc in zip(keys, codes):
            if ch != ' ' or mod is None:
                d.setdefault(ch, (sc, mod))
    r1 = list(range(0x02, 0x0E))
    row('&é"\'(-è_çà)=', r1)
    row('1234567890°+', r1, 'shift')
    d.update({'~': None, '`': None})  # dead keys on AltGr -> Alt-code fallback
    for ch, sc in {'#': 0x04, '{': 0x05, '[': 0x06, '|': 0x07, '\\': 0x09,
                   '@': 0x0B, ']': 0x0C, '}': 0x0D}.items():
        d[ch] = (sc, 'altgr')
    row('azertyuiop', range(0x10, 0x1A))
    d['$'] = (0x1B, None); d['£'] = (0x1B, 'shift'); d['¤'] = (0x1B, 'altgr')
    row('qsdfghjklm', range(0x1E, 0x28))
    d['ù'] = (0x28, None); d['%'] = (0x28, 'shift')
    d['*'] = (0x2B, None); d['µ'] = (0x2B, 'shift')
    d['<'] = (0x56, None); d['>'] = (0x56, 'shift')
    row('wxcvbn', range(0x2C, 0x32))
    for ch, sc, mod in [(',', 0x32, None), ('?', 0x32, 'shift'), (';', 0x33, None), ('.', 0x33, 'shift'),
                        (':', 0x34, None), ('/', 0x34, 'shift'), ('!', 0x35, None), ('§', 0x35, 'shift'),
                        (' ', 0x39, None), ('\n', 0x1C, None), ('\t', 0x0F, None)]:
        d[ch] = (sc, mod)
    for ch in 'azertyuiopqsdfghjklmwxcvbn':
        d[ch.upper()] = (d[ch][0], 'shift')
    return {k: v for k, v in d.items() if v is not None}


def _en_us():
    """US QWERTY (Windows 00000409). No dead keys, no AltGr: accented letters use Alt-codes."""
    d = {}
    for keys, codes in [('`1234567890-=', [0x29, *range(0x02, 0x0E)]), ('qwertyuiop[]\\', [*range(0x10, 0x1C), 0x2B]),
                        ("asdfghjkl;'", range(0x1E, 0x29)), ('zxcvbnm,./', range(0x2C, 0x36))]:
        for ch, sc in zip(keys, codes):
            d[ch] = (sc, None)
    for low, up in zip('`1234567890-=[]\\;\',./', '~!@#$%^&*()_+{}|:"<>?'):
        d[up] = (d[low][0], 'shift')
    for ch in 'abcdefghijklmnopqrstuvwxyz':
        d[ch.upper()] = (d[ch][0], 'shift')
    d.update({' ': (0x39, None), '\n': (0x1C, None), '\t': (0x0F, None)})
    return d


# layout name -> (Windows input locale / HKL low word, char table)
LAYOUTS = {'fr-FR': (0x040C040C, _fr_fr()), 'en-US': (0x04090409, _en_us())}


def tap(sc):
    if isinstance(sc, tuple):
        return [*sc, sc[0], sc[1] | 0x80]
    return [sc, sc | 0x80]


def press(sc):
    return list(sc) if isinstance(sc, tuple) else [sc]


def release(sc):
    return [sc[0], sc[1] | 0x80] if isinstance(sc, tuple) else [sc | 0x80]


class Layout:
    def __init__(self, name):
        if name not in LAYOUTS:
            raise ValueError(f"unknown keyboard layout {name!r}: {', '.join(LAYOUTS)}")
        self.name = name
        self.hkl, self.DIRECT = LAYOUTS[name]

    def char_codes(self, ch):
        """Return the scancode list for one character, or raise ValueError."""
        if ch == '\r':
            return []
        if ch in self.DIRECT:
            sc, mod = self.DIRECT[ch]
            if mod == 'shift':
                return press(LSHIFT) + tap(sc) + release(LSHIFT)
            if mod == 'altgr':
                return press(ALTGR) + tap(sc) + release(ALTGR)
            return tap(sc)
        try:
            b = ch.encode('cp1252')
        except UnicodeEncodeError:
            raise ValueError(f"character {ch!r} (U+{ord(ch):04X}) cannot be typed (not cp1252)")
        out = press(LALT)
        for dg in f"0{b[0]:03d}":
            out += tap(NUMPAD[dg])
        return out + release(LALT)

    def needs_numlock(self, text):
        return any(c not in self.DIRECT and c != '\r' for c in text)

    def text_codes(self, text):
        out = []
        for ch in text:
            out += self.char_codes(ch)
        return out

    def chord_codes(self, spec):
        """'ctrl+s', 'alt+f4', 'win+r', 'enter' -> scancodes (letters follow the layout's positions)."""
        parts = [p.strip().lower() for p in spec.split('+') if p.strip()]
        if not parts:
            raise ValueError("empty key spec")
        *mods, key = parts
        for m in mods:
            if m not in MODIFIERS:
                raise ValueError(f"unknown modifier {m!r}")
        if key in NAMED:
            ksc = NAMED[key]
        elif len(key) == 1 and key in self.DIRECT and self.DIRECT[key][1] is None:
            ksc = self.DIRECT[key][0]
        else:
            raise ValueError(f"unknown key {key!r}")
        out = []
        for m in mods:
            out += press(NAMED[m])
        out += tap(ksc)
        for m in reversed(mods):
            out += release(NAMED[m])
        return out
