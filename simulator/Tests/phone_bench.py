#!/usr/bin/env python3
"""Tests a real Android phone against the pretend glasses over Bluetooth.

Plug the phone in, unlock it, open Graphite and allow Bluetooth. Then run:
  python3 simulator/Tests/phone_bench.py speed faults background locked

For an iPhone, connect by hand when it asks, and lock the phone by hand after the speed test:
  python3 simulator/Tests/phone_bench.py manual speed locked
"""
import json, os, re, statistics, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.environ.get("GLASSES_APP", ROOT + "/build/Pretend glasses.app")
ADB = os.path.expanduser("~/Library/Android/sdk/platform-tools/adb")
PKG = "com.graphiteglasses.app"


def adb(*a):
    return subprocess.run([ADB, *a], capture_output=True, text=True).stdout


class Glasses:
    def __init__(self):
        d = tempfile.mkdtemp()
        self.fifo, self.out = d + "/in", d + "/out"
        os.mkfifo(self.fifo)
        open(self.out, "w").close()
        self.w = os.fdopen(os.open(self.fifo, os.O_RDWR), "w", buffering=1)
        subprocess.run(["open", "-n", "--stdin", self.fifo, "--stdout", self.out, APP, "--args", "--bench"], check=True)
        self.r, self.buf, self.log = open(self.out), "", []

    def say(self, *words):
        self.w.write(" ".join(map(str, words)) + "\n")

    def read(self):
        self.buf += self.r.read()
        *lines, self.buf = self.buf.split("\n")
        new = [(float(t), e) for t, e in (l.split(" ", 1) for l in lines if l)]
        self.log += new
        return new

    def wait(self, pattern, seconds=12):
        """Returns the events up to and including the match, or None."""
        seen, end = [], time.time() + seconds
        while time.time() < end:
            for i, e in enumerate(self.read()):
                seen.append(e)
            for i, e in enumerate(seen):
                if re.match(pattern, e[1]):
                    return seen[: i + 1]
            time.sleep(0.01)
        return None

    def quiet(self, seconds):
        """Everything that happens during the next seconds."""
        self.read()
        time.sleep(seconds)
        return [e for _, e in self.read()]

    def press(self, ms=500):
        self.read()
        self.say("PRESS")
        self.say("RELEASE", ms)

    def turn(self, ms=500, seconds=15):
        """One press. Returns (time to the sound, steps) or None when nothing plays."""
        self.press(ms)
        ev = self.wait("NOTE Finished|LINK 0", seconds)
        play = ev and next((e for _, e in ev if e.startswith("PLAY")), None)
        if not play:
            return None
        at = {}
        for t, e in ev:
            at.setdefault(e.split()[1] if e.startswith("STAGE") else e.split()[0], t)
        return float(play.split()[1]), at


class Phone:
    def screen(self):
        x = subprocess.run([ADB, "exec-out", "uiautomator", "dump", "/dev/tty"], capture_output=True, text=True).stdout
        return {m[0]: tuple(map(int, m[1:])) for m in
                re.findall(r'text="([^"]+)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', x)}

    def wait(self, *texts, seconds=20):
        end = time.time() + seconds
        while time.time() < end:
            s = self.screen()
            hit = next((t for t in texts if t in s), None)
            if hit:
                return hit
        return None

    def tap(self, text):
        assert PKG in adb("shell", "dumpsys", "window", "displays").split("mCurrentFocus")[1][:200], "Graphite is not on screen"
        x0, y0, x1, y1 = self.screen()[text]
        adb("shell", "input", "tap", str((x0 + x1) // 2), str((y0 + y1) // 2))

    def connect(self, g):
        """Connects from whatever screen the app is on. Returns seconds taken, or None."""
        for _ in range(3):
            s = self.screen()
            if "Connected" in s:
                return 0
            start = time.time()
            g.read()
            if "Connect" in s:
                self.tap("Connect")
            elif self.wait("Choose your glasses", seconds=15):
                names = [t for t in self.screen() if t not in ("Graphite", "Choose your glasses", "Keep them on and close to your phone")]
                self.tap(names[0] if names else "Graphite")
            else:
                return None
            if g.wait("LINK 1", 17):
                return time.time() - start
        return None


def summary(name, times, asked):
    ok = sorted(t for t in times if t is not None)
    if not ok:
        print(f"{name}: 0 of {asked} played")
        return
    p95 = ok[max(0, -(-95 * len(ok) // 100) - 1)]
    print(f"{name}: {len(ok)} of {asked} played, middle {statistics.median(ok):.2f} s, fastest {ok[0]:.2f}, p95 {p95:.2f}, slowest {ok[-1]:.2f}")


def check(name, ok, detail=""):
    print(("PASS " if ok else "FAIL ") + name + (f" ({detail})" if detail else ""), flush=True)


def speed(g, p):
    for ms, n in ((500, 30), (3000, 5), (8000, 3)):
        runs = [g.turn(ms, 40) for _ in range(n)]
        summary(f"Held {ms / 1000:g} s", [r and r[0] for r in runs], n)
        good = [r[1] for r in runs if r]
        if good:
            m = lambda a, b: statistics.median(x[b] - x[a] for x in good)
            print(f"   sending the voice {m('sending', 'waiting'):.2f} s, first reply piece after {m('waiting', 'receiving'):.2f} s, rest of the reply {m('receiving', 'playing'):.2f} s", flush=True)


def faults(g, p):
    def again(name):
        r = g.turn()
        check(name, r is not None, f"{r[0]:.2f} s" if r else "nothing played")

    g.say("LOSEREPLY", *range(20, 30)); again("10 reply pieces lost")
    g.say("LOSEREPLY", 0); again("first reply piece lost")
    g.say("LOSEREPLY", 165); again("last reply piece lost")
    g.say("LOSEVOICE", 0, 7, 49); again("3 voice pieces lost")

    g.press(); g.wait("STAGE receiving")
    for _ in range(5):
        g.press(200)
    ev = g.wait("NOTE Finished", 15) or []
    plays = sum(e.startswith("PLAY") for _, e in ev)
    check("pressing 5 more times mid-reply plays only the last one", plays == 1, f"{plays} played")

    for name, act, back in (
        ("glasses switched off mid-reply", lambda: g.say("POWER 0"), lambda: g.say("POWER 1")),
        ("glasses go silent mid-reply", lambda: g.say("SILENT 1"), lambda: g.say("SILENT 0")),
        ("Disconnect tapped mid-reply", lambda: p.tap("Disconnect"), lambda: None),
    ):
        if name.startswith("Disconnect"):
            g.press(8000); g.wait("STAGE sending")
        else:
            g.press(); g.wait("STAGE receiving")
        act()
        t = time.time()
        seen = p.wait("Ready to connect", "Looking for your glasses", seconds=15)
        told = [x for x in p.screen() if x not in ("Graphite", "Ready to connect", "Connect", "Choose other glasses")]
        check(name + ": the phone notices", seen is not None, f"{time.time() - t:.1f} s, says {told}")
        back()
        took = p.connect(g)
        check(name + ": connects again", took is not None, f"{took:.1f} s" if took is not None else str(list(p.screen())))
        if took is None:
            return
        late = g.quiet(3)
        check(name + ": the old reply stays dead", not any(e.startswith("PLAY") for e in late))
        again(name + ": a new press works")

    g.press(); g.wait("STAGE receiving")
    adb("shell", "am", "force-stop", PKG)
    check("app killed mid-reply: the glasses notice", g.wait("LINK 0", 15) is not None)
    adb("shell", "am", "start", "-n", PKG + "/.MainActivity")
    took = p.connect(g)
    check("app killed mid-reply: connects again", took is not None)
    again("app killed mid-reply: a new press works")


def background(g, p):
    adb("shell", "input", "keyevent", "KEYCODE_HOME")
    for wait in (2, 20, 60):
        time.sleep(wait)
        r = g.turn()
        check(f"another app open, after {wait} s more", r is not None, f"{r[0]:.2f} s" if r else "nothing played")
    adb("shell", "am", "start", "-n", PKG + "/.MainActivity")
    print("phone says", list(p.screen()))


def iphone_locked():
    f = tempfile.mktemp(suffix=".json")
    subprocess.run(["xcrun", "devicectl", "device", "info", "lockState", "--device", os.environ["IPHONE"], "--json-output", f], capture_output=True)
    try:
        return json.load(open(f))["result"]["passcodeRequired"]
    except (OSError, KeyError):
        return False


def locked(g, p):
    if "manual" in sys.argv:
        print("Lock the phone now. You have 15 minutes.", flush=True)
        end = time.time() + 900
        while not iphone_locked():
            if time.time() > end:
                return check("the phone was locked", False)
            time.sleep(2)
        print("The phone is locked", flush=True)
    else:
        adb("shell", "input", "keyevent", "KEYCODE_SLEEP")
    runs = []
    for wait in (5, 30, 60):
        time.sleep(wait)
        r = g.turn()
        runs.append(r and r[0])
        check(f"locked, after {wait} s more", r is not None, f"{r[0]:.2f} s" if r else "nothing played")
    runs += [(r := g.turn()) and r[0] for _ in range(27)]
    summary("Locked", runs, 30)


if __name__ == "__main__":
    g, p = Glasses(), Phone()
    try:
        assert g.wait("LINK 0 Waiting", 180), f"Bluetooth did not start: {g.log}"
        by_hand = "manual" in sys.argv
        if by_hand:
            print("Connect from the phone now. You have 40 minutes.", flush=True)
            start = time.time()
            took = time.time() - start if g.wait("LINK 1", 2400) else None
        else:
            took = p.connect(g)
        print(f"Connected in {took:.1f} s" if took is not None else "Could not connect", flush=True)
        if took is not None:
            for name in (a for a in sys.argv[1:] if a != "manual"):
                assert name in ("speed", "locked") or not by_hand, "Only speed and locked work by hand"
                {"speed": speed, "faults": faults, "background": background, "locked": locked}[name](g, p)
    finally:
        g.say("QUIT")
    if not by_hand:
        crash = adb("logcat", "-d", "-b", "crash", "-t", "50")
        print("Phone app crashes:", crash.count("Process: " + PKG))
