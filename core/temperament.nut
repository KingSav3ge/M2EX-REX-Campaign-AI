// core/temperament.nut - each realm's personality: twelve knobs, 0..1, 0.5 = ordinary.
//
// Layers, summed once per turn from the data pack:
//   type        the realm's base vector (pack.types[pack.factions[f].type].vec)
//   persona     optional per-faction nudges (pack.factions[f].vec)
//   era         the world era's vector, when the era's filter matches the realm
//   ruler       a temperament rolled at each succession, weighted by the ruler's attributes
//   traits      the ruler's traits (pack.traits), small
//   ambition    re-rolled every pack.rules.ambition_turns, may name a rival
//   mood        from this turn's facts: overstretched, bankrupt, humbled, triumphant, beleaguered
// The ruler, traits, ambition and mood together may move a knob at most pack.rules.drift away from the
// realm's own base, so a realm keeps its character across reigns.

local U = AI2.U

local KNOBS = ["aggression", "caution", "ambition", "loyalty", "zeal", "greed",
               "reach", "naval", "defence", "patience", "diplomacy", "risk"]

local T = { KNOBS = KNOBS }

T.zero <- function() {
    local v = {}
    foreach (k in KNOBS) v[k] <- 0.0
    return v
}
T.neutral <- function() {
    local v = {}
    foreach (k in KNOBS) v[k] <- 0.5
    return v
}

local function rule(pack, k, d) {
    return ("rules" in pack && k in pack.rules) ? pack.rules[k] : d
}

// does an era/ambition filter match this realm?  "" or null = all; "faith:<family>", "group:<group>", "type:<type>"
T.filterMatches <- function(filter, info) {
    if (filter == null || filter == "") return true
    local i = filter.indexof(":")
    if (i == null) return true
    local kind = filter.slice(0, i), val = filter.slice(i + 1)
    if (kind == "faith") return info.family == val
    if (kind == "group") return info.group == val
    if (kind == "type") return info.type == val
    return true
}

// the realm's static description from the pack, with fallbacks for a faction the pack does not know
T.info <- function(pack, key, family) {
    local f = (key in pack.factions) ? pack.factions[key] : null
    local ty = (f != null && "type" in f) ? f.type : rule(pack, "default_type", "kingdom")
    if (!(ty in pack.types)) ty = rule(pack, "default_type", "kingdom")
    local group = (ty in pack.types && "group" in pack.types[ty]) ? pack.types[ty].group : ""
    return {
        key = key, type = ty, group = group, family = family == null ? "" : family,
        rivals = f != null && "rivals" in f ? f.rivals : [],
        partners = f != null && "partners" in f ? f.partners : [],
        vec = f != null && "vec" in f ? f.vec : null,
        label = f != null && "label" in f ? f.label : ""
    }
}

T.typeVec <- function(pack, info) {
    local v = T.neutral()
    if (info.type in pack.types) {
        local tv = pack.types[info.type].vec
        foreach (k, x in tv) if (k in v) v[k] = U.num(x, 0.5)
    }
    U.vadd(v, info.vec, 1.0)
    foreach (k in KNOBS) v[k] = U.clamp01(v[k])
    return v
}

// ---------------------------------------------------------------- ruler temperament
// weight of a temperament for this ruler: w + sum(attrs[a] * weight)
T.rulerWeights <- function(pack, ruler) {
    local out = {}
    foreach (k, t in pack.temperaments) {
        local w = U.num("w" in t ? t.w : 1.0, 1.0)
        if ("attrs" in t) foreach (a, aw in t.attrs) {
            if (a in ruler.attrs) w += U.num(aw, 0.0) * U.num(ruler.attrs[a], 0.0)
        }
        out[k] <- w > 0.0 ? w : 0.0
    }
    return out
}

T.rollTemperament <- function(pack, seed, key, ruler) {
    return U.pick(T.rulerWeights(pack, ruler), U.roll(seed, key, ruler.name, "temper"))
}

// ---------------------------------------------------------------- ambition
T.rollAmbition <- function(pack, seed, key, info, turn) {
    local w = {}
    foreach (k, a in pack.ambitions) {
        local x = U.num("w" in a ? a.w : 1.0, 1.0)
        if ("aff" in a && info.group in a.aff) x *= 1.0 + 2.0 * U.num(a.aff[info.group], 0.0)
        if ("filter" in a && !T.filterMatches(a.filter, info)) x = 0.0
        w[k] <- x
    }
    return U.pick(w, U.roll(seed, key, turn, "ambition"))
}

// ---------------------------------------------------------------- mood (facts of this turn)
// facts: { wars, money, income, lost, taken, threat }
T.moods <- function(pack, facts) {
    local out = []
    local m = ("moods" in pack) ? pack.moods : {}
    local wars = U.num(facts.wars, 0.0)
    if ("overstretched" in m && wars >= U.num(("wars" in m.overstretched) ? m.overstretched.wars : 3, 3.0)) out.append("overstretched")
    if ("bankrupt" in m && U.num(facts.money, 0.0) < 0.0) out.append("bankrupt")
    if ("humbled" in m && U.num(facts.lost, 0.0) >= rule(pack, "humbled_lost", 2)) out.append("humbled")
    if ("triumphant" in m && U.num(facts.taken, 0.0) >= rule(pack, "triumphant_taken", 3)) out.append("triumphant")
    if ("beleaguered" in m && U.num(facts.threat, 0.0) >= rule(pack, "beleaguered_threat", 1.5)) out.append("beleaguered")
    return out
}

// ---------------------------------------------------------------- compose
// st: the realm's saved record (temper, amb); ctx: { info, era (key or ""), traits [[name, level]], moods [..] }
T.compose <- function(pack, st, ctx) {
    local W = ("weights" in pack) ? pack.weights : {}
    local wEra = U.num("era" in W ? W.era : 0.5, 0.5), wRuler = U.num("ruler" in W ? W.ruler : 1.0, 1.0)
    local wTrait = U.num("traits" in W ? W.traits : 0.25, 0.25), wAmb = U.num("ambition" in W ? W.ambition : 0.8, 0.8)
    local wMood = U.num("mood" in W ? W.mood : 0.8, 0.8)
    local root = T.typeVec(pack, ctx.info)
    local d = T.zero()
    if (ctx.era != "" && "eras" in pack) foreach (e in pack.eras) {
        if (e.key == ctx.era && T.filterMatches("filter" in e ? e.filter : "", ctx.info)) U.vadd(d, e.vec, wEra)
    }
    if (st.temper != "" && st.temper in pack.temperaments) U.vadd(d, pack.temperaments[st.temper].vec, wRuler)
    if ("traits" in pack) foreach (tl in ctx.traits) {
        local nm = tl[0]
        if (!(nm in pack.traits)) continue
        U.vadd(d, pack.traits[nm], wTrait * U.clamp(U.num(tl[1], 1.0), 0.0, 4.0) / 2.0)
    }
    if (st.amb != "" && st.amb in pack.ambitions) U.vadd(d, pack.ambitions[st.amb].vec, wAmb)
    if ("moods" in pack) foreach (m in ctx.moods) if (m in pack.moods) U.vadd(d, pack.moods[m].vec, wMood)
    local drift = U.num(rule(pack, "drift", 0.3), 0.3)
    local out = {}
    foreach (k in KNOBS) out[k] <- U.clamp01(root[k] + U.clamp(d[k], -drift, drift))
    return out
}

// one short line naming the strongest knobs, for logs and the player view
T.describe <- function(knobs) {
    local hi = [], lo = []
    foreach (k in KNOBS) {
        if (knobs[k] >= 0.7) hi.append(k)
        else if (knobs[k] <= 0.3) lo.append(k)
    }
    local s = hi.len() ? "high " + hi.reduce(@(a, b) a + "/" + b) : "even-tempered"
    if (lo.len()) s += ", low " + lo.reduce(@(a, b) a + "/" + b)
    return s
}

AI2.T <- T
