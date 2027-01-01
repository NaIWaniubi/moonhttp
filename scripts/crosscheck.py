#!/usr/bin/env python3

"""MoonHTTP external cross-check against python-hpack, hyperframe and http.client."""
from __future__ import annotations

import sys as _sys
try:
    _sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    _sys.stderr.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

import io
import json
import random
import subprocess
from http.client import HTTPResponse
from pathlib import Path

import hpack
from hyperframe.frame import DataFrame, PingFrame, SettingsFrame, WindowUpdateFrame

ROOT = Path(__file__).resolve().parents[1]

def _native_bin() -> Path:
    base = ROOT / "_build/native/release/build/cmd/main"
    exe = base / "main.exe"
    return exe if exe.exists() else base / "main"
CLI = _native_bin()


def run(*args: str, ok: tuple[int, ...] = (0,)) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        [str(CLI), *args],
        cwd=ROOT,
        text=True,
        capture_output=True,
        timeout=20,
    )
    if result.returncode not in ok:
        raise AssertionError(
            f"command {args!r} exited {result.returncode}\nstdout={result.stdout}\nstderr={result.stderr}"
        )
    return result


def hpack_python_to_moonbit() -> None:
    headers = [
        (":method", "GET"),
        (":scheme", "https"),
        (":authority", "example.com"),
        (":path", "/"),
        ("x-custom", "hello"),
        ("x-custom", "hello"),
        ("accept", "text/html"),
    ]
    for use_huffman in (False, True):
        encoder = hpack.Encoder()
        block = encoder.encode(headers, huffman=use_huffman)
        decoded = json.loads(run("hpack-decode", block.hex()).stdout)
        actual = [(item["name"], item["value"]) for item in decoded]
        assert actual == headers, (use_huffman, actual, headers)

    sensitive = [
        (":method", "GET"),
        hpack.NeverIndexedHeaderTuple("authorization", "secret"),
    ]
    encoder = hpack.Encoder()
    block = encoder.encode(sensitive, huffman=True)
    decoded = json.loads(run("hpack-decode", block.hex()).stdout)
    actual = [(item["name"], item["value"]) for item in decoded]
    assert actual == [(":method", "GET"), ("authorization", "secret")], actual

    encoder = hpack.Encoder()
    encoder.header_table.maxsize = 0
    block = encoder.encode([("x-empty", "")], huffman=False)
    decoded = json.loads(run("hpack-decode", block.hex()).stdout)
    assert [(item["name"], item["value"]) for item in decoded] == [("x-empty", "")]


def hpack_moonbit_to_python() -> None:
    headers = [
        (":method", "GET"),
        (":scheme", "https"),
        (":authority", "example.com"),
        (":path", "/"),
        ("x-custom", "hello"),
        ("x-custom", "hello"),
        ("accept", "text/html"),
    ]
    encoded = run("hpack-encode", *(f"{name}={value}" for name, value in headers)).stdout.strip()
    decoder = hpack.Decoder()
    actual = [(name.decode(), value.decode()) for name, value in decoder.decode(bytes.fromhex(encoded), raw=True)]
    assert actual == headers, (actual, headers)


def h2_frames() -> None:
    frames = [
        SettingsFrame(stream_id=0, settings={1: 4096, 2: 0, 4: 65535}),
        DataFrame(stream_id=1, data=b"abc", flags=["END_STREAM"]),
        PingFrame(stream_id=0, opaque_data=b"12345678"),
        WindowUpdateFrame(stream_id=3, window_increment=1024),
    ]
    raw = b"".join(frame.serialize() for frame in frames)
    fixture = ROOT / "submission/evidence/h2_crosscheck_frames.bin"
    fixture.parent.mkdir(parents=True, exist_ok=True)
    fixture.write_bytes(raw)
    decoded = json.loads(run("h2-frames", str(fixture)).stdout)
    assert [item["type"] for item in decoded] == ["SETTINGS", "DATA", "PING", "WINDOW_UPDATE"]
    assert [item["stream_id"] for item in decoded] == [0, 1, 0, 3]
    assert [item["length"] for item in decoded] == [18, 3, 8, 4]
    assert decoded[1]["payload_hex"] == b"abc".hex()
    assert decoded[1]["flags"] == 1


class FakeSocket:
    def __init__(self, data: bytes):
        self.file = io.BytesIO(data)

    def makefile(self, *_args):
        return self.file


def h1_response() -> None:
    raw = b"HTTP/1.1 200 OK\r\nContent-Length: 5\r\nX-Test: yes\r\n\r\nhello"
    response = HTTPResponse(FakeSocket(raw))
    response.begin()
    body = response.read()
    fixture = ROOT / "submission/evidence/h1_crosscheck_response.bin"
    fixture.write_bytes(raw)
    decoded = json.loads(run("h1-parse", str(fixture), "--response").stdout)
    assert decoded["status"] == response.status
    assert decoded["reason"] == response.reason
    assert bytes.fromhex(decoded["body_hex"]) == body
    assert decoded["consumed"] == len(raw)


def mutation_smoke() -> None:
    rng = random.Random(7541)
    for _ in range(200):
        raw = bytes(rng.randrange(256) for _ in range(rng.randrange(0, 40)))
        fixture = ROOT / "submission/evidence/mutation.bin"
        fixture.write_bytes(raw)
        run("h1-parse", str(fixture), ok=(0, 2))
        run("h2-frames", str(fixture), ok=(0, 2))
        run("hpack-decode", raw.hex(), ok=(0, 2))


def main() -> None:
    if not CLI.exists():
        raise SystemExit("native CLI not found; run moon build --target native --release cmd/main")
    checks = [
        ("hpack-python-to-moonbit", hpack_python_to_moonbit),
        ("hpack-moonbit-to-python", hpack_moonbit_to_python),
        ("h2-frames", h2_frames),
        ("h1-response", h1_response),
        ("mutation-smoke", mutation_smoke),
    ]
    for name, check in checks:
        check()
        print(f"PASS {name}")
    print(f"moonhttp crosscheck: {len(checks)}/{len(checks)} groups passed")


if __name__ == "__main__":
    main()
