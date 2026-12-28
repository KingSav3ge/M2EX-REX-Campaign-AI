// tests/test_watch.nut - tools/plans_watch.nut, compiled the way TWEX compiles a watched value, against the mock engine.
// A listener that registers before AI2 (as TWEX's plugin does) sees the engine's plans; the watch has to see AI2's.
let { file } = require("io")
local M = require("mock_engine.nut")
M.setup([M.faction(0, "slave", {}), M.faction(1, "france", { settlementCount = 6, _stats = { freeArmyStrength = 9000, armyStrength = 9000 } }),
         M.faction(2, "england", {}), M.faction(3, "scotland", { status = 2 })])
M.border(1, 2); M.war(1, 2, true)
foreach (f in M.world.factions) { local h = M.ltgd(f); f.ai <- { ltgd = h } }
::game.campaign <- @() M.campaign

local early = {}
::events.on("calculateLtgd", function(h) { early[h.faction.name] <- h.attitudeTowards(h.faction.id == 1 ? 2 : 1).invadePriority })
require("../dist/ai2_base_game.nut")
for (local t = 1; t <= 3; t++) M.round(t)

local f = file("tools/plans_watch.nut", "rb")
local src = f.readblob(f.len()).as_string()
f.close()
local said = compilestring("".concat("return (", src, ")"))()
println(said)
local realms = {}
foreach (e in said.split(";")) { local w = e.split(","); if (w.len() != 5) throw "five words in each entry: " + e; realms[w[0]] <- w }
if (!("france" in realms) || "scotland" in realms) throw "the living realms, and only those"
if (realms.france[2] != "england") throw "france is at war with england and wants to invade it"
if (realms.france[3].tointeger() == early.france) throw "the watch shows the engine's priority, not AI2's"
println("== plans watch OK")
