// adapters/rex/adapter.nut - the REX (Rome) side of the engine interface. STUB: the interface
// is here so a full adapter can be written, but it loads, logs once that it is a stub and keeps the core idle: view() returns null, so nothing is steered.
//
// What the full REX adapter has to do differently (see docs/hooks.md):
//   * same hooks: calculateLtgd, aiTurn, setProductionControllers exist on REX too
//   * caps.labels = false: REX reads no campaign AI database and refuses Faction.aiLabel and aiFrozen,
//     so every steer goes through the attitude rows (which are all writable in REX)
//   * caps.standing = false: Faction.standingTowards and FactionDiplomacy.standing read null in Rome;
//     "hostile" has to come from FactionDiplomacy.state (400 hostile, 600 war) instead
//   * FactionAttitude.mayForceInvade reads false; its slot holds the "betrayed" flag in REX
//   * Faction.religionId reads 0; faith families come from culture in the REX pack instead
//   * an unknown troop persona in descr_strat is an error in REX and becomes smith (no persona writes here)

local E = {
    name = "REX (stub)",
    caps = { labels = false, standing = false, policy = true, counters = true, betrayal = false, production = false }
}
local said = false
E.log <- function(m) { println("[AI2] " + m) }
E.on <- function(hook, fn) { try { ::events.on(hook, fn); return true } catch (e) {} return false }
E.store <- function() { try { if ("persistent" in getroottable()) return ::persistent } catch (e) {} return null }
E.campaignOpen <- function() { try { local c = ::Campaign.current(); return c != null && c.isOpen == true } catch (e) {} return false }
E.isThisMod <- function(pack) { return true }
E.seedText <- function() { return "ai2-rex" }
E.counter <- function(name) { return 0 }
E.turn <- function() { return 0 }
E.factions <- function() { return [] }
E.view <- function(handle, light = false) {
    if (!said) { said = true; E.log("REX adapter is a stub: the AI is not steered on Rome yet") }
    return null
}
E.readRows <- function(handle, view) { return [] }
E.writeRows <- function(handle, writes) { return 0 }
E.setPolicy <- function(handle, p) { return false }

// production: REX has the same hook, but the stub steers nothing
E.prodFacts <- function(handle) { return null }
E.recruitBias <- function(handle, cat) { return null }
E.setRecruitBias <- function(handle, cat, v) { return false }

AI2.E <- E
