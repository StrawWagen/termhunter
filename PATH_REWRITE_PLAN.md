# Path rewrite plan

Where pathing should end up: one plan per bot that we own, a walker that thinks along it, and tasks that only say where to go.

```lua
-- BehaveUpdateMotion
local status, reason = myTbl.PathTo( self, myTbl, {
    parentTask = data,
    pos = data.wanderPos,
    costs = { flankAround = area, flankRadius = 800 },
} )
if status == "arrived" then
    self:TaskComplete( "movement_inertia" )

elseif status == "failed" then
    -- a wander gives up on the spot, a chase would drive itself there instead
    self:TaskFail( "movement_inertia" )

end
```

That's all a task writes. No `SetupPathShell`, no `ControlPath2`, no `primaryPathInvalidOrOutdated`.
The body walks the plan by itself, after the task's think, see PathWalk.

The task still decides where to, and when a new path's worth it, by when it moves `pos`.
That's task logic, it stays in the task.
Everything between "go here" and "it worked, or here's why not" moves into pathing.

Walking a path is plan A, not the only way a bot moves.
The map will always surprise us. When there's no path, the bot drives itself, `GotoPosSimple` for the terminators, the greedy picker for the strider.
That's a lot of why they feel alive, it stays.
One plan per bot is because building one is expensive. If that ever gets cheap, more than one is on the table.

The follower's half that knows no map exists, `autorun/server/terminator_paths.lua`, `terminator_Extras.Paths`.
Big vehicles walk their routes with it first, through `terminator_bigvehicle/sv_routepathfinder.lua`.
The terminators plug the navmesh in as a pathfinder of their own, see The navmesh pathfinder, they don't write a second follower.
What's only the navmesh's, the `type` phases, ladders, `PathWalk`, bashing, stays theirs.
Everything moves to a coroutine. The strider has, its body, feet, brain and hunt are each one, see the big vehicle base.
A pathfinder's `Build` yields like the terminator's A*, the big vehicles' routes do, and `PathBuild` blocks like `SetupPathShell` does.
A plan only takes what its build found once it's done, the old one's followed till then, and the task ending meanwhile throws the build away.
Nothing steers for a coroutine that's behind there, the strider's body is a coroutine of its own, and it asks for `whileBuilding = "keepOld"`. PathSteer, below, is the terminator's way, for as long as its motion coroutine does both.

The current system is a hack perfected.
It works, and every odd piece of it is there for a reason.
This plan keeps the reasons, and moves them somewhere they don't leak into every task.

Every bot we own moves to the new API: this addon, the csoldiers, the zambies, the homeless, supercop and Glee's.
The old API stays only for other people's bots, in `deprecatedhelpers.lua`.

Before proposing a different shape, read Dead ends at the bottom. Each was tried on paper and killed by something in the code.


## What's there now

Read this before deleting anything.
Each piece was the right call with what the engine gave us.

### Building a path

| Piece | Why it exists | What it costs us |
|---|---|---|
| `:Compute` with `generatorHack` | A `PathFollower` can't be built from Lua. Our A* is Lua so it can yield, and so it can weigh heat, flanks and hazards. `:Compute` is only there to get an engine path down our corridor. | A second build, calling into Lua per area. `allowedDeviations` lets it stray from the corridor. |
| A* keeps only areas | `adjacentAreasSkippingLadders` folds a ladder into an area to area step. `:Compute` finds the ladder again. | Without `:Compute`, nothing knows which ladder. |
| Flanking and hazards through fields on self | `SetupPathShell( pos )` is fixed. The cost generator reads `locoData`, built from fields. Fields set around the call were the only way in. | Fields set before a yield and cleared after it. Anything that drops the motion coroutine mid build left them set. `clearSearchState` in `aicore.lua` now catches every drop, but it's a list someone has to keep up. |
| Old path killed before the build | So a half built path never gets followed. | The bot stands still while thinking, `IsBusyBuildingPath` and the "overthinking" hack cope with it. Allies see no path for the whole build. |
| Tasks own repathing | Picking a goal is expensive, and each task's "worth a new path" is its own. Intercept only repaths if the new spot is further from the enemy. | The setup dance, in 35 `SetupPathShell` and 16 `SetupFlankingPath` calls across our bots, drifting. |
| Paths outlive their task | Nothing owns the engine path. The next task's `primaryPathInvalidOrOutdated` only asks whether the goal moved, [pathoverrides.lua:218](lua/entities/terminator_nextbot/pathoverrides.lua#L218). | Nothing, it's why a bot switching tasks toward the same place doesn't stop to think. Keep it, see Adopting. |
| Build throttle | After a build, `nextNewPath` holds the next one off for 4× what it cost, 0.1 to 1s. One over 0.75s sets `term_ExpensivePath`, which triples the repath bands. [pathoverrides.lua:875-882](lua/entities/terminator_nextbot/pathoverrides.lua#L875-L882) | Lag protection, with a chase moving its goal every think. Keep it, in the follower. |
| Remembered unreachable, first | `areaIsReachable` before anything else, [pathoverrides.lua:846](lua/entities/terminator_nextbot/pathoverrides.lua#L846). A goal already flooded as unreachable fails straight away, `"blocked4"`. | Nothing, it's what makes the flood pay off. |
| The orphan check, before A* | A* to a little island of areas with no way in floods the whole navmesh before it gives up, a lag spike on a big map. `AreaIsOrphan`, [shared.lua:411](lua/entities/terminator_nextbot/shared.lua#L411), floods 700 units round the goal first, looking for a way back to us. An island skips A* and goes straight to failing. Every bot shares a 5s cache of areas proven not to be islands, by jump height. | It over-flags, so only "not an island" is cached. It's also where blocked areas get noticed on the way, see below. |
| Stuck on an island ourselves | 5 failed builds in a row, on the ground, and it checks whether we're the island, the bottom of an elevator shaft. Over 15, or we are, sets `overrideVeryStuck`, [pathoverrides.lua:1995-2009](lua/entities/terminator_nextbot/pathoverrides.lua#L1995-L2009). A good build resets the count. | A second way into `reallystuck_handler`, counted inside `SetupPath`. |
| Failure side effects | Failed paths on maps with tens of thousands of areas were lag spikes, over and over. So failures flood unreachable areas, share them between fodder, and count toward `overrideVeryStuck`. When a path fails and the orphan check met a blocked area, that sets `encounteredABlockedAreaWhenPathing`, which is how bots find locked doors to bash. | Effects tasks never see, but rely on. |

### Building a path, step by step

Every step `SetupPathShell( pos )` takes today, in order. The navmesh pathfinder's `Build` keeps every one, or says why not.
All of it runs on the motion coroutine, every build site is under a `BehaveUpdateMotion` or a helper one calls.

**Before anything** [pathoverrides.lua:837-857](lua/entities/terminator_nextbot/pathoverrides.lua#L837-L857)

1. No `pos`, error. Not a vector, `"blocked2"`.
2. Unstucking, and this isn't the unstuck's own build, `"blocked3"`. `beatUpEnt` passes its `forcePath` in that slot, so it gets past, [shared.lua:1586](lua/entities/terminator_nextbot/shared.lua#L1586).
3. The goal snaps to the nearest area within 2000 units, `getNearestPosOnNav`. Not the nearest point on the floor, a goal far off the navmesh still gets an area.
4. That area remembered unreachable, `"blocked4"`. No area at all lands here too, `areaIsReachable` on nothing is nil.
   During an unstuck's own build, that's `overrideVeryStuck`.
   Fodder share one memory per class. A fodder bot walking into an area it remembered as unreachable wipes the class's memory, every 15s at most, [shared.lua:1885-1906](lua/entities/terminator_nextbot/shared.lua#L1885-L1906).
5. Nothing here has touched the old path. A build that stops in these steps leaves the bot following whatever it had, even to somewhere else.

**The orphan check** [pathoverrides.lua:859-863](lua/entities/terminator_nextbot/pathoverrides.lua#L859-L863)

6. `AreaIsOrphan`, see the table above. It hands back whether it met a blocked area, kept for if the build fails.
   An island skips straight to build step 20.

**Setting up** `SetupPath`, [pathoverrides.lua:1912-1980](lua/entities/terminator_nextbot/pathoverrides.lua#L1912-L1980)

7. `m_LastPathStartTime`, `m_LastPathStartPos` and `m_PathPos` are written. `HunterIsStuck`, `CanDoNewPath`, `IsBusyBuildingPath` and `GetPathPos` read them.
8. The old path is killed, `InvalidatePath`. That also clears the obstacle avoid fields and `term_ExpensivePath`, and sets `term_cancelPathGen`, which is cleared again on the next line.
9. Costs on top of whatever the task already put in `pathAreasAdditionalCost`:
   - areas we took damage in, `hazardousAreas`, ×2.5, not for fodder
   - areas near things that hurt us, `awarenessDamaging`, ×50, ×25 angry, ×2 really angry
   - `AdditionalAvoidAreas`, a stub other people's bots can override
   - each adds onto the area's multiplier, they stack by adding, not multiplying
   - `AddAreasToAvoid` never adds the flank destination's area, that was a lag spike
   Tasks add their own before calling too, `AddAreasToAvoid( hazardousAreas, 50 )`, [shared.lua:6603](lua/entities/terminator_nextbot/shared.lua#L6603), and the csoldiers'.
10. `term_PathShouldBeValid` is set, it's how `IsBusyBuildingPath` knows we're thinking.
11. A fresh `Path( "Follow" )` with `PathMinLookAheadDistance` and `PathGoalToleranceFinal`.

**A*** `AstarCompute` and `terminator_Extras.Astar`, [pathoverrides.lua:1602-1757](lua/entities/terminator_nextbot/pathoverrides.lua#L1602-L1757)

12. It starts from `GetCurrentNavArea`, the engine's last known area, it lags behind us.
13. The cost generator reads `locoData`, built at the start from fields on self: ladders, heat with its sensitivity, flanking, min area width, step, jump and death drop heights, swimming, fodder.
    It refuses ladders we can't use, climbs over jump height, areas narrower than us, and transient areas whose floor traces say aren't there, cached 0.5 to 1s.
    It reads the bad connection flags, and `inCorridorAreas`, see build step 17.
    It never looks at `IsBlocked`. `:Compute` did that, see build step 17.
14. Every expansion yields `PATHING`, the shared budget decides how many we get a tick.
15. It stops early when:
    - `term_cancelPathGen`, something called `InvalidatePath`
    - fodder, a bot of the same class just remembered the goal as unreachable, `"fail3"`
    - out of `MaxPathingIterations`, it takes the closed area nearest the goal, a partial path, `"succeed2"`. 500 to 30000 depending on the bot.
    - an area it went through was removed meanwhile, `"fail4"`
16. The goal is moved to the nearest point on whatever area it reached.

**`:Compute`** [pathoverrides.lua:1845-1890](lua/entities/terminator_nextbot/pathoverrides.lua#L1845-L1890)

17. The corridor's areas become `generatorHack`'s rails, and `:Compute` builds the engine path down them.
    Inside `:Compute` the engine does three things of its own. GMod's source isn't available, these are from the SDK 2013 source, the closest we have:
    - it skips blocked areas, and drops a blocked goal, [nav_pathfind.h:116](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/nav_pathfind.h#L116), [:332](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/nav_pathfind.h#L332). It's the only thing between our A* and a locked door.
    - a corridor it can't follow, through a locked door say, it strays round within `allowedDeviations`, or builds a path to the area nearest the goal. A valid path, the bot walks up to the door, gets stuck, and `HunterIsStuck` bashes it. [NextBotPath.h:321-389](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/NextBot/Path/NextBotPath.h#L321-L389)
    - it keeps 256 segments at most, counted back from the goal, [NextBotPath.h:591](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/NextBot/Path/NextBotPath.h#L591). 256 is too short for the paths bots take on big maps.
      A corridor over 255 areas gets a path that doesn't start at us. Its first point is the middle of an area far up the corridor, unless we're stood in it, [NextBotPath.cpp:59-66](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/NextBot/Path/NextBotPath.cpp#L59-L66). So a bot on a long path heads straight for somewhere hundreds of areas off. Inferred, not seen in game.
      A drop's landing is its own segment, only added while there's room, [NextBotPath.cpp:166-176](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/NextBot/Path/NextBotPath.cpp#L166-L176). Long paths lose them.
    A build that took over 1s or crossed over 250 areas shares its corridor, `addToCorridor`. For 15 to 25s every bot's cost generator makes those areas cheaper, ×0.25, ×0.1 for fodder, ×0.5 flanking. It's what keeps a horde chasing one player from all doing a full search.

**Done** [pathoverrides.lua:1985-2028](lua/entities/terminator_nextbot/pathoverrides.lua#L1985-L2028), [pathoverrides.lua:870-886](lua/entities/terminator_nextbot/pathoverrides.lua#L870-L886)

18. Good: the failure counter resets, the segment caches are dropped, `OnFinishBuildingPath` runs, `setupPath2NoNavs` resets.
    Over 0.75s sets `term_ExpensivePath`. `nextNewPath` holds the next build off for 4× what it cost, 0.1 to 1s.
19. Bad, from `SetupPath`: cancelled says so and stops. Otherwise `term_ConsecutivePathFailures` counts up, on the ground only. Over 15, `overrideVeryStuck`. From 5, it checks whether we're on an island ourselves, and if so, `overrideVeryStuck`.
    Back in `setupPathShell`, off the navmesh and on the ground counts `setupPath2NoNavs`, over 4 is `overrideVeryStuck` too.

**Failing** [pathoverrides.lua:910-945](lua/entities/terminator_nextbot/pathoverrides.lua#L910-L945)

20. The orphan check met a blocked area, `encounteredABlockedAreaWhenPathing`. That's how `CanBashLockedDoor` knows to look for a locked door.
21. These fail without remembering anything:
    - the goal's area was removed, `"softfail1"`
    - we're in the air, `"softfail2"`
    - the goal is more than 25 units off its area, `"softfail3"`
22. Otherwise `FloodMarkAsUnreachable` floods 2000 units round the goal and remembers what it can't get back from, for 60s. Not past a locked door, and not at all while the area patcher is live patching.
23. During an unstuck's own build, `overrideVeryStuck`.
24. `OnPathFail` runs. Only the zambies listen, they get angry, `ReallyAnger( 20 )`, and grumpy.

### Following a path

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
| `GetJumpBlockState`, `PosThatWillBringUsTowards` | The world isn't the navmesh. Props, doors, debris, krangled stairs. These look at what's really in front of us: clear, small enough to hop, or blocked so find a way round. `PosThatWillBringUsTowards` tries a prop's corners, a step aside, feelers and a jump over first, then falls back to random hull traces. | Called from both `MoveAlongPath` and `GotoPosSimple`, each deciding when its own way. That stays, they're different decisions, see Two ways a terminator moves. |
| Obstacle avoid, `m_PathObstacleAvoidPos` | A spot off the path to get round a blocker. Drop downs use it too, droptypes are over generated, so it finds a way down that isn't straight. | A branch that takes steering away, and often ends in a repath. |
| `airCandidates`, `MoveOffGroundTowardsVisible` | Mid air, the path's next area flips as we fly over it. So we steer at the first of nine candidates we can see, each added for some jump shape. The setpos crouch jump gets bots into vents. | Guessing where we meant to land. |
| Ladders driven by hand, gravity off | The engine marks ladder segments, nothing climbs them for us. So we snap on, turn gravity off, set velocity along it. | With gravity off, a bot whose coroutine is busy elsewhere hangs in the air. So `TermHandleLadder` is called from `whenBusy`, `nextNewPathIsGood`, `CanDoNewPath` and `EnemyAcquired`, and `HandlePathRemovedWhileOnladder` runs every tick. Mid build the path is invalid, `TermHandleLadder` finds no segment and does nothing, and we get dropped. Every exit kills the path, gravity comes back on a `timer.Simple( 0 )`. |
| Leaping, `TryLeapAlongPath`, `JumpToPos` | `Term_Leaps` bots jump to a point further along the path. | Skips segments, the follower has to catch up on landing. While `m_JumpingToPos` is set, `MoveAlongPath` and `GotoPosSimple` both do nothing. |
| Catch up and fell off checks | After a jump we can land past our goal, or below the path. | Two more invalidations. Falling off also sets `terminator_FellOffPath`, which anger reads. |
| Repathing by killing the path | The follower can't build a path, only a task can. So when it needs a new one it invalidates, and the task's next `primaryPathInvalidOrOutdated` builds one. `MoveAlongPath` does this in 9 places: navmesh changed, transient area, fake drop gap, caught up, fell off, three obstacle avoid outcomes, and the hole detour giving up. `ExitLadder` does it too, and sets `needsPathRecalculate` as a second way of asking. | The bot stands still for the build. A task can't tell "the follower wants a new path" from "the path failed". Some read a dead path as failure, like the "my path doesn't exist" check at [shared.lua:6555](lua/entities/terminator_nextbot/shared.lua#L6555). |
| Two movers at once | Some things have to move the bot while a task is also following. | Each has its own lock. `beatUpEnt` steers with `GotoPosSimple` and sets `blockControlPath` for 0.15s so the task's `ControlPath2` doesn't fight it. `reallystuck_handler` walks from the priority coroutine and holds repaths off with `nextNewPath`. `StopMoving` and the zambie call use `RejectPathUpdates` to stop `Update`. |

### Getting unstuck

There are layers, and only one is about the path.

| Layer | What it does | After |
|---|---|---|
| `StuckCheck`, `OnStuck` | Inside geometry, finds a clear spot nearby and teleports there. | Stays, it's not about the path. |
| `HunterIsStuck` and the backwards unstuck, in `ControlPath2` | See below. | Rewritten, see Stuck, flags and unstucking. |
| `reallystuck_handler` | Watches `overrideVeryStuck`. Walks to a freedom spot, then teleports or removes. | Stays, the follower giving up sets `overrideVeryStuck`. |
| `overrideMiniStuck` | Doors that hit us, stale doors, the fists. Forces `HunterIsStuck` to fire. | Stays, as `PathStuck`. |
| `terminatorStucker` | Beartraps. Stops following entirely. | Stays. |

How `ControlPath2` gets us unstuck today:

1. **Notice.** Five position samples, taken every 0.25 to 0.55s while there's a path. Stuck when the last few are within 20 units of each other, 2D, or 3D on a ladder, and we're away from the path's start and end. About 1 to 2 seconds of not moving. `overrideMiniStuck` and a beartrap skip straight to stuck.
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
- While escaping, every other `SetupPathShell` returns `false, "blocked3"`, and `primaryPathIsValid` lies true so tasks don't fail and stomp it. That's called 86 times across our bots.
- Tasks read `isUnstucking` straight, about 25 times, across this addon, the zambies, the homeless and supercop.
- The flagged pair is guessed, so good connections get flagged beside the bad one.
- `OnHardBlocked` is `MoveAlongPath` knowing exactly which segment it can't cross. It only speeds up the stuck check, it doesn't flag that segment.
- After escaping, the path back drops the task's flank costs and tolerance.

### Flagged connections

`flagConnectionAsShit( from, to )` is what makes bots learn a map.
A connection, one way, flagged bad costs ×10 + 3000 for 120s.
Flagged again while still bad, it's super bad, ×1000 + 20000000 for 520s.
Every bot shares the flags, and the cost generator reads them for walks and ladders alike.
It works amazingly, when it flags the right connection.
Today the only thing that flags is unstuck step 3 above.

Each flag is two `timer.Simple`s, one per tier, [pathoverrides.lua:318-357](lua/entities/terminator_nextbot/pathoverrides.lua#L318-L357).
The follower keeps flags its own way, `{ tier, expires }` per key, with the same two timeouts.

### Who reads a path

Not just the task that made it.

- **Squadmates.** `GetOtherHuntersProbableEntrance` flanks around an ally's halfway point. Csoldiers follow the leader's end, and check killzones along every area of the path.
- **Speed.** `canRunOnPath` and `shouldDoWalkOnPath` read segment curvature, and the next area's cliff and crouch flags.
- **Crouching.** The next area's crouch flag, and `term_LastApproachPos`.
- **Aiming.** `Term_LookAround` looks up to three segments ahead, the furthest one we can see. `ControlPath2`'s aim mode. Running bots look at `term_LastApproachPos`. On a walk that's the engine's current goal, not where `Update` is steering.
- **Leaping.** `GetCursorPosition` and `GetPositionOnPath`.
- **Anger.** A path over 1000 long with no enemy, falling off the path, and `isUnstucking` all make a bot angrier.
- **Glee.** `sv_wrongnavgroup.lua` keeps a hunter that's on the wrong nav group if it has a path over 500 long. Mid build the path is a fresh one, length 0, so a hunter that's thinking counts as not pathing.
- **Tasks.** 16 `GetPath():GetEnd()`, often without checking the path is valid first. The homeless and supercop ask whether the end can see the enemy, a reader, not a partial check.

### What tasks already built for themselves

- **Csoldiers' `walkTowards`.** Repath when stale, flank round an avoid spot, take a step along it, false when there's no way. It's the request API, written locally.
- **Zambies.** `GetPath():GetEnd():Distance( toPos ) > DuelEnemyDist` to tell a path that won't get there. That's `plan.path.status == "partial"`.
- **Supercop.** `GetEnd()` near the enemy to tell the path's still current. That's `PathWantsGoal`.
- **Every flanking task.** Flank, then a plain `SetupPathShell` if that failed. That's `flankFallback`.

### Pathing without a path

`GotoPosSimple` is called 18 times by tasks.
It's a point to lazily walk toward, for no path, and for props where there's no navmesh. It stays as it is, see 3. The follower.

`simplepaths.lua` is a third follower.
`SimplePathTo` is A* on foot, portals between the areas, a string pulled through them, and a `GotoPosSimple` at each corner.
Glee's big infernal skeleton chases with it, and it works.
Its route, portal and string pulling code is what the navmesh pathfinder needs, it moves there.
`SimplePathTo` itself goes once PathTo does its job, Glee's skeleton moves to PathTo. Unless its lazy corner to corner chase is how it feels, see Open questions.
`CanGoStraightTo`, `CanWalkLineTo` and `IsAboutToRunOffCliff` stay, `GotoPosSimple` and the pathfinder use them.


## The shape of it

Three things, today tangled in one call chain.

1. **The request.** Where to, how close, how to weigh the way.
2. **The plan.** The path, and what each step of it is.
3. **The follower.** `terminator_paths.lua` follows, the terminator's `PathWalk` and `PathSteer` move the body. `GotoPosSimple` is for when there's no path.


### 1. The request

One plan per bot. A bot has one body.

```lua
myTbl.PathTo( self, myTbl, request )                 -- every think, the three below in one, arrived is at request.pos as it is now
myTbl.PathWantsGoal( self, myTbl, parentTask, pos ) -- no plan it can use, failed and cooled down, or pos is far enough from the goal
myTbl.PathBuild( self, myTbl, request )              -- builds a new plan, blocks like SetupPathShell does
myTbl.PathFollow( self, myTbl, parentTask, goal )    -- "moving", "arrived", or "failed", and a reason
myTbl.PathStop( self, myTbl )
myTbl.PathHold( self, myTbl, seconds )               -- something else is moving it, the stuck clock's excused
myTbl.PathStuck( self, myTbl )                       -- stuck now, start unstucking, see Stuck
```

`parentTask` is the asking task's data, the table its callbacks are handed. The plan's that task's, by its `myTaskName`, so nothing has to spell the name twice.

The request is copied when it builds, so a task can keep one and change its `pos` every think:

```lua
{
    parentTask = data,          -- the task asking, its data
    pos = pos,
    tolerance = 35,
    lookAlong = true,           -- ControlPath2's aim mode
    costs = {
        flankAround = area, flankRadius = 800, -- no radius flanks the corridor between us and area
        flankFallback = true,                  -- flank fails, try a plain path
        avoid = { areas, mul },
    },
}
```

Everything a build needs lives on the request, never on self.
`Build` is handed the request, it goes into `locoData` when the build starts and goes away with it.
Kill the coroutine mid build and nothing is left behind.
The cost generator doesn't change.

The copy is one level deep. `costs` is still the task's own table, so a task changes it between builds, not during one.

`Follow` from any task but the parent gets `"failed", "notMine"`.

**Adopting.**
When the owning task ends, the task runner releases the plan, `endTask` in `terminator_tasks.lua`, the one place every task end goes through, `TaskComplete` and `TaskFail` both.
Released, a build still going is cancelled, the plan stays.
It's readable to allies, and to the next task.
`PathWantsGoal` from a task whose goal is within the repath band of a plan whose owner isn't running any more, `IsTaskActive`, takes it over instead of building.
That's today's reuse, a path outlives its task, the next one carries on along it if its goal hasn't moved.
Without it, every task switch is a build, and with `"hold"` the bot stops to think at every one.
A plan whose owner is still running is never taken.
The adopted plan keeps the costs it was built with. It takes the new request's tolerance.
The stuck clock carries on, the body hasn't moved.
The old API's stand in parent task is never running, so a legacy plan is always adoptable, same as today.

**One mover at a time.**
Anything else that moves the body takes it from the plan, and gives it back.
`beatUpEnt` closing in, `reallystuck_handler` walking to freedom, a leap, `StopMoving`.
`PathHold` excuses the stuck clock, the plan keeps its place.
The terminator's `PathWalk` doesn't walk while held, something else has the body.
The strider's limp holds too, its body still walks, holding only says getting nowhere isn't its fault.
That replaces `blockControlPath`, `nextNewPath` used as a lock, and `RejectPathUpdates`.

**The follower never kills the plan to ask for a new one.**
It runs the same request again, the task keeps getting `"moving"`.
Every invalidation in "Repathing by killing the path" becomes that.
Only the task, or `PathStop`, ends a plan.

The follower marks the plan outdated, and builds from one place, the top of `Follow`, into a fresh plan swapped in when it's done.
It doesn't ask the task instead. A task asked would pick its goal again, see "Tasks own repathing", a wander would wander somewhere new.
Someone else's build already going, `Follow` leaves it be, it'll replace the plan anyway.

**When a new plan's worth it.**
`PathWantsGoal` is linear, the goal moved further than `repathLeast`, or `repathShare` of how far off it is.
Not today's distance bands, those were a ladder of guesses at the same idea.
The build throttle moves into the follower, generic, for anything with a pathfinder: after a build, the next waits for 4× what it cost, 0.1 to 1s, and a build over 0.75s triples the repath distances, `term_ExpensivePath`.
Intercept and the like hold `pos` still until their own condition says move it.

Fail reasons:

- `"unreachable"`, one side ran out, what it closed is remembered, `OnPathFail` ran.
- `"known"`, already remembered as unreachable, didn't build. Today's `"blocked4"`, `OnPathFail` doesn't run.
- `"offnav"`, we have no last area, the goal has no area, or we got to the end and the goal's still off it, see A goal off the navmesh. Stood on a prop isn't it, our last area still builds.
- `"midair"`, failed while we were in the air, nothing's remembered
- `"cancelled"`, something else stopped the build, says nothing about the goal
- `"changed"`, the navmesh changed under the build, says nothing about the goal
- `"stuck"`, the unstucker gave up, or we're the island, see Meeting in the middle
- `"notMine"`

`Build` says the reason, and how long until it's worth trying again.
A fail that says nothing about the goal, `"midair"`, `"offnav"`, waits less than one that does, so a bot that jumped while thinking builds again on landing.

A plan that only got close says so, `plan.path.status` is `"found"` or `"partial"`.

While unstucking, `Follow` says `"moving"`, and `plan.unstucking` is set.
A `PathBuild` from the parent task then replaces the request we go back to, it doesn't build over the top.
That's what `"blocked3"` was for.


### 2. The plan

```lua
plan.path = {           -- what the pathfinder's Build handed back
    status = "found",   -- found, partial, pending, none, cancelled
    points = {},        -- where to walk, points[1] where it started
    keys = {},          -- [i] the crossing into points[i], what a flag goes on
    types = {},         -- [i] how the crossing into points[i] is crossed, nil is ground
    -- anything else is the pathfinder's own, the navmesh's areas, portals, ladders, takeoffs and landings
}
plan.index = i          -- the point it's heading for, kept by the follower
```

`type` is the engine's segment `type`, the same numbers, the base already reads them.
0 ground, 1 falling down, 2 climbing or jumping up, 3 a gap, 4 a ladder up, 5 a ladder down.
And 6, swim, ours, see Swimming.
The follower only knows nil and 0 from the rest. It never looks past anything else, and backing off stops there.
The strider sends no `types`, every crossing's ground to it.

The navmesh's points sit where the pulled string crosses each portal, one per crossing.
So `keys` and `types` line up with them, and following them traces the string.
A crossing that isn't ground splits the string, so the 2D funnel never pulls across a height change.

A* records how it got to each area, the ladder included, so nothing has to find it again.

`type` starts from the navmesh.
Height change, ladders, water, whether the two areas touch, and the attributes that change how we move:
jump, no jump, stairs, crouch, cliff, stop, transient.
The navmesh lies the same way it always has, so the gap checks stay.
They run once per crossing as it comes into range, correct `type`, takeoff and landing, and are kept.

The string is pulled once, when it builds. Never per think.

The plan answers everything the readers above ask, without scanning.
The next area is the pathfinder's own, by the point we're heading for. Then the end, length, length left, halfway, position at a distance, areas along it.
The areas along it are a list the plan keeps, built once. Nothing builds one per call, the `GetAllSegments` shim included.
How hard the path turns at each point, its curvature, is kept too, built once. Run or walk reads it 400 units ahead, `getMaxPathCurvature`, and the shim's segments carry it.
Which point an area is at is a lookup too, the way simplepaths' route keeps `indexByArea`. Finding our place again after a leap or a fall reads it.

**Whole paths.**
Nothing caps a plan, it has a point for every portal its path crosses. A 2000 area path is 2000 points, built once a build.
Today's engine path stops at 256 segments, see build step 17, so these readers only ever saw the last part of a long path. Whole, they change:
- **The bot itself** walks a long path from where it is. On big maps that's the change players see most, they used to head straight for somewhere far up the corridor.
- **Anger**, no enemy and a path over 1000, [motionoverrides.lua:828](lua/entities/terminator_nextbot/motionoverrides.lua#L828). True lengths, more paths count, bots get angry more.
- **Csoldier killzones**, [shared.lua:555-574](lua/entities/terminator_nextbot_csoldier/shared.lua#L555-L574). Today the start of a long path is never checked. Whole, they see more killzones and hold back more. It reads the plan's area list, not a fresh one per call.
- **Halfway**, `GetPathHalfwayPoint`, squad flanking. The real middle, further from the goal, so flanks bend round a different spot.
- **Glee's wrong nav group check**, over 500 long. True lengths, only keeps hunters more often.
- **`ShouldRun`**, over 75 or 200. Barely changes.

A new plan replaces the old one when it's ready, not when the build starts.

The navmesh can change under a plan, the area patcher and the following patcher both edit it live.
The plan remembers when it was built. When `NavAreasChangedSince` says areas changed, the pathfinder's `Changed` checks the areas ahead within `LookAhead`, and it runs the same request again if one's gone.
Only within `LookAhead`. Both patchers edit all the time, and a whole long plan checked every time is a scan per edit per bot, and a rebuild for an area 5000 units off we may never reach.
One gone further on is caught as it comes into range, by then the patchers have usually settled.


### The navmesh pathfinder

One table, refilled in place on save, the way `routePathfinder.New` does it, so spawned bots keep theirs.
One for every terminator. What differs between classes, their hull, how far they look ahead, is read off the bot.

- **`Build`**: Building a path, step by step, in the same order, with these differences.
  - No area under the goal is `"offnav"`, not `"known"`.
  - `"blocked2"` and `"blocked3"` go, the request's always a vector, and unstucking takes the request instead, see Unstucking.
  - Build step 6, the orphan check, build step 19's counters and build step 22's flood all go. A* meets in the middle instead, see below, and that tells it which side's the island.
  - Build step 7's fields are the plan's, the request's `pos` and where it started. The shims answer `GetPathPos` from it.
  - Build step 8 goes, the old plan stays until the new one's ready.
  - Build step 9's costs go on `locoData` with the request's own `costs`, never on self. The bot's own, hazards, damage, `AdditionalAvoidAreas`, still get added for it.
  - Build steps 10 and 11 go with the engine path.
  - A* takes the follower's `stillWanted` in place of `term_cancelPathGen`.
  - Fodder's `"fail3"` stays, a classmate remembering the goal stops both sides.
  - Blocked areas, see Locked doors below. `:Compute` used to refuse them for us.
  - An area removed mid build is `"changed"`, it says nothing about the goal, nothing's remembered.
  - In the air, it still builds, today does. It remembers nothing and never says we're the island, our area lags behind us while we fly.
  - `"softfail3"`, a goal more than 25 units off its area, goes. What's remembered is exact now, the area it snapped to really can't be got to.
  - Build step 17's corridor sharing stays, the corridor's what A* found, `:Compute` was only after it. Its 256 segment cap goes, a plan has as many points as its path crosses.
  - Then the route, portals and string pulling moved out of `simplepaths.lua`, `points`, `keys`, `types`.
  - Build step 18's throttle moves into the follower.
  - `OnFinishBuildingPath` and `OnPathFail` fire from the same places, for other people's bots.
- **`CanWalkLineTo`**: `ENT:CanWalkLineTo`, a navmesh raycast, no traces.
- **`Changed`**: `NavAreasChangedSince` the build, then the areas within `LookAhead` still there.
- **`SameGoal`**: the same nearest area.
- **`Reached`**: 2D distance, and on the same floor. A short ladder or drop isn't reached from the other end of it.
- **`OnStuck`**: the bash, `ReallyAnger( 10 )`. Giving up, `overrideVeryStuck`.
- **`flags`**: the one store every bot shares, see Stuck.

A bot spawned before the save never ran `Paths.Init`, it inits on its first follow.

**Locked doors.**
A blocked area, `IsBlocked`, is a locked door, or something else holding it shut.
A bot with `TERM_FISTS` can get through, so it's priced heavily. A real way round still wins, with none, the plan goes through the door.
A bot without, the csoldiers say, can't, so it's refused, the way the engine did.
A plan through a blocked area sets `encounteredABlockedAreaWhenPathing`, and the plan knows which crossing it is.
So `PathWalk` doesn't have to get stuck there to find out, it bashes the door when it reaches it, `BashLockedDoor`'s way.
Today that's `:Compute` building a path up to the door, the bot getting stuck, and `HunterIsStuck` bashing.

**A goal off the navmesh.**
The goal snaps to an area up to 2000 units away, a player up on a prop gets the floor under them.
A plan there gets to its end and still isn't there, and building again gets the same end.
So at the end of a found plan short of the goal, `Follow` says `"failed", "offnav"`, the task drives itself the rest of the way, an angry bot jumps up at them.
Today's tasks patch it themselves, "path short and end near" checks at [shared.lua:6553](lua/entities/terminator_nextbot/shared.lua#L6553), [6640](lua/entities/terminator_nextbot/shared.lua#L6640) and [6779](lua/entities/terminator_nextbot/shared.lua#L6779).


### Meeting in the middle

A* searches from both ends at once.
Forward from us, over the connections out of each area, the way it does today.
Backward from the goal, over the connections into each area.
Each turn the side with the smaller open list goes.
Both price a crossing the way we'd walk it, the cost generator takes `( toArea, fromArea )`, so a step back from X to the area before it, Y, is priced as walking Y into X. Flanks, heat and flags all count.
When an area's been reached by both, the path is the forward chain to it and the backward chain on from it.

**Reached, not closed.** Today's A* closes the areas it refuses too, so it never tries them again, [pathoverrides.lua:1722-1726](lua/entities/terminator_nextbot/pathoverrides.lua#L1722-L1726).
A refused area was never got to. So meetings, and everything below that's remembered, only count areas a side reached and expanded, never ones it closed by refusing.

Why: A* explores everything that looks cheaper than the way there.
Our estimate is the grid walk to the goal, and costs multiplied ×5 to ×50 by flanks, heat and avoid areas make it a bad guess.
So A* blobs out round us before it commits. Two blobs half the size cover about half the ground.
Flanking builds guess worst, so they gain most. Inferred until step 3.

**How many meetings it puts up with.**
The navmesh pathfinder's `cfg`, beside `buildSeconds`, `meetingsTolerated = 1000` and `fodderMeetingsTolerated = 25`. It picks by the bot's `IsFodder`, no class sets anything.
After the first meeting, every expansion that touches an area the other side reached is another. The search keeps the cheapest way so far, and stops at the first of:
- that many meetings
- neither side can beat what it found, by the same estimate A* uses
- `buildSeconds`
Fodder settle fast, a good enough way there. Everyone else looks a lot harder.
Best is the way today's A* means it. The estimate's a grid walk and corridor sharing makes areas cheaper than their distance, so neither is the true cheapest.
Once the sides overlap, meetings come quick, most expansions near the overlap touch the other side. So 25 is about 25 more expansions. Inferred until step 3.
It counts meetings, not how much better the way got. Where the sides meet along a wide front, the meetings can all be the same route. A bound on cost would measure that, but our estimate overshoots, there's no honest lower bound to hold it to.

**The connections into an area.**
Its neighbours that connect back to it, plus `GetIncomingConnections`, the one way ones, plus ladders for a bot that can use them.
Cached and shared, wiped with `sharedAdjacentDatas`, every 60s or when connections change.

**Which side's the island.**
- The backward side runs out, the goal's on an island. Everything it reached can get to the goal, and none of it can be got to from here, or it'd have reached our own area. That's what's remembered, exactly, no flood guessing.
- The forward side runs out, nothing outside what it reached is reachable. Everything the backward side reached is remembered, none of it was met.
  When the forward side's small, we're the island, `"stuck"`, `overrideVeryStuck` straight away, the goal isn't remembered.
  Small is the orphan check's size today, less floor than 0.15 × 700², [shared.lua:503](lua/entities/terminator_nextbot/shared.lua#L503).
- A side that refused a blocked area, a bot without fists, remembers nothing. Doors open again.
- Same for a transient area its floor traces said wasn't there. They come back.
  The other refusals are for good, for this bot: too narrow, a climb over its jump height, a ladder it can't use. Fodder share memory by class, they're the same bot.
- In the air, nothing's remembered and we're never the island, see `Build` above.
- Thinking too long, see below, nothing's remembered.

**Thinking too long.**
A build still going after `buildSeconds` hands back what it has.
Met already, still looking for better, it takes the best meeting so far.
Not met, a partial path to the forward side's reached area nearest the goal. We walk toward it, and build again from there.
That's today's partial path, without the iteration count.
Seconds, not iterations, because the wait is what matters. Under load every bot gets 2 or 3 path yields a tick, [terminator_aicore.lua:72-80](lua/autorun/server/terminator_aicore.lua#L72-L80), so the same search can take a moment or a long while.

`MaxPathingIterations` was lag protection on a search that explored everything before failing. Meeting in the middle fixes that, so it goes.
Except where it's how a bot feels. The zambie torsos' 500 makes crawlers short sighted, they keep it, on the forward side only.
Every other value, 2500 to 30000, was for lag, step 6 drops them.

A failure costs about twice the smaller side. Today it's the whole of our side.

**Remembered unreachable** keeps when each area stops being unreachable, not a `timer.Simple( 60 )` each. A flood today starts hundreds.
Still per bot, and per class for fodder. Unreachable is from where we stand, a bot on the roof can get to the roof.

`AreaIsOrphan` keeps its name, other code calls it, [pathoverrides.lua:2002](lua/entities/terminator_nextbot/pathoverrides.lua#L2002) and [shared.lua:7577](lua/entities/terminator_nextbot/shared.lua#L7577). It runs the backward side alone, out to 700 units like today, so it never floods the map.
`FloodMarkAsUnreachable` goes to `deprecatedhelpers.lua`.

What it costs:
- Two heaps, two sets of tables, and a check per expansion whether the other side closed it. In the hottest loop we have.
- A horde chasing one player each search back from the same goal. The costs are per bot, heat, hazards, anger, so the trees can't be shared. Corridor sharing still cheapens both sides.
- Bidirectional A* can expand as much as one way, when the sides pass each other before meeting. Step 3 measures it, expansions per build against the path's length, flanking and plain apart.


### 3. The follower

**Two ways a terminator moves, and they stay two.**

`GotoPosSimple` is a point the bot lazily walks toward, [motionoverrides.lua:3099-3324](lua/entities/terminator_nextbot/motionoverrides.lua#L3099-L3324).
It's for when there's no path, and for props, where there's no navmesh. A player stood on a prop is reached with it.
Its guesses are about the point: jump straight up at it while angry, leap at it when it can't go straight there, look at what's in front when moving slow.
It doesn't change. Same signature, same behaviour, every caller untouched.

`MoveAlongPath` is a path, with things further along it the bot has to think about now.
The gap checks weigh this crossing against the next, a drop that's really a gap against the one after it.
Feeling round a blocker aims past it, at the point after, [motionoverrides.lua:2705](lua/entities/terminator_nextbot/motionoverrides.lua#L2705).
Crouching reads the next area. No jumping on stairs depends on whether the next area's flat. Run or walk reads the curvature 400 units ahead.
`GotoPosSimple` sees one point, it can't do any of that.

Both move the bot toward a point in the end, so the last step is shared.
The helpers, `GetJumpBlockState`, `PosThatWillBringUsTowards`, `JumpToPos`, `MoveOffGroundTowardsVisible`.
And three small pieces both do the same way today, local to `motionoverrides.lua`:
- approach a point, `loco:Approach` and `term_LastApproachPos`. `ShouldCrouch` reads it too, a large bot crouches when it can't stand toward it, [motionoverrides.lua:1027-1043](lua/entities/terminator_nextbot/motionoverrides.lua#L1027-L1043). That's how path walking gets the large bot crouch, so `PathWalk` always sets it.
- jump, at a height the caller picked, remembering what it was clearing and how high, `jumpBlockClearPos`, `moveAlongPathJumpingHeight`
- steer in the air or swimming, at candidates the caller lists, through `MoveOffGroundTowardsVisible`
  The setpos crouch jump for vents lives in there, [motionoverrides.lua:1960-1970](lua/entities/terminator_nextbot/motionoverrides.lua#L1960-L1970). It fires when the caller hands it a crouch area as where it's going, and it can see one of the near candidates.
  `GotoPosSimple` never hands it an area, so only path walking gets vents. `PathWalk` hands it the next area, like `MoveAlongPath` does, and clears `WasSetposCrouchJump` back on the ground, like [motionoverrides.lua:2844](lua/entities/terminator_nextbot/motionoverrides.lua#L2844).

Crouching isn't a crossing to run a phase for. `ShouldCrouch` crouches for whatever moves the bot, a crouch area under us, not fitting at `term_LastApproachPos`, a large bot that can't stand toward it, [motionoverrides.lua:987-1056](lua/entities/terminator_nextbot/motionoverrides.lua#L987-L1056).

A jump's memory is shared on purpose. A bot that drops its path mid air steers by the jump it made, today it already does, `GotoPosSimple`'s air list reads `moveAlongPathJumpingHeight`, [motionoverrides.lua:3261](lua/entities/terminator_nextbot/motionoverrides.lua#L3261).
What stays apart is the deciding, what to approach, how high to jump, which candidates come first. Don't merge the decisions to share a fix.
How often each traces ahead stays its own too, `GotoPosSimple`'s random quarter for fodder doesn't change.

**`PathFollow`** is the task's, it keeps the index, picks where to head, watches for stuck.

**`PathWalk`** is `MoveAlongPath`, rebuilt on the plan.
It runs in the motion loop, right after `RunTask( "BehaveUpdateMotion" )`, [aicore.lua:327](lua/entities/terminator_nextbot/aicore.lua#L327), when the plan was followed this loop.
This loop, not this think, the motion loop yields part way and can span ticks. A counter the loop bumps, not `CurTime()`.
It reads the plan from `plan.index` through the crossings within `LookAhead`, not one point. `PathApproach` is the strider's, a body that only wants where to head.
It doesn't walk while held, or while `m_JumpingToPos` is set, a leap has the body, same as `MoveAlongPath`.
It doesn't walk when something else already moved the body this loop. `GotoPosSimple` marks the loop it ran.
Today a task's own `GotoPosSimple` came after `ControlPath2` in the same think and won. `PathWalk` runs after the task, so without the mark it would win instead. `beatUpEnt`'s `blockControlPath` is that, for the next few loops.
Tasks don't call it, that's the point, `ControlPath2` moved the body inside the task's call, now the base does it after.
While unstucking it walks back toward `plan.unstucking.to`, over the points behind us, ground crossings only.

What goes, the parts that fought the engine path:
`GetNextPathArea` scanning for our area, re-deciding gaps every time a segment came up, the `segData` cache, holding `Update` off so its hop doesn't fire, `beenCloseToTheBottomOfTheJump` and friends, the 9 invalidations.

What stays, the map knowledge, every check in it was some map:
- the gap and drop checks, once per crossing, kept on the plan
- no jumping on stairs, `NAV_MESH_NO_JUMP` blocks a jump, `NAV_MESH_JUMP` makes one, [motionoverrides.lua:2614-2619](lua/entities/terminator_nextbot/motionoverrides.lua#L2614-L2619)
- crouching into a crouch area ahead
- feeling around toward the point past a blocker, and the detour that follows it, with its timeout
- falling with nowhere to steer, sideways speed damped ×0.9 a loop, [motionoverrides.lua:2854-2869](lua/entities/terminator_nextbot/motionoverrides.lua#L2854-L2869)
- `GetJumpBlockState` every 0.2s while clear, 0.75s for fodder, as `MoveAlongPath` throttles it. It's hull traces.
- the anger. `Anger( 10 )` where the navmesh changed or a transient area wasn't there, [motionoverrides.lua:2479](lua/entities/terminator_nextbot/motionoverrides.lua#L2479), [2505](lua/entities/terminator_nextbot/motionoverrides.lua#L2505). Those run the request again now, they still anger.

What it writes that others read:
- `isInTheMiddleOfJump`, `canRunOnPath` and the zambies read it, [motionoverrides.lua:863](lua/entities/terminator_nextbot/motionoverrides.lua#L863), [zambie shared.lua:140](../nextbot_zambies/lua/entities/terminator_nextbot_zambie/shared.lua#L140)
- `term_LookAtPathGoal`, it's what `lookAlong` sets, `Term_LookAround` reads it, [enemyoverrides.lua:1697](lua/entities/terminator_nextbot/enemyoverrides.lua#L1697). A weapon that `worksWithoutSightline` turns it off, [pathoverrides.lua:2507-2510](lua/entities/terminator_nextbot/pathoverrides.lua#L2507-L2510).
- `term_LastApproachPos`, what `PathSteer` approaches, and what `ShouldCrouch` checks a large bot can stand toward
- `terminator_FellOffPath`, anger

**`PathSteer`** runs every tick in `whenBusy`'s slot, while the motion loop hasn't come back round.
It calls `loco:Approach` at whatever `PathWalk` last approached, `term_LastApproachPos`. No traces.
What `PathWalk` last said lasts two finished loops, the same as the demand counter now.
`whenBusy` is a closure made once per bot, [aicore.lua:182](lua/entities/terminator_nextbot/aicore.lua#L182), saving `aicore.lua` never reaches it. So it only calls `PathSteer`, a method, which autorefresh does reach.

On walks `Update` is all the steering we have, so `PathWalk` and `PathSteer` take on all of it.
Picking the next point and moving it on, the follower.
Getting round small things, `PosThatWillBringUsTowards`, in place of the engine's feelers.

`whenBusy` skips any tick whose last yield was A*'s, a `PATHING` yield sets `wasBusy` false, [terminator_aicore.lua:204-215](lua/autorun/server/terminator_aicore.lua#L204-L215).
`PathSteer` can't, the ladder climb and building while moving both need it every tick.
So the runner calls `whenBusy` after those too. `motionCor` is the only thread with one.
With the old follower that's harmless, its path is invalid while building, `whenBusy` returns early. Check it in game.

Each `type` beyond ground is a small state machine with named phases:

- **gap**, approach the takeoff, jump with the height the gap needs, steer at the landing, landed
- **falling down**, approach the edge, find a way down if it isn't straight, fall, landed
- **climbing up**, approach, jump, landed
- **ladder**, see Ladders
- **swim**, see Swimming

The takeoff is the point before, the landing the point it's heading for. For a crossing that isn't ground, the pathfinder puts those two points there, at the takeoff and landing the gap checks found, not where the string happened to cross.

In the air, the plan knows where we meant to land, so it's the first thing we steer at.
`airCandidates`' other slots stay behind it, for jumps that didn't go to plan.

The index moves on when the pathfinder's `Reached` says so, or past the point and `CanWalkLineTo` says the next is clear.
That's what `detourAroundHole` was fixing.

After a leap, a ladder dismount, or a fall, the follower finds its place again.
The furthest point ahead whose area we're in, or "fell off", and the same request goes again.

**Stuck**, see Stuck, flags and unstucking.

A blocker in the way is `GetJumpBlockState`'s and `PosThatWillBringUsTowards`'s problem, same as now.
One it can't get past makes a detour waypoint in front of the plan, with a timeout, instead of a branch that takes over.

A bot on a prop is off the navmesh, but its last area, `m_NavArea`, is still where its builds start from, same as today. `"offnav"` for us is only when there's no last area at all.
Finding our place with no area under us keeps the index we had, it doesn't call us fallen off.


### Stuck, flags and unstucking

A full rewrite of the backwards unstuck.
Unstucking is a phase of the follower, not a second path.
The task never sees it, it just keeps getting `"moving"`.

**One flag store.**
`badConnections` and its timers become the follower's `{ tier, expires }`, keyed by the same connection id.
It's the navmesh pathfinder's `flags`, every bot shares it, the cost generator reads it through `locoData`.
`flagConnectionAsShit` stays, for other people's bots, it writes into the same store.
Tier 2 costs both multipliers. Today the super bad flag outlives the bad one by 400s, priced on its own, close enough.

**The flag goes on the crossing we're failing.**
The plan knows it, `keys[index]`, ladder and all.
So no guessing, and nothing beside it gets flagged.

What flags, each the moment it knows, through `PathStuck`:

- **Hard blocked.** `PathWalk` can't find a way past what's in front of us, `PosThatWillBringUsTowards` came back empty. Today that only speeds up the stuck check, with `Anger( 1 )`, which stays.
- **A `type` phase failed.** A gap that landed short or below, a climb that didn't make it, a drop with no way down, a ladder we couldn't mount or get off.
- **`overrideMiniStuck`.** Set on us from outside, doors, our damage, and other bots' fists, [weapon_terminatorfists_term.lua:539](lua/weapons/weapon_terminatorfists_term.lua#L539). So the terminator side reads it every loop, clears it and calls `PathStuck`, the way `HunterIsStuck` reads it now. Its writers don't change.

And on its own:

- **Stuck, two clocks.** They catch different things, both start unstucking.
  - **Wedged.** Hasn't moved 20 units, 2D, 3D on a ladder, over the last few position samples. About 1 to 2 seconds, today's `HunterIsStuck`, [pathoverrides.lua:2155-2245](lua/entities/terminator_nextbot/pathoverrides.lua#L2155-L2245). Fast, and blind to rocking back and forth.
  - **Getting nowhere.** Distance left along the plan hasn't dropped for a while, how long scaled by the crossing's length and its `type`. Slow, catches circling, which today never does.
  - Both generic, both tuned per pathfinder, the strider's slow body gets its own numbers.
  - A plan that was expensive to build makes both patient. Today an expensive path checks every 2s, not 0.2s, about 5 to 10 times longer before it gives up on it.
  - Neither ticks while we aren't trying to move, today's `loco:GetAcceleration() <= 0`.
  A new plan to the same place keeps the clocks, the pathfinder's `SameGoal` says what's the same place. A goal that keeps moving somewhere new, a chase, starts them over each time.

Two failures on the same connection make it super bad, same as now.

The side-wide flagging stays only for when we can't place ourselves on the plan.
That's the case it was built for.

The plan knows the pair was a real edge, A* crossed it, so its flags skip the `IsConnected` check.

Flags from one bot reach the others' costs straight away.
Their plans don't notice until they get stuck there themselves.
A plan could watch for a flag on a crossing ahead and run the same request again, like it does for navmesh edits.
That's a behaviour change, and a horde repathing at once is a lag spike, so it's an open question.

**Unstucking.** A small state machine on the plan, `plan.unstucking`.

1. **flag**, as above. And `TryGeneratingAreas`, the area patcher builds navmesh where we're stuck, not while it's live patching, [pathoverrides.lua:2289-2291](lua/entities/terminator_nextbot/pathoverrides.lua#L2289-L2291). Hard blocked does it too.
2. **bash**, if something bashable is in the way, `beatUpEnt` as now, for up to 3s. Fists only, like today. The pathfinder's `OnStuck`, holding the plan meanwhile.
   Today's rules stay, [pathoverrides.lua:2407-2474](lua/entities/terminator_nextbot/pathoverrides.lua#L2407-L2474). Glee's nailed props, `huntersglee_breakablenails`, get our best weapon, or get shot from range. Down 20 health, we stop bashing anything that isn't nailed.
3. **back off**, walk back over the points we just passed. We know they're walkable, we just walked them. Stop at the first crossing that isn't ground, those only go one way. About 200 units, or into a different area, like today. With nothing to walk back over, flood for a spot behind us like today, and walk straight at it, not a full path.
4. **build again**, the same request, costs, flank and tolerance included, from where we are now. The flags push it round.
5. **give up**, the build fails, or we've had to get free too often too quickly. `Follow` says `"failed", "stuck"`, `OnStuck` hears it's giving up and sets `overrideVeryStuck`, `reallystuck_handler` takes it from there.

No `SetupPathShell` for the escape, so no `OnFinishBuildingPath` or `OnPathFail` for it, and nothing to block.
`ReallyAnger( 10 )` stays, on starting to get free.
A beartrap holds the plan, it isn't stuck.
Allies can still read the plan while we're unstucking, it's still where we're going.

`isUnstucking` stays set while unstucking, for other people's bots. Ours read `plan.unstucking`.


### Ladders

A ladder is a crossing of `type` 4 or 5.
The pathfinder's own data on it knows the ladder, which way we're going, and the area A* chose to leave into.
A ladder's top can exit forward, behind, left or right. Never assume forward.

- **approach**, walk to the mount point, on the ladder's line, out by its normal
- **mount**, snap on, gravity off
- **climb**, velocity along the ladder
- **dismount**, the clear spot trace `ExitLadder` does now, a push toward the exit area, gravity back on
- **landed**, find our place, on to the next point

The climb is only a velocity, so `PathSteer` runs it every tick, building or not.
That's what keeps a bot from hanging mid ladder while its coroutine is busy.
Every call there today to keep the climb going goes: `whenBusy`'s, `nextNewPathIsGood`'s, `CanDoNewPath`'s, `EnemyAcquired`'s, and `HandlePathRemovedWhileOnladder`.
Gravity comes back on dismount, not on a `timer.Simple( 0 )`.

Dismounting doesn't repath, the plan knows what's next. `isHoppingOffLadder` goes.

A new plan mid climb doesn't drop us.
Same ladder first, the climb carries on. Otherwise dismount at the nearer end first.
That replaces `HandlePathRemovedWhileOnladder` letting go wherever we are.

What today's climb does that stays, [motionoverrides.lua:3048-3085](lua/entities/terminator_nextbot/motionoverrides.lua#L3048-L3085):
- `jumpingPeak` set while on it, fall damage is measured from there, [motionoverrides.lua:3707](lua/entities/terminator_nextbot/motionoverrides.lua#L3707). Without it getting off a ladder is a fall.
- climbing at `WalkSpeed` ×1.5, crouched
- the sounds and screen shake, getting on, every 0.5s on it, getting off

The angry early drop stays, as a dismount condition.
`terminator_HandlingLadder` stays, set on mount, cleared on dismount. Gravity, aiming, shooting and unstuck read it.


### Swimming

A hack today, and a proper one touches everything, pathing, the body, gravity, falling, drowning, tasks.

**What's there now.**
- `CanSwim` is true for the csoldiers, the example bot, fakeply, the zambies but the mecha, the homeless. False for the base terminator, the mecha, Glee's infernal skeleton.
- `IsSwimming`, [motionoverrides.lua:3862-3868](lua/entities/terminator_nextbot/motionoverrides.lua#L3862-L3868), is `CanSwim`, fully under, water level 3, and off the ground. At the surface, level 2, it isn't, gravity comes back, we sink to 3, gravity goes, we bob. Inferred from the code.
- `StartSwimming`, [motionoverrides.lua:3850](lua/entities/terminator_nextbot/motionoverrides.lua#L3850), a full jump and a 25 unit setpos up. From `GotoPosSimple` underwater on the ground, from drowning, which never checks `CanSwim`, and from a fight with an enemy in the water, [shared.lua:6932](lua/entities/terminator_nextbot/shared.lua#L6932).
- `HandleSwimming` turns gravity off. `MoveOffGroundTowardsVisible` sets up and down speed, the height to the target × water level, clamped to `MoveSpeed`, [motionoverrides.lua:1916-1922](lua/entities/terminator_nextbot/motionoverrides.lua#L1916-L1922).
- Leaving the water, `HandleInAir` turns gravity back on and jumps if there's a ledge toward `term_LastApproachPos`, `OnJumpOutOfWater`, [motionoverrides.lua:3737-3750](lua/entities/terminator_nextbot/motionoverrides.lua#L3737-L3750).
- The navmesh is the bottom. The cost generator charges an underwater area ×2, ×8 for a bot that can't swim, [pathoverrides.lua:667-674](lua/entities/terminator_nextbot/pathoverrides.lua#L667-L674). Climbs over jump height are refused for swimmers too, from the bottom, so a swimmer can't path out of a pool deeper than its jump. Drops into deep water are priced as deadly.
- `FallHeight` measures from `jumpingPeak`, and nothing lowers it in water, [motionoverrides.lua:3706-3716](lua/entities/terminator_nextbot/motionoverrides.lua#L3706-L3716). A swimmer that falls into a deep pool and touches the bottom takes the whole fall.
- Five searches in tasks, and the unstuck's, only let underwater areas in if we're stood in one now, `isUnderWater`, they never read `CanSwim`, [shared.lua:4766](lua/entities/terminator_nextbot/shared.lua#L4766), [5150](lua/entities/terminator_nextbot/shared.lua#L5150), [5807](lua/entities/terminator_nextbot/shared.lua#L5807), [7321](lua/entities/terminator_nextbot/shared.lua#L7321), [7470](lua/entities/terminator_nextbot/shared.lua#L7470).
- Readers that stay: the swim animation, the task that won't shoot while swimming, [shared.lua:5530](lua/entities/terminator_nextbot/shared.lua#L5530), the following patcher skipping players in water, Glee's skeleton on `NewWaterLevelWhileFalling`.

**Bots that can't swim** walk the bottom, ×8, and sink like a stone. Their fall counts all the way down, same as now. That's on purpose, terminators wade.

**When it's swimming.**
`IsSwimming` is `CanSwim`, water level 2 or more, off the ground. One answer, gravity, animation, shooting and steering all read it.
At the surface, level 2, it's swimming, but gravity isn't fully off, it's turned down, so a swimmer settles at the surface instead of bobbing.
Fully under, level 3, gravity's off, as today.

**Falling in.** A swimmer's fall stops counting in the water. `HandleSwimming` sets `jumpingPeak` to where we are, so touching the bottom isn't a fall. A bot that can't swim never runs it, and takes the whole fall.

**The water's surface.**
The navmesh only knows the bottom. Each underwater area gets its surface height, a trace for water, once, cached and shared, wiped with `sharedAdjacentDatas`.

**Pathing a swimmer.** In the cost generator, both sides of meeting in the middle.
- A climb out of an underwater area is measured from its surface. Jump height applies above the surface, not above the bottom.
- A drop into water deep enough to swim in isn't priced as deadly.
- Underwater areas still cost ×2.
A bot that can't swim paths as now, ×8, climbs from the bottom, drops priced as they are.

**Type 6, swim.** Ours, after the engine's 0 to 5. A crossing into or out of an underwater area, for a swimmer.
It isn't ground, so the follower doesn't look past it, backing off stops at it, and building while moving holds there.
For a bot that can't swim, the same crossing is ground, it walks the bottom.

**The swim phase**, `PathWalk`'s, steering through the shared air steering piece.
- Air breathers, `BreathesAir`, swim at the surface over the next point, and dive for points under it.
- Everything else steers straight at the points.
- Breath low, it surfaces first. `term_BreathCount` is there to read.
- Floor above near the bank, it jumps out, today's exit jump, `OnJumpOutOfWater` stays.

**Drowning.** `BreathesAir` and `BreathesWater` as now. Breath refilled without a cap, `math.max` where it wanted `math.min`, fixed.

**Tasks.** The five searches and the unstuck's read `CanSwim`, not whether we're in water this moment. Step 6.


## The old API, in `deprecatedhelpers.lua`

It exists already, last in `shared.lua`'s includes. `CanStepAside` is the first thing in it.
Not `compatibilityhacks.lua`, that one fakes other addons' APIs, this is our own old one.
Behind `term_pathfollower`, these route onto the follower, so every bot moves over without touching a task.
Nothing we own calls them once step 6 is done.

- `SetupPathShell( pos )` is `PathBuild`, its parent task a stand in, `{ myTaskName = "legacy" }`. No task ends with that name, so a legacy plan is only ever replaced, or adopted.
- `SetupFlankingPath( pos, area, radius )` is `PathBuild` with flank costs.
- `ControlPath2( aimMode )` is `Follow`, returning what it returns today.
- `primaryPathIsValid` keeps lying during unstuck.
- `primaryPathInvalidOrOutdated`, `MyPathLength`, `GetPathDistanceToGoal`, `GetNextPathArea`, `getCachedPathSegments`, `GetPathHalfwayPoint` read the plan.
- `GetPath()` returns a shim over the plan.
  `IsValid`, `GetEnd`, `GetLength`, `GetCursorPosition`, `GetPositionOnPath`, `GetCurrentGoal`, `GetAllSegments`, `Get/SetGoalTolerance`, `GetMinLookAheadDistance`, `Draw`.
  Segments carry `pos`, `area`, `length`, `curvature`, `ladder`, and `type` as it is.
  `GetEnd` on no plan still returns a Vector, callers don't check.
  `Invalidate` does everything `InvalidatePath` does, supercop calls it straight.
- `OnPathFail` and `OnFinishBuildingPath` fire from the same places.
- `RejectPathUpdates` and `blockControlPath` become a short `PathHold`.
- `TermHandleLadder` called from outside does nothing, `PathSteer` has the climb.


## Getting there

Each step ships alone, and each can be turned back off.

1. **Fix `buildAdjacentDatas`, A* keeps its ladders.** See Found while planning.
2. **The navmesh pathfinder, beside `:Compute`.** Debug drawing only, `terminator_debug_paths`.
   Meeting in the middle, the connections into each area, which side's the island.
   Draw it over the engine's path, flag where `type` and the engine's type disagree.
   Run it on the maps the gap checks came from. A player in a drop-in pit, a player on a roof with no way up, a bot dropped down an elevator shaft.
   A locked door with a way round and one without, a terminator and a csoldier each.
   The water's surface per area, and a swimmer's climbs and drops measured from it. A pool deeper than a zambie's jump, with a bank.
3. **Profile.** A plan per bot, a horde of fodder, `term_debug_pathbudget`.
   Building the plan should cost less than the orphan check, A* and `:Compute` it replaces.
   Expansions per build against the path's length, flanking and plain apart, against today's one way A*.
   Meetings per build, and expansions between the first and the last, fodder and not, for `meetingsTolerated`.
   A long path on a big map, over 255 areas, for pulling the string and classifying crossings.
   `PathWalk`'s traces per bot against `MoveAlongPath`'s, a horde of fodder walking plans.
4. **The follower catches up with this plan.** Generic, the strider gets it too.
   `Build` gets the request. `types`, looking ahead and backing off stop at them. The build throttle. Release keeps the plan, adopting. Fail reasons with a retry wait. `PathStuck`, and `OnStuck` hearing it's giving up. The flag store merged.
   At the end of a found plan, not arrived, `"failed", "offnav"`. Today the follower just runs the stuck clock there, the strider included.
   The two stuck clocks, wedged and getting nowhere, patient on an expensive plan.
   The strider should behave the same, check it.
5. **`PathWalk`, `PathSteer` and the shims, behind a convar.** `term_pathfollower 0/1`, flip it live, same map, same bots.
   `PathWalk` is `MoveAlongPath` rebuilt on the plan, its checks ported. The `type` phases, ladders, unstucking. We stop calling `Update`, the yaw rate hack goes with it.
   The runner calls `whenBusy` after `PATHING` yields.
   Swimming, the swim phase, and `IsSwimming` counting the surface with gravity turned down, the cushioned fall. The body half isn't pathing, it can ship ahead of the rest.
   The readers read the plan through the `GetPath()` shim, flagging the right edge is the change players will feel, check it with the debug drawing.
6. **Every bot we own moves over.** This addon's tasks, the csoldiers, the zambies, the homeless, supercop, Glee.
   `movement_inertia` first, then a flanking one, then the squad tasks. Readers move off the shim to the plan.
   Glee's big skeleton moves off `SimplePathTo`, and it goes.
   `MaxPathingIterations` comes off every bot but the zambie torsos, the example bot's comment says it's for short sight now.
   The five searches in tasks, and the unstuck's, read `CanSwim` for underwater areas.
7. **Drop `:Compute`. The old API goes into `deprecatedhelpers.lua`.**
8. **Delete the patches**, once the convar's been on by default a while.


## Building while moving

Once a new plan only replaces the old one when it's ready, a bot doesn't have to stand still while it thinks.
`PathSteer` runs while the coroutine is busy in A*, so it can keep following the old plan.
`PathWalk` doesn't run then, so that's only safe up to the next crossing that isn't ground. `PathSteer` holds there.

That's a behaviour change. A flanking bot walking at the enemy while it thinks undoes the flank.
So it's on the request, `whileBuilding = "hold" | "keepOld"`, default `"hold"`.


## Risks

- **What `Update` did that we never noticed.** Steps 2 and 5 are there to find out. Its feelers getting us round small props, especially.
- **Lua steering per tick, per bot.** Step 3 measures it. Inferred until then: `PathSteer` is one `loco:Approach` a tick, where `Update` ran every 0.025s. Looking ahead is up to 4 navmesh raycasts every 0.2s per bot.
- **The long tail.** Every check in `MoveAlongPath` was some map. Keep the debug drawing good, test on those maps.
- **`PathWalk` dropping something `MoveAlongPath` knew.** It's mostly new code, and every check in `MoveAlongPath` was some map. Port the checks, don't reinvent them. Step 5's convar is where we find out.
- **More traces per bot.** `PathWalk` runs every motion loop. `GetJumpBlockState` keeps `MoveAlongPath`'s throttle, step 3 checks it.
- **Helpers that path for whoever calls them.** `beatUpEnt` paths from inside other tasks. It takes its caller's data, as the parent task.
- **Backing off over our own points.** A ground crossing can still be one way, a ramp that's only steep going up, a door that closed behind us. Backing off has its own stuck check, and falls back to the flood.
- **String pulling a whole path.** `SimplePathTo` only ever pulled routes inside 1600 units. A funnel that zig zags restarts from each corner, step 3 measures a long one.


## Open questions

- Should aiming move out of pathing entirely? `lookAlong` keeps it as it is for now.
- Is `"hold"` right for every task while building?
- Should a plan build again when another bot flags a crossing ahead of it? How do we keep a horde from all doing it at once?
- `StartSwimming` never checks `CanSwim`, drowning calls it for bots that can't swim too, a full jump up. Should a bot that sinks like a stone still jump when it drowns?
- How long is `buildSeconds`? Step 3 says how long builds take under load.
- Glee's big infernal skeleton chases with `SimplePathTo`, lazily, corner to corner. On PathTo it gets `PathWalk`, careful path walking. If the lazy chase is how it feels, it keeps driving itself instead.
- A build that fails before A*, `"known"`, leaves today's bot on its old path, even one going somewhere else, see build step 5. Is that wanted, or did it fall out of the order? The follower would replace the plan with the failed one.


## Dead ends

Each of these sounded right, and the code says no. Don't bring them back without new evidence.

| Idea | What killed it |
|---|---|
| Per-area segments with Think and Steer, written in the terminator's own code | `terminator_paths.lua` exists and the strider runs on it. That's a second follower. |
| Points only at the pulled corners, the `SimplePathTo` shape | One leg crosses many portals. `keys[index]` would flag the portal at the corner, not the one we're failing. |
| Points at portal middles, the follower cuts corners with `CanWalkLineTo` | Zig zags on wide portals. Up to 4 raycasts every 0.2s doing what pulling the string once at build already does. |
| A pathfinder per class, for per-class numbers | Every difference found is per bot, hull, look ahead, tolerance on the request, `term_ExpensivePath`. One pathfinder whose functions read the bot covers it. |
| The follower's own flag table beside `badConnections` | Two stores, during the move flags from the old code and from plans can't see each other. The store doesn't change, only who writes it. |
| Tasks call a walk helper after `PathTo`, like the strider's brain | Wiring every task has to remember. `ControlPath2` moved the body inside the call, the base does it now, `PathWalk`. |
| `PathFollow` calls a `Walk` on the pathfinder | Makes the pathfinder a body. The strider's body is a coroutine of its own and would never use it. |
| Strict ownership, the plan's gone when its task ends | Today a path outlives its task, [pathoverrides.lua:218](lua/entities/terminator_nextbot/pathoverrides.lua#L218) never asks who built it. Strict is a build at every task switch, and allies see no path in between. See Adopting. |
| Readers move to the plan while the engine still steers | Nothing keeps `plan.index` without the follower, two paths disagree. They read the plan through the shim once the follower runs. |
| Today's repath distance bands, as a pathfinder hook | Linear does the same job, one less hook. |
| `CanWalkLineTo` alone stops looking ahead at drops and climbs | It allows a 150 climb and a 500 drop, [simplepaths.lua:47-48](lua/entities/terminator_nextbot/simplepaths.lua#L47-L48). That's what `types` is for. |
| Reached by 3D distance, 100 units | A short ladder's top is within 100 of its bottom, the climb gets skipped. The pathfinder's `Reached` checks the floor. |
| The plan's `how` for the movement type | The engine segment's `how` is the direction of travel, 0 to 3 or 9. The movement type is `type`. |
| Keeping `SimplePathTo` beside `PathTo` | A third follower. Its route code moves into the navmesh pathfinder, Glee's skeleton moves to `PathTo`. |
| The engine's ledge climbing | No terminator uses it. Don't ask again. |
| Today's build, orphan check, A*, then the flood | Three walks, two over the wrong connections, see Found while planning, and two counters for us being the island. |
| A* backwards only, goal to us | Islands at the goal fail fast, but partial paths break, a search cut short ends nearest us, somewhere we can't get to. Every bot can be cut short, `buildSeconds`. |
| The orphan check first, fixed to walk the connections in, then A* | Works, gets the islands right. Meeting in the middle does that and halves the blob. |
| The orphan check run alongside A*, step for step | Saves nothing unless the two meet. Forward work on an island goal is wasted. |
| The orphan check as the meeting point, without costs | The last 700 units ignore the flank costs near the enemy, `FlankAroundEasyEntraceToThing`. The flank's undone. |
| Islands worked out for the whole navmesh ahead of time | Both patchers edit the navmesh live as players move. A copy per jump height, tens of thousands of areas in Lua, and whether one island reaches another isn't one lookup. |
| `MaxPathingIterations` as lag protection | Meeting in the middle bounds a failure by the smaller side, and the per tick budget already bounds the lag. What's left is how long a bot waits, and that's seconds, `buildSeconds`. |
| Fodder take the first meeting, everyone else searches to the proof | Two rules where one number does. `meetingsTolerated`, 1000, 25 for fodder, with the proof still stopping it early. |
| The meeting count on each class, `ENT` | Tuning that belongs with the build's other numbers. The pathfinder's `cfg` holds it, one place, read off `IsFodder`. |
| A cost bound on meeting, stop once nothing's more than 10% cheaper | Needs an honest lower bound. Our estimate's a grid walk, it overshoots. |
| Splitting the iteration cap between the two sides | Shared halves a capped bot's partial path, forward only can double a capped build's cost. Gone with the cap, only the torsos keep one, on the forward side. |
| Every bot refuses blocked areas, like the engine | Bots with fists bash doors. Refusing turns a walk up and bash into a fail and a detour, a change players see. |
| Every bot walks through blocked areas at a price | Bots without fists, the csoldiers, have nothing to open a door with. They'd walk up to it and stand there. |
| Fists bots get stuck at the door, then bash, like today | The plan knows which crossing is the door, `PathWalk` bashes on arrival, no stuck clock needed. |
| Walking paths with `GotoPosSimple`, a point at a time | It's a point to lazily walk toward, and props where there's no navmesh. A path has things further along it to think about now, the next crossing's gap, the area after, past the blocker. `GotoPosSimple` sees one point. |
| `GotoPosSimple` with a settings table, for walking paths | A switch for every point guess, jump up at it, leap at it, and every path fact pushed in from outside. Wiring overriding decisions made in the wrong place, and it hides a hard block by just returning. |
| One copy of the jump decision, merged | Lazy point walking and path walking decide jumps for different reasons. The machinery that moves toward a point can be shared, the deciding can't. |
| `PathWalk` always walking after the task | A task's own `GotoPosSimple` the same loop used to win, it came after `ControlPath2`. `PathWalk` steps aside when something already moved the body this loop. |
| Writers of `overrideMiniStuck` calling `PathStuck` | Other bots' fists set it on us, and other people's code might. The terminator side reads the field, like today. |
| A crouch phase for crossings into crouch areas | `ShouldCrouch` already crouches for anything that moves the bot, and the vent jump is in the air steering both share. |
| No swim type, the swim phase whenever we're in water | The follower would look past water and back off through it. A crossing type is how it knows. |
| Swimming only when fully under, like today | It bobs at the surface, gravity on at 2, off at 3. |
| Gravity fully off at the surface | Turned down, not off, it settles at the surface. |
| Bots that can't swim swimming | They wade the bottom and sink like a stone, on purpose. |
| Swimming in a plan of its own | It's crossings, costs and a phase of the walker, it's this plan. |
| One stuck clock | Short, it calls a slow approach stuck. Long, a wedged bot waits 10s. Wedged and getting nowhere are two clocks. |
| A segment cap, like the engine's 256 | Too short for big maps. Readers that need less read less, nothing caps the plan. |
| Checking every area ahead when the navmesh changes | Both patchers edit all the time. A scan of the whole plan per edit per bot, and rebuilds for areas we may never reach. Only `LookAhead` is checked. |
| Unreachable memory shared by every bot | Unreachable is from where we stand. A bot on the roof can get to the roof. |


## Found while planning

Raise, don't fix in the rewrite.

- [motionoverrides.lua:1627](lua/entities/terminator_nextbot/motionoverrides.lua#L1627), `GetJumpBlockState`'s filter is `{ enemy, self }`. With no enemy that's `{ nil, self }`.
  Worth checking in game whether the trace still filters us out. If it reads the filter in order, it stops at the nil.
- [pathoverrides.lua:1379-1399](lua/entities/terminator_nextbot/pathoverrides.lua#L1379-L1399), `buildAdjacentDatas`. When an area is both a plain neighbour and reachable by a ladder, the plain entry gets the ladder written onto it, then gets added to the list a second time.
  So that step costs like a ladder, which skips heat, flank and drop costs, and A* sees it twice.
  Step 1 records the ladder from these entries, so this has to be fixed first, or a walk gets a ladder `type`. Make a new entry for the ladder instead of changing the plain one.
- [aicore.lua:44](lua/entities/terminator_nextbot/aicore.lua#L44), `clearSearchState` doesn't clear `m_PathBuilding`. A motion coroutine dropped mid build leaves it set, and `PathFollow` never builds again, it thinks someone else's build is on.
  Clear it there. Builds only ever run on the motion coroutine, the priority one has no `onDrop`.
- [pathoverrides.lua:1827-1837](lua/entities/terminator_nextbot/pathoverrides.lua#L1827-L1837), an area removed mid build, `"fail4"` or `"invalidEnds"`, goes down the same road as no way there. Unless the goal's own area went, build step 21, the goal gets flooded as unreachable for 60s.
  The area patcher is guarded, `IsLivePatching`. The following patcher never sets it, so its edits mid build look like it can flood a reachable goal. Not seen in game.
- [pathoverrides.lua:846](lua/entities/terminator_nextbot/pathoverrides.lua#L846), a goal with no area within 2000 units says `"blocked4"`, remembered unreachable. It was never tried.
- [pathoverrides.lua:895-905](lua/entities/terminator_nextbot/pathoverrides.lua#L895-L905) and [pathoverrides.lua:1995-2009](lua/entities/terminator_nextbot/pathoverrides.lua#L1995-L2009), two counters for one case, a bot that can't build from where it is. `setupPath2NoNavs` over 4, off the navmesh. `term_ConsecutivePathFailures` over 15, or 5 and on an island. One counter would do, the navmesh pathfinder only needs one.
- [shared.lua:1586](lua/entities/terminator_nextbot/shared.lua#L1586), `beatUpEnt` passes `forcePath` as `SetupPathShell`'s `isUnstuck`. It gets past `"blocked3"`, and a fail sets `overrideVeryStuck` if we're unstucking. Intended?
- `OnFinishBuildingPath` has no listener in any of our addons.
- [shared.lua:438-470](lua/entities/terminator_nextbot/shared.lua#L438-L470), `AreaIsOrphan` floods out from the goal over the connections out of each area, keeping the ones that connect back. It never looks at one way connections in, `GetIncomingConnections`.
  A goal you can only drop into, a pit, a dumpster, with less than about 271×271 of floor, is called an island. A* never runs and it's remembered unreachable for 60s. Read in code, not seen in game. Meeting in the middle fixes it.
- [pathoverrides.lua:769-835](lua/entities/terminator_nextbot/pathoverrides.lua#L769-L835), `FloodMarkAsUnreachable` walks the connections out of the goal too, so what it remembers is a guess.
- We're the island, an elevator shaft, and forward A* runs out at once, `"fail6"`. It's the goal's surroundings that get flooded, build after build, until 5 failures in a row think to check us.
- [pathoverrides.lua:2082](lua/entities/terminator_nextbot/pathoverrides.lua#L2082), each remembered unreachable area starts its own `timer.Simple( 60 )`. A 2000 unit flood is hundreds.
- [terminator_paths.lua:697](lua/autorun/server/terminator_paths.lua#L697), `Paths.Release` clears the plan. This plan keeps it, see Adopting. Step 4.
- [terminator_paths.lua:174](lua/autorun/server/terminator_paths.lua#L174), the follower's code still calls `plan.path` `plan.found`. Step 4 renames it.
