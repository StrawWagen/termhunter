# Path rewrite, dead ends

**Agents, read all four of these, start to finish, before you plan, answer or change anything in the path rewrite.**
They lean on each other, one on its own will mislead you. A long one comes in pages, keep going to the last line.

- [PATH_REWRITE_PLAN.md](PATH_REWRITE_PLAN.md), where it's going, and the steps to get there
- [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md), how it works today, and what's built already
- PATH_REWRITE_DEAD_ENDS.md, this one, what got ruled out, and why
- [PATH_REWRITE_CSOLDIERS.md](PATH_REWRITE_CSOLDIERS.md), every csoldier task, rewritten

What got ruled out for [PATH_REWRITE_PLAN.md](PATH_REWRITE_PLAN.md) and why, and what got measured along the way.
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
| Strict ownership, the plan's gone when its task ends | Today a path outlives its task, [pathoverrides.lua:219](lua/entities/terminator_nextbot/pathoverrides.lua#L219) never asks who built it. Strict is a build at every task switch, and allies see no path in between. See Adopting. |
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
| A* backwards only, goal to us | Islands at the goal fail fast, but partial paths break, a search cut short ends nearest us, somewhere we can't get to. Every bot can be cut short. |
| The orphan check run alongside A*, step for step | Saves nothing unless the two meet. Forward work on an island goal is wasted. |
| The orphan check as the meeting point, without costs | The last 700 units ignore the flank costs near the enemy, `FlankAroundEasyEntraceToThing`. The flank's undone. |
| Islands worked out for the whole navmesh ahead of time | Both patchers edit the navmesh live, so it's all wrong after one patch, and it takes a copy per jump height. Regions get round both, small enough to rebuild one at a time, and the climb's on the crossing. |
| Regions giving A\* its estimate, saying what's unreachable, replacing the orphan check | Too much machinery. They only pick the corridor. |
| Meeting in the middle, A\* from both ends at once | Regions shrink the search already, about 60 times on gm_fork. A second search in the hottest loop, and a number for how many ways it compares, for what the orphan check does once it walks the right way. |
| Every bot searching till it finds the way, or one high number inside a corridor | How soon a bot settles for a partial path is who it is. Stupid bots don't path across the map. |
| No corridors for stupid bots | Getting further on the same number is the point of them. |
| A short plain search before picking a corridor | At 512, the paths today's search finds only cost 2 to 7% more through a corridor. Not worth a second way in. |
| `AreaIsOrphan` walking the connections in for everyone | Its other callers ask whether we're the island, and that's the connections out. |
| A\* closing each area for good inside a corridor | A way in can be refused from one side and fine from another, or a cheaper one turns up later. |
| One shape of region and crossing for every kind | The strider steps between spots along stored paths, the navmesh along one way crossings. |
| Regions sized per bot | A copy of the navmesh for each, all rebuilt on every patch. What differs between bots is on the crossing. |
| Bots sharing one walk over the regions | Aimed at one bot it's a fifth to four fifths of the crossings, and about 1.4ms. Sharing needs a key for everything that prices it, and care that two bots never move it on at once. |
| Regions that know their usual ground, crouch, narrow, wide | Made no difference to how much got searched. |
| Terminators on the routes, or navareas as a routes body | They path on the navmesh. A routes body traces for ground the navmesh already knows. |
| Regions with a builder of their own, beside the routes' | The routes and the footholds already had a copy each. |
| A list of kinds in the regions system | Every new one would mean editing it. |
| Bots building the regions they need | A dropped coroutine leaves one half built, and two bots build the same one. One builder doesn't. |
| 2048 unit cubes and up | The corridor gets wide, A\* searched 6 times what it did at 1024 on gm_fork. |
| Crowding strong enough to keep bots out of bases | It's a guess at which way goes better, not a wall. A strong weight sends bots on long detours over a count that's rough to begin with. |
| Leaving npcs, players or map props out of the count | A battle's as good a reason to go another way as a pile of props. |
| Checking every "no" with a real search, and rebuilding what was wrong | Machinery for the 1%. The 60 seconds already forgets a wrong one. |
| Crowding as a heat layer, or any tally per navarea | Navareas are too small and granular. It's one number on the region, not a copy on every area inside. |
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
| One shared helper for everything that expires | Keys, scope and tiers all differ. Two lines of `{ [key] = expires }` each beats wiring. |
| One phase runner for all the types | Ladders and swimming share nothing past landing. |
| One "where am I" in place of `m_NavArea` and `GetTrueCurrentNavArea` | Different questions. A bot on a prop builds from where it last stood, not the nearest floor. |
| Navmesh cubes built round each bot | 8 to 10 of 20 far paths got there, today gets 7. It's the way between the bot and its goal that has to be there, see below. |
| A guess at what unbuilt ground costs, so a corridor can go through it | Worse than sticking to built ways, in both ovals. |
| No corridors till the whole navmesh's cut up | 6.5 seconds of work on gm_fork, in 2ms slices, minutes with bots out. What's on their way goes first now. |
| Dropping cubes no corridor's looked at in 5 minutes, with bots out | The rest of the map fills in slowly, they'd be dropped and built over and over. |
| Every area's outline indexed up front, for the neighbour lists | 0.6 seconds of work before the first cube, and every edit has to keep it right. |
| `PathPause` while the strider plants for its cannon | It only stops the clock, the body walks on. `strider.StandStill` stops asking the follower, that starts the clock over by itself. |
| The build throttle and the fail cooldown as one wait | A goal that moved skips the cooldown, not the throttle. |
| `term_LastApproachPos` and `plan.approachPos` as one | `PathWalk` approaches avoid spots and takeoffs, not only what the follower picked. |


## Navmesh regions, measured

**In Python, before it was built.** gm_fork, 72166 areas, 12 random paths, in a copy of the search in Python with no cap, doors or narrow gaps.
Searched counts an area every time it's opened, so it can be more than there are.

| Region size | Areas in the corridor | Areas searched | Crossings walked | Path cost against today's | Worst |
|---|---|---|---|---|---|
| Today | 72166 | 330085 | | | |
| 512 | 1058 | 3722 | 6706 | 3.5% more | 9% more |
| 1024 | 2066 | 5241 | 2192 | 2.6% more | 11% more |
| 2048 | 3694 | 29355 | 819 | 4.6% more | 15% more |
| 4096, 7 paths | 6762 | 68058 | 444 | 0.8% more | 2% more |

Flanks at 1024 were 11619 against 204283, 2% more.

**In game, gm_fork, 1024, 10 random paths, the real A* and a real bot's costs.** Checked is connections looked at, what `MaxPathingIterations` counts. That bot's is 30000, and "no cap" is without it.

| | Got there | Checked | Time |
|---|---|---|---|
| Today | 4 of 10 | | |
| Today, no cap | 10 of 10 | 3409601 | 8392ms |
| Regions, no cap | 10 of 10 | 411776 | 1133ms |

- The worst two checked 138034 and 200817, with about 2200 areas in the corridor. A* opened the same ones over and over in there.
- Picking a corridor took up to 34ms, about 10us a crossing. Way over the 2.6ms guessed from bare Lua.
- Paths cost more than the copy said, 5 to 24% on most, one was 3 times as much. The walk prices a region by its length, A* also cares how wide its areas are, and whether another bot went that way.

**The same at 512, 10 other spots.** One of them nothing could get to, so it's out of 9. This is the size we're using.

| | Got there | Checked | Time |
|---|---|---|---|
| Today | 3 of 9 | | |
| Today, no cap | 9 of 9 | 3385622 | 8478ms |
| Regions, no cap | 9 of 9 | 54827 | 514ms |

- The most any of them checked was 20304.
- Paths cost 1 to 8% more, and 21% on one.
- Picking the corridor is most of the time now, 334ms of it, up to 164ms for one.
- The spot nothing could get to took 190ms to find no way through.

**How much has to be built, at 512, 20 far paths, a snail, 30000.** Cubes that weren't meant to be built were left out. There's 4753 in all.
An oval's every cube where going through it makes the trip at most this much longer. Thin is a tenth plus 1000, fat is three tenths plus 1500.

| Built | Got there | Checked | Cubes |
|---|---|---|---|
| None, today | 7 | 23690 | 0 |
| All of it | 18 | 8455 | 4753 |
| 3000 round the bot | 8 | 22695 | 131 |
| 3000 round both ends | 8 | 22489 | 258 |
| Thin oval | 15 | 11915 | 729 |
| Fat oval, what we use | 18 | 8258 | 1369 |
| Thin oval, guessing what's unbuilt | 9 | 19246 | 729 |
| Fat oval, guessing what's unbuilt | 16 | 10406 | 1369 |

**What a cube cost to build.** 604us now. Before the neighbour lists were shared out it was 1374us, 15 areas a cube. 67% was `GetAdjacentAreaDistances`, 62us an area, and 20% `FindInBox`.
