"""Drive the sketch and a real PhoneLink in separate processes. No BLE or cloud."""
import base64
import struct
import subprocess
import sys
import zlib
from pathlib import Path

if not __debug__:
    raise RuntimeError("Assertions must be enabled")


def send(proc, line):
    proc.stdin.write(line + "\n")
    proc.stdin.flush()


def read(proc):
    line = proc.stdout.readline()
    assert line, "peer stopped unexpectedly"
    return line.strip()


def valid(packet):
    return len(packet) == 97 and zlib.crc32(packet[:-4]) == int.from_bytes(packet[-4:], "little")


def frame(kind, turn, k=0, n=0):
    raw = struct.pack("<BBIHH", 4, kind, turn, k, n) + bytes(83)
    return raw + struct.pack("<I", zlib.crc32(raw))


class Bench:
    def __init__(self, board, phone):
        self.board, self.phone = board, phone
        self.drop_done = False
        self.pending = None
        self.events = []
        self.writes = []
        self.peer("connect")

    def peer(self, cmd):
        send(self.phone, base64.b64encode(cmd).decode() if isinstance(cmd, bytes) else cmd)
        result, *state = read(self.phone).split()
        self.turn, self.played, self.canceled, self.samples = map(int, state)
        if result != "-":
            assert self.pending is None, "another write before confirmation"
            self.pending = base64.b64decode(result[1:])
            assert valid(self.pending)
            self.writes.append((self.pending, result[0] == "+"))

    def board_step(self, cmd, drop=None):
        send(self.board, cmd)
        while True:
            line = read(self.board)
            if line.startswith("."):
                self.id, self.blocks, self.output, self.peak, self.idle = map(int, line.split()[1:])
                return
            packet = bytes.fromhex(line)
            assert valid(packet)
            self.events.append(packet[1])
            if self.drop_done and packet[1] == 17:
                continue
            if not drop or not drop(packet):
                self.peer(packet)

    def advance(self, discard=False):
        if self.pending is None:
            self.board_step("tick")
            return
        packet = self.pending
        self.board_step("stall" if discard else packet.hex())
        self.pending = None
        self.peer("ack")

    def finish(self, losses=()):
        remaining = set(losses)
        for _ in range(320):
            if self.idle and self.pending is None:
                break
            k = None
            if self.pending and self.pending[1] == 3:
                k = int.from_bytes(self.pending[6:8], "little")
            self.advance(k in remaining)
            remaining.discard(k)
        assert not remaining
        assert self.idle and self.output == 174 and 0 < self.peak <= 2048
        assert self.turn == 0 and self.pending is None

    def start(self, drop=None):
        self.board_step("press", drop)
        assert self.turn == self.id and self.blocks > 15
        self.board_step("release")
        assert not self.output

    def disconnect(self):
        self.board_step("disconnect")
        self.pending = None
        self.peer("disconnect")
        self.board_step("connect")
        self.peer("connect")


def run(b, open_reply):
    b.start()
    assert b.id == 22
    b.finish()
    packets = [(p, ack) for p, ack in b.writes if p[1] == 3]
    assert b.played == 1 and b.samples > 0
    reference = Path("protocol/test-frames.bin").read_bytes()
    if open_reply:
        # The same sound, piece by piece with n = 0, then the total.
        ref = [reference[i:i + 97] for i in range(0, len(reference), 97)]
        assert [p[6:8] for p, _ in packets] == [r[6:8] for r in ref]
        assert all(p[8:10] == bytes(2) and p[10:93] == r[10:93] for (p, _), r in zip(packets, ref))
        ends = [(p, ack) for p, ack in b.writes if p[1] == 20]
        assert len(ends) == 1 and int.from_bytes(ends[0][0][8:10], "little") == 166 and ends[0][1]
        assert [i for i, (_, ack) in enumerate(packets, 1) if ack] in (list(range(20, 161, 20)), [])
        print("PASS open reply: the same 166 sound pieces with n = 0, then the total, confirmation cadence and playback")
    else:
        assert b"".join(p for p, _ in packets) == reference
        # Android confirms every 20th piece, the iPhone every 200th, and both the last one.
        assert [i for i, (_, ack) in enumerate(packets, 1) if ack] in (list(range(20, 161, 20)) + [166], [166])
        print("PASS live uplink before release, 166 exact reply packets, confirmation cadence and playback")
    b.events.clear()
    b.start(lambda p: p[1] == 1 and p[6] == 4)
    b.finish([12, 165])
    assert 11 in [p[1] for p, _ in b.writes] and {15, 19} <= set(b.events)
    print("PASS missing voice, early reply gap and lost final packet repaired")
    for drop in (False, True):
        b.board_step("short")
        assert b.turn != 0
        b.board_step("release", lambda p: drop and p[1] == 18)
        assert b.idle and b.events[-1] == 18 and not b.output
        assert (b.turn != 0) == drop
        b.start()
        b.finish()
    print("PASS short press recovery with cancel delivered and lost")
    b.start()
    b.drop_done = True
    for _ in range(200):
        if b.idle:
            break
        b.advance()
    assert b.idle and b.output == 174 and b.turn == b.id
    b.drop_done = False
    b.start()
    b.finish()
    print("PASS a lost playback completion does not block the next turn")
    b.start()
    old = b.id
    # The board cancels while an ACCEPT is outstanding. Suppress the cancel
    # to exercise the lost-notification path before the ACK callback arrives.
    b.board_step("cancel", lambda p: p[1] == 18)
    assert b.idle and b.turn == old and b.pending[1] == 13
    b.peer(frame(10, old+1, 0))
    b.peer(frame(1, old+1, 30000))
    assert b.turn == old
    b.start()
    b.peer(frame(17, old))
    assert b.turn == old+1
    b.advance()
    assert b.pending and b.pending[1] == 13
    b.finish()
    print("PASS pending ACK preserved, bad starts and old completion ignored")
    b.start()
    for _ in range(78):
        b.advance()
    assert b.output > 0
    late = b.pending
    before = b.output
    b.disconnect()
    b.board_step(late.hex())
    b.board_step("tick")
    assert b.output == before and b.idle
    b.start()
    b.finish()
    print("PASS disconnect during playback, stale packet ignored, next press succeeds")
    b.board_step("press")
    b.board_step("fail")
    b.board_step("release")
    assert b.turn == 0 and b.idle and not b.output
    b.board_step("cap")
    cap = 30000 if open_reply else 800
    assert b.blocks == cap
    for _ in range(170):
        b.advance()
    assert b.samples == cap * 160 and not b.output
    b.board_step("release")
    b.finish()
    print(f"PASS microphone failure and {cap // 100}-second cap with release interlock")
    start = b.played
    for _ in range(30):
        b.start()
        b.finish()
    assert b.played == start+30
    print("PASS 30 consecutive host turns, no physical timing claim")


def process(args):
    return subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)


args = sys.argv[1:]
open_reply = args[0] == "--open"
if open_reply:
    args = args[1:]
with process([args[0], args[-1]]) as board, process(args[1:]) as phone:
    run(Bench(board, phone), open_reply)
