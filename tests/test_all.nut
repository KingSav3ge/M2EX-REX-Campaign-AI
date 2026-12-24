// tests/test_all.nut - mock tests of the core, run with the real Quirrel compiler and VM (see README.md).
//   sh tools/test.sh
// Covers: temperament, planner scoring, attitudes, ledger, save state and migration, and a whole
// campaign of turns through the M2EX adapter against tests/mock_engine.nut.

local format = require("string").format
local M = require("mock_engine.nut")

local R = { pass = 0, fail = 0 }
local function check(cond, msg) {
    if (cond) R.pass++
    else { R.fail++; println("FAIL " + msg) }
}
local function section(s) { println("-- " + s) }

// no nulls and no functions anywhere: what ::persistent may hold
local function saveable(x, path) {
    local t = typeof x
    if (x == null) { println("  null at " + path); return false }
    if (t == "function" || t == "closure" || t == "nativeclosure" || t == "instance") { println("  " + t + " at " + path); return false }
    if (t == "table") { foreach (k, v in x) if (!saveable(v, path + "." + k)) return false }
    if (t == "array") { foreach (i, v in x) if (!saveable(v, path + "[" + i + "]")) return false }
    return true
}

local AI2 = require("../build/test/ai2_base_game_m2ex.nut")
local U = AI2.U, T = AI2.T, P = AI2.P, A = AI2.A, L = AI2.L, S = AI2.S
local pack = AI2.pack
local logs = []
AI2.E.log = function(m) { logs.append(m) }

// ------------------------------------------------------------------ temperament
section("temperament")
{
    local info = T.info(pack, "venice", "christian_w")
    check(info.type == "merchant", "venice is a merchant realm in the base-game pack")
    local root = T.typeVec(pack, info)
    foreach (k in T.KNOBS) check(root[k] >= 0.0 && root[k] <= 1.0, "type vector in 0..1: " + k)
    local st = { temper = "warrior", amb = "conquest" }
    local k1 = T.compose(pack, st, { info = info, era = "", traits = [], moods = ["overstretched", "bankrupt"] })
    foreach (k in T.KNOBS) {
        check(k1[k] >= 0.0 && k1[k] <= 1.0, "composed knob in 0..1: " + k)
        check(U.clamp(k1[k] - root[k], -0.3001, 0.3001) == k1[k] - root[k], "drift cap holds for " + k)
    }
    // a strong commander is likelier to be warrior than an unwarlike ruler
    local warrior = 0, calm = 0
    for (local i = 0; i < 400; i++) {
        local r1 = { name = "a" + i, attrs = { command = 9.0, piety = 0.0, influence = 0.0, management = 0.0, dread = 0.0, chivalry = 0.0 } }
        local r2 = { name = "a" + i, attrs = { command = 0.0, piety = 0.0, influence = 0.0, management = 0.0, dread = 0.0, chivalry = 0.0 } }
        if (T.rollTemperament(pack, 7, "france", r1) == "warrior") warrior++
        if (T.rollTemperament(pack, 7, "france", r2) == "warrior") calm++
    }
    check(warrior > calm * 2, format("command 9 rolls warrior more often (%d vs %d of 400)", warrior, calm))
    check(T.rollTemperament(pack, 7, "france", { name = "x", attrs = {} }) == T.rollTemperament(pack, 7, "france", { name = "x", attrs = {} }),
          "temperament rolls are deterministic")
    local a = T.rollAmbition(pack, 7, "france", info, 10)
    check(a in pack.ambitions, "ambition roll names a pack ambition")
    check(T.moods(pack, { wars = 3, money = -10, lost = 2, taken = 0, threat = 0.0 }).len() == 3, "overstretched, bankrupt, humbled")
}

// ------------------------------------------------------------------ planner
// a view by hand: me (strong, catholic), a weak islamic neighbour, a strong orthodox neighbour, an ally, rebels
local function realm(key, o) {
    local r = { id = 0, key = key, alive = true, isPlayer = false, isRebel = false, towns = 3, strength = 1000.0, faith = "catholic",
                family = "christian_w", coastal = false, atWar = false, allied = false, protectorate = false, neighbour = true,
                nearby = false, hostile = false, standing = 0.0, foes = [] }
    foreach (k, v in o) r[k] = v
    return r
}
local function view(others, me) {
    local self = { id = 99, key = "me", isPlayer = false, isRebel = false, towns = 5, money = 6000.0, income = 400.0, strength = 3000.0,
                   faith = "catholic", family = "christian_w", lastFoe = "", coastal = false, ruler = { name = "k", attrs = {}, traits = [] } }
    if (me != null) foreach (k, v in me) self[k] = v
    return { turn = 10, self = self, others = others, rivals = [] }
}
local AGG = {}
foreach (k in T.KNOBS) AGG[k] <- 0.5
AGG.aggression = 0.8; AGG.ambition = 0.7; AGG.zeal = 0.8; AGG.caution = 0.3; AGG.patience = 0.4
local CALM = U.copy(AGG)
CALM.aggression = 0.15; CALM.ambition = 0.2; CALM.zeal = 0.2; CALM.caution = 0.85; CALM.patience = 0.8; CALM.risk = 0.2
local info0 = { key = "me", type = "kingdom", group = "kingdom", family = "christian_w", rivals = [], partners = [], vec = null, label = "" }
local blank = { plan = null, ambTarget = "" }

section("planner")
{
    local others = [
        realm("weak_islam", { id = 1, strength = 600.0, faith = "islam", family = "islam" }),
        realm("strong_orth", { id = 2, strength = 9000.0, faith = "orthodox", family = "christian_e" }),
        realm("friend", { id = 3, allied = true }),
        realm("far", { id = 4, neighbour = false, strength = 100.0, faith = "islam", family = "islam" })
    ]
    local v = view(others, null)
    local p = P.plan(pack, v, AGG, info0, blank, null)
    check(p.target == "weak_islam", "aggressive zealot targets the weak neighbour of another faith (got " + p.target + ")")
    check(!U.contains([p.target], "far"), "a realm out of reach is not a target")
    local pc = P.plan(pack, v, CALM, info0, blank, null)
    check(pc.target == "", "a calm, cautious realm picks no target (got " + pc.target + ")")
    check(pc.budget.army < p.budget.army, "the aggressive realm spends more on its army")
    local s = 0.0
    foreach (k, x in p.budget) s += x
    check(s > 0.999 && s < 1.001, "budget shares sum to 1")

    // the target is kept until its time is up
    local st = { plan = { target = "weak_islam", until = 20, reason = "x", policy = 3, peace = [], allies = [], protector = "" }, ambTarget = "" }
    local p2 = P.plan(pack, view([realm("weak_islam", { id = 1, strength = 600.0, faith = "islam", family = "islam" }),
                                  realm("weaker", { id = 5, strength = 100.0, faith = "islam", family = "islam" })], null), AGG, info0, st, null)
    check(p2.target == "weak_islam" && p2.until == 20 && p2.reason == "kept", "a sticky target holds until its turn")

    // too many wars: peace with the ones that are not the target
    local wars = [realm("w1", { id = 11, atWar = true, strength = 2500.0 }), realm("w2", { id = 12, atWar = true, strength = 2500.0 }),
                  realm("w3", { id = 13, atWar = true, strength = 2500.0 }), realm("w4", { id = 14, atWar = true, strength = 2500.0 })]
    local p3 = P.plan(pack, view(wars, null), CALM, info0, blank, null)
    check(p3.peace.len() >= 3, format("a cautious realm in 4 wars seeks peace in at least 3 (got %d)", p3.peace.len()))
    // broke: no new target, peace everywhere
    local p4 = P.plan(pack, view(wars, null), AGG, info0, blank, { debt = true })
    check(p4.target == "" && p4.peace.len() == 4, "in debt: no new target and peace with all four")
    // rebels are never offered peace, and are a fair target
    local p5 = P.plan(pack, view([realm("slave", { id = 0, isRebel = true, atWar = true, strength = 200.0 })], null), AGG, info0, blank, null)
    check(p5.peace.len() == 0 && p5.target == "slave", "rebels: no peace, and they are the target")
    // allies: same faith, fighting our target
    local allyv = [realm("weak_islam", { id = 1, strength = 600.0, faith = "islam", family = "islam" }),
                   realm("cousin", { id = 6, foes = ["weak_islam"] })]
    local p6 = P.plan(pack, view(allyv, null), AGG, info0, blank, null)
    check(U.contains(p6.allies, "cousin"), "courts the realm of its faith already fighting its target")
    // the threat picks a defend goal and survive policy when overwhelming
    local p7 = P.plan(pack, view([realm("huge", { id = 7, atWar = true, strength = 30000.0 })], null), CALM, info0, blank, null)
    check(p7.policy == 4 && p7.worst == "huge", "overwhelmed: survive policy against the worst threat")
}

section("attitudes")
{
    local others = [realm("weak_islam", { id = 1, strength = 600.0, faith = "islam", family = "islam" }),
                    realm("friend", { id = 3, allied = true }),
                    realm("w1", { id = 11, atWar = true, strength = 2500.0 })]
    local v = view(others, null)
    local p = P.plan(pack, v, AGG, info0, blank, null)
    p.peace = ["w1"]
    local rows = [
        { id = 1, key = "weak_islam", invadePriority = 300, invasionType = 0, defendType = 1, defendPriority = 0, wantsPeace = false, wantsAlliance = false, wantsProtection = false, atWar = false },
        { id = 3, key = "friend", invadePriority = 500, invasionType = 0, defendType = 1, defendPriority = 0, wantsPeace = false, wantsAlliance = false, wantsProtection = false, atWar = false },
        { id = 11, key = "w1", invadePriority = 900, invasionType = 1, defendType = 1, defendPriority = 0, wantsPeace = false, wantsAlliance = false, wantsProtection = false, atWar = true }
    ]
    local out = A.rows(pack, p, AGG, v, rows)
    local by = {}
    foreach (w in out) by[w.key] <- w.set
    check("weak_islam" in by && by.weak_islam.invadePriority >= 900, "the target gets the top invade priority")
    check("w1" in by && by.w1.invadePriority < by.weak_islam.invadePriority, "other wars rank below the target")
    check("w1" in by && by.w1.wantsPeace == true, "peace wanted where the plan says")
    check("friend" in by && by.friend.invadePriority < 200, "an ally is left alone")
    local again = A.rows(pack, p, AGG, v, [{ id = 1, key = "weak_islam", invadePriority = by.weak_islam.invadePriority,
        invasionType = by.weak_islam.invasionType, defendType = 1, defendPriority = 0, wantsPeace = false, wantsAlliance = false, wantsProtection = false, atWar = false }])
    check(again.len() == 0 || !("invadePriority" in again[0].set), "rows already right are not written again")
}

section("ledger")
{
    local rec = L.fresh()
    L.update(pack, rec, { money = 6000, income = 300, towns = 4 }, AGG, { army = 0.5, fleet = 0.1, build = 0.3, save = 0.1 }, 1)
    check(!rec.debt && rec.floor > 0 && rec.army > 0, "a solvent realm has a floor and an army envelope")
    check(L.request(rec, "army", rec.army) && !L.request(rec, "army", 1), "the envelope cannot be overspent")
    L.update(pack, rec, { money = -50, income = -20, towns = 4 }, AGG, null, 2)
    check(rec.debt && !L.request(rec, "build", 10), "in debt: nothing is granted")
    L.update(pack, rec, { money = 400, income = -20, towns = 4 }, AGG, null, 3)
    L.update(pack, rec, { money = 300, income = -20, towns = 4 }, AGG, null, 4)
    check(!rec.debt, "under the floor but 15 turns of losses left is not debt")
    L.update(pack, rec, { money = 150, income = -40, towns = 4 }, AGG, null, 5)
    check(rec.debt, "losing two turns running with under 10 turns left is debt")
    local r2 = L.fresh()
    L.update(pack, r2, { money = 900, income = 50, towns = 8 }, AGG, null, 1)
    check(!r2.debt && r2.floor > 900, "a realm under its floor but in profit is not in debt")
}

section("fixes from the first test run")
{
    // 1. rebels are not a threat, however strong
    local v = view([realm("slave", { id = 0, isRebel = true, atWar = true, strength = 900000.0 }),
                    realm("calm", { id = 2, strength = 500.0 })], null)
    local th = P.threat(v)
    check(th.total < 0.5 && th.worst != "slave", format("rebels at 300x our strength add no threat (total %.2f)", th.total))
    local p = P.plan(pack, v, CALM, info0, blank, null)
    check(p.policy != 4 && p.protector == "", "no survive policy and no protector from rebels alone")
    // 2. weak opportunity targets are refused
    local weakOnly = view([realm("same", { id = 3, strength = 2500.0 })], null)
    local pw = P.plan(pack, weakOnly, AGG, info0, blank, null)
    local top = pw.top.len() ? pw.top[0].score : 0.0
    check(pw.target == "" || top >= 0.45, format("no target below the threshold (top %.2f, target '%s')", top, pw.target))
    // 3. never an ally, a protectorate or our protector, even a rival
    local inf = clone info0
    inf.rivals = ["ally1", "client", "shield"]
    local st3 = { plan = { target = "", until = 0, reason = "", policy = 3, peace = [], allies = [], protector = "shield" }, ambTarget = "" }
    local v3 = view([realm("ally1", { id = 4, allied = true, strength = 100.0, faith = "islam", family = "islam" }),
                     realm("client", { id = 5, protectorate = true, strength = 100.0, faith = "islam", family = "islam" }),
                     realm("shield", { id = 6, strength = 100.0, faith = "islam", family = "islam" })], null)
    local p3 = P.plan(pack, v3, AGG, inf, st3, null)
    check(p3.target == "", "an ally, a protectorate and our protector are never the target (got '" + p3.target + "')")
    // 4. hysteresis: an expired target is renewed unless something clearly better appears
    local a = realm("old_foe", { id = 7, strength = 600.0, faith = "islam", family = "islam" })
    local b = realm("new_foe", { id = 8, strength = 550.0, faith = "islam", family = "islam" })
    local st4 = { plan = { target = "old_foe", until = 5, reason = "x", policy = 3, peace = [], allies = [], protector = "" }, ambTarget = "" }
    local p4 = P.plan(pack, view([a, b], null), AGG, info0, st4, null)
    check(p4.target == "old_foe" && p4.reason == "renewed", "a slightly better target does not replace the old one (got " + p4.target + "/" + p4.reason + ")")
    local inf5 = clone info0
    inf5.rivals = ["new_foe"]
    local p5 = P.plan(pack, view([a, b], null), AGG, inf5, st4, null)
    check(p5.target == "new_foe", "a clearly better target (a rival) does replace it")
    // 5. a war over the cap keeps its priority; a war we are losing loses it
    local wars = [realm("w1", { id = 11, atWar = true, strength = 2500.0 }), realm("w2", { id = 12, atWar = true, strength = 2500.0 }),
                  realm("w3", { id = 13, atWar = true, strength = 2500.0 }), realm("w4", { id = 14, atWar = true, strength = 9000.0 })]
    local vw = view(wars, null)
    local pc = P.plan(pack, vw, CALM, info0, blank, null)
    local rows = []
    foreach (w in wars) rows.append({ id = w.id, key = w.key, invadePriority = 500, invasionType = 0, defendType = 1, defendPriority = 0,
                                       wantsPeace = false, wantsAlliance = false, wantsProtection = false, atWar = true })
    local out = A.rows(pack, pc, CALM, vw, rows)
    local pri = {}
    foreach (w in out) if ("invadePriority" in w.set) pri[w.key] <- w.set.invadePriority
    local overCap = ""
    foreach (k2 in pc.peace) if (!U.contains(pc.peaceHard, k2)) overCap = k2
    check(overCap != "" && (!(overCap in pri) || pri[overCap] >= 300), "a war over the cap is not cut to a third (" + overCap + ")")
    check(U.contains(pc.peaceHard, "w4") && "w4" in pri && pri.w4 < 300, "a war we are losing is cut")
}

section("save state")
{
    local store = {}
    local root = S.root(store, "ai2_test")
    check(root.v == S.VERSION && "f" in root, "fresh state at the current version")
    local rec = S.faction(root, "france")
    rec.plan = S.slimPlan({ target = "england", until = 9, reason = "rival", policy = 1, peace = ["x"], allies = [], protector = "" })
    rec.plan.budget <- { army = 0.5, fleet = 0.1, build = 0.3, save = 0.1 }
    S.remember(rec, 1, 4, 6); S.remember(rec, 2, 3, 6); S.remember(rec, 3, 5, 6)
    local sw = S.swing(rec)
    check(sw.lost == 1 && sw.taken == 2, "town swing over the remembered turns")
    check(saveable(store, "persistent"), "the saved state holds no nulls or functions")
    // an old save: v0, a faction record missing new keys
    local old = { ai2_test = { seed = 42, f = { england = { ruler = "Henry", temper = "warrior" } } } }
    local r2 = S.root(old, "ai2_test")
    check(r2.v == S.VERSION && r2.seed == 42, "v0 save migrates, keeps its seed")
    check("plan" in r2.f.england && "ledger" in r2.f.england && r2.f.england.ruler == "Henry", "old faction record gains new keys, keeps its own")
    check(saveable(old, "persistent"), "migrated state is saveable")
}

// ------------------------------------------------------------------ a campaign through the M2EX adapter
section("campaign (mock engine, M2EX adapter)")
{
    local fs = [
        M.faction(0, "slave", { settlementCount = 6 }),
        M.faction(1, "venice", { religionId = 0, settlementCount = 2, portCount = 2 }),
        M.faction(2, "milan", { religionId = 0, settlementCount = 3 }),
        M.faction(3, "byzantium", { religionId = 1, settlementCount = 8, _stats = { freeArmyStrength = 6000, armyStrength = 7000 } }),
        M.faction(4, "turks", { religionId = 2, settlementCount = 4, _stats = { freeArmyStrength = 900, armyStrength = 1000 } }),
        M.faction(5, "hungary", { religionId = 3, settlementCount = 5 }),
        M.faction(6, "egypt", { religionId = 2, settlementCount = 6, isPlayerControlled = 1 })
    ]
    M.setup(fs)
    M.border(1, 2); M.border(2, 3); M.border(3, 4); M.border(4, 6); M.border(3, 0); M.border(5, 6); M.border(1, 3)
    M.war(3, 4, true)
    M.counters["dummy"] <- 0
    AI2.start()
    for (local t = 1; t <= 12; t++) {
        if (t == 6) fs[3].leader = { fullName = "byzantium_king_2", shortName = "Alexios", age = 20, command = 9, chivalry = -4,
                                     piety = 1, influence = 2, authority = 2, management = 1, loyalty = 5, firstTrait = null }
        M.round(t)
    }
    local ok = false
    foreach (l in logs) if (l.indexof("ready: pack base_game") != null) ok = true
    check(ok, "the module starts and logs ready")
    local st = AI2.state("byzantium")
    check(st != null && st.temper != "", "byzantium has a ruler temperament")
    check(st != null && st.knobs != null, "byzantium has knobs")
    local newReign = false
    foreach (l in logs) if (l.indexof("byzantium: byzantium_king_2 rules") != null) newReign = true
    check(newReign, "a new ruler is noticed and logged")
    check(AI2.state("egypt") == null, "the player's realm is never steered")
    local wrote = false
    foreach (id, a in fs[3]._att) if (a.invadePriority >= 800) wrote = true
    check(wrote, "byzantium's long-term goal director got a top invade priority from the plan")
    check(saveable(::persistent, "::persistent"), "::persistent holds no nulls or functions after a campaign")
    check("ai2_base_game" in ::persistent && ::persistent.ai2_base_game.f.len() >= 4, "state saved under the pack's namespace")
    local summary = false
    foreach (l in logs) if (l.indexof("SUMMARY") != null) summary = true
    check(summary, "a 10-turn summary is logged")
    println("  sample log:")
    for (local i = 0; i < logs.len() && i < 8; i++) println("    " + logs[i].slice(0, logs[i].len() < 220 ? logs[i].len() : 220))
    // the saved state reloads into a fresh core (save/load round trip)
    local copy = clone ::persistent.ai2_base_game
    local r3 = S.root({ ai2_base_game = copy }, "ai2_base_game")
    check(r3.f.byzantium.ruler == "byzantium_king_2", "state survives a reload")
    // engine faults degrade to "no steering", never an error
    local bad = M.ltgd(fs[2])
    bad.attitudeTowards = function(id) { throw "boom" }
    local before = R.fail
    M.fire("calculateLtgd", bad)
    check(R.fail == before, "a throwing engine call does not break the hook")
}

// ------------------------------------------------------------------ production by role
section("production (recruit mix by character, inside the ledger)")
{
    local PR = AI2.R
    local neutral = T.neutral()
    local flat = { coastal = true, threat = 0.0, beleaguered = 1.5 }
    local okLedger = { debt = false, bleed = 0, money = 3000, floor = 1500, income = 200 }
    local peacePlan = { target = "", policy = 3, budget = { army = 0.4, fleet = 0.08, build = 0.4, save = 0.12 } }
    local warPlan = { target = "turks", policy = 0, budget = { army = 0.6, fleet = 0.05, build = 0.2, save = 0.15 } }
    local r0 = PR.mix(pack, { temper = "", amb = "" }, neutral, peacePlan, okLedger, flat).m
    check(r0.inf == 1.0 && r0.cav == 1.0 && r0.ship == 1.0, "an ordinary realm at peace raises as the engine would (siege less)")
    check(r0.siege < 1.0, "no target: fewer siege engines")
    // character
    local chiv = PR.mix(pack, { temper = "knightly", amb = "" }, neutral, peacePlan, okLedger, flat).m
    check(chiv.cav > chiv.inf, "a knightly ruler raises more horse than foot")
    local caut = PR.mix(pack, { temper = "careful", amb = "security" }, neutral, peacePlan, okLedger, flat).m
    check(caut.inf > 1.4 && caut.siege < r0.siege, "a cautious ruler seeking security raises foot, not siege")
    local col = PR.mix(pack, { temper = "merchant_prince", amb = "sea_trade" }, neutral, peacePlan, okLedger, flat).m
    check(col.ship > 1.8, "a merchant prince seeking sea trade raises ships")
    local inland = PR.mix(pack, { temper = "merchant_prince", amb = "sea_trade" }, neutral, peacePlan, okLedger, { coastal = false, threat = 0.0, beleaguered = 1.5 }).m
    check(inland.ship == 1.0, "a landlocked realm leaves ships to the engine")
    local kn = clone neutral; kn.aggression = 0.9; kn.risk = 0.8
    local bold = PR.mix(pack, { temper = "", amb = "" }, kn, peacePlan, okLedger, flat).m
    check(bold.cav > 1.3, "aggressive, risky knobs lean to horse")
    // plan and budget
    local war = PR.mix(pack, { temper = "", amb = "" }, neutral, warPlan, okLedger, flat).m
    check(war.siege > 1.5 && war.inf > 1.3, "at war with a target: siege and a bigger army")
    local surv = PR.mix(pack, { temper = "", amb = "" }, neutral, { target = "", policy = 4, budget = { army = 0.55, fleet = 0.0, build = 0.3, save = 0.15 } }, okLedger, flat).m
    check(surv.inf > surv.cav && surv.siege < 0.5, "survival: foot first, no siege")
    // the ledger
    local debt = { debt = true, bleed = 3, money = -400, floor = 1500, income = -60 }
    local dm = PR.mix(pack, { temper = "", amb = "" }, neutral, warPlan, debt, flat).m
    check(dm.inf < war.inf * 0.5 && dm.cav < war.cav * 0.5, "debt cuts recruiting hard")
    local dmT = PR.mix(pack, { temper = "", amb = "" }, neutral, warPlan, debt, { coastal = true, threat = 2.0, beleaguered = 1.5 }).m
    check(dmT.inf > dm.inf * 1.8, "but less when the realm is fighting for its life")
    local bleed = PR.mix(pack, { temper = "", amb = "" }, neutral, peacePlan, { debt = false, bleed = 1, money = 900, floor = 1500, income = -20 }, flat).m
    check(bleed.inf < 0.85, "losing money trims recruiting")
    local rich = PR.mix(pack, { temper = "", amb = "" }, neutral, peacePlan, { debt = false, bleed = 0, money = 9000, floor = 1500, income = 400 }, flat).m
    check(rich.inf > 1.1, "a full treasury lifts it")
    local hi = PR.mix(pack, { temper = "knightly", amb = "conquest" }, kn, warPlan, { debt = false, bleed = 0, money = 99999, floor = 10, income = 900 }, flat).m
    foreach (c, v in hi) check(v <= 2.5 && v >= 0.25, "clamped: " + c)
    // the hook, through the mock engine (the campaign section above already ran 12 rounds)
    local venice = M.world.factions[1]
    local stv = AI2.state("venice")
    check(stv != null && stv.mix != null, "venice has a production mix this turn")
    check(venice._rb[0] != M.prodBase[0] || venice._rb[1] != M.prodBase[1], "venice's recruit priorities were re-mixed")
    check(venice._rb[3] == 0 && venice._rb[5] == 0, "categories the engine leaves at 0 stay 0")
    local h = M.prod(venice)
    M.fire("setProductionControllers", h)
    local once = venice._rb[0]
    h = M.prod(venice)
    M.fire("setProductionControllers", h)
    check(venice._rb[0] == once, "the multiples do not compound from pass to pass")
    local player = M.world.factions[6]
    M.fire("setProductionControllers", M.prod(player))
    check(player._rb[0] == M.prodBase[0] && player._rb[1] == M.prodBase[1], "the player's production is never touched")
    local sum = false
    foreach (l in logs) if (l.indexof("PRODUCTION") != null) sum = true
    check(sum, "a production line in the 10-turn summary")
    local bad = { aiFaction = { faction = venice }, recruitBias = function(c) { throw "boom" }, setRecruitBias = function(c, v) { throw "boom" } }
    local before = R.fail
    M.fire("setProductionControllers", bad)
    check(R.fail == before, "a throwing production object does not break the hook")
    check(saveable(::persistent, "::persistent"), "::persistent still saveable with production on")
}

section("one mod only (pack.mod_folder)")
{
    ::game.modName <- function() { return "Other_Mod" }
    check(AI2.E.isThisMod({ mod_folder = "", signature = [] }), "no mod_folder: any campaign")
    check(!AI2.E.isThisMod({ mod_folder = "my_mod", signature = [] }), "another mod is running: stay idle")
    check(AI2.E.isThisMod({ mod_folder = "other_mod", signature = [] }), "the named mod is running, whatever the case")
    check(!AI2.E.isThisMod({ signature = ["no_such_faction"] }), "a signature faction is missing: stay idle")
}

println(format("== %d passed, %d failed", R.pass, R.fail))
if (R.fail > 0) throw "tests failed"
