"""Stands in for the twex program in tests/test_lab.py: answers the few commands tools/lab.py uses and "plays" made-up campaigns."""
import json
import os
import sys
from pathlib import Path

w = sys.argv[1:]
if w[0] == "about":
    print(json.dumps({"version": "0"}))
elif w[:2] == ["script", "lint"]:
    print(json.dumps({"results": [{"findings": []}]}))
elif w[:2] == ["live", "run"]:
    if "--start" not in w:
        print(json.dumps({"started": False, "problems": [], "command": ["game"]}))
        sys.exit()
    mod, turns = Path(w[2]), int(w[w.index("--turns") + 1])
    steered = any((mod / "script" / "modules").glob("ai2_*.nut"))
    folder = Path(os.environ["FAKE_TWEX"]) / str(len(list(Path(os.environ["FAKE_TWEX"]).iterdir())))
    folder.mkdir()
    lines = [{"k": "hello"}]
    for t in range(turns + 1):
        target = "b" if steered or t % 2 else "slave"       # the engine's own AI changes its mind every turn
        lines.append({"k": "turn", "turn": t, "rebels": "slave", "wars": [["a", "b"]] if t > 1 else [], "allies": [], "watch": {"plans": f"a,1,{target},700,1;b,3,-,0,5"},
                      "factions": [{"name": n, "status": 0, "settlementCount": 3, "armyCount": 1} for n in ("a", "b", "slave")]})
    (folder / "live.jsonl").write_text("".join(json.dumps(x) + "\n" for x in lines) + '{"k": "tur')
    log = folder / "system.log.txt"
    log.write_text("[AI2] ready: pack x\n" if steered else "nothing\n")
    broken = os.environ.get("FAKE_TWEX_BREAKS")
    print(json.dumps({"started": True, "problems": [], "folder": str(folder), "log": {"file": str(log)}, "turns": 1 if broken else turns, "done": not broken,
                      "why_it_ended": "The game crashed." if broken else "The turns are played.", "each_turn": [{"turn": t, "seconds": 2.0} for t in range(turns)]}))
