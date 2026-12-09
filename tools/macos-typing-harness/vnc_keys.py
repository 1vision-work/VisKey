# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""Key presses into a Tart VM through Virtualization.framework's VNC server (`tart run --vnc-experimental`).

That server feeds the VM's virtual keyboard, so the guest sees a real HID device: a key held with
{KD:a} is down for the window server, which then marks a later key-down with the same key code as an
autorepeat. Keys posted inside the guest with CGEventPost (VKDrive) never count as held, so they
cannot reproduce "the text VisKey sent arrived as a repeat of the held A and was dropped".

Tokens (a subset of VKDrive's): plain characters, {KD:c} / {KU:c} (key c down / up alone),
{SLEEP:ms}. Upper-case letters and shifted US symbols are typed with a real Shift press.
DES for the VNC password comes from /usr/bin/openssl (LibreSSL), so no Python package is needed.
"""
import re, socket, struct, subprocess, time

SHIFT_L = 0xffe1
SHIFTED = dict(zip('~!@#$%^&*()_+{}|:"<>?', '`1234567890-=[]\\;\',./'))


def _des(key8, data):
    return subprocess.run(['/usr/bin/openssl', 'enc', '-des-ecb', '-nopad', '-K', key8.hex()],
                          input=data, capture_output=True, check=True).stdout


def _recv(s, n):
    b = b''
    while len(b) < n:
        c = s.recv(n - len(b))
        if not c:
            raise ConnectionError('VNC server closed the connection')
        b += c
    return b


class VNCKeys:
    def __init__(self, url):
        m = re.match(r'vnc://(?::([^@]*)@)?([\w.]+):(\d+)', url)
        if not m:
            raise ValueError(f'not a vnc:// URL: {url}')
        pw, host, port = m.group(1) or '', m.group(2), int(m.group(3))
        s = self.s = socket.create_connection((host, port), timeout=10)
        _recv(s, 12)
        s.sendall(b'RFB 003.008\n')
        types = _recv(s, _recv(s, 1)[0])
        if 2 in types:   # VNC authentication: DES of the challenge, key = password with bits reversed
            s.sendall(b'\x02')
            key = bytes(int(f'{b:08b}'[::-1], 2) for b in pw.encode()[:8].ljust(8, b'\0'))
            s.sendall(_des(key, _recv(s, 16)))
        elif 1 in types:
            s.sendall(b'\x01')
        else:
            raise ConnectionError(f'no supported VNC security type in {list(types)}')
        if struct.unpack('>I', _recv(s, 4))[0] != 0:
            raise ConnectionError('VNC authentication failed')
        s.sendall(b'\x01')                                   # ClientInit: shared
        init = _recv(s, 24)
        _recv(s, struct.unpack('>I', init[20:24])[0])        # desktop name

    def key(self, sym, down):
        self.s.sendall(struct.pack('>BBxxI', 4, 1 if down else 0, sym))

    def tap(self, ch, hold):
        base, shift = ch, False
        if ch in SHIFTED:
            base, shift = SHIFTED[ch], True
        elif ch.isupper():
            base, shift = ch.lower(), True
        sym = ord(base)
        if shift:
            self.key(SHIFT_L, True)
        self.key(sym, True)
        time.sleep(hold)
        self.key(sym, False)
        if shift:
            self.key(SHIFT_L, False)

    def play(self, keys, delay_ms=30, hold_ms=20):
        """Plays a token string; plain characters are pressed for hold_ms, then delay_ms passes."""
        i = 0
        while i < len(keys):
            if keys[i] == '{':
                j = keys.index('}', i)
                t, i = keys[i + 1:j], j + 1
                if (t.startswith('KD:') or t.startswith('KU:')) and len(t) == 4:
                    self.key(ord(t[3]), t.startswith('KD:'))
                    time.sleep(delay_ms / 1000)
                elif t.startswith('SLEEP:'):
                    time.sleep(int(t[6:]) / 1000)
                else:
                    raise ValueError(f'token {{{t}}} is not supported over VNC')
            else:
                self.tap(keys[i], hold_ms / 1000)
                time.sleep(delay_ms / 1000)
                i += 1
