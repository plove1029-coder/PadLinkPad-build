import base64, json, math, os, signal, socketserver, struct, subprocess, sys, threading, time, zlib

OUT = sys.argv[1]
PORT = 45991
lock = threading.RLock()


def log(s):
    with lock, open(os.path.join(OUT, "laptop.log"), "a", encoding="utf-8") as f:
        f.write(f"{time.time():.3f} {s}\n")


def row(k, id, name, vol, mute=False, canMute=True, enabled=True, note="", on=None, canSwitch=None, busy=None):
    return dict(k=k, id=id, name=name, vol=vol, mute=mute, canMute=canMute, enabled=enabled, note=note, on=on, canSwitch=canSwitch, busy=busy)


def fresh(air=True):
    """폰이 AirPlay로 보내는 동안(air)은 맨 위가 그 폰이고 기기 줄에는 없다. 평소에는 「모두」(노트북 SoundHub.TopRow·Devices, 12-23)"""
    return [
        row("air", "", "iPhone 13 Pro", 80, note="AirPlay") if air else row("master", "", "모두", 56),
        row("laptop", "", "Laptop 14 (스피커)", 95),
        row("dev", "iPad A", "iPad Pro (BT SPEAKER III)", 35, on=True, canSwitch=True, busy=False),
        *([] if air else [row("dev", "iPhone B", "iPhone 13 Pro", 0, canMute=False, enabled=False, note="꺼짐", on=False, canSwitch=True, busy=False)]),
        row("dev", "iPhone C", "iPhone SE", 0, canMute=False, enabled=False, note="꺼짐", on=False, canSwitch=True, busy=False),
        row("app", "music", "Apple Music", 100),
        row("app", "browser", "Browser (lite)", 100),
    ]


rows = fresh()
music = dict(state="playing", base=42.0, at=time.time())
counts = {}
links = []  # 붙어 있는 LINK들(노트북이 먼저 말을 걸 때)
files = {}  # 보낸다고 알린 파일: 번호 → (바이트, 걸릴 초)


def save():
    tmp = os.path.join(OUT, "state.tmp")
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump({"rows": rows, "music": music["state"], "counts": counts}, f, ensure_ascii=False)
    os.replace(tmp, os.path.join(OUT, "state.json"))


def find(k, id):
    return next((r for r in rows if r["k"] == k and r["id"] == id), None)


def switch(r, on):
    r.update(busy=True, note="켜는 중이에요" if on else "끄는 중이에요")

    def done():
        with lock:
            r.update(busy=False, on=on, enabled=on, canMute=on, vol=40 if on else 0, note="" if on else "꺼짐")
            save()
    threading.Timer(2.0, done).start()


def mix(a):
    if a[0] != "GET":
        id = "" if a[2] == "-" else base64.b64decode(a[2]).decode()
        r = find(a[1], id)
        if r and a[0] == "SET": r["vol"] = int(a[3])
        if r and a[0] == "MUTE": r["mute"] = a[3] == "1"
        if r and a[0] == "SWITCH": switch(r, a[3] == "1")
        save()
    return json.dumps({"rows": rows}, ensure_ascii=False).encode()


def png(n=600):
    raw = b"".join(b"\0" + b"".join(bytes((40 + 150 * x // n, 60 + 60 * y // n, 150 - 90 * x // n)) for x in range(n)) for y in range(n))
    def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", n, n, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


ART = base64.b64encode(png()).decode()
TITLE, ARTIST = "Paper Boats", "The Placeholders — Test Pressing"
LINES = ["첫째 줄은 짧게", "둘째 줄은 조금 더 길게 이어서 불러요", "Third line in English", "", "넷째 줄", "다섯째 줄은 화면 끝까지 닿아서 두 줄로 접힐 만큼 길게 적어 봐요",
         "여섯째 줄", "일곱째 줄", "여덟째 줄", "아홉째 줄", "열째 줄"]


def now():
    pos = music["base"] + (time.time() - music["at"] if music["state"] == "playing" else 0)
    return dict(ok=True, running=True, state=music["state"], title=TITLE, artist=ARTIST, pos=pos % 200, dur=200.0, lag=0.0, fresh=True, srv=0.001)


def play(on):
    music.update(base=now()["pos"], at=time.time(), state="playing" if on else "paused")
    save()


def musical(a):
    key = f"{TITLE}|{ARTIST}"
    if a[0] == "KEY":
        if a[1] == "toggle": play(music["state"] != "playing")
        return now()
    if a[0] == "SEEK": music.update(base=float(a[1]), at=time.time())
    if a[0] in ("NOW", "SEEK"): return now()
    if a[0] == "ART": return dict(ok=True, key=key, img=ART)
    if a[0] == "MODES": return dict(ok=True, shuffle=False, repeat="off")
    if a[0] == "LYRICS": return dict(ok=True, key=key, lines=LINES, times=[30.0 + 6 * i for i in range(len(LINES))], words=[])
    return None


class Client(socketserver.StreamRequestHandler):
    def ok(self, body):
        self.wfile.write(f"OK {len(body)}\n".encode() + body)

    def frame(self, kind, body):
        self.wfile.write(bytes([kind]) + struct.pack(">I", len(body)) + body)

    def handle(self):
        try:
            self.answer()
        except (OSError, ValueError, IndexError) as e:
            log(f"끊김 {type(e).__name__}")

    def answer(self):
        a = self.rfile.readline().decode("utf-8", "replace").split()
        if len(a) < 3 or a[0] != "PL1" or a[1] != "check":
            self.wfile.write(b"NO\n"); return
        cmd, rest = a[2], a[3:]
        quiet = cmd == "PING" or cmd == "MIX" and rest[0] == "GET" or cmd == "MUSIC" and rest[0] == "NOW"
        with lock: counts[cmd] = counts.get(cmd, 0) + 1
        if not quiet: log(" ".join(a[2:])[:160])
        if cmd == "MIX":
            with lock: body = mix(rest)
            self.ok(body)
        elif cmd == "MUSIC":
            r = musical(rest)
            if r is None: self.wfile.write(b"NO\n")
            else: self.ok(json.dumps(r, ensure_ascii=False).encode())
        elif cmd == "SEND":
            with lock: save()  # 시험이 요청 수를 센다(목록을 열면 1 list, 안 고르고 닫으면 0 left)
            time.sleep(4 if rest[0] == "1" else 1)
            self.ok(("1 소리 출력에서 「LAPTOP-ABC1234」를 고르세요" if rest[0] == "1" else "1 보내기를 끝냈어요").encode())
        elif cmd == "SENDVOL":
            self.ok(b"1")
        elif cmd == "GETF":
            size, sec = files.get(int(rest[0]), (0, 0))
            if not sec: self.wfile.write(b"NO\n"); return
            self.wfile.write(f"OK {size}\n".encode())
            for i in range(steps := int(sec * 10)):
                self.wfile.write(b"\0" * (size * (i + 1) // steps - size * i // steps))
                time.sleep(0.1)
        elif cmd == "LINK":
            self.link()
        elif cmd == "LISTEN":
            self.listen()
        else:
            self.wfile.write(b"NO\n")

    def link(self):
        self.wfile.write(b"OK\n")
        self.frame(1, b'{"app":"PadLink"}')
        log("LINK 붙음")
        links.append(self)
        end = threading.Event()

        def beat():
            while not end.wait(15):
                try: self.frame(0, b"")
                except OSError: return
        threading.Thread(target=beat, daemon=True).start()
        try:
            while len(h := self.rfile.read(5)) == 5:
                body = self.rfile.read(struct.unpack(">I", h[1:])[0])
                if h[0] == 3: log("앱 기록 " + body.decode("utf-8", "replace")[:200])  # PIP 켜짐·실패, 소리 쉼처럼 앱이 노트북에 알리는 것
        finally:
            end.set()
            links.remove(self)

    def listen(self):
        self.wfile.write(b"OK\n")
        self.frame(10, b"300")
        stop = threading.Event()

        def tone():
            n, rate, size = 0, 48000, 480
            for _ in range(2):
                try: self.frame(6, struct.pack(">qIB", 0, rate, 2) + b"\0")
                except OSError: return
                time.sleep(0.5)
            t0 = time.monotonic()
            while not stop.is_set():
                due = t0 + n * size / rate
                if (w := due - time.monotonic()) > 0: time.sleep(w)
                pcm = b"".join(struct.pack("<hh", v, v) for v in (int(3000 * math.sin(2 * math.pi * 440 * (n * size + i) / rate)) for i in range(size)))
                try: self.frame(6, struct.pack(">qIB", int(due * 1e6), rate, 2) + pcm)
                except OSError: return
                n += 1
        threading.Thread(target=tone, daemon=True).start()
        try:
            while line := self.rfile.readline():
                a = line.decode("utf-8", "replace").split()
                if a and a[0] == "Q": self.frame(3, struct.pack(">qq", int(a[1]), int(time.monotonic() * 1e6)))
                elif a and a[0] == "S": log("앱 " + line.decode("utf-8", "replace").strip()[:200])
        finally:
            stop.set()
            log("LISTEN 끝")


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


video = None


def order(line):
    global video, rows
    a = line.split()
    log("시험: " + line)
    if a[0] == "record":
        udid = open(os.path.join(OUT, "udid")).read().strip()
        path = os.path.join(OUT, "shots", a[1] + ".mp4")
        video = subprocess.Popen(["xcrun", "simctl", "io", udid, "recordVideo", "--codec=h264", "--force", path],
                                 stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        video.stderr.readline()  # 「Recording started」가 나올 때까지
    elif a[0] == "stop" and video:
        video.send_signal(signal.SIGINT)
        video.wait(timeout=30)
        video = None
    elif a[0] == "vol":
        with lock:
            r = find(a[1], "" if a[2] == "-" else a[2])
            r["vol"] = int(a[3])
            save()
    elif a[0] == "air":
        with lock:
            rows = fresh(air=False)
            save()
    elif a[0] == "file":
        id = len(files) + 1
        files[id] = (int(a[1]), float(a[2]))
        for c in list(links):
            c.frame(6, json.dumps(dict(id=id, name=" ".join(a[3:]), size=int(a[1])), ensure_ascii=False).encode())
    elif a[0] == "reset":
        with lock:
            rows = fresh()
            music.update(state="playing", base=42.0, at=time.time())
            save()


def orders():
    d = os.path.join(OUT, "cmd")
    while True:
        for name in sorted(os.listdir(d)):
            if name.endswith(".txt"):
                p = os.path.join(d, name)
                try: order(open(p, encoding="utf-8").read().strip())
                except Exception as e: log(f"시험 부탁 실패: {type(e).__name__} {e}")
                os.remove(p)
        time.sleep(0.02)


if __name__ == "__main__":
    os.makedirs(os.path.join(OUT, "cmd"), exist_ok=True)
    os.makedirs(os.path.join(OUT, "shots"), exist_ok=True)
    save()
    threading.Thread(target=orders, daemon=True).start()
    log("가짜 노트북 켜짐")
    Server(("127.0.0.1", PORT), Client).serve_forever()
