# The csoldiers on the new API

**Agents, read all four of these, start to finish, before you plan, answer or change anything in the path rewrite.**
They lean on each other, one on its own will mislead you. A long one comes in pages, keep going to the last line.

- [PATH_REWRITE_PLAN.md](PATH_REWRITE_PLAN.md), where it's going, and the steps to get there
- [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md), how it works today, and what's built already
- [PATH_REWRITE_DEAD_ENDS.md](PATH_REWRITE_DEAD_ENDS.md), what got ruled out, and why
- PATH_REWRITE_CSOLDIERS.md, this one, every csoldier task, rewritten

Every task in `terminator_nextbot_csoldier/shared.lua`, and the helpers they path through, written on `PathTo`.
Only the pathing. What each task decides, and when, doesn't change.
Read the plan's The request first.


## The pieces, old to new

| Today | Now |
|---|---|
| `InvalidatePath()` in `OnStart`, then the task paths | Gone, it builds or adopts on its own |
| `InvalidatePath()` in `OnStart`, then it holds or drives itself | `PathStop` |
| no `InvalidatePath()`, then it drives itself with `GotoPosSimple` | `PathStop` too, allies read where it's going |
| `primaryPathInvalidOrOutdated( pos )`, `SetupPathShell( pos )`, `if not primaryPathIsValid()` | `PathTo`, then `status == "failed"` |
| `AddAreasToAvoid`, `avoidThreatAreas`, `SetupFlankingPath` before building | `buildCosts` |
| `areaIsReachable( snapped.area )` before building | Gone, `"failed", "knownUnreachable"` |
| `ControlPath2( aim )` | `request.lookAlongPath = aim` |
| `ControlPath2() == true` | `status == "arrived"` |
| `not primaryPathIsValid()` in the task's own think | `status == "failed"`, or no `PathTo` this think |
| `not primaryPathIsValid()` anywhere else, the priority coroutine, an ally | `not HasPath` |
| `MyPathLength() < 50 and Distance2D( GetEnd() ) < 300` | `reason == "offnav"` |
| `data.Unreachable`, set on a failure, read next think | this think's `status == "failed"` |
| `givenItAChance` | Gone, a task started inside the build throttle gets `"waitingToBuild"` |
| `GetPath():GetEnd()`, `GetPathDistanceToGoal()`, `GetPath():GetLength()` | `PathEndPos`, `PathDistanceToGoal`, `PathLength`, nil with no plan |
| `term_ExpensivePath` | `plan.expensive` |
| a check right after building, the killzone | when `plan.buildStartedAt` isn't the one it last checked |


## Costs

At file scope, beside `walkTowards`. Each runs when a build starts, never per think.

```lua
-- round the enemy at a distance, round every threat near them, and well clear of where we got hurt
-- hardMinRadius and threats are the cover search's, kept on data for this
local function coverCosts( self, myTbl, data )
    if not myTbl.HasBrains then return end
    local costs = {
        flanks = { { area = data.enemysNav, radius = data.hardMinRadius } },
        hazardousAreasMul = 50,
    }
    addThreatFlanks( costs.flanks, data.ThreatEnts, data.hardMinRadius )
    return costs

end

-- half the time, a weird way in to surprise them, the corridor round their area
local function rushCosts( self, myTbl, data )
    if not myTbl.HasBrains or math.random( 0, 100 ) >= 50 then return end
    local duelDist = myTbl.GetRealDuelEnemyDist( self, myTbl )
    local _, threatEnts = myTbl.GetNearbyThreats( self, myTbl, myTbl.GetEnemy( self ), duelDist, 3 )
    local costs = {
        flanks = { { area = data.enemysNav } },
        hazardousAreasMul = 50,
    }
    addThreatFlanks( costs.flanks, threatEnts, duelDist * 0.25 )
    return costs

end

-- with another hunter about, round the corridor to the goal's own area
local function approachCosts( self, myTbl, data )
    if not myTbl.HasBrains or not myTbl.GetOtherHuntersProbableEntrance( self ) then return end
    return { flanks = { { area = data.snappedArea } } }

end

-- round avoidPos, at 0.8 of the distance to it
local function walkCosts( self, myTbl, data )
    local area = data.avoidPos and terminator_Extras.getNearestPosOnNav( data.avoidPos ).area
    if not IsValid( area ) then return end
    return { flanks = { { area = area, radius = entMeta.GetPos( self ):Distance( data.avoidPos ) * 0.8 } } }

end
```
`avoidThreatAreas` becomes `addThreatFlanks( flanks, threatEnts, radius )`, it adds a flank for each threat's area instead of pricing them on self.
Today its bubbles went on before `SetupFlankingPath` set the goal's area to leave out, so they could cover it, the lag spike [pathoverrides.lua:402-403](lua/entities/terminator_nextbot/pathoverrides.lua#L402-L403) warns of. `Build` leaves the goal's area out of every flank.
The intercept flanks with `FlankRoundOtherHunters`, the base's.


## The helper

**`walkTowards( self, myTbl, data, pos, avoidPos )`**
The csoldiers' own request API, written before there was one. Four callers, regroup, investigate, contain, surround.
```lua
-- path to pos and take a step along it, false if there's no way there
-- give avoidPos to go around it, like where the enemy was
local function walkTowards( self, myTbl, data, pos, avoidPos )
    data.request = data.request or { parentTask = data, buildCosts = walkCosts }
    -- a goal it moves at most once a second, as now
    if data.NextNewPath < CurTime() then
        data.NextNewPath = CurTime() + 1
        data.request.pos = pos
        data.avoidPos = avoidPos

    end
    data.request.lookAlongPath = not myTbl.IsSeeEnemy
    return myTbl.PathTo( self, myTbl, data.request ) ~= "failed"

end
```
The `coroutine_yield()` before following goes, `PathWalk` moves the body after the task.


## Readers

**`killzoneAlongPath`**
```lua
local plan = myTbl.m_PathPlan
if not plan or plan.failed then return 0 end
return term_Heat.GetMaxAlong( "term_deaths", myTbl.isTerminatorHunterChummy, plan.path.areas )
-- the areas list the plan keeps, built once, not a GetAllSegments copy each call
-- whole paths, it now sees killzones near the start of a long path, see the plan's Whole paths
```

**`PopulateWithAreaOccupiedCounts`**
```lua
if math.random( 0, 100 ) < 50 then
    local allyEnd = allysTbl.PathEndPos( ally, allysTbl )
    allyPathEndArea = allyEnd and terminator_Extras.getNearestNav( allyEnd )

end
```


## Handlers

**`soldier_fearsounds_handler`**, priority coroutine
Kills every movement task, decides, `RestartMotionCoroutine`. A build mid yield is dropped.
Killing the tasks lets go of the build. `clearSearchState` still has to clear `m_PathBuilding`, for restarts that don't end the task, see Found while planning in [PATH_REWRITE_NOW.md](PATH_REWRITE_NOW.md).
Csoldiers drop the motion coroutine more than anything, it's in eight movement tasks here.
It's fleeing a grenade, so `PathStop` after killing them, see the plan's Tasks that don't path.

**`soldier_vehicledanger_handler`**, priority coroutine
The same, once a second, when a strider or gunship's made it too dangerous where we're headed. `PathStop` too.
It reads `data.CurrentTaskGoalPos` to see where an intercept's going, keep setting it.

**`soldier_heat_handler`, `soldier_meleeattack_handler`, `soldier_handler`**
No pathing.

**`movement_handler`**
No pathing. It decides, `TermSoldier_Decide`.


## Standing, or driving itself

**`movement_walkslowtowardsenemy`, `movement_standandshoot`, `movement_suppress`**
```lua
-- OnStart, new
myTbl.PathStop( self, myTbl )
-- GotoPosSimple to their goal, unchanged
```
Today none invalidates. The last task's path stays, allies count its end as taken, patrol follows it.

**`movement_squadhold`**
```lua
-- OnStart
myTbl.PathStop( self, myTbl ) -- was InvalidatePath
```


## Going after the enemy

**`movement_approachenemy`**
```lua
-- OnStart, the InvalidatePath goes
data.request = { parentTask = data, buildCosts = approachCosts }

-- a new goal at most every 0.1 to 0.25s, as now
if toPos and data.NextPathBuild < CurTime() then
    data.NextPathBuild = CurTime() + math.Rand( 0.1, 0.25 )
    local snapped = terminator_Extras.getNearestPosOnNav( toPos )
    data.snappedArea = snapped.area
    data.request.pos = snapped.pos

end
local status, reason
if data.request.pos then
    data.request.lookAlongPath = not myTbl.IsSeeEnemy
    status, reason = myTbl.PathTo( self, myTbl, data.request )

end

-- every new plan, checked once
local plan = myTbl.m_PathPlan
if plan and plan.buildStartedAt ~= data.checkedBuildStartedAt then
    data.checkedBuildStartedAt = plan.buildStartedAt
    if myTbl.HasBrains and not myTbl.TermSoldier_Fearless and myTbl.PathCrossesKillzone( self, myTbl ) then
        myTbl.TermSoldier_Decide( self, myTbl, "movement_approachenemy", "killzoneahead" )
        return

    end
end
...
elseif reason == "offnav" then "pathstuck"
elseif status == "failed" then "enemyunreachable"
elseif status == "arrived" and not myTbl.IsSeeEnemy then "arrivedenemygone"
elseif ... approached
    -- an important path, don't waste it
    if plan and plan.expensive and myTbl.DistToEnemy * 1.15 > myTbl.PathLength( self, myTbl ) then return end
```
The flank today: flank, unreachable if that failed, then plain if it hadn't flanked. A flank never fails where plain wouldn't, so that's one build now.
`data.Unreachable` and `givenItAChance` go, see the plan's Failing is the plan's to remember. Today one failure ended the chase for good, even with the enemy walking somewhere reachable. Now a goal that's moved builds again.

**`movement_shootfromcover`**
```lua
-- OnStart, the InvalidatePath goes
data.request = { parentTask = data, buildCosts = coverCosts }

-- the cover search, unchanged, it keeps what the costs read
data.enemysNav, data.hardMinRadius = enemysNav, hardMinRadius -- data.ThreatEnts it keeps already

-- a new goal at most every 0.1 to 0.25s, as now
if data.CurrentTaskGoalPos and data.CurrentTaskGoalPos ~= data.request.pos and data.NextNewPath < CurTime() then
    data.NextNewPath = CurTime() + math.Rand( 0.1, 0.25 )
    data.request.pos = data.CurrentTaskGoalPos
    tell allies in the line of fire to get out the way, unchanged, it's about the goal, not the path

end
local status
if data.CurrentTaskGoalPos then
    data.request.lookAlongPath = not seeEnemy and lookAlongPath
    status = myTbl.PathTo( self, myTbl, data.request )

end
local going = status == "moving"

if not seeEnemy and not going then justLookAt, unchanged
...
elseif ( status == "arrived" or not going ) and sinceLastSpotted > 6 then "lostenemypathdone"
elseif status == "arrived" and bearing > 15 and not seeEnemy then "flankchance"
elseif not seeEnemy and sinceLastSpotted > 1 and not going then "lostenemy"
elseif status == "arrived" then data.CurrentTaskGoalPos = nil
```
Today it only repathed when the goal moved past the repath bands. It still does, `PathTo` builds when `request.pos` has moved past the repath distance.

**`BehaveUpdatePriority`**, the step aside when they're aiming at us
```lua
-- was primaryPathIsValid, false mid build, it still steps aside while it's stood thinking
if myTbl.HasPath( self, myTbl ) and not myTbl.PathSecondsBuilding( self, myTbl ) then return end
-- GotoPosSimple, unchanged
```

**`movement_rushsmartandshoot`**
```lua
-- OnStart, new
data.request = { parentTask = data, buildCosts = rushCosts }

-- the goal, the furthest of the enemy's area and those leading into it, unchanged
data.enemysNav = enemysNav
data.request.pos = data.CurrentTaskGoalPos
local status
if data.request.pos then
    data.request.lookAlongPath = lookAlongPath
    status = myTbl.PathTo( self, myTbl, data.request )

end
local going = status == "moving"

if not seeEnemy and not going then justLookAt, unchanged
...
elseif status == "arrived" then arrivedenemygone, or rushedclose, unchanged
elseif not going and not goodEnemy and sinceLastSpotted > 6 then "rushlostenemy"

-- ShouldCrouch
if ( myTbl.PathDistanceToGoal( self, myTbl ) or math.huge ) < duelDist / 4 then return true end
```

**`movement_intercept`**
```lua
-- OnStart, new
data.request = { parentTask = data, buildCosts = myTbl.FlankRoundOtherHunters }

-- a new goal from the intercept, unchanged, but areaIsReachable goes, "knownUnreachable" says it
if needNewGoal and canDoNewGoal then
    local posOnNav = terminator_Extras.getNearestPosOnNav( lastInterceptPos )
    self.LastEnemyShootPos = posOnNav.pos + self:GetViewOffset()
    data.CurrentTaskGoalPos = posOnNav.pos
    data.request.pos = posOnNav.pos
    myTbl.lastInterceptPos = nil -- burn this pos, it's taken
    data.InterceptPos = nil

end
local status
if data.request.pos then
    data.request.lookAlongPath = not myTbl.IsSeeEnemy
    status = myTbl.PathTo( self, myTbl, data.request )

end

-- every new plan, checked once, as approachenemy
...killzoneahead

if status == "arrived" then data.CurrentTaskGoalPos = nil end
...
elseif status == "arrived" then "interceptdud"
elseif status ~= "moving" then "enemyunreachable" -- failed, or nothing to intercept

-- ShouldCrouch, PathDistanceToGoal nil-safe, as rush
```
The intercept pos was burned when the path built. It's burned when the goal's taken now, the same think in practice.
`data.Unreachable` goes. Once set, it wiped every new intercept spot every think, squad contacts included.


## Squad moves

**`movement_regroup`, `movement_investigate`, `movement_contain`, `movement_surround`**
```lua
-- OnStart, the InvalidatePath goes, data.NextNewPath = 0 stays, walkTowards reads it
-- walkTowards as above, unchanged at each call
```
Contain and surround stand at their spot without calling `walkTowards`, so nothing walks.


## Spreading out

**`movement_fanout`**
```lua
-- goal picking unchanged
local status
if data.CurrentTaskGoalPos then
    data.request = data.request or { parentTask = data }
    data.request.pos = data.CurrentTaskGoalPos
    data.request.lookAlongPath = not seeEnemy
    status = myTbl.PathTo( self, myTbl, data.request )

end
...
if status == "arrived" or ( data.CurrentTaskGoalPos and self:GetRangeTo( data.CurrentTaskGoalPos ) < 25 ) then
...
elseif status == "failed" then data.CurrentTaskGoalPos = nil
```

**`movement_patrol`**
```lua
-- following the leader
elseif math.Rand( 0, 100 ) < 75 and leaderTbl.PathEndPos( leader, leaderTbl ) then
    data.CurrentTaskGoalPos = leaderTbl.PathEndPos( leader, leaderTbl ) -- go where leader is going

-- a new goal at most every 0.25 to 0.5s, as now
if data.NextNewPath < CurTime() then
    data.NextNewPath = CurTime() + math.Rand( 0.25, 0.5 )
    data.request = data.request or { parentTask = data }
    data.request.pos = data.CurrentTaskGoalPos

end
local status
if data.request and data.request.pos then
    data.request.lookAlongPath = not seeEnemy
    status = myTbl.PathTo( self, myTbl, data.request )

end
...
elseif status == "arrived" then data.CurrentTaskGoalPos = nil end
```
An arrived leader has no plan, so a follower heads for the leader, not where the leader stopped.
A follower clears its goal on arriving, but `request.pos` keeps it until `NextNewPath`. `PathTo` already says arrived there, nothing walks.


## Base tasks the csoldiers use

`movement_wait`, `movement_getweapon`, `movement_followtarget`, `movement_backthehellup`, `movement_backthehellup_frompos`, `reallystuck_handler` and the others in the task list.
They go over with the base's own, step 6.
`ENT.PathGoalToleranceFinal = 50` comes off, the hull tolerance is 50.
