#!/usr/bin/env python3
"""Fetches one slice of LiveKitWebRTC.xcframework, reading only that part of the release archive (~5.5 of 50 MB)."""
import io
import os
import shutil
import sys
import urllib.request
import zipfile
from pathlib import Path

VERSION = os.environ.get("WEBRTC_VERSION", "150.7871.10")
URL = os.environ.get("WEBRTC_ZIP_URL", f"https://github.com/livekit/webrtc-xcframework/releases/download/{VERSION}/LiveKitWebRTC.xcframework.zip")


class Remote(io.RawIOBase):
    """A file on a server, read by HTTP range."""

    def __init__(self, url):
        with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=30) as reply:
            self.url, self.size, self.at = reply.geturl(), int(reply.headers["Content-Length"]), 0

    def readable(self): return True
    def seekable(self): return True

    def seek(self, offset, whence=0):
        self.at = offset + (0, self.at, self.size)[whence]
        return self.at

    def readinto(self, buffer):
        if self.at >= self.size:
            return 0
        span = f"bytes={self.at}-{min(self.size, self.at + len(buffer)) - 1}"
        with urllib.request.urlopen(urllib.request.Request(self.url, headers={"Range": span}), timeout=120) as reply:
            data = reply.read()
        buffer[: len(data)] = data
        self.at += len(data)
        return len(data)


target = Path(sys.argv[1] if len(sys.argv) > 1 else ".build/webrtc/LiveKitWebRTC.framework")
prefix = f"LiveKitWebRTC.xcframework/{sys.argv[2] if len(sys.argv) > 2 else 'ios-arm64'}/LiveKitWebRTC.framework/"
shutil.rmtree(target, ignore_errors=True)
with zipfile.ZipFile(io.BufferedReader(Remote(URL), 1 << 20)) as archive:
    for entry in archive.infolist():
        if entry.filename.startswith(prefix) and not entry.is_dir():
            path = target / entry.filename[len(prefix):]
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(archive.read(entry))
print(f"LiveKitWebRTC {VERSION}: {target}")
