# Design

One shared core, one adapter per engine, one data pack per mod. `tools/bundle.py` joins them into a single `.nut`.

    core/        util, temperament, planner, attitudes, ledger, production, state, ai2 (the turn)
    adapters/    m2ex (working), rex (stub)
    packs/       base_game: the example pack
    dist/        the example, ready to copy
    tools/       bundle.py, pack_common.py (default rules, pack checks), test.sh, lab.py (campaigns with TWEX: twex.md)
    tests/       a mock engine and the tests

## Data pack (`pack.json`)

The twelve knobs run from 0 to 1, and 0.5 is ordinary. Type vectors are absolute. Every other vector is a small shift.

| Key | What it holds |
|---|---|
| `mod`, `version`, `ns` | names for the log, and the name the state is saved under. Don't change `ns` once people have saves |
| `mod_folder` | the mod folder it may run in; empty = any |
| `signature` | faction names that must all exist in the campaign; empty = any |
| `rebel_faction` | normally `slave` |
| `faith_families` | religion -> family. Another family counts as another faith; the same family but another religion counts for less |
| `types` | `{ group, vec }`: a realm's base character |
| `factions` | `{ type, rivals, partners, vec }`: `vec` is optional |
| `temperaments` | `{ name, w, attrs, vec, mix }`: rolled for each new ruler, weight = `w` + his attributes x `attrs` |
| `ambitions` | `{ name, w, aff, filter, target, vec, mix }`: `aff` favours groups; `target` is `rival` or `partner` |
| `moods` | `overstretched`, `bankrupt`, `humbled`, `triumphant`, `beleaguered` |
| `eras` | `{ key, name, from, to, filter, vec }` by turn. With `rules.era_turns` above 0 they are rolled by weight `w` instead |
| `traits` | character trait name -> vector |
| `rules`, `weights` | overrides of the defaults in `tools/pack_common.py` |

- `attrs` can use command, chivalry, dread, piety, influence, authority, management and loyalty.
- `mix` holds recruit multiples: `inf`, `cav`, `siege`, `ship`.
- A `filter` is `faith:<family>`, `group:<group>` or `type:<type>`.
- Useful rules: `production` (false turns the recruiting part off), `player_pressure`, `max_wars_cap`,
  `target_threshold`, `log_every_plan`, `log_production`.

## Planner

1. Settings from the knobs: strength wanted over a target, war cap (1-3), how long a target is kept (2-16 turns), reach.
2. Threat: hostile strength in reach against our own, and the worst single threat. Rebels don't count.
3. Score each realm in reach: desire (aggression, faith, rivalry, ambition, revenge, rebels, towns) less friendship, times
   whether we are strong enough.
4. Target: keep the current one until its turn unless it is gone, allied or too strong. None when in debt or badly
   threatened. Never an ally, a protectorate or our protector.
5. Wars: keep up to the cap, target first. Seek peace where losing, broke or over the cap. Never with rebels.
6. Allies: realms of the same faith, partners, or realms fighting our target. Small threatened realms look for a protector.
7. War policy and budget from all of that.

## Adapter

The core never touches an engine object. An adapter turns the engine into plain tables and writes plain changes back:
`name`, `caps`, `log`, `on`, `store`, `campaignOpen`, `isThisMod`, `seedText`, `turn`, `counter`, `factions`, `view`,
`readRows`, `writeRows`, `setPolicy`, `prodFacts`, `recruitBias`, `setRecruitBias`. See `adapters/m2ex/adapter.nut`.

A mod with its own rulers' personalities can set `AI2.personality = function(key)` in a glue file (`bundle.py --glue`) and
return `{ temper, amb, target }`. Empty strings let AI2 roll its own.
