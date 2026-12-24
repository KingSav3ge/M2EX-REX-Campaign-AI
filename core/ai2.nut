// core/ai2.nut - the turn flow. Engine-neutral: everything it knows about the game comes through the adapter
// (AI2.E, adapters/<engine>/adapter.nut) and the mod's data pack (AI2.pack, packs/<mod>/).
//
// One hook does the work: calculateLtgd, once per AI realm per turn. There the engine has just set its own
// attitudes from its AI database, and strategy and diplomacy have not run yet. For that realm:
//   1. read the view (self, every other realm) through the adapter
//   2. new ruler? roll a temperament; ambition due? roll one; note the era, moods and the ledger
//   3. compose the knobs, plan (target, wars, peace, allies, policy, budget, army goals)
//   4. write the changed attitude rows and the policy
// The player's realm is never steered.

local U = AI2.U

local ST = { ready = false, root = null, cache = {}, mix = {}, warned = {}, sumTurn = -1,
             stats = { realms = 0, rows = 0, newTargets = 0, peace = 0, debt = 0, ms = 0.0, calls = 0, prod = 0, prodWrites = 0, prodDebt = 0 } }

local function log(m) { AI2.E.log(m) }
local function warn_once(k, m) { if (k in ST.warned) return; ST.warned[k] <- true; log("WARN " + m) }

local function rule(k, d) {
    local pk = AI2.pack
    return ("rules" in pk && k in pk.rules) ? pk.rules[k] : d
}

local function now_ms() {
    try { return require("datetime").clock() * 1000.0 } catch (e) {}
    return 0.0
}

local POLICY = AI2.P.POLICY

// ---------------------------------------------------------------- era
local function updateEra(root, turn) {
    local pk = AI2.pack
    if (!("eras" in pk) || pk.eras.len() == 0) return
    local cycle = rule("era_turns", 0)
    if (cycle <= 0) {
        // eras by turn range: { from, to }
        foreach (e in pk.eras) if ("from" in e && turn >= e.from && turn <= ("to" in e ? e.to : 99999)) {
            if (root.era != e.key) { root.era = e.key; root.eraTurn = turn; log(U.format("t%d era: %s", turn, "name" in e ? e.name : e.key)) }
            return
        }
        return
    }
    if (root.eraTurn >= 0 && turn - root.eraTurn < cycle) return
    local w = {}
    foreach (e in pk.eras) w[e.key] <- U.num("w" in e ? e.w : 1.0, 1.0)
    local k = U.pick(w, U.roll(root.seed, "era", turn / cycle))
    if (k != null) { root.era = k; root.eraTurn = turn; log(U.format("t%d era: %s", turn, k)) }
}

// ---------------------------------------------------------------- reign and ambition
local function legacyTemper(key) {
    local pk = AI2.pack
    if (!("legacy" in pk) || !AI2.E.caps.counters) return ""
    local lg = pk.legacy
    local t = AI2.E.counter(lg.temper_prefix + key)
    if (t > 0 && t <= lg.temper_keys.len()) {
        local k = lg.temper_keys[t - 1]
        if (k in pk.temperaments) return k
    }
    return ""
}

// A mod that already rolls its own ruler temperaments and ambitions can hand them to AI2:
// AI2.personality = function(key) -> null, or { temper = "", amb = "", target = "" } (empty = AI2 rolls its own).
// The planner then steers by the character the player is told about, not by a second roll.
local function external(key) {
    if (AI2.personality == null) return null
    local p = null
    try { p = AI2.personality(key) } catch (e) { warn_once("personality", "personality source: " + e) }
    return typeof p == "table" ? p : null
}

local function updateReign(root, rec, view, info) {
    local ext = external(view.self.key)
    if (ext != null && "temper" in ext && ext.temper != "" && ext.temper in AI2.pack.temperaments) {
        local nm = (view.self.ruler == null || view.self.ruler.name == "") ? "?" : view.self.ruler.name
        local changed = rec.temper != ext.temper || rec.ruler != nm
        rec.temper = ext.temper
        rec.ruler = nm
        return changed
    }
    local r = view.self.ruler
    local name = (r == null || r.name == "") ? "?" : r.name
    if (rec.ruler == name) return false
    local first = rec.ruler == ""
    local t = first ? legacyTemper(view.self.key) : ""
    if (t == "") t = AI2.T.rollTemperament(AI2.pack, root.seed, view.self.key, r == null ? { name = name, attrs = {} } : r)
    rec.ruler = name
    rec.temper = t == null ? "" : t
    if (!first || rule("log_first_reigns", false)) log(U.format("t%d %s: %s rules, %s", view.turn, view.self.key, name,
        rec.temper in AI2.pack.temperaments && "name" in AI2.pack.temperaments[rec.temper] ? AI2.pack.temperaments[rec.temper].name : rec.temper))
    return true
}

local function updateAmbition(root, rec, view, info) {
    local ext = external(view.self.key)
    if (ext != null && "amb" in ext && ext.amb != "" && ext.amb in AI2.pack.ambitions) {
        if (rec.amb != ext.amb) rec.ambTurn = view.turn
        rec.amb = ext.amb
        rec.ambTarget = ("target" in ext && ext.target != null) ? ext.target : ""
        return
    }
    local every = rule("ambition_turns", 20)
    if (rec.amb != "" && view.turn - rec.ambTurn < every && rec.ambTurn <= view.turn) return
    local a = AI2.T.rollAmbition(AI2.pack, root.seed, view.self.key, info, view.turn)
    rec.amb = a == null ? "" : a
    rec.ambTurn = view.turn
    rec.ambTarget = ""
    if (rec.amb == "" || !("target" in AI2.pack.ambitions[rec.amb])) return
    local want = AI2.pack.ambitions[rec.amb].target
    local best = "", bestV = -1.0
    foreach (o in view.others) {
        if (!o.alive || o.isRebel || o.isPlayer && !rule("player_as_rival", true)) continue
        if (want == "rival") {
            local v = U.contains(info.rivals, o.key) ? 10.0 : 0.0
            if (o.neighbour) v += 2.0 + U.num(o.towns, 0.0) / 10.0
            if (o.family != view.self.family) v += 1.0
            if (v > bestV && (v >= 2.0)) { bestV = v; best = o.key }
        } else if (want == "partner") {
            local v = U.contains(info.partners, o.key) ? 10.0 : 0.0
            if (o.family == view.self.family && o.neighbour) v += 2.0
            if (v > bestV && v >= 2.0) { bestV = v; best = o.key }
        }
    }
    rec.ambTarget = best
}

// ---------------------------------------------------------------- one realm, one turn
local function steer(handle) {
    local pk = AI2.pack, E = AI2.E
    local t0 = now_ms()
    local view = E.view(handle)
    if (view == null || view.self == null || view.self.isPlayer || view.self.isRebel) return
    local root = ST.root
    root.turn = view.turn
    local key = view.self.key
    local rec = AI2.S.faction(root, key)
    local info = AI2.T.info(pk, key, view.self.family)
    view.rivals <- info.rivals

    updateEra(root, view.turn)
    updateReign(root, rec, view, info)
    updateAmbition(root, rec, view, info)

    // facts for the moods and the ledger
    AI2.S.remember(rec, view.turn, view.self.towns.tointeger(), rule("history_turns", 6))
    local sw = AI2.S.swing(rec)
    local wars = 0
    foreach (o in view.others) if (o.alive && o.atWar && !o.isRebel) wars++
    local th = AI2.P.threat(view)
    local knobs0 = AI2.T.compose(pk, rec, { info = info, era = root.era, traits = view.self.ruler == null ? [] : view.self.ruler.traits, moods = [] })
    AI2.L.update(pk, rec.ledger, view.self, knobs0, ("budget" in rec.plan) ? rec.plan.budget : null, view.turn)
    local moods = AI2.T.moods(pk, { wars = wars, money = rec.ledger.debt ? -1 : view.self.money, lost = sw.lost, taken = sw.taken, threat = th.total })
    local knobs = AI2.T.compose(pk, rec, { info = info, era = root.era, traits = view.self.ruler == null ? [] : view.self.ruler.traits, moods = moods })

    // plan
    local old = rec.plan
    local plan = AI2.P.plan(pk, view, knobs, info, rec, rec.ledger)
    rec.plan = AI2.S.slimPlan(plan)
    rec.plan.budget <- plan.budget
    // the ledger's envelopes follow this turn's budget
    AI2.L.update(pk, rec.ledger, view.self, knobs, plan.budget, view.turn)

    // attitudes
    local rows = E.readRows(handle, view)
    local writes = AI2.A.rows(pk, plan, knobs, view, rows)
    local n = E.writeRows(handle, writes)
    if (E.caps.policy) E.setPolicy(handle, plan.policy)

    ST.cache[key] <- { knobs = knobs, plan = plan, moods = moods, turn = view.turn }
    local ms = now_ms() - t0
    local st = ST.stats
    st.realms++; st.rows += n; st.ms += ms; st.calls++
    if (plan.peace.len()) st.peace++
    if (rec.ledger.debt) st.debt++

    local changed = old.target != plan.target || old.policy != plan.policy || old.peace.len() != plan.peace.len() || old.allies.len() != plan.allies.len()
    if (plan.target != "" && old.target != plan.target) st.newTargets++
    if (changed || rule("log_every_plan", false)) {
        local top = ""
        foreach (s in plan.top) top += U.format(" %s:%s(%s)", s.key, U.f2(s.score), s.why.len() ? s.why.reduce(@(a, b) a + "+" + b) : "-")
        log(U.format("t%d %s [%s%s%s] target=%s%s until t%d | wars %d/%d peace=%s allies=%s%s | %s | army %s build %s fleet %s save %s | threat %s%s | rows %d | top%s",
            view.turn, key, rec.temper, rec.amb != "" ? "/" + rec.amb : "", moods.len() ? "/" + moods.reduce(@(a, b) a + "+" + b) : "",
            plan.target == "" ? "-" : plan.target, plan.reason != "" ? " (" + plan.reason + ")" : "", plan.until,
            wars, plan.maxWars, plan.peace.len() ? plan.peace.reduce(@(a, b) a + "," + b) : "-",
            plan.allies.len() ? plan.allies.reduce(@(a, b) a + "," + b) : "-", plan.protector != "" ? " protector=" + plan.protector : "",
            POLICY[plan.policy], U.f2(plan.budget.army), U.f2(plan.budget.build), U.f2(plan.budget.fleet), U.f2(plan.budget.save),
            U.f2(plan.threat), plan.worst != "" ? " (" + plan.worst + ")" : "", n, top))
    }
}

// ---------------------------------------------------------------- what a realm recruits (core/production.nut)
local function produce(handle) {
    local pk = AI2.pack, E = AI2.E
    if (!rule("production", true) || !E.caps.production) return
    local f = E.prodFacts(handle)
    if (f == null || f.isPlayer || f.isRebel || !(f.key in ST.root.f)) return
    local rec = ST.root.f[f.key]
    local c = (f.key in ST.cache) ? ST.cache[f.key] : null
    local knobs = null
    if (c != null) knobs = c.knobs
    else {
        local info = AI2.T.info(pk, f.key, "")
        knobs = AI2.T.compose(pk, rec, { info = info, era = ST.root.era, traits = [], moods = [] })
    }
    local plan = ("policy" in rec.plan) ? rec.plan : null
    local th = c != null ? U.num(c.plan.threat, 0.0) : 0.0
    local r = AI2.R.mix(pk, rec, knobs, plan, rec.ledger, { coastal = f.coastal, threat = th, beleaguered = rule("beleaguered_threat", 1.5) })
    local w = AI2.R.apply(E, handle, r.m)
    local st = ST.stats
    st.prod++
    st.prodWrites += w.len()
    if (rec.ledger.debt) st.prodDebt++
    ST.mix[f.key] <- { turn = E.turn(), m = r.m, why = r.why, writes = w }
    if (rule("log_production", false) && w.len() > 0) {
        local s = ""
        foreach (cat, ov in w) s += U.format(" %s %d>%d", cat, ov[0], ov[1])
        log(U.format("t%d %s recruits:%s%s", E.turn(), f.key, s, r.why.len() ? " (" + r.why.reduce(@(a, b) a + ", " + b) + ")" : ""))
    }
}

local function summary(turn) {
    local st = ST.stats
    if (st.calls == 0) return
    log(U.format("t%d SUMMARY %d realm-turns: %d new targets, %d seeking peace, %d in debt, %d attitude rows written, %.1f ms per realm",
        turn, st.calls, st.newTargets, st.peace, st.debt, st.rows, st.calls ? st.ms / st.calls : 0.0))
    if (st.prod > 0)
        log(U.format("t%d PRODUCTION %d realm-turns re-mixed (%d category writes), %d cut for debt", turn, st.prod, st.prodWrites, st.prodDebt))
    ST.stats = { realms = 0, rows = 0, newTargets = 0, peace = 0, debt = 0, ms = 0.0, calls = 0, prod = 0, prodWrites = 0, prodDebt = 0 }
}

// ---------------------------------------------------------------- start
// a fresh campaign: every AI realm gets its ruler's temperament and an ambition before the first turn, so the
// player can be shown who their neighbours are (the AI's own plans still wait for its first turn)
local function prime() {
    local n = 0
    updateEra(ST.root, AI2.E.turn())
    foreach (f in AI2.E.factions()) {
        local view = null
        try { view = AI2.E.view({ faction = f }, true) } catch (e) { warn_once("prime", "prime: " + e); continue }
        if (view == null || view.self == null || view.self.isPlayer || view.self.isRebel) continue
        local rec = AI2.S.faction(ST.root, view.self.key)
        local info = AI2.T.info(AI2.pack, view.self.key, view.self.family)
        updateReign(ST.root, rec, view, info)
        updateAmbition(ST.root, rec, view, info)
        n++
    }
    return n
}

local function init() {
    if (ST.ready) return true
    local E = AI2.E
    if (!E.campaignOpen()) return false
    if (!E.isThisMod(AI2.pack)) { warn_once("mod", "data pack " + AI2.pack.mod + " does not match this campaign; AI2 stays idle"); return false }
    ST.root = AI2.S.root(E.store(), AI2.pack.ns)
    if (ST.root.seed == 0) ST.root.seed = U.hash(E.seedText()) + 1
    ST.ready = true
    local saved = ST.root.f.len()
    local primed = saved == 0 ? prime() : 0
    log(U.format("ready: pack %s v%s, engine %s, %d faction records saved, state v%d%s", AI2.pack.mod, AI2.pack.version, E.name,
        saved, ST.root.v, primed > 0 ? U.format(", %d new reigns rolled", primed) : ""))
    if (primed > 0 && AI2.onPrimed != null) try { AI2.onPrimed() } catch (e) { warn_once("primed", "onPrimed: " + e) }
    return true
}

AI2.start <- function() {
    local E = AI2.E
    E.on("calculateLtgd", function(handle, ...) {
        if (!AI2.enabled) return
        try { if (init()) steer(handle) } catch (e) { warn_once("ltgd", "calculateLtgd: " + e) }
    })
    E.on("setProductionControllers", function(handle, ...) {
        if (!AI2.enabled) return
        try { if (init()) produce(handle) } catch (e) { warn_once("prod", "setProductionControllers: " + e) }
    })
    E.on("turnChanged", function(turn, ...) {
        if (!AI2.enabled || !ST.ready) return
        try { if (turn % rule("summary_turns", 10) == 0) summary(turn) } catch (e) { warn_once("sum", "summary: " + e) }
    })
    E.on("unloadCampaign", function(...) { ST.ready = false; ST.root = null; ST.cache = {}; ST.mix = {} })
    try { init() } catch (e) { log("init at load failed: " + e) }
}

// ---------------------------------------------------------------- what other modules and the console read
AI2.state <- function(key) {
    if (!ST.ready || !(key in ST.root.f)) return null
    local rec = ST.root.f[key]
    local c = (key in ST.cache) ? ST.cache[key] : null
    return { temper = rec.temper, amb = rec.amb, ambTarget = rec.ambTarget, ruler = rec.ruler, era = ST.root.era,
             target = rec.plan.target, policy = POLICY[rec.plan.policy], knobs = c == null ? null : c.knobs,
             moods = c == null ? [] : c.moods, ledger = U.copy(rec.ledger), mix = (key in ST.mix) ? U.copy(ST.mix[key]) : null }
}
AI2.ledgerRequest <- function(key, kind, amount) {
    if (!ST.ready || !(key in ST.root.f)) return true   // unknown realm: not ours to refuse
    return AI2.L.request(ST.root.f[key].ledger, kind, amount)
}
AI2.describe <- function(key) {
    local s = AI2.state(key)
    if (s == null) return key + ": no AI2 record"
    local t = s.temper in AI2.pack.temperaments && "name" in AI2.pack.temperaments[s.temper] ? AI2.pack.temperaments[s.temper].name : s.temper
    local a = s.amb in AI2.pack.ambitions && "name" in AI2.pack.ambitions[s.amb] ? AI2.pack.ambitions[s.amb].name : s.amb
    return U.format("%s: %s rules, %s; ambition %s%s; %s; target %s; %s", key, s.ruler, t, a,
        s.ambTarget != "" ? " (" + s.ambTarget + ")" : "", s.knobs == null ? "not yet planned" : AI2.T.describe(s.knobs),
        s.target == "" ? "none" : s.target, s.policy)
}
AI2.debugState <- function() { return ST }
