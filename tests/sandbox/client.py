"""A browser under test and a DevTools client, with nothing to install."""
import base64
import json
import os
import signal
import socket
import struct
import subprocess
import time
import urllib.request


class Client:
    """A DevTools client in a few lines, so that this test needs nothing installed."""

    def __init__(self, port, token=""):
        self.sock = socket.create_connection(("127.0.0.1", port), 20)
        key = base64.b64encode(os.urandom(16)).decode()
        q = f"?token={token}" if token else ""
        self.sock.sendall(f"GET /devtools/browser{q} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                          f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n".encode())
        self.file = self.sock.makefile("rb")
        status = self.file.readline()
        assert b"101" in status, status
        while self.file.readline().strip():
            pass
        self.seq = 0
        self.events = []

    def message(self):
        text = b""
        while True:
            a, b = self.file.read(2)
            n = b & 127
            if n == 126:
                n = struct.unpack(">H", self.file.read(2))[0]
            elif n == 127:
                n = struct.unpack(">Q", self.file.read(8))[0]
            text += self.file.read(n)
            if a & 0x80:
                return json.loads(text)

    def send(self, method, session=None, **params):
        self.seq += 1
        m = dict(id=self.seq, method=method, params=params)
        if session:
            m["sessionId"] = session
        data = json.dumps(m).encode()
        mask = os.urandom(4)
        head = b"\x81" + (struct.pack(">BH", 254, len(data)) if len(data) > 125 else bytes([128 | len(data)]))
        self.sock.sendall(head + mask + bytes(c ^ mask[i % 4] for i, c in enumerate(data)))
        while True:
            r = self.message()
            if r.get("id") == self.seq:
                return r
            self.events.append(r)

    def page(self, url="about:blank"):
        target = self.send("Target.createTarget", url=url)["result"]["targetId"]
        return target, self.send("Target.attachToTarget", targetId=target, flatten=True)["result"]["sessionId"]

    def value(self, session, expression):
        r = self.send("Runtime.evaluate", session, expression=expression, returnByValue=True, awaitPromise=True)
        return r.get("result", {}).get("result", {}).get("value", r)

    def until(self, session, expression, want, seconds=8):
        end = time.time() + seconds
        while (got := self.value(session, expression)) != want and time.time() < end:
            time.sleep(0.05)
        return got


class Browser:
    def __init__(self, exe, env, folder, *args, token=""):
        with socket.create_server(("127.0.0.1", 0)) as s:
            self.port = s.getsockname()[1]
        self.log = open(folder / f"serve-{self.port}.log", "w+")
        extra = ["--token", token] if token else []
        self.p = subprocess.Popen([exe, "serve", "--cdp", "--port", str(self.port), *extra, *args], env=env, stdout=subprocess.DEVNULL, stderr=self.log)
        q = f"?token={token}" if token else ""
        for _ in range(400):
            try:
                urllib.request.urlopen(f"http://127.0.0.1:{self.port}/json/version{q}", timeout=5).read()
                return
            except OSError:
                if self.p.poll() is not None:
                    break
                time.sleep(0.02)
        raise RuntimeError(f"the browser did not start: {open(self.log.name).read()}")

    def children(self):
        out = subprocess.run(["/usr/bin/pgrep", "-P", str(self.p.pid)], capture_output=True, text=True).stdout
        return [int(x) for x in out.split()]

    def network_processes(self):
        """The children that hold the network of a browser context."""
        kids = self.children()
        if not kids:
            return []
        out = subprocess.run(["/bin/ps", "-o", "pid=,command=", "-p", ",".join(map(str, kids))], capture_output=True, text=True).stdout
        return [int(line.split()[0]) for line in out.splitlines() if " __network" in line]

    def page_processes(self):
        networks = self.network_processes()
        return [x for x in self.children() if x not in networks]

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.p.send_signal(signal.SIGTERM)
        try:
            self.p.wait(10)
        except subprocess.TimeoutExpired:
            self.p.kill()
            self.p.wait()
