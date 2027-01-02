-- the path follower, for anything with a pathfinder to build paths and check lines with, terminators and big vehicles alike, see PATH_REWRITE_PLAN.md
-- the task asks where to go, the follower takes it from there, and says how it's going, "moving", "arrived", or "failed" and why
--
-- terminator_Extras.Paths.Init( ent, pathfinder ) -- first thing when it spawns, readies its tables, pathfinder is how it builds paths, see Pathfinders
-- terminator_Extras.Paths.Attach( ENT ) -- optional, as a class's file loads, every one of it gets the methods without a copy each
--
-- every think, data is the task's own, see StartTask in terminator_sharedbrain/sv_tasks.lua, the plan's that task's
-- local status, reason = myTbl.PathTo( self, myTbl, { parentTask = data, pos = pos } )
-- if status == "moving" then
--     local approach = myTbl.PathApproachPos( self, myTbl ) -- where to head, for a body that moves itself
-- elseif status == "failed" then
--     -- no path, it drives itself straight there, the map will always surprise us, keep calling PathTo
-- end
--
-- PathTo is PathNeedsBuild, PathBuild and PathFollow in one, they're there for a task that needs them apart
--
-- start at PathFollow, Following is what it does every think, Stuck is unstucking
-- a task that ends lets go of the plan it owns, see terminator_sharedbrain/sv_tasks.lua's endTask
-- terminator_debug_paths draws every plan, see Debugging
terminator_Extras = terminator_Extras or {}

local Paths = terminator_Extras.Paths or {}
terminator_Extras.Paths = Paths

local entMeta = FindMetaTable( "Entity" )
local CurTime = CurTime

--[[------------------------------------
    Pathfinders
    what a body builds its paths over, and how it checks a line, handed to Init, kept, not copied
    a pathfinder doesn't know the follower, the follower doesn't know the pathfinder, a crossing's key is only ever handed back

    Build( ent, from, to, flags, stillWanted ), returns { status, points, segKeys }, anything else on it is the pathfinder's own
        status, "found", "partial" to the end of what it knows, "pending" nothing known where it starts yet, "none" no way there
            "cancelled", stillWanted said no, the terminator's term_cancelPathGen
        points, Vectors, from where it starts, the corners to walk
        segKeys, [i] = the crossing into points[i], what a flag goes on
        flags, [key] = { tier, expires }, every crossing it got stuck on, the pathfinder prices them
        stillWanted, function(), bool, a build that yields asks it as it goes, false and it stops
        in a coroutine it can yield, the plan it's for only takes what it found once it's done, see build
    CanWalkLineTo( ent, pos ), bool, whether it can head straight from where it is to pos
    CanSeePoint( ent, pos ), bool, optional, whether it sees a corner from where it is, checked alongside CanWalkLineTo where a look aims, nil it always does, see Following
    LegSpeed( ent, from, to ), number, optional, units a second it'd go along that stretch of a plan, a look reaches aheadSeconds at the slowest, nil no limit
    Changed( ent, plan ), bool, optional, what plan.path was built from has changed since
    Grown( ent, plan ), bool, optional, it knows more past the end of a partial plan than when it built it, building again gets further
    SameGoal( ent, a, b ), bool, optional, whether two goals are the same place, a new plan there keeps the stuck clock, see Stuck
    OnPathStuck( ent, pos, approach ), optional, it's getting nowhere, anything the pathfinder can look at again
    ReachedGoal( ent, pos, goal, radius ), bool, optional, whether pos counts as at the task's goal, straight line distance without one
    ReachedPoint( ent, pos, corner, radius ), bool, optional, the same for a corner of its plan, or where it's backing off to
        a body that stands off what holds it, its corners up where it'd stand, measures across what holds it
    DrawKey( ent, key, flag, duration ), optional, where a flagged crossing is, for Paths.Draw
    flags, table, optional, one store every body on this pathfinder shares, without one each keeps its own
    cfg, table, optional, numbers that differ from Paths.Defaults
--------------------------------------]]

-- a pathfinder's cfg falls back to these, refilled in place, so it still does after a save
local defaults = terminator_Extras.TuningTable( Paths, "Defaults", {
    tolerance = 50, -- this close to the goal, it's arrived
    reachedWithin = 100, -- this close to a corner, it's on to the next, this close to where it's backing off to, it's there
    approachCheckSeconds = 0.2, -- how often it looks for the furthest corner it can head straight for, each look a few traces, see approachChecks
    approachChecks = 4, -- places a look checks it can head straight for and see, at most, the furthest first
    -- how far the plan may stray from the straight line to a corner further on, and the line still follows it, see Following
    -- a diagonal of steps strays about half a step, down into a street and up the other side strays the street's depth
    mostOffPath = 100,
    -- and how many times the straight line's way the plan's way there can be, both grid walked, |dx| + |dy| + |dz|
    -- a diagonal of steps is 1, down into a street and back up is 1 plus twice its depth over its width, round a lamp post a little over 1
    mostDetour = 1.3,
    -- and how many seconds ahead, straight there at the slowest it'd go on the way, with the pathfinder's LegSpeed, without one any
    -- up to speed on open ground that's far, climbing a wall it never gets up to speed, so it's close
    aheadSeconds = 3,
    replanCheckSeconds = 0.5, -- how often it asks whether the plan needs building again
    -- a partial plan's built again with this many seconds left at the speed it's going, or this share of it left, whichever's further
    -- walked nearly to its end first, a wrong guess was walked all the way
    partialAgainShare = 0.5, -- not for a pathfinder with Grown, it's told when there's more to know, building before that finds the same way
    partialAgainSeconds = 4,
    partialKeptSeconds = 2, -- the new one ended no nearer the goal, it keeps the old, and tries again after this
    -- a goal that's moved this far, or this share of how far off it is, a far goal can drift further, wants a new plan
    repathLeast = 150,
    repathShare = 0.25,
    unreachableSeconds = 3, -- failed, it won't build for that goal again for this long
    -- getting nowhere, no nearer by progressDistance in noProgressSeconds, see Stuck
    noProgressSeconds = 10,
    progressDistance = 100,
    backOffDistance = 200, -- back over what it just walked
    backOffSeconds = 6, -- backing off, it gives up and builds again after this
    mostUnstucks = 3, -- unstucking this many times inside unstuckWindowSeconds, it gives up, "stuck"
    unstuckWindowSeconds = 30,
    stuckSeconds = 5, -- given up, it won't build again for this long
    followGapSeconds = 1, -- not followed this long, nothing was trying to move it, getting nowhere starts over
} )

--[[------------------------------------
    Flags
    every crossing it got stuck on, one store per pathfinder if it shares one, otherwise each body's own
    the pathfinder prices them, it only ever sees the ones still on
--------------------------------------]]

-- how long a flag's on, then flagged again while it's still on, the terminator's flagConnectionAsShit
-- a pathfinder prices each tier, see RouteWalk.flagCosts in sv_bigvehiclecfg.lua
local flagSeconds = { 120, 520 }

local function flagsOf( myTbl )
    return myTbl.m_Pathfinder.flags or myTbl.m_PathFlags

end

local function pruneFlags( flags, now )
    for key, flag in pairs( flags ) do
        if flag.expires <= now then flags[key] = nil end

    end
end

local function flag( myTbl, key, now )
    if key == nil then return end
    local flags = flagsOf( myTbl )
    local was = flags[key]
    local tier = was and was.expires > now and math.min( was.tier + 1, #flagSeconds ) or 1
    flags[key] = { tier = tier, expires = now + flagSeconds[tier] }

end

--[[------------------------------------
    The plan
    myTbl.m_PathPlan, one per body, a body has one body
    request, the table PathBuild was handed, parentTask, pos, tolerance
    path, what the pathfinder's Build handed back, status, points, segKeys
    headingIndex, the corner it's heading for, points[1] is where it started
    passedIndex, the last corner it passed, a look ahead puts headingIndex several past it, so what it's crossing now is passedIndex + 1
    leftFrom, [i] = how far it is along the corners from points[i] to the end
    approachPos, where it's heading this think
    failed, why it can't, until failedUntil, then PathNeedsBuild asks for another go
    unstucking, see Stuck
    waitUntil, it's partial, and ends further from the goal than it is, it waits till then for a better one, see partialWait in PathBuild
    outdated, why it wants the same request built again, the next think does it, see PathFollow
--------------------------------------]]

-- the name of the task the request's for, what Paths.Release is handed
local function taskOf( request )
    return request.parentTask.myTaskName

end

-- whether pos counts as at goal, or at corner, the pathfinder's say, see Pathfinders
local function arrived( self, pathfinder, pos, goal, radius )
    if pathfinder.ReachedGoal then return pathfinder.ReachedGoal( self, pos, goal, radius ) end
    return pos:DistToSqr( goal ) <= radius * radius

end

local function reached( self, pathfinder, pos, corner, radius )
    if pathfinder.ReachedPoint then return pathfinder.ReachedPoint( self, pos, corner, radius ) end
    return pos:DistToSqr( corner ) < radius * radius

end

-- how far it has left, along the corners, or straight to the goal without any
local function distanceToGoal( plan, pos )
    local points = plan.path.points
    local index = plan.headingIndex
    if index < 1 then return pos:Distance( plan.request.pos ) end
    return pos:Distance( points[index] ) + plan.leftFrom[index]

end

-- the request as it's kept, a copy, the task's own can change after, a goal Vector it moves included
local function keep( myTbl, request )
    local kept = {}
    for key, value in pairs( request ) do kept[key] = value end
    kept.pos = Vector( request.pos )
    kept.tolerance = request.tolerance or myTbl.m_Pathfinder.cfg.tolerance
    return kept

end

-- how far a plan stops from its goal
local function endToGoal( plan )
    local points = plan.path.points
    return points[#points]:Distance( plan.request.pos )

end

-- how fast it's going along its plan
local function speedAlong( self, pathfinder, plan, pos )
    if pathfinder.LegSpeed then return pathfinder.LegSpeed( self, pos, plan.approachPos ) end
    return self:GetVelocity():Length()

end

-- whether two goals are the same place, the pathfinder's SameGoal, the same spot without one
local function sameGoal( self, pathfinder, a, b )
    if a == b then return true end
    return pathfinder.SameGoal ~= nil and pathfinder.SameGoal( self, a, b )

end

-- when a new plan's worth walking, nil now, see partialWait in PathBuild
-- one wait, however many plans it goes through, and wherever its goal moves, it's over once one goes the right way
-- a chase moves its goal every few seconds, starting over each time, it stood there forever
local function waitUntil( self, myTbl, plan )
    local request = plan.request
    if not request.partialWait or plan.path.status ~= "partial" or endToGoal( plan ) < self:GetPos():Distance( request.pos ) then
        myTbl.m_PathWaitingSince = nil
        return

    end
    myTbl.m_PathWaitingSince = myTbl.m_PathWaitingSince or CurTime()
    return myTbl.m_PathWaitingSince + request.partialWait

end

-- |dx| + |dy| + |dz|, what a plan stepping over the grid walks, so a diagonal of steps walks as far as its straight line does
local function gridWalk( a, b )
    local ax, ay, az = a:Unpack()
    local bx, by, bz = b:Unpack()
    return math.abs( bx - ax ) + math.abs( by - ay ) + math.abs( bz - az )

end

-- how many times the straight line's way, grid walked, the plan's way there is, planWalk, 1 as straight as it gets
local function detour( planWalk, pos, target )
    return planWalk / math.max( gridWalk( pos, target ), 1 )

end

-- whether it can head straight for point and see it, see CanSeePoint in Pathfinders
local function canHeadFor( self, pathfinder, point )
    if not pathfinder.CanWalkLineTo( self, point ) then return false end
    local canSee = pathfinder.CanSeePoint
    return not canSee or canSee( self, point )

end

-- the corner a new plan starts from, the nearest to where the body is now, it can walk on a long way while the plan builds
-- only corners about as far along as it's walked since, the plan can come back under it later on, off a roof, that's not where it's up to
-- and one it can head straight for, the next one from where it started if there's none
local function firstHeading( self, pathfinder, points, pos )
    local count = #points
    if count <= 2 then return count end
    local cfg = pathfinder.cfg
    local start = points[1]
    local startDistSqr = pos:DistToSqr( start )
    local nearer = {}
    local planWalk = 0
    for i = 2, count do
        planWalk = planWalk + gridWalk( points[i - 1], points[i] )
        if detour( planWalk, start, pos ) > cfg.mostDetour then break end
        local distSqr = pos:DistToSqr( points[i] )
        if distSqr < startDistSqr then
            nearer[#nearer + 1] = {
                index = i,
                distSqr = distSqr,
            }

        end
    end
    table.sort( nearer, function( a, b ) return a.distSqr < b.distSqr end )
    for i = 1, math.min( #nearer, cfg.approachChecks ) do
        local index = nearer[i].index
        if canHeadFor( self, pathfinder, points[index] ) then return index end

    end
    return 2

end

-- a fresh plan for request, kept already, the pathfinder's build, then what it found, all at once
-- the build can yield, the plan it'd replace is still the one followed and read meanwhile, see PathApproachPos
-- PathStop, the task ending, or another build starting while it's yielded cancels it, see Paths.Release
-- returns the plan, nil cancelled
local function build( self, myTbl, request )
    local cfg = myTbl.m_Pathfinder.cfg
    local flags = flagsOf( myTbl )
    pruneFlags( flags, CurTime() )

    local plan = { request = request }
    myTbl.m_PathBuilding = plan
    local path = myTbl.m_Pathfinder.Build( self, self:GetPos(), request.pos, flags, function() return myTbl.m_PathBuilding == plan end )
    if myTbl.m_PathBuilding ~= plan then return end
    myTbl.m_PathBuilding = nil
    -- from here nothing yields
    local now = CurTime()
    plan.path = path
    plan.headingIndex = firstHeading( self, myTbl.m_Pathfinder, path.points, self:GetPos() )
    plan.passedIndex = math.min( math.max( plan.headingIndex - 1, 1 ), #path.points )
    plan.nextApproach = 0
    plan.nextReplanCheck = now + cfg.replanCheckSeconds

    local points = path.points
    local leftFrom = {}
    local left = 0
    leftFrom[#points] = 0
    for i = #points - 1, 1, -1 do
        left = left + points[i]:Distance( points[i + 1] )
        leftFrom[i] = left

    end
    plan.leftFrom = leftFrom
    plan.approachPos = points[plan.headingIndex] and Vector( points[plan.headingIndex] ) or Vector( request.pos )

    if path.status == "none" then
        plan.failed = "unreachable"
        plan.failedUntil = now + cfg.unreachableSeconds

    end
    return plan

end

-- the new plan in place of the old, the stuck clock carries on for the same task and the same place, see Stuck
-- how far it has left means something else on the new plan, the best moves by the difference, so it keeps what it's earned
-- a failed one's clock was on the straight line to the goal, see stuckStraightAt, it starts over
local function takeOver( self, myTbl, old, new )
    myTbl.m_PathPlan = new
    if old and taskOf( old.request ) ~= taskOf( new.request ) then myTbl.m_PathWaitingSince = nil end
    -- here, not in build, one it built and didn't take has nothing to wait for
    new.waitUntil = waitUntil( self, myTbl, new )
    if not old or old.failed or not old.progressSince or taskOf( old.request ) ~= taskOf( new.request ) then return end
    if not sameGoal( self, myTbl.m_Pathfinder, old.request.pos, new.request.pos ) then return end

    local pos = self:GetPos()
    new.progressSince = old.progressSince
    new.progressBest = old.progressBest + distanceToGoal( new, pos ) - distanceToGoal( old, pos )

end

--[[------------------------------------
    Stuck
    no nearer for a while, it flags the crossing it's failing, the pathfinder prices it, the next build goes round
    then it backs off over what it just walked, it knows it can, and builds again from there, the task just keeps getting "moving"
    unstucking too often too quickly, it gives up, "failed", "stuck"
    it audits, it only asks whether it got nearer, never why not, a body excused while busy got stuck in a loop of being busy
    only something else taking over moving it pauses the clock, see PathPause
    a new plan to the same place keeps the clock, see takeOver, a goal that keeps moving, a chase, still gets stuck
--------------------------------------]]

-- walking back over the corners it's passed, distance from pos
local function backOffTo( plan, pos, distance )
    local points = plan.path.points
    local at = pos
    for i = plan.passedIndex, 1, -1 do
        local corner = points[i]
        local step = at:Distance( corner )
        if step >= distance then return at + ( corner - at ) * ( distance / step ) end
        distance = distance - step
        at = corner

    end
    if at == pos then return end
    return Vector( at )

end

local function startUnstucking( self, myTbl, plan, pos, now )
    local cfg = myTbl.m_Pathfinder.cfg

    local unstucks = myTbl.m_PathUnstucks
    for i = #unstucks, 1, -1 do
        if now - unstucks[i] > cfg.unstuckWindowSeconds then table.remove( unstucks, i ) end

    end
    unstucks[#unstucks + 1] = now
    flag( myTbl, plan.path.segKeys[plan.passedIndex + 1], now )
    if #unstucks > cfg.mostUnstucks then
        plan.failed = "stuck"
        plan.failedUntil = now + cfg.stuckSeconds
        return

    end

    local to = backOffTo( plan, pos, cfg.backOffDistance )
    if not to then
        plan.outdated = "cornered"
        return

    end
    plan.unstucking = { to = to, giveUpAt = now + cfg.backOffSeconds }
    plan.approachPos = Vector( to )

end

-- whether it's got nowhere for a while, the clock starts over while it's paused
local function noProgress( myTbl, plan, left, now )
    local cfg = myTbl.m_Pathfinder.cfg
    if now < myTbl.m_PathPausedUntil or not plan.progressSince or left < plan.progressBest - cfg.progressDistance then
        plan.progressBest = left
        plan.progressSince = now
        return false

    end
    if now - plan.progressSince < cfg.noProgressSeconds then return false end
    plan.progressBest = left
    plan.progressSince = now
    return true

end

-- getting nowhere straight at the goal, failed or nothing known yet, there's no plan to back off over, the pathfinder gets a look
local function stuckStraightAt( self, myTbl, plan, pos, now )
    local goal = plan.request.pos
    local pathfinder = myTbl.m_Pathfinder
    if noProgress( myTbl, plan, pos:Distance( goal ), now ) and pathfinder.OnPathStuck then pathfinder.OnPathStuck( self, pos, goal ) end

end

--[[------------------------------------
    Following
    the index moves on within reachedWithin of its corner, once it's past it and can head straight for the next, or once it heads straight for one further on
    it heads for a corner further on, so it doesn't zig zag corner to corner, a look marches the corners from the next, see lookForApproach
    on past each while the plan there stays within mostOffPath of the straight line to it, its way there's no more than mostDetour of the line's
    and it'd get there within aheadSeconds, at the slowest it'd go on the way, see LegSpeed in Pathfinders
    then as far along the next leg as still holds all three
    so across a valley, off a building, round one, it stops where the plan turns away, it marches far over open ground at speed, and stays close climbing
      near the line alone, at a street's edge, seeing down, it marched up the far side
    then it has to be able to head straight there and see it, or it checks back toward the next corner, see approachChecks
      every place it checks held the march's checks, a hidden next corner handing it the one after skipped them, and it crept on a corner a look across a street
    what the look tried before, all of it ended up aiming at the end of the plan
      a shortcut share, a fairly straight plan never got under it, so nothing stopped the look
      whether something held it along the line, the air beside a wall, or over a narrow valley, held it, a hull trace through it hit nothing
    a fixed distance along the plan was too short on open ground, and too long among buildings, it aimed across a street to the next roof through the air
    it builds again only when it has to, a partial plan running out, or what's past its end known now, nothing known yet, the pathfinder changing under it
    every build from scratch, two near equal ways round a building swapped, and it dithered
    it builds the same request again itself, asking the task would have it pick a goal again, a wander would pick a new one
--------------------------------------]]

-- past the corner it's heading for, along the way it came in
local function pastCorner( points, index, pos )
    local from, to = points[index - 1], points[index]
    if not from then return false end
    local seg = to - from
    return ( pos - to ):Dot( seg ) > 0

end

local function moveIndexOn( self, pathfinder, plan, pos, looking )
    local points = plan.path.points
    local count = #points
    local within = pathfinder.cfg.reachedWithin
    while plan.headingIndex < count and reached( self, pathfinder, pos, points[plan.headingIndex], within ) do
        plan.headingIndex = plan.headingIndex + 1

    end
    if looking and plan.headingIndex < count and pastCorner( points, plan.headingIndex, pos ) and pathfinder.CanWalkLineTo( self, points[plan.headingIndex + 1] ) then
        plan.headingIndex = plan.headingIndex + 1

    end
end

-- how far the plan strays from the straight line from pos to target, its farthest corner of points[first] to points[last]
-- along a leg the distance to a straight line only bends one way, so a leg's farthest from it at one of its ends, the corners are enough
local function strays( points, first, last, pos, target )
    local ax, ay, az = pos:Unpack()
    local bx, by, bz = target:Unpack()
    local dx, dy, dz = bx - ax, by - ay, bz - az
    local lengthSqr = dx * dx + dy * dy + dz * dz
    local farthestSqr = 0
    for k = first, last do
        local qx, qy, qz = points[k]:Unpack()
        local ox, oy, oz = qx - ax, qy - ay, qz - az
        local t = lengthSqr > 0 and math.Clamp( ( ox * dx + oy * dy + oz * dz ) / lengthSqr, 0, 1 ) or 0
        ox, oy, oz = ox - dx * t, oy - dy * t, oz - dz * t
        local offSqr = ox * ox + oy * oy + oz * oz
        if offSqr > farthestSqr then farthestSqr = offSqr end

    end
    return math.sqrt( farthestSqr )

end

-- which leg it's on, the nearest of those up to the corner it's heading for
-- not whether it reached each corner, heading for one further on it cuts past the ones between
local function movePassedOn( plan, pos )
    local points = plan.path.points
    local here = { pos }
    local nearest = math.huge
    for i = plan.passedIndex, plan.headingIndex - 1 do
        local off = strays( here, 1, 1, points[i], points[i + 1] )
        if off <= nearest then
            nearest = off
            plan.passedIndex = i

        end
    end
end

-- halvings of the leg past the last corner that stayed, finding how far along it still does, ~1% of the leg
local partwayHalvings = 7

-- how many seconds ahead target is, straight there at slowest, the slowest the body goes along the plan's way there, see LegSpeed in Pathfinders
-- straight, not along the plan, along it a diagonal of steps ran out of time halfway and it hugged every corner
local function secondsTo( pos, target, slowest )
    if not slowest then return 0 end
    return pos:Distance( target ) / math.max( slowest, 1 )

end

-- the corner it'll head for, and where along the way there it heads, see Following
-- the look's why goes on the plan for the readout, approachWhy "strays", "detours", "far" or "end", approachStop the corner it stopped at
-- approachStrays, approachDetour and approachSeconds, how far the plan strayed from the line there, how many times the line's way it went, how far ahead it was
local function lookForApproach( self, pathfinder, plan, pos )
    local points = plan.path.points
    local count = #points
    local index = plan.headingIndex
    local cfg = pathfinder.cfg
    local most, mostDetour, ahead = cfg.mostOffPath, cfg.mostDetour, cfg.aheadSeconds
    local legSpeed = pathfinder.LegSpeed

    -- marching, on to each corner while the plan up to it stays near the straight line there, doesn't go much further than it, and it'd get there soon enough
    -- planWalk, the plan's way from pos to the corner before, grid walked, slowest, the slowest it goes on the way there, nil with no LegSpeed
    local aim, why, stop = index, "end", nil
    local planWalk = gridWalk( pos, points[index] )
    local slowest = legSpeed and legSpeed( self, pos, points[index] )
    local strayed, detoured, seconds
    for j = index + 1, count do
        local walk = planWalk + gridWalk( points[j - 1], points[j] )
        local slower = legSpeed and math.min( slowest, legSpeed( self, points[j - 1], points[j] ) )
        strayed = strays( points, index, j - 1, pos, points[j] )
        detoured = detour( walk, pos, points[j] )
        seconds = secondsTo( pos, points[j], slower )
        if strayed > most then why = "strays" elseif detoured > mostDetour then why = "detours" elseif seconds > ahead then why = "far" end
        if why ~= "end" then
            stop = j
            slowest = slower
            break

        end
        aim = j
        planWalk = walk
        slowest = slower

    end
    plan.approachWhy, plan.approachStop, plan.approachStrays, plan.approachDetour, plan.approachSeconds = why, stop, strayed, detoured, seconds

    -- then partway along the leg it stopped on, as far as still holds all three, heading for that leg's corner
    local aimIndex, aimPoint = aim, points[aim]
    if stop then
        local from, to = points[aim], points[stop]
        local lo, hi = 0, 1
        for _ = 1, partwayHalvings do
            local t = ( lo + hi ) * 0.5
            local point = LerpVector( t, from, to )
            local holds = strays( points, index, aim, pos, point ) <= most and detour( planWalk + gridWalk( from, point ), pos, point ) <= mostDetour and secondsTo( pos, point, slowest ) <= ahead
            if holds then lo = t else hi = t end

        end
        if lo > 0 then aimIndex, aimPoint = stop, LerpVector( lo, from, to ) end

    end
    if canHeadFor( self, pathfinder, aimPoint ) then return aimIndex, Vector( aimPoint ) end

    -- can't, the checks spread from there back toward the corner it's heading for, every one of them held the march's checks already
    -- with more corners than checks the near ones still get a look, none, it heads for the corner it's heading for
    local top = aimIndex == aim and aim - 1 or aim
    local span = top - index
    local checks = math.min( cfg.approachChecks - 1, span )
    for check = 0, checks - 1 do
        local j = checks == 1 and top or top - math.Round( check * ( span - 1 ) / ( checks - 1 ) )
        if canHeadFor( self, pathfinder, points[j] ) then return j, Vector( points[j] ) end

    end
    return index, Vector( points[index] )

end

-- why the plan wants building again, nil it doesn't
local function outdatedBecause( self, pathfinder, plan, pos )
    local status = plan.path.status
    if status == "pending" then return "pending" end
    -- before partial, a partial one can be kept, see worthLeavingFor, and this one's out of date
    if pathfinder.Changed and pathfinder.Changed( self, plan ) then return "changed" end
    if status ~= "partial" then return end

    if pathfinder.Grown and pathfinder.Grown( self, plan ) then return "grown" end
    local cfg = pathfinder.cfg
    local again = speedAlong( self, pathfinder, plan, pos ) * cfg.partialAgainSeconds
    if not pathfinder.Grown then again = math.max( again, plan.leftFrom[1] * cfg.partialAgainShare ) end
    if distanceToGoal( plan, pos ) <= again then return "partial" end

end

-- whether new's worth leaving plan for, both partial, only when it stops nearer the goal, or it's nearly at the end of plan
-- two near equal ones swapped, and it'd dither
local function worthLeavingFor( self, pathfinder, plan, new, pos )
    if plan.outdated ~= "partial" and plan.outdated ~= "grown" then return true end
    -- waiting for a better one it isn't walking any, nothing to dither between
    if plan.waitUntil and CurTime() < plan.waitUntil then return true end
    if new.path.status ~= "partial" then return true end
    local cfg = pathfinder.cfg
    if distanceToGoal( plan, pos ) <= cfg.reachedWithin + speedAlong( self, pathfinder, plan, pos ) then return true end
    return endToGoal( new ) < endToGoal( plan ) - cfg.progressDistance

end

-- backing off, true while it still is, then it builds again from where it got to
local function followUnstucking( self, myTbl, plan, pos, now )
    local unstucking = plan.unstucking
    local pathfinder = myTbl.m_Pathfinder
    if not reached( self, pathfinder, pos, unstucking.to, pathfinder.cfg.reachedWithin ) and now < unstucking.giveUpAt then return true end

    plan.unstucking = nil
    -- it walked away from the goal on purpose
    plan.progressSince = nil
    plan.outdated = "backedOff"
    return false

end

-- one think along the plan, the next corner, where to head, and whether it's getting nowhere
local function followPlan( self, myTbl, plan, pos, now )
    local pathfinder = myTbl.m_Pathfinder
    local cfg = pathfinder.cfg
    if plan.headingIndex < 1 then
        -- nothing known yet, it heads straight there
        plan.approachPos = Vector( plan.request.pos )
        stuckStraightAt( self, myTbl, plan, pos, now )
        return

    end

    local looking = now >= plan.nextApproach
    moveIndexOn( self, pathfinder, plan, pos, looking )
    movePassedOn( plan, pos )
    if looking then
        plan.nextApproach = now + cfg.approachCheckSeconds
        -- heading straight for a corner further on, the ones before it are done, how far it has left is from there
        -- left on the nearer one, cutting toward the further one takes it away from the nearer, and reads as getting nowhere
        plan.headingIndex, plan.approachPos = lookForApproach( self, pathfinder, plan, pos )

    end

    if noProgress( myTbl, plan, distanceToGoal( plan, pos ), now ) then
        if pathfinder.OnPathStuck then pathfinder.OnPathStuck( self, pos, plan.approachPos ) end
        startUnstucking( self, myTbl, plan, pos, now )

    end
end

-- what PathFollow says, anything but arrived
local function statusOf( plan )
    if plan.failed then return "failed", plan.failed end
    if plan.unstucking then return "moving", "unstucking" end
    if plan.waitUntil and CurTime() < plan.waitUntil then return "moving", "waiting" end
    return "moving", plan.path.status

end

--[[------------------------------------
    The follower
    every function here becomes a method of whatever Attach is handed, ENT.PathBuild and so on
    they take myTbl, the entity's table, the terminator's hot paths already have it
--------------------------------------]]

local methods = {}

--[[------------------------------------
    Name: ENT:PathNeedsBuild
    Desc: Whether parentTask should build a plan to pos. No plan of its own, its plan's failed and cooled down, or the goal's moved enough to matter.
        Arrived, anywhere it wouldn't count as arriving matters.
    Arg1: table | myTbl |
    Arg2: table | parentTask | The data of the task asking, see StartTask.
    Arg3: Vector | pos | Where it wants to go now.
    Ret1: bool |
--]]------------------------------------
function methods:PathNeedsBuild( myTbl, parentTask, pos )
    local plan = myTbl.m_PathPlan
    if not plan or taskOf( plan.request ) ~= parentTask.myTaskName then return true end
    if plan.failed then return CurTime() >= plan.failedUntil end

    local here = self:GetPos()
    local request = plan.request
    local tolerance = request.tolerance
    local pathfinder = myTbl.m_Pathfinder
    if arrived( self, pathfinder, here, request.pos, tolerance ) then return not arrived( self, pathfinder, here, pos, tolerance ) end

    local cfg = pathfinder.cfg
    local allowed = math.max( cfg.repathLeast, cfg.repathShare * here:Distance( pos ) )
    return request.pos:DistToSqr( pos ) > allowed * allowed

end

--[[------------------------------------
    Name: ENT:PathBuild
    Desc: A new plan, built now, it blocks, in a coroutine it can yield. Unstucking, it only changes where it goes back to, it doesn't build over the top.
        PathStop or the task ending while it's building cancels it, the old plan stays.
        A new plan to the same place, by the pathfinder's SameGoal, keeps the stuck clock, see Stuck.
    Arg1: table | myTbl |
    Arg2: table | request | Copied, the task's own can change after.
        parentTask, table, the data of the task asking, see StartTask, the plan goes when that task ends.
        pos, Vector, where to.
        tolerance, number or nil, this close it's arrived, the pathfinder's cfg.tolerance by default.
        whileBuilding, string or nil, while a build for it yields, "standStill", the default, PathApproachPos says nothing, the body stands
            "keepWalking", PathApproachPos keeps the plan it had, a body that steps on in a coroutine of its own walks on along it
        partialWait, number or nil, a partial plan that ends further from pos than it is now, it waits up to this many seconds for a better one
            it keeps building meanwhile, PathFollow says "waiting", the body should stand, nil it never waits
--]]------------------------------------
function methods:PathBuild( myTbl, request )
    request = keep( myTbl, request )
    local plan = myTbl.m_PathPlan
    if plan and plan.unstucking and taskOf( plan.request ) == taskOf( request ) then
        plan.request = request
        return

    end
    local new = build( self, myTbl, request )
    -- what it replaces is whatever's there once it's done
    if new then takeOver( self, myTbl, myTbl.m_PathPlan, new ) end

end

--[[------------------------------------
    Name: ENT:PathFollow
    Desc: One think of following, every think. See Following and Stuck.
        It can build the same request again, it blocks then like PathBuild.
    Arg1: table | myTbl |
    Arg2: table | parentTask | The data of the task following, only the task that asked follows.
    Arg3: Vector or nil | goal | Where the task wants to be now, arrived is there, the plan's goal by default, see PathTo.
    Ret1: string | "moving", "arrived" or "failed".
    Ret2: string | Why. Moving, "found", "partial", "pending", "waiting" or "unstucking". Failed, "unreachable", "stuck", "otherTasksPlan", or "noPlan".
--]]------------------------------------
function methods:PathFollow( myTbl, parentTask, goal )
    local plan = myTbl.m_PathPlan
    if not plan then return "failed", "noPlan" end
    if taskOf( plan.request ) ~= parentTask.myTaskName then return "failed", "otherTasksPlan" end

    local now = CurTime()
    local pos = self:GetPos()
    if plan.lastFollow and now - plan.lastFollow > myTbl.m_Pathfinder.cfg.followGapSeconds then plan.progressSince = nil end
    plan.lastFollow = now

    -- first, failed it can still walk straight there, and standing on the goal isn't getting nowhere
    if arrived( self, myTbl.m_Pathfinder, pos, goal or plan.request.pos, plan.request.tolerance ) then return "arrived" end
    if plan.failed then
        stuckStraightAt( self, myTbl, plan, pos, now )
        return "failed", plan.failed

    end

    if plan.unstucking and followUnstucking( self, myTbl, plan, pos, now ) then return "moving", "unstucking" end

    local cfg = myTbl.m_Pathfinder.cfg
    if not plan.outdated and now >= plan.nextReplanCheck then
        plan.nextReplanCheck = now + cfg.replanCheckSeconds
        plan.outdated = outdatedBecause( self, myTbl.m_Pathfinder, plan, pos )

    end
    -- the one place it builds again, the same request, into a fresh plan, see build
    -- someone else's build on, it'll replace this one, the old plan's followed till then
    if plan.outdated and not myTbl.m_PathBuilding then
        local new = build( self, myTbl, plan.request )
        if not new then
            -- let go of, or replaced, while it built, it follows whatever's there now, still this one, it tries again next think
            if myTbl.m_PathPlan ~= plan then return myTbl.PathFollow( self, myTbl, parentTask, goal ) end
            return statusOf( plan )

        end
        -- read again, the build can have yielded
        now, pos = CurTime(), self:GetPos()
        if worthLeavingFor( self, myTbl.m_Pathfinder, plan, new, pos ) then
            takeOver( self, myTbl, plan, new )
            plan = new

        else
            plan.outdated = nil
            plan.path.asked = new.path.asked
            plan.nextReplanCheck = now + cfg.partialKeptSeconds

        end
    end
    if plan.waitUntil and now < plan.waitUntil then
        -- standing on purpose isn't getting nowhere
        plan.progressSince = nil
        return statusOf( plan )

    end
    if not plan.failed then followPlan( self, myTbl, plan, pos, now ) end
    return statusOf( plan )

end

--[[------------------------------------
    Name: ENT:PathTo
    Desc: A task's every think. A new plan when PathNeedsBuild says it's worth one, then a think of following it.
        Arrived is at request.pos as it is now, not where the plan was built to, a chase arrives where its target is.
        A task with its own rule for when a new plan's worth it holds pos still till then.
        Failed, keep calling it and drive the body straight there meanwhile, it builds again once the fail's cooled down.
    Arg1: table | myTbl |
    Arg2: table | request | See PathBuild. Copied when it builds, one the task keeps and changes each think is fine.
    Ret1: string | See PathFollow.
    Ret2: string |
--]]------------------------------------
function methods:PathTo( myTbl, request )
    local pos = request.pos
    local pathfinder = myTbl.m_Pathfinder
    -- there already, nothing to build, a plan built just short of it would've walked it there and back
    if arrived( self, pathfinder, self:GetPos(), pos, request.tolerance or pathfinder.cfg.tolerance ) then return "arrived" end
    local parentTask = request.parentTask
    if myTbl.PathNeedsBuild( self, myTbl, parentTask, pos ) then myTbl.PathBuild( self, myTbl, request ) end
    return myTbl.PathFollow( self, myTbl, parentTask, pos )

end

--[[------------------------------------
    Name: ENT:PathStop
    Desc: Lets go of the plan, whoever owns it, and of one still being built.
    Arg1: table | myTbl |
--]]------------------------------------
function methods:PathStop( myTbl )
    myTbl.m_PathPlan = nil
    myTbl.m_PathBuilding = nil
    myTbl.m_PathWaitingSince = nil

end

--[[------------------------------------
    Name: ENT:PathPause
    Desc: Something else is moving it for a while, it isn't getting nowhere, the plan keeps its place.
        Another mover taking over, not the body's own steps or waits, see Stuck.
    Arg1: table | myTbl |
    Arg2: number | seconds |
--]]------------------------------------
function methods:PathPause( myTbl, seconds )
    myTbl.m_PathPausedUntil = math.max( myTbl.m_PathPausedUntil, CurTime() + seconds )

end

--[[------------------------------------
    Name: ENT:PathApproachPos
    Desc: Where to head this think, for a body that moves itself. Nil with no plan, or a failed one, don't change it.
        Nil too while building for a request that stands still, see whileBuilding in PathBuild.
        A corner's where the pathfinder says the body goes, a big vehicle's routes put it up where its body would be, the goal's wherever it was asked for.
    Arg1: table | myTbl |
    Ret1: Vector or nil |
    Ret2: bool | Whether it's the goal, heading straight there, nothing known yet, or the last stretch of a found plan.
--]]------------------------------------
function methods:PathApproachPos( myTbl )
    local building = myTbl.m_PathBuilding
    if building and building.request.whileBuilding ~= "keepWalking" then return end
    local plan = myTbl.m_PathPlan
    if not plan or plan.failed then return end
    local atGoal = not plan.unstucking and ( plan.headingIndex < 1 or plan.path.status == "found" and plan.headingIndex >= #plan.path.points )
    return plan.approachPos, atGoal

end

--[[------------------------------------
    Name: ENT:PathDistanceToGoal
    Desc: How far it has left along its plan, straight to the goal with nothing known yet. Nil with no plan.
    Arg1: table | myTbl |
    Ret1: number or nil |
--]]------------------------------------
function methods:PathDistanceToGoal( myTbl )
    local plan = myTbl.m_PathPlan
    if not plan then return end
    return distanceToGoal( plan, self:GetPos() )

end

--[[------------------------------------
    Name: ENT:PathLength
    Desc: The whole plan's length, from where it started, 0 with nothing known yet. Nil with no plan.
    Arg1: table | myTbl |
    Ret1: number or nil |
--]]------------------------------------
function methods:PathLength( myTbl )
    local plan = myTbl.m_PathPlan
    if not plan then return end
    return plan.leftFrom[1] or 0

end

--[[------------------------------------
    Attaching
    the task runner's way, see terminator_sharedbrain/sv_tasks.lua
--------------------------------------]]

Paths.attached = Paths.attached or setmetatable( {}, { __mode = "k" } )
Paths.ours = Paths.ours or setmetatable( {}, { __mode = "k" } )
for _, fn in pairs( methods ) do Paths.ours[fn] = true end

--[[------------------------------------
    Name: Paths.Attach
    Desc: Makes the follower a table's methods, PathBuild, PathFollow and the rest. A method the table defines itself is left alone.
    Arg1: table | tbl | A class's ENT, or an entity's GetTable().
--]]------------------------------------
function Paths.Attach( tbl )
    Paths.attached[tbl] = true
    for name, fn in pairs( methods ) do
        local own = rawget( tbl, name )
        if own == nil or Paths.ours[own] then tbl[name] = fn end

    end
end

for tbl in pairs( Paths.attached ) do Paths.Attach( tbl ) end

--[[------------------------------------
    Name: Paths.Init
    Desc: Readies ent's follower, the only place its tables are made. Its class didn't Attach, it gets its own copy of the methods.
    Arg1: Entity | ent |
    Arg2: table | pathfinder | How it builds paths, see Pathfinders. Kept, not copied.
--]]------------------------------------
function Paths.Init( ent, pathfinder )
    local myTbl = entMeta.GetTable( ent )
    if not ent.PathBuild then Paths.Attach( myTbl ) end
    -- everything reads pathfinder.cfg from here on
    pathfinder.cfg = pathfinder.cfg or {}
    if getmetatable( pathfinder.cfg ) == nil then setmetatable( pathfinder.cfg, { __index = defaults } ) end
    myTbl.m_Pathfinder = pathfinder
    myTbl.m_PathPlan = nil
    myTbl.m_PathBuilding = nil -- the plan a build is for, while it's yielded, see build
    myTbl.m_PathWaitingSince = nil -- see waitUntil
    myTbl.m_PathFlags = {}
    myTbl.m_PathPausedUntil = 0
    myTbl.m_PathUnstucks = {}
    Paths.following[ent] = true

end

--[[------------------------------------
    Name: Paths.Release
    Desc: The task that owns ent's plan ended, it lets go of it, and of one it's still building. From the task runner's endTask.
    Arg1: Entity | ent |
    Arg2: string | task |
--]]------------------------------------
function Paths.Release( ent, task )
    local myTbl = entMeta.GetTable( ent )
    local plan = myTbl.m_PathPlan
    if plan and taskOf( plan.request ) == task then
        myTbl.m_PathPlan = nil
        myTbl.m_PathWaitingSince = nil

    end
    local building = myTbl.m_PathBuilding
    if building and taskOf( building.request ) == task then myTbl.m_PathBuilding = nil end

end

--[[------------------------------------
    Debugging
    terminator_debug_paths, needs developer 1, every plan, yellow its corners, the cross the one it's heading for
    orange where it's approaching, red while it's backing off, and over that how it's going, flagged crossings the pathfinder draws
--------------------------------------]]

-- everything Init readied, for the debug view
Paths.following = Paths.following or setmetatable( {}, { __mode = "k" } )

local planColor = Color( 255, 220, 60 )
local approachColor = Color( 255, 150, 0 )
local unstuckColor = Color( 255, 60, 60 )

-- why the last look aims where it does, see lookForApproach
local function approachLine( plan, cfg )
    local why = plan.approachWhy
    if not why then return "not looked ahead yet" end
    if why == "end" then return "marched to the end" end
    local numbers = string.format( "strays %d of %d, goes %.2f of %.2f its way, %.1f of %.1fs ahead", plan.approachStrays, cfg.mostOffPath, plan.approachDetour, cfg.mostDetour, plan.approachSeconds, cfg.aheadSeconds )
    local reason = why == "strays" and "the plan strays from the line" or why == "detours" and "the plan goes the long way" or "too far ahead"
    return string.format( "stopped at corner %d, %s, %s", plan.approachStop, reason, numbers )

end

--[[------------------------------------
    Name: Paths.Lines
    Desc: How ent's plan is going, as lines of text, for Paths.Draw, or a body's own readout. Nil with no plan.
    Arg1: Entity | ent |
    Ret1: table or nil | strings
--]]------------------------------------
function Paths.Lines( ent )
    local myTbl = entMeta.GetTable( ent )
    local plan = myTbl.m_PathPlan
    if not plan then return end

    -- the stuck clock, against what trips it, see Stuck
    local now = CurTime()
    local cfg = myTbl.m_Pathfinder.cfg
    local _, why = statusOf( plan )
    local stuckFor = plan.progressSince and now - plan.progressSince or 0
    local extras = now < myTbl.m_PathPausedUntil and ", paused" or ""
    if myTbl.m_PathBuilding then extras = extras .. ", building" end
    if plan.outdated then extras = extras .. ", outdated " .. plan.outdated end
    return {
        string.format( "%s %s, passed corner %d, heading for %d of %d%s", taskOf( plan.request ), why, plan.passedIndex, plan.headingIndex, #plan.path.points, extras ),
        string.format( "%d left, best %d, %d nearer to count", distanceToGoal( plan, ent:GetPos() ), plan.progressBest or 0, cfg.progressDistance ),
        string.format( "no nearer %.1f of %ds, unstuck %d of %d", stuckFor, cfg.noProgressSeconds, #myTbl.m_PathUnstucks, cfg.mostUnstucks ),
        approachLine( plan, cfg ),
    }

end

--[[------------------------------------
    Name: Paths.Draw
    Desc: ent's plan, where it's heading, how it's going, see Paths.Lines, and every crossing it's flagged, see Debugging.
    Arg1: Entity | ent |
    Arg2: number | duration |
--]]------------------------------------
function Paths.Draw( ent, duration )
    local myTbl = entMeta.GetTable( ent )
    local pathfinder = myTbl.m_Pathfinder
    if pathfinder and pathfinder.DrawKey then
        local now = CurTime()
        for key, on in pairs( flagsOf( myTbl ) ) do
            if on.expires > now then pathfinder.DrawKey( ent, key, on, duration ) end
        end
    end

    local plan = myTbl.m_PathPlan
    if not plan then return end
    local pos = ent:GetPos()
    local points = plan.path.points
    for i = 1, #points - 1 do debugoverlay.Line( points[i], points[i + 1], duration, planColor, true ) end
    if points[plan.headingIndex] then debugoverlay.Cross( points[plan.headingIndex], 12, duration, planColor, true ) end

    local approach = plan.approachPos
    local color = plan.unstucking and unstuckColor or approachColor
    debugoverlay.Line( pos, approach, duration, color, true )
    debugoverlay.Sphere( approach, 16, duration, color, true )

    local textPos = approach + Vector( 0, 0, 30 )
    for i, line in ipairs( Paths.Lines( ent ) ) do debugoverlay.EntityTextAtPosition( textPos, i - 1, line, duration ) end

end

local debugging = CreateConVar( "terminator_debug_paths", "0", FCVAR_NONE, "Draw every path follower's plan, needs developer 1" )
local drawSeconds = 0.2

local function drawAll()
    for ent in pairs( Paths.following ) do
        if IsValid( ent ) then Paths.Draw( ent, drawSeconds * 1.05 ) end

    end
end

local function toggled( on )
    if on then timer.Create( "terminator_debug_paths", drawSeconds, 0, drawAll ) else timer.Remove( "terminator_debug_paths" ) end

end
cvars.AddChangeCallback( "terminator_debug_paths", function( _, _, new ) toggled( tobool( new ) ) end, "terminator_debug_paths" )
toggled( debugging:GetBool() )
