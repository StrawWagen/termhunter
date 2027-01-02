# How pathing works now

**Agents, read all four of these, start to finish, before you plan, answer or change anything in the path rewrite.**
They lean on each other, one on its own will mislead you. A long one comes in pages, keep going to the last line.

- [PATH_REWRITE_PLAN.md](PATH_REWRITE_PLAN.md), where it's going, and the steps to get there
- PATH_REWRITE_NOW.md, this one, how it works today, and what's built already
- [PATH_REWRITE_DEAD_ENDS.md](PATH_REWRITE_DEAD_ENDS.md), what got ruled out, and why
- [PATH_REWRITE_CSOLDIERS.md](PATH_REWRITE_CSOLDIERS.md), every csoldier task, rewritten

The path every bot takes today, step by step, what each odd piece is there for, and what's built of the rewrite already.
Once the rewrite's done, this file goes.

Read this before deleting anything.
Each piece was the right call with what the engine gave us.

## Building a path

| Piece | Why it exists | What it costs us |
|---|---|---|
| `:Compute` with `generatorHack` | A `PathFollower` can't be built from Lua. Our A* is Lua so it can yield, and so it can weigh heat, flanks and hazards. `:Compute` is only there to get an engine path down our corridor. | A second build, calling into Lua per area. `allowedDeviations` lets it stray from the corridor. |
| A* keeps only areas | `SharedAdjacentDatas` folds a ladder into an area to area step. `:Compute` finds the ladder again. | Without `:Compute`, nothing knows which ladder. |
| Flanking and hazards through fields on self | `SetupPathShell( pos )` is fixed. The cost generator reads `locoData`, built from fields. Fields set around the call were the only way in. | Fields set before a yield and cleared after it. Anything that drops the motion coroutine mid build left them set. `clearSearchState` in `aicore.lua` now catches every drop, but it's a list someone has to keep up. |
| Old path killed before the build | So a half built path never gets followed. | The bot stands still while thinking, `IsBusyBuildingPath` and the "overthinking" hack cope with it. Allies see no path for the whole build. |
| Tasks own repathing | Picking a goal is expensive, and each task's "worth a new path" is its own. Intercept only repaths if the new spot is further from the enemy. | The setup dance, in 44 `SetupPathShell` and 17 `SetupFlankingPath` calls across our bots, drifting. |
| Paths outlive their task | Nothing owns the engine path. The next task's `primaryPathInvalidOrOutdated` only asks whether the goal moved, [pathoverrides.lua:219](lua/entities/terminator_nextbot/pathoverrides.lua#L219). | Nothing, it's why a bot switching tasks toward the same place doesn't stop to think. Keep it, see the plan's Adopting. Most tasks `InvalidatePath` in `OnStart` anyway, so today it only happens for search, perch, followtarget, `beatUpEnt` and duel. |
| Build throttle | After a build, `nextNewPath` holds the next one off for 4× what it cost, 0.1 to 1s. One over 0.75s sets `term_ExpensivePath`, which triples the repath bands. [pathoverrides.lua:885-892](lua/entities/terminator_nextbot/pathoverrides.lua#L885-L892) | Lag protection, with a chase moving its goal every think. Keep it, in the follower. |
| Remembered unreachable, first | `areaIsReachable` before anything else, [pathoverrides.lua:856](lua/entities/terminator_nextbot/pathoverrides.lua#L856). A goal already flooded as unreachable fails straight away, `"blocked4"`. | Nothing, it's what makes the flood pay off. |
| The orphan check, before A* | A* to a little island of areas with no way in floods the whole navmesh before it gives up, a lag spike on a big map. `AreaIsOrphan`, [shared.lua:416](lua/entities/terminator_nextbot/shared.lua#L416), floods 700 units round the goal first, looking for a way back to us. An island skips A* and goes straight to failing. Every bot shares a 5s cache of areas proven not to be islands, by jump height. | It over-flags, so only "not an island" is cached. It's also where blocked areas get noticed on the way, see below. |
| Stuck on an island ourselves | 5 failed builds in a row, on the ground, and it checks whether we're the island, the bottom of an elevator shaft. Over 15, or we are, sets `overrideVeryStuck`, [pathoverrides.lua:1944-1958](lua/entities/terminator_nextbot/pathoverrides.lua#L1944-L1958). A good build resets the count. | A second way into `reallystuck_handler`, counted inside `SetupPath`. |
| Failure side effects | Failed paths on maps with tens of thousands of areas were lag spikes, over and over. So failures flood unreachable areas, share them between fodder, and count toward `overrideVeryStuck`. When a path fails and the orphan check met a blocked area, that sets `encounteredABlockedAreaWhenPathing`, which is how bots find locked doors to bash. | Effects tasks never see, but rely on. |

## Building a path, step by step

Every step `SetupPathShell( pos )` takes today, in order. The plan's navmesh pathfinder goes by these numbers, and keeps every step or says why not.
All of it runs on the motion coroutine, every build site is under a `BehaveUpdateMotion` or a helper one calls.

**Before anything** [pathoverrides.lua:847-867](lua/entities/terminator_nextbot/pathoverrides.lua#L847-L867)

1. No `pos`, error. Not a vector, `"blocked2"`.
2. Unstucking, and this isn't the unstuck's own build, `"blocked3"`. `beatUpEnt` passes its `forcePath` in that slot, so it gets past, [shared.lua:1532](lua/entities/terminator_nextbot/shared.lua#L1532).
3. The goal snaps to the nearest area within 2000 units, `getNearestPosOnNav`. Not the nearest point on the floor, a goal far off the navmesh still gets an area.
4. That area remembered unreachable, `"blocked4"`. No area at all lands here too, `areaIsReachable` on nothing is nil.
   During an unstuck's own build, that's `overrideVeryStuck`.
   Fodder share one memory per class. A fodder bot walking into an area it remembered as unreachable wipes the class's memory, every 15s at most, [shared.lua:1851-1872](lua/entities/terminator_nextbot/shared.lua#L1851-L1872).
5. Nothing here has touched the old path. A build that stops in these steps leaves the bot following whatever it had, even to somewhere else.

**The orphan check** [pathoverrides.lua:869-873](lua/entities/terminator_nextbot/pathoverrides.lua#L869-L873)

6. `AreaIsOrphan`, see the table above. It hands back whether it met a blocked area, kept for if the build fails.
   An island skips straight to build step 20.

**Setting up** `SetupPath`, [pathoverrides.lua:1861-1929](lua/entities/terminator_nextbot/pathoverrides.lua#L1861-L1929)

7. `m_LastPathStartTime`, `m_LastPathStartPos` and `m_PathPos` are written. `HunterIsStuck`, `CanDoNewPath`, `IsBusyBuildingPath` and `GetPathPos` read them.
8. The old path is killed, `InvalidatePath`. That also clears the obstacle avoid fields and `term_ExpensivePath`, and sets `term_cancelPathGen`, which is cleared again on the next line.
9. Costs on top of whatever the task already put in `pathAreasAdditionalCost`:
   - areas we took damage in, `hazardousAreas`, ×2.5 per time we got hurt there, not for fodder
   - areas near things that hurt us, `awarenessDamaging`, ×50, ×25 angry, ×2 really angry
   - `AdditionalAvoidAreas`, a stub other people's bots can override
   - each adds onto the area's multiplier, they stack by adding, not multiplying
   - `AddAreasToAvoid` never adds the flank destination's area, that was a lag spike
   Tasks add their own before calling too, `AddAreasToAvoid( hazardousAreas, 50 )`, [shared.lua:6280](lua/entities/terminator_nextbot/shared.lua#L6280), and the csoldiers'.
10. `term_PathShouldBeValid` is set, it's how `IsBusyBuildingPath` knows we're thinking.
11. A fresh `Path( "Follow" )` with `PathMinLookAheadDistance` and `PathGoalToleranceFinal`.

**A*** `AstarCompute` and `terminator_Extras.Astar`, [pathoverrides.lua:1520-1682](lua/entities/terminator_nextbot/pathoverrides.lua#L1520-L1682)

12. It starts from `GetCurrentNavArea`, the engine's last known area, it lags behind us.
13. The cost generator reads `locoData`, built at the start from fields on self: ladders, heat with its sensitivity, flanking, min area width, step, jump and death drop heights, swimming, fodder.
    It refuses ladders we can't use, climbs over jump height, areas narrower than us, and transient areas whose floor traces say aren't there, cached 0.5 to 1s.
    It reads the bad connection flags, and `inCorridorAreas`, see build step 17.
    It never looks at `IsBlocked`. `:Compute` did that, see build step 17.
14. Every expansion yields `PATHING`, the shared budget decides how many we get a tick.
15. It stops early when:
    - `term_cancelPathGen`, something called `InvalidatePath`
    - fodder, a bot of the same class just remembered the goal as unreachable, `"fail3"`
    - out of `MaxPathingIterations`, it takes the closed area nearest the goal, a partial path, `"succeed2"`. 500 to 30000, a dial for how stupid the bot is, see the plan's How hard a bot tries.
    - an area it went through was removed meanwhile, `"fail4"`
16. The goal is moved to the nearest point on whatever area it reached.

**`:Compute`** [pathoverrides.lua:1793-1838](lua/entities/terminator_nextbot/pathoverrides.lua#L1793-L1838)

17. The corridor's areas become `generatorHack`'s rails, and `:Compute` builds the engine path down them.
    Inside `:Compute` the engine does three things of its own. GMod's source isn't available, these are from the SDK 2013 source, the closest we have:
    - it skips blocked areas, and drops a blocked goal, [nav_pathfind.h:116](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/nav_pathfind.h#L116), [:332](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/nav_pathfind.h#L332). It's the only thing between our A* and a locked door.
    - a corridor it can't follow, through a locked door say, it strays round within `allowedDeviations`, or builds a path to the area nearest the goal. A valid path, the bot walks up to the door, gets stuck, and `HunterIsStuck` bashes it. [NextBotPath.h:321-389](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/NextBot/Path/NextBotPath.h#L321-L389)
    - it keeps 256 segments at most, counted back from the goal, [NextBotPath.h:591](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/NextBot/Path/NextBotPath.h#L591). 256 is too short for the paths bots take on big maps.
      A corridor over 255 areas gets a path that doesn't start at us. Its first point is the middle of an area far up the corridor, unless we're stood in it, [NextBotPath.cpp:59-66](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/NextBot/Path/NextBotPath.cpp#L59-L66). So a bot on a long path heads straight for somewhere hundreds of areas off. Inferred, not seen in game.
      A drop's landing is its own segment, only added while there's room, [NextBotPath.cpp:166-176](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/NextBot/Path/NextBotPath.cpp#L166-L176). Long paths lose them.
    A build that took over 1s or crossed over 250 areas shares its corridor, `addToCorridor`. For 15 to 25s every bot's cost generator makes those areas cheaper, ×0.25, ×0.1 for fodder, ×0.5 flanking. It's what keeps a horde chasing one player from all doing a full search.
    Two tables, `inCorridorAreas` and `corridorExpireTimes`, a 5s sweep timer and hooks to start and stop it, [pathoverrides.lua:516-560](lua/entities/terminator_nextbot/pathoverrides.lua#L516-L560).

**Done** [pathoverrides.lua:1934-1977](lua/entities/terminator_nextbot/pathoverrides.lua#L1934-L1977), [pathoverrides.lua:880-896](lua/entities/terminator_nextbot/pathoverrides.lua#L880-L896)

18. Good: the failure counter resets, the segment caches are dropped, `OnFinishBuildingPath` runs, `setupPath2NoNavs` resets.
    Over 0.75s sets `term_ExpensivePath`. `nextNewPath` holds the next build off for 4× what it cost, 0.1 to 1s.
19. Bad, from `SetupPath`: cancelled says so and stops. Otherwise `term_ConsecutivePathFailures` counts up, on the ground only. Over 15, `overrideVeryStuck`. From 5, it checks whether we're on an island ourselves, and if so, `overrideVeryStuck`.
    Back in `setupPathShell`, off the navmesh and on the ground counts `setupPath2NoNavs`, over 4 is `overrideVeryStuck` too.

**Failing** [pathoverrides.lua:920-955](lua/entities/terminator_nextbot/pathoverrides.lua#L920-L955)

20. The orphan check met a blocked area, `encounteredABlockedAreaWhenPathing`. That's how `CanBashLockedDoor` knows to look for a locked door.
21. These fail without remembering anything:
    - the goal's area was removed, `"softfail1"`
    - we're in the air, `"softfail2"`
    - the goal is more than 25 units off its area, `"softfail3"`
22. Otherwise `FloodMarkAsUnreachable` floods 2000 units round the goal and remembers what it can't get back from, for 60s. Not past a locked door, and not at all while the area patcher is live patching.
23. During an unstuck's own build, `overrideVeryStuck`.
24. `OnPathFail` runs. Only the zambies listen, they get angry, `ReallyAnger( 20 )`, and grumpy.

## Following a path

| Piece | Why it exists | What it costs us |
|---|---|---|
| `pathMeta.Update` in `whenBusy` | `loco:Approach` has to be called every tick or the bot slows. On a walk segment `MoveAlongPath` never approaches anything itself, `Update` does all of it: picks the goal, moves it on, steers round small things with the engine's own feelers. It runs at the end of every motion loop that asked for it, and on ticks the loop ran out of time. On a ladder segment `whenBusy` calls `TermHandleLadder` instead. | Steering we don't own, and it's all of the walking. It turns us, jumps gaps with a weak hop, moves the goal on through navmesh holes. It never runs when the last yield was A*'s, so nothing steers while we build. |
| `DemandPathUpdates`, 2 at a time | `MoveAlongPath` vouches for `Update` for the next two finished loops. Stop vouching, during a gap say, and `Update` stops. | The only thing keeping stale steering from running on. A counter in `aicore.lua`, easy to miss. |
| Yaw rate zeroed around `Update` | `Update` turns the bot to face the path, which breaks aiming while moving. | A hack in `aicore.lua`. |
| `GetNextPathArea` | The engine's current goal can be the bottom or the top of a jump, it depends. This finds the next area by scanning every segment for the one we're in. | Called many times a tick, by `MoveAlongPath`, run and walk speed, crouching, aiming, blocker checks. Every call scans the whole path. |
| `getCachedPathSegments` | `GetAllSegments` builds a fresh table of tables every call. | Keyed on the path's end, so a new path to the same goal gets the old path's segments. |
| `isReallyJustAGap`, `dropIsReallyJustAGap`, `isRealGapJump` | Navmesh connections lie. Drops that are really gaps, gaps that are really walks, found on real maps. | Re-deciding what a segment is, every time we reach it. |
| `detourAroundHole` | `Update` moves the goal on by distance, even across a hole the navmesh doesn't cover. | Steering taken away from the path. |
| No path updates while a gap is pending | So `Update`'s own hop doesn't fire. | `beenCloseToTheBottomOfTheJump`, `wasADropTypeInterpretedAsAGap` and friends, to notice we landed. |
| `GetJumpBlockState`, `PosThatWillBringUsTowards` | The world isn't the navmesh. Props, doors, debris, krangled stairs. These look at what's really in front of us: clear, small enough to hop, or blocked so find a way round. `PosThatWillBringUsTowards` tries a prop's corners, a step aside, feelers and a jump over first, then falls back to random hull traces. | Called from both `MoveAlongPath` and `GotoPosSimple`, each deciding when its own way. That stays, they're different decisions, see the plan's Two ways a terminator moves. |
| Obstacle avoid, `m_PathObstacleAvoidPos` | A spot off the path to get round a blocker. Drop downs use it too, droptypes are over generated, so it finds a way down that isn't straight. | A branch that takes steering away, and often ends in a repath. |
| `airCandidates`, `MoveOffGroundTowardsVisible` | Mid air, the path's next area flips as we fly over it. So we steer at the first of nine candidates we can see, each added for some jump shape. The setpos crouch jump gets bots into vents. | Guessing where we meant to land. |
| Ladders driven by hand, gravity off | The engine marks ladder segments, nothing climbs them for us. So we snap on, turn gravity off, set velocity along it. | With gravity off, a bot whose coroutine is busy elsewhere hangs in the air. So `TermHandleLadder` is called from `whenBusy`, `nextNewPathIsGood`, `CanDoNewPath` and `EnemyAcquired`, and `HandlePathRemovedWhileOnladder` runs every tick. Mid build the path is invalid, `TermHandleLadder` finds no segment and does nothing, and we get dropped. Every exit kills the path, gravity comes back on a `timer.Simple( 0 )`. |
| Leaping, `TryLeapAlongPath`, `JumpToPos` | `Term_Leaps` bots jump to a point further along the path. | Skips segments, the follower has to catch up on landing. While `m_JumpingToPos` is set, `MoveAlongPath` and `GotoPosSimple` both do nothing. |
| Catch up and fell off checks | After a jump we can land past our goal, or below the path. | Two more invalidations. Falling off also sets `terminator_FellOffPath`, which anger reads. |
| Repathing by killing the path | The follower can't build a path, only a task can. So when it needs a new one it invalidates, and the task's next `primaryPathInvalidOrOutdated` builds one. `MoveAlongPath` does this in 9 places: navmesh changed, transient area, fake drop gap, caught up, fell off, three obstacle avoid outcomes, and the hole detour giving up. `ExitLadder` does it too, and sets `needsPathRecalculate` as a second way of asking. | The bot stands still for the build. A task can't tell "the follower wants a new path" from "the path failed". Some read a dead path as failure, like the "my path doesn't exist" check at [shared.lua:6230](lua/entities/terminator_nextbot/shared.lua#L6230). |
| Two movers at once | Some things have to move the bot while a task is also following. | Each has its own lock. `beatUpEnt` steers with `GotoPosSimple` and sets `blockControlPath` for 0.15s so the task's `ControlPath2` doesn't fight it. `reallystuck_handler` walks from the priority coroutine and holds repaths off with `nextNewPath`. `StopMoving` and the zambie call use `RejectPathUpdates` to stop `Update`. |

## Getting unstuck

There are layers, and only one is about the path.

| Layer | What it does | After |
|---|---|---|
| `StuckCheck`, `OnStuck` | Inside geometry, finds a clear spot nearby and teleports there. | Stays, it's not about the path. |
| `HunterIsStuck` and the backwards unstuck, in `ControlPath2` | See below. | Rewritten, see the plan's Stuck, flags and unstucking. |
| `reallystuck_handler` | The net under everything, path or not. Its own stuck checks, its own way out, see below. | Stays, and hears the follower giving up through `overrideVeryStuck`. |
| `overrideMiniStuck` | Doors that hit us, stale doors, the fists. Forces `HunterIsStuck` to fire. | Stays, as `PathStartUnstucking`. |
| `terminatorStucker` | The trap holding us. Keeps the bot still, and its path. | Stays, see Trapped. |

What `reallystuck_handler` does, [shared.lua:2899](lua/entities/terminator_nextbot/shared.lua#L2899). It runs on the priority coroutine, a sample a second, whatever the bot's doing:

- **Notices by itself**, any one of these:
  - hasn't left a 15 unit circle in about 80s, 20s off the navmesh. Twice as fast while `isUnstucking`.
  - same navarea for about 80s, pacing about in one spot
  - off the navmesh, no path, and no navarea within 200 units, straight away
  - under a displacement, checked every 5s, 15s for fodder, a few in a row
  - `overrideVeryStuck`, from the path code, from `OnStuck` finding nowhere clear, from both backthehellups not knowing where they are, from biginertia going in circles
- **Takes a task's word for it.** `RunTask( self, "NotReallyStuck" )`, said every loop while standing still on purpose, turns off the first two above. `true` for forever, otherwise 5 minutes in one spot. Ignored with a valid path, and from a task that errors right after, [shared.lua:2917](lua/entities/terminator_nextbot/shared.lua#L2917).
- **Skips bots that can't move**, checked every pass, `ReallyStuckDisable`, no `MoveSpeed`, or no `AccelerationSpeed`.
- **Builds navmesh** where we stand, `TryGeneratingAreas`, every second we're off it.
- **Picks a freedom spot**, the nearest area we can see within 3000 units, never closer to the enemy than we are. `ReallyAnger( 60 )`.
- **Walks there first**, up to 10s, `GotoPosSimple`. It kills every movement task to do it, and holds new paths off.
- **Teleports**, if it walked in the last 80s and it's stuck again, or it's under a displacement. Never while it sees an enemy, and `termhunter_doextremeunstucking 0` turns it off. It never removes the bot.
- **Starts the bot over** after either, `movement_handler`, and a fresh motion coroutine after the walk.

So it catches what no path can, a task driving itself into a corner, a task stuck in a loop, a bot under the map.
`ReallyStuckDisable` and a `MoveSpeed` of 0 turn it off. The homeless has its own copy, it only teleports.

How `ControlPath2` gets us unstuck today:

1. **Notice.** Five position samples, taken every 0.25 to 0.55s while there's a path. Stuck when the last few are within 20 units of each other, 2D, or 3D on a ladder, and we're away from the path's start and end. About 1 to 2 seconds of not moving. `overrideMiniStuck` skips straight to stuck. Held by a trap, it never runs.
   An expensive path checks every 2s, not 0.2s, so it's far more patient. Nothing's checked while we aren't trying to move, `loco:GetAcceleration() <= 0`.
2. **Generate.** `TryGeneratingAreas`, the area patcher builds navmesh where we're stuck, unless it's live patching already. `OnHardBlocked` does it too.
3. **Flag.** Every connection from our area on the side the path heads, plus the engine's current goal area to the next path area. Broad on purpose, the "current area" here is a guess.
4. **Bash.** With fists, beat up whatever's blocking us first. Nothing follows the path while that runs. Glee's nailed props get the best weapon, or get shot. Down 20 health, it stops bashing anything not nailed.
5. **Back up.** Flood 1000 units, score areas behind us, away from the path's end, highest. Then a full `SetupPathShell` to a random spot in the best one, up to 4 tries. Skipped after `OnHardBlocked`, that stuck only flags and bashes.
6. **Escaped** at 200 units out in a new area, on arriving, or after 10s. Then a plain `SetupPathShell` to where we were going, no flank costs, default tolerance.

Every unstuck also does `ReallyAnger( 10 )`.

Why it backs up: a flag alone doesn't free a wedged bot.
Repath from the same spot and the body still has to get round the same corner.
Backing up gives it room, and a different start area.

What makes it a hack:

- The escape is a whole path, through the same pipe as a task's. It fires `OnFinishBuildingPath`, and `OnPathFail` if it fails, as if it were the task's own.
- While escaping, every other `SetupPathShell` returns `false, "blocked3"`, and `primaryPathIsValid` lies true so tasks don't fail and stomp it. That's called about 100 times across our bots.
- Tasks read `isUnstucking` straight, about 25 times, across this addon, the zambies, the homeless and supercop.
- The flagged pair is guessed, so good connections get flagged beside the bad one.
- `OnHardBlocked` is `MoveAlongPath` knowing exactly which segment it can't cross. It only speeds up the stuck check, it doesn't flag that segment.
- After escaping, the path back drops the task's flank costs and tolerance.

## Flagged connections

`flagConnectionAsShit( from, to )` is what makes bots learn a map.
A connection, one way, flagged bad costs ×10 + 3000 for 120s.
Flagged again while still bad, it's super bad, ×1000 + 20000000 for 520s.
Every bot shares the flags, and the cost generator reads them for walks and ladders alike.
It works amazingly, when it flags the right connection.
Today the only thing that flags is unstuck step 3 above.

Each flag is two `timer.Simple`s, one per tier, [pathoverrides.lua:319-358](lua/entities/terminator_nextbot/pathoverrides.lua#L319-L358).
The follower keeps flags its own way, `{ tier, expires }` per key, with the same two timeouts.

## Who reads a path

Not just the task that made it.

- **Squadmates.** `GetOtherHuntersProbableEntrance` flanks around an ally's halfway point. Csoldiers follow the leader's end, and check killzones along every area of the path.
- **Speed.** `canRunOnPath` and `shouldDoWalkOnPath` read segment curvature, and the next area's cliff and crouch flags.
- **Crouching.** The next area's crouch flag, and `term_LastApproachPos`.
- **Aiming.** `Term_LookAround` looks up to three segments ahead, the furthest one we can see. `ControlPath2`'s aim mode. Running bots look at `term_LastApproachPos`. On a walk that's the engine's current goal, not where `Update` is steering.
- **Leaping.** `GetCursorPosition` and `GetPositionOnPath`.
- **Anger.** A path over 1000 long with no enemy, falling off the path, and `isUnstucking` all make a bot angrier.
- **Glee.** `sv_wrongnavgroup.lua` keeps a hunter that's on the wrong nav group if it has a path over 500 long. Mid build the path is a fresh one, length 0, so a hunter that's thinking counts as not pathing.
- **Tasks.** 16 `GetPath():GetEnd()`, often without checking the path is valid first. The homeless and supercop ask whether the end can see the enemy, a reader, not a partial check.

## What tasks already built for themselves

- **Csoldiers' `walkTowards`.** Repath when stale, flank round an avoid spot, take a step along it, false when there's no way. It's the request API, written locally.
- **Zambies.** `GetPath():GetEnd():Distance( toPos ) > DuelEnemyDist` to tell a path that won't get there. That's `plan.path.status == "partial"`.
- **Supercop.** `GetEnd()` near the enemy to tell the path's still current. That's `PathNeedsBuild`.
- **Every flanking task.** Flank, then a plain `SetupPathShell` if that failed. It only ever caught no area to flank around, see `buildCosts` in the plan's The request.

## Pathing without a path

`GotoPosSimple` is called about 25 times by our bots.
It's a point to lazily walk toward, for no path, and for props where there's no navmesh. It stays as it is, see the plan's The follower.

`simplepaths.lua` is a third follower.
`SimplePathTo` is A* on foot, portals between the areas, a string pulled through them, and a `GotoPosSimple` at each corner.
Glee's big infernal skeleton chases with it, and it works.
Its route, portal and string pulling code is what the navmesh pathfinder needs, it moves there.
`SimplePathTo` itself goes once PathTo does its job, Glee's skeleton moves to PathTo. Unless its lazy corner to corner chase is how it feels, see the plan's Open questions.
`CanGoStraightTo`, `CanWalkLineTo` and `IsAboutToRunOffCliff` stay, `GotoPosSimple` and the pathfinder use them.

## Swimming

- `CanSwim` is true for the csoldiers, the example bot, fakeply, the zambies but the mecha, the homeless. False for the base terminator, the mecha, Glee's infernal skeleton.
- `IsSwimming`, [motionoverrides.lua:3720-3726](lua/entities/terminator_nextbot/motionoverrides.lua#L3720-L3726), is `CanSwim`, fully under, water level 3, and off the ground. At the surface, level 2, it isn't, gravity comes back, we sink to 3, gravity goes, we bob. Inferred from the code.
- `StartSwimming`, [motionoverrides.lua:3708](lua/entities/terminator_nextbot/motionoverrides.lua#L3708), a full jump and a 25 unit setpos up. From `GotoPosSimple` underwater on the ground, from drowning, which never checks `CanSwim`, and from a fight with an enemy in the water, [shared.lua:6614](lua/entities/terminator_nextbot/shared.lua#L6614).
- `HandleSwimming` turns gravity off. `MoveOffGroundTowardsVisible` sets up and down speed, the height to the target × water level, clamped to `MoveSpeed`, [motionoverrides.lua:1771-1777](lua/entities/terminator_nextbot/motionoverrides.lua#L1771-L1777).
- Leaving the water, `HandleInAir` turns gravity back on and jumps if there's a ledge toward `term_LastApproachPos`, `OnJumpOutOfWater`, [motionoverrides.lua:3595-3608](lua/entities/terminator_nextbot/motionoverrides.lua#L3595-L3608).
- The navmesh is the bottom. The cost generator charges an underwater area ×2, ×8 for a bot that can't swim, [pathoverrides.lua:677-684](lua/entities/terminator_nextbot/pathoverrides.lua#L677-L684). Climbs over jump height are refused for swimmers too, from the bottom, so a swimmer can't path out of a pool deeper than its jump. Drops into deep water are priced as deadly.
- `FallHeight` measures from `jumpingPeak`, and nothing lowers it in water, [motionoverrides.lua:3564-3574](lua/entities/terminator_nextbot/motionoverrides.lua#L3564-L3574). A swimmer that falls into a deep pool and touches the bottom takes the whole fall.
- Five searches in tasks, and the unstuck's, only let underwater areas in if we're stood in one now, `isUnderWater`, they never read `CanSwim`, [shared.lua:4432](lua/entities/terminator_nextbot/shared.lua#L4432), [4816](lua/entities/terminator_nextbot/shared.lua#L4816), [5476](lua/entities/terminator_nextbot/shared.lua#L5476), [7001](lua/entities/terminator_nextbot/shared.lua#L7001), [7150](lua/entities/terminator_nextbot/shared.lua#L7150).
- Readers that stay: the swim animation, the task that won't shoot while swimming, [shared.lua:5196](lua/entities/terminator_nextbot/shared.lua#L5196), the following patcher skipping players in water, Glee's skeleton on `NewWaterLevelWhileFalling`.


## Built for the rewrite already

What's built moves here from the plan, short, the code says the rest.

**A\* keeps its ladders.** An area that's both a plain neighbour and up a ladder gets an entry for each, priced apart. `Astar` hands back the ladders its corridor takes, 5th, `ladders[i]` is the one into `corridor[i]`. Nothing reads them yet, `:Compute` still finds its own.
A refused crossing costs `inf`. It used to cost 0 from the start area, and no other way in could beat that.

**The follower,** [terminator_paths.lua](lua/autorun/server/terminator_paths.lua), walks the strider. What's in it is at the top of the file. `plan.passedIndex` is the crossing it's really on.
A new plan starts from the corner nearest the body, `firstHeading`, not the first one. Striders walk on while they build, and used to double back to the start of it.

**Partial plans,** in the follower, the strider uses all of it.
- A partial plan ends where the pathfinder's knowledge does. `Grown( ent, plan )` says there's more to know past there, and it builds again.
- A pathfinder without `Grown` builds again halfway along, `partialAgainShare`.
- `Changed` is asked first. A new partial plan's only taken if it ends nearer the goal, and that kept bots on a route that had changed under them.
- `partialWait`, on the request. A partial plan that ends further from the goal than we are, `PathFollow` says `"moving", "waiting"`, and the body stands. Without it, nothing waits.
  One wait, however many plans it goes through and wherever the goal moves. A chase moves its goal every few seconds, starting over each time it stood there forever.
  It's over once a plan goes the right way, another task's plan takes over, or the plan's let go of.

### Trapped

`terminatorStucker` is an entity holding the bot in place, any trap made for terminators can set it. Glee's beartrap does, [init.lua:194](../hunters_glee_strider/lua/entities/termhunt_bear_trap/init.lua#L194), it lets go after 4s.

Not tested in game yet.
- **Nothing moves the body.** `SetupSpeed` sets the speed to 0, [motionoverrides.lua:4197](lua/entities/terminator_nextbot/motionoverrides.lua#L4197), so every way of walking stops without knowing about traps. `Jump`, `JumpToPos` and `MoveOffGroundTowardsVisible` set velocity themselves, they check for it.
- **The path's kept.** `ControlPath2` waits, [pathoverrides.lua:2218](lua/entities/terminator_nextbot/pathoverrides.lua#L2218), no unstucking, and it forgets where it's been so it isn't stuck the moment it's let go. `OnStuck` doesn't drop the path either.
- **The bot it caught avoids the spot**, through `hazardousAreas`, where we took damage. `reallystuck_handler` marks the areas within 100 once per catch, whatever damage the trap did. A hit over 75 marks them too, and they stack. Other bots only get the `term_hurt` heat from its damage.
  Never `flagConnectionAsShit`, that's for crossings we couldn't make.
- **It breaks out**, `BreakOutOfTrap`, [lookingshooting.lua:239](lua/entities/terminator_nextbot/lookingshooting.lua#L239), `beatUpEnt` on the trap, without the walking. If it can hit its enemy from there it fights them instead. Bullets or fists, never a rocket at its own feet.

### Regions of any kind

One system splits the map into regions, `terminator_Extras.regions`. Anything that finds its way around can sit on it.
It started as the strider's routes, and only knew surface points. That was the mistake, what a region's made of shouldn't be in there at all.

[sv_regions.lua](lua/terminator_regions/sv_regions.lua) has the parts every kind needs:
- **Building.** The map's cut into chunks, each built on its own. It does the queue, waiting for changes to settle, and the time a tick.
- **Searching.** The heap, the pooled tables, and pausing part way.
- **Drawing** what's built near you.

It never looks inside a chunk. Regions, and the crossings between them, are the kind's own.
The strider steps between spots on a chunk's face, along stored paths. The navmesh steps along one way crossings, by straight distance. One shape for both was more work for each.
So jump heights, ladders, slopes, and what somewhere costs never get in there.

A new kind is one file that registers itself. There's no list of them, and nothing shared changes for one.
Each kind has its own queue and they take turns, or a strider would stand there till a whole navmesh was built.
A kind can say where its chunks are needed, `consumers`, and its queue's sorted nearest first every second. Or it ranks each chunk itself, `rank`, the navmesh does, by how much of a detour the cube is.
`regions.ForgetUnused` drops the chunks nobody's used in a while, one a tick. It only needs to know when each was last used, so the strider's surface points share it, and they aren't a kind.

Who's on it for now:

| Kind | Chunks | Made of |
|---|---|---|
| The strider | 525 | Surface points, any way up. `routes.Route` and `routes.Flood` stay the same to call. |
| The navmesh | 512 | Navareas, see Navmesh regions. Terminators path on the navmesh with their own A*, never on routes. The regions only say which part of it to look in. |
| Cars, when there's one to drive | Its own | Surface points that are flat enough. They can share the strider's grid, with a `spotOk` and `moveOk` of their own. How tight one turns is up to whoever's driving. |

A size is per kind, not per bot. Every bot on the navmesh reads the same regions.

**Surface points** used to be called footholds. Each is a point on a surface, and which way it faces. Legs, wheels, and guessing where someone went indoors all read them.
A foothold is still what the strider's foot is planted on.

### Navmesh regions

[sv_navregions.lua](lua/terminator_regions/sv_navregions.lua). Bots path with them, `astarInRegions` in [pathoverrides.lua](lua/entities/terminator_nextbot/pathoverrides.lua).
A\* only searches inside the corridor. No way through in there, and it searches everywhere, with what's left of `MaxPathingIterations`.
`term_debug_pathsteps` says how often the corridor was found, and how often it was blocked.

They whittle a navmesh of 40k areas down to the corridor we have to worry about, that's it.
A region is a patch of navmesh you can walk all over, both ways, without a jump, a drop or a ladder, inside one 512 unit cube.
The ones a walk from us to the goal goes through are the corridor.

**One set for every bot.** A crossing keeps how high it climbs, how far it drops, or that it's a ladder, and the walk skips what the bot can't do.
Two regions can be joined more than one way, so the lowest climb, the smallest drop, the shortest walk and the shortest ladder are each kept.
What's extra to walk through, a flank, heat, places we got hurt, is averaged into its region for that build.
The walk prices each crossing with the bot's own cost generator, so there's no copy of what a climb or drop costs.

**What's on the way is built first.** Each time a bot asks for a corridor, it's noted as a trip, from where it is to where it's going, good for 30 seconds.
A trip's cubes are in an oval round it. Both ends are built first, and each cube queues the ones it leads into, the most direct first. A walk that runs into an unbuilt cube queues that too.
A corridor's used as soon as there's a built way all the way there. Until then it searches like today, so a far trip's first path or two can.
The builds slow down the more the bots and big vehicles are thinking, `BuildShare`.

**The rest of the map fills in behind it,** at a tenth of the speed, `slowShare`. It spreads from cube to cube, so navmesh nothing leads to waits till a bot's in it.
Nothing's dropped while there's bots. 5 minutes after the last one goes, they're let go one a tick. A bot back before that's done, and it fills in what went.
Kept over autorefresh. `term_rebuildnavregions` wipes them, and the neighbour lists below.

**When the navmesh changes,** only the cube that changed is built again, and the ways into it worked out again. With no bots out it waits for one.
[terminator_navchanges.lua](lua/autorun/server/terminator_navchanges.lua) says where, `terminator_navmesh_changed`, areas and ladders both. Any addon's edits count.
A cube waits half a second after its last edit, patchers edit in bursts. Until then the old one's read.
The whole navmesh reset or loaded, they start over. Edits typed in with `nav_edit 1` never reach Lua, so turning it off starts them over too.

What they did on gm_fork is in [PATH_REWRITE_DEAD_ENDS.md](PATH_REWRITE_DEAD_ENDS.md).

The area patcher's "regions" are boxes waiting to be patched, nothing to do with these.

### Neighbour lists

[navsearch.lua](lua/entities/terminator_nextbot/navsearch.lua), `SharedAdjacentDatas`. A*, simple paths, `findValidNavResult` and the regions all read the same ones.

Handing an area to Lua costs the engine about 13us on gm_fork, whatever asked for it. So one area's neighbours cost about 64.
They used to be wiped every minute, and on every edit to the navmesh, and both patchers edit all the time.
Now an edit only drops the lists that area's in. One nobody's read goes in 5 to 10 minutes.

A cube that's being built makes them for its areas without the engine handing over each one. It has every area around in hand, so it only asks whether the ones that touch are connected.
Jumps across gaps, and anything else that doesn't touch, don't add up with `GetAdjacentCount`, and those areas still ask the engine. About 1 in 15 on gm_fork.


## Found while planning

Raise, don't fix in the rewrite.

- [motionoverrides.lua:1480](lua/entities/terminator_nextbot/motionoverrides.lua#L1480), `GetJumpBlockState`'s filter is `{ enemy, self }`. With no enemy that's `{ nil, self }`.
  Worth checking in game whether the trace still filters us out. If it reads the filter in order, it stops at the nil.
- [pathoverrides.lua:1698](lua/entities/terminator_nextbot/pathoverrides.lua#L1698), `generatorHack`. Two areas joined by a two way connection and a ladder, bots always take the connection, never the ladder. Seen in game, worst on ladders taller than death height.
  A* can pick the ladder, but `:Compute` only gets the list of areas, which way was meant is lost. `generatorHack` ignores the `ladder` it's handed and prices both at 1, [pathoverrides.lua:1729](lua/entities/terminator_nextbot/pathoverrides.lua#L1729).
  The engine tries walks before ladders, [nav_pathfind.h:176](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/nav_pathfind.h#L176), and only swaps for something cheaper, [:370](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/nav_pathfind.h#L370). The walk wins every tie. From the SDK 2013 source.
  Going up, a climb over jump height gets built as a climb, and the bot's stuck at the bottom.
  The rewrite fixes it, A*'s ladder is on the crossing and `:Compute` goes. With `term_pathfollower 0` it stays.
  To fix it sooner, `generatorHack` reads the ladders `Astar` hands back and prices the walk sky high where A* picked one. Don't refuse the walk, the engine won't climb a ladder that exits behind, [:261](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/nav_pathfind.h#L261), and those would lose their path.
  Fixed, bots use ladders more, not just past death height. A plain 500 drop is about 1250, ×2.5, its ladder 950, ×1.5 plus 200. The base terminator climbs down some it jumps past today.
- [pathoverrides.lua:2102](lua/entities/terminator_nextbot/pathoverrides.lua#L2102), the comment says `reallystuck_handler` teleports or removes. It never removes.
- [aicore.lua:37](lua/entities/terminator_nextbot/aicore.lua#L37), `clearSearchState` doesn't clear `m_PathBuilding`. A motion coroutine dropped mid build leaves it set, and `PathFollow` never builds again, it thinks someone else's build is on.
  A task ending lets go of its build, so that's most drops covered. What's left is an error, or a restart that doesn't end the task.
  Clear it there, step 5. Builds only ever run on the motion coroutine, the priority one has no `onDrop`.
- [pathoverrides.lua:1775-1785](lua/entities/terminator_nextbot/pathoverrides.lua#L1775-L1785), an area removed mid build, `"fail4"` or `"invalidEnds"`, goes down the same road as no way there. Unless the goal's own area went, build step 21, the goal gets flooded as unreachable for 60s.
  The area patcher is guarded, `IsLivePatching`. The following patcher never sets it, so its edits mid build look like it can flood a reachable goal. Not seen in game.
- [pathoverrides.lua:856](lua/entities/terminator_nextbot/pathoverrides.lua#L856), a goal with no area within 2000 units says `"blocked4"`, remembered unreachable. It was never tried.
- [pathoverrides.lua:905-915](lua/entities/terminator_nextbot/pathoverrides.lua#L905-L915) and [pathoverrides.lua:1944-1958](lua/entities/terminator_nextbot/pathoverrides.lua#L1944-L1958), two counters for one case, a bot that can't build from where it is. `setupPath2NoNavs` over 4, off the navmesh. `term_ConsecutivePathFailures` over 15, or 5 and on an island. One counter would do, the navmesh pathfinder only needs one.
- [shared.lua:1532](lua/entities/terminator_nextbot/shared.lua#L1532), `beatUpEnt` passes `forcePath` as `SetupPathShell`'s `isUnstuck`. It gets past `"blocked3"`, and a fail sets `overrideVeryStuck` if we're unstucking. Intended?
- `OnFinishBuildingPath` has no listener in any of our addons.
- [shared.lua:443-475](lua/entities/terminator_nextbot/shared.lua#L443-L475), `AreaIsOrphan` floods out from the goal over the connections out of each area, keeping the ones that connect back. It never looks at one way connections in, `GetIncomingConnections`.
  A goal you can only drop into, a pit, a dumpster, with less than about 271×271 of floor, is called an island. A* never runs and it's remembered unreachable for 60s. Read in code, not seen in game. The plan's step 2 fixes it, see Islands.
- [pathoverrides.lua:779-845](lua/entities/terminator_nextbot/pathoverrides.lua#L779-L845), `FloodMarkAsUnreachable` walks the connections out of the goal too, so what it remembers is a guess.
- We're the island, an elevator shaft, and forward A* runs out at once, `"fail6"`. It's the goal's surroundings that get flooded, build after build, until 5 failures in a row think to check us.
- [pathoverrides.lua:2031](lua/entities/terminator_nextbot/pathoverrides.lua#L2031), each remembered unreachable area starts its own `timer.Simple( 60 )`. A 2000 unit flood is hundreds.
- [terminator_paths.lua:928](lua/autorun/server/terminator_paths.lua#L928), `Paths.Release` clears the plan. The plan keeps it, see Adopting. Step 4.
- [shared.lua:1834-1846](lua/entities/terminator_nextbot/shared.lua#L1834-L1846), `markAsWalked` starts a `timer.Simple( 60 )` per area, per bot, as it walks. Outside pathing. Same fix as the corridor, one table of when each stops.
