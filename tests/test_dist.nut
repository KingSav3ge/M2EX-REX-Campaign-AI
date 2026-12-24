// tests/test_dist.nut - the ready-made module, loaded as the game would load it, against the mock engine.
local M = require("mock_engine.nut")
M.setup([M.faction(0, "slave", {}), M.faction(1, "france", { settlementCount = 6 }), M.faction(2, "england", { isPlayerControlled = 1 }),
         M.faction(3, "some_modded_realm", { religionId = 2 })])
M.border(1, 2); M.border(1, 3); M.war(1, 3, true)
require("../dist/ai2_base_game.nut")
for (local t = 1; t <= 10; t++) M.round(t)
local bad = []
if (::ai2_state("france") == null || ::ai2_state("france").knobs == null) bad.append("france is not steered")
if (::ai2_state("some_modded_realm") == null || ::ai2_state("some_modded_realm").knobs == null) bad.append("a realm outside the pack is not steered")
if (::ai2_state("england") != null) bad.append("the player's realm is steered")
if (!("ai2_base_game" in ::persistent)) bad.append("nothing saved")
::ai2_show("france")
foreach (b in bad) println("FAIL " + b)
if (bad.len() > 0) throw "tests failed"
println("== ready-made module OK")
