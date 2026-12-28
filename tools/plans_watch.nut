// tools/plans_watch.nut - what every realm wants at the start of a turn, as one line of text. tools/lab.py hands this
// expression to `twex live run --watch`; it is not a module and never goes into script/modules.
//
// Why not TWEX's own plans.csv: TWEX notes the plans in calculateLtgd, and its plugin is loaded before script/modules,
// so there it sees the engine's plans before AI2 changes them. This reads them when the turn is over, the same way
// with and without AI2.
//
// One entry for each realm: name,policy,target,priority,invasion type. No target: "-". Entries are joined with ";".
(function() {
    local c = ::game.campaign(), out = []
    for (local i = 0; i < c.factionCount; i++) {
        local f = c.factionByOrder(i)
        if (f == null || f.status != 0) continue
        local d = null
        try { d = f.ai.ltgd } catch (e) {}
        if (d == null) continue
        local best = null, target = "-"
        for (local j = 0; j < c.factionCount; j++) {
            local o = c.factionByOrder(j)
            if (o == null || o.id == f.id || o.status != 0) continue
            local a = d.attitudeTowards(o.id)
            if (a == null || a.invasionType == 5 || (a.invasionType == 0 && !a.atWar) || a.invadePriority <= 0) continue
            if (best == null || a.invadePriority > best.invadePriority) { best = a; target = o.name }
        }
        out.append(",".join([f.name, d.policy, target, best == null ? 0 : best.invadePriority, best == null ? 5 : best.invasionType]))
    }
    return ";".join(out)
})()
