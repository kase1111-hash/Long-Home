#!/usr/bin/env python3
"""Build Long Home as a web page that plays in a browser.

    python3 tools/web/build.py            build into build/web
    python3 tools/web/build.py --serve    build, then serve it on this machine
    python3 tools/web/build.py --debug    with Godot's debug template
                                          (script errors name file and line)

What comes out is a folder of plain files: index.html (from tools/web/page)
and game/*, the engine and the game as compressed text. It needs no special
server: any host that serves files will do, including one that refuses .wasm
and .pck, and no cross-origin isolation headers.

The project is developed in Godot 4.2, whose web export needs threads, and so
a server that sends those headers. The browser build is therefore made with
the newer Godot named below, which can do without. That happens in a copy of
the project under build/, so nothing in the project itself is converted. The
first run downloads that Godot and its web template (about 90 MB, 180 MB on a
Mac).

Needs only Python 3.9+ and git, in a clone of the repository.
"""

from __future__ import annotations

import argparse
import base64
import datetime
import gzip
import hashlib
import http.server
import io
import json
import platform
import re
import shutil
import subprocess
import sys
import urllib.request
import zipfile
from pathlib import Path

GODOT = "4.7.2"
RELEASE = f"https://github.com/godotengine/godot/releases/download/{GODOT}-stable/"
TEMPLATES = f"Godot_v{GODOT}-stable_export_templates.tpz"
EDITORS = {
    "Linux": (f"Godot_v{GODOT}-stable_linux.x86_64.zip", f"Godot_v{GODOT}-stable_linux.x86_64"),
    "Windows": (f"Godot_v{GODOT}-stable_win64.exe.zip", f"Godot_v{GODOT}-stable_win64_console.exe"),
    "Darwin": (f"Godot_v{GODOT}-stable_macos.universal.zip", "Godot.app/Contents/MacOS/Godot"),
}

HERE = Path(__file__).resolve().parent
PROJECT = HERE.parent.parent
BUILD = PROJECT / "build"

# Not part of the game
LEAVE_OUT = ("tests/", "tools/", "build/")
# One file of the packed game is at most this many characters, so that a
# download that breaks off is a small one to repeat
PART_CHARS = 8_000_000


def say(text: str) -> None:
    print(f"[web] {text}", flush=True)


# ---------------------------------------------------------------------------
# Godot itself
# ---------------------------------------------------------------------------

class RemoteFile(io.RawIOBase):
    """A file on a server, read in ranges: the web template is 10 MB of a
    download of more than a gigabyte, and zipfile only asks for what it needs."""

    def __init__(self, url: str) -> None:
        with urllib.request.urlopen(urllib.request.Request(url, method="HEAD")) as answer:
            self.url, self.size, self.at = answer.url, int(answer.headers["Content-Length"]), 0

    def seekable(self) -> bool:
        return True

    def readable(self) -> bool:
        return True

    def tell(self) -> int:
        return self.at

    def seek(self, offset: int, whence: int = io.SEEK_SET) -> int:
        self.at = offset + {io.SEEK_SET: 0, io.SEEK_CUR: self.at, io.SEEK_END: self.size}[whence]
        return self.at

    def readinto(self, buffer) -> int:
        last = min(self.at + len(buffer), self.size) - 1
        if last < self.at:
            return 0
        ask = urllib.request.Request(self.url, headers={"Range": f"bytes={self.at}-{last}"})
        with urllib.request.urlopen(ask) as answer:
            if answer.status != 206:
                raise OSError("the server does not serve parts of files")
            data = answer.read()
        buffer[: len(data)] = data
        self.at += len(data)
        return len(data)


def get_editor(tools: Path) -> Path:
    """The Godot editor for this machine, downloaded once."""
    if platform.system() not in EDITORS:
        sys.exit("No Godot download is known for this system: give one with --godot")
    archive, name = EDITORS[platform.system()]
    editor = tools / name
    if not editor.exists():
        say(f"Downloading {archive}")
        with urllib.request.urlopen(RELEASE + archive) as answer:
            data = answer.read()
        # Unpacked to one side: a file in its place is a whole one
        part = tools / "part"
        shutil.rmtree(part, ignore_errors=True)
        with zipfile.ZipFile(io.BytesIO(data)) as bundle:
            bundle.extractall(part)
        (part / name).chmod(0o755)
        for entry in part.iterdir():
            entry.replace(tools / entry.name)
        part.rmdir()
    # Keeps its settings beside itself, away from those of an installed Godot
    (tools / "_sc_").touch()
    return editor


def get_template(tools: Path, kind: str) -> Path:
    """The web export template without threads, downloaded once."""
    name = f"web_nothreads_{kind}.zip"
    template = tools / name
    if not template.exists():
        say(f"Downloading {name}")
        with zipfile.ZipFile(io.BufferedReader(RemoteFile(RELEASE + TEMPLATES), 1 << 20)) as bundle:
            data = bundle.read(f"templates/{name}")
        part = template.with_suffix(".part")
        part.write_bytes(data)
        part.replace(template)
    return template


def run_godot(editor: Path, stage: Path, *args: str) -> str:
    done = subprocess.run([str(editor), "--headless", "--path", str(stage), *args],
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", check=False)
    bad = [line for line in done.stdout.splitlines() if re.match(r"\s*(SCRIPT ERROR|ERROR|.*Parse Error)", line)]
    if done.returncode != 0 or bad:
        print(done.stdout[-6000:])
        sys.exit(f"Godot stopped with code {done.returncode}: {(bad or ['see above'])[0].strip()}")
    return done.stdout


# ---------------------------------------------------------------------------
# The game
# ---------------------------------------------------------------------------

def git(*args: str) -> str:
    return subprocess.run(["git", *args], cwd=PROJECT, check=True, stdout=subprocess.PIPE).stdout.decode()


def make_stage(stage: Path, editor: Path, template: Path, kind: str) -> None:
    """A copy of the project as it is on disk, in which the newer Godot may
    convert what it likes. What it worked out last time is kept: its cache, and
    the .uid files it puts beside the scripts, by which the cache knows them."""
    stage.mkdir(parents=True, exist_ok=True)
    for old in stage.rglob("*"):
        made = old.relative_to(stage)
        if made.parts[0] != ".godot" and old.is_file() \
                and not (old.suffix == ".uid" and (PROJECT / made).with_suffix("").is_file()):
            old.unlink()
    for name in git("ls-files", "-z", "--cached", "--others", "--exclude-standard").split("\0"):
        if name and not name.startswith(LEAVE_OUT) and (PROJECT / name).is_file():
            (stage / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(PROJECT / name, stage / name)
            if name.endswith(".wav.import"):
                # The sounds are most of the download. The newer Godot can pack
                # them to a fifth (QOA), at a cost nobody will hear
                settings = (stage / name).read_text(encoding="utf-8")
                (stage / name).write_text(settings.replace("compress/mode=0", "compress/mode=2"), encoding="utf-8")
    preset = (HERE / "export_presets.cfg").read_text(encoding="utf-8")
    for which in ("debug", "release"):
        preset = preset.replace(f"{{template_{which}}}", template.as_posix() if which == kind else "")
    (stage / "export_presets.cfg").write_text(preset, encoding="utf-8")


def pack(name: str, data: bytes, folder: Path) -> dict:
    """Write a file as compressed text, in parts, and describe it."""
    text = base64.b64encode(gzip.compress(data, 9, mtime=0))
    parts = []
    for i in range(0, len(text), PART_CHARS):
        part = text[i : i + PART_CHARS]
        # Its own name for its own contents: no browser mixes two builds
        file = f"{name}.{len(parts)}.{hashlib.sha256(part).hexdigest()[:8]}.txt"
        (folder / file).write_bytes(part)
        parts.append({"name": file, "chars": len(part)})
    return {"parts": parts, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}


def build(args: argparse.Namespace) -> Path:
    kind = "debug" if args.debug else "release"
    tools, stage, raw, out = BUILD / f"godot-{GODOT}", BUILD / "web-stage", BUILD / "web-export", args.out.resolve()
    there = out / "index.html"
    if there.is_file() and "window.longHome" not in there.read_text(encoding="utf-8", errors="replace"):
        sys.exit(f"{there} is another page: give another folder")
    try:
        commit = git("rev-parse", "--short=7", "HEAD").strip() + ("+" if git("status", "--porcelain").strip() else "")
    except (OSError, subprocess.CalledProcessError):
        sys.exit("This needs git, and a clone of the repository: it says which files belong to the game")
    tools.mkdir(parents=True, exist_ok=True)
    # Neither Godot, 4.2 or newer, is to look for game files in here
    (BUILD / ".gdignore").touch()

    editor = args.godot.resolve() if args.godot else get_editor(tools)
    template = args.template.resolve() if args.template else get_template(tools, kind)

    say("Copying the project")
    make_stage(stage, editor, template, kind)
    say("Importing")
    run_godot(editor, stage, "--import")
    say(f"Exporting ({kind})")
    shutil.rmtree(raw, ignore_errors=True)
    raw.mkdir(parents=True)
    run_godot(editor, stage, f"--export-{kind}", "Web", str(raw / "index.html"))

    say("Packing")
    version = re.search(r'config/version="([^"]+)"', (PROJECT / "project.godot").read_text(encoding="utf-8"))
    (out / "game").mkdir(parents=True, exist_ok=True)
    for old in (out / "game").iterdir():
        if re.fullmatch(r"(wasm|pck)\.\d+\.\w{8}\.txt|index\.\w{8}\.js", old.name):
            old.unlink()
    manifest = {
        "version": version.group(1) if version else "",
        "commit": commit,
        "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d"),
        "godot": GODOT + (" debug" if args.debug else ""),
        "files": {
            "wasm": pack("wasm", (raw / "index.wasm").read_bytes(), out / "game"),
            "pck": pack("pck", (raw / "index.pck").read_bytes(), out / "game"),
        },
    }
    manifest["chars"] = sum(p["chars"] for f in manifest["files"].values() for p in f["parts"])
    start = (raw / "index.js").read_bytes()
    start_name = f"index.{hashlib.sha256(start).hexdigest()[:8]}.js"
    (out / "game" / start_name).write_bytes(start)
    for script in ("index.audio.worklet.js", "index.audio.position.worklet.js"):
        shutil.copy2(raw / script, out / "game" / script)
    page = (HERE / "page" / "index.html").read_text(encoding="utf-8")
    page = page.replace("/*MANIFEST*/null", json.dumps(manifest, separators=(",", ":")))
    page = page.replace('src="game/index.js"', f'src="game/{start_name}"')
    (out / "index.html").write_text(page, encoding="utf-8")
    size = sum(f.stat().st_size for f in out.rglob("*") if f.is_file())
    say(f"Done: {out} ({size / 1e6:.1f} MB, build {manifest['commit']})")
    return out


def serve(folder: Path, port: int) -> None:
    handler = lambda *a, **k: http.server.SimpleHTTPRequestHandler(*a, directory=str(folder), **k)
    with http.server.ThreadingHTTPServer(("127.0.0.1", port), handler) as server:
        say(f"Play it at http://127.0.0.1:{server.server_address[1]}/ (Ctrl+C stops)")
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


def main() -> None:
    ask = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ask.add_argument("--out", type=Path, default=BUILD / "web", help="where the page goes (default: build/web)")
    ask.add_argument("--debug", action="store_true", help="use Godot's debug template")
    ask.add_argument("--serve", action="store_true", help="serve the page on this machine once it is built")
    ask.add_argument("--port", type=int, default=8060)
    ask.add_argument("--godot", type=Path, help=f"a Godot {GODOT} editor to use instead of downloading one")
    ask.add_argument("--template", type=Path, help=f"a Godot {GODOT} web_nothreads template to use instead of downloading one")
    args = ask.parse_args()
    out = build(args)
    if args.serve:
        serve(out, args.port)


if __name__ == "__main__":
    main()
