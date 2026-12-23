#!/usr/bin/env python3
"""Fetch only the ios-arm64 LiveKitWebRTC.framework slice via HTTP Range (~5.5 MB)."""
from __future__ import annotations

import os
import shutil
import stat
import sys
import urllib.request
import zipfile
from pathlib import Path

DEFAULT_VERSION = os.environ.get("WEBRTC_VERSION", "150.7871.10")
DEFAULT_URL = os.environ.get(
    "WEBRTC_ZIP_URL",
    f"https://github.com/livekit/webrtc-xcframework/releases/download/{DEFAULT_VERSION}/LiveKitWebRTC.xcframework.zip",
)
PREFIX = "LiveKitWebRTC.xcframework/ios-arm64/LiveKitWebRTC.framework/"


class CachedRangeFile:
    def __init__(self, url: str) -> None:
        req = urllib.request.Request(url, method="HEAD", headers={"User-Agent": "SkydiveiOS-Fetch"})
        with urllib.request.urlopen(req, timeout=30) as resp:
            self.url = resp.geturl()
            self.size = int(resp.headers["Content-Length"])
        self.pos = 0
        self._buf = b""
        self._buf_start = -1

    def readable(self) -> bool:
        return True

    def seekable(self) -> bool:
        return True

    def tell(self) -> int:
        return self.pos

    def seek(self, offset: int, whence: int = 0) -> int:
        if whence == 0:
            self.pos = offset
        elif whence == 1:
            self.pos += offset
        elif whence == 2:
            self.pos = self.size + offset
        return self.pos

    def read(self, n: int = -1) -> bytes:
        if n == 0 or self.pos >= self.size:
            return b""
        end = self.size - 1 if n < 0 else min(self.size - 1, self.pos + n - 1)
        if self._buf_start >= 0 and self._buf_start <= self.pos and end < self._buf_start + len(self._buf):
            rel = self.pos - self._buf_start
            out = self._buf[rel : rel + (end - self.pos + 1)]
            self.pos += len(out)
            return out
        fetch_start = self.pos
        fetch_end = min(self.size - 1, max(end, fetch_start + 262144 - 1))
        if end - fetch_start > 512 * 1024:
            fetch_end = end
        req = urllib.request.Request(
            self.url,
            headers={"Range": f"bytes={fetch_start}-{fetch_end}", "User-Agent": "SkydiveiOS-Fetch"},
        )
        with urllib.request.urlopen(req, timeout=120) as resp:
            data = resp.read()
        self._buf = data
        self._buf_start = fetch_start
        out = data[: end - self.pos + 1]
        self.pos += len(out)
        return out


class SpanReader:
    def __init__(self, base: int, data: bytes) -> None:
        self.base = base
        self.data = data
        self.pos = base

    def readable(self) -> bool:
        return True

    def seekable(self) -> bool:
        return True

    def tell(self) -> int:
        return self.pos

    def seek(self, offset: int, whence: int = 0) -> int:
        if whence == 0:
            self.pos = offset
        elif whence == 1:
            self.pos += offset
        elif whence == 2:
            self.pos = self.base + len(self.data) + offset
        return self.pos

    def read(self, n: int = -1) -> bytes:
        rel = self.pos - self.base
        if rel < 0 or rel >= len(self.data):
            return b""
        out = self.data[rel:] if n < 0 else self.data[rel : rel + n]
        self.pos += len(out)
        return out


def fetch_range(url: str, start: int, end: int) -> bytes:
    total = end - start + 1
    out = bytearray()
    chunk = 1024 * 1024
    pos = start
    while pos <= end:
        c_end = min(end, pos + chunk - 1)
        for attempt in range(4):
            try:
                req = urllib.request.Request(
                    url,
                    headers={"Range": f"bytes={pos}-{c_end}", "User-Agent": "SkydiveiOS-Fetch"},
                )
                with urllib.request.urlopen(req, timeout=120) as resp:
                    part = resp.read()
                if not part:
                    raise RuntimeError("Empty chunk")
                out.extend(part)
                pos += len(part)
                pct = min(100, int(len(out) * 100 / max(1, total)))
                print(f"\rDownloading ios-arm64 LiveKitWebRTC: {len(out)/1048576:.1f}/{total/1048576:.1f} MB ({pct}%)", end="", flush=True)
                break
            except Exception:
                if attempt == 3:
                    raise
    print()
    return bytes(out)


def extract_entries(zf: zipfile.ZipFile, entries: list[zipfile.ZipInfo], dest: Path) -> None:
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True, exist_ok=True)
    for info in entries:
        rel = info.filename[len(PREFIX):]
        if not rel:
            continue
        target = dest / rel
        mode = (info.external_attr >> 16) & 0o177777
        if stat.S_ISLNK(mode):
            link_target = zf.read(info).decode("utf-8")
            target.parent.mkdir(parents=True, exist_ok=True)
            if target.exists() or target.is_symlink():
                target.unlink()
            os.symlink(link_target, target)
        elif info.is_dir():
            target.mkdir(parents=True, exist_ok=True)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            with zf.open(info) as src, open(target, "wb") as out:
                out.write(src.read())
            perm = mode & 0o777
            if perm:
                os.chmod(target, perm)


def main() -> int:
    dest = Path(sys.argv[1] if len(sys.argv) > 1 else ".build/webrtc/LiveKitWebRTC.framework").resolve()
    marker = dest / ".version"
    if (dest / "LiveKitWebRTC").exists() and marker.exists() and marker.read_text().strip() == DEFAULT_VERSION:
        print(f"Using cached iOS LiveKitWebRTC {DEFAULT_VERSION}: {dest}")
        return 0
    print(f"Inspecting {DEFAULT_URL} ...")
    remote = CachedRangeFile(DEFAULT_URL)
    with zipfile.ZipFile(remote) as zf:
        entries = [i for i in zf.infolist() if i.filename.startswith(PREFIX)]
        if not entries:
            raise RuntimeError(f"No entries matching {PREFIX}")
        min_off = min(i.header_offset for i in entries)
        max_end = max(i.header_offset + i.compress_size + 4096 for i in entries)
        compressed_sum = sum(i.compress_size for i in entries)
        print(f"Found {len(entries)} entries ({compressed_sum/1048576:.2f} MB compressed; span {(max_end - min_off)/1048576:.2f} MB)")
        if max_end - min_off <= max(compressed_sum * 2, compressed_sum + 8 * 1024 * 1024):
            blob = fetch_range(remote.url, min_off, min(remote.size - 1, max_end))
            old_fp = zf.fp
            zf.fp = SpanReader(min_off, blob)  # type: ignore[assignment]
            try:
                extract_entries(zf, entries, dest)
            finally:
                zf.fp = old_fp
        else:
            extract_entries(zf, entries, dest)
    marker.write_text(DEFAULT_VERSION + "\n")
    print(f"Extracted ios-arm64 LiveKitWebRTC.framework to {dest}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
