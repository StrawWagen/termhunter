# Path rewrite plan

Where pathing should end up: one plan per bot that we own, one local mover, and tasks that only say where to go.

```lua
-- BehaveUpdateMotion
if myTbl.PathWantsGoal( self, myTbl, "movement_inertia" ) then
    myTbl.PathGo( self, myTbl, {
        owner = "movement_inertia",
        pos = pickWanderPos( self ),
        costs = { flankAround = area, flankRadius = 800 },
    } )
end

local status, reason = myTbl.PathFollow( self, myTbl, "movement_inertia" )
if status == "arrived" then
    self:TaskComplete( "movement_inertia" )

elseif status == "failed" then
    self:TaskFail( "movement_inertia" )

end
```

The task still decides when it wants a new path, and where to.
That's task logic, it stays in the task.
Everything between "go here" and "it worked, or here's why not" moves into pathing.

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
| `:Compute` with `generatorHack` | A `PathFollower` can't be built from Lua. Our A* is Lua so it can yield, and so it can weigh heat, flanks and hazards. `:Compute` is only there to get an engine path down our corridor. | A second search, calling into Lua per area. `allowedDeviations` lets it stray from the corridor. |
| A* keeps only areas | `adjacentAreasSkippingLadders` folds a ladder into an area to area step. `:Compute` finds the ladder again. | Without `:Compute`, nothing knows which ladder. |
| Flanking and hazards through fields on self | `SetupPathShell( pos )` is fixed. The cost generator reads `locoData`, built from fields. Fields set around the call were the only way in. | Fields set before a yield and cleared after it. Anything that drops the motion coroutine mid search left them set. `clearSearchState` in `aicore.lua` now catches every drop, but it's a list someone has to keep up. |
| Old path killed before the search | So a half built path never gets followed. | The bot stands still while thinking, `IsBusyBuildingPath` and the "overthinking" hack cope with it. Allies see no path for the whole search. |
| Tasks own repathing | Picking a goal is expensive, and each task's "worth a new path" is its own. Intercept only repaths if the new spot is further from the enemy. | The setup dance, in 35 `SetupPathShell` and 16 `SetupFlankingPath` calls across our bots, drifting. |
| Failure side effects | Failed paths on maps with tens of thousands of areas were lag spikes, over and over. So failures flood unreachable areas, share them between fodder, and count toward `overrideVeryStuck`. A blocked area found on the way sets `encounteredABlockedAreaWhenPathing`, which is how bots find locked doors to bash. | Effects tasks never see, but rely on. |

### Following a path

| Piece | Why it exists | What it costs us |
|---|---|---|
| `pathMeta.Update` in `whenBusy` | The motion coroutine runs out of budget mid loop. `loco:Approach` has to be called every tick or the bot slows, `Update` keeps calling it until the loop comes back round. | Steering we don't own. It turns us, jumps gaps with a weak hop, moves the goal on through navmesh holes. |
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
| Ladders driven by hand, gravity off | The engine marks ladder segments, nothing climbs them for us. So we snap on, turn gravity off, set velocity along it. | With gravity off, a bot whose coroutine is busy elsewhere hangs in the air, so `TermHandleLadder` is called from everywhere, `nextNewPathIsGood` and `CanDoNewPath` included. Every exit kills the path and repaths from scratch. |
| Leaping, `TryLeapAlongPath` | `Term_Leaps` bots jump to a point further along the path. | Skips segments, the follower has to catch up on landing. |
| Catch up and fell off checks | After a jump we can land past our goal, or below the path. | Two more invalidations. |

### Getting unstuck

There are layers, and only one is about the path.

| Layer | What it does | After |
|---|---|---|
| `StuckCheck`, `OnStuck` | Inside geometry, finds a clear spot nearby and teleports there. | Stays, it's not about the path. |
| `HunterIsStuck` in `ControlPath2` | Not moving along the path. Flags the connection as bad, beats up blockers, walks an escape path, then repaths to where it was going. | Moves into the follower. |
| `reallystuck_handler` | Watches `overrideVeryStuck`. Walks to a freedom spot, then teleports or removes. | Stays, reads the follower's progress. |
| `overrideMiniStuck` | Doors that hit us, stale doors, the fists. Forces `HunterIsStuck` to fire. | Stays, as "stuck now" on the follower. |
| `terminatorStucker` | Beartraps. Stops following entirely. | Stays. |

`primaryPathIsValid` says true while unstucking, so tasks don't fail and stomp the escape path.
It's called 86 times across our bots. Tasks can't tell going from escaping.

### Who reads a path

Not just the task that made it.

- **Squadmates.** `GetOtherHuntersProbableEntrance` flanks around an ally's halfway point. Csoldiers follow the leader's end, and check killzones along every area of the path.
- **Speed.** `canRunOnPath` and `shouldDoWalkOnPath` read segment curvature, and the next area's cliff and crouch flags.
- **Crouching.** The next area's crouch flag, and `term_LastApproachPos`.
- **Aiming.** `Term_LookAround` looks up to three segments ahead, the furthest one we can see. `ControlPath2`'s aim mode.
- **Leaping.** `GetCursorPosition` and `GetPositionOnPath`.
- **Anger.** A long path with no enemy makes a bot angrier.
- **Glee.** `sv_wrongnavgroup.lua` keeps a hunter that's on the wrong nav group if it has a path over 500 long.
- **Tasks.** 16 `GetPath():GetEnd()`, often without checking the path is valid first.

### What tasks already built for themselves

- **Csoldiers' `walkTowards`.** Repath when stale, flank round an avoid spot, take a step along it, false when there's no way. It's the request API, written locally.
- **Zambies, homeless, supercop.** `GetPath():GetEnd():Distance( goal ) > something` to tell a path that won't get there. That's `plan.status == "partial"`.
- **Every flanking task.** Flank, then a plain `SetupPathShell` if that failed. That's `flankFallback`.

### Pathing without a path

`GotoPosSimple` is called 30 times by tasks.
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
myTbl.PathWantsGoal( self, myTbl, owner ) -- no plan of ours, failed and cooled down, or the goal's gone stale
myTbl.PathGo( self, myTbl, request )      -- search for a new plan, blocks like SetupPathShell does
myTbl.PathFollow( self, myTbl, owner )    -- every tick. "moving", "arrived", or "failed", and a reason
myTbl.PathStop( self, myTbl, reason )
```

The request is a fresh table each `Go`:

```lua
{
    owner = "movement_inertia", -- the task asking, the same string it passes to TaskFail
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

Everything a search needs lives on the request, never on self.
It goes into `locoData` when the search starts and goes away with it.
Kill the coroutine mid search and nothing is left behind.
The cost generator doesn't change.

`Follow` from anyone but the owner gets `"failed", "notMine"`.
When the owning task ends, the task runner releases the plan.
Released, it stops steering, but stays readable to allies until something replaces it.

`WantsGoal` is today's `primaryPathInvalidOrOutdated`, distance bands and all.
Intercept and the like check their own condition instead.

Fail reasons:

- `"unreachable"`, flooded and remembered, `OnPathFail` ran. `plan.blockedArea` says a blocked area was in the way, the locked door check reads that.
- `"offnav"`, we aren't on the navmesh, or the goal isn't
- `"midair"`, didn't try, we're falling
- `"cancelled"`, something else stopped the search, says nothing about the goal
- `"stuck"`, the unstucker gave up
- `"notMine"`

A plan that only got close says so, `plan.status` is `"found"` or `"partial"`.

While unstucking, `Follow` says `"moving"`, and `plan.unstucking` is true.
When the escape's done the same request goes again, costs and all.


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

A new plan replaces the old one when it's ready, not when the search starts.

The navmesh can change under a plan, the area patcher and the following patcher both edit it live.
The plan remembers when it was built. When `NavAreasChangedSince` says areas changed, it checks the segments ahead, and runs the same request again if one's gone.


### 3. The follower

**One local mover, `GotoPosSimple`.**
It already does what walking needs, on the ground and off it.
Jumping up to a goal above, leaping, swimming, `GetJumpBlockState`, stepping aside, feeling around with `PosThatWillBringUsTowards`, steering mid air, looking at what's blocking us.
`SimplePathTo` already proves corners plus `GotoPosSimple` works.
`MoveAlongPath`'s own copy of the jump and blocked handling goes. One copy, the one every pathless task uses too.

**Think** runs in the motion coroutine.
It runs the current segment's `how`, and a walk is just `GotoPosSimple` at the next corner.
It annotates segments as they come into range, and watches for stuck.

**Steer** runs every tick in `whenBusy`'s slot, while Think's loop hasn't come back round.
It calls `loco:Approach` at whatever Think last approached, and moves the index on. No traces.
That's all `Update` was doing for us that we want.
What Think last said lasts two finished loops, the same as the demand counter now.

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

**Stuck** is "the index hasn't moved".
We know exactly which portal we're failing, so `flagConnectionAsShit` gets the real pair.
The escape goes in front of the plan.
Beating up blockers, `OnHardBlocked` and `overrideMiniStuck` stay as they are.

A blocker in the way is `GotoPosSimple`'s problem, every tick, same as now.
One it can't get past makes a detour waypoint in front of the plan, with a timeout, instead of a branch that takes over.


### Ladders

A ladder is a segment, `how = "ladder"`.
The segment knows the ladder, which way we're going, and the area A* chose to leave into.
A ladder's top can exit forward, behind, left or right. Never assume forward.

- **approach**, walk to the mount point, on the ladder's line, out by its normal
- **mount**, snap on, gravity off
- **climb**, velocity along the ladder
- **dismount**, the clear spot trace `ExitLadder` does now, a push toward the exit area, gravity back on
- **landed**, find our place, on to the next segment

The climb is only a velocity, so Steer runs it every tick.
That's what keeps a bot from hanging mid ladder while its coroutine is busy.
Every call there today to keep the climb going goes, the ones in `nextNewPathIsGood` and `CanDoNewPath` too.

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

- `SetupPathShell( pos )` is `Go`, owner `"legacy"`.
- `SetupFlankingPath( pos, area, radius )` is `Go` with flank costs.
- `ControlPath2( aimMode )` is `Follow`, returning what it returns today.
- `primaryPathIsValid` keeps lying during unstuck.
- `primaryPathInvalidOrOutdated`, `MyPathLength`, `GetPathDistanceToGoal`, `GetNextPathArea`, `getCachedPathSegments`, `GetPathHalfwayPoint` read the plan.
- `GetPath()` returns a shim over the plan.
  `IsValid`, `GetEnd`, `GetLength`, `GetCursorPosition`, `GetPositionOnPath`, `GetCurrentGoal`, `GetAllSegments`, `Get/SetGoalTolerance`, `GetMinLookAheadDistance`, `Draw`.
  Segments carry `pos`, `area`, `length`, `curvature`, `ladder`, and the engine's numeric `type` mapped from `how`.
  `GetEnd` on no plan still returns a Vector, callers don't check.
  `Invalidate` does everything `InvalidatePath` does, supercop calls it straight.
- `OnPathFail` and `OnFinishBuildingPath` fire from the same places.


## Getting there

Each step ships alone, and each can be turned back off.

1. **A* keeps its edges. Build the plan beside `:Compute`.** Debug drawing only.
   Draw it over the engine's path, flag where `how` and the engine's type disagree.
   Run it on the maps the gap checks came from.
2. **Profile.** A plan per bot, a horde of fodder, `term_debug_pathbudget`.
   Building the plan should cost less than the `:Compute` it will replace.
3. **Readers move to the plan.** Speed, crouching, aiming, leaping, squadmates, the segment cache.
   The engine still steers. No behaviour should change, and the per tick segment scans go.
4. **The follower, behind a convar.** `term_pathfollower 0/1`, flip it live, same map, same bots.
   Think, Steer, `GotoPosSimple` underneath, the `how` phases, ladders. We stop calling `Update`, the yaw rate hack goes with it.
5. **The request API.** Search state moves onto the request. Owners, and the task runner releasing plans.
6. **Every bot we own moves over.** This addon's tasks, the csoldiers, the zambies, the homeless, supercop, Glee.
   `movement_inertia` first, then a flanking one, then the squad tasks.
7. **Drop `:Compute`. The old API goes into `deprecatedhelpers.lua`.**
8. **Delete the patches**, once the convar's been on by default a while.


## Searching while moving

Once a new plan only replaces the old one when it's ready, a bot doesn't have to stand still while it thinks.
Steer runs while the coroutine is busy in A*, so it can keep following the old plan.
Think doesn't run then, so that's only safe up to the next segment that isn't a walk. Steer holds there.

That's a behaviour change. A flanking bot walking at the enemy while it thinks undoes the flank.
So it's on the request, `whileSearching = "hold" | "keepOld"`, default `"hold"`.


## Risks

- **What `Update` did that we never noticed.** Steps 1 and 4 are there to find out. Ledge climbing especially.
- **Lua steering per tick, per bot.** Step 2 measures it.
- **The long tail.** Every check in `MoveAlongPath` was some map. Keep the debug drawing good, test on those maps.
- **`GotoPosSimple` as the only mover.** It makes different jump calls than `MoveAlongPath` does today. The `how` phases cover the segments that need it, step 4's convar is where we find out.
- **Helpers that path for whoever calls them.** `beatUpEnt` paths from inside other tasks. It takes its caller's owner.


## Open questions

- Does anything rely on the engine's ledge climbing?
- Should aiming move out of pathing entirely? `lookAlong` keeps it as it is for now.
- Is `"hold"` right for every task while searching?


## Found while planning

Raise, don't fix in the rewrite.

- [motionoverrides.lua:1570](lua/entities/terminator_nextbot/motionoverrides.lua#L1570), `GetJumpBlockState`'s filter is `{ enemy, self }`. With no enemy that's `{ nil, self }`.
  Worth checking in game whether the trace still filters us out. If it reads the filter in order, it stops at the nil.
