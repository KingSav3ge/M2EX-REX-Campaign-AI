// adapters/m2ex/adapter.nut - the M2EX (Medieval II) side of the engine interface the core calls (AI2.E).
// docs/hooks.md lists every engine name used here. Every read is wrapped: a member that is missing or
// throws reads as the fallback, so a binding change degrades to "less steering", never to a script error.
//
// Interface (the REX adapter implements the same):
//   name, caps { labels, standing, policy, counters, betrayal }
//   on(hook, fn)  log(text)  store()  campaignOpen()  isThisMod(pack)  seedText()  counter(name)
//   view(handle)  readRows(handle, view)  writeRows(handle, writes)  setPolicy(handle, p)
//   prodFacts(handle)  recruitBias(handle, category)  setRecruitBias(handle, category, value)

local U = AI2.U

local E = {
    name = "M2EX",
    caps = { labels = true, standing = true, policy = true, counters = true, betrayal = false, production = true }
}

local PREFIX = "[AI2] "
E.log <- function(m) { println(PREFIX + m) }
E.on <- function(hook, fn) {
    try { ::events.on(hook, fn); return true } catch (e) { E.log("events.on(" + hook + ") failed: " + e) }
    return false
}
E.store <- function() {
    try { if ("persistent" in getroottable()) return ::persistent } catch (e) {}
    return null
}

// ---------------------------------------------------------------- safe reads
local function get(o, k) {
    if (o == null) return null
    try { local v = o[k]; if (typeof v == "function") v = v.call(o); return v } catch (e) {}
    return null
}
local function camp() {
    try { local c = ::Campaign.current(); if (c != null && U.truthy(get(c, "isOpen"))) return c } catch (e) {}
    return null
}
E.campaignOpen <- function() { return camp() != null }

local WAR = null, ALLIANCE = null, SUZERAIN = null
local function relations() {
    if (WAR != null) return
    try { WAR = ::Enum.DiplomaticRelation.war; ALLIANCE = ::Enum.DiplomaticRelation.alliance; SUZERAIN = ::Enum.DiplomaticRelation.suzerain } catch (e) {}
    if (WAR == null) WAR = -1
}

// the turn's cache of every faction's own facts (the same for every realm that plans this round)
local C = { turn = -999, list = [], byId = {}, byKey = {} }

local function fkey(f) { local n = get(f, "name"); return n == null ? "" : n }

local function religion(f) {
    local r = get(f, "religionId")
    if (r == null || r < 0) return ""
    try { local n = ::game.religionName(r); if (n != null) return n } catch (e) {}
    return r.tostring()
}
local function family(pack, faith) {
    if (faith == "") return ""
    return ("faith_families" in pack && faith in pack.faith_families) ? pack.faith_families[faith] : faith
}
local function strength(f) {
    local st = null
    try { st = f.aiStats() } catch (e) {}
    local v = U.num(get(st, "freeArmyStrength"), -1.0)
    if (v <= 0.0) v = U.num(get(st, "armyStrength"), -1.0)
    if (v <= 0.0) v = U.num(get(f, "armyCount"), 0.0) * 100.0   // before the first AI turn the stats read 0
    return v
}
local function coastal(f) {
    if (U.truthy(get(f, "hasSeaAccess")) || U.num(get(f, "portCount"), 0.0) > 0) return true
    return false
}

local function ruler(f) {
    local rec = get(f, "leader")
    if (rec == null) return null
    local function attr(k) { return U.num(get(rec, k), 0.0) }
    local chiv = attr("chivalry")
    local nm = get(rec, "fullName")
    if (nm == null || nm == "") nm = get(rec, "shortName")
    local traits = []
    local t = get(rec, "firstTrait"), guard = 0
    while (t != null && guard < 200) {
        guard++
        local tn = get(t, "name")
        if (tn != null) traits.append([tn, U.num(get(t, "level"), 1.0)])
        t = get(t, "next")
    }
    return {
        name = nm == null ? "" : nm.tostring(), age = U.num(get(rec, "age"), 35.0), traits = traits,
        attrs = { command = attr("command"), chivalry = chiv > 0 ? chiv : 0.0, dread = chiv < 0 ? -chiv : 0.0,
                  piety = attr("piety"), influence = attr("influence"), authority = attr("authority"),
                  management = attr("management"), loyalty = attr("loyalty") }
    }
}

local function refresh(c, turn) {
    if (C.turn == turn) return
    C.turn = turn; C.list = []; C.byId = {}; C.byKey = {}
    local limit = U.num(get(c, "factionIdLimit"), 0.0).tointeger()
    local fs = []
    if (limit > 0) {
        for (local i = 0; i < limit; i++) { local f = null; try { f = c.factionById(i) } catch (e) {} if (f != null) fs.append(f) }
    } else {
        local n = U.num(get(c, "factionCount"), 0.0).tointeger()
        for (local i = 0; i < n; i++) { local f = null; try { f = c.factionByOrder(i) } catch (e) {} if (f != null) fs.append(f) }
    }
    foreach (f in fs) {
        local key = fkey(f)
        if (key == "") continue
        local id = get(f, "id")
        local status = U.num(get(f, "status"), 0.0)
        local e = { f = f, id = id, key = key, alive = status == 0.0 && U.num(get(f, "settlementCount"), 0.0) + U.num(get(f, "armyCount"), 0.0) > 0,
                    isPlayer = U.truthy(get(f, "isPlayerControlled")), towns = U.num(get(f, "settlementCount"), 0.0),
                    strength = strength(f), faith = religion(f), coastal = coastal(f) }
        C.list.append(e); C.byId[id.tostring()] <- e; C.byKey[key] <- e
    }
}

// every faction object in the campaign (for the start-of-campaign roll)
E.factions <- function() {
    local c = camp()
    if (c == null) return []
    refresh(c, E.turn())
    return C.list.map(@(e) e.f)
}
E.turn <- function() {
    local c = camp()
    return c == null ? 0 : U.num(get(c, "turnNumber"), 0.0).tointeger()
}
E.isThisMod <- function(pack) {
    local c = camp()
    if (c == null) return false
    // script/modules can be shared by every mod on the computer: pack.mod_folder ties the module to one of them
    if ("mod_folder" in pack && pack.mod_folder != "") {
        local running = null
        try { running = ::game.modName() } catch (e) {}
        if (running != null && running.tostring().tolower() != pack.mod_folder.tolower()) return false
    }
    if (!("signature" in pack) || pack.signature.len() == 0) return true
    foreach (k in pack.signature) { try { if (c.factionByName(k) == null) return false } catch (e) { return false } }
    return true
}
E.seedText <- function() {
    local c = camp()
    local s = "ai2"
    try { s += "|" + get(c, "startYear") + "|" + fkey(c.playerFaction(0)) } catch (e) {}
    return s
}
E.counter <- function(name) {
    local c = camp()
    try { local v = c.getEventCounter(name); return v == null ? 0 : v.tointeger() } catch (e) {}
    return 0
}

local function stance(c, rel, a, b) {
    if (rel == null || rel < 0) return false
    try { return c.checkStance(rel, a, b) == true } catch (e) {}
    return false
}
local function atWar(c, a, b) {
    relations()
    if (WAR >= 0) return stance(c, WAR, a, b)
    try { return get(c.diplomacyWith(get(a, "id"), get(b, "id")), "state") == 600 } catch (e) {}
    return false
}

// ---------------------------------------------------------------- the view
// light = true: who and where only (no stances, standing or foes) - for rolling every realm's reign at the start
E.view <- function(handle, light = false) {
    local c = camp()
    if (c == null) return null
    local pack = AI2.pack
    local f = get(handle, "faction")
    if (f == null) f = get(get(handle, "aiFaction"), "faction")
    if (f == null) return null
    local turn = E.turn()
    refresh(c, turn)
    relations()
    local key = fkey(f)
    local me = (key in C.byKey) ? C.byKey[key] : null
    if (me == null) return null
    local myId = get(f, "id")
    local lastFoe = ""
    local lo = get(f, "lastOpponentId")
    if (lo != null && lo.tostring() in C.byId && lo != myId) lastFoe = C.byId[lo.tostring()].key
    local self = {
        id = myId, key = key, isPlayer = U.truthy(get(f, "isPlayerControlled")), isRebel = key == pack.rebel_faction,
        towns = U.num(get(f, "settlementCount"), 0.0), money = U.num(get(f, "money"), 0.0), income = U.num(get(f, "netIncome"), 0.0),
        strength = strength(f), faith = me.faith, family = family(pack, me.faith), lastFoe = lastFoe,
        coastal = coastal(f), ruler = ruler(f)
    }
    local others = [], enemies = []
    foreach (e in C.list) {
        if (e.key == key) continue
        local o = {
            id = e.id, key = e.key, alive = e.alive, isPlayer = e.isPlayer, isRebel = e.key == pack.rebel_faction,
            towns = e.towns, strength = e.strength, faith = e.faith, family = family(pack, e.faith), coastal = e.coastal,
            atWar = false, allied = false, protectorate = false, neighbour = false, nearby = false, hostile = false,
            standing = 0.0, foes = []
        }
        if (e.alive && light) {
            try { o.neighbour = f.isNeighbourFaction(e.f) == true } catch (err) {}
        } else if (e.alive) {
            o.atWar = atWar(c, f, e.f)
            o.allied = stance(c, ALLIANCE, f, e.f)
            o.protectorate = stance(c, SUZERAIN, f, e.f)
            try { o.neighbour = f.isNeighbourFaction(e.f) == true } catch (err) {}
            if (E.caps.standing) {
                try { o.standing = U.num(f.standingTowards(e.f), 0.0) } catch (err) {
                    try { o.standing = U.num(get(c.diplomacyWith(myId, e.id), "standing"), 0.0) } catch (err2) {}
                }
                o.hostile = o.standing <= -0.3
            }
            if (o.atWar) enemies.append(e)
        }
        others.append(o)
    }
    if (light) return { turn = turn, self = self, others = others }
    // who else is fighting our enemies (for allies and aid): only realms we might court or help
    foreach (o in others) {
        if (!o.alive || o.atWar || o.isRebel) continue
        if (!(o.neighbour || o.allied)) continue
        local of = C.byKey[o.key].f
        foreach (e in enemies) if (e.key != o.key && atWar(c, of, e.f)) o.foes.append(e.key)
    }
    return { turn = turn, self = self, others = others }
}

local FIELDS = ["invadePriority", "invasionType", "defendType", "defendPriority", "wantsPeace", "wantsAlliance", "wantsProtection", "atWar"]

E.readRows <- function(handle, view) {
    local rows = []
    foreach (o in view.others) {
        if (!o.alive) continue
        local att = null
        try { att = handle.attitudeTowards(o.id) } catch (e) {}
        if (att == null) continue
        local r = { id = o.id, key = o.key }
        foreach (fl in FIELDS) r[fl] <- get(att, fl)
        r.atWar = U.truthy(r.atWar) || o.atWar
        rows.append(r)
    }
    return rows
}

E.writeRows <- function(handle, writes) {
    local n = 0
    foreach (w in writes) {
        local att = null
        try { att = handle.attitudeTowards(w.id) } catch (e) {}
        if (att == null) continue
        foreach (fl, v in w.set) {
            try { att[fl] = v; n++ } catch (e) { E.log("WARN attitude " + fl + " not writable: " + e) }
        }
    }
    return n
}

E.setPolicy <- function(handle, p) {
    try { handle.policy = p; return true } catch (e) {}
    return false
}

// ---------------------------------------------------------------- production
// handle: the FactionProductionAi that setProductionControllers passes (aiFaction.faction is its realm)
E.prodFacts <- function(handle) {
    local f = get(get(handle, "aiFaction"), "faction")
    if (f == null) return null
    local key = fkey(f)
    if (key == "") return null
    return { key = key, isPlayer = U.truthy(get(f, "isPlayerControlled")), isRebel = key == AI2.pack.rebel_faction, coastal = coastal(f) }
}
E.recruitBias <- function(handle, cat) {
    try { local v = handle.recruitBias(cat); return v == null ? null : v.tointeger() } catch (e) {}
    return null
}
E.setRecruitBias <- function(handle, cat, v) {
    try { return handle.setRecruitBias(cat, v) == true } catch (e) {}
    return false
}

AI2.E <- E
