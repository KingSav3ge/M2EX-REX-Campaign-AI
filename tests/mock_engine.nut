// tests/mock_engine.nut - a fake M2EX campaign for the mock tests: just the members the M2EX adapter reads,
// with the names in docs/hooks.md. Not a simulation: tests set the facts they need.

local M = { hooks = {}, log = [], counters = {} }

::Enum <- { DiplomaticRelation = { alliance = 1, peace = 2, suzerain = 3, trade = 4, war = 5 } }
::persistent <- {}
::events <- { on = function(name, fn) { if (!(name in M.hooks)) M.hooks[name] <- []; M.hooks[name].append(fn) } }
::game <- { religionName = function(i) { return ["catholic", "orthodox", "islam", "pagan"][i] } }

local function attitude() {
    return { invadePriority = 0, invasionType = 0, defendType = 1, defendPriority = 0, wantsPeace = false,
             wantsAlliance = false, wantsProtection = false, atWar = false, valid = true }
}

// a faction: plain table with the API members; methods close over the world
M.faction <- function(id, name, o) {
    local f = {
        id = id, name = name, status = 0, isPlayerControlled = 0, settlementCount = 3, armyCount = 2, money = 5000,
        netIncome = 300, religionId = 0, hasSeaAccess = false, portCount = 0, lastOpponentId = id,
        leader = { fullName = name + "_king_1", shortName = "King", age = 40, command = 3, chivalry = 2, piety = 2,
                   influence = 3, authority = 3, management = 3, loyalty = 6, firstTrait = null },
        _stats = { freeArmyStrength = 1000, armyStrength = 1200 }, _att = {}
    }
    foreach (k, v in o) f[k] <- v
    f.aiStats <- function() { return this._stats }
    f.isNeighbourFaction <- function(other) { return M.neighbours(this.id, other.id) }
    f.standingTowards <- function(other) { return 0.0 }
    return f
}

M.world <- { factions = [], wars = {}, alliances = {}, borders = {}, turn = 0 }
local function pk(a, b) { return a < b ? a + "-" + b : b + "-" + a }
M.neighbours <- function(a, b) { return pk(a, b) in M.world.borders }
M.border <- function(a, b) { M.world.borders[pk(a, b)] <- true }
M.war <- function(a, b, on) { if (on) M.world.wars[pk(a, b)] <- true; else if (pk(a, b) in M.world.wars) M.world.wars.$rawdelete(pk(a, b)) }
M.ally <- function(a, b) { M.world.alliances[pk(a, b)] <- true }

local campaign = {
    isOpen = true, startYear = 1180,
    turnNumber = 0, factionIdLimit = 0, factionCount = 0
}
campaign.factionById <- function(i) { foreach (f in M.world.factions) if (f.id == i) return f; return null }
campaign.factionByName <- function(n) { foreach (f in M.world.factions) if (f.name == n) return f; return null }
campaign.factionByOrder <- function(i) { return i < M.world.factions.len() ? M.world.factions[i] : null }
campaign.playerFaction <- function(i) { foreach (f in M.world.factions) if (f.isPlayerControlled == 1) return f; return null }
campaign.getEventCounter <- function(n) { return n in M.counters ? M.counters[n] : null }
campaign.checkStance <- function(rel, a, b) {
    if (rel == ::Enum.DiplomaticRelation.war) return pk(a.id, b.id) in M.world.wars
    if (rel == ::Enum.DiplomaticRelation.alliance) return pk(a.id, b.id) in M.world.alliances
    return false
}
M.campaign <- campaign
::Campaign <- { current = function() { return campaign } }

M.setup <- function(list) {
    M.world.factions = list
    local mx = 0
    foreach (f in list) if (f.id + 1 > mx) mx = f.id + 1
    campaign.factionIdLimit = mx
    campaign.factionCount = list.len()
}

// the long-term goal director handle the calculateLtgd hook passes
M.ltgd <- function(f) {
    local h = { faction = f, policy = 3 }
    h.attitudeTowards <- function(id) {
        if (!(id in f._att)) f._att[id] <- attitude()
        local a = f._att[id]
        a.atWar = pk(f.id, id) in M.world.wars
        return a
    }
    return h
}

// the production AI handle setProductionControllers passes (FactionProductionAi): the engine's own troop
// priorities for this pass, recomputed every pass (so a script's multiples never compound)
M.prodBase <- { [0] = 200, [1] = 120, [2] = 40, [3] = 0, [4] = 60, [5] = 0 }
M.prod <- function(f) {
    if (!("_rb" in f)) f._rb <- {}
    foreach (c, v in M.prodBase) f._rb[c] <- v
    local h = { aiFaction = { faction = f } }
    h.recruitBias <- function(c) { return c in f._rb ? f._rb[c] : null }
    h.setRecruitBias <- function(c, v) { if (!(c in f._rb)) return false; f._rb[c] = v; return true }
    return h
}

M.fire <- function(name, ...) {
    if (!(name in M.hooks)) return 0
    foreach (fn in M.hooks[name]) fn.acall([null].extend(vargv))
    return M.hooks[name].len()
}

// run one AI round: the engine's own attitudes first (a fixed organic band), then the hook
M.round <- function(turn) {
    campaign.turnNumber = turn
    M.fire("turnChanged", turn)
    foreach (f in M.world.factions) {
        if (f.isPlayerControlled == 1 || f.status != 0) continue
        foreach (o in M.world.factions) if (o.id != f.id) {
            local a = M.ltgd(f).attitudeTowards(o.id)
            a.invadePriority = M.neighbours(f.id, o.id) ? 400 : 0
            a.invasionType = 0
        }
        M.fire("setProductionControllers", M.prod(f))   // the engine: production init first, then the strategy
        M.fire("calculateLtgd", M.ltgd(f))
    }
}

return M
