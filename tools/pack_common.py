"""Load a data pack, fill in the defaults and check it.

A data pack is one JSON object the bundler embeds in the module as a Squirrel table literal. Its shape is in
docs/design.md. Every knob value is 0..1 with 0.5 = ordinary; deltas (temperaments, ambitions, moods, eras,
traits) are signed and small.
"""
from __future__ import annotations

import json
from pathlib import Path

KNOBS = ["aggression", "caution", "ambition", "loyalty", "zeal", "greed",
         "reach", "naval", "defence", "patience", "diplomacy", "risk"]

DEFAULT_RULES = {
    "default_type": "kingdom",
    "drift": 0.3,                  # how far ruler, traits, ambition and mood may move a knob from the realm's base
    "ambition_turns": 20,
    "era_turns": 0,
    "history_turns": 6,
    "humbled_lost": 2,
    "triumphant_taken": 3,
    "beleaguered_threat": 1.5,
    "target_threshold": 0.45,
    "retarget_margin": 0.15,
    "goal_turns_min": 4,
    "max_wars_cap": 3,
    "reach_depth2": 0.7,
    "rebel_bonus": 0.25,
    "player_pressure": 0.0,
    "player_as_rival": True,
    "ally_threshold": 0.45,
    "max_courted": 3,
    "protect_towns": 2,
    "target_priority": 700,
    "invade_cap": 1000,
    "floor_base": 500,
    "floor_per_town": 250,
    "summary_turns": 10,
    "log_every_plan": False,
    "log_first_reigns": False,
    "enabled": True,
    # production (core/production.nut): recruit mix by character, inside the ledger
    "production": True,
    "log_production": False,
    "prod_min": 0.25,
    "prod_max": 2.5,
    "prod_debt_cut": 0.35,
    "prod_debt_cut_threat": 0.7,
}

DEFAULT_WEIGHTS = {"era": 0.5, "ruler": 1.0, "traits": 0.25, "ambition": 0.8, "mood": 0.8}

def load_pack(path: Path) -> dict:
    """read a pack, fill in the default rules and weights, and check it"""
    pack = json.loads(path.read_text(encoding="utf-8"))
    pack.pop("_about", None)
    for k, v in DEFAULT_RULES.items():
        pack.setdefault("rules", {}).setdefault(k, v)
    for k, v in DEFAULT_WEIGHTS.items():
        pack.setdefault("weights", {}).setdefault(k, v)
    check(pack)
    return pack


def check(pack: dict) -> None:
    """refuse a pack the core cannot read"""
    for key in ("mod", "version", "ns", "types", "factions", "temperaments", "ambitions", "moods", "rebel_faction"):
        if key not in pack:
            raise SystemExit(f"pack is missing '{key}'")
    def knobs(what, vec):
        if set(vec) - set(KNOBS):
            raise SystemExit(f"{what} has unknown knobs {sorted(set(vec) - set(KNOBS))}")
    for sect in ("types", "temperaments", "ambitions", "moods"):
        for k, d in pack[sect].items():
            knobs(f"{sect}.{k}", d["vec"])
    for e in pack.get("eras", []):
        knobs(f"era {e['key']}", e["vec"])
    for k, v in pack.get("traits", {}).items():
        knobs(f"trait {k}", v)
    for f, d in pack["factions"].items():
        if d.get("type") and d["type"] not in pack["types"]:
            raise SystemExit(f"faction {f} has unknown type {d['type']}")
        knobs(f"faction {f}", d.get("vec", {}))
        for r in d.get("rivals", []) + d.get("partners", []):
            if r not in pack["factions"]:
                raise SystemExit(f"faction {f} names {r}, which is not in the pack")
    if pack["rules"]["default_type"] not in pack["types"]:
        raise SystemExit("rules.default_type is not a type")

    def nonull(x, path):
        if x is None:
            raise SystemExit(f"null at {path} (persistent state and Squirrel tables must not hold nulls)")
        if isinstance(x, dict):
            for k, v in x.items():
                nonull(v, path + "." + str(k))
        elif isinstance(x, list):
            for i, v in enumerate(x):
                nonull(v, f"{path}[{i}]")
    nonull(pack, "pack")
