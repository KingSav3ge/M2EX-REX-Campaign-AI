"""The test bench: AI2 against the engine's own campaign AI, in the real game, played and watched by TWEX.

    py -3 tools/lab.py doctor                                   is TWEX there, and can it watch a game?
    py -3 tools/lab.py check   --pack PACK                      build the module and run TWEX's script checks on it
    py -3 tools/lab.py stage   --pack PACK --mod COPY [--save]  put the module into a copy of the mod (unstage: out again)
    py -3 tools/lab.py run     --pack PACK --mod COPY --turns 50 --runs 3 [--start]
    py -3 tools/lab.py score   build/lab/NAME                   the table again, from the kept runs

TWEX is a program of its own and no part of this repository: this file only runs its `twex` command. Name it with --twex
or the TWEX variable (the program, or TWEX's folder); otherwise `twex` is looked for on the PATH. docs/twex.md has the rest.

Without --save nothing is written and without --start no game starts.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import lab_score  # noqa: E402

ARMS = ("engine", "ai2")
MARK = "tools/bundle.py"        # in the first lines of every bundled module


class Stop(Exception):
    """Something the person has to put right."""


# ---------------------------------------------------------------- TWEX
def find_twex(named=None) -> list:
    named = named or os.environ.get("TWEX")
    if not named:
        found = shutil.which("twex")
        if not found:
            raise Stop("TWEX isn't on the PATH. Name it: --twex FOLDER_OR_PROGRAM, or set TWEX.")
        return [found]
    p = Path(named)
    if p.is_dir():
        for sub in (".venv/Scripts/twex.exe", ".venv/bin/twex", "twex.exe"):
            if (p / sub).is_file():
                return [str(p / sub)]
        raise Stop(f"{p} has no twex program. Start TWEX.bat there once: it sets itself up.")
    if not p.is_file():
        raise Stop(f"There is no {p}.")
    return [sys.executable, str(p)] if p.suffix == ".py" else [str(p)]


def twex(cmd: list, *words) -> dict:
    """Run one TWEX command and read the JSON it answers with. Its progress lines go straight to the screen."""
    done = subprocess.run([*cmd, *map(str, words)], stdout=subprocess.PIPE, encoding="utf-8", errors="replace")
    try:
        return json.loads(done.stdout)
    except ValueError:
        raise Stop(f"TWEX gave no answer to `{' '.join(map(str, words[:2]))}` (exit code {done.returncode}).") from None


# ---------------------------------------------------------------- the module in the mod
def build(pack: Path, engine: str, glue, out: Path) -> bytes:
    cmd = [sys.executable, str(HERE / "bundle.py"), "--pack", str(pack), "--engine", engine, "--out", str(out)]
    done = subprocess.run(cmd + (["--glue", str(glue)] if glue else []), capture_output=True, text=True)
    if done.returncode:
        raise Stop("The module can't be built: " + (done.stderr or done.stdout).strip())
    return out.read_bytes()


def module_path(mod: Path, pack: Path) -> Path:
    name = re.sub(r"\W+", "_", json.loads(pack.read_text(encoding="utf-8"))["mod"])
    return mod / "script" / "modules" / f"ai2_{name}.nut"


def guard(mod: Path, live_folder) -> None:
    """The same rule as TWEX: nothing goes into a mod inside a Steam game folder unless that folder is named for it."""
    if not (mod / "data").is_dir():
        raise Stop(f"{mod} isn't a mod folder: it has no data folder in it.")
    if any(x.lower() == "steamapps" for q in (mod.absolute(), mod.resolve()) for x in q.parts) and (live_folder or "").lower() != mod.resolve().name.lower():
        raise Stop(f"{mod} is inside a Steam game folder, so it may be the mod you play. Use a copy (twex copy MOD DEST), or allow it with --live-folder {mod.resolve().name}.")


def ours(path: Path) -> bool:
    return MARK in path.read_text(encoding="utf-8", errors="replace")[:1000]


def others(mod: Path, mine: Path) -> list:
    """Other modules of the mod that work in the same hook, and so may overwrite AI2 or be overwritten by it."""
    folder = mod / "script" / "modules"
    return [p.name for p in sorted(folder.rglob("*.nut")) if p != mine and "calculateLtgd" in p.read_text(encoding="utf-8", errors="replace")] if folder.is_dir() else []


def put(path: Path, data) -> None:
    """Write the module, or with None take it out. Only ever touches a file that bundle.py made."""
    if path.exists() and not ours(path):
        raise Stop(f"{path} is there already and isn't an AI2 module. Move it away first.")
    if data is None:
        path.unlink(missing_ok=True)
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    new = path.with_name(path.name + ".new")
    new.write_bytes(data)
    os.replace(new, path)


# ---------------------------------------------------------------- commands
def doctor(a) -> int:
    cmd = find_twex(a.twex)
    about = twex(cmd, "about")
    print(f"TWEX {about.get('version')}: {' '.join(cmd)}")
    twex(cmd, "live", "list")
    print("It can play and watch campaigns (twex live).")
    return 0


def lint(cmd: list, module: bytes) -> list:
    with tempfile.TemporaryDirectory() as t:
        f = Path(t) / "ai2.nut"
        f.write_bytes(module)
        d = twex(cmd, "script", "lint", f)
    return [x for r in d["results"] for x in r["findings"]]


def check(a) -> int:
    cmd = find_twex(a.twex)
    with tempfile.TemporaryDirectory() as t:
        found = lint(cmd, build(a.pack, a.engine, a.glue, Path(t) / "ai2.nut"))
    for x in found:
        print(f"line {x['line']}: {x['what']}\n    {x['text'].strip()}")
    print(f"{len(found)} place{'' if len(found) == 1 else 's'} to look at. TWEX's checks point at lines; they don't compile the module (tools/test.sh does).")
    return 0


def stage(a) -> int:
    guard(a.mod, a.live_folder)
    path = module_path(a.mod, a.pack)
    if a.cmd == "unstage":
        if a.save:
            put(path, None)
        print(f"{'Taken out' if a.save else 'Would take out'}: {path}" if a.save or path.exists() else f"Not there: {path}")
        return 0
    with tempfile.TemporaryDirectory() as t:
        data = build(a.pack, a.engine, a.glue, Path(t) / "ai2.nut")
    if a.save:
        put(path, data)
    print(f"{'Written' if a.save else 'Would write'}: {path} ({len(data)} bytes)")
    for n in others(a.mod, path):
        print(f"Careful: {n} works in the same hook (calculateLtgd). The two may overwrite each other.")
    return 0


def run(a) -> int:
    cmd = find_twex(a.twex)
    guard(a.mod, a.live_folder)
    arms = list(dict.fromkeys(a.arms.split(",")))
    if not arms or set(arms) - set(ARMS):
        raise Stop(f"--arms takes {' and '.join(ARMS)}, with a comma between them.")
    if a.turns < 2 or a.runs < 1:
        raise Stop("Play at least 2 turns and 1 run.")
    if a.engine == "rex" and "ai2" in arms:
        raise Stop("The REX adapter is a stub: AI2 steers nothing in REX yet, so there is nothing to compare. --arms engine measures REX's own AI.")
    path = module_path(a.mod, a.pack)
    with tempfile.TemporaryDirectory() as t:
        data = build(a.pack, a.engine, a.glue, Path(t) / "ai2.nut")
    watch = "plans=" + (HERE / "plans_watch.nut").read_text(encoding="utf-8")
    words = ["live", "run", a.mod, "--turns", a.turns, "--game", a.engine, "--into", a.into, "--who", "computer", "--watch", watch]
    for name, value in (("--base-data", a.base_data), ("--live-folder", a.live_folder), ("--stall", a.stall)):
        words += [name, value] if value else []

    clash = others(a.mod, path)
    plan = twex(cmd, *words)
    if plan.get("problems"):
        raise Stop("TWEX can't start this: " + " ".join(plan["problems"]))
    for n in clash:
        print(f"Careful: {n} works in the same hook (calculateLtgd), so it is part of both sides of the comparison.")
    if not a.start:
        print(f"Would play {a.runs} x {' and '.join(arms)}, {a.turns} turns each: {len(arms) * a.runs} starts of the game, which takes over the screen.\n"
              f"The module: {path}, there for the ai2 runs only.\nCommand: {' '.join(map(str, plan.get('command') or []))}\nNothing was started. Add --start.")
        return 0

    out = a.out or HERE.parent / "build" / "lab" / time.strftime("%Y%m%d_%H%M%S")
    if out.exists() and any(out.iterdir()):
        raise Stop(f"{out} isn't empty. Name another folder.")
    if path.exists() and not ours(path):
        raise Stop(f"{path} is there already and isn't an AI2 module. Move it away first.")
    before = path.read_bytes() if path.exists() else None
    try:
        for i in range(1, a.runs + 1):
            for arm in arms:                    # in turns, so that nothing that changes over the hours falls on one side only
                put(path, data if arm == "ai2" else None)
                print(f"{arm}, run {i} of {a.runs}", file=sys.stderr, flush=True)
                r = twex(cmd, *words, "--start", "--may-stop")
                if not r.get("started"):
                    raise Stop("TWEX didn't start the game: " + " ".join(r.get("problems") or ["no reason given"]))
                keep(out / f"{arm}-{i:02d}", arm, a, r, data)
                if not r.get("done"):
                    print(f"  {r.get('why_it_ended')} {r.get('turns')} of {a.turns} turns were played.", file=sys.stderr)
    finally:
        put(path, before)                       # as it was
    print(report(out))
    return 0


def keep(folder: Path, arm: str, a, r: dict, module: bytes) -> None:
    """Keep what the score needs: TWEX tidies its own sessions away after a while."""
    folder.mkdir(parents=True)
    shutil.copyfile(Path(r["folder"]) / "live.jsonl", folder / "live.jsonl")
    log = Path(r["log"]["file"]) if (r.get("log") or {}).get("file") else None
    lines = [x for x in log.read_text(encoding="utf-8", errors="replace").splitlines() if "[AI2]" in x] if log and log.is_file() else []
    (folder / "ai2.log").write_text("\n".join(lines) + "\n", encoding="utf-8")
    (folder / "run.json").write_text(json.dumps({
        "arm": arm, "turns_asked": a.turns, "turns": r.get("turns"), "done": bool(r.get("done")), "why_it_ended": r.get("why_it_ended"), "engine": r.get("engine"),
        "mod": r.get("mod"), "module": hashlib.sha256(module).hexdigest()[:12] if arm == "ai2" else None, "steered": any("] ready:" in x for x in lines),
        "crash": bool(r.get("crash")), "seconds": [t.get("seconds") for t in r.get("each_turn") or []]}, indent=1), encoding="utf-8")


def report(out: Path) -> str:
    """Score every kept run in a folder, write scores.json and report.md there, and return the report."""
    arms, notes, scores = {}, [], {}
    for f in sorted(out.glob("*/run.json")):
        d = json.loads(f.read_text(encoding="utf-8"))
        name = f.parent.name
        told = lab_score.read(f.parent / "live.jsonl")
        if not d["done"]:
            notes.append(f"{name} is left out: {d['turns']} of {d['turns_asked']} turns were played ({d['why_it_ended']})")
            continue
        if d["arm"] == "ai2" and not d["steered"]:
            notes.append(f"{name} is left out: AI2 never said it was ready, so it steered nothing. See its ai2.log.")
            continue
        s = lab_score.score(told, d["seconds"])
        if s["no_target"] is None:
            said = next((t["watch"]["plans"] for t in told if t.get("k") == "turn" and str((t.get("watch") or {}).get("plans")).startswith("error:")), "no realm was listed")
            notes.append(f"{name}: the plans couldn't be read ({said}), so changes of target aren't counted.")
        arms.setdefault(d["arm"], []).append(s)
        scores[name] = s
    if not arms:
        raise Stop("No run to score in " + str(out) + ("\n" + "\n".join(notes) if notes else ""))
    arms = {k: arms[k] for k in ARMS if k in arms}
    text = lab_score.table(arms)
    if len(arms) == 2:
        text += "\n\nClearly apart: every run of one side lies above every run of the other, with three runs or more each. Anything else may be luck."
    if notes:
        text += "\n\n" + "\n".join("- " + n for n in notes)
    (out / "scores.json").write_text(json.dumps(scores, indent=1), encoding="utf-8")
    (out / "report.md").write_text(text + "\n", encoding="utf-8")
    return text


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--twex", help="the twex program, or TWEX's folder")
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("doctor").set_defaults(do=doctor)

    def packed(name, do):
        p = sub.add_parser(name)
        p.set_defaults(do=do)
        p.add_argument("--pack", type=Path, default=HERE.parent / "packs" / "base_game" / "pack.json")
        p.add_argument("--engine", choices=["m2ex", "rex"], default="m2ex")
        p.add_argument("--glue", type=Path)
        return p

    packed("check", check)
    for name in ("stage", "unstage", "run"):
        p = packed(name, run if name == "run" else stage)
        p.add_argument("--mod", type=Path, required=True, help="a copy of the mod, in the game's mods folder")
        p.add_argument("--live-folder", metavar="NAME", help="allow a mod inside a Steam game folder, by its folder's name")
        if name != "run":
            p.add_argument("--save", action="store_true", help="write; without it, only what would happen")
            continue
        p.add_argument("--turns", type=int, default=50)
        p.add_argument("--runs", type=int, default=3, help="campaigns for each side")
        p.add_argument("--arms", default=",".join(ARMS), help="engine: the game's own AI alone; ai2: with the module")
        p.add_argument("--into", default="campaign", help="campaign or campaign:NAME")
        p.add_argument("--base-data", help="the game's folder, for files the mod doesn't have")
        p.add_argument("--stall", type=float, help="give up when no turn began for so many seconds")
        p.add_argument("--out", type=Path, help="where the runs are kept (default: build/lab/<time>)")
        p.add_argument("--start", action="store_true", help="start the game; without it, only what would run")
    p = sub.add_parser("score")
    p.set_defaults(do=lambda a: print(report(a.folder)) or 0)
    p.add_argument("folder", type=Path)
    a = ap.parse_args(argv)
    try:
        return a.do(a)
    except Stop as e:
        print(e, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
