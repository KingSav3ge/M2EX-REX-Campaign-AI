# Testing with TWEX

`tools/lab.py` plays whole campaigns in the real game with nobody there, once with the engine's own campaign AI and once
with AI2, and counts what the two do. TWEX starts the game and watches it; it is a separate
program and none of it is in this repository. You need TWEX 3.0 or newer, M2EX, and a **copy** of a mod in the game's
`mods` folder (`twex copy MOD DEST`).

    set TWEX=C:\path\to\TWEX                                          the folder with TWEX.bat, or the twex program
    py -3 tools/lab.py doctor                                         is TWEX there?
    py -3 tools/lab.py check --pack packs/your_mod/pack.json          TWEX's script checks on the built module
    py -3 tools/lab.py run --pack packs/your_mod/pack.json --mod "C:\game\mods\copy" --turns 50 --runs 3

The last one only shows what would run. With `--start` it plays: here six campaigns of 50 turns. The game takes over the
screen, and a big mod can take hours. The two sides take turns, AI2's module is in the mod only for its own runs, and
afterwards the mod's `script/modules` holds what it held before. If the program is killed, take the module out with
`unstage --save`.

Each run is kept in `build/lab/<time>/`, with `report.md` and `scores.json` beside them.
`py -3 tools/lab.py score build/lab/<time>` counts them again. To play with the module yourself: `stage --save`.

## What is counted

| Too ... | Measures |
|---|---|
| passive | realm-turns without a war, or without anyone to invade; realms that took no town |
| aggressive | wars begun; three wars or more at once; allies attacked; realms destroyed; the largest realm's share |
| spazzy | changes of target and of war policy; wars under 5 turns; peaces broken within 10; towns that go back within 5 |
| slow | turns until the first new war and the first taken town; towns taken; seconds a turn takes |

The rebels aren't counted as a realm, and a war with them isn't a war. A war that ends because one side is destroyed isn't a
short war, and a target that is destroyed isn't a change of mind.

There is no pass mark, since nobody has measured one. Compare the two columns. "Clearly apart" means that every run of one
side lies above every run of the other, with three runs or more each. AI2 rolls the same rulers' characters in every run
of the same campaign, so more runs don't show other characters.

## Good to know

- **Don't judge AI2 by TWEX's own `plans.csv`.** TWEX notes the plans in `calculateLtgd`, and its plugin is loaded before
  `script/modules`, so it sees the engine's plans before AI2 changes them. `tools/plans_watch.nut` reads them at the start
  of the next turn instead, for both sides alike.
- **TWEX's simulator (`twex sim`) can't test AI2.** It doesn't run scripts; it reads the AI labels in the mod's files.
- Reading the plans takes time in a mod with many realms. It is the same for both sides, but the seconds are longer than
  in a game nobody watches.
- Another module that works in `calculateLtgd` is part of both sides. `stage` and `run` name it.
- **REX:** AI2 steers nothing there yet. `--engine rex --arms engine` measures REX's own AI.
- Tried so far with real TWEX 3.1 and a stand-in for the game. No campaign in M2EX has been played with it yet.
