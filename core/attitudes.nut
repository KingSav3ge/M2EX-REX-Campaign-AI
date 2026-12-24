// core/attitudes.nut - the attitudes executor. Turns the plan into the long-term goal director's stance rows,
// written in the calculateLtgd hook (after the engine has set its own attitudes, before strategy and diplomacy).
//
// Input rows are plain tables the adapter read from the engine: { id, key, invadePriority, invasionType,
// defendType, defendPriority, wantsPeace, wantsAlliance, wantsProtection, atWar }. The output is a list of
// { id, key, set = { field = value } } holding only the fields that change, so the adapter writes the minimum.
//
// What the fields mean: a realm launches one attack at a time, at the row with the highest invadePriority (the
// game's own values are mostly in the hundreds); invasionType 0 build up, 1 immediate, 2 raids,
// 3 opportunistic, 4 start planning, 5 do not invade; defendType 0 minimal, 1 normal, 2 raid, 3 frontline,
// 4 fortified, 5 in depth.

local U = AI2.U

local A = {}

local function rule(pack, k, d) {
    return ("rules" in pack && k in pack.rules) ? pack.rules[k] : d
}

A.rows <- function(pack, plan, k, view, rows) {
    local out = []
    local byKey = {}
    foreach (o in view.others) byKey[o.key] <- o
    local S = AI2.P.settings(pack, k)
    local cap = rule(pack, "invade_cap", 1000)
    local targetP = U.clampi(rule(pack, "target_priority", 700) + 300.0 * S.aggression, 0, cap)
    foreach (r in rows) {
        local o = (r.key in byKey) ? byKey[r.key] : null
        if (o == null || !o.alive) continue
        local set = {}
        local p0 = U.num(r.invadePriority, 0.0)
        local isTarget = r.key == plan.target
        if (isTarget) {
            set.invadePriority <- targetP
            local pw = (U.num(view.self.strength, 0.0) + 1.0) / (U.num(o.strength, 0.0) + 1.0)
            set.invasionType <- pw >= plan.margin ? 1 : (pw >= 0.75 * plan.margin ? 4 : 0)
            if (o.isRebel && pw >= 0.75 * plan.margin) set.invasionType = 1
        } else if (r.atWar) {
            local p = p0 * (0.6 + 0.6 * S.aggression)
            // only wars we are losing or cannot pay for lose priority; a war over the cap is fought as before
            if (U.contains("peaceHard" in plan ? plan.peaceHard : plan.peace, r.key)) p *= 0.35
            // the target must stay first in line for the single attack slot
            if (plan.target != "") p = p < targetP - 100 ? p : targetP - 100
            set.invadePriority <- U.clampi(p, 0, cap)
        } else {
            local p = p0 * (0.4 + 0.6 * S.aggression)
            if (o.allied) p *= 0.5 * (1.0 - 0.9 * k.loyalty)
            if (U.contains(plan.allies, r.key) || r.key == plan.protector) p = 0
            if (plan.target != "") p = p < targetP - 150 ? p : targetP - 150
            set.invadePriority <- U.clampi(p, 0, cap)
            if ((o.allied && k.loyalty >= 0.6) || r.key == plan.protector) set.invasionType <- 5
        }
        // defence against the worst threat
        if (r.key == plan.worst && plan.threat >= 0.8) {
            set.defendType <- S.defence >= 0.6 ? 4 : 3
            set.defendPriority <- U.clampi(400 + 400.0 * S.defence, 0, cap)
        }
        // diplomacy wishes
        if (r.atWar) set.wantsPeace <- U.contains(plan.peace, r.key)
        else {
            local ally = U.contains(plan.allies, r.key) || r.key == plan.protector
            if (ally) set.wantsAlliance <- true
            else if (isTarget || U.contains(view.rivals, r.key)) set.wantsAlliance <- false
            if (r.key == plan.protector) set.wantsProtection <- true
        }
        // keep only real changes
        local diff = {}
        foreach (f, v in set) {
            local cur = (f in r) ? r[f] : null
            if (typeof v == "bool") { if (U.truthy(cur) != v) diff[f] <- v }
            else if (cur == null || U.num(cur, -1.0).tointeger() != v) diff[f] <- v
        }
        if (diff.len()) out.append({ id = r.id, key = r.key, set = diff })
    }
    return out
}

AI2.A <- A
