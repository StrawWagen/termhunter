# Path rewrite plan

**Agents, read all four of these, start to finish, before you plan, answer or change anything in the path rewrite.**
They lean on each other, one on its own will mislead you. A long one comes in pages, keep going to the last line.

- PATH_REWRITE_PLAN.md, this one, where it's going, and the steps to get there
- [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md), how it works today, and what's built already
- [PATH_REWRITE_DEAD_ENDS.md](PATH_REWRITE_DEAD_ENDS.md), what got ruled out, and why
- [PATH_REWRITE_CSOLDIERS.md](PATH_REWRITE_CSOLDIERS.md), every csoldier task, rewritten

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

- [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md), how it all works now, and what's built already. Read it before deleting anything.
- [PATH_REWRITE_DEAD_ENDS.md](PATH_REWRITE_DEAD_ENDS.md), every idea that got ruled out, and what's been measured. Read it before proposing a different shape.
- [PATH_REWRITE_CSOLDIERS.md](PATH_REWRITE_CSOLDIERS.md), the csoldiers' tasks on the new API.

Once something here is built, it moves to PATH_REWRITE_NOW.md.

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
Whenever there's a flank and an enemy, `Build` adds the bubble across the enemy's easy way in round the first one, as `SetupFlankingPath` does, [pathoverrides.lua:439-442](lua/entities/terminator_nextbot/pathoverrides.lua#L439-L442).
Today `avoidThreatAreas` went on before the goal's area was set aside, so its bubbles could cover it, the lag spike [pathoverrides.lua:402-403](lua/entities/terminator_nextbot/pathoverrides.lua#L402-L403) warns of. Leaving it out of every flank fixes that.
It's a function at file scope, or a method, `myTbl.FlankRoundOtherHunters`. Never `function() end` written in the think, that's a closure every think.
A save reaches it when the task next makes its request, tasks restart constantly.

`FlankRoundOtherHunters( self, myTbl, data )` is the flank four tasks write the same way: round the other hunters' probable entrance, at 0.7 of the distance to it. Nil with no allies.

There's no `flankFallback`. Flank costs only ever multiply prices, they never refuse an area, [pathoverrides.lua:588-592](lua/entities/terminator_nextbot/pathoverrides.lua#L588-L592).
So a flanked build fails only where a plain one would too.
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
It's for standing still on purpose too, `StopMoving`. Not for a body that's trying to get there and slow about it, that's what the clocks are for.
It can't be ended early, so whoever holds it renews a short one.
`PathIsPaused` says whether it's on, `PathWalk` asks it.
The strider planted for its cannon doesn't need either. `strider.StandStill` stops asking the follower, and a gap in following starts the clock over, `followGapSeconds`.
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
That's today, `CanDoNewPath` says no, [pathoverrides.lua:2517](lua/entities/terminator_nextbot/pathoverrides.lua#L2517), and the new task carries on along the old path. Task switches right after a build are common, a chase losing its enemy.
Today that new task also couldn't build, read no path as failing, and gave up. `givenItAChance` in tasks waits a moment before believing a failure for that. With `"waitingToBuild"` it goes.

**Failing is the plan's to remember.** Tasks set `data.Unreachable` on a failed build and give up on it next think. It never clears, so one failure ends the task for good, even after the goal's moved somewhere reachable.
It's set for things that don't mean unreachable too, the `areaIsReachable` checks before building, a fail in the air, a path the follower killed.
A failed plan stays failed for that goal till its cooldown, and a goal that moves builds again. So a task reads this think's `status == "failed"`, and decides then. `data.Unreachable` goes.
Intercept and the like hold `pos` still until their own condition says move it.

A failed plan waits out its cooldown for that goal only. A goal that's moved past the repath distance, somewhere `SameGoal` says is a different place, builds as soon as the throttle lets it, a player stepping off a roof we can't reach.
Up close the repath distance is 1 unit. On its own, a player shuffling about on that roof would be a failed build every time the throttle's up.
Today the built follower waits regardless, [terminator_paths.lua:667](lua/autorun/server/terminator_paths.lua#L667). Step 4.

Fail reasons:

- `"unreachable"`, the goal's an island, or A* ran out of places to look. It's remembered, `OnPathFail` ran.
- `"knownUnreachable"`, already remembered as unreachable, didn't build. Today's `"blocked4"`, `OnPathFail` doesn't run.
- `"offnav"`, we have no last area, the goal has no area, or we got to the end and the goal's still off it, see A goal off the navmesh. Stood on a prop isn't it, our last area still builds.
- `"stuck"`, the unstucker gave up, or we're the island, see Islands
- `"otherTasksPlan"`
- `"noPlan"`, `PathFollow` with no plan at all. `PathTo` never gets it.

Three things a build can end with never reach the task, none says anything about the goal:
- `"cancelled"`, something else stopped the build. Whoever did is the one following now.
- `"changed"`, the navmesh changed under the build. The follower builds again next think, the task keeps getting `"moving"`.
- `"midair"`, it failed while we were in the air, nothing's remembered. The follower builds again on landing. Today that fail made seven tasks give up and perch.

`Build` says the reason, and how long until it's worth trying again.
`"offnav"` says little about the goal, it waits less than `"unreachable"`.

A plan that only got close says so, `plan.path.status` is `"found"` or `"partial"`.

**Partial plans.** Built already, see [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md). Keep it all through step 4.
- The navmesh knows everything already, so the terminators' pathfinder has no `Grown`, and doesn't want the build halfway along either. The same areas give the same answer, a search a horde can't afford. Its `cfg` sets `partialAgainShare = 0`.
- Release clears `partialWait`'s wait today. Once Release keeps the plan, adopting carries the wait on, and a plan dropped or replaced by another task's build clears it.
- `PathWalk` doesn't walk while it's `"waiting"`, the stuck clocks start over, same as a pause.

**Arriving ends the plan.** Today `ControlPath` throws the path away on arrival, [pathoverrides.lua:2484-2487](lua/entities/terminator_nextbot/pathoverrides.lua#L2484-L2487).
A plan left after arriving reads as still going somewhere. Anger counts a long path with no enemy, [motionoverrides.lua:681](lua/entities/terminator_nextbot/motionoverrides.lua#L681), allies flank round its halfway point, `interceptIfWeCan` reads its end.

While unstucking, `PathFollow` says `"moving"`, and `plan.unstucking` is set.
A `PathBuild` from the parent task then replaces the request we go back to, it doesn't build over the top.
That's what `"blocked3"` was for. Without it a chase, moving its goal every think, would cancel every back off.
A task switch ends the unstuck, unless the next task adopts the plan. The unstuck count is per bot and flags are shared, so giving up and going round still work.

**Tasks that don't path.** A task that stands, or drives itself, `PathStop`s when it starts, camp, watch, placeweapon, both backthehellups. Today their `OnStart` invalidates.
A task that paths straight after drops its `OnStart` `InvalidatePath`, it builds or adopts on its own.
Unless it's running away. `vehicledanger_handler` sends bots off with `movement_gotoarea`, [shared.lua:2889](lua/entities/terminator_nextbot/shared.lua#L2889), and while the throttle waits they'd walk the old plan, back toward the strider. Whatever makes a bot flee `PathStop`s first.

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
Looking ahead moves `headingIndex` to the furthest point it can head straight for, [terminator_paths.lua:627](lua/autorun/server/terminator_paths.lua#L627), several crossings past the one it's on.
So the crossing it's failing is `passedIndex + 1`, not `headingIndex`. That's what gets flagged, what segment data counts from, and where the `type` phases start.
Backing off starts from `passedIndex` too, and `Changed` looks ahead from there. From `headingIndex`, backing off walked forward.
It's whichever leg we're nearest, of the ones from the last we passed up to `headingIndex`, `movePassedOn`, [terminator_paths.lua:472](lua/autorun/server/terminator_paths.lua#L472). No areas needed, so every pathfinder gets it.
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
- the obstacle avoid, `m_PathObstacleGoal`, `AvoidPos`, `AvoidTarget`, `AvoidTimeout`, `Rebuild`, cleared in four places, [motionoverrides.lua:1899](lua/entities/terminator_nextbot/motionoverrides.lua#L1899), [1955](lua/entities/terminator_nextbot/motionoverrides.lua#L1955), [2387](lua/entities/terminator_nextbot/motionoverrides.lua#L2387), [pathoverrides.lua:50-54](lua/entities/terminator_nextbot/pathoverrides.lua#L50-L54). `m_PathObstacleGoal` only noticed we got past the segment. What's left is `detour = { pos, target, giveUpAt }`, the detour waypoint. `Rebuild` is `PathStartUnstucking` now.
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
That's also what gets bots onto a ladder between two areas you can walk between too. Today they never take it, see Found while planning in [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md).
`PathWalk` goes the way A* picked, it never works out again whether a crossing's the walk or the ladder.

`type` comes from the cost generator. It already sorts every crossing to price it: a ladder, [pathoverrides.lua:573](lua/entities/terminator_nextbot/pathoverrides.lua#L573), a climb from step height, refused at jump height, [709-736](lua/entities/terminator_nextbot/pathoverrides.lua#L709-L736), a drop from step height down, [737-758](lua/entities/terminator_nextbot/pathoverrides.lua#L737-L758), water deep enough to swim.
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
Today's engine path stops at 256 segments, see build step 17 in [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md), so these readers only ever saw the last part of a long path. Whole, they change:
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

- **`Build`**: Building a path, step by step, in [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md), in the same order, with these differences. Build step numbers are from there.
  - No area under the goal is `"offnav"`, not `"knownUnreachable"`.
  - `"blocked2"` and `"blocked3"` go, the request's always a vector, and unstucking takes the request instead, see Unstucking.
  - Between build steps 9 and 12, it picks the corridor of regions A* stays inside, see Navmesh regions.
  - Build step 6, the orphan check, and build step 22's flood stay, walking the connections into the goal, see Islands. Build step 19's counters go, A* says when we're the island.
  - Build step 7's fields are the plan's, the request's `pos` and where it started. The shims answer `GetPathPos` from it.
  - Build step 8 goes, the old plan stays until the new one's ready.
  - Build step 9's costs go on `locoData` from the request's `buildCosts`, never on self. The bot's own, hazards, damage, `AdditionalAvoidAreas`, still get added for it.
    It sets `plan.flanked` when the flank priced at least one area. `navmesh.Find` on an odd map shape can find none.
  - Build steps 10 and 11 go with the engine path.
  - A* takes the follower's `stillWanted` in place of `term_cancelPathGen`.
  - Fodder's `"fail3"` stays, a classmate remembering the goal stops the search.
  - Blocked areas, see Locked doors below. `:Compute` used to refuse them for us.
  - An area removed mid build is `"changed"`, it says nothing about the goal, nothing's remembered.
  - In the air, it still builds, today does. It remembers nothing and never says we're the island, our area lags behind us while we fly.
  - `"softfail3"`, a goal more than 25 units off its area, goes. The area it snapped to is what couldn't be got to, however far off it the goal is.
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

`Paths.Attach( ENT )` as `pathcreation.lua` loads, `Paths.Init` in `ENT:Initialize` beside `Tasks.Init`, [shared.lua:2044](lua/entities/terminator_nextbot/shared.lua#L2044).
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
Today's tasks patch it themselves, "path short and end near" checks at [shared.lua:6228](lua/entities/terminator_nextbot/shared.lua#L6228), [6317](lua/entities/terminator_nextbot/shared.lua#L6317) and [6457](lua/entities/terminator_nextbot/shared.lua#L6457).


### Islands, and giving up

**Islands.** Places there's no way into, or no way out of. Searching for one floods the whole navmesh.
Three questions, each already has something that asks it today:

- **Is the goal a small island?** `AreaIsOrphan`, before A*, 700 units round the goal. It walks the connections out of the goal, and it should walk the ones in, a pit you can only drop into isn't an island.
  Walked that way, when it runs out without meeting us, everything it reached can get to the goal and none of it can be got to from here. That's what's remembered, exactly.
  Its other callers hand it `ignoreMyNav`, they ask whether we're the island. That's the connections out, it stays as it is for them.
- **Are we the island?** A* searched everywhere, not just a corridor, and ran out having reached hardly any floor. `"stuck"`, `overrideVeryStuck` straight away, the goal isn't remembered.
  Hardly any is the orphan check's size today, less than 0.15 × 700², [shared.lua:509](lua/entities/terminator_nextbot/shared.lua#L509).
- **Is it somewhere big with no way in?** A* ran out everywhere, and we're not the island. The flood remembers 2000 units round the goal, a guess, like today. It walks the connections in too, or it's the same mistake.

A corridor running out says nothing, it searches everywhere next.

Nothing's remembered, and we're never the island, when:
- it touched a blocked area, a bot without fists. Doors open again.
- it touched a transient area its floor traces said wasn't there. They come back.
- we're in the air, see `Build` above
- it gave up first, see below

Touched, not refused. The cost generator refuses a crossing for the area it's going into, [pathoverrides.lua:613](lua/entities/terminator_nextbot/pathoverrides.lua#L613). Going backward from the goal it gets to the blocked area fine, then refuses everything into it.
And A* closes the areas it refuses, [pathoverrides.lua:1646-1650](lua/entities/terminator_nextbot/pathoverrides.lua#L1646-L1650). Those were never got to, they don't count as floor it reached.

**The connections into an area.**
Its neighbours that connect back to it, plus `GetIncomingConnections`, the one way ones, plus ladders for a bot that can use them.
Kept and shared like the neighbour lists in `navsearch.lua`, and dropped by the same edits.

**How hard a bot tries.** A dial, how soon a bot settles for a partial path.
A low one says "this bot is stupid, it doesn't need to path across the map".
Today that's `MaxPathingIterations`, connections checked. Torsos have 500, plain zambies and the csoldiers 2500, the fast, wraith, vampire and berserk ones 25000, the terminator 30000.
The rewrite keeps the dial. The name, the numbers, and what it counts can all change, if something says it better.
Other people's bots set `MaxPathingIterations`, so the old name still has to turn the dial.
It's one number for the whole build. What the corridor used up isn't there for searching everywhere after.

**Thinking too long.**
A build still going after `mostBuildSeconds` ends too, whoever's it is. That's how long a bot can stand there, not how hard it tries.
Seconds, because under load every bot gets 2 or 3 path yields a tick, [terminator_aicore.lua:76-88](lua/autorun/server/terminator_aicore.lua#L76-L88), so the same search can take a moment or a long while.

Either way it's a partial path to the nearest it got. We walk toward it, and build again from there.

**Remembered unreachable** keeps when each area stops being unreachable, not a `timer.Simple( 60 )` each. A flood today starts hundreds.
Only `areaIsReachable` reads the table then. Stalking, [shared.lua:5484](lua/entities/terminator_nextbot/shared.lua#L5484), and placing, [7750](lua/entities/terminator_nextbot/shared.lua#L7750), look in it themselves today, for anything there at all. A time that's passed is still something, they'd never go there again.
Still per bot, and per class for fodder. Unreachable is from where we stand, a bot on the roof can get to the roof.

`AreaIsOrphan` and `FloodMarkAsUnreachable` get fixed where they are, step 2, then move to `navsearch.lua`, names kept. The pathfinder calls those, never a copy.
Apart from the build, `AreaIsOrphan`'s three callers all ask whether we're the island, and nothing we own asks it that once step 6 is done:
the failure counters, [pathoverrides.lua:1951](lua/entities/terminator_nextbot/pathoverrides.lua#L1951), which go, and `movement_biginertia` after a failed path, [shared.lua:7257](lua/entities/terminator_nextbot/shared.lua#L7257), which reads `"failed", "stuck"` on `PathTo`, the build already set `overrideVeryStuck`.
And the homeless, [server.lua:1953](../homeless_nextbot/lua/entities/terminator_nextbot_homeless/server.lua#L1953), it teleports to an overlook, it reads `"failed", "stuck"` too.

**`terminator_Extras.Astar`** keeps its name, arguments, returns, and the iteration cap its `myTbl` hands it. Bots aren't its only callers.
`SimplePathTo`, and Glee's sixth sense, [sh_sixthsense.lua:787](../hunters_glee_strider/lua/glee_shopitems/sh_sixthsense.lua#L787), bring their own costs and cap. The sixth sense draws the partial path it gets when the cap runs out.
A cap ends it with a partial path to the nearest it got, like today. Their costs hand back no `type`, that's nil, ground.


### Regions of any kind

The system's built, see [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md). Still to do, when something needs it:
- Every routes body builds wherever surface points land. One strider would build the cars' too. Comes with the first car.


### Navmesh regions

Built, and bots path with them, see [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md).

1. Walk the regions from us to the goal. The ones it goes through are the corridor.
2. A* runs as it does today, and skips any area outside the corridor.
3. No corridor, or A* runs out of places to look inside it, and it searches the whole navmesh like today, with whatever's left of how hard it tries.

**Every bot gets them.** None of the search is spent going the wrong way, so each one gets further before it settles for a partial path. That's the point of them.
A bot that gives up inside the corridor takes its partial path, same as today. It doesn't search everywhere after.

They're a trick that speeds up 99% of paths. Everything A* does today stays, opening areas again included.

**A corridor isn't a promise.** Locked doors, transient areas and gaps too narrow for a big bot, A* finds those out inside it.

**In today's pathing first.** The corridor lives with A*, and the new pathfinder uses the same one, so hardly any of it's thrown away.
The engine path keeps 256 segments, counted back from the goal, see build step 17 in [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md). Regions find more long paths, so more of them would start somewhere far up the corridor.
So for as long as `:Compute` builds the path, one over 250 areas is cut there, and it's a partial path. Inferred from the SDK 2013 source, look for it in game before cutting anything.

**Cheaper to pick.** Picking the corridor is most of the time now.
- Two regions you can walk between don't need their climb, drop and ladder kept too.
- A crossing the walk's done with doesn't need its distance worked out again.
- The cost generator asks the engine for an area's attributes, width and whether it's underwater every call. Those don't change, they can be kept by area. That helps every path, not only these. Comes with its move to `navsearch.lua`.
  `SetAttributes` has to be wrapped in `terminator_navchanges.lua` for it.

`SimplePathTo` and Glee's sixth sense bring their own costs to `Astar`, they stay as they are, no regions.

**When the navmesh changes.** Built, see [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md).

**What else does this job:**

| What | What happens to it |
|---|---|
| Corridor sharing | Stays. It makes ground cheaper, it doesn't leave any out. |
| `AreaIsOrphan`, the flood, remembered unreachable | Regions don't touch them, see Islands. |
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

**What reads it.** The cost generator, one lookup, the same extra for every area in there. And the walk over the regions, so the corridor goes round it too.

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
It runs in the motion loop, right after `RunTask( "BehaveUpdateMotion" )`, [aicore.lua:324](lua/entities/terminator_nextbot/aicore.lua#L324), when the plan was followed this loop.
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
- `term_LookAtPathGoal`, it's what `lookAlongPath` sets, `Term_LookAround` reads it, [enemyoverrides.lua:966](lua/entities/terminator_nextbot/enemyoverrides.lua#L966). A weapon that `worksWithoutSightline` turns it off, [pathoverrides.lua:2463-2466](lua/entities/terminator_nextbot/pathoverrides.lua#L2463-L2466).
- `term_LastApproachPos`, what `PathWalkWhenBusy` approaches, and what `ShouldCrouch` checks a large bot can stand toward
- `terminator_FellOffPath`, anger

**`PathWalkWhenBusy`** runs every tick in `whenBusy`'s slot, while the motion loop hasn't come back round.
It calls `loco:Approach` at whatever `PathWalk` last approached, `term_LastApproachPos`. No traces.
Reaching it on a ground crossing, it moves on to the next point, by distance alone. A motion loop can span many ticks, tasks yield after following, and today `Update` kept moving on meanwhile.
What `PathWalk` last said lasts two finished loops, the same as the demand counter now.
`whenBusy` is a closure made once per bot, [aicore.lua:175](lua/entities/terminator_nextbot/aicore.lua#L175), saving `aicore.lua` never reaches it. So it only calls `PathWalkWhenBusy`, a method, which autorefresh does reach.

On walks `Update` is all the steering we have, so `PathWalk` and `PathWalkWhenBusy` take on all of it.
Picking the next point and moving it on, the follower.
Getting round small things, `PosThatWillBringUsTowards`, in place of the engine's feelers.

`whenBusy` skips a tick that ran out of time on one of A*'s yields, a `PATHING` yield sets `wasBusy` false, [terminator_aicore.lua:212-231](lua/autorun/server/terminator_aicore.lua#L212-L231).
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
  - **Wedged.** Hasn't moved 20 units, 2D, 3D on a ladder, over the last few position samples. About 1 to 2 seconds, today's `HunterIsStuck`, [pathoverrides.lua:2104-2192](lua/entities/terminator_nextbot/pathoverrides.lua#L2104-L2192). Fast, and blind to rocking back and forth.
  - **Getting nowhere.** Distance left along the plan hasn't dropped for a while, how long scaled by the crossing's length and its `type`. Slow, catches circling, which today never does.
  - Both generic, both tuned per pathfinder, the strider's slow body gets its own numbers.
  - A plan that was expensive to build makes both patient. Today an expensive path checks every 2s, not 0.2s, about 5 to 10 times longer before it gives up on it.
  - Neither ticks while we aren't trying to move, today's `loco:GetAcceleration() <= 0`, [pathoverrides.lua:2123](lua/entities/terminator_nextbot/pathoverrides.lua#L2123). People make static bots with `AccelerationSpeed = 0`, it doesn't regress.
    The follower only pauses its clocks for a `PathPause`, [terminator_paths.lua:383-392](lua/autorun/server/terminator_paths.lua#L383-L392), an excuse for a busy body once left it stuck in a loop of being busy. So the terminator side calls it every loop it has no acceleration, the follower doesn't learn about acceleration. See One mover at a time.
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

1. **flag**, as above. And `TryGeneratingAreas`, the area patcher builds navmesh where we're stuck, not while it's live patching, [pathoverrides.lua:2245-2247](lua/entities/terminator_nextbot/pathoverrides.lua#L2245-L2247). Hard blocked does it too.
2. **bash**, if something bashable is in the way, `beatUpEnt` as now, for up to 3s. Fists only, like today. The pathfinder's `OnPathStuck`, pausing the plan meanwhile.
   Today's rules stay, [pathoverrides.lua:2363-2430](lua/entities/terminator_nextbot/pathoverrides.lua#L2363-L2430). Glee's nailed props, `huntersglee_breakablenails`, get our best weapon, or get shot from range. Down 20 health, we stop bashing anything that isn't nailed.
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
- `PathIsValid` becomes `HasPath`, [shared.lua:3083](lua/entities/terminator_nextbot/shared.lua#L3083). A bot off the navmesh still building its first plan counts as having one. Today a build reads as no path.
- `isQuelled`'s `PathIsValid` too, [shared.lua:2525](lua/entities/terminator_nextbot/shared.lua#L2525). A task still building isn't standing still on purpose either.
- `isUnstucking` becomes `PathIsUnstucking`, [shared.lua:2997](lua/entities/terminator_nextbot/shared.lua#L2997).
- `nextNewPath` as a lock while it walks to freedom becomes `PathPause`, [shared.lua:2951](lua/entities/terminator_nextbot/shared.lua#L2951).
- Taking over is a `PathStop`, walking or teleporting. Today only the teleport drops the path. Killing the movement task only releases the plan, and the task after would adopt it and walk right back into where we got stuck.
- It kills tasks and motion coroutines mid build, so `m_PathBuilding` has to be cleared, see Found while planning in [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md).
We hear we're the island on the first failed build now, not after five. So a bot in an elevator shaft walks, then teleports, sooner than today.


### beatUpEnt

Walks up to something and hits it, for whichever task calls it. It has its own copy of when to build, [shared.lua:1460-1552](lua/entities/terminator_nextbot/shared.lua#L1460-L1552), that goes.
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
- An expensive path made it give up on the spot, [shared.lua:1471-1473](lua/entities/terminator_nextbot/shared.lua#L1471-L1473). The throttle and the tripled repath distance are what that was for.
- Hitting it already, it goes straight at it even with a path. Today it only does without one.

| Caller | Passes |
|---|---|
| `movement_bashobject`, [shared.lua:3914](lua/entities/terminator_nextbot/shared.lua#L3914) | its data |
| `movement_understandobject`, [shared.lua:4100](lua/entities/terminator_nextbot/shared.lua#L4100) | its data, its own `isUnstucking` branch goes |
| the zambies' `movement_frenzy`, [shared.lua:1615](../nextbot_zambies/lua/entities/terminator_nextbot_zambie/shared.lua#L1615) | its data |
| the homeless' `movement_propcurious`, [server.lua:2482](../homeless_nextbot/lua/entities/terminator_nextbot_homeless/server.lua#L2482) | its data |
| breaking out of a trap, a nailed prop in the way, bashing while stuck | `unstucking`, as now |

### Trapped

Built already, see [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md).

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

What's there now is in [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md).

**Bots that can't swim** walk the bottom, ×8, and sink like a stone. Their fall counts all the way down, same as now. That's on purpose, terminators wade.

**When it's swimming.**
`IsSwimming` is `CanSwim`, off the ground, and water level 3, or level 2 once it's been fully under since it was last on the ground. One answer, gravity, animation, shooting and steering all read it.
At the surface, level 2, it's swimming, but gravity isn't fully off, it's turned down, so a swimmer settles at the surface instead of bobbing.
Fully under, level 3, gravity's off, as today.
Only after it's been under, because standing waist deep is level 2 too. A jump there would count as swimming, turn gravity down and float.

**Falling in.** A swimmer's fall stops counting in the water. `HandleSwimming` sets `jumpingPeak` to where we are, so touching the bottom isn't a fall. A bot that can't swim never runs it, and takes the whole fall.

**The water's surface.**
The navmesh only knows the bottom. Each underwater area gets its surface height, a trace for water, once, kept and shared with the neighbour lists in `navsearch.lua`.

**Pathing a swimmer.** In the cost generator.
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
| `navsearch.lua` | Searching the navmesh. Neighbours, they're in there already, the cost generator, flagged connections, the corridor, A*, islands, `FindValidNavResult`. |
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

It exists already, last in `shared.lua`'s includes. `CanStepAside` and `DoCustomTasks` are in it so far.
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

**Finding who still calls it.** `term_debug_deprecated 0/1`, built already, off by default. On, every function in `deprecatedhelpers.lua` throws a non halting error with its stack, then does its job as usual.
The `GetPath()` shim's own functions too, and what was there already, `CanStepAside` and `DoCustomTasks`.
On every call, no skipping repeats.
Shims call the new API, never each other, so one old call is one error.
It can't see fields, `isUnstucking`, `blockControlPath`, `data.Unreachable`. Those still get searched for.
It's how step 6 knows it's done, and how other people find what to change in their bots.


## Getting there

Each step ships alone, and each can be turned back off, except step 4. The strider gets that live, `term_pathfollower` is only the terminators'. Check it on striders before going on.

1. **Done. A* keeps its ladders.** See [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md).
2. **Regions in today's pathing, then the navmesh pathfinder.** Each of these ships alone too.
   1. **Done. The strider on the lifted regions.** Seen working in game.
   2. **Done. Regions that notice the navmesh changing,** ladders included. Seen working in game.
   3. **Done. Bots path with them,** today's pathing. Seen working in game, a zambie horde on gm_fork got there every time, 51 of 51.
      The cubes between bots and where they're going are built first, and the rest of the map slowly after, see [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md).
      The neighbour lists came with it, they were most of what a cube cost to build. They help every path, regions or not.
      Not looked at yet, so worth a glance if something's off.
      A torso and a zambie chasing across a big map. Both should get further than today and head the right way round, and the torso should still give up well before the zambie.
      A csoldier squad, and a horde all picking corridors at once. How often the corridor turns out blocked, `term_debug_pathsteps` counts it.
      A path over 250 areas, does the bot walk it from where it is?
   4. **The orphan check and the flood walk the connections in,** see Islands. A player in a drop-in pit, a player on a roof with no way up, a bot dropped down an elevator shaft.
   5. **Crowded regions.** Testable on today's paths, the cost generator's the same one.
   6. **The navmesh pathfinder, beside `:Compute`.** Debug drawing only, `terminator_debug_paths`. In `navsearch.lua` and `pathcreation.lua`, see Where it all lives.
      The cost generator, the flags and the neighbours move over first. `type` from the cost generator, the corridor bots share as one table.
      Draw it over the engine's path, flag where `type` and the engine's type disagree.
      Run it on the maps the gap checks came from, and the pit, the roof and the shaft again.
      A locked door with a way round and one without, a terminator and a csoldier each.
      Two areas joined by a walk and a ladder, taller than death height, and taller than the bot can jump. The ladder both ways, `type` 4 up, 5 down.
      The water's surface per area, and a swimmer's climbs and drops measured from it. A pool deeper than a zambie's jump, with a bank. A puddle, no swim crossing.
      A bot that barely tries, 50, every path stops short and nobody freezes.
      `buildCosts` and `plan.flanked`, a flank round an area with nothing near it builds plain and says so.
      The hull tolerance for every class against its old `PathGoalToleranceFinal`.
3. **Profile.** A plan per bot, a horde of fodder, `term_debug_pathbudget`.
   Building the plan should cost less than the A* and `:Compute` it replaces.
   Expansions per build against the path's length, flanking and plain apart, against today's.
   The regions' walk in ms against the search it saves, for each kind of bot. The crowding pass, on a full sandbox server.
   A long path on a big map, over 255 areas, for pulling the string and classifying crossings.
   `PathWalk`'s traces per bot against `MoveAlongPath`'s, a horde of fodder walking plans.
4. **The follower catches up with this plan.** Generic, the strider gets it too.
   `Build` gets the request. `segTypes`, looking ahead and backing off stop at them, and so does `firstHeading`, where a new plan starts, or a bot that kept walking starts past a jump it never made. The build throttle, a task starting inside it gets `"waitingToBuild"`, `PathBuild` skips it. Release keeps the plan, `PathTo` adopts, `PathBuild` always builds. Arriving ends the plan. Fail reasons with a retry wait, `repathBands` in place of `repathLeast` and `repathShare`, the strider's `routeRepathLeast` goes in the same go, brutal_combine_units. `buildStartedAt`. Both clocks skip a `"standStill"` build. A failed plan's dropped on release. A failed goal that's moved somewhere else builds now, `"changed"` and `"midair"` build again.
   `lookAlongPath` read every think. The readers, `HasPath`, `PathEndPos`, `PathHalfwayPos`, `PathPointAhead`, `PathGoalPos`, `PathIsUnstucking`, `PathSecondsBuilding`, `PathThrottleSecondsLeft`, `PathIsPaused`. The optional `Tolerance` hook. `PathStartUnstucking`, and `OnPathStuck` hearing it's giving up. The flag store merged.
   `plan.passedIndex`, flags, backing off and `Changed` counting from it, done. `Grown`, `partialWait` and `"waiting"`, done, the wait has to survive Release keeping the plan, see Partial plans. Segment data, `PathSegData` and `PathSegValueAhead`.
   At the end of a found plan, not arrived, `"failed", "offnav"`. Today the follower just runs the stuck clock there, the strider included.
   The two stuck clocks, wedged and getting nowhere, patient on an expensive plan, starting over after a pause or a gap. The strider's own wedged numbers, it stands to brace and to wait on its feet.
   `PathPause`'s comment, it says only another mover taking over, not the body's own waits. Standing still on purpose counts.
   The strider should behave the same, apart from when it builds again, check it. Orbiting, chasing someone close, and between two near equal ways round a building, does it dither?
   And its comment that the plan stays once it's arrived, [sv_striderbrain.lua:2630](../brutal_combine_units/lua/brutalcombine/strider/sv_striderbrain.lua#L2630), arriving ends it now. It built again when the hunt moved on anyway.
5. **`PathWalk`, `PathWalkWhenBusy` and the shims, behind a convar.** `term_pathfollower 0/1`, flip it live, same map, same bots.
   Every shim reports to `term_debug_deprecated`.
   `clearSearchState` clears `m_PathBuilding`, see Found while planning in [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md).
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

- What should how hard a bot tries count? Connections checked works. Decide once the pathfinder's built, see How hard a bot tries.
- Should aiming move out of pathing entirely? `lookAlongPath` keeps it as it is for now.
- Is `"standStill"` right for every task while building?
- Should a plan build again when another bot flags a crossing ahead of it? How do we keep a horde from all doing it at once?
- `StartSwimming` never checks `CanSwim`, drowning calls it for bots that can't swim too, a full jump up. Should a bot that sinks like a stone still jump when it drowns?
- How long is `mostBuildSeconds`? Step 3 says how long builds take under load.
- Glee's big infernal skeleton chases with `SimplePathTo`, lazily, corner to corner. On PathTo it gets `PathWalk`, careful path walking. If the lazy chase is how it feels, it keeps driving itself instead.
- A build that fails before A*, `"knownUnreachable"`, leaves today's bot on its old path, even one going somewhere else, see build step 5 in [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md). Is that wanted, or did it fall out of the order? The follower would replace the plan with the failed one.
