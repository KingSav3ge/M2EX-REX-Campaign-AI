// core/state.nut - the saved state, versioned. Lives in ::persistent.<namespace> (namespace from the pack,
// e.g. "ai2_base_game"), which M2EX and REX save inside the campaign. Rules for saved tables: no functions,
// no nulls, keys are strings, under 100,000 entries. Every read goes through root(), which fills missing
// keys, so an old save upgrades itself; migrate() handles format changes by version number.
//
//   { v = 1, seed = <int>, turn = <int>, era = "<key>", eraTurn = <int>, legacyDone = <bool>,
//     f = { "<faction>" = { ruler, temper, amb, ambTurn, ambTarget, towns, hist = [[turn, towns, wins, losses]...],
//                           plan = { target, until, reason, policy, peace = [], allies = [], protector },
//                           ledger = {...} } } }

local U = AI2.U

local VERSION = 1
local S = { VERSION = VERSION }

local volatile = {}

S.fresh <- function() {
    return { v = VERSION, seed = 0, turn = -1, era = "", eraTurn = -1, legacyDone = false, f = {} }
}

S.freshFaction <- function() {
    return { ruler = "", temper = "", amb = "", ambTurn = -1, ambTarget = "", towns0 = -1, hist = [],
             plan = { target = "", until = -1, reason = "", policy = 3, peace = [], allies = [], protector = "" },
             ledger = AI2.L.fresh() }
}

// bring an older record up to VERSION; unknown keys are kept
S.migrate <- function(st) {
    if (!("v" in st)) st.v <- 0
    if (st.v < 1) {
        // v0 = no state at all, or a pre-release test save: start the faction records afresh, keep the seed
        if (!("f" in st)) st.f <- {}
        st.v = 1
    }
    local defaults = S.fresh()
    foreach (k, v in defaults) if (!(k in st)) st[k] <- v
    foreach (key, rec in st.f) {
        local d = S.freshFaction()
        foreach (k, v in d) if (!(k in rec)) rec[k] <- v
        foreach (k, v in d.plan) if (!(k in rec.plan)) rec.plan[k] <- v
        foreach (k, v in d.ledger) if (!(k in rec.ledger)) rec.ledger[k] <- v
    }
    return st
}

// ns: the persistent namespace; store: the table the adapter says is saved (::persistent) or null
S.root <- function(store, ns) {
    local t = null
    if (store != null) {
        try {
            if (!(ns in store)) store[ns] <- S.fresh()
            t = store[ns]
        } catch (e) { t = null }
    }
    if (t == null) {
        if (!(ns in volatile)) volatile[ns] <- S.fresh()
        t = volatile[ns]
    }
    return S.migrate(t)
}

S.faction <- function(root, key) {
    if (!(key in root.f)) root.f[key] <- S.freshFaction()
    return root.f[key]
}

// the plan as saved: no score tables, no nulls
S.slimPlan <- function(plan) {
    return { target = plan.target, until = plan.until, reason = plan.reason, policy = plan.policy,
             peace = clone plan.peace, allies = clone plan.allies, protector = plan.protector }
}

// remember towns per turn for the last few turns (moods read gains and losses from it)
S.remember <- function(rec, turn, towns, keep) {
    if (rec.hist.len() && rec.hist[rec.hist.len() - 1][0] == turn) rec.hist[rec.hist.len() - 1][1] = towns
    else rec.hist.append([turn, towns])
    while (rec.hist.len() > keep) rec.hist.remove(0)
}
// towns lost and gained over the remembered window
S.swing <- function(rec) {
    local lost = 0, taken = 0
    for (local i = 1; i < rec.hist.len(); i++) {
        local d = rec.hist[i][1] - rec.hist[i - 1][1]
        if (d < 0) lost -= d
        else taken += d
    }
    return { lost = lost, taken = taken }
}

AI2.S <- S
