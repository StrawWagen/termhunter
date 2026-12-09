# Path rewrite plan

Where pathing should end up: one path object we own, and a handle tasks hold.

```lua
-- task start
data.path = myTbl.NewPathHandle( self, myTbl, { tolerance = 35, lookAlong = true } )

-- BehaveUpdateMotion
local path = data.path
if path:WantsGoal() then
    path:Go( pickWanderPos( self ), { flankAround = area, flankRadius = 800 } )

end

local status, reason = path:Follow()
if status == "arrived" then
    self:TaskComplete( "movement_inertia" )

elseif status == "failed" then
    self:TaskFail( "movement_inertia" )

end
```

The task still decides when it wants a new path, and where to.
That's task logic, it stays in the task.
Everything between "go here" and "it worked, or here's why not" moves into the handle.

The current system is a hack perfected.
It works, and every odd piece of it is there for a reason.
This plan keeps the reasons, and moves them somewhere they don't leak into every task.


## Why it's like this

Read this before deleting anything.
Each of these was the right call with what the engine gave us.

| Piece | Why it exists | What it costs us |
|---|---|---|
| `:Compute` with `generatorHack` | A `PathFollower` can't be built from Lua. Our A* is Lua so it can yield, and so it can weigh heat, flanks and hazards. `:Compute` is only there to get an engine path down our corridor. | A second search, calling into Lua per area. `allowedDeviations` lets it stray from the corridor, so the engine path and our corridor can disagree. |
| `pathMeta.Update` in `whenBusy` | Bots with a small `CoroutineThresh` stall mid search. `Update` is C++ and keeps steering while the motion coroutine is out of budget. Without it they stutter. | Steering we don't own. It turns us, jumps gaps with a weak hop, and moves the goal on through navmesh holes. |
| Yaw rate zeroed around `Update` | `Update` turns the bot to face the path, which breaks aiming while moving. Setting angles back afterwards broke velocity. | A hack in `aicore.lua`. |
| `isReallyJustAGap`, `dropIsReallyJustAGap`, `isRealGapJump` | Navmesh connections lie. Drops that are really gaps, gaps that are really walks. Each one was found on a real map. | Three trace checks re-deciding what a segment is, every time we reach it. |
| `detourAroundHole` | `Update` moves the goal on by distance, even across a hole the navmesh doesn't cover. | Steering taken away from the path. |
| No path updates while a gap is pending | So `Update`'s own hop doesn't fire. | Then we have to notice we landed, `beenCloseToTheBottomOfTheJump` and friends. |
| `primaryPathIsValid` says true while unstucking | The unstucker borrows the main path. Tasks would otherwise see no path, fail, and stomp it. | A predicate that lies. Tasks can't tell "going" from "escaping". |
| Flanking through fields on self | `SetupPathShell( pos )` is public and fixed. The cost generator reads `locoData`. Fields set around the call were the only way in. | Flanking is `SetupFlankingPath` then a fallback `SetupPathShell`, hand written in 13 places. |
| Tasks own repathing | Picking a goal is expensive, `findValidNavResult` and friends, and each task's "worth a new path" is its own. Intercept only repaths if the new spot is further from the enemy. | The setup dance, repeated, drifting. |
| Path built inside the task's own coroutine call | A* yields, and the motion coroutine is where yielding is allowed. The task line after `SetupPathShell` knows if it worked. | The bot stands still while thinking. `IsBusyBuildingPath` and the "overthinking" hack exist to cope. |
| Other bots read our path | `GetOtherHuntersProbableEntrance` flanks around an ally's halfway point. Csoldiers follow the leader's `GetEnd`. Stalking checks if the enemy sees our path's middle. | The path is squad info, not private. Whatever replaces it has to answer those questions. |
| Unreachable flooding, corridor and unreachable sharing | Failed paths on maps with tens of thousands of areas were lag spikes, over and over. | Failure has side effects tasks never see, but rely on. |

Public names stay.
Glee, the zambies and other people's bots call `SetupPathShell`, `SetupFlankingPath`, `ControlPath2`, `GetPath()`, and hook `OnPathFail` and `OnFinishBuildingPath`.
Those become a thin layer over the new system, and they never go away.


## The three things tangled together

Today one call chain does all of these, and tasks see the joins.

1. **The request.** Where to, how close, and how to weigh the way. Flank around this, avoid that.
2. **The plan.** The route, and what each step of it is. Walk, drop, gap, climb, ladder, crouch.
3. **The follower.** Steering each tick, and noticing when it isn't working.

Pulling them apart is the whole design.


### 1. The request, a handle

A handle lives in the task's `data`.
It holds the request, the current plan, and how it's going.

```lua
myTbl.NewPathHandle( self, myTbl, settings ) -- once, at task start

path:WantsGoal()      -- no plan, failed and cooled down, or the goal's gone stale
path:Go( pos, costs ) -- search for a new plan. costs is optional
path:Follow()         -- every tick. "moving", "arrived", or "failed", and a reason
path:Stop( reason )
```

`WantsGoal` is today's `primaryPathInvalidOrOutdated`, the distance bands included.
A task that repaths its own way, like intercept, just checks its own condition instead.

`costs` replaces the fields on self:

```lua
{
    flankAround = area, flankRadius = 800, -- SetupFlankingPath's arguments
    flankFallback = true,                  -- flank fails, try a plain path. every task does this today
    avoid = { areas, mul },                -- AddAreasToAvoid
}
```

They fold into `locoData` when the search starts, same as now.
The cost generator doesn't change.

Fail reasons are named, so tasks can tell them apart:

- `"unreachable"`, flooded and remembered, `OnPathFail` ran
- `"offnav"`, we aren't on the navmesh, or the goal isn't
- `"midair"`, didn't try, we're falling
- `"stuck"`, the unstucker gave up

While unstucking, `Follow` says `"moving"`, and `path.unstucking` is true.
Tasks that care can look. The rest don't need to.

`Go` blocks like `SetupPathShell` does today.
Same yields, same budget, the task's next line knows how it went.
Not blocking is a later choice, see "Searching while moving".


### 2. The plan, our own path object

Built straight from the A* corridor, no `:Compute`.

```lua
plan.segments[i] = {
    area = area,
    portal = { a, b }, -- the edge we cross into area, inset like simplepaths does
    how = "walk",      -- walk, step, drop, gap, climb, ladder, crouch
    takeoff = pos,     -- gaps, drops and climbs only
    landing = pos,
    ladder = ladder,   -- ladders only
}
```

`how` starts from what the navmesh says.
Height change, ladders, area attributes.
The navmesh lies the same way it always has, so the gap checks stay.
They run once per segment as it comes into range, and correct `how`, `takeoff` and `landing`.
Same traces as today, run once instead of every time we reach it, and kept.

Corners are string pulled a few segments ahead, cached until we pass one.
Never the whole path per tick, a path can be 250 areas.

The plan answers what other bots ask:
end, length, length left, halfway point, current segment.


### 3. The follower, split in two like today

Today the work is already split, by accident:
`Update` steers cheaply every tick, `MoveAlongPath` thinks in the coroutine.
That split is why low budget bots don't stutter. Keep it, on purpose.

**Steer** runs every tick, outside the coroutine, in `whenBusy`'s slot.
No traces. Move the segment index on, approach the next corner, face where we're told.
Fodder keep their slower interval.

**Think** runs in the motion coroutine.
Annotate the next segments, run the current segment's `how`, watch for stuck.

Each `how` is a small state machine with named phases.
A gap: approach, takeoff, airborne, landed.
Drops, climbs and ladders the same way. `TermHandleLadder` and `GetJumpBlockState` become their steps.

The segment index moves on when we're within tolerance,
or past the portal and `CanWalkLineTo` the next corner says so.
That's the thing `detourAroundHole` was fixing.

**Stuck** becomes "the index hasn't moved".
We know exactly which portal we're failing to cross, so `flagConnectionAsShit` gets the real pair, not `GetNextPathArea`'s guess.
The escape route goes in front of the plan, and the old goal comes back after, like `startUnstuckDestination` does.
Beating up blockers and `OnHardBlocked` stay as they are.


## The old API, on top

- `SetupPathShell( pos )` is `Go` on the bot's default handle.
- `SetupFlankingPath( pos, area, radius )` is `Go` with flank costs.
- `ControlPath2( aimMode )` is `Follow` on the default handle, returning what it returns today.
- `primaryPathIsValid` keeps lying during unstuck, for old callers.
- `GetPath()` returns a shim over the plan: `IsValid`, `Invalidate`, `GetEnd`, `GetLength`, `GetCursorPosition`, `GetCurrentGoal`, `GetAllSegments`, `Get/SetGoalTolerance`, `GetMinLookAheadDistance`, `Draw`.
  Segments carry the engine's numeric `type`, mapped from `how`.
- `OnPathFail` and `OnFinishBuildingPath` fire from the same places.

The shim is permanent. Its job is to be boring.


## SimplePathTo

Shares the follower. Keeps its own search.

Its search is cheap on purpose.
Capped, close range, rebuilt every 0.4s, refuses big drops and climbs, no ladders.
The full search is persistent, unbounded, and weighed.
Folding them into one search makes one of them worse.

What it gains is the follower: gaps it can't do today, the same debug drawing.


## Getting there

Each step ships alone, and each can be turned back off.

1. **Build the plan beside `:Compute`.** Debug drawing only, no behaviour change.
   Draw it over the engine's path, flag where `how` and the engine's type disagree.
   Run it on the maps the gap checks came from. This is how we learn what the engine was doing for us.
2. **Profile.** One plan per bot, a horde of fodder, `term_debug_pathbudget`.
   Building the plan should cost less than the `:Compute` it will replace. Check that it does.
3. **The new follower, behind a convar.** `term_pathfollower 0/1`, flip it live, same map, same bots.
   The engine path is still built, for `GetPath()` readers. We just stop calling `Update`.
   The yaw rate hack goes with it. Ledge climbing is the thing to watch.
4. **The shim, and drop `:Compute`.** `GetPath()` returns the shim.
5. **Handles, one task at a time.** `movement_inertia` first, it's plain.
   Then a flanking one, `movement_intercept`. Then the csoldier squad tasks, they read each other's paths.
   `SetupPathShell` and friends become the wrappers now.
6. **SimplePathTo on the follower.**
7. **Delete the patches**, once the convar's been on by default a while.


## Searching while moving

Today a bot stands still while its path builds.
With a handle, it doesn't have to. It can keep following the old plan, or walk straight when `CanGoStraightTo` says so.

That's a behaviour change, not a cleanup.
A flanking bot walking straight at the enemy while it thinks undoes the flank.
So it's a setting on the handle, `whileSearching = "hold" | "keepOld" | "straight"`, default `"hold"`, today's behaviour.
It needs the search on its own coroutine. Decide after step 5.


## Risks

- **What `Update` did that we never noticed.** Step 1 and 3 are there to find out. Ledge climbing especially.
- **Lua steering per tick, per bot.** Step 2 measures it before anything depends on it.
- **The long tail.** Every check in `MoveAlongPath` was some map. Keep the debug drawing good, test on those maps.
- **Other addons reading segments.** Anything reading `segment.type` or `segment.pos` off `GetPath()` gets the shim. Check Glee before step 4.


## Open questions

- Does anything rely on the engine's ledge climbing?
- Should aim modes move out of pathing entirely? Out of scope here, `lookAlong` keeps them as they are.
- Is `"hold"` right for every task while searching, or do some want `"keepOld"` from day one?

