// core/ledger.nut - one money account per AI realm, so every module that spends or cuts AI money asks the
// same place. Each turn the ledger reads the treasury and income, keeps a reserve floor, and splits what is
// above the floor into envelopes by the plan's budget shares. Other modules ask:
//     ::ai2_ledger_request(faction, "army" | "fleet" | "build", amount)  -> true and booked, or false
//     ::ai2_ledger_state(faction)                                       -> a copy of the account
// It owns no spending of its own; it books what others ask and feeds "debt" to the planner (seek peace,
// no new target) and to the temperament (the bankrupt mood).

local U = AI2.U

local L = {}

local function rule(pack, k, d) {
    return ("rules" in pack && k in pack.rules) ? pack.rules[k] : d
}

// rec: the saved account (st.ledger); facts: { money, income, towns }; k: knobs; budget: plan.budget or null
L.update <- function(pack, rec, facts, k, budget, turn) {
    local money = U.num(facts.money, 0.0), income = U.num(facts.income, 0.0), towns = U.num(facts.towns, 0.0)
    local floor = (U.num(rule(pack, "floor_base", 500), 500.0) + U.num(rule(pack, "floor_per_town", 250), 250.0) * towns) *
                  (0.6 + 0.8 * k.caution + 0.4 * k.greed)
    rec.turn = turn
    rec.money = money.tointeger()
    rec.income = income.tointeger()
    rec.floor = floor.tointeger()
    // debt: a real treasury below 0, or losses two turns running with under ten turns of losses left.
    // The floor is a spending reserve: being under it is not debt.
    rec.bleed = income < 0.0 ? rec.bleed + 1 : 0
    rec.debt = money < 0.0 || (rec.bleed >= 2 && money < -10.0 * income)
    local spendable = money - floor
    if (spendable < 0.0) spendable = 0.0
    local b = budget == null ? { army = 0.4, fleet = 0.05, build = 0.4, save = 0.15 } : budget
    rec.army = (spendable * b.army).tointeger()
    rec.fleet = (spendable * b.fleet).tointeger()
    rec.build = (spendable * b.build).tointeger()
    rec.spent = 0
    return rec
}

L.fresh <- function() {
    return { turn = -1, money = 0, income = 0, floor = 0, bleed = 0, debt = false, army = 0, fleet = 0, build = 0, spent = 0 }
}

// book a spend against an envelope; refuses anything that would cross the floor
L.request <- function(rec, kind, amount) {
    if (!(kind in rec) || kind == "turn" || kind == "money") return false
    local a = U.num(amount, 0.0).tointeger()
    if (a <= 0) return true
    if (rec.debt) return false
    if (rec[kind] < a) return false
    rec[kind] -= a
    rec.spent += a
    return true
}

AI2.L <- L
