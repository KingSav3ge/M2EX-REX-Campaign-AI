"""Numbers for the four complaints about campaign AIs: too passive, too aggressive, too spazzy, too slow.

Reads what a watched campaign told (live.jsonl, from `twex live run`) and counts. There is no pass mark: a number means
something only beside the same number from the engine's own AI on the same campaign, over several runs (see compare).
"""
from __future__ import annotations

import json
from pathlib import Path
from statistics import mean, median

SHORT_WAR = 5       # turns: a war that ends sooner was hardly meant
AGAIN = 10          # turns: war again so soon after a peace
BACK = 5            # turns: a town that returns to its last owner so soon

# key: (complaint, what it is)
MEASURES = {
    "at_peace": ("passive", "% of realm-turns without a war on another realm"),
    "no_target": ("passive", "% of realm-turns without anyone to invade"),
    "never_took": ("passive", "% of realms that took no town"),
    "wars_begun": ("aggressive", "wars begun per 100 realm-turns"),
    "many_wars": ("aggressive", "% of realm-turns with 3 or more wars at once"),
    "allies_attacked": ("aggressive", "% of wars begun on an ally of the turn before"),
    "destroyed": ("aggressive", "% of realms destroyed"),
    "largest": ("aggressive", "% of all towns held by the largest realm at the end"),
    "target_changes": ("spazzy", "changes of target per 100 realm-turns"),
    "policy_changes": ("spazzy", "changes of war policy per 100 realm-turns"),
    "short_wars": ("spazzy", f"% of ended wars that lasted under {SHORT_WAR} turns"),
    "wars_again": ("spazzy", f"% of peaces broken within {AGAIN} turns"),
    "towns_back": ("spazzy", f"% of taken towns that went back within {BACK} turns"),
    "first_war": ("slow", "turns until a realm's first new war (median)"),
    "first_town": ("slow", "turns until a realm's first taken town (median)"),
    "towns_taken": ("slow", "towns taken per 100 realm-turns"),
    "seconds": ("slow", "seconds a turn takes (median)"),
}


def read(path: Path) -> list:
    out = []
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        try:
            d = json.loads(line)
        except ValueError:      # the last line of a game that crashed may be cut off
            continue
        if isinstance(d, dict):
            out.append(d)
    return out


def plans(text) -> dict:
    """tools/plans_watch.nut's line -> {realm: (policy, target)}"""
    out = {}
    if not isinstance(text, str) or text.startswith("error:"):
        return out
    for entry in text.split(";"):
        w = entry.split(",")
        if len(w) == 5:
            out[w[0]] = (w[1], "" if w[2] == "-" else w[2])
    return out


def _share(part, whole):
    return round(100.0 * part / whole, 1) if whole else None


def score(told: list, seconds=()) -> dict:
    """The measures of one campaign. None: it can't be told from this run."""
    turns = [d for d in told if d.get("k") == "turn"]
    if len(turns) < 2:
        raise ValueError("fewer than two turns were played: nothing to count")
    rebels = next((t["rebels"] for t in turns if t.get("rebels")), None)
    first = turns[0]["turn"]
    alive = []                                  # for each turn: the realms on the map
    for t in turns:
        alive.append({f["name"] for f in t["factions"] if f["name"] and f["name"] != rebels and f.get("status") == 0
                      and (f.get("settlementCount") or 0) + (f.get("armyCount") or 0) > 0})
    everyone = set().union(*alive)

    def pairs(t, key):
        return {tuple(sorted(p)) for p in t.get(key, []) if None not in p and rebels not in p}

    realm_turns = peace_turns = many = 0
    begun, on_ally, ended, short, again = 0, 0, 0, 0, 0
    since, peace_at, first_war = {p: None for p in pairs(turns[0], "wars")}, {}, {}
    for i, t in enumerate(turns):
        wars = pairs(t, "wars")
        count = {}
        for p in wars:
            for n in p:
                count[n] = count.get(n, 0) + 1
        realm_turns += len(alive[i])
        peace_turns += sum(1 for n in alive[i] if not count.get(n))
        many += sum(1 for n in alive[i] if count.get(n, 0) >= 3)
        if i == 0:
            continue
        for p in wars - set(since):
            begun += 1
            on_ally += p in pairs(turns[i - 1], "allies")
            if p in peace_at and t["turn"] - peace_at.pop(p) <= AGAIN:
                again += 1
            since[p] = t["turn"]
            for n in p:
                first_war.setdefault(n, t["turn"] - first)
        for p in set(since) - wars:
            start = since.pop(p)
            if not set(p) <= alive[i]:          # it ended because one side did
                continue
            peace_at[p] = t["turn"]
            if start is not None:               # a war from before the first turn has no known length
                ended += 1
                short += t["turn"] - start < SHORT_WAR
    peaces = sum(1 for _ in peace_at) + again

    taken = [d for d in told if d.get("k") == "taken" and d.get("to") and d["to"] != rebels]
    first_town = {}
    for d in taken:
        first_town.setdefault(d["to"], d["turn"] - first)
    back, last = 0, {}
    for d in (d for d in told if d.get("k") == "taken"):
        was = last.get(d["settlement"])
        back += bool(was and d.get("to") == was["from"] and d["to"] != rebels and d["turn"] - was["turn"] <= BACK)
        last[d["settlement"]] = d

    seen = no_target = steps = target_changes = policy_changes = 0
    before = {}
    for i, t in enumerate(turns[1:], 1):        # at the first turn nobody has planned yet
        now = {n: p for n, p in plans((t.get("watch") or {}).get("plans")).items() if n in alive[i]}
        for n, (policy, target) in now.items():
            seen += 1
            no_target += not target
            if n in before:
                steps += 1
                # a target that is gone was not dropped on a whim
                target_changes += bool(before[n][1] and target != before[n][1] and before[n][1] in alive[i] | {rebels})
                policy_changes += policy != before[n][0]
        before = now

    towns = {f["name"]: f.get("settlementCount") or 0 for f in turns[-1]["factions"]}
    held = sum(towns.values())
    seconds = [s for s in seconds if s is not None]
    return {
        "at_peace": _share(peace_turns, realm_turns),
        "no_target": _share(no_target, seen),
        "never_took": _share(len(everyone - set(first_town)), len(everyone)),
        "wars_begun": _share(begun, realm_turns),
        "many_wars": _share(many, realm_turns),
        "allies_attacked": _share(on_ally, begun),
        "destroyed": _share(len(everyone - alive[-1]), len(everyone)),
        "largest": _share(max((v for n, v in towns.items() if n != rebels), default=0), held),
        "target_changes": _share(target_changes, steps),
        "policy_changes": _share(policy_changes, steps),
        "short_wars": _share(short, ended),
        "wars_again": _share(again, peaces),
        "towns_back": _share(back, len(taken)),
        "first_war": median(first_war.values()) if first_war else None,
        "first_town": median(first_town.values()) if first_town else None,
        "towns_taken": _share(len(taken), realm_turns),
        "seconds": round(median(seconds), 1) if seconds else None,
    }


def compare(arms: dict) -> list:
    """{arm: [score, ...]} with two arms -> one row for each measure. apart: every run of one arm lies above every run
    of the other, with three runs or more each; anything less may be luck."""
    (a, xs), (b, ys) = arms.items()
    rows = []
    for key, (kind, what) in MEASURES.items():
        x = [s[key] for s in xs if s.get(key) is not None]
        y = [s[key] for s in ys if s.get(key) is not None]
        apart = len(x) >= 3 and len(y) >= 3 and (min(x) > max(y) or min(y) > max(x))
        rows.append({"measure": key, "complaint": kind, "what": what, a: x, b: y, "apart": apart})
    return rows


def _cell(v: list) -> str:
    if not v:
        return "-"
    return f"{mean(v):.1f}" + (f" ({min(v):.1f} to {max(v):.1f})" if len(v) > 1 else "")


def table(arms: dict) -> str:
    """A Markdown table: one column for each arm, mean and range over its runs."""
    names = list(arms)
    two = len(names) == 2
    rows = compare(arms) if two else [
        {"measure": k, "complaint": c, "what": w, **{n: [s[k] for s in arms[n] if s.get(k) is not None] for n in names}} for k, (c, w) in MEASURES.items()]
    out = ["| too ... | measure | " + " | ".join(f"{n}, {len(arms[n])} run{'s' if len(arms[n]) != 1 else ''}" for n in names) + (" | clearly apart |" if two else " |"),
           "|" + "---|" * (len(names) + 2 + two)]
    for r in rows:
        out.append(f"| {r['complaint']} | {r['what']} | " + " | ".join(_cell(r[n]) for n in names) + (f" | {'yes' if r['apart'] else ''} |" if two else " |"))
    return "\n".join(out)
