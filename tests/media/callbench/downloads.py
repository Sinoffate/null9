"""Fetches pinned files once and refuses any that do not match their checksum."""

import hashlib
import os
import urllib.request
from pathlib import Path

CACHE = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "null9-media-tests"


def fetch(url, sha256):
    path = CACHE / f"{sha256[:12]}-{url.rsplit('/', 1)[1]}"
    if not path.exists():
        CACHE.mkdir(parents=True, exist_ok=True)
        with urllib.request.urlopen(url, timeout=60) as response:
            data = response.read()
        check(data, sha256, url)
        partial = path.with_suffix(f".{os.getpid()}")
        partial.write_bytes(data)
        partial.rename(path)
    check(path.read_bytes(), sha256, path)
    return path


def check(data, sha256, name):
    found = hashlib.sha256(data).hexdigest()
    if found != sha256:
        raise ValueError(f"{name} has checksum {found}, expected {sha256}")
