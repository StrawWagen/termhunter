# Path rewrite plan

Where pathing should end up: one plan per bot that we own, one local mover, and tasks that only say where to go.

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

The task still decides where to, and when a new path's worth it, by when it moves `pos`.
That's task logic, it stays in the task.
Everything between "go here" and "it worked, or here's why not" moves into pathing.

Walking a path is plan A, not the only way a bot moves.
The map will always surprise us. When there's no path, the bot drives itself, `GotoPosSimple` for the terminators, the greedy picker for the strider.
That's a lot of why they feel alive, it stays.
One plan per bot is because building one is expensive. If that ever gets cheap, more than one is on the table.

The follower's half that knows no map exists, `autorun/server/terminator_paths.lua`, `terminator_Extras.Paths`.
Big vehicles walk their routes with it first, through `terminator_bigvehicle/sv_routepathfinder.lua`.
The terminators plug the navmesh in as a pathfinder of their own, see Pathfinders there, they don't write a second follower.
What's only the navmesh's, the `how` phases, ladders, `GotoPosSimple` as the mover, bashing, the shared flags, stays theirs.
Everything moves to a coroutine. The strider has, its body, feet, brain and hunt are each one, see the big vehicle base.
A pathfinder's `Build` yields like the terminator's A*, the big vehicles' routes do, and `PathBuild` blocks like `SetupPathShell` does.
A plan only takes what its build found once it's done, the old one's followed till then, and the task ending meanwhile throws it away.
Nothing steers for a coroutine that's behind there, the body's a coroutine of its own, and it asks for `whileBuilding = "keepOld"`. Steer, below, is the terminator's way, for as long as its motion coroutine does both.

The current system is a hack perfected.
It works, and every odd piece of it is there for a reason.
This plan keeps the reasons, and moves them somewhere they don't leak into every task.

Every bot we own moves to the new API: this addon, the csoldiers, the zambies, the homeless, supercop and Glee's.
The old API stays only for other people's bots, in `deprecatedhelpers.lua`.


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
| Failure side effects | Failed paths on maps with tens of thousands of areas were lag spikes, over and over. So failures flood unreachable areas, share them between fodder, and count toward `overrideVeryStuck`. When a path fails and the orphan check met a blocked area, that sets `encounteredABlockedAreaWhenPathing`, which is how bots find locked doors to bash. | Effects tasks never see, but rely on. |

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
| `GetJumpBlockState`, `PosThatWillBringUsTowards` | The world isn't the navmesh. Props, doors, debris, krangled stairs. These look at what's really in front of us: clear, small enough to hop, or blocked so find a way round. `PosThatWillBringUsTowards` tries a prop's corners, a step aside, feelers and a jump over first, then falls back to random hull traces. | Called from both `MoveAlongPath` and `GotoPosSimple`, each deciding when its own way. |
| Obstacle avoid, `m_PathObstacleAvoidPos` | A spot off the path to get round a blocker. Drop downs use it too, droptypes are over generated, so it finds a way down that isn't straight. | A branch that takes steering away, and often ends in a repath. |
| `airCandidates`, `MoveOffGroundTowardsVisible` | Mid air, the path's next area flips as we fly over it. So we steer at the first of nine candidates we can see, each added for some jump shape. The setpos crouch jump gets bots into vents. | Guessing where we meant to land. |
| Ladders driven by hand, gravity off | The engine marks ladder segments, nothing climbs them for us. So we snap on, turn gravity off, set velocity along it. | With gravity off, a bot whose coroutine is busy elsewhere hangs in the air. So `TermHandleLadder` is called from `whenBusy`, `nextNewPathIsGood`, `CanDoNewPath` and `EnemyAcquired`, and `HandlePathRemovedWhileOnladder` runs every tick. Mid build the path is invalid, `TermHandleLadder` finds no segment and does nothing, and we get dropped. Every exit kills the path, gravity comes back on a `timer.Simple( 0 )`. |
| Leaping, `TryLeapAlongPath`, `JumpToPos` | `Term_Leaps` bots jump to a point further along the path. | Skips segments, the follower has to catch up on landing. While `m_JumpingToPos` is set, `MoveAlongPath` and `GotoPosSimple` both do nothing. |
| Catch up and fell off checks | After a jump we can land past our goal, or below the path. | Two more invalidations. Falling off also sets `terminator_FellOffPath`, which anger reads. |
| Repathing by killing the path | The follower can't build a path, only a task can. So when it needs a new one it invalidates, and the task's next `primaryPathInvalidOrOutdated` builds one. `MoveAlongPath` does this in 9 places: navmesh changed, transient area, fake drop gap, caught up, fell off, three obstacle avoid outcomes, and the hole detour giving up. `ExitLadder` does it too, and sets `needsPathRecalculate` as a second way of asking. | The bot stands still for the build. A task can't tell "the follower wants a new path" from "the path failed". Some read a dead path as failure, like the "my path doesn't exist" check at [shared.lua:6549](lua/entities/terminator_nextbot/shared.lua#L6549). |
| Two movers at once | Some things have to move the bot while a task is also following. | Each has its own lock. `beatUpEnt` steers with `GotoPosSimple` and sets `blockControlPath` for 0.15s so the task's `ControlPath2` doesn't fight it. `reallystuck_handler` walks from the priority coroutine and holds repaths off with `nextNewPath`. `StopMoving` and the zambie call use `RejectPathUpdates` to stop `Update`. |

### Getting unstuck

There are layers, and only one is about the path.

| Layer | What it does | After |
|---|---|---|
| `StuckCheck`, `OnStuck` | Inside geometry, finds a clear spot nearby and teleports there. | Stays, it's not about the path. |
| `HunterIsStuck` and the backwards unstuck, in `ControlPath2` | See below. | Rewritten, see Stuck, flags and unstucking. |
| `reallystuck_handler` | Watches `overrideVeryStuck`. Walks to a freedom spot, then teleports or removes. | Stays, reads the follower's progress. |
| `overrideMiniStuck` | Doors that hit us, stale doors, the fists. Forces `HunterIsStuck` to fire. | Stays, as "stuck now" on the follower. |
| `terminatorStucker` | Beartraps. Stops following entirely. | Stays. |

How `ControlPath2` gets us unstuck today:

1. **Notice.** Five position samples, taken every 0.25 to 0.55s while there's a path. Stuck when the last few are within 20 units of each other, 2D, or 3D on a ladder, and we're away from the path's start and end. `overrideMiniStuck` and a beartrap skip straight to stuck.
2. **Flag.** Every connection from our area on the side the path heads, plus the engine's current goal area to the next path area. Broad on purpose, the "current area" here is a guess.
3. **Bash.** With fists, beat up whatever's blocking us first. Nothing follows the path while that runs.
4. **Back up.** Flood 1000 units, score areas behind us, away from the path's end, highest. Then a full `SetupPathShell` to a random spot in the best one, up to 4 tries. Skipped after `OnHardBlocked`, that stuck only flags and bashes.
5. **Escaped** at 200 units out in a new area, on arriving, or after 10s. Then a plain `SetupPathShell` to where we were going, no flank costs, default tolerance.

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
Today the only thing that flags is step 2 above.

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
- **Zambies.** `GetPath():GetEnd():Distance( toPos ) > DuelEnemyDist` to tell a path that won't get there. That's `plan.status == "partial"`.
- **Supercop.** `GetEnd()` near the enemy to tell the path's still current. That's `WantsGoal`.
- **Every flanking task.** Flank, then a plain `SetupPathShell` if that failed. That's `flankFallback`.

### Pathing without a path

`GotoPosSimple` is called 18 times by tasks.
`SimplePathTo` is string pulled corners with a `GotoPosSimple` at each.
Glee's big infernal skeleton chases with it, and it works.
That's the local mover this plan builds on.


## The shape of it

Three things, today tangled in one call chain.

1. **The request.** Where to, how close, how to weigh the way.
2. **The plan.** The route, and what each step of it is.
3. **The follower.** Think, Steer, and one local mover underneath both.


### 1. The request

One plan per bot. A bot has one body.

```lua
myTbl.PathTo( self, myTbl, request )                 -- every tick, the three below in one, arrived is at request.pos as it is now
myTbl.PathWantsGoal( self, myTbl, parentTask, pos ) -- no plan of ours, failed and cooled down, or pos is far enough from the goal
myTbl.PathBuild( self, myTbl, request )              -- builds a new plan, blocks like SetupPathShell does
myTbl.PathFollow( self, myTbl, parentTask, goal )    -- "moving", "arrived", or "failed", and a reason
myTbl.PathStop( self, myTbl )
```

`parentTask` is the asking task's data, the table its callbacks are handed. The plan's that task's, by its `myTaskName`, so nothing has to spell the name twice.

The request is copied when it builds, so a task can keep one and change its `pos` every tick:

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
It goes into `locoData` when the build starts and goes away with it.
Kill the coroutine mid build and nothing is left behind.
The cost generator doesn't change.

`Follow` from any task but the parent gets `"failed", "notMine"`.
When the owning task ends, the task runner releases the plan.
`endTask` in `terminator_nextbot_base/tasks.lua` is the one place every task end goes through, `TaskComplete` and `TaskFail` both.
Released, it stops steering, but stays readable to allies until something replaces it.
A task can end from the priority coroutine while the motion coroutine is mid build on its request. Releasing cancels that build.

**One mover at a time.**
Anything else that moves the body takes it from the plan, and gives it back.
`beatUpEnt` closing in, `reallystuck_handler` walking to freedom, a leap, `StopMoving`.
`myTbl.PathHold( self, myTbl, seconds )` pauses following, the plan keeps its place.
That replaces `blockControlPath`, `nextNewPath` used as a lock, and `RejectPathUpdates`.

**The follower never kills the plan to ask for a new one.**
It runs the same request again, the task keeps getting `"moving"`.
Every invalidation in "Repathing by killing the path" becomes that.
Only the task, or `PathStop`, ends a plan.

The follower marks the plan outdated, and builds from one place, the top of `Follow`, into a fresh plan swapped in when it's done.
It doesn't ask the task instead. A task asked would pick its goal again, see "Tasks own repathing", a wander would wander somewhere new.
Someone else's build already going, `Follow` leaves it be, it'll replace the plan anyway.

`WantsGoal` is today's `primaryPathInvalidOrOutdated`, distance bands and all.
Intercept and the like hold `pos` still until their own condition says move it.

Fail reasons:

- `"unreachable"`, flooded and remembered, `OnPathFail` ran. `plan.blockedArea` says the orphan check met a blocked area, the locked door check reads that.
- `"known"`, already remembered as unreachable, didn't build. Today's `"blocked4"`, `OnPathFail` doesn't run.
- `"offnav"`, we aren't on the navmesh, or the goal isn't
- `"midair"`, didn't try, we're falling
- `"cancelled"`, something else stopped the build, says nothing about the goal
- `"stuck"`, the unstucker gave up
- `"notMine"`

A plan that only got close says so, `plan.status` is `"found"` or `"partial"`.

While unstucking, `Follow` says `"moving"`, and `plan.unstucking` is true.
A `PathBuild` from the parent task then replaces the request we go back to, it doesn't build over the top.
That's what `"blocked3"` was for.


### 2. The plan

Built from the A* corridor.

```lua
plan.segments[i] = {
    area = area,
    portal = { a, b }, -- the edge we cross into area, inset like simplepaths does
    how = "walk",      -- walk, step, drop, gap, climb, ladder, crouch, swim
    takeoff = pos,     -- gaps, drops and climbs only
    landing = pos,
    ladder = ladder,   -- ladders only
    distance = n,      -- along the plan to here
    curvature = n,     -- how hard it turns here, for run and walk
}
plan.index = i -- the segment we're crossing into, kept by the follower
```

A* records how it got to each area, the ladder included, so nothing has to find it again.

`how` starts from the navmesh.
Height change, ladders, water, whether the two areas touch, and the attributes that change how we move:
jump, no jump, stairs, crouch, cliff, stop, transient.
The navmesh lies the same way it always has, so the gap checks stay.
They run once per segment as it comes into range, correct `how`, `takeoff` and `landing`, and are kept.

Corners are string pulled a few segments ahead with simplepaths' `pullString`, cached until we pass one.
Never the whole path per tick.

The plan answers everything the readers above ask, without scanning.
The next area is `segments[index + 1]`. Then the end, length, length left, halfway, position at a distance, areas along it.

A new plan replaces the old one when it's ready, not when the build starts.

The navmesh can change under a plan, the area patcher and the following patcher both edit it live.
The plan remembers when it was built. When `NavAreasChangedSince` says areas changed, it checks the segments ahead, and runs the same request again if one's gone.


### 3. The follower

**One local mover, `GotoPosSimple`.**
It already does what walking needs, on the ground and off it.
Jumping up to a goal above, leaping, swimming, `GetJumpBlockState`, stepping aside, feeling around with `PosThatWillBringUsTowards`, steering mid air, looking at what's blocking us.
`SimplePathTo` already proves corners plus `GotoPosSimple` works.
`MoveAlongPath` already hands it the obstacle avoid and the hole detour.
`MoveAlongPath`'s own copy of the jump and blocked handling goes. One copy, the one every pathless task uses too.

It does things `MoveAlongPath` doesn't, that a path walk shouldn't get by accident:

- moving slow, it turns to look at what's in front of it, and stops aiming at the enemy for a moment
- it only jumps up to a goal above while angry
- fodder only check `GetJumpBlockState` on a quarter of calls
- `Term_Leaps` bots leap at the goal when they can't walk straight there

The follower calls it with its own settings, a table, so each of those is a choice.
`GotoPosSimple` already has 4 arguments, so this is where it moves to one table.

**Think** runs in the motion coroutine.
It runs the current segment's `how`, and a walk is just `GotoPosSimple` at the next corner.
It annotates segments as they come into range, and watches for stuck.

**Steer** runs every tick in `whenBusy`'s slot, while Think's loop hasn't come back round.
It calls `loco:Approach` at whatever Think last approached, and moves the index on. No traces.
What Think last said lasts two finished loops, the same as the demand counter now.

On walks `Update` is all the steering we have, so Steer and Think take on all of it.
Picking the next corner and moving it on, Think's `pullString`.
Getting round small things, `GotoPosSimple`'s `PosThatWillBringUsTowards`, in place of the engine's feelers.

`whenBusy` skips any tick whose last yield was A*'s.
Steer can't, the ladder climb and building while moving both need it every tick.

Each `how` beyond walking is a small state machine with named phases:

- **gap**, approach the takeoff, jump with the height the gap needs, steer at the landing, landed
- **drop**, approach the edge, find a way down if it isn't straight, fall, landed
- **climb**, approach, jump, landed
- **ladder**, see Ladders
- **crouch**, crouch through, the setpos crouch jump for vents stays
- **swim**, `MoveOffGroundTowardsVisible` as now, jump out when there's floor above

In the air, the plan knows where we meant to land, so it's the first thing we steer at.
`airCandidates`' other slots stay behind it, for jumps that didn't go to plan.

The index moves on when we're within tolerance, or past the portal and `CanWalkLineTo` says the next corner is clear.
That's what `detourAroundHole` was fixing.

After a leap, a ladder dismount, or a fall, the follower finds its place again.
The furthest segment ahead whose area we're in, or "fell off", and the same request goes again.

**Stuck**, see Stuck, flags and unstucking.

A blocker in the way is `GotoPosSimple`'s problem, every tick, same as now.
One it can't get past makes a detour waypoint in front of the plan, with a timeout, instead of a branch that takes over.


### Stuck, flags and unstucking

A full rewrite of the backwards unstuck.
Unstucking is a phase of the follower, not a second path.
The task never sees it, it just keeps getting `"moving"`.

**The flag goes on the segment we're failing.**
The plan knows it, `segments[index]` into `segments[index + 1]`, ladder and all.
So no guessing, and nothing beside it gets flagged.
The flag store, its tiers, timeouts and sharing don't change. Only who calls it and with what.

What flags, each the moment it knows:

- **Hard blocked.** `GotoPosSimple` can't find a way past what's in front of us, `PosThatWillBringUsTowards` came back empty. Today that only speeds up the stuck check.
- **A `how` phase failed.** A gap that landed short or below, a climb that didn't make it, a drop with no way down, a ladder we couldn't mount or get off.
- **Stuck.** Distance left along the plan hasn't dropped for a while, how long scaled by the segment's length and its `how`.
  A new plan to the same place keeps the clock, the pathfinder's `SameGoal` says what's the same place. A goal that keeps moving somewhere new, a chase, starts it over each time.

Two failures on the same connection make it super bad, same as now.

The side-wide flagging stays only for when we can't place ourselves on the plan.
That's the case it was built for.

The plan knows the pair was a real edge, A* crossed it, so its flags skip the `IsConnected` check.

Flags from one bot reach the others' costs straight away.
Their plans don't notice until they get stuck there themselves.
A plan could watch for a flag on a segment ahead and run the same request again, like it does for navmesh edits.
That's a behaviour change, and a horde repathing at once is a lag spike, so it's an open question.

**Unstucking.** A small state machine on the plan, `plan.unstucking`.

1. **flag**, as above
2. **bash**, if something bashable is in the way, `beatUpEnt` as now, for up to 3s. Fists only, like today.
3. **back off**, walk back over the segments we just crossed. We know they're walkable, we just walked them. Only walks and steps, stop at the first drop, gap, ladder or climb, those only go one way. About 200 units, or into a different area, like today. With nothing to walk back over, a fresh plan or a teleport, flood for a spot behind us like today, and `SimplePathTo` it, not a full path.
4. **build again**, the same request, costs, flank and tolerance included, from where we are now. The flags push it round.
5. **give up**, the build fails, or we've had to get free too often too quickly. `Follow` says `"failed", "stuck"`, `overrideVeryStuck` is set, `reallystuck_handler` takes it from there.

No `SetupPathShell` for the escape, so no `OnFinishBuildingPath` or `OnPathFail` for it, and nothing to block.
`ReallyAnger( 10 )` stays, on starting to get free.
`overrideMiniStuck` and `OnHardBlocked` go straight to flag. A beartrap pauses following, it isn't stuck.
Allies can still read the plan while we're unstucking, it's still where we're going.

`isUnstucking` stays set while unstucking, for other people's bots. Ours read `plan.unstucking`.


### Ladders

A ladder is a segment, `how = "ladder"`.
The segment knows the ladder, which way we're going, and the area A* chose to leave into.
A ladder's top can exit forward, behind, left or right. Never assume forward.

- **approach**, walk to the mount point, on the ladder's line, out by its normal
- **mount**, snap on, gravity off
- **climb**, velocity along the ladder
- **dismount**, the clear spot trace `ExitLadder` does now, a push toward the exit area, gravity back on
- **landed**, find our place, on to the next segment

The climb is only a velocity, so Steer runs it every tick, building or not.
That's what keeps a bot from hanging mid ladder while its coroutine is busy.
Every call there today to keep the climb going goes: `whenBusy`'s, `nextNewPathIsGood`'s, `CanDoNewPath`'s, `EnemyAcquired`'s, and `HandlePathRemovedWhileOnladder`.
Gravity comes back on dismount, not on a `timer.Simple( 0 )`.

Dismounting doesn't repath, the plan knows what's next. `isHoppingOffLadder` goes.

A new plan mid climb doesn't drop us.
Same ladder first, the climb carries on. Otherwise dismount at the nearer end first.
That replaces `HandlePathRemovedWhileOnladder` letting go wherever we are.

The angry early drop stays, as a dismount condition.
`terminator_HandlingLadder` stays, set on mount, cleared on dismount. Gravity, aiming, shooting and unstuck read it.


## The old API, in `deprecatedhelpers.lua`

It exists already, last in `shared.lua`'s includes. `CanStepAside` is the first thing in it.
Not `compatibilityhacks.lua`, that one fakes other addons' APIs, this is our own old one.
Nothing we own calls it once step 6 is done.

- `SetupPathShell( pos )` is `PathBuild`, its parent task a stand in, `{ myTaskName = "legacy" }`. No task ends with that name, so a legacy plan is only ever replaced.
- `SetupFlankingPath( pos, area, radius )` is `PathBuild` with flank costs.
- `ControlPath2( aimMode )` is `Follow`, returning what it returns today.
- `primaryPathIsValid` keeps lying during unstuck.
- `primaryPathInvalidOrOutdated`, `MyPathLength`, `GetPathDistanceToGoal`, `GetNextPathArea`, `getCachedPathSegments`, `GetPathHalfwayPoint` read the plan.
- `GetPath()` returns a shim over the plan.
  `IsValid`, `GetEnd`, `GetLength`, `GetCursorPosition`, `GetPositionOnPath`, `GetCurrentGoal`, `GetAllSegments`, `Get/SetGoalTolerance`, `GetMinLookAheadDistance`, `Draw`.
  Segments carry `pos`, `area`, `length`, `curvature`, `ladder`, and the engine's numeric `type` mapped from `how`.
  `GetEnd` on no plan still returns a Vector, callers don't check.
  `Invalidate` does everything `InvalidatePath` does, supercop calls it straight.
- `OnPathFail` and `OnFinishBuildingPath` fire from the same places.
- `RejectPathUpdates` and `blockControlPath` become a short `PathHold`.
- `TermHandleLadder` called from outside does nothing, Steer has the climb.


## Getting there

Each step ships alone, and each can be turned back off.

1. **A* keeps its edges. Build the plan beside `:Compute`.** Debug drawing only.
   Draw it over the engine's path, flag where `how` and the engine's type disagree.
   Run it on the maps the gap checks came from.
2. **Profile.** A plan per bot, a horde of fodder, `term_debug_pathbudget`.
   Building the plan should cost less than the `:Compute` it will replace.
3. **Readers move to the plan.** Speed, crouching, aiming, leaping, squadmates, the segment cache.
   The engine still steers. No behaviour should change, and the per tick segment scans go.
   `HunterIsStuck` flags the plan's pair, side-wide only when it can't place us. `OnHardBlocked` flags its segment.
   Flagging the right edge is the one change here players will feel, check it with the debug drawing.
4. **The follower, behind a convar.** `term_pathfollower 0/1`, flip it live, same map, same bots.
   Think, Steer, `GotoPosSimple` underneath, the `how` phases, ladders, unstucking. We stop calling `Update`, the yaw rate hack goes with it.
   The follower reruns the request instead of invalidating. Until step 5 that's the old `SetupPathShell` with the last destination, like the unstuck does today.
5. **The request API.** Build state moves onto the request. Parent tasks, the task runner releasing plans, `PathHold` for the other movers.
6. **Every bot we own moves over.** This addon's tasks, the csoldiers, the zambies, the homeless, supercop, Glee.
   `movement_inertia` first, then a flanking one, then the squad tasks.
7. **Drop `:Compute`. The old API goes into `deprecatedhelpers.lua`.**
8. **Delete the patches**, once the convar's been on by default a while.


## Building while moving

Once a new plan only replaces the old one when it's ready, a bot doesn't have to stand still while it thinks.
Steer runs while the coroutine is busy in A*, so it can keep following the old plan.
Think doesn't run then, so that's only safe up to the next segment that isn't a walk. Steer holds there.

That's a behaviour change. A flanking bot walking at the enemy while it thinks undoes the flank.
So it's on the request, `whileBuilding = "hold" | "keepOld"`, default `"hold"`.


## Risks

- **What `Update` did that we never noticed.** Steps 1 and 4 are there to find out. Ledge climbing, and its feelers getting us round small props, especially.
- **Lua steering per tick, per bot.** Step 2 measures it.
- **The long tail.** Every check in `MoveAlongPath` was some map. Keep the debug drawing good, test on those maps.
- **`GotoPosSimple` as the only mover.** It makes different jump calls than `MoveAlongPath` does today. The `how` phases cover the segments that need it, step 4's convar is where we find out.
- **Helpers that path for whoever calls them.** `beatUpEnt` paths from inside other tasks. It takes its caller's data, as the parent task.
- **Backing off over our own segments.** A walk segment can still be one way, a ramp that's only steep going up, a door that closed behind us. Backing off has its own stuck check, and falls back to the flood.


## Open questions

- Does anything rely on the engine's ledge climbing?
- Should aiming move out of pathing entirely? `lookAlong` keeps it as it is for now.
- Is `"hold"` right for every task while building?
- Should a plan build again when another bot flags a segment ahead of it? How do we keep a horde from all doing it at once?


## Found while planning

Raise, don't fix in the rewrite.

- [motionoverrides.lua:1570](lua/entities/terminator_nextbot/motionoverrides.lua#L1570), `GetJumpBlockState`'s filter is `{ enemy, self }`. With no enemy that's `{ nil, self }`.
  Worth checking in game whether the trace still filters us out. If it reads the filter in order, it stops at the nil.
- [pathoverrides.lua:1379-1399](lua/entities/terminator_nextbot/pathoverrides.lua#L1379-L1399), `buildAdjacentDatas`. When an area is both a plain neighbour and reachable by a ladder, the plain entry gets the ladder written onto it, then gets added to the list a second time.
  So that step costs like a ladder, which skips heat, flank and drop costs, and A* sees it twice.
  Step 1 records the ladder from these entries, so this has to be fixed first, or a walk gets `how = "ladder"`. Make a new entry for the ladder instead of changing the plain one.