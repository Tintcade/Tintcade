#!/usr/bin/env -S python3 -I
"""Lists and starts the games that the itch app has installed already."""
import gzip
import json
import os
import shutil
import sqlite3
import sys
from pathlib import Path

CONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
ITCH = CONFIG / "itch"


def locations():
    """The folders itch installs to: its own, and those it was told about."""
    found = {ITCH / "apps"}
    database = ITCH / "db" / "butler.db"
    if database.is_file():
        try:
            db = sqlite3.connect(f"{database.as_uri()}?mode=ro", uri=True)
            try:
                found |= {Path(row[0]) for row in
                          db.execute("SELECT path FROM install_locations")}
            finally:
                db.close()
        except sqlite3.Error:
            pass
    return [folder for folder in found if folder.is_dir()]


def installed():
    """Each game folder, with what itch wrote about it when it installed it."""
    for location in locations():
        for folder in sorted(location.iterdir()):
            try:
                with gzip.open(folder / ".itch" / "receipt.json.gz") as file:
                    game = json.loads(file.read(8 << 20)).get("game") or {}
                yield str(game["id"]), folder, game
            except (OSError, EOFError, ValueError, KeyError, AttributeError):
                continue


def games(_):
    return {"games": [{
        "id": id,
        "name": game.get("title") or folder.name,
        "installed": True,
        "folder": str(folder),
        "cover": game.get("stillCoverUrl") or game.get("coverUrl") or "",
        "description": game.get("shortText") or "",
    } for id, folder, game in installed()]}


def program(folder):
    """The most likely program of a game: near the top, for Linux first."""
    choices = []
    for path in folder.rglob("*"):
        depth = len(path.relative_to(folder).parts)
        if depth > 3 or ".itch" in path.parts or not path.is_file():
            continue
        name = path.name.lower()
        if any(word in name for word in ("crash", "unins", "setup", "redist")):
            continue
        with path.open("rb") as file:
            head = file.read(20)
        if head[:4] == b"\x7fELF" and ".so" not in name and head[16] in (2, 3):
            kind = 1 if "32" in name or name.endswith(".x86") else 0
        elif name.endswith(".sh") and head[:2] == b"#!":
            kind = 0
        elif name.endswith(".exe") and head[:2] == b"MZ":
            kind = 2
        else:
            continue
        choices.append((kind, depth, name, path))
    if not choices:
        raise LookupError("No program was found. Start it once in the itch app.")
    kind, _, _, path = min(choices)
    return path, kind == 2


def launch(params):
    for id, folder, _ in installed():
        if id != params["id"]:
            continue
        path, windows = program(folder)
        if windows:
            if not shutil.which("wine"):
                raise LookupError("This is a Windows game, and Wine is missing.")
            return {"command": ["wine", str(path)], "folder": str(path.parent)}
        if not os.access(path, os.X_OK):
            path.chmod(path.stat().st_mode | 0o100)
        return {"command": [str(path)], "folder": str(path.parent)}
    raise LookupError("The game is not installed any more.")


METHODS = {"games": games, "launch": launch}

# One question on each line, one answer on each line, until Tintcade is done.
for line in sys.stdin:
    question = json.loads(line)
    try:
        answer = {"result": METHODS[question["method"]](question["params"])}
    except KeyError:
        answer = {"error": "This plugin cannot do that."}
    except (OSError, LookupError) as error:
        answer = {"error": str(error)}
    print(json.dumps({"id": question["id"], **answer}), flush=True)
