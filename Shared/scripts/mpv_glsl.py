"""mpv user shaders (GLSL) as input to the modules' generators: pinned downloads and the `//!` passes."""

import hashlib
import re
import urllib.parse
import urllib.request

# Before a generated kernel's name; see Kernels.h.
KERNEL = "[[max_total_threads_per_threadgroup(shared::group_limit)]] kernel void"
NUMBER = r"-?[0-9.]+(?:e-?[0-9]+)?"


def fetch(cache, url, files):
    """The path in `cache` of each of `files`, {path below `url`: SHA-256}: downloaded once, and checked every time."""
    paths = {}
    for file, digest in files.items():
        path = cache / file
        if not path.exists():
            path.parent.mkdir(parents=True, exist_ok=True)
            with urllib.request.urlopen(url + urllib.parse.quote(file), timeout=30) as response:
                path.write_bytes(response.read())
        actual = hashlib.sha256(path.read_bytes()).hexdigest()
        if actual != digest:
            path.unlink()
            raise SystemExit(f"{file}: SHA-256 {actual}, expected {digest}")
        paths[file] = path
    return paths


class Pass:
    """One pass of the GLSL: its `//!` directives and lines of code."""

    DIRECTIVES = {"DESC", "HOOK", "BIND", "SAVE", "WIDTH", "HEIGHT", "COMPONENTS", "WHEN"}

    def __init__(self, text):
        lines = [line.strip() for line in text.split("\n")]
        self.directives = [line[3:].partition(" ")[::2] for line in lines if line.startswith("//!")]
        self.body = [line for line in lines if line and not line.startswith("//")]
        self.description = self.one("DESC")
        self.save = self.one("SAVE", self.one("HOOK"))
        for name, _ in self.directives:
            if name not in self.DIRECTIVES:
                self.unsupported(f"//!{name}")

    def all(self, key):
        return [value.strip() for name, value in self.directives if name == key]

    def one(self, key, default=None):
        values = self.all(key)
        if len(values) > 1:
            raise SystemExit(f"{self.description}: several //!{key}")
        return values[0] if values else default

    def unsupported(self, what):
        raise SystemExit(f"{self.description}: unsupported {what}")


def passes(path):
    """The text of each pass of the file, for `Pass`."""
    return ["//!DESC" + chunk for chunk in path.read_text().split("//!DESC")[1:]]


def numbers(text, count):
    """`count` numbers separated by commas, as written."""
    values = [value.strip() for value in text.split(",")]
    if len(values) != count or not all(re.fullmatch(NUMBER, value) for value in values):
        raise SystemExit(f"not {count} numbers: {text}")
    return values
