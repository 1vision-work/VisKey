#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""Evaluates a JavaScript expression in the first page of a Chromium/Electron app started with
--remote-debugging-port (stdlib only: runs in a bare test VM).

  python3 cdp_eval.py 9333 'document.title'          (renderer page)
  python3 cdp_eval.py 9229 '1+1' node                (Electron main process started with --inspect)
Prints the JSON value. Used by the harness to read an editor's text without Accessibility and to
keep the renderer or main process busy the way a loaded machine does.
"""
import base64, json, os, socket, struct, sys, urllib.request


def ws_connect(url):
    host_port, path = url[len('ws://'):].split('/', 1)
    host, port = host_port.split(':')
    s = socket.create_connection((host, int(port)), timeout=30)
    key = base64.b64encode(os.urandom(16)).decode()
    s.sendall((f'GET /{path} HTTP/1.1\r\nHost: {host_port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n'
               f'Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n').encode())
    buf = b''
    while b'\r\n\r\n' not in buf:
        buf += s.recv(4096)
    return s


def ws_send(s, text):
    data = text.encode()
    hdr = bytearray([0x81])
    n = len(data)
    if n < 126:
        hdr.append(0x80 | n)
    elif n < 65536:
        hdr.append(0x80 | 126)
        hdr += struct.pack('>H', n)
    else:
        hdr.append(0x80 | 127)
        hdr += struct.pack('>Q', n)
    mask = os.urandom(4)
    s.sendall(bytes(hdr) + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(data)))


def recv_exact(s, n):
    b = b''
    while len(b) < n:
        c = s.recv(n - len(b))
        if not c:
            raise EOFError
        b += c
    return b


def ws_recv(s):
    msg = b''
    while True:
        h = recv_exact(s, 2)
        fin, n = h[0] & 0x80, h[1] & 0x7f
        if n == 126:
            n = struct.unpack('>H', recv_exact(s, 2))[0]
        elif n == 127:
            n = struct.unpack('>Q', recv_exact(s, 8))[0]
        msg += recv_exact(s, n)
        if fin:
            return msg.decode('utf-8', 'replace')


def evaluate(port, expr, kind='page'):
    pages = json.load(urllib.request.urlopen(f'http://localhost:{port}/json'))
    page = next(p for p in pages if p.get('type') == kind)
    s = ws_connect(page['webSocketDebuggerUrl'])
    ws_send(s, json.dumps(dict(id=1, method='Runtime.evaluate',
                               params=dict(expression=expr, returnByValue=True, awaitPromise=True))))
    while True:
        m = json.loads(ws_recv(s))
        if m.get('id') == 1:
            return m.get('result', {}).get('result', {}).get('value')


if __name__ == '__main__':
    print(json.dumps(evaluate(int(sys.argv[1]), sys.argv[2], *sys.argv[3:4]), ensure_ascii=False))
