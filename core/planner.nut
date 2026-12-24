// core/planner.nut - the one decision-maker. Once per AI realm per turn it reads a plain "view" of the world
// (built by the engine adapter, see docs/design.md) and the realm's knobs, and sets goals that last
// several turns:
//   * the main target (one realm), and how many wars the realm will carry at once
//   * wars to end (peace wanted) and allies to court; protection sought by small realms under threat
//   * a policy word (intense war .. survive) and a budget split (army, buildings, fleet, savings)
//   * army goals: attack the target, hold against the worst threat, help an ally, clear rebels
//
// The steps (docs/design.md): gather what is in reach, measure strength and threat, score targets and our own
// position, then pick. The settings - aggression, defence, aid, religion, distance, power margin, search depth -
// are not fixed numbers: each is read from the realm's knobs (settings()). The idea of an AI steered by such
// factors comes from M2TWEOP's campaign AI options; this is our own code (CREDITS.md).

local U = AI2.U

local P = {}

local POLICY = ["intense_war", "normal_war", "skirmish", "build_up", "survive"]
P.POLICY <- POLICY

local function rule(pack, k, d) {
    return ("rules" in pack && k in pack.rules) ? pack.rules[k] : d
}

// the planner's settings, derived from the knobs
P.settings <- function(pack, k) {
    return {
        aggression = 0.6 * k.aggression + 0.25 * k.ambition + 0.15 * k.risk,
        defence = 0.6 * k.defence + 0.4 * k.caution,
        aid = 0.6 * k.loyalty + 0.4 * k.diplomacy,
        religion = k.zeal,
        distance = k.reach,
        // power we want over a target before attacking it: 0.8 (reckless) .. 1.9 (careful)
        margin = U.clamp(0.8 + 0.9 * k.caution - 0.5 * k.risk + 0.2 * (1.0 - k.aggression), 0.7, 2.0),
        // 1 = neighbours and realms we are already at war with; 2 = also realms across the sea or one realm away
        depth = (k.reach >= rule(pack, "reach_depth2", 0.7)) ? 2 : 1,
        maxWars = U.clampi(0.6 + 1.6 * k.ambition + 1.4 * k.aggression - 1.0 * k.caution, 1, rule(pack, "max_wars_cap", 3)),
        holdTurns = U.clampi(rule(pack, "goal_turns_min", 4) + 8.0 * k.patience, 2, 16)
    }
}

// ---------------------------------------------------------------- reach and measurement
P.inReach <- function(o, S, view) {
    if (!o.alive) return false
    if (o.atWar || o.neighbour) return true
    if (S.depth >= 2 && (o.nearby || (view.self.coastal && o.coastal))) return true
    return false
}

local function power(selfStrength, o) {
    return (U.num(selfStrength, 0.0) + 1.0) / (U.num(o.strength, 0.0) + 1.0)
}

// threat: how much hostile strength can reach us, as a share of our own.
// Rebels are left out: their strength is reported for the whole world at once, so in a test run rebels far away
// made most realms think they were fighting for survival. Rebels are a target, never a threat.
P.threat <- function(view) {
    local mine = U.num(view.self.strength, 0.0) + 1.0
    local t = 0.0, worst = null, worstV = 0.0
    foreach (o in view.others) {
        if (!o.alive || o.isRebel || !(o.atWar || o.neighbour)) continue
        local w = o.atWar ? 1.0 : (o.allied ? 0.0 : (o.hostile ? 0.5 : 0.2))
        local v = w * U.num(o.strength, 0.0) / mine
        t += v
        if (v > worstV) { worstV = v; worst = o.key }
    }
    return { total = t, worst = worst == null ? "" : worst, worstShare = worstV }
}

// ---------------------------------------------------------------- scoring
// how much this realm wants to fight o, and whether it can; returns a table with the reasons kept for the log
P.score <- function(pack, view, k, S, info, o, st) {
    local me = view.self
    local why = []
    local desire = 0.30 * S.aggression + 0.15 * k.ambition
    if (o.isRebel) {
        // rebels have no faith of their own to fight
    } else if (o.family != "" && me.family != "" && o.family != me.family) {
        desire += 0.35 * S.religion; why.append("faith")
    } else if (o.faith != "" && me.faith != "" && o.faith != me.faith) {
        desire += 0.15 * S.religion; why.append("sect")
    }
    if (U.contains(info.rivals, o.key)) { desire += 0.30; why.append("rival") }
    if (st.ambTarget != "" && st.ambTarget == o.key) { desire += 0.25; why.append("ambition") }
    if (me.lastFoe != "" && me.lastFoe == o.key) { desire += 0.25 * (1.0 - k.patience); why.append("revenge") }
    if (o.isRebel) { desire += U.num(rule(pack, "rebel_bonus", 0.25), 0.25); why.append("rebels") }
    local towns = U.num(o.towns, 0.0)
    if (towns > 0) desire += 0.15 * k.greed * U.clamp(towns / (U.num(me.towns, 1.0) + towns), 0.0, 1.0)
    if (o.isPlayer) desire += U.num(rule(pack, "player_pressure", 0.0), 0.0)
    if (U.contains(info.partners, o.key)) { desire -= 0.40 * k.diplomacy; why.append("partner") }
    if (o.allied) { desire -= 0.30 + 0.50 * k.loyalty; why.append("ally") }
    if (o.protectorate) desire -= 0.4
    if (U.num(o.standing, 0.0) > 0.3) desire -= 0.15 * k.diplomacy
    if (o.atWar) { desire += 0.10; why.append("at war") }
    if (towns <= 0 && !o.isRebel) desire -= 0.5   // nothing to take

    local pw = power(me.strength, o)
    local feas = U.clamp(pw / S.margin, 0.0, 1.5)
    local score = desire * (feas >= 1.0 ? 1.0 + 0.2 * (feas - 1.0) : feas * feas)
    return { key = o.key, desire = desire, power = pw, feas = feas, score = score, why = why }
}

// ---------------------------------------------------------------- the plan
// st: the realm's saved record; returns the new plan (also stored by the caller in st.plan)
P.plan <- function(pack, view, k, info, st, ledger) {
    local me = view.self, turn = view.turn
    local S = P.settings(pack, k)
    local th = P.threat(view)
    local byKey = {}
    foreach (o in view.others) byKey[o.key] <- o

    // gather and score what is in reach
    local scored = []
    foreach (o in view.others) {
        if (!P.inReach(o, S, view)) continue
        scored.append(P.score(pack, view, k, S, info, o, st))
    }
    scored.sort(function(a, b) { local c = b.score <=> a.score; return c != 0 ? c : (a.key <=> b.key) })

    // the main target is kept until its time is up, unless it is gone or out of reach of our strength
    local old = ("plan" in st && st.plan != null) ? st.plan : null
    local target = "", reason = ""
    // a target must score at least the threshold (0.45 + 0.1 x patience), may never be an ally, a protectorate either way, or our protector, and the old
    // target is only replaced by one clearly better (so realms don't change target every few turns)
    local threshold = U.num(rule(pack, "target_threshold", 0.45), 0.45) + 0.10 * k.patience
    local oldProtector = (old != null && "protector" in old) ? old.protector : ""
    local function allowed(key) {
        if (!(key in byKey)) return false
        local o = byKey[key]
        return !o.allied && !o.protectorate && key != oldProtector
    }
    local oldS = null
    if (old != null && old.target != "" && allowed(old.target)) foreach (s in scored) if (s.key == old.target) oldS = s
    if (oldS != null && turn < old.until && oldS.power >= 0.55 * S.margin && oldS.desire > 0.0) { target = old.target; reason = "kept" }
    local bankrupt = ledger != null && ledger.debt
    if (target == "" && !bankrupt && th.total < 1.4 + S.aggression) {
        local best = null
        foreach (s in scored) if (allowed(s.key)) { best = s; break }
        if (best != null && best.score >= threshold) {
            local margin = U.num(rule(pack, "retarget_margin", 0.15), 0.15)
            if (oldS != null && best.key != oldS.key && oldS.score >= threshold && best.score < oldS.score * 1.25 + margin) {
                target = oldS.key; reason = "renewed"
            } else {
                target = best.key; reason = best.why.len() ? best.why.reduce(@(a, b) a + "+" + b) : "opportunity"
            }
        }
    }
    local until = (target != "" && old != null && old.target == target && reason == "kept") ? old.until : turn + S.holdTurns

    // wars: keep the target's, end the rest when there are too many, we are losing, or broke
    local targetTakesSlot = target != "" && target in byKey && !byKey[target].isRebel
    local wars = [], peace = [], peaceHard = []
    foreach (o in view.others) if (o.alive && o.atWar) wars.append(o)
    local keep = 0
    foreach (o in wars) {
        local pw = power(me.strength, o)
        local losing = pw < 0.6 * S.margin
        local isTarget = o.key == target
        local rival = U.contains(info.rivals, o.key)
        local winning = pw >= 1.5 * S.margin
        local want = false
        if (o.isRebel) want = false
        else if (isTarget) want = (pw < 0.4) || (bankrupt && k.patience > 0.6)
        else if (bankrupt) want = true
        else if (losing && !rival) want = true
        else if (keep >= S.maxWars - (targetTakesSlot ? 1 : 0)) want = !(rival && k.patience < 0.35) && !(winning && keep < S.maxWars + 1)
        if (k.patience < 0.15 && rival) want = false
        if (want) {
            peace.append(o.key)
            // losing or broke: this war is worth less now; over the cap only: fought as before
            if (bankrupt || losing || (isTarget && pw < 0.4)) peaceHard.append(o.key)
        } else if (!o.isRebel) keep++
    }

    // allies: realms of our faith family, partners, or realms already fighting our target; never the target
    local allies = []
    foreach (o in view.others) {
        if (!o.alive || o.atWar || o.key == target || o.isRebel || o.allied) continue
        if (!(o.neighbour || (target != "" && U.contains(o.foes, target)))) continue
        local w = 0.0
        if (o.family != "" && o.family == me.family) w += 0.35
        if (U.contains(info.partners, o.key)) w += 0.4
        if (target != "" && U.contains(o.foes, target)) w += 0.35
        if (th.worst != "" && U.contains(o.foes, th.worst)) w += 0.25
        if (U.contains(info.rivals, o.key)) w -= 0.8
        w *= 0.5 + k.diplomacy
        if (w >= U.num(rule(pack, "ally_threshold", 0.45), 0.45)) allies.append(o.key)
    }
    allies.sort()
    if (allies.len() > rule(pack, "max_courted", 3)) allies = allies.slice(0, rule(pack, "max_courted", 3))

    // protection: a small realm under real threat looks for a strong friendly neighbour
    local protector = ""
    if (U.num(me.towns, 0.0) <= rule(pack, "protect_towns", 2) && th.total >= 1.2 && (k.loyalty + k.diplomacy) >= 1.0) {
        local best = 0.0
        foreach (o in view.others) {
            if (!o.alive || o.atWar || o.isRebel || !o.neighbour || o.key == th.worst) continue
            local s = U.num(o.strength, 0.0) * (o.family == me.family ? 1.5 : 1.0)
            if (s > best) { best = s; protector = o.key }
        }
    }

    // policy
    local atWarWithTarget = target != "" && target in byKey && byKey[target].atWar
    local policy = 3
    if (th.total >= 2.0 + S.defence) policy = 4
    else if (atWarWithTarget && S.aggression >= 0.6 && power(me.strength, byKey[target]) >= S.margin) policy = 0
    else if (atWarWithTarget || keep >= 2) policy = 1
    else if (keep >= 1) policy = 2

    // budget split (shares of what the ledger lets this realm spend)
    local warLevel = policy <= 1 ? 1.0 : (policy == 2 ? 0.5 : (policy == 4 ? 0.8 : (target != "" ? 0.35 : 0.0)))
    local army = 0.20 + 0.40 * warLevel + 0.10 * k.aggression
    local fleet = me.coastal ? 0.25 * k.naval : 0.0
    local save = 0.08 + 0.15 * k.caution + 0.10 * k.greed + (bankrupt ? 0.3 : 0.0)
    local build = 0.25 + 0.25 * (1.0 - warLevel) + 0.10 * k.greed
    local sum = army + fleet + save + build
    local budget = { army = army / sum, fleet = fleet / sum, build = build / sum, save = save / sum }

    // army goals (informational: nothing gives army orders from them yet)
    local goals = []
    if (target != "") goals.append({ kind = byKey[target].isRebel ? "rebels" : "attack", who = target })
    if (th.worst != "" && th.worstShare >= 0.5) goals.append({ kind = "defend", who = th.worst })
    foreach (o in view.others) {
        if (!o.alive || !o.allied || S.aid < 0.5) continue
        foreach (f in o.foes) if (f in byKey && byKey[f].neighbour && f != target) { goals.append({ kind = "help", who = o.key, against = f }); break }
        if (goals.len() >= 4) break
    }

    return {
        turn = turn, target = target, reason = reason, until = until, peace = peace, peaceHard = peaceHard, allies = allies,
        protector = protector, policy = policy, budget = budget, goals = goals, maxWars = S.maxWars,
        margin = S.margin, threat = th.total, worst = th.worst, top = scored.len() ? scored.slice(0, scored.len() < 3 ? scored.len() : 3) : []
    }
}

AI2.P <- P
