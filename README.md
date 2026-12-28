# M2EX-REX-Campaign-AI (AI2)

Campaign AI personalities for Medieval II: Total War on the M2EX engine, written in Squirrel. Every AI realm gets a
character, a ruler's temperament and an ambition, and plans its wars, friendships and spending from them.

> **Not yet tested in a full campaign.** An earlier build ran for the opening turns of one modded campaign. This version,
> including the recruiting part and the base-game example numbers, has only been run against a mock engine. Expect bugs
> and odd balance. Keep a backup of your saves and tell me what you find.

**Rome (REX) is not supported yet.** The REX adapter is a stub: it loads and steers nothing.

## What it does

- **Temperament.** A realm's type, its ruler, his traits, an ambition, the era and its present mood add up to twelve
  knobs from 0 to 1: aggression, caution, ambition, loyalty, zeal, greed, reach, naval, defence, patience, diplomacy, risk.
- **Planner.** Each AI turn it scores the realms in reach, keeps one main target for several turns, and decides how many
  wars it can afford, which to end and whom to court. It sets the war policy and a budget split.
- **Attitudes.** It writes only the AI attitude fields that differ from the plan. The game's own AI still moves the armies.
- **Recruiting.** It shifts the balance of foot, horse, siege and ships to suit the realm's character, plan and purse.
- **Ledger.** Other scripts can ask whether a realm can afford something.
- **Log and saves.** Changes of plan are logged as `[AI2]` lines. State is saved with the campaign.

The player's realm and the rebels are never steered.

## Try it

1. Copy `dist/ai2_base_game.nut` into your `script/modules` folder.
2. Start a campaign and look for `[AI2] ready` in `system.log.txt`.
3. In the console: `sq ::ai2_show("france")` describes a realm, and `sq ::ai2_enable(false)` stops the steering.

If your `script/modules` is the one in the game folder, every mod you run shares it. Set `mod_folder` in the pack (below)
to tie the module to one mod. Don't run it beside another script that writes AI attitudes, such as
`ai_personalities.nut` from the [script templates](https://github.com/KingSav3ge/M2EX-Script-Templates): they would
overwrite each other. To remove it, delete the file.

## Use it in your mod

1. Copy `packs/base_game` to `packs/your_mod` and edit `pack.json`: your factions, their types, rivals and partners.
   Give it its own `mod` and `ns` names. A faction you leave out plays as `default_type`.
2. Set `mod_folder` to your mod's folder name, and/or `signature` to a few faction names only your campaign has.
3. Build one file (Python 3.9 or newer):

       python tools/bundle.py --pack packs/your_mod/pack.json --out dist/ai2_your_mod.nut

[docs/design.md](docs/design.md) explains the pack and the planner. [docs/hooks.md](docs/hooks.md) lists every engine
hook and member used.

From other scripts:

    ::ai2_state("france")                              // a table: temper, amb, target, knobs ... or null
    ::ai2_ledger_request("france", "army", 1500)       // true = booked, false = can't afford it

## Known limits

- Threat counts every enemy at full strength wherever it is, so realms with many neighbours can turn defensive too easily.
- Scripts can say that a realm wants peace or an alliance. The game still decides what is offered and accepted.
- `standing` and the other reads fall back quietly if an engine update renames them, so check the log after an update.

## Tests

`SQ=<a Quirrel interpreter> sh tools/test.sh` bundles the example, compiles it and runs the mock tests. I used a small
host of my own, which isn't included. Other interpreters are untried.

The tests need Python 3.9 or newer too.

To play whole campaigns in the real game, with AI2 and without, and compare them, see [docs/twex.md](docs/twex.md). It
needs TWEX, a separate program.

## Licence

MIT, see [LICENSE](LICENSE). Use it as you please and keep the licence notice. Credits are in [CREDITS.md](CREDITS.md).
