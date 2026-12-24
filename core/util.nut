// core/util.nut - small helpers shared by every core part. Engine-neutral: no engine calls here.
// Quirrel rules kept throughout the core: no identifier called `base`, everything defined before use,
// `$rawdelete` instead of delete, `.indexof` instead of `.find`, format from require("string").

local format = require("string").format

local U = {}

U.format <- format

U.clamp <- function(v, lo, hi) { return v < lo ? lo : (v > hi ? hi : v) }
U.clamp01 <- function(v) { return v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v) }
U.clampi <- function(v, lo, hi) { v = v.tointeger(); return v < lo ? lo : (v > hi ? hi : v) }

U.num <- function(v, d) {
    if (v == null) return d
    local t = typeof v
    if (t == "float") return v
    if (t == "integer" || t == "bool") return v.tofloat()
    if (t == "string") { try { return v.tofloat() } catch (e) {} }
    return d
}

U.truthy <- function(v) { return v == true || (typeof v == "integer" && v != 0) }

// FNV-1a over a string, kept positive, so rolls are reproducible.
U.hash <- function(s) {
    local h = 2166136261
    for (local i = 0; i < s.len(); i++) h = ((h ^ s[i]) * 16777619) & 0x7fffffff
    return h
}
// a deterministic roll in [0, 1) from any number of strings or numbers
U.roll <- function(...) {
    local s = ""
    foreach (a in vargv) s += a.tostring() + "|"
    return (U.hash(s) % 100000) / 100000.0
}

// pick a key from { key = weight } with a deterministic roll; null when every weight is 0
U.pick <- function(weights, r) {
    local keys = []
    foreach (k, _ in weights) keys.append(k)
    keys.sort()
    local total = 0.0
    foreach (k in keys) total += weights[k] > 0 ? weights[k] : 0.0
    if (total <= 0.0) return null
    local x = r * total
    foreach (k in keys) {
        local w = weights[k] > 0 ? weights[k] : 0.0
        if (x < w) return k
        x -= w
    }
    return keys[keys.len() - 1]
}

U.contains <- function(arr, v) { return arr != null && arr.indexof(v) != null }

U.copy <- function(t) {
    local o = {}
    foreach (k, v in t) o[k] <- v
    return o
}

// knob vectors are plain tables keyed by knob name
U.vadd <- function(v, src, w) {
    if (src == null) return v
    foreach (k, x in src) if (k in v) v[k] += U.num(x, 0.0) * w
    return v
}

U.keysSorted <- function(t) {
    local ks = []
    foreach (k, _ in t) ks.append(k)
    ks.sort()
    return ks
}

U.f2 <- function(v) { return format("%.2f", U.num(v, 0.0)) }

AI2.U <- U
