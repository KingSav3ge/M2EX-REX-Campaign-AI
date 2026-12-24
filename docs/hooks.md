# Engine hooks and members used (M2EX)

Every read is wrapped, so a member that is missing or throws reads as a fallback.

| Hook | AI2 use |
|---|---|
| `calculateLtgd` | the main steering point, once per AI faction per turn: reads and writes attitudes, sets `policy` |
| `setProductionControllers` | recruit multiples. It comes before that turn's `calculateLtgd`, so it uses last turn's plan |
| `turnChanged` | a summary in the log every ten turns |
| `unloadCampaign` | drops everything held |

| Object | Members |
|---|---|
| the `calculateLtgd` argument | `faction`, `policy` (0 intense war to 4 survive), `attitudeTowards(id)` |
| an attitude | `invadePriority`, `invasionType`, `defendType`, `defendPriority`, `wantsPeace`, `wantsAlliance`, `wantsProtection`, `atWar` |
| the `setProductionControllers` argument | `aiFaction.faction`, `recruitBias(category)`, `setRecruitBias(category, value)`; foot 0, horse 1, siege 2, ships 4 |
| faction | `name`, `id`, `status`, `settlementCount`, `armyCount`, `money`, `netIncome`, `isPlayerControlled`, `religionId`, `portCount`, `hasSeaAccess`, `lastOpponentId`, `leader`, `aiStats()`, `isNeighbourFaction(f)`, `standingTowards(f)` |
| character record | `fullName`, `shortName`, `age`, `command`, `chivalry` (negative = dread), `piety`, `influence`, `authority`, `management`, `loyalty`, `firstTrait` |
| campaign | `isOpen`, `turnNumber`, `startYear`, `factionIdLimit`, `factionById`, `factionCount`, `factionByOrder`, `factionByName`, `playerFaction`, `checkStance`, `diplomacyWith`, `getEventCounter` |
| globals | `::persistent`, `::Enum.DiplomaticRelation`, `::game.religionName(i)`, `::game.modName()` |

Notes from testing:

- `hasSeaAccess` read false in the game, so AI2 also looks at `portCount`.
- If `::Enum.DiplomaticRelation` can't be read, AI2 takes a `diplomacyWith(a, b).state` of 600 as war.
- REX has no campaign AI database and no standing, and `religionId` reads 0 there. A full REX adapter needs other sources.
