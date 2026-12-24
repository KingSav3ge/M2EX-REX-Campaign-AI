// core/production.nut - what each AI realm recruits, by its character and inside its ledger.
//
// Hook: setProductionControllers, once per AI faction per turn, when the game has worked out its own troop
// priorities but not used them yet. It comes before that turn's calculateLtgd, so the realm's plan and ledger read here are the ones from
// its last calculateLtgd (one turn old); the very first turn uses its character alone.
//
// What it writes: the faction-wide recruit bias per unit category (infantry 0, cavalry 1, siege 2, ship 4), as a
// MULTIPLE of the engine's own value for this pass. The engine recomputes its values every pass, so the
// multiples never compound and a realm whose AI2 record is gone goes back to the engine's own mix.
//
// The multiple for each category is the product of:
//   character   the realm's knobs this turn (temperament, ambition, era, moods): defence/caution/zeal lean to foot,
//               aggression/risk/reach to horse, aggression/ambition to siege, naval/reach to ships
//   pack mix    optional pack.temperaments[t].mix and pack.ambitions[a].mix ({ inf, cav, siege, ship } multiples),
//               so a mod can say what a horse lord or a shipwright raises
//   plan        a target at war wants siege, no target wants less; survival wants foot
//   budget      the plan's army and fleet shares against an ordinary split
//   ledger      debt cuts every category hard (less when the realm is fighting for its life), losses trim, a full
//               treasury lifts
// Clamped to [rules.prod_min, rules.prod_max]. Nothing is spent here: the engine still pays for what it raises.

local U = AI2.U
local R = {}

local CATS = { inf = 0, cav = 1, siege = 2, ship = 4 }
R.CATS <- CATS

local function rule(pack, k, d) {
    return ("rules" in pack && k in pack.rules) ? pack.rules[k] : d
}
local function d(k, name) { return U.num(k[name], 0.5) - 0.5 }

local function mulMix(out, mix) {
    if (mix == null || typeof mix != "table") return
    foreach (c, v in mix) if (c in out) out[c] = out[c] * U.num(v, 1.0)
}

// facts: { coastal, threat (last plan's), beleaguered (rule) }; plan: the saved slim plan (+ budget); ledger: rec.ledger
R.mix <- function(pack, rec, knobs, plan, ledger, facts) {
    local k = knobs
    local m = {
        inf = 1.0 + 0.8 * d(k, "defence") + 0.6 * d(k, "caution") + 0.4 * d(k, "zeal"),
        cav = 1.0 + 0.8 * d(k, "aggression") + 0.6 * d(k, "risk") + 0.4 * d(k, "reach"),
        siege = 1.0 + 1.0 * d(k, "aggression") + 0.6 * d(k, "ambition"),
        ship = facts.coastal ? 1.0 + 1.6 * d(k, "naval") + 0.4 * d(k, "reach") : 1.0
    }
    if (rec.temper != "" && rec.temper in pack.temperaments) mulMix(m, ("mix" in pack.temperaments[rec.temper]) ? pack.temperaments[rec.temper].mix : null)
    if (rec.amb != "" && rec.amb in pack.ambitions) mulMix(m, ("mix" in pack.ambitions[rec.amb]) ? pack.ambitions[rec.amb].mix : null)
    if (!facts.coastal) m.ship = 1.0   // landlocked: leave the engine's own (it raises no ships anyway)

    // the plan
    local why = []
    if (plan != null && "policy" in plan) {
        if (plan.target != "" && plan.policy <= 1) { m.siege *= 1.4; why.append("siege for " + plan.target) }
        else if (plan.target == "") m.siege *= 0.6
        if (plan.policy == 4) { m.inf *= 1.25; m.siege *= 0.5; why.append("survive") }
    }
    // the budget: army and fleet shares against an ordinary split (army 0.40, fleet 0.08)
    if (plan != null && "budget" in plan && plan.budget != null) {
        local a = U.clamp(U.num(plan.budget.army, 0.4) / 0.4, 0.5, 1.6)
        m.inf *= a; m.cav *= a; m.siege *= a
        if (facts.coastal) m.ship *= U.clamp(U.num(plan.budget.fleet, 0.08) / 0.08, 0.4, 1.8)
    }
    // the ledger
    if (ledger != null) {
        if (ledger.debt) {
            local cut = facts.threat >= facts.beleaguered ? rule(pack, "prod_debt_cut_threat", 0.7) : rule(pack, "prod_debt_cut", 0.35)
            foreach (c, v in clone m) m[c] = v * cut
            why.append("debt")
        } else if (U.num(ledger.bleed, 0) >= 1) {
            foreach (c, v in clone m) m[c] = v * 0.8
            why.append("losing money")
        } else if (U.num(ledger.money, 0) > 3 * U.num(ledger.floor, 0) && U.num(ledger.income, 0) > 0) {
            foreach (c, v in clone m) m[c] = v * 1.15
            why.append("full treasury")
        }
    }
    local lo = U.num(rule(pack, "prod_min", 0.25), 0.25), hi = U.num(rule(pack, "prod_max", 2.5), 2.5)
    foreach (c, v in clone m) m[c] = U.clamp(v, lo, hi)
    return { m = m, why = why }
}

// apply the multiples to the engine's own values; returns the writes made ({ cat = [old, new] })
R.apply <- function(E, handle, m) {
    local out = {}
    foreach (c, id in CATS) {
        local old = E.recruitBias(handle, id)
        if (old == null || old <= 0) continue
        local nv = (old * m[c] + 0.5).tointeger()
        if (nv == old) continue
        if (E.setRecruitBias(handle, id, nv)) out[c] <- [old, nv]
    }
    return out
}

AI2.R <- R
