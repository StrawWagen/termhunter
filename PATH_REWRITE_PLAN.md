# Path rewrite plan

Where pathing should end up: one path system we fully own.
No `:Compute` hack, no engine `PathFollower`, no task boilerplate.

```lua
-- the whole of a task's movement
local status = myTbl.PathTo( self, myTbl, data.wanderPos, 35 )
if status == "arrived" then
    self:TaskComplete( "movement_inertia" )

elseif status == "failed" then
    self:TaskFail( "movement_inertia" )

end
```

Call it every tick, with wherever you want to be.
The bot goes there.
That's it.

This is `SimplePathTo` grown up.
`SimplePathTo` already works like this, and it covers most of what tasks need.


## Why

### Tasks drown in path management

Every movement task hand-rolls the same dance.
`movement_inertia` in `shared.lua` is typical:

- pick a goal
- `SetupPathShell( goal )`
- check `primaryPathIsValid()`, set `data.setupPath`, or `data.InvalidateAfterwards`
- call `ControlPath2( not self.IsSeeEnemy )` every tick
- interpret its result, and the flags, to decide whether we failed

`shared.lua` alone calls `SetupPathShell` 21 times, each with its own version of the rest.
They've drifted, each fixing whatever bit that task.

Tasks should say where to go, and react to how it went.
Nothing else.

### We guess what the engine meant

`MoveAlongPath` is mostly us arguing with `PathFollower`:

- Segment types lie, so three trace checks second guess them (`isReallyJustAGap`, `dropIsReallyJustAGap`, `isRealGapJump`).
- A gap's landing isn't anywhere we can ask for. We infer it from `aheadSegment`, which follows whichever area we're standing in.
- The engine moves the goal on by itself, through holes in the navmesh. `detourAroundHole` walks us back.
- `pathMeta.Update` jumps gaps by itself, a weak hop. We stop updating the path while a gap is pending, then have to notice we landed.
- `aicore.lua` zeroes the yaw rate around `Update`, so it doesn't turn us.

Each patch is reasonable.
Together they're a pile of flags nobody can hold in their head:
`m_PathJump`, `beenCloseToTheBottomOfTheJump`, `wasADropTypeInterpretedAsAGap`, `isInTheMiddleOfJump`, `term_GapJumpLanding`, `term_CurrPathSegData` and friends.

### Two path systems

`SimplePathTo` and the main path don't share a follower.
That's debt, and it's the wrong way round, the simple one is the better one.


## The shape of it

### Building a path

We already have every piece.

1. A* in `pathoverrides.lua` makes the corridor of areas. Today it's handed to `:Compute` to force the engine down it.
2. `simplepaths.lua` turns a corridor into portals, insets them where the floor ends, and string pulls corners.

A path is that, kept:

```lua
path.segments[i] = {
    area = area,            -- the area this segment enters
    portal = { a, b },      -- where it's entered from the last one
    corner = pos,           -- where we steer, string pulled
    how = "walk",           -- walk, step, drop, gap, climb, ladder, crouch
    takeoff = pos,          -- gaps, drops, climbs. where we leave the floor
    landing = pos,          -- and where we land
}
```

We decide `how`, from area extents, `ComputeAdjacentConnectionHeightChange`, and ladders.
Every gap knows its takeoff and landing, nothing inferred.

Today's gap checks become annotators.
They run once, lazily, as a segment comes into range, and correct `how` with traces.

### Following it

Our own goal index.

- Move on when we're within tolerance, or past the portal and `CanWalkLineTo` the next corner says so. Holes stop being a problem.
- Steer at the corner, not the segment point. No more zig-zagging across open floor.
- We face where we want, no yaw rate hack.

Each `how` is a small state machine with named phases, instead of flags spread over ticks.

A gap:

- **approach**, run at the takeoff
- **takeoff**, jump with velocity worked out from the gap, height and horizontal speed
- **airborne**, steer at the landing
- **landed**, when we're in the landing area, move on

Drops, climbs and ladders follow the same pattern.
`GetJumpBlockState` and `TermHandleLadder` slot in as steps.

### Getting unstuck

Obstacle avoid, the hole detour and the unstucker stop being branches that take steering away.
They insert waypoints into the path.
"Did it get us along" becomes "did the goal index move".

### The task facing API

```lua
myTbl.PathTo( self, myTbl, pos, tolerance ) -- returns "moving", "arrived", or "failed", and a reason
myTbl.IsPathing( self, myTbl )
myTbl.PathDistanceLeft( self, myTbl )
myTbl.StopPathing( self, myTbl, reason )
```

`PathTo` owns everything a task juggles today.
Starting the search, repathing when the goal moves, budgets, unstuck, failing and why.

Per bot settings live on the ENT, like `ENT.SimplePathSettings` does now.
Fodder get cheaper settings, not separate code.

### Debugging

One convar draws the path object.
Portals, corners, `how` per segment, takeoffs and landings, the current phase.
It replaces `term_debug_movealongpath` and simplepaths' own drawing.


## Getting there

Each step ships on its own.

1. **Build the path object beside `:Compute`**, from the same corridor.
   The current `MoveAlongPath` reads `how`, takeoff and landing from it.
   Today's gap guessing goes.
2. **Our follower moves the goal on, and steers.**
   Still hold an engine path, so the ~90 `PathIsValid` callers keep working.
3. **`PathTo` lands, and tasks move over**, one at a time.
   Each one that moves sheds its `SetupPathShell` dance.
4. **A shim with the engine's method names** (`IsValid`, `GetEnd`, `GetLength`, `GetCurrentGoal`, `GetAllSegments`, `Draw`) for whatever still calls `GetPath()`.
   Then drop `:Compute` and `pathMeta.Update`.
5. **Fold `SimplePathTo` in.** A cheap, budgeted search, the same follower.
6. **Delete the patches** each phase handler replaced.


## What goes

Once the follower owns it, these were only ever working around the engine:

- `isReallyJustAGap`, `dropIsReallyJustAGap`, `isRealGapJump`, as standalone checks
- `detourAroundHole` and `CanWalkLineTo`'s use there
- the "no path updates while a gap is pending" branch, and the crossed the gap check
- `term_GapJumpLanding`, `airCandidates`' guesswork
- `followObstacleAvoid` as a takeover branch
- the yaw rate hack in `aicore.lua`
- `getCachedPathSegments`, `GetNextPathArea`'s area matching
- the flags listed under "We guess what the engine meant"


## Risks

- **Who else calls `GetPath()`.** Derived bots in this addon, Hunter's Glee, and other people's addons. The shim has to be as faithful as they need. Find out before step 4.
- **What `Update` did that we never noticed.** It steers, climbs ledges, and keeps `GetPathPos` and look ahead honest. Each needs replacing on purpose, or dropping on purpose.
- **Lua cost per bot.** `Update` is C++. Corners and annotations get cached per path and per segment, the way simplepaths caches portals. Profile with a horde before step 3.
- **The long tail.** Every check in `MoveAlongPath` was added for some map. Keep the debug drawing good, and test on the maps that made them.


## Open questions

- Does anything rely on the engine's own ledge climbing?
- Should `PathTo` take a table of settings per call, or only per bot?
- Do we keep `ControlPath2`'s aim modes, or does aiming move out of pathing entirely?
