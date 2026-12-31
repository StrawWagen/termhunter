# Path rewrite plan

Where pathing should end up: one plan per bot that we own, a walker that thinks along it, and tasks that only say where to go.

```lua
-- OnStart
data.request = { parentTask = data, buildCosts = myTbl.FlankRoundOtherHunters }

-- BehaveUpdateMotion
data.request.pos = data.wanderPos
local status, reason = myTbl.PathTo( self, myTbl, data.request )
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
The strider is on the new system already, and stays on it. Any step that changes the follower changes the strider in the same go.
The terminators plug the navmesh in as a pathfinder of their own, see The navmesh pathfinder, they don't write a second follower.
What's only the navmesh's, the `type` phases, ladders, `PathWalk`, bashing, stays theirs.
Everything moves to a coroutine. The strider has, its body, feet, brain and hunt are each one, see the big vehicle base.
A pathfinder's `Build` yields like the terminator's A*, the big vehicles' routes do, and `PathBuild` blocks like `SetupPathShell` does.
A plan only takes what its build found once it's done, the old one's followed till then, and the task ending meanwhile throws the build away.
Nothing steers for a coroutine that's behind there, the strider's body is a coroutine of its own, and it asks for `whileBuilding = "keepWalking"`. `PathWalkWhenBusy`, below, is the terminator's way, for as long as its motion coroutine does both.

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
| Paths outlive their task | Nothing owns the engine path. The next task's `primaryPathInvalidOrOutdated` only asks whether the goal moved, [pathoverrides.lua:218](lua/entities/terminator_nextbot/pathoverrides.lua#L218). | Nothing, it's why a bot switching tasks toward the same place doesn't stop to think. Keep it, see Adopting. Most tasks `InvalidatePath` in `OnStart` anyway, so today it only happens for search, perch, followtarget, `beatUpEnt` and duel. |
| Build throttle | After a build, `nextNewPath` holds the next one off for 4× what it cost, 0.1 to 1s. One over 0.75s sets `term_ExpensivePath`, which triples the repath bands. [pathoverrides.lua:884-891](lua/entities/terminator_nextbot/pathoverrides.lua#L884-L891) | Lag protection, with a chase moving its goal every think. Keep it, in the follower. |
| Remembered unreachable, first | `areaIsReachable` before anything else, [pathoverrides.lua:855](lua/entities/terminator_nextbot/pathoverrides.lua#L855). A goal already flooded as unreachable fails straight away, `"blocked4"`. | Nothing, it's what makes the flood pay off. |
| The orphan check, before A* | A* to a little island of areas with no way in floods the whole navmesh before it gives up, a lag spike on a big map. `AreaIsOrphan`, [shared.lua:414](lua/entities/terminator_nextbot/shared.lua#L414), floods 700 units round the goal first, looking for a way back to us. An island skips A* and goes straight to failing. Every bot shares a 5s cache of areas proven not to be islands, by jump height. | It over-flags, so only "not an island" is cached. It's also where blocked areas get noticed on the way, see below. |
| Stuck on an island ourselves | 5 failed builds in a row, on the ground, and it checks whether we're the island, the bottom of an elevator shaft. Over 15, or we are, sets `overrideVeryStuck`, [pathoverrides.lua:1995-2009](lua/entities/terminator_nextbot/pathoverrides.lua#L1995-L2009). A good build resets the count. | A second way into `reallystuck_handler`, counted inside `SetupPath`. |
| Failure side effects | Failed paths on maps with tens of thousands of areas were lag spikes, over and over. So failures flood unreachable areas, share them between fodder, and count toward `overrideVeryStuck`. When a path fails and the orphan check met a blocked area, that sets `encounteredABlockedAreaWhenPathing`, which is how bots find locked doors to bash. | Effects tasks never see, but rely on. |

### Building a path, step by step

Every step `SetupPathShell( pos )` takes today, in order. The navmesh pathfinder's `Build` keeps every one, or says why not.
All of it runs on the motion coroutine, every build site is under a `BehaveUpdateMotion` or a helper one calls.

**Before anything** [pathoverrides.lua:846-866](lua/entities/terminator_nextbot/pathoverrides.lua#L846-L866)

1. No `pos`, error. Not a vector, `"blocked2"`.
2. Unstucking, and this isn't the unstuck's own build, `"blocked3"`. `beatUpEnt` passes its `forcePath` in that slot, so it gets past, [shared.lua:1530](lua/entities/terminator_nextbot/shared.lua#L1530).
3. The goal snaps to the nearest area within 2000 units, `getNearestPosOnNav`. Not the nearest point on the floor, a goal far off the navmesh still gets an area.
4. That area remembered unreachable, `"blocked4"`. No area at all lands here too, `areaIsReachable` on nothing is nil.
   During an unstuck's own build, that's `overrideVeryStuck`.
   Fodder share one memory per class. A fodder bot walking into an area it remembered as unreachable wipes the class's memory, every 15s at most, [shared.lua:1849-1870](lua/entities/terminator_nextbot/shared.lua#L1849-L1870).
5. Nothing here has touched the old path. A build that stops in these steps leaves the bot following whatever it had, even to somewhere else.

**The orphan check** [pathoverrides.lua:868-872](lua/entities/terminator_nextbot/pathoverrides.lua#L868-L872)

6. `AreaIsOrphan`, see the table above. It hands back whether it met a blocked area, kept for if the build fails.
   An island skips straight to build step 20.

**Setting up** `SetupPath`, [pathoverrides.lua:1912-1980](lua/entities/terminator_nextbot/pathoverrides.lua#L1912-L1980)

7. `m_LastPathStartTime`, `m_LastPathStartPos` and `m_PathPos` are written. `HunterIsStuck`, `CanDoNewPath`, `IsBusyBuildingPath` and `GetPathPos` read them.
8. The old path is killed, `InvalidatePath`. That also clears the obstacle avoid fields and `term_ExpensivePath`, and sets `term_cancelPathGen`, which is cleared again on the next line.
9. Costs on top of whatever the task already put in `pathAreasAdditionalCost`:
   - areas we took damage in, `hazardousAreas`, ×2.5 per time we got hurt there, not for fodder
   - areas near things that hurt us, `awarenessDamaging`, ×50, ×25 angry, ×2 really angry
   - `AdditionalAvoidAreas`, a stub other people's bots can override
   - each adds onto the area's multiplier, they stack by adding, not multiplying
   - `AddAreasToAvoid` never adds the flank destination's area, that was a lag spike
   Tasks add their own before calling too, `AddAreasToAvoid( hazardousAreas, 50 )`, [shared.lua:6278](lua/entities/terminator_nextbot/shared.lua#L6278), and the csoldiers'.
10. `term_PathShouldBeValid` is set, it's how `IsBusyBuildingPath` knows we're thinking.
11. A fresh `Path( "Follow" )` with `PathMinLookAheadDistance` and `PathGoalToleranceFinal`.

**A*** `AstarCompute` and `terminator_Extras.Astar`, [pathoverrides.lua:1598-1756](lua/entities/terminator_nextbot/pathoverrides.lua#L1598-L1756)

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

**`:Compute`** [pathoverrides.lua:1844-1889](lua/entities/terminator_nextbot/pathoverrides.lua#L1844-L1889)

17. The corridor's areas become `generatorHack`'s rails, and `:Compute` builds the engine path down them.
    Inside `:Compute` the engine does three things of its own. GMod's source isn't available, these are from the SDK 2013 source, the closest we have:
    - it skips blocked areas, and drops a blocked goal, [nav_pathfind.h:116](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/nav_pathfind.h#L116), [:332](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/nav_pathfind.h#L332). It's the only thing between our A* and a locked door.
    - a corridor it can't follow, through a locked door say, it strays round within `allowedDeviations`, or builds a path to the area nearest the goal. A valid path, the bot walks up to the door, gets stuck, and `HunterIsStuck` bashes it. [NextBotPath.h:321-389](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/NextBot/Path/NextBotPath.h#L321-L389)
    - it keeps 256 segments at most, counted back from the goal, [NextBotPath.h:591](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/NextBot/Path/NextBotPath.h#L591). 256 is too short for the paths bots take on big maps.
      A corridor over 255 areas gets a path that doesn't start at us. Its first point is the middle of an area far up the corridor, unless we're stood in it, [NextBotPath.cpp:59-66](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/NextBot/Path/NextBotPath.cpp#L59-L66). So a bot on a long path heads straight for somewhere hundreds of areas off. Inferred, not seen in game.
      A drop's landing is its own segment, only added while there's room, [NextBotPath.cpp:166-176](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/NextBot/Path/NextBotPath.cpp#L166-L176). Long paths lose them.
    A build that took over 1s or crossed over 250 areas shares its corridor, `addToCorridor`. For 15 to 25s every bot's cost generator makes those areas cheaper, ×0.25, ×0.1 for fodder, ×0.5 flanking. It's what keeps a horde chasing one player from all doing a full search.
    Two tables, `inCorridorAreas` and `corridorExpireTimes`, a 5s sweep timer and hooks to start and stop it, [pathoverrides.lua:515-559](lua/entities/terminator_nextbot/pathoverrides.lua#L515-L559).

**Done** [pathoverrides.lua:1985-2028](lua/entities/terminator_nextbot/pathoverrides.lua#L1985-L2028), [pathoverrides.lua:879-895](lua/entities/terminator_nextbot/pathoverrides.lua#L879-L895)

18. Good: the failure counter resets, the segment caches are dropped, `OnFinishBuildingPath` runs, `setupPath2NoNavs` resets.
    Over 0.75s sets `term_ExpensivePath`. `nextNewPath` holds the next build off for 4× what it cost, 0.1 to 1s.
19. Bad, from `SetupPath`: cancelled says so and stops. Otherwise `term_ConsecutivePathFailures` counts up, on the ground only. Over 15, `overrideVeryStuck`. From 5, it checks whether we're on an island ourselves, and if so, `overrideVeryStuck`.
    Back in `setupPathShell`, off the navmesh and on the ground counts `setupPath2NoNavs`, over 4 is `overrideVeryStuck` too.

**Failing** [pathoverrides.lua:919-954](lua/entities/terminator_nextbot/pathoverrides.lua#L919-L954)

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
| Repathing by killing the path | The follower can't build a path, only a task can. So when it needs a new one it invalidates, and the task's next `primaryPathInvalidOrOutdated` builds one. `MoveAlongPath` does this in 9 places: navmesh changed, transient area, fake drop gap, caught up, fell off, three obstacle avoid outcomes, and the hole detour giving up. `ExitLadder` does it too, and sets `needsPathRecalculate` as a second way of asking. | The bot stands still for the build. A task can't tell "the follower wants a new path" from "the path failed". Some read a dead path as failure, like the "my path doesn't exist" check at [shared.lua:6228](lua/entities/terminator_nextbot/shared.lua#L6228). |
| Two movers at once | Some things have to move the bot while a task is also following. | Each has its own lock. `beatUpEnt` steers with `GotoPosSimple` and sets `blockControlPath` for 0.15s so the task's `ControlPath2` doesn't fight it. `reallystuck_handler` walks from the priority coroutine and holds repaths off with `nextNewPath`. `StopMoving` and the zambie call use `RejectPathUpdates` to stop `Update`. |

### Getting unstuck

There are layers, and only one is about the path.

| Layer | What it does | After |
|---|---|---|
| `StuckCheck`, `OnStuck` | Inside geometry, finds a clear spot nearby and teleports there. | Stays, it's not about the path. |
| `HunterIsStuck` and the backwards unstuck, in `ControlPath2` | See below. | Rewritten, see Stuck, flags and unstucking. |
| `reallystuck_handler` | The net under everything, path or not. Its own stuck checks, its own way out, see below. | Stays, and hears the follower giving up through `overrideVeryStuck`. |
| `overrideMiniStuck` | Doors that hit us, stale doors, the fists. Forces `HunterIsStuck` to fire. | Stays, as `PathStartUnstucking`. |
| `terminatorStucker` | The trap holding us. Keeps the bot still, and its path. | Stays, see Trapped. |

What `reallystuck_handler` does, [shared.lua:2897](lua/entities/terminator_nextbot/shared.lua#L2897). It runs on the priority coroutine, a sample a second, whatever the bot's doing:

- **Notices by itself**, any one of these:
  - hasn't left a 15 unit circle in about 80s, 20s off the navmesh. Twice as fast while `isUnstucking`.
  - same navarea for about 80s, pacing about in one spot
  - off the navmesh, no path, and no navarea within 200 units, straight away
  - under a displacement, checked every 5s, 15s for fodder, a few in a row
  - `overrideVeryStuck`, from the path code, from `OnStuck` finding nowhere clear, from both backthehellups not knowing where they are, from biginertia going in circles
- **Takes a task's word for it.** `RunTask( self, "NotReallyStuck" )`, said every loop while standing still on purpose, turns off the first two above. `true` for forever, otherwise 5 minutes in one spot. Ignored with a valid path, and from a task that errors right after, [shared.lua:2915](lua/entities/terminator_nextbot/shared.lua#L2915).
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
- **Supercop.** `GetEnd()` near the enemy to tell the path's still current. That's `PathNeedsBuild`.
- **Every flanking task.** Flank, then a plain `SetupPathShell` if that failed. It only ever caught no area to flank around, see `buildCosts` in The request.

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
3. **The follower.** `terminator_paths.lua` follows, the terminator's `PathWalk` and `PathWalkWhenBusy` move the body. `GotoPosSimple` is for when there's no path.


### 1. The request

One plan per bot. A bot has one body.

```lua
myTbl.PathTo( self, myTbl, request )                 -- every think, adopts a plan it can, or the three below in one, arrived is at request.pos as it is now
myTbl.PathNeedsBuild( self, myTbl, parentTask, pos ) -- no plan of its own, failed and cooled down or the goal moved, or pos is far enough from the goal
myTbl.PathBuild( self, myTbl, request )              -- a fresh plan now, blocks and skips the build throttle, like SetupPathShell, true, or false and why
myTbl.PathFollow( self, myTbl, parentTask, goal )    -- "moving", "arrived", or "failed", and a reason
myTbl.PathStop( self, myTbl )
myTbl.PathPause( self, myTbl, seconds )              -- it isn't trying to follow for a while, the stuck clocks are excused
myTbl.PathIsPaused( self, myTbl )                    -- whether it still is
myTbl.PathStartUnstucking( self, myTbl )             -- stuck now, start unstucking, see Stuck
```

`parentTask` is the asking task's data, the table its callbacks are handed. The plan's that task's, by its `myTaskName`, so nothing has to spell the name twice.

The request is copied when it builds. A task keeps one on its data, made in `OnStart`, and changes its `pos` every think. No table a think.

```lua
{
    parentTask = data,          -- the task asking, its data
    pos = pos,
    tolerance = 35,             -- only for a task's own need, a pickup range, see Tolerance
    lookAlongPath = true,       -- ControlPath2's aim mode, read every think
    buildCosts = buildCosts,    -- optional, see below
    partialWait = 4,            -- optional, stand up to this long rather than walk a partial plan the wrong way, the strider's, see Partial plans
}

-- worked out when a build starts, never per think, nil for a plain path
local function buildCosts( self, myTbl, data )
    return {
        flanks = {
            { area = area, radius = 800 }, -- no radius flanks the corridor between us and area
        },
        avoid = {
            { areas = areas, mul = 50 },
        },
        hazardousAreasMul = 50, -- on top of the usual, for hazardousAreas, where we got hurt
    }
end
```

Everything a build needs lives on the request, never on self.
`Build` is handed the request, it goes into `locoData` when the build starts and goes away with it.
Kill the coroutine mid build and nothing is left behind.
The cost generator doesn't change.

`buildCosts` runs when the navmesh `Build` starts, the follower's own rebuilds included. Today a task repath works the flank out again too.
Flank costs take a nearest area lookup and a walk over allies. Done every think, that's a cost today only pays per repath.
It says what to flank. `Build` turns that into areas, the `navmesh.Find`s, never the goal's own area.
Lists, because the csoldiers' cover and rush flank round the enemy and round every threat near them, `avoidThreatAreas`.
Whenever there's a flank and an enemy, `Build` adds the bubble across the enemy's easy way in round the first one, as `SetupFlankingPath` does, [pathoverrides.lua:438-441](lua/entities/terminator_nextbot/pathoverrides.lua#L438-L441).
Today `avoidThreatAreas` went on before the goal's area was set aside, so its bubbles could cover it, the lag spike [pathoverrides.lua:401-402](lua/entities/terminator_nextbot/pathoverrides.lua#L401-L402) warns of. Leaving it out of every flank fixes that.
It's a function at file scope, or a method, `myTbl.FlankRoundOtherHunters`. Never `function() end` written in the think, that's a closure every think.
A save reaches it when the task next makes its request, tasks restart constantly.

`FlankRoundOtherHunters( self, myTbl, data )` is the flank four tasks write the same way: round the other hunters' probable entrance, at 0.7 of the distance to it. Nil with no allies.

There's no `flankFallback`. Flank costs only ever multiply prices, they never refuse an area, [pathoverrides.lua:587-591](lua/entities/terminator_nextbot/pathoverrides.lua#L587-L591).
Meeting in the middle knows reachability whatever the prices, so a flanked build fails only where a plain one would too.
Today's fallback paid for a second build that failed the same way.
What it really caught, no area to flank around, is `buildCosts` handing back nil, or finding no areas, and both build plain.
`plan.flanked` says whether the flank priced anything. Followsound only holds fire on a flank that's real.

`lookAlongPath` is read off the request `PathTo` is handed, every think, not the copy. Tasks pass `not IsSeeEnemy`, it changes between builds.

`PathFollow` from any task but the parent gets `"failed", "otherTasksPlan"`.

**Adopting.**
When the owning task ends, its plan is released.
`TaskComplete` and `TaskFail` both call `endTask`, and that does the releasing, [sv_tasks.lua:321](lua/terminator_sharedbrain/sv_tasks.lua#L321).
Released, a build still going is cancelled, the plan stays.
Unless it failed, then it's dropped. The next task would fail on the spot for something it never tried, and what's really unreachable is remembered apart.
It's readable to allies, and to the next task.
`PathTo` from a task whose goal is within the repath distance of a plan whose owner isn't running any more, `IsTaskActive`, takes it over instead of building.
Not `PathNeedsBuild`, that's a question, it doesn't change anything.
Not `PathBuild` either, that always builds. Flankenemy and stalk restart themselves for a fresh flank each time, adopting would hand them back the old one.
That's today's reuse, a path outlives its task, the next one carries on along it if its goal hasn't moved.
Without it, those task switches are a build each, and with `"standStill"` the bot stops to think at every one.
A plan whose owner is still running is never taken.
The adopted plan keeps the costs it was built with. It takes the new request's tolerance.
The stuck clock carries on, the body hasn't moved.
The old API's stand in parent task is never running, so a legacy plan is always adoptable, same as today.

**One mover at a time.**
Anything else that moves the body takes it from the plan, and gives it back.
`beatUpEnt` closing in, `reallystuck_handler` walking to freedom, a leap till it lands, a trap, no acceleration, `StopMoving`.
And a task's own `GotoPosSimple`, every call pauses the plan for 0.15s, `beatUpEnt`'s lock today.
`PathPause` excuses both stuck clocks, the plan keeps its place.
It's for standing still on purpose too, `StopMoving`, the strider planted for its cannon. Not for a body that's trying to get there and slow about it, that's what the clocks are for.
It can't be ended early, so whoever holds it renews a short one.
`PathIsPaused` says whether it's on, `PathWalk` and the strider's brain both ask it.
The terminator's `PathWalk` doesn't walk while it's paused, something else has the body.
Paused is the one thing both check. If walking stopped for something the clocks didn't know about, a task calling `PathTo` then `GotoPosSimple` the same think would be called stuck, and flag a crossing it never tried.
The strider's limp pauses it too, its body still walks, pausing only says getting nowhere isn't its fault.
That replaces `blockControlPath`, `nextNewPath` used as a lock, and `RejectPathUpdates`.

**The follower never kills the plan to ask for a new one.**
It runs the same request again, the task keeps getting `"moving"`.
Every invalidation in "Repathing by killing the path" becomes that.
Only the task, or `PathStop`, ends a plan.

The follower marks the plan outdated, and builds from one place, the top of `PathFollow`, into a fresh plan swapped in when it's done.
It doesn't ask the task instead. A task asked would pick its goal again, see "Tasks own repathing", a wander would wander somewhere new.
Someone else's build already going, `PathFollow` leaves it be, it'll replace the plan anyway.

**When a new plan's worth it.**
When the goal's moved further than the repath distance, and that depends how far the bot has left to walk.
The follower's `Defaults` hold it, `repathBands`, today's bands, with a straight line between them. It's there to be tuned.
```lua
-- how far the goal has to move before it's worth a new path, by how far is left to walk
-- between two rows it's in between, past either end it's that row's
repathBands = {
    {
        distToGoal = 100,
        repathDist = 1,
    },
    {
        distToGoal = 300,
        repathDist = 90,
    },
    {
        distToGoal = 1000,
        repathDist = 400,
    },
    {
        distToGoal = 5000,
        repathDist = 400,
    },
    {
        distToGoal = 7000,
        repathDist = 3000,
    },
    {
        distToGoal = 12000,
        repathDist = 4000,
    },
},
```
Two rows with the same `repathDist` make a flat stretch, 1000 to 5000 stays at 400, like today.
The numbers are a starting guess, worked out on paper. 100 to 300, 500 to 1000 and most of 5000 to 7000 build more than today.

A local, `repathDistance`, works it out, from the follower's own `distanceToGoal`, [terminator_paths.lua:158](lua/autorun/server/terminator_paths.lua#L158).
That's along the path, like today, not straight to the goal. An enemy one floor up can be a long walk.
`PathNeedsBuild`, adopting, and a failed goal that's moved all use it.
A pathfinder can have its own `repathBands` in its `cfg`. They replace `repathLeast` and `repathShare`.
The strider uses the shared ones, its `routeRepathLeast` goes. Orbiting, about 900 left, that's 356 where it's 400 now. Closer in, and from about 1600 to 5000, it builds more than now.
If it dithers between two ways round, it gets a number its distances are multiplied by, in its `cfg`, not rows of its own.

The build throttle moves into the follower, generic, for anything with a pathfinder: after a build, the next waits for 4× what it cost, 0.1 to 1s, and a build over 0.75s triples the repath distances, `term_ExpensivePath`.
A task that starts inside that wait can't build yet. `PathTo` says `"moving", "waitingToBuild"`, not `"failed", "otherTasksPlan"`, and the old plan's walked meanwhile if its owner's ended.
A build that's wanted and has to wait always says `"moving", "waitingToBuild"`, whatever the old plan would've said. A failed one, or one we're at the end of, only knows about the old goal, and a task that just picked a new one would drop it, every think.
`PathBuild` doesn't wait. `SetupPathShell` never did, only `primaryPathInvalidOrOutdated` looked at `nextNewPath`.
That's today, `CanDoNewPath` says no, [pathoverrides.lua:2568](lua/entities/terminator_nextbot/pathoverrides.lua#L2568), and the new task carries on along the old path. Task switches right after a build are common, a chase losing its enemy.
Today that new task also couldn't build, read no path as failing, and gave up. `givenItAChance` in tasks waits a moment before believing a failure for that. With `"waitingToBuild"` it goes.

**Failing is the plan's to remember.** Tasks set `data.Unreachable` on a failed build and give up on it next think. It never clears, so one failure ends the task for good, even after the goal's moved somewhere reachable.
It's set for things that don't mean unreachable too, the `areaIsReachable` checks before building, a fail in the air, a path the follower killed.
A failed plan stays failed for that goal till its cooldown, and a goal that moves builds again. So a task reads this think's `status == "failed"`, and decides then. `data.Unreachable` goes.
Intercept and the like hold `pos` still until their own condition says move it.

A failed plan waits out its cooldown for that goal only. A goal that's moved past the repath distance, somewhere `SameGoal` says is a different place, builds as soon as the throttle lets it, a player stepping off a roof we can't reach.
Up close the repath distance is 1 unit. On its own, a player shuffling about on that roof would be a failed build every time the throttle's up.
Today the built follower waits regardless, [terminator_paths.lua:634](lua/autorun/server/terminator_paths.lua#L634). Step 4.

Fail reasons:

- `"unreachable"`, one side ran out, what it reached is remembered, `OnPathFail` ran.
- `"knownUnreachable"`, already remembered as unreachable, didn't build. Today's `"blocked4"`, `OnPathFail` doesn't run.
- `"offnav"`, we have no last area, the goal has no area, or we got to the end and the goal's still off it, see A goal off the navmesh. Stood on a prop isn't it, our last area still builds.
- `"stuck"`, the unstucker gave up, or we're the island, see Meeting in the middle
- `"otherTasksPlan"`
- `"noPlan"`, `PathFollow` with no plan at all. `PathTo` never gets it.

Three things a build can end with never reach the task, none says anything about the goal:
- `"cancelled"`, something else stopped the build. Whoever did is the one following now.
- `"changed"`, the navmesh changed under the build. The follower builds again next think, the task keeps getting `"moving"`.
- `"midair"`, it failed while we were in the air, nothing's remembered. The follower builds again on landing. Today that fail made seven tasks give up and perch.

`Build` says the reason, and how long until it's worth trying again.
`"offnav"` says little about the goal, it waits less than `"unreachable"`.

A plan that only got close says so, `plan.path.status` is `"found"` or `"partial"`.

**Partial plans.** Built already, in `terminator_paths.lua`, the strider uses all of it. Keep it through step 4.
- A partial plan ends where the pathfinder's knowledge does. `Grown( ent, plan )` says there's more to know past there, and it builds again.
- A pathfinder without `Grown` builds again halfway along, `partialAgainShare`. The navmesh knows everything already, so the terminators' has no `Grown`, and doesn't want the halfway build either. The same areas give the same answer, a search a horde can't afford. Its `cfg` sets `partialAgainShare = 0`.
- `Changed` is asked first. A new partial plan's only taken if it ends nearer the goal, and that kept bots on a route that had changed under them.
- `partialWait`, on the request. A partial plan that ends further from the goal than we are, `PathFollow` says `"moving", "waiting"`, and the body stands. Without it, nothing waits.
  One wait, however many plans it goes through and wherever the goal moves. A chase moves its goal every few seconds, starting over each time it stood there forever.
  It's over once a plan goes the right way, another task's plan takes over, or the plan's let go of.
  Release clears it today. Once Release keeps the plan, adopting carries the wait on, and a plan dropped or replaced by another task's build clears it.
- `PathWalk` doesn't walk while it's `"waiting"`, the stuck clocks start over, same as a pause.

**Arriving ends the plan.** Today `ControlPath` throws the path away on arrival, [pathoverrides.lua:2535-2538](lua/entities/terminator_nextbot/pathoverrides.lua#L2535-L2538).
A plan left after arriving reads as still going somewhere. Anger counts a long path with no enemy, [motionoverrides.lua:681](lua/entities/terminator_nextbot/motionoverrides.lua#L681), allies flank round its halfway point, `interceptIfWeCan` reads its end.

While unstucking, `PathFollow` says `"moving"`, and `plan.unstucking` is set.
A `PathBuild` from the parent task then replaces the request we go back to, it doesn't build over the top.
That's what `"blocked3"` was for. Without it a chase, moving its goal every think, would cancel every back off.
A task switch ends the unstuck, unless the next task adopts the plan. The unstuck count is per bot and flags are shared, so giving up and going round still work.

**Tasks that don't path.** A task that stands, or drives itself, `PathStop`s when it starts, camp, watch, placeweapon, both backthehellups. Today their `OnStart` invalidates.
A task that paths straight after drops its `OnStart` `InvalidatePath`, it builds or adopts on its own.

**Readers.** On every plan, ally or ours, nil with no plan:
`PathLength`, `PathDistanceToGoal`, `PathEndPos`, `PathHalfwayPos`, `PathPointAhead( dist )`, `PathGoalPos`, the plan's `request.pos`, `PathIsUnstucking`.
`HasPath`, a plan that isn't failed, or the first one still being built, for code without this think's `PathTo` to read, the priority coroutine, an ally. A failed plan is still a plan, the other readers can't say it.
And `PathSecondsBuilding`, seconds into a build, trancebreaking reads it, and `PathThrottleSecondsLeft`, seconds left on the build throttle, `movement_handler`, `movement_biginertia` and [weapons.lua:1336](lua/entities/terminator_nextbot/weapons.lua#L1336) read it.
`plan.expensive`, `plan.flanked` and `plan.buildStartedAt` on the plan.
A task that checks each new plan once, the csoldiers' killzone check, keeps the `buildStartedAt` it last checked. Its own builds, the follower's rebuilds and adopting all show as a different time.


### 2. The plan

```lua
plan.path = {           -- what the pathfinder's Build handed back
    status = "found",   -- found, partial, pending, none, cancelled
    points = {},        -- where to walk, points[1] where it started
    segKeys = {},       -- [i] the crossing into points[i], what a flag goes on
    segTypes = {},      -- [i] how the crossing into points[i] is crossed, nil is ground
    -- anything else is the pathfinder's own, the navmesh's areas, portals, ladders, takeoffs and landings
}
plan.headingIndex = i   -- the point it's heading for, kept by the follower
plan.passedIndex = i    -- the last point it passed, the crossing it's on is passedIndex + 1, built
plan.segData = {}       -- [i] anything the following code remembers about crossing i, see Segment data
plan.expensive = true   -- the build took over 0.75s, today's term_ExpensivePath
plan.flanked = true     -- the request's flank priced at least one area, see The request
plan.buildStartedAt = SysTime() -- when its build started, SysTime because NavAreasChangedSince wants it
```

**Heading for isn't on.**
Looking ahead moves `headingIndex` to the furthest point it can head straight for, [terminator_paths.lua:594](lua/autorun/server/terminator_paths.lua#L594), several crossings past the one it's on.
So the crossing it's failing is `passedIndex + 1`, not `headingIndex`. That's what gets flagged, what segment data counts from, and where the `type` phases start.
Backing off starts from `passedIndex` too, and `Changed` looks ahead from there. From `headingIndex`, backing off walked forward.
It's whichever leg we're nearest, of the ones from the last we passed up to `headingIndex`, `movePassedOn`, [terminator_paths.lua:417](lua/autorun/server/terminator_paths.lua#L417). No areas needed, so every pathfinder gets it.
A look never reaches past where the plan turns away, so there's no doubling back for the nearest leg to get wrong.
A crossing that isn't ground holds it until its phase has landed.

**Segment data.**
Every crossing gets a table any part of the following code can put things in, `plan.segData[i]`.
It's for what only matters for this crossing, or a couple ahead, and it goes with the plan. A new plan starts empty, on purpose.

```lua
-- crouch for this crossing and the next, the area ahead is a crouch area
myTbl.PathSegData( self, myTbl, 0 ).crouch = true
myTbl.PathSegData( self, myTbl, 1 ).crouch = true

-- ShouldCrouch, any crossing from this one to one ahead says so
if myTbl.PathSegValueAhead( self, myTbl, "crouch", 1 ) then return true end
```

- `PathSegData( self, myTbl, segsAhead )`, crossing `passedIndex + 1 + segsAhead`'s table, made the first time it's asked for.
- `PathSegValueAhead( self, myTbl, key, segsAhead )`, the first `key` set from the crossing we're on to `segsAhead` further on. Never makes a table, `ShouldCrouch` calls it every motion loop.
- Generic, in `terminator_paths.lua`. The strider gets it without wiring.
- Name keys after what wrote them, `detour`, `gap`, same as fields on self today.

It's today's `segData`, [motionoverrides.lua:2314-2319](lua/entities/terminator_nextbot/motionoverrides.lua#L2314-L2319), one table for the current segment, remade when its position changes. Now there's one per crossing, and nothing has to notice the change.

What moves into it, from fields on self:
- the gap checks, `reallyJustAGap`, `realGapJump`, their takeoffs and landings. "This crossing against the next" reads the next one's ahead of time.
- `dropIsReallyJustAGap`, which runs every tick today, [motionoverrides.lua:2035](lua/entities/terminator_nextbot/motionoverrides.lua#L2035). Once per crossing like the others. Inferred, check it doesn't depend on where we stand.
- `beenCloseToTheBottomOfTheJump`. `oldWasClosePathSegment`, only there to notice the segment changed, goes, [motionoverrides.lua:2760-2764](lua/entities/terminator_nextbot/motionoverrides.lua#L2760-L2764).
- the obstacle avoid, `m_PathObstacleGoal`, `AvoidPos`, `AvoidTarget`, `AvoidTimeout`, `Rebuild`, cleared in four places, [motionoverrides.lua:1899](lua/entities/terminator_nextbot/motionoverrides.lua#L1899), [1955](lua/entities/terminator_nextbot/motionoverrides.lua#L1955), [2387](lua/entities/terminator_nextbot/motionoverrides.lua#L2387), [pathoverrides.lua:49-53](lua/entities/terminator_nextbot/pathoverrides.lua#L49-L53). `m_PathObstacleGoal` only noticed we got past the segment. What's left is `detour = { pos, target, giveUpAt }`, the detour waypoint. `Rebuild` is `PathStartUnstucking` now.
- the hole detour's `cameFrom`, already in `segData`. `term_LastPathGoal` goes, the previous point is `points[passedIndex]`.
- `wasADropTypeInterpretedAsAGap`, on the drop's crossing, the fake dropdown check reads it there.
- `term_GapJumpLanding`, the crossing's landing. `OnLandOnGround` stops clearing it, [motionoverrides.lua:3774](lua/entities/terminator_nextbot/motionoverrides.lua#L3774).
- `m_PathJump`.
- `overrideCrouch = CurTime() + 0.25` toward a crouch area, [motionoverrides.lua:2557](lua/entities/terminator_nextbot/motionoverrides.lua#L2557), [2627](lua/entities/terminator_nextbot/motionoverrides.lua#L2627). `crouch` on this crossing and the next, no timer guessing how long a vent is.
- the `type` phases' state, and what was tried on a crossing, feeling round, a bash. `PathStartUnstucking` reads it off the crossing it flags.

What stays on self:
- what's read outside the following code, `isInTheMiddleOfJump`, `term_LastApproachPos`, `terminator_FellOffPath`, `term_LookAtPathGoal`
- what `GotoPosSimple` shares, the jump's memory, `jumpBlockClearPos`, `wasDoingJumpOverSmallObstacle`, `moveAlongPathJumpingHeight`, `nextPathJump`, `WasSetposCrouchJump`
- `overrideCrouch` for everything else that writes it, damage, weapons, the vent jump, the csoldiers

`type` is the engine's segment `type`, the same numbers, the base already reads them.
0 ground, 1 falling down, 2 climbing or jumping up, 3 a gap, 4 a ladder up, 5 a ladder down.
And 6, swim, ours, see Swimming.
The follower only knows nil and 0 from the rest. It never looks past anything else, and backing off stops there.
The strider sends no `segTypes`, every crossing's ground to it.

The navmesh's points sit where the pulled string crosses each portal, one per crossing.
So `segKeys` and `segTypes` line up with them, and following them traces the string.
A crossing that isn't ground splits the string, so the 2D funnel never pulls across a height change.

A* records how it got to each area, the ladder and the `type` included, so nothing has to find them again.
That's also what gets bots onto a ladder between two areas you can walk between too. Today they never take it, see Found while planning.
`PathWalk` goes the way A* picked, it never works out again whether a crossing's the walk or the ladder.

`type` comes from the cost generator. It already sorts every crossing to price it: a ladder, [pathoverrides.lua:572](lua/entities/terminator_nextbot/pathoverrides.lua#L572), a climb from step height, refused at jump height, [708-735](lua/entities/terminator_nextbot/pathoverrides.lua#L708-L735), a drop from step height down, [736-757](lua/entities/terminator_nextbot/pathoverrides.lua#L736-L757), water deep enough to swim.
So it returns `cost, type`, and A* keeps the type beside the ladder. One set of thresholds, the price and the type can't disagree whether something's a step or a climb.
One more return value a call, one more field per opened area. Inferred nothing, step 3 checks.
What's left for the build is a gap, the two areas don't touch.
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
- **Anger**, no enemy and a path over 1000, [motionoverrides.lua:681](lua/entities/terminator_nextbot/motionoverrides.lua#L681). True lengths, more paths count, bots get angry more.
- **Csoldier killzones**, [shared.lua:545-564](lua/entities/terminator_nextbot_csoldier/shared.lua#L545-L564). Today the start of a long path is never checked. Whole, they see more killzones and hold back more. It reads the plan's area list, not a fresh one per call.
- **Halfway**, `GetPathHalfwayPoint`, squad flanking. The real middle, further from the goal, so flanks bend round a different spot.
- **Glee's wrong nav group check**, over 500 long. True lengths, only keeps hunters more often.
- **`ShouldRun`**, over 75 or 200. Barely changes.

A new plan replaces the old one when it's ready, not when the build starts.

The navmesh can change under a plan, the area patcher and the following patcher both edit it live.
The plan remembers when it was built. When `NavAreasChangedSince` says areas changed, the pathfinder's `Changed` checks the areas ahead within a range, and it runs the same request again if one's gone.
Only within that range. Both patchers edit all the time, and a whole long plan checked every time is a scan per edit per bot, and a rebuild for an area 5000 units off we may never reach.
One gone further on is caught as it comes into range, by then the patchers have usually settled.


### The navmesh pathfinder

One table, refilled in place on save, the way `routePathfinder.New` does it, so spawned bots keep theirs.
One for every terminator. What differs between classes, their hull, how far they look ahead, is read off the bot.

- **`Build`**: Building a path, step by step, in the same order, with these differences.
  - No area under the goal is `"offnav"`, not `"knownUnreachable"`.
  - `"blocked2"` and `"blocked3"` go, the request's always a vector, and unstucking takes the request instead, see Unstucking.
  - Build step 6, the orphan check, build step 19's counters and build step 22's flood all go. A* meets in the middle instead, see below, and that tells it which side's the island.
  - Build step 7's fields are the plan's, the request's `pos` and where it started. The shims answer `GetPathPos` from it.
  - Build step 8 goes, the old plan stays until the new one's ready.
  - Build step 9's costs go on `locoData` from the request's `buildCosts`, never on self. The bot's own, hazards, damage, `AdditionalAvoidAreas`, still get added for it.
    It sets `plan.flanked` when the flank priced at least one area. `navmesh.Find` on an odd map shape can find none.
  - Build steps 10 and 11 go with the engine path.
  - A* takes the follower's `stillWanted` in place of `term_cancelPathGen`.
  - Fodder's `"fail3"` stays, a classmate remembering the goal stops both sides.
  - Blocked areas, see Locked doors below. `:Compute` used to refuse them for us.
  - An area removed mid build is `"changed"`, it says nothing about the goal, nothing's remembered.
  - In the air, it still builds, today does. It remembers nothing and never says we're the island, our area lags behind us while we fly.
  - `"softfail3"`, a goal more than 25 units off its area, goes. What's remembered is exact now, the area it snapped to really can't be got to.
  - Build step 17's corridor sharing stays, the corridor's what A* found, `:Compute` was only after it. Its 256 segment cap goes, a plan has as many points as its path crosses.
    The corridor becomes one table, `corridorExpireTimes[area] = expires`, the cost generator reads `( corridorExpireTimes[toArea] or 0 ) > now`. No sweep timer, no hooks. The same shape as flags and remembered unreachable.
  - The cost generator returns `cost, type`, see 2. The plan.
  - Then the route, portals and string pulling moved out of `simplepaths.lua`, `points`, `segKeys`, `segTypes`.
  - Build step 18's throttle moves into the follower.
  - `OnFinishBuildingPath` and `OnPathFail` fire from the same places, for other people's bots.
- **`CanWalkLineTo`**: `ENT:CanWalkLineTo`, a navmesh raycast, no traces.
- **`CanSeePoint`**: none. The string's already pulled round the corners.
- **`LegSpeed`**: the bot's `MoveSpeed`. Without one a look marches to the end of a straight plan, and every corner it marches checks all the ones before it. 250 portals in a line is about 33,000 checks a look, 5 looks a second. With it, a look stops 3 seconds ahead, `aheadSeconds`.
- **`cfg.mostOffPath`**: 25, under the 30 the string sits in from the walls. The string already cuts every corner it can, a look only skips the portals along a straight. The strider's 100 would cut into walls.
- **`cfg.reachedWithin`**: 25. The default 100 turns for the next point before we're through a door. A guess, step 5 tunes it.
- **`Changed`**: `NavAreasChangedSince( plan.buildStartedAt )`, then the areas within its range still there.
- **`Grown`**: none, the navmesh is all there from the start. `cfg.partialAgainShare` is 0, see Partial plans.
- **`SameGoal`**: the same nearest area.
- **`ReachedPoint`**: 2D distance, and on the same floor. A short ladder or drop isn't reached from the other end of it.
- **`ReachedGoal`**: 3D distance within the bot's tolerance, as today. The one check, in place of `PathTo`'s, the follower's, `ControlPath`'s and `MoveAlongPath`'s, [motionoverrides.lua:2774](lua/entities/terminator_nextbot/motionoverrides.lua#L2774).
- **`Tolerance`**: see Tolerance below.
- **`OnPathStuck`**: the bash, `ReallyAnger( 10 )`. Giving up, `overrideVeryStuck`.
  Nothing on a failed plan. The follower calls it there too, for the strider. A bot stood watching someone on a roof would rage and bash every 10s.
- **`flags`**: the one store every bot shares, see Stuck.

**Range ahead** is one number, `aheadSeconds` at the bot's `MoveSpeed`, 3 seconds. How far a look goes, how far `Changed` checks, how far `PathWalk` reads crossings.

`Paths.Attach( ENT )` as `pathcreation.lua` loads, `Paths.Init` in `ENT:Initialize` beside `Tasks.Init`, [shared.lua:2042](lua/entities/terminator_nextbot/shared.lua#L2042).
Bots already out when it's saved get `Init` as the file loads. Not on their first follow, `GotoPosSimple` pauses the plan, and that can come first.

**Tolerance.** How close counts as arrived, worked out by the pathfinder from the bot's hull, `cfg.tolerance` plus its half width over 16. A normal body gets 50.
Today every class sets `PathGoalToleranceFinal`, 25 on the base, 50 on most, 75 and 175 on the big headcrabs, 35 on supercop. The big ones are their size.
`PathGoalToleranceFinal` stays as an override only, nil by default. Supercop keeps 35. The big headcrabs keep theirs if the hull rule doesn't land near them, step 2 compares.
Every other class's line goes, the example bot's too. Only the pathfinder reads it.
The follower's generic `Tolerance( ent )` hook is optional, the strider keeps `cfg.tolerance`.
A task's own need, getweapon's pickup range, still goes on the request.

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
So at the end of a found plan short of the goal, `PathFollow` says `"failed", "offnav"`, the task drives itself the rest of the way, an angry bot jumps up at them.
Today's tasks patch it themselves, "path short and end near" checks at [shared.lua:6226](lua/entities/terminator_nextbot/shared.lua#L6226), [6315](lua/entities/terminator_nextbot/shared.lua#L6315) and [6455](lua/entities/terminator_nextbot/shared.lua#L6455).


### Meeting in the middle

**Navmesh regions, below, may make this unnecessary, see Open questions.**

A* searches from both ends at once.
Forward from us, over the connections out of each area, the way it does today.
Backward from the goal, over the connections into each area.
Each turn the side with the smaller open list goes.
Both price a crossing the way we'd walk it, the cost generator takes `( toArea, fromArea )`, so a step back from X to the area before it, Y, is priced as walking Y into X. Flanks, heat and flags all count.
When an area's been reached by both, the path is the forward chain to it and the backward chain on from it.

**Reached, not closed.** Today's A* closes the areas it refuses too, so it never tries them again, [pathoverrides.lua:1720-1724](lua/entities/terminator_nextbot/pathoverrides.lua#L1720-L1724).
A refused area was never got to. So meetings, and everything below that's remembered, only count areas a side reached and expanded, never ones it closed by refusing.

Why: A* explores everything that looks cheaper than the way there.
Our estimate is the grid walk to the goal, and costs multiplied ×5 to ×50 by flanks, heat and avoid areas make it a bad guess.
So A* blobs out round us before it commits. Two blobs half the size cover about half the ground.
Flanking builds guess worst, so they gain most. Inferred until step 3.

**How many paths it compares.**
The navmesh pathfinder's `cfg`, beside `mostBuildSeconds`, `mostPathsCompared = 1000` and `fodderMostPathsCompared = 25`. It picks by the bot's `IsFodder`, no class sets anything.
After the first meeting, every expansion that touches an area the other side reached is another. The search keeps the cheapest way so far, and stops at the first of:
- that many paths, a meeting each
- neither side can beat what it found, by the same estimate A* uses
- `mostBuildSeconds`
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
  Small is the orphan check's size today, less floor than 0.15 × 700², [shared.lua:507](lua/entities/terminator_nextbot/shared.lua#L507).
- A side that touched a blocked area, a bot without fists, remembers nothing, and we're never the island. Doors open again.
- Same for a transient area its floor traces said wasn't there. They come back.
  Touched, not refused. The cost generator refuses a crossing for the area it's going into, [pathoverrides.lua:612](lua/entities/terminator_nextbot/pathoverrides.lua#L612), [659](lua/entities/terminator_nextbot/pathoverrides.lua#L659). Going backward that's the area being expanded, so the backward side reaches a blocked area, then refuses everything into it.
  The other refusals are for good, for this bot: too narrow, a climb over its jump height, a ladder it can't use. Fodder share memory by class, they're the same bot.
- In the air, nothing's remembered and we're never the island, see `Build` above.
- Thinking too long, see below, nothing's remembered.

**Thinking too long.**
A build still going after `mostBuildSeconds` hands back what it has.
Met already, still looking for better, it takes the best meeting so far.
Not met, a partial path to the forward side's reached area nearest the goal. We walk toward it, and build again from there.
That's today's partial path, without the iteration count.
Seconds, not iterations, because the wait is what matters. Under load every bot gets 2 or 3 path yields a tick, [terminator_aicore.lua:72-81](lua/autorun/server/terminator_aicore.lua#L72-L81), so the same search can take a moment or a long while.

**`MaxPathingIterations` stays, on every bot, at the numbers they have.** It's the backstop for whatever nobody saw coming, a strange map, broken regions, a cost that sends A* everywhere.
Hitting it ends the build like `mostBuildSeconds` does, a partial path to the nearest it got, nothing remembered. Searching from both ends, both sides count toward the one cap.
The two catch different things. Seconds are how long the bot stands there, iterations are how much work it can ever cost.

A failure costs about twice the smaller side. Today it's the whole of our side.

**Remembered unreachable** keeps when each area stops being unreachable, not a `timer.Simple( 60 )` each. A flood today starts hundreds.
Only `areaIsReachable` reads the table then. Stalking, [shared.lua:5482](lua/entities/terminator_nextbot/shared.lua#L5482), and placing, [7748](lua/entities/terminator_nextbot/shared.lua#L7748), look in it themselves today, for anything there at all. A time that's passed is still something, they'd never go there again.
Still per bot, and per class for fodder. Unreachable is from where we stand, a bot on the roof can get to the roof.

`AreaIsOrphan` and `FloodMarkAsUnreachable` go to `deprecatedhelpers.lua` as they are, names kept.
Nothing we own calls either once step 6 is done. Apart from the build, `AreaIsOrphan`'s three callers all ask whether we're the island:
the failure counters, [pathoverrides.lua:2002](lua/entities/terminator_nextbot/pathoverrides.lua#L2002), which go, and `movement_biginertia` after a failed path, [shared.lua:7255](lua/entities/terminator_nextbot/shared.lua#L7255), which reads `"failed", "stuck"` on `PathTo`, the build already set `overrideVeryStuck`.
And the homeless, [server.lua:1953](../homeless_nextbot/lua/entities/terminator_nextbot_homeless/server.lua#L1953), it teleports to an overlook, it reads `"failed", "stuck"` too.
No backward-only search mode to write.

**`terminator_Extras.Astar`** keeps its name, arguments, returns, and the iteration cap its `myTbl` hands it. Bots aren't its only callers.
`SimplePathTo`, and Glee's sixth sense, [sh_sixthsense.lua:787](../hunters_glee_strider/lua/glee_shopitems/sh_sixthsense.lua#L787), bring their own costs and cap. The sixth sense draws the partial path it gets when the cap runs out.
A cap ends it with a partial path to the nearest it got, like today. Their costs hand back no `type`, that's nil, ground.

What it costs:
- Two heaps, two sets of tables, and a check per expansion whether the other side closed it. In the hottest loop we have.
- A horde chasing one player each search back from the same goal. The costs are per bot, heat, hazards, anger, so the trees can't be shared. Corridor sharing still cheapens both sides.
- Bidirectional A* can expand as much as one way, when the sides pass each other before meeting. Step 3 measures it, expansions per build against the path's length, flanking and plain apart.


### Regions of any kind

One system splits the map into regions, `terminator_Extras.regions`. Anything that finds its way around can sit on it.
It started as the strider's routes, and only knew footholds. That was the mistake, what a region's made of shouldn't be in there at all.

It knows three things:
- **A chunk**, a cube of the map, built again on its own.
- **A region**, somewhere inside one chunk that you can get all over.
- **A crossing**, a way from one region into another. It can be one way.

It does the build queue, waiting for changes to settle, the time a tick, the search, and the debug drawing. Most of that's lifted out of [sv_routes.lua](lua/terminator_bigvehicle/sv_routes.lua#L727) as it is, it's weeks of fixes.

A kind says how to find a chunk's regions, which region somewhere's in, and when somewhere changed.
Whoever's searching prices the crossings. So jump heights, ladders and slopes never get in there.
A new kind is one file that registers itself. There's no list of them, and nothing shared changes for one.

Who's on it for now:

| Kind | Made of |
|---|---|
| The strider | Surface points, any way up. `routes.Route` and `routes.Flood` stay the same to call. |
| The navmesh | Navareas, below. Terminators path on the navmesh with their own A*, never on routes. They only ask the regions how far the goal is, and whether there's a way at all. |
| Cars, when there's one to drive | Surface points that are flat enough. They can share the strider's grid, with a `spotOk` and `moveOk` of their own. How tight one turns is up to whoever's driving. |

**Surface points** are what footholds get called. Each is a point on a surface, and which way it faces. Legs, wheels, and guessing where someone went indoors all read them.
A foothold is still what the strider's foot is planted on.

What only worked for footholds:
- Building stopped once nobody asked for footholds. Each kind has its own "is anyone using this".
- Every kind built wherever footholds landed. One strider would build the cars' regions too.
- Crossings only went through a cube's six faces. A ladder or a big navarea can skip past those.
- A crossing with no way back read as "not built yet".
- Extra costs were per chunk. Crowding needs them per region. The strider keeps its own per chunk.
- `BuildShare` only counted big vehicles' thinking, it has to count the terminators' too.


### Navmesh regions

Not built. Numbers here are from a copy of the search in Python on real navmeshes, unless they say otherwise.

A region is a patch of navmesh you can walk all over, both ways, without a jump, a drop or a ladder, inside one 700 unit cube.
They're a trick that speeds up 99% of paths. The rest get today's search, and `MaxPathingIterations` bounds it.
They're a kind of their own on the system above.

**Before A\*, walk the regions.** From the goal back toward us, crossing to crossing, until it gets to our region.
It never does, there's no way, and the build fails there, A* doesn't start.
It does, and now every region it passed knows how far the goal really is, walls and all. That's A*'s estimate, in place of a straight grid walk. A region it hasn't got to yet, it walks on until it has.
What's extra to walk through, a flank, heat, places we got hurt, is averaged into its region for that build.

**One set for every bot.** A crossing keeps how high it climbs, how far it drops, or that it's a ladder, and the walk skips what the bot can't do.
Two regions can be joined more than one way, so the lowest climb, the smallest drop, the shortest walk and the shortest ladder are each kept.
1010 checks at jump heights of 20, 80, 245 and 1000, off one set. It never got one wrong, either way, but that's five maps, with no doors and nothing being patched.
The price of a climb or drop is worked out in the cost generator today, [pathoverrides.lua:704-767](lua/entities/terminator_nextbot/pathoverrides.lua#L704-L767). That part becomes a function both call, not a copy.

**"Maybe" isn't yes.** Locked doors, transient areas and gaps too narrow for a big bot are maybes, A* finds those out.

**When they can't help, it searches like today.** An area with no region, a cube still waiting to be built, `term_navregions 0`. A region the walk never got to uses the grid estimate.
A "no" is remembered for 60s, like today's. The try after that goes without regions, so a wrong one costs a minute, not forever.

| Map | Areas searched, plain, today | regions | Flank, today | regions | Crossings walked, plain / flank |
|---|---|---|---|---|---|
| gm_headlong, 3613 areas | 288 | 84 | 1068 | 354 | 127 / 305 |
| frankenberg, 6643 | 134 | 49 | 884 | 555 | 453 / 934 |
| gm_bigcity_improved_lite, 8933 | 1170 | 655 | 1775 | 674 | 1330 / 1862 |
| rp_southside, 14001 | 767 | 82 | 5045 | 916 | 1403 / 3169 |
| gm_novenka_improved, 18616 | 11132 | 69 | 8583 | 330 | 2403 / 3276 |

Averages, 40 random paths a map. A few bad paths make most of gm_bigcity's.
A crossing is 1.2us, timed in GMod's own Lua on rp_southside. 1.4ms for the average path there, 14ms for the longest, the whole map.
Plain paths come out as good as today's, 4 to 9% over the cheapest, today's are 1 to 8%. Flanks are worse, 6 to 17%, today's are 0 to 4%.

**What's remembered is the goal's region,** not an area at a time. Per bot, per class for fodder, for 60s. `areaIsReachable` asks for the area's region first. It replaces build step 22's flood, and its timer an area.
Only that one region. Everything the walk reached is cut off from us too, but if the walk's wrong that could be the whole map.
Being the island ourselves waits for 5 failed builds in a row, like today. Then a walk out from us, under 0.15 × 700² of floor and we are.

**Every bot gets them,** the zambie torsos too. Their 500 stays, a better estimate just takes it further.
`SimplePathTo` and Glee's sixth sense bring their own costs to `Astar`, they stay as they are, no regions.

**When the navmesh changes.** The cubes that changed are built again, and the crossings into them.
[terminator_navchanges.lua](lua/autorun/server/terminator_navchanges.lua) wraps what edits the navmesh, but only remembers when. It needs to remember where.
It misses ladders altogether, `CreateNavLadder` and removing one. The neighbour cache has that hole today, it hides behind its 60 seconds.
The regions' builder does it, in the background, bots never build. A cube's new regions go in all at once, so nobody reads half of one.
Patchers edit in bursts, so a cube waits till it's stopped changing.
A walk that's already going keeps the old ones, they're only its estimate by then.
While a cube's waiting, or `IsLivePatching`, or `nav_edit`'s on, a "no" isn't believed, and A* runs. The flood today doesn't trust failures mid patch either, [pathoverrides.lua:780](lua/entities/terminator_nextbot/pathoverrides.lua#L780).

**Building the lot.** Once the first bot's out. An area's neighbours can cost hundreds of us on a big map, so a big one is seconds of work, spread over many ticks. Not measured.
Until it's done, paths search like today. Kept over autorefresh, dropped when the last bot goes.

`lua/terminator_regions/sv_regions.lua` is the system, `sv_navregions.lua` beside it is this kind. Loaded before the routes, they sit on it.
The area patcher's "regions" are boxes waiting to be patched, nothing to do with these.

**What else does this job:**

| What | What happens to it |
|---|---|
| `AreaIsOrphan`, [shared.lua:414](lua/entities/terminator_nextbot/shared.lua#L414) | The walk answers it. Goes to `deprecatedhelpers.lua` as planned. |
| `FloodMarkAsUnreachable`, `unreachableAreas` | Remembered regions. |
| Corridor sharing | Stays. It makes ground cheaper, it doesn't say how far things are. |
| The strider's routes | On the same system, a different kind. |
| Glee's navmesh groups, `GetConnectedNavAreaGroups` | Stay. They ask where people can spawn, not where a bot can get, and climbs up to 50 and ladders count. Could be made of regions one day. |


### Crowded regions

A small weight, so of two ways that are about as good, a bot takes the one with less in it. That one probably goes better.
A pile of props, a parked car, a massive battle of npcs, it's all stuff to get stuck on.
It's not for keeping bots out of anywhere. A way through that's clearly shorter still wins.

One number per region, `region.crowding`, 0 to 1. Not on navareas and not heat, those are too small and granular.

**Counting.** While there's bots, a slow pass over every solid entity, a few a tick, the whole lot about every 5 seconds. Fresh totals, swapped in at the end.
- With a physics object, all of its volume. `GetVolume` is nil for generated boxes and spheres, those go by the physics object's own bounds.
- Without one, half the volume of its bounding box.

It goes to the region of the navarea under its middle. Nothing under it, it doesn't count. Things that haven't moved keep the one they had.
Props, npcs, players, bots, vehicles, what the map came with, all of it. `IsSolid` leaves out triggers and held weapons, and the world's skipped.
A bot counts itself, every way it could go starts there, so it changes nothing. A horde counts too, so it spreads out a little.

**How full is full.** The volume, over the region's floor times 72, a body's height.
What people build is hollow, thin plates round a 500 unit square only fill about 5% of a full sized region. So 10% counts as full, `fullyCrowded = 0.1`.
20 people sized npcs in a full sized region is about 40% of the way there, 20% if they've got no physics object. Both worked out by hand, it only has to be roughly right.
Tiny regions count as at least 350 by 350, or one crate in a doorway fills it.

**What reads it.** The cost generator, one lookup, the same extra for every area in there. And the walk over the regions, so the estimate agrees with it.

`ENT.CrowdedRegionCost = 1`, a full region costs twice as much, half full one and a half times. 0 ignores it. It's all a bot sets, and only to change it.
That's less than a step up costs, 3 times. It never refuses anywhere, and a count that's wrong only makes for a slightly worse path.

A regions debug drawing shows the regions, their crossings, and how crowded each one is.
It's only the navmesh's regions that count it. Frozen props are ground to the strider.


### 3. The follower

**Two ways a terminator moves, and they stay two.**

`GotoPosSimple` is a point the bot lazily walks toward, [motionoverrides.lua:2954-3179](lua/entities/terminator_nextbot/motionoverrides.lua#L2954-L3179).
It's for when there's no path, and for props, where there's no navmesh. A player stood on a prop is reached with it.
Its guesses are about the point: jump straight up at it while angry, leap at it when it can't go straight there, look at what's in front when moving slow.
It doesn't change. Same signature, same behaviour, every caller untouched. It gains one line, `PathPause( 0.15 )`, see PathWalk.

`MoveAlongPath` is a path, with things further along it the bot has to think about now.
The gap checks weigh this crossing against the next, a drop that's really a gap against the one after it.
Feeling round a blocker aims past it, at the point after, [motionoverrides.lua:2560](lua/entities/terminator_nextbot/motionoverrides.lua#L2560).
Crouching reads the next area. No jumping on stairs depends on whether the next area's flat. Run or walk reads the curvature 400 units ahead.
`GotoPosSimple` sees one point, it can't do any of that.

Both move the bot toward a point in the end, so the last step is shared.
The helpers, `GetJumpBlockState`, `PosThatWillBringUsTowards`, `JumpToPos`, `MoveOffGroundTowardsVisible`.
And three small pieces both do the same way today. They stay in `motionoverrides.lua`, as methods, `pathfollowing.lua` calls them too:
- approach a point, `loco:Approach` and `term_LastApproachPos`. `ShouldCrouch` reads it too, a large bot crouches when it can't stand toward it, [motionoverrides.lua:880-896](lua/entities/terminator_nextbot/motionoverrides.lua#L880-L896). That's how path walking gets the large bot crouch, so `PathWalk` always sets it.
- jump, at a height the caller picked, remembering what it was clearing and how high, `jumpBlockClearPos`, `moveAlongPathJumpingHeight`
- steer in the air or swimming, at candidates the caller lists, through `MoveOffGroundTowardsVisible`
  The setpos crouch jump for vents lives in there, [motionoverrides.lua:1815-1825](lua/entities/terminator_nextbot/motionoverrides.lua#L1815-L1825). It fires when the caller hands it a crouch area as where it's going, and it can see one of the near candidates.
  `GotoPosSimple` never hands it an area, so only path walking gets vents. `PathWalk` hands it the next area, like `MoveAlongPath` does, and clears `WasSetposCrouchJump` back on the ground, like [motionoverrides.lua:2699](lua/entities/terminator_nextbot/motionoverrides.lua#L2699).

Crouching isn't a crossing to run a phase for. `ShouldCrouch` crouches for whatever moves the bot, a crouch area under us, not fitting at `term_LastApproachPos`, a large bot that can't stand toward it, [motionoverrides.lua:840-909](lua/entities/terminator_nextbot/motionoverrides.lua#L840-L909).

A jump's memory is shared on purpose. A bot that drops its path mid air steers by the jump it made, today it already does, `GotoPosSimple`'s air list reads `moveAlongPathJumpingHeight`, [motionoverrides.lua:3116](lua/entities/terminator_nextbot/motionoverrides.lua#L3116).
What stays apart is the deciding, what to approach, how high to jump, which candidates come first. Don't merge the decisions to share a fix.
How often each traces ahead stays its own too, `GotoPosSimple`'s random quarter for fodder doesn't change.

**`PathFollow`** is the task's, it keeps the index, picks where to head, watches for stuck.

**`PathWalk`** is `MoveAlongPath`, rebuilt on the plan.
It runs in the motion loop, right after `RunTask( "BehaveUpdateMotion" )`, [aicore.lua:320](lua/entities/terminator_nextbot/aicore.lua#L320), when the plan was followed this loop.
This loop, not this think, the motion loop yields part way and can span ticks. A counter the loop bumps, not `CurTime()`.
It reads the plan from the crossing it's on, `passedIndex + 1`, through those within range ahead, not one point. `PathApproachPos` is the strider's, a body that only wants where to head.
It doesn't walk while the plan's paused, see One mover at a time. A leap pauses it till it lands, `m_JumpingToPos`, [motionoverrides.lua:2288](lua/entities/terminator_nextbot/motionoverrides.lua#L2288), and `GotoPosSimple` pauses it for 0.15s.
Today a task's own `GotoPosSimple` came after `ControlPath2` in the same think and won. `PathWalk` runs after the task, so without the pause it would win instead. `beatUpEnt`'s `blockControlPath` is that, 0.15s.
Tasks don't call it, that's the point, `ControlPath2` moved the body inside the task's call, now the base does it after.
So `PathWalk` never calls `GotoPosSimple` itself, or it'd pause itself and skip its own next loops. `MoveAlongPath` does today, the obstacle avoid, [motionoverrides.lua:1970](lua/entities/terminator_nextbot/motionoverrides.lua#L1970), the hole detour, [2023](lua/entities/terminator_nextbot/motionoverrides.lua#L2023), the ladder approach, [2920](lua/entities/terminator_nextbot/motionoverrides.lua#L2920). Ported, those use the shared approach piece.
While unstucking it walks back toward `plan.unstucking.to`, over the points behind us, ground crossings only.

What goes, the parts that fought the engine path:
`GetNextPathArea` scanning for our area, re-deciding gaps every time a segment came up, holding `Update` off so its hop doesn't fire, the 9 invalidations.
`segData`, `beenCloseToTheBottomOfTheJump` and friends move into segment data, see 2. The plan.

What stays, the map knowledge, every check in it was some map:
- the gap and drop checks, once per crossing, kept on the plan
- no jumping on stairs, `NAV_MESH_NO_JUMP` blocks a jump, `NAV_MESH_JUMP` makes one, [motionoverrides.lua:2469-2474](lua/entities/terminator_nextbot/motionoverrides.lua#L2469-L2474)
- crouching into a crouch area ahead, `crouch` in segment data
- feeling around toward the point past a blocker, and the detour that follows it, with its timeout
- falling with nowhere to steer, sideways speed damped ×0.9 a loop, [motionoverrides.lua:2709-2724](lua/entities/terminator_nextbot/motionoverrides.lua#L2709-L2724)
- `GetJumpBlockState` every 0.2s while clear, 0.75s for fodder, as `MoveAlongPath` throttles it. It's hull traces.
- the anger. `Anger( 10 )` where the navmesh changed or a transient area wasn't there, [motionoverrides.lua:2334](lua/entities/terminator_nextbot/motionoverrides.lua#L2334), [2360](lua/entities/terminator_nextbot/motionoverrides.lua#L2360). Those run the request again now, they still anger.

What it writes that others read:
- `isInTheMiddleOfJump`, `canRunOnPath` and the zambies read it, [motionoverrides.lua:716](lua/entities/terminator_nextbot/motionoverrides.lua#L716), [zambie shared.lua:140](../nextbot_zambies/lua/entities/terminator_nextbot_zambie/shared.lua#L140)
- `term_LookAtPathGoal`, it's what `lookAlongPath` sets, `Term_LookAround` reads it, [enemyoverrides.lua:966](lua/entities/terminator_nextbot/enemyoverrides.lua#L966). A weapon that `worksWithoutSightline` turns it off, [pathoverrides.lua:2514-2517](lua/entities/terminator_nextbot/pathoverrides.lua#L2514-L2517).
- `term_LastApproachPos`, what `PathWalkWhenBusy` approaches, and what `ShouldCrouch` checks a large bot can stand toward
- `terminator_FellOffPath`, anger

**`PathWalkWhenBusy`** runs every tick in `whenBusy`'s slot, while the motion loop hasn't come back round.
It calls `loco:Approach` at whatever `PathWalk` last approached, `term_LastApproachPos`. No traces.
Reaching it on a ground crossing, it moves on to the next point, by distance alone. A motion loop can span many ticks, tasks yield after following, and today `Update` kept moving on meanwhile.
What `PathWalk` last said lasts two finished loops, the same as the demand counter now.
`whenBusy` is a closure made once per bot, [aicore.lua:173](lua/entities/terminator_nextbot/aicore.lua#L173), saving `aicore.lua` never reaches it. So it only calls `PathWalkWhenBusy`, a method, which autorefresh does reach.

On walks `Update` is all the steering we have, so `PathWalk` and `PathWalkWhenBusy` take on all of it.
Picking the next point and moving it on, the follower.
Getting round small things, `PosThatWillBringUsTowards`, in place of the engine's feelers.

`whenBusy` skips a tick that ran out of time on one of A*'s yields, a `PATHING` yield sets `wasBusy` false, [terminator_aicore.lua:206-218](lua/autorun/server/terminator_aicore.lua#L206-L218).
`PathWalkWhenBusy` can't, the ladder climb and building while moving both need it every tick.
So the runner calls `whenBusy` after those too. `motionCor` is the only thread with one.
And after a `WAIT`, a task waiting out a tick mid ladder would hang there. With the old follower that's `Update` on ticks it used to skip, so only for a bot on the new one.
With the old follower that's harmless, its path is invalid while building, `whenBusy` returns early. Check it in game.

Each `type` beyond ground is a small state machine with named phases, three of them:

- **jump crossing**, types 1 to 3, falling down, climbing up, a gap. Approach the takeoff, find a way down first if it's a drop that isn't straight, jump with the height it needs, or don't for a drop, steer at the landing, landed.
  `MoveAlongPath` already does all three in one branch, [motionoverrides.lua:2537-2546](lua/entities/terminator_nextbot/motionoverrides.lua#L2537-L2546). They only differ in the jump's height, and a drop looking for a way down.
- **ladder**, see Ladders
- **swim**, see Swimming

A phase keeps its state in segment data, `phase` on the crossing it's crossing.
The takeoff is the point before, the landing the point it's heading for. For a crossing that isn't ground, the pathfinder puts those two points there, at the takeoff and landing the gap checks found, not where the string happened to cross.

In the air, the plan knows where we meant to land, so it's the first thing we steer at.
`airCandidates`' other slots stay behind it, for jumps that didn't go to plan.

The index moves on when the pathfinder's `ReachedPoint` says so, or past the point and `CanWalkLineTo` says the next is clear.
That's what `detourAroundHole` was fixing.

After a leap, a ladder dismount, or a fall, the follower finds its place again.
The furthest point ahead whose area we're in, or "fell off", and the same request goes again.

**Stuck**, see Stuck, flags and unstucking.

A blocker in the way is `GetJumpBlockState`'s and `PosThatWillBringUsTowards`'s problem, same as now.
One it can't get past makes a detour waypoint in front of the plan, with a timeout, instead of a branch that takes over. It's `detour` in the crossing's segment data.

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
The plan knows it, `segKeys[passedIndex + 1]`, ladder and all. Not `segKeys[headingIndex]`, see Heading for isn't on.
So no guessing, and nothing beside it gets flagged.

What flags, each the moment it knows, through `PathStartUnstucking`:

- **Hard blocked.** `PathWalk` can't find a way past what's in front of us, `PosThatWillBringUsTowards` came back empty. Today that only speeds up the stuck check, with `Anger( 1 )`, which stays.
- **A `type` phase failed.** A gap that landed short or below, a climb that didn't make it, a drop with no way down, a ladder we couldn't mount or get off.
- **`overrideMiniStuck`.** Set on us from outside, doors, our damage, and other bots' fists, [weapon_terminatorfists_term.lua:547](lua/weapons/weapon_terminatorfists_term.lua#L547). So the terminator side reads it every loop, clears it and calls `PathStartUnstucking`, the way `HunterIsStuck` reads it now. Its writers don't change.

And on its own:

- **Stuck, two clocks.** They catch different things, both start unstucking.
  - **Wedged.** Hasn't moved 20 units, 2D, 3D on a ladder, over the last few position samples. About 1 to 2 seconds, today's `HunterIsStuck`, [pathoverrides.lua:2155-2243](lua/entities/terminator_nextbot/pathoverrides.lua#L2155-L2243). Fast, and blind to rocking back and forth.
  - **Getting nowhere.** Distance left along the plan hasn't dropped for a while, how long scaled by the crossing's length and its `type`. Slow, catches circling, which today never does.
  - Both generic, both tuned per pathfinder, the strider's slow body gets its own numbers.
  - A plan that was expensive to build makes both patient. Today an expensive path checks every 2s, not 0.2s, about 5 to 10 times longer before it gives up on it.
  - Neither ticks while we aren't trying to move, today's `loco:GetAcceleration() <= 0`, [pathoverrides.lua:2174](lua/entities/terminator_nextbot/pathoverrides.lua#L2174). People make static bots with `AccelerationSpeed = 0`, it doesn't regress.
    The follower only pauses its clocks for a `PathPause`, [terminator_paths.lua:328-337](lua/autorun/server/terminator_paths.lua#L328-L337), an excuse for a busy body once left it stuck in a loop of being busy. So the terminator side calls it every loop it has no acceleration, the follower doesn't learn about acceleration. See One mover at a time.
  - Neither counts a `"standStill"` build, the time it took is taken off both. We stood still because we were told to, and a slow build is longer than wedged takes. `"keepWalking"` still counts, that body never stopped.
  - Both start over after a pause, or a gap in following, `followGapSeconds`. Wedged throws away its position samples, or it'd call us stuck for where we stood while paused.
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

1. **flag**, as above. And `TryGeneratingAreas`, the area patcher builds navmesh where we're stuck, not while it's live patching, [pathoverrides.lua:2296-2298](lua/entities/terminator_nextbot/pathoverrides.lua#L2296-L2298). Hard blocked does it too.
2. **bash**, if something bashable is in the way, `beatUpEnt` as now, for up to 3s. Fists only, like today. The pathfinder's `OnPathStuck`, pausing the plan meanwhile.
   Today's rules stay, [pathoverrides.lua:2414-2481](lua/entities/terminator_nextbot/pathoverrides.lua#L2414-L2481). Glee's nailed props, `huntersglee_breakablenails`, get our best weapon, or get shot from range. Down 20 health, we stop bashing anything that isn't nailed.
3. **back off**, walk back over the points we just passed. We know they're walkable, we just walked them. Stop at the first crossing that isn't ground, those only go one way. About 200 units, or into a different area, like today. With nothing to walk back over, flood for a spot behind us like today, and walk straight at it, not a full path.
4. **build again**, the same request, costs, flank and tolerance included, from where we are now. The flags push it round.
5. **give up**, the build fails, or we've had to get free too often too quickly. `PathFollow` says `"failed", "stuck"`, `OnPathStuck` hears it's giving up and sets `overrideVeryStuck`, `reallystuck_handler` takes it from there.

No `SetupPathShell` for the escape, so no `OnFinishBuildingPath` or `OnPathFail` for it, and nothing to block.
`ReallyAnger( 10 )` stays, on starting to get free.
A trap pauses the plan, the bot isn't stuck, see Trapped.
Allies can still read the plan while we're unstucking, it's still where we're going.

`isUnstucking` goes, it was the old escape path's flag. Our readers, anger, [motionoverrides.lua:611](lua/entities/terminator_nextbot/motionoverrides.lua#L611) and [669](lua/entities/terminator_nextbot/motionoverrides.lua#L669), [121](lua/entities/terminator_nextbot/motionoverrides.lua#L121), the zambies, homeless and supercop, read `PathIsUnstucking`.


**Under it, `reallystuck_handler`.** It keeps its own checks, the follower's clocks don't replace them. They only run with a plan, and only know about the plan.
What changes in it:
- `PathIsValid` becomes `HasPath`, [shared.lua:3081](lua/entities/terminator_nextbot/shared.lua#L3081). A bot off the navmesh still building its first plan counts as having one. Today a build reads as no path.
- `isQuelled`'s `PathIsValid` too, [shared.lua:2523](lua/entities/terminator_nextbot/shared.lua#L2523). A task still building isn't standing still on purpose either.
- `isUnstucking` becomes `PathIsUnstucking`, [shared.lua:2995](lua/entities/terminator_nextbot/shared.lua#L2995).
- `nextNewPath` as a lock while it walks to freedom becomes `PathPause`, [shared.lua:2949](lua/entities/terminator_nextbot/shared.lua#L2949).
- Taking over is a `PathStop`, walking or teleporting. Today only the teleport drops the path. Killing the movement task only releases the plan, and the task after would adopt it and walk right back into where we got stuck.
- It kills tasks and motion coroutines mid build, so `m_PathBuilding` has to be cleared, see Found while planning.
We hear we're the island on the first failed build now, not after five. So a bot in an elevator shaft walks, then teleports, sooner than today.


### beatUpEnt

Walks up to something and hits it, for whichever task calls it. It has its own copy of when to build, [shared.lua:1458-1550](lua/entities/terminator_nextbot/shared.lua#L1458-L1550), that goes.
It gets its caller's data, 4th, after `unstucking`. No caller passes anything there.

```lua
-- after the hitting, unchanged
-- unstucking, someone else has the body, we only hit
if unstucking then return valid, attacked, nearAndCanHit, closeAndCanHit, isNear, isClose, visible end

-- hitting it already, or the path's as close as it gets, the last bit's straight at it
local status, reason
if not closeAndCanHit then
    status, reason = myTbl.PathTo( self, myTbl, beatUpRequest( self, myTbl, ent, entsRealPos, data ) )

end
if closeAndCanHit or status == "arrived" or reason == "offnav" then
    myTbl.GotoPosSimple( self, myTbl, entsRealPos, 5 ) -- pauses the plan by itself
    myTbl.forcedShouldWalk = CurTime() + 0.3

elseif status == "failed" then
    myTbl.ignoreEnt( self, ent, 20 )
    valid = false

end
return valid, attacked, nearAndCanHit, closeAndCanHit, isNear, isClose, visible
```

- `beatUpRequest`, a local, one request kept on the caller's data, remade for a new `ent`. `pos` is `entsRealPos`, `lookAlongPath` is `not IsSeeEnemy`.
  Something behind a locked door, `pos` is the spot beside the door, today's locked door hack. Picked once per `ent`, not per think, it's random, and a goal that jumps about builds every time.
- No data, other people's bots, it's the old API's stand in task.
- `forcePath` goes, it only got past `"blocked3"`. The `WAIT`s go, the throttle says `"waitingToBuild"`, that's still valid.
- An expensive path made it give up on the spot, [shared.lua:1469-1471](lua/entities/terminator_nextbot/shared.lua#L1469-L1471). The throttle and the tripled repath distance are what that was for.
- Hitting it already, it goes straight at it even with a path. Today it only does without one.

| Caller | Passes |
|---|---|
| `movement_bashobject`, [shared.lua:3912](lua/entities/terminator_nextbot/shared.lua#L3912) | its data |
| `movement_understandobject`, [shared.lua:4098](lua/entities/terminator_nextbot/shared.lua#L4098) | its data, its own `isUnstucking` branch goes |
| the zambies' `movement_frenzy`, [shared.lua:1615](../nextbot_zambies/lua/entities/terminator_nextbot_zambie/shared.lua#L1615) | its data |
| the homeless' `movement_propcurious`, [server.lua:2482](../homeless_nextbot/lua/entities/terminator_nextbot_homeless/server.lua#L2482) | its data |
| breaking out of a trap, a nailed prop in the way, bashing while stuck | `unstucking`, as now |


### Trapped

`terminatorStucker` is an entity holding the bot in place, any trap made for terminators can set it. Glee's beartrap does, [init.lua:194](../hunters_glee_strider/lua/entities/termhunt_bear_trap/init.lua#L194), it lets go after 4s.

Done, ahead of the rest. Not tested in game yet.
- **Nothing moves the body.** `SetupSpeed` sets the speed to 0, [motionoverrides.lua:4197](lua/entities/terminator_nextbot/motionoverrides.lua#L4197), so every way of walking stops without knowing about traps. `Jump`, `JumpToPos` and `MoveOffGroundTowardsVisible` set velocity themselves, they check for it.
- **The path's kept.** `ControlPath2` waits, [pathoverrides.lua:2269](lua/entities/terminator_nextbot/pathoverrides.lua#L2269), no unstucking, and it forgets where it's been so it isn't stuck the moment it's let go. `OnStuck` doesn't drop the path either.
- **The bot it caught avoids the spot**, through `hazardousAreas`, where we took damage. `reallystuck_handler` marks the areas within 100 once per catch, whatever damage the trap did. A hit over 75 marks them too, and they stack. Other bots only get the `term_hurt` heat from its damage.
  Never `flagConnectionAsShit`, that's for crossings we couldn't make.
- **It breaks out**, `BreakOutOfTrap`, [lookingshooting.lua:239](lua/entities/terminator_nextbot/lookingshooting.lua#L239), `beatUpEnt` on the trap, without the walking. If it can hit its enemy from there it fights them instead. Bullets or fists, never a rocket at its own feet.

What the rewrite has to keep:
- The plan's paused while trapped, same as `ControlPath2` does now, and its clocks don't run.
- `PathWalkWhenBusy` sets velocity, so it checks `terminatorStucker` too.


### Ladders

A ladder is a crossing of `type` 4 or 5.
The pathfinder's own data on it knows the ladder, which way we're going, and the area A* chose to leave into.
A ladder's top can exit forward, behind, left or right. Never assume forward.

- **approach**, walk to the mount point, on the ladder's line, out by its normal
- **mount**, snap on, gravity off
- **climb**, velocity along the ladder
- **dismount**, the clear spot trace `ExitLadder` does now, a push toward the exit area, gravity back on
- **landed**, find our place, on to the next point

The climb is only a velocity, so `PathWalkWhenBusy` runs it every tick, building or not.
That's what keeps a bot from hanging mid ladder while its coroutine is busy.
Every call there today to keep the climb going goes: `whenBusy`'s, `nextNewPathIsGood`'s, `CanDoNewPath`'s, `EnemyAcquired`'s, and `HandlePathRemovedWhileOnladder`.
Gravity comes back on dismount, not on a `timer.Simple( 0 )`.

Dismounting doesn't repath, the plan knows what's next. `isHoppingOffLadder` goes.

A new plan mid climb doesn't drop us.
Same ladder first, the climb carries on. Otherwise dismount at the nearer end first.
That replaces `HandlePathRemovedWhileOnladder` letting go wherever we are.

What today's climb does that stays, [motionoverrides.lua:2903-2940](lua/entities/terminator_nextbot/motionoverrides.lua#L2903-L2940):
- `jumpingPeak` set while on it, fall damage is measured from there, [motionoverrides.lua:3565](lua/entities/terminator_nextbot/motionoverrides.lua#L3565). Without it getting off a ladder is a fall.
- climbing at `WalkSpeed` ×1.5, crouched
- the sounds and screen shake, getting on, every 0.5s on it, getting off

The angry early drop stays, as a dismount condition.
`terminator_HandlingLadder` stays, set on mount, cleared on dismount. Gravity, aiming, shooting and unstuck read it.


### Swimming

A hack today, and a proper one touches everything, pathing, the body, gravity, falling, drowning, tasks.

**What's there now.**
- `CanSwim` is true for the csoldiers, the example bot, fakeply, the zambies but the mecha, the homeless. False for the base terminator, the mecha, Glee's infernal skeleton.
- `IsSwimming`, [motionoverrides.lua:3720-3726](lua/entities/terminator_nextbot/motionoverrides.lua#L3720-L3726), is `CanSwim`, fully under, water level 3, and off the ground. At the surface, level 2, it isn't, gravity comes back, we sink to 3, gravity goes, we bob. Inferred from the code.
- `StartSwimming`, [motionoverrides.lua:3708](lua/entities/terminator_nextbot/motionoverrides.lua#L3708), a full jump and a 25 unit setpos up. From `GotoPosSimple` underwater on the ground, from drowning, which never checks `CanSwim`, and from a fight with an enemy in the water, [shared.lua:6612](lua/entities/terminator_nextbot/shared.lua#L6612).
- `HandleSwimming` turns gravity off. `MoveOffGroundTowardsVisible` sets up and down speed, the height to the target × water level, clamped to `MoveSpeed`, [motionoverrides.lua:1771-1777](lua/entities/terminator_nextbot/motionoverrides.lua#L1771-L1777).
- Leaving the water, `HandleInAir` turns gravity back on and jumps if there's a ledge toward `term_LastApproachPos`, `OnJumpOutOfWater`, [motionoverrides.lua:3595-3608](lua/entities/terminator_nextbot/motionoverrides.lua#L3595-L3608).
- The navmesh is the bottom. The cost generator charges an underwater area ×2, ×8 for a bot that can't swim, [pathoverrides.lua:676-683](lua/entities/terminator_nextbot/pathoverrides.lua#L676-L683). Climbs over jump height are refused for swimmers too, from the bottom, so a swimmer can't path out of a pool deeper than its jump. Drops into deep water are priced as deadly.
- `FallHeight` measures from `jumpingPeak`, and nothing lowers it in water, [motionoverrides.lua:3564-3574](lua/entities/terminator_nextbot/motionoverrides.lua#L3564-L3574). A swimmer that falls into a deep pool and touches the bottom takes the whole fall.
- Five searches in tasks, and the unstuck's, only let underwater areas in if we're stood in one now, `isUnderWater`, they never read `CanSwim`, [shared.lua:4430](lua/entities/terminator_nextbot/shared.lua#L4430), [4814](lua/entities/terminator_nextbot/shared.lua#L4814), [5474](lua/entities/terminator_nextbot/shared.lua#L5474), [6999](lua/entities/terminator_nextbot/shared.lua#L6999), [7148](lua/entities/terminator_nextbot/shared.lua#L7148).
- Readers that stay: the swim animation, the task that won't shoot while swimming, [shared.lua:5194](lua/entities/terminator_nextbot/shared.lua#L5194), the following patcher skipping players in water, Glee's skeleton on `NewWaterLevelWhileFalling`.

**Bots that can't swim** walk the bottom, ×8, and sink like a stone. Their fall counts all the way down, same as now. That's on purpose, terminators wade.

**When it's swimming.**
`IsSwimming` is `CanSwim`, off the ground, and water level 3, or level 2 once it's been fully under since it was last on the ground. One answer, gravity, animation, shooting and steering all read it.
At the surface, level 2, it's swimming, but gravity isn't fully off, it's turned down, so a swimmer settles at the surface instead of bobbing.
Fully under, level 3, gravity's off, as today.
Only after it's been under, because standing waist deep is level 2 too. A jump there would count as swimming, turn gravity down and float.

**Falling in.** A swimmer's fall stops counting in the water. `HandleSwimming` sets `jumpingPeak` to where we are, so touching the bottom isn't a fall. A bot that can't swim never runs it, and takes the whole fall.

**The water's surface.**
The navmesh only knows the bottom. Each underwater area gets its surface height, a trace for water, once, cached and shared, wiped with `sharedAdjacentDatas`.

**Pathing a swimmer.** In the cost generator, both sides of meeting in the middle.
- A climb out of an underwater area is measured from its surface. Jump height applies above the surface, not above the bottom.
- A drop into water deep enough to swim in isn't priced as deadly.
- Underwater areas still cost ×2.
A bot that can't swim paths as now, ×8, climbs from the bottom, drops priced as they are.

**Deep enough to swim** is the surface minus the floor, over the bot's height. One test, type 6 and the drop pricing both use it.
`IsUnderwater` alone is no good, an area's underwater when there's water 1 unit over its floor at the centre, SDK 2013's [nav_area.cpp:5144](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/nav_area.cpp#L5144). Puddles count.

**Type 6, swim.** Ours, after the engine's 0 to 5. A crossing into or out of water deep enough to swim, for a swimmer.
It isn't ground, so the follower doesn't look past it, backing off stops at it, and building while moving stops there.
For a bot that can't swim, the same crossing is ground, it walks the bottom.

**The swim phase**, `PathWalk`'s, steering through the shared air steering piece.
- Air breathers, `BreathesAir`, swim at the surface over the next point, and dive for points under it.
- Everything else steers straight at the points.
- Breath low, it surfaces first. `term_BreathCount` is there to read.
- Floor above near the bank, it jumps out, today's exit jump, `OnJumpOutOfWater` stays.

**Drowning.** `BreathesAir` and `BreathesWater` as now. Breath refilled without a cap, `math.max` where it wanted `math.min`, fixed.

**Tasks.** The five searches and the unstuck's read `CanSwim`, not whether we're in water this moment. Step 6.


## Where it all lives

Making a path and following it stay in different files. That's what makes pathing easy to read, don't let one leak into the other.
Today it leaks a bit, `pathoverrides.lua` has `ControlPath2` and the unstucking, `MoveAlongPath` and the ladders sit in the middle of `motionoverrides.lua`.

In `lua/entities/terminator_nextbot/`, in the order they load:

| File | What's in it |
|---|---|
| `motionoverrides.lua` | The body. `GotoPosSimple`, jumping, getting round props, crouching, speed, gravity. |
| `navsearch.lua` | Searching the navmesh. Neighbours, the cost generator, flagged connections, the corridor, the A* that meets in the middle, `FindValidNavResult`. |
| `pathcreation.lua` | The navmesh pathfinder. `Build` start to end, remembered unreachable, areas into points, sorting crossings by `type`. |
| `pathfollowing.lua` | `PathWalk` and `PathWalkWhenBusy`, the gap checks, detours, the jump, ladder and swim phases. |
| `simplepaths.lua` | `CanGoStraightTo`, `CanWalkLineTo`, `IsAboutToRunOffCliff`. Its route, portals and string pulling move to `pathcreation.lua`. |
| `deprecatedhelpers.lua` | The old API, last. |

`pathoverrides.lua` is gone after step 7.

`autorun/server/terminator_paths.lua` stays the follower everything shares, requests, the plan, when to rebuild, stuck and unstucking. The strider runs on it, so nothing about the navmesh goes in there.

So following is two files. `terminator_paths.lua` decides where to head and when we're stuck, `pathfollowing.lua` moves the body there. The top of each points at the other.
Read `terminator_paths.lua`, `pathcreation.lua`, `navsearch.lua` for how a path's made, then `pathfollowing.lua` for how it's walked.

**While both exist**, new code goes in the new files, old code stays where it is, so step 7 is mostly deleting `pathoverrides.lua`.
What both need moves over early and once, the cost generator, the flags, the neighbours. Never a copy in each.


## The old API, in `deprecatedhelpers.lua`

It exists already, last in `shared.lua`'s includes. `CanStepAside` is the first thing in it.
Not `compatibilityhacks.lua`, that one fakes other addons' APIs, this is our own old one.
Behind `term_pathfollower`, these route onto the follower, so every bot moves over without touching a task.
Nothing we own calls them once step 6 is done.

- `SetupPathShell( pos )` is `PathBuild`, its parent task a stand in, `{ myTaskName = "legacy" }`. No task ends with that name, so a legacy plan is only ever replaced, or adopted.
- `SetupFlankingPath( pos, area, radius )` is `PathBuild` with a `buildCosts` that hands back that flank. `AddAreasToAvoid` before it lands there too.
  Both hand back what `PathBuild` does, whether it worked, and why not.
- `ControlPath2( aimMode )` is `PathFollow`, returning what it returns today. It takes over a released plan first, the way `PathTo` does.
  An old task sees a good plan left by a new one and doesn't build. Without taking it over, every follow is `"otherTasksPlan"`, and it stands there for good.
- `SetupPath( pos, endArea )` is `PathBuild` too, and `ControlPath( aimMode )` is `PathFollow`. They were the layers under the two above, nothing of ours calls them from outside.
- `MoveAlongPath` called from outside does nothing, `PathWalk` already walked the plan this loop. A second walk would fight it.
- `primaryPathIsValid` and `PathIsValid` are `HasPath`, a failed plan isn't valid. Unstucking's a phase of the plan, so it stays true without lying.
- `primaryPathInvalidOrOutdated`, `MyPathLength`, `GetPathDistanceToGoal`, `GetNextPathArea`, `getCachedPathSegments`, `getMaxPathCurvature`, `GetPathHalfwayPoint`, `GetPathPos` read the plan.
- `InvalidatePath` is `PathStop`.
- `nextNewPathIsGood` is no throttle left, `CanDoNewPath( pos )` that and the goal moved past the repath distance. `IsBusyBuildingPath` is `PathSecondsBuilding`.
- `nextNewPath` is a field, other people's bots write it to hold builds off. The throttle waits for whichever is later, its own or that.
- `GetPath()` returns a shim over the plan.
  `IsValid`, `GetEnd`, `GetLength`, `GetCursorPosition`, `GetPositionOnPath`, `GetCurrentGoal`, `GetAllSegments`, `Get/SetGoalTolerance`, `GetMinLookAheadDistance`, `Draw`.
  Segments carry `pos`, `area`, `length`, `curvature`, `ladder`, and `type` as it is.
  `GetEnd` on no plan still returns a Vector, callers don't check.
  `Invalidate` does everything `InvalidatePath` does, supercop calls it straight.
- `OnPathFail` and `OnFinishBuildingPath` fire from the same places.
- `RejectPathUpdates` and `blockControlPath` become a short `PathPause`.
  The zambies' angering call stops, drops its path and holds builds off while it plays, [shared.lua:317](../nextbot_zambies/lua/entities/terminator_nextbot_zambie/shared.lua#L317). That's `PathStop`, and `PathPause` for as long as the call.
- `TermHandleLadder` called from outside does nothing, `PathWalkWhenBusy` has the climb.

**Finding who still calls it.** `term_debug_deprecated 0/1`, off by default. On, every function in `deprecatedhelpers.lua` throws a non halting error with its stack, then does its job as usual.
The `GetPath()` shim's own functions too, and what was there already, `CanStepAside`, `AreaIsOrphan`, `FloodMarkAsUnreachable`.
On every call, no skipping repeats.
Shims call the new API, never each other, so one old call is one error.
It can't see fields, `isUnstucking`, `blockControlPath`, `data.Unreachable`. Those still get searched for.
It's how step 6 knows it's done, and how other people find what to change in their bots.


## Getting there

Each step ships alone, and each can be turned back off, except step 4. The strider gets that live, `term_pathfollower` is only the terminators'. Check it on striders before going on.

1. **Done. Fix `buildAdjacentDatas`, A* keeps its ladders.**
   An area that's both a plain neighbour and up a ladder gets an entry for each, priced apart. `Astar` hands back the ladders its corridor takes, 5th, `ladders[i]` is the one into `corridor[i]`.
   Nothing reads them till step 2, `:Compute` still finds its own.
   A crossing refused from the start area used to close the area it led to for good, at a cost of 0, no other way in could beat it. Refused costs `inf` now.
2. **The navmesh pathfinder, beside `:Compute`.** Debug drawing only, `terminator_debug_paths`. In `navsearch.lua` and `pathcreation.lua`, see Where it all lives.
   Regions first. Rename footholds, lift the system out of the routes, then check the strider before anything else sits on it, `terminator_bigvehicle_route` should say the same cost and points as before.
   Then the navmesh's, on their own, with a debug drawing. Patch the navmesh, and only that cube should rebuild. Remove a ladder too. Then Crowded regions, that's testable on today's paths, the cost generator's the same one.
   Meeting in the middle, the connections into each area, which side's the island. `type` from the cost generator, the corridor as one table.
   Draw it over the engine's path, flag where `type` and the engine's type disagree.
   Run it on the maps the gap checks came from. A player in a drop-in pit, a player on a roof with no way up, a bot dropped down an elevator shaft.
   A locked door with a way round and one without, a terminator and a csoldier each.
   Two areas joined by a walk and a ladder, taller than death height, and taller than the bot can jump. The ladder both ways, `type` 4 up, 5 down.
   The water's surface per area, and a swimmer's climbs and drops measured from it. A pool deeper than a zambie's jump, with a bank. A puddle, no swim crossing.
   A torso chasing across a big map. It should get much further on its 500 than it does today.
   A cap of 50, every path stops short and nobody freezes.
   `buildCosts` and `plan.flanked`, a flank round an area with nothing near it builds plain and says so.
   The hull tolerance for every class against its old `PathGoalToleranceFinal`.
3. **Profile.** A plan per bot, a horde of fodder, `term_debug_pathbudget`.
   Building the plan should cost less than the orphan check, A* and `:Compute` it replaces.
   Expansions per build against the path's length, flanking and plain apart, against today's one way A*.
   Building the regions on a big map. The walk in ms against the search it saves. How often regions say maybe and A* still fails. The crowding pass, on a full sandbox server.
   Meetings per build, and expansions between the first and the last, fodder and not, for `mostPathsCompared`.
   A long path on a big map, over 255 areas, for pulling the string and classifying crossings.
   `PathWalk`'s traces per bot against `MoveAlongPath`'s, a horde of fodder walking plans.
4. **The follower catches up with this plan.** Generic, the strider gets it too.
   `Build` gets the request. `segTypes`, looking ahead and backing off stop at them. The build throttle, a task starting inside it gets `"waitingToBuild"`, `PathBuild` skips it. Release keeps the plan, `PathTo` adopts, `PathBuild` always builds. Arriving ends the plan. Fail reasons with a retry wait, `repathBands` in place of `repathLeast` and `repathShare`, the strider's `routeRepathLeast` goes in the same go, brutal_combine_units. `buildStartedAt`. Both clocks skip a `"standStill"` build. A failed plan's dropped on release. A failed goal that's moved somewhere else builds now, `"changed"` and `"midair"` build again.
   `lookAlongPath` read every think. The readers, `HasPath`, `PathEndPos`, `PathHalfwayPos`, `PathPointAhead`, `PathGoalPos`, `PathIsUnstucking`, `PathSecondsBuilding`, `PathThrottleSecondsLeft`, `PathIsPaused`. The optional `Tolerance` hook. `PathStartUnstucking`, and `OnPathStuck` hearing it's giving up. The flag store merged.
   `plan.passedIndex`, flags, backing off and `Changed` counting from it, done, not seen in game yet. `Grown`, `partialWait` and `"waiting"`, done, the wait has to survive Release keeping the plan, see Partial plans. Segment data, `PathSegData` and `PathSegValueAhead`.
   At the end of a found plan, not arrived, `"failed", "offnav"`. Today the follower just runs the stuck clock there, the strider included.
   The two stuck clocks, wedged and getting nowhere, patient on an expensive plan, starting over after a pause or a gap. The strider's own wedged numbers, it stands to brace and to wait on its feet.
   `PathPause`'s comment, it says only another mover taking over, not the body's own waits. Standing still on purpose counts.
   The strider should behave the same, apart from when it builds again, check it. Orbiting, chasing someone close, and between two near equal ways round a building, does it dither?
   And its comment that the plan stays once it's arrived, [sv_striderbrain.lua:2575](../brutal_combine_units/lua/brutalcombine/strider/sv_striderbrain.lua#L2575), arriving ends it now. It built again when the hunt moved on anyway.
5. **`PathWalk`, `PathWalkWhenBusy` and the shims, behind a convar.** `term_pathfollower 0/1`, flip it live, same map, same bots.
   `term_debug_deprecated` comes with the shims, and goes in the README's convars.
   `PathWalk` is `MoveAlongPath` rebuilt on the plan, in `pathfollowing.lua`, its checks ported. The `type` phases, ladders, unstucking. We stop calling `Update`, the yaw rate hack goes with it.
   Its per segment fields on self move into segment data, `ShouldCrouch` reads `crouch` from it. The jump crossing phase, one for types 1 to 3.
   Everything that takes the body pauses the plan, `GotoPosSimple` 0.15s, leaps, traps, no acceleration. Check a static bot, and a task that calls `GotoPosSimple` while it has a plan isn't called stuck.
   The obstacle avoid, hole detour and ladder approach use the shared approach piece, not `GotoPosSimple`. `PathWalkWhenBusy` moves on to the next point on ground crossings.
   `ReachedGoal` and `Tolerance` on the navmesh pathfinder, the four arrive checks it replaces go.
   The runner calls `whenBusy` after `PATHING` yields, and `WAIT` ones.
   `Paths.Attach` and `Init`, bots already out too. `LegSpeed`, `mostOffPath`, `reachedWithin`, through doors and round tight corners.
   Trapped, see there. Caught with a path, without one, mid jump, and with an enemy in sight. No rubber banding, and bots it hurt go around it after.
   `reallystuck_handler`'s reads and its lock move over.
   Swimming, the swim phase, and `IsSwimming` counting the surface once it's been under, with gravity turned down, the cushioned fall. Jump in waist deep water, it shouldn't float. The body half isn't pathing, it can ship ahead of the rest.
   The readers read the plan through the `GetPath()` shim, flagging the right edge is the change players will feel, check it with the debug drawing.
6. **Every bot we own moves over.** This addon's tasks, the csoldiers, the zambies, the homeless, supercop, Glee.
   `movement_inertia` first, then a flanking one, then the squad tasks. Readers move off the shim to the plan.
   Glee's big skeleton moves off `SimplePathTo`, and it goes.
   The five searches in tasks, and the unstuck's, read `CanSwim` for underwater areas.
   `movement_biginertia` and the homeless read `"stuck"` in place of their own `AreaIsOrphan` checks.
   `beatUpEnt` first, tasks lean on it, see its own part above.
   The other users of what moved: stalking and placing ask `areaIsReachable`, the zambies' angering call.
   The csoldiers' conversion is written out in [PATH_REWRITE_CSOLDIERS.md](PATH_REWRITE_CSOLDIERS.md).
   `OnStart` invalidations, `PathStop` where the task stands or drives itself, gone where it paths. `FlankRoundOtherHunters`.
   `data.Unreachable` and `givenItAChance` go, tasks read this think's status. The zambies, the homeless beast and supercop use `data.Unreachable` too.
   `isUnstucking` readers move to `PathIsUnstucking`, ours, the zambies, homeless, supercop. `PathGoalToleranceFinal` comes off every class but supercop, and the big headcrabs if step 2 says so.
   Supercop's four `StartTask2` calls become `StartTask`, and `StartTask2` goes, [taskoverride.lua:28](lua/entities/terminator_nextbot/taskoverride.lua#L28), it was the last one using it.
   Done when every bot we own plays with `term_debug_deprecated 1` and nothing errors.
7. **Drop `:Compute`. The old API goes into `deprecatedhelpers.lua`, `pathoverrides.lua` goes, and the old following code comes out of `motionoverrides.lua`.**
8. **Delete the patches**, once the convar's been on by default a while.


## Building while moving

Once a new plan only replaces the old one when it's ready, a bot doesn't have to stand still while it thinks.
`PathWalkWhenBusy` runs while the coroutine is busy in A*, so it can keep following the old plan.
`PathWalk` doesn't run then, so that's only safe up to the next crossing that isn't ground. `PathWalkWhenBusy` stops there.

That's a behaviour change. A flanking bot walking at the enemy while it thinks undoes the flank.
So it's on the request, `whileBuilding = "standStill" | "keepWalking"`, default `"standStill"`.


## Risks

- **What `Update` did that we never noticed.** Steps 2 and 5 are there to find out. Its feelers getting us round small props, especially.
- **Lua steering per tick, per bot.** Step 3 measures it. Inferred until then: `PathWalkWhenBusy` is one `loco:Approach` a tick, where `Update` ran every 0.025s. Looking ahead is up to 4 navmesh raycasts every 0.2s per bot, and a march over the corners within 3 seconds, a couple hundred checks for 15 of them.
- **The long tail.** Every check in `MoveAlongPath` was some map. Keep the debug drawing good, test on those maps.
- **`PathWalk` dropping something `MoveAlongPath` knew.** It's mostly new code, and every check in `MoveAlongPath` was some map. Port the checks, don't reinvent them. Step 5's convar is where we find out.
- **More traces per bot.** `PathWalk` runs every motion loop. `GetJumpBlockState` keeps `MoveAlongPath`'s throttle, step 3 checks it.
- **Helpers that path for whoever calls them.** `beatUpEnt` paths from inside other tasks, see `beatUpEnt`.
- **Backing off over our own points.** A ground crossing can still be one way, a ramp that's only steep going up, a door that closed behind us. Backing off has its own stuck check, and falls back to the flood.
- **String pulling a whole path.** `SimplePathTo` only ever pulled routes inside 1600 units. A funnel that zig zags restarts from each corner, step 3 measures a long one.


## Open questions

- Do regions replace meeting in the middle? It was there to fail fast on islands, say which side's the island, and search less. The walk does all three.
  Measured, comparing 1000 paths searched more than today on 4 of 5 maps, plain. 25 paths was better, still 2 to 8 times what regions searched.
  Without it there's one heap, no connections into each area to look up, and `mostPathsCompared` goes.
  What's lost: regions say maybe, and the answer's no. A locked door, a bot with no fists. It searches everything it can reach, like today, till its `MaxPathingIterations` or `mostBuildSeconds`.
  And it leans harder on regions being right. When they're wrong, what's left is today's one way search, capped.
- Should aiming move out of pathing entirely? `lookAlongPath` keeps it as it is for now.
- Is `"standStill"` right for every task while building?
- Should a plan build again when another bot flags a crossing ahead of it? How do we keep a horde from all doing it at once?
- `StartSwimming` never checks `CanSwim`, drowning calls it for bots that can't swim too, a full jump up. Should a bot that sinks like a stone still jump when it drowns?
- How long is `mostBuildSeconds`? Step 3 says how long builds take under load.
- Glee's big infernal skeleton chases with `SimplePathTo`, lazily, corner to corner. On PathTo it gets `PathWalk`, careful path walking. If the lazy chase is how it feels, it keeps driving itself instead.
- A build that fails before A*, `"knownUnreachable"`, leaves today's bot on its old path, even one going somewhere else, see build step 5. Is that wanted, or did it fall out of the order? The follower would replace the plan with the failed one.


## Dead ends

Each of these sounded right, and the code says no. Don't bring them back without new evidence.

| Idea | What killed it |
|---|---|
| Per-area segments with Think and Steer, written in the terminator's own code | `terminator_paths.lua` exists and the strider runs on it. That's a second follower. |
| Points only at the pulled corners, the `SimplePathTo` shape | One leg crosses many portals. `segKeys[headingIndex]` would flag the portal at the corner, not the one we're failing. |
| Points at portal middles, the follower cuts corners with `CanWalkLineTo` | Zig zags on wide portals. Up to 4 raycasts every 0.2s doing what pulling the string once at build already does. |
| A pathfinder per class, for per-class numbers | Every difference found is per bot, hull, look ahead, tolerance on the request, `term_ExpensivePath`. One pathfinder whose functions read the bot covers it. |
| The follower's own flag table beside `badConnections` | Two stores, during the move flags from the old code and from plans can't see each other. The store doesn't change, only who writes it. |
| Tasks call a walk helper after `PathTo`, like the strider's brain | Wiring every task has to remember. `ControlPath2` moved the body inside the call, the base does it now, `PathWalk`. |
| `PathFollow` calls a `Walk` on the pathfinder | Makes the pathfinder a body. The strider's body is a coroutine of its own and would never use it. |
| Strict ownership, the plan's gone when its task ends | Today a path outlives its task, [pathoverrides.lua:218](lua/entities/terminator_nextbot/pathoverrides.lua#L218) never asks who built it. Strict is a build at every task switch, and allies see no path in between. See Adopting. |
| Readers move to the plan while the engine still steers | Nothing keeps `plan.headingIndex` without the follower, two paths disagree. They read the plan through the shim once the follower runs. |
| One straight line for the repath distance, `repathLeast` and `repathShare` | It can't be tight up close, flat in the middle and loose far off. 80 units away it let the goal move 150, today it's 1. At 4000 it's 1000, today it's 400. |
| Today's hard edged repath bands | At 5000 left it drops from 3000 to 400 in one step. |
| A pathfinder hook for the repath distance | `repathBands` in its `cfg` does it. |
| `CanWalkLineTo` alone stops looking ahead at drops and climbs | It allows a 150 climb and a 500 drop, [simplepaths.lua:47-48](lua/entities/terminator_nextbot/simplepaths.lua#L47-L48). That's what `segTypes` is for. |
| A look that stops at a shortcut share, or a line something holds the body along, `LineLooksWalkable` | A fairly straight plan never got under the share, and the air beside a wall or over a narrow valley held a climber, so every look ran to the end of the plan, across valleys, off buildings, behind them. The plan straying from the line is what stops a look now. |
| Reached by 3D distance, 100 units | A short ladder's top is within 100 of its bottom, the climb gets skipped. The pathfinder's `ReachedPoint` checks the floor. |
| The plan's `how` for the movement type | The engine segment's `how` is the direction of travel, 0 to 3 or 9. The movement type is `type`. |
| Keeping `SimplePathTo` beside `PathTo` | A third follower. Its route code moves into the navmesh pathfinder, Glee's skeleton moves to `PathTo`. |
| The engine's ledge climbing | No terminator uses it. Don't ask again. |
| Today's build, orphan check, A*, then the flood | Three walks, two over the wrong connections, see Found while planning, and two counters for us being the island. |
| A* backwards only, goal to us | Islands at the goal fail fast, but partial paths break, a search cut short ends nearest us, somewhere we can't get to. Every bot can be cut short, `mostBuildSeconds`. |
| The orphan check first, fixed to walk the connections in, then A* | Works, gets the islands right. Meeting in the middle does that and halves the blob. |
| The orphan check run alongside A*, step for step | Saves nothing unless the two meet. Forward work on an island goal is wasted. |
| The orphan check as the meeting point, without costs | The last 700 units ignore the flank costs near the enemy, `FlankAroundEasyEntraceToThing`. The flank's undone. |
| Islands worked out for the whole navmesh ahead of time | Both patchers edit the navmesh live, so it's all wrong after one patch, and it takes a copy per jump height. Regions get round both, small enough to rebuild one at a time, and the climb's on the crossing. |
| Bots sharing one walk over the regions | Aimed at one bot it's a fifth to four fifths of the crossings, and about 1.4ms. Sharing needs a key for everything that prices it, and care that two bots never move it on at once. |
| Regions that know their usual ground, crouch, narrow, wide | Made no difference to how much got searched. |
| Terminators on the routes, or navareas as a routes body | They path on the navmesh. A routes body traces for ground the navmesh already knows. |
| Regions with a builder of their own, beside the routes' | The routes and the footholds already had a copy each. |
| A list of kinds in the regions system | Every new one would mean editing it. |
| Bots building the regions they need | A dropped coroutine leaves one half built, and two bots build the same one. One builder doesn't. |
| 1500 unit cubes | Fewer crossings, but flanks came out worse on most maps, and crossings turned out cheap. |
| Crowding strong enough to keep bots out of bases | It's a guess at which way goes better, not a wall. A strong weight sends bots on long detours over a count that's rough to begin with. |
| Leaving npcs, players or map props out of the count | A battle's as good a reason to go another way as a pile of props. |
| Checking every "no" with a real search, and rebuilding what was wrong | Machinery for the 1%. The 60 seconds already forgets a wrong one. |
| Crowding as a heat layer, or any tally per navarea | Navareas are too small and granular. It's one number on the region, not a copy on every area inside. |
| Dropping `MaxPathingIterations` | It rested on the new search never going wrong. There's always a map or a goal nobody expected, the cap is what bounds it. |
| Fodder take the first meeting, everyone else searches to the proof | Two rules where one number does. `mostPathsCompared`, 1000, 25 for fodder, with the proof still stopping it early. |
| The meeting count on each class, `ENT` | Tuning that belongs with the build's other numbers. The pathfinder's `cfg` holds it, one place, read off `IsFodder`. |
| A cost bound on meeting, stop once nothing's more than 10% cheaper | Needs an honest lower bound. Our estimate's a grid walk, it overshoots. |
| Every bot refuses blocked areas, like the engine | Bots with fists bash doors. Refusing turns a walk up and bash into a fail and a detour, a change players see. |
| Every bot walks through blocked areas at a price | Bots without fists, the csoldiers, have nothing to open a door with. They'd walk up to it and stand there. |
| Fists bots get stuck at the door, then bash, like today | The plan knows which crossing is the door, `PathWalk` bashes on arrival, no stuck clock needed. |
| Walking paths with `GotoPosSimple`, a point at a time | It's a point to lazily walk toward, and props where there's no navmesh. A path has things further along it to think about now, the next crossing's gap, the area after, past the blocker. `GotoPosSimple` sees one point. |
| `GotoPosSimple` with a settings table, for walking paths | A switch for every point guess, jump up at it, leap at it, and every path fact pushed in from outside. Wiring overriding decisions made in the wrong place, and it hides a hard block by just returning. |
| One copy of the jump decision, merged | Lazy point walking and path walking decide jumps for different reasons. The machinery that moves toward a point can be shared, the deciding can't. |
| `PathWalk` always walking after the task | A task's own `GotoPosSimple` the same loop used to win, it came after `ControlPath2`. `GotoPosSimple` pauses the plan for 0.15s, `PathWalk` steps aside meanwhile. |
| Writers of `overrideMiniStuck` calling `PathStartUnstucking` | Other bots' fists set it on us, and other people's code might. The terminator side reads the field, like today. |
| A crouch phase for crossings into crouch areas | `ShouldCrouch` already crouches for anything that moves the bot, and the vent jump is in the air steering both share. |
| No swim type, the swim phase whenever we're in water | The follower would look past water and back off through it. A crossing type is how it knows. |
| Swimming only when fully under, like today | It bobs at the surface, gravity on at 2, off at 3. |
| Gravity fully off at the surface | Turned down, not off, it settles at the surface. |
| Bots that can't swim swimming | They wade the bottom and sink like a stone, on purpose. |
| Swimming in a plan of its own | It's crossings, costs and a phase of the walker, it's this plan. |
| One stuck clock | Short, it calls a slow approach stuck. Long, a wedged bot waits 10s. Wedged and getting nowhere are two clocks. |
| A segment cap, like the engine's 256 | Too short for big maps. Readers that need less read less, nothing caps the plan. |
| Checking every area ahead when the navmesh changes | Both patchers edit all the time. A scan of the whole plan per edit per bot, and rebuilds for areas we may never reach. Only a range ahead is checked. |
| Unreachable memory shared by every bot | Unreachable is from where we stand. A bot on the roof can get to the roof. |
| Adopting inside `PathNeedsBuild` | A question that changes things. `PathTo` is "get me there", it takes a plan it can. |
| Adopting inside `PathBuild` | Flankenemy and stalk restart for a fresh flank each time, they'd be handed the old one. `PathBuild` always builds, like `SetupPathShell`. |
| `PathBuild` waiting out the build throttle | `SetupPathShell` never did. Only `PathTo`'s repaths wait. |
| An unstuck carried over a task switch | That's `isUnstucking`, the old escape path's hack. Unstuck count is per bot and flags are shared, a new plan still goes round and still gives up. |
| A plan kept after arriving | Readers take it for one still going somewhere, anger, allies' flanks, intercepts. Today arriving throws the path away. |
| A costs table in the request, worked out every think | A nearest area lookup and a walk over allies per think, today paid per repath. `buildCosts` runs when the build does. |
| `PathNeedsBuild` gating the cost work in each task | Wiring in every flanking task. `buildCosts` is one field. |
| `flankFallback`, a plain build when the flank fails | Flank costs only price, never refuse. A flanked build fails only where a plain one would, the fallback was a second failure. |
| `plan.fellBack` | Nothing to report, see `flankFallback`. `plan.flanked` says what tasks ask, did it flank. |
| `"midair"` reaching the task | Says nothing about the goal. Seven tasks gave up and perched on it. |
| `lookAlongPath` from the request's copy | Tasks change it every think, `not IsSeeEnemy`. |
| `PathWalk` using `GotoPosSimple` to detour | It'd pause the plan against itself and skip its own loops. |
| `PathWalkWhenBusy` approaching one point till the next loop | Loops span ticks, it'd stall at the corner. Today `Update` moved on meanwhile. |
| `PathGoalToleranceFinal` on every class | Most only restate a normal body's 50, the big ones their size. The pathfinder works it out from the hull. |
| No override for the hull tolerance | Supercop wants 35. |
| Supercop's tasks passing `tolerance = 35` each request | Wiring in every task of the class. |
| `ReachedGoal` by `ReachedPoint`'s same floor rule | A goal on a table would read off the navmesh. 3D, as today. |
| Tasks keeping `data.Unreachable` | The plan already remembers failing, per goal, till its cooldown. The flag never cleared, one failure ended a chase for good. |
| Tasks keeping `givenItAChance` | It waited out the build throttle, a task couldn't build and read that as failing. `"waitingToBuild"` says what's happening. |
| `"failed", "otherTasksPlan"` while the build throttle waits | A task switch right after a build fails, a wander gives up. Today the new task walks the old path. |
| A failed plan waits out its cooldown whatever the goal does | The fail was about that goal. A chase whose target stepped off the roof stands there for seconds. |
| `"changed"` and `"cancelled"` reaching the task | Neither says anything about the goal, a wander would give up on them. |
| Backing off from `headingIndex` | It's ahead of us. The strider walked forward into what it was stuck on. |
| `passedIndex` by areas, or by reaching each point | A look cuts past the points between, they're never reached, and a big vehicle has no areas. The nearest leg covers both. |
| Repath rows of the strider's own | Two sets of numbers for one thing, they drift. It uses the shared ones. |
| The strider's look settings on terminators | Corner by corner over a string with a point per portal. Too slow, and it'd cut into walls. |
| A failed plan adopted by the next task | It fails on the spot for something it never tried. |
| `buildStartedAt` in `CurTime()` | `NavAreasChangedSince` compares against `SysTime()`. After any edit it'd say changed forever. |
| The follower flags `segKeys[headingIndex]` | Looking ahead puts `headingIndex` several crossings past the one we're on. `passedIndex + 1`. |
| A side refusing a blocked area remembers nothing | Going backward it reaches the blocked area, then refuses what's into it. Touched, not refused. |
| A bot shut in by a locked door is the island | Keep it simple, doors open. Touched a blocked area, nothing's remembered, never the island. |
| Dropping the acceleration excuse | People make static bots with `AccelerationSpeed = 0`. Kept, as a `PathPause` from the terminator side. |
| The follower checking acceleration itself | The follower only pauses for `PathPause`, excusing a busy body left it stuck in a loop of being busy. |
| The surface counts as swimming whenever we're off the ground | Waist deep is level 2 too, a jump there floats. Only once it's been under. |
| `IsUnderwater` for swim crossings | Water 1 unit over the floor counts, puddles. Deep enough is from the surface. |
| Per segment memory on self with `CurTime()` timers | A timer guesses how long a crossing lasts, it runs out halfway along a vent, or lingers past it. Segment data goes with the crossing. |
| One `segData`, keyed by segment position, today's | One crossing at a time, "this and the next" can't be written, and it needs code to notice the change. |
| A segment data table made for every crossing at build | 2000 tables per long plan, nearly none written. Made on first ask, never by reading. |
| Segment data carried over to a new plan | It's only for this path. A new plan starts empty. |
| Sorting crossings into `type` apart from the cost generator | Two sets of thresholds for one question. The cost generator already sorts them to price them. |
| A phase each for gap, falling down and climbing up | `MoveAlongPath` does them in one branch. One jump crossing phase. |
| `PathWalk` skipping for a leap or `GotoPosSimple` apart from pausing | Walking stops, the clocks don't know. A task calling `GotoPosSimple` with a plan gets called stuck. Everything that takes the body pauses the plan. |
| `AreaIsOrphan` rewritten as the backward side alone | Every caller asks whether we're the island, the build already says. Moved as it is. |
| One shared helper for everything that expires | Keys, scope and tiers all differ. Two lines of `{ [key] = expires }` each beats wiring. |
| One phase runner for all the types | Ladders and swimming share nothing past landing. |
| One "where am I" in place of `m_NavArea` and `GetTrueCurrentNavArea` | Different questions. A bot on a prop builds from where it last stood, not the nearest floor. |
| The build throttle and the fail cooldown as one wait | A goal that moved skips the cooldown, not the throttle. |
| `term_LastApproachPos` and `plan.approachPos` as one | `PathWalk` approaches avoid spots and takeoffs, not only what the follower picked. |


## Found while planning

Raise, don't fix in the rewrite.

- [motionoverrides.lua:1480](lua/entities/terminator_nextbot/motionoverrides.lua#L1480), `GetJumpBlockState`'s filter is `{ enemy, self }`. With no enemy that's `{ nil, self }`.
  Worth checking in game whether the trace still filters us out. If it reads the filter in order, it stops at the nil.
- [pathoverrides.lua:1772](lua/entities/terminator_nextbot/pathoverrides.lua#L1772), `generatorHack`. Two areas joined by a two way connection and a ladder, bots always take the connection, never the ladder. Seen in game, worst on ladders taller than death height.
  A* can pick the ladder, but `:Compute` only gets the list of areas, which way was meant is lost. `generatorHack` ignores the `ladder` it's handed and prices both at 1, [pathoverrides.lua:1803](lua/entities/terminator_nextbot/pathoverrides.lua#L1803).
  The engine tries walks before ladders, [nav_pathfind.h:176](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/nav_pathfind.h#L176), and only swaps for something cheaper, [:370](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/nav_pathfind.h#L370). The walk wins every tie. From the SDK 2013 source.
  Going up, a climb over jump height gets built as a climb, and the bot's stuck at the bottom.
  The rewrite fixes it, A*'s ladder is on the crossing and `:Compute` goes. With `term_pathfollower 0` it stays.
  To fix it sooner, `generatorHack` reads the ladders `Astar` hands back and prices the walk sky high where A* picked one. Don't refuse the walk, the engine won't climb a ladder that exits behind, [:261](C:/Users/Owner/Documents/source-sdk-2013/src/game/server/nav_pathfind.h#L261), and those would lose their path.
  Fixed, bots use ladders more, not just past death height. A plain 500 drop is about 1250, ×2.5, its ladder 950, ×1.5 plus 200. The base terminator climbs down some it jumps past today.
- [pathoverrides.lua:2153](lua/entities/terminator_nextbot/pathoverrides.lua#L2153), the comment says `reallystuck_handler` teleports or removes. It never removes.
- [aicore.lua:35](lua/entities/terminator_nextbot/aicore.lua#L35), `clearSearchState` doesn't clear `m_PathBuilding`. A motion coroutine dropped mid build leaves it set, and `PathFollow` never builds again, it thinks someone else's build is on.
  Clear it there. Builds only ever run on the motion coroutine, the priority one has no `onDrop`.
- [pathoverrides.lua:1826-1836](lua/entities/terminator_nextbot/pathoverrides.lua#L1826-L1836), an area removed mid build, `"fail4"` or `"invalidEnds"`, goes down the same road as no way there. Unless the goal's own area went, build step 21, the goal gets flooded as unreachable for 60s.
  The area patcher is guarded, `IsLivePatching`. The following patcher never sets it, so its edits mid build look like it can flood a reachable goal. Not seen in game.
- [pathoverrides.lua:855](lua/entities/terminator_nextbot/pathoverrides.lua#L855), a goal with no area within 2000 units says `"blocked4"`, remembered unreachable. It was never tried.
- [pathoverrides.lua:904-914](lua/entities/terminator_nextbot/pathoverrides.lua#L904-L914) and [pathoverrides.lua:1995-2009](lua/entities/terminator_nextbot/pathoverrides.lua#L1995-L2009), two counters for one case, a bot that can't build from where it is. `setupPath2NoNavs` over 4, off the navmesh. `term_ConsecutivePathFailures` over 15, or 5 and on an island. One counter would do, the navmesh pathfinder only needs one.
- [shared.lua:1530](lua/entities/terminator_nextbot/shared.lua#L1530), `beatUpEnt` passes `forcePath` as `SetupPathShell`'s `isUnstuck`. It gets past `"blocked3"`, and a fail sets `overrideVeryStuck` if we're unstucking. Intended?
- `OnFinishBuildingPath` has no listener in any of our addons.
- [shared.lua:441-473](lua/entities/terminator_nextbot/shared.lua#L441-L473), `AreaIsOrphan` floods out from the goal over the connections out of each area, keeping the ones that connect back. It never looks at one way connections in, `GetIncomingConnections`.
  A goal you can only drop into, a pit, a dumpster, with less than about 271×271 of floor, is called an island. A* never runs and it's remembered unreachable for 60s. Read in code, not seen in game. Meeting in the middle fixes it.
- [pathoverrides.lua:778-844](lua/entities/terminator_nextbot/pathoverrides.lua#L778-L844), `FloodMarkAsUnreachable` walks the connections out of the goal too, so what it remembers is a guess.
- We're the island, an elevator shaft, and forward A* runs out at once, `"fail6"`. It's the goal's surroundings that get flooded, build after build, until 5 failures in a row think to check us.
- [pathoverrides.lua:2082](lua/entities/terminator_nextbot/pathoverrides.lua#L2082), each remembered unreachable area starts its own `timer.Simple( 60 )`. A 2000 unit flood is hundreds.
- [terminator_paths.lua:895](lua/autorun/server/terminator_paths.lua#L895), `Paths.Release` clears the plan. This plan keeps it, see Adopting. Step 4.
- [shared.lua:1832-1844](lua/entities/terminator_nextbot/shared.lua#L1832-L1844), `markAsWalked` starts a `timer.Simple( 60 )` per area, per bot, as it walks. Outside pathing. Same fix as the corridor, one table of when each stops.
