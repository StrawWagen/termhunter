-- the path follower, for anything with a pathfinder to build paths and check lines with, terminators and big vehicles alike, see PATH_REWRITE_PLAN.md
-- the task asks where to go, the follower takes it from there, and says how it's going, "moving", "arrived", or "failed" and why
--
-- terminator_Extras.Paths.Init( ent, pathfinder ) -- first thing when it spawns, readies its tables, pathfinder is how it builds paths, see Pathfinders
-- terminator_Extras.Paths.Attach( ENT ) -- optional, as a class's file loads, every one of it gets the methods without a copy each
--
-- every think, data is the task's own, see StartTask in terminator_tasks.lua, the plan's that task's
-- local status, reason = myTbl.PathTo( self, myTbl, { parentTask = data, pos = pos } )
-- if status == "moving" then
--     local approach = myTbl.PathApproach( self, myTbl ) -- where to head, for a body that moves itself
-- elseif status == "failed" then
--     -- no path, it drives itself straight there, the map will always surprise us, keep calling PathTo
-- end
--
-- PathTo is PathWantsGoal, PathBuild and PathFollow in one, they're there for a task that needs them apart
--
-- start at PathFollow, Following is what it does every think, Stuck is unstucking
-- a task that ends lets go of the plan it owns, see terminator_tasks.lua's endTask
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

    Build( ent, from, to, flags, stillWanted ), returns { status, points, keys }, anything else on it is the pathfinder's own
        status, "found", "partial" to the end of what it knows, "pending" nothing known where it starts yet, "none" no way there
            "cancelled", stillWanted said no, the terminator's term_cancelPathGen
        points, Vectors, from where it starts, the corners to walk
        keys, [i] = the crossing into points[i], what a flag goes on
        flags, [key] = { tier, expires }, every crossing it got stuck on, the pathfinder prices them
        stillWanted, function(), bool, a build that yields asks it as it goes, false and it stops
        in a coroutine it can yield, the plan it's for only takes what it found once it's done, see build
    CanWalkLineTo( ent, pos ), bool, whether it can head straight from where it is to pos
    HeldAlong( ent, pos, to ), bool, optional, whether something holds it all along the straight line, asked of every corner a look walks past, so cheap, nil always held
    Changed( ent, plan ), bool, optional, what plan.found was built from has changed since
    SameGoal( ent, a, b ), bool, optional, whether two goals are the same place, a new plan there keeps the stuck clock, see Stuck
    OnStuck( ent, pos, approach ), optional, it's getting nowhere, anything the pathfinder can look at again
    Arrived( ent, pos, goal, radius ), bool, optional, whether pos counts as at the task's goal, straight line distance without one
    Reached( ent, pos, corner, radius ), bool, optional, the same for a corner of its plan, or where it's backing off to
        a body that stands off what holds it, its corners up where it'd stand, measures across what holds it
    DrawKey( ent, key, flag, duration ), optional, where a flagged crossing is, for Paths.Draw
    flags, table, optional, one store every body on this pathfinder shares, without one each keeps its own
    cfg, table, optional, numbers that differ from Paths.Defaults
--------------------------------------]]

-- a pathfinder's cfg falls back to these, refilled in place, so it still does after a save
local defaults = terminator_Extras.TuningTable( Paths, "Defaults", {
    tolerance = 50, -- this close to the goal, it's arrived
    reachedWithin = 100, -- this close to a corner, it's on to the next, this close to where it's backing off to, it's there
    approachCheckSeconds = 0.2, -- how often it looks for the furthest corner it can head straight for, each look a few CanWalkLineTos
    approachChecks = 4, -- CanWalkLineTos a look at most, spread over the corners in reach, furthest first
    -- a corner further on is a real shortcut when the grid walk of the straight line there is under this share of the plan's way there
    -- the plan went round something, down into a street and up the other side, see Following
    -- the grid walk, |dx| + |dy| + |dz|, is what a plan stepping over the grid costs, so a diagonal of steps reads 1, as straight as it gets
    -- over it, round a lamp post, it walks on past
    goodShortcutShare = 0.7,
    replanCheckSeconds = 0.5, -- how often it asks whether the plan needs building again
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
    found, what the pathfinder's Build handed back, status, points, keys
    index, the corner it's heading for, points[1] is where it started
    leftFrom, [i] = how far it is along the corners from points[i] to the end
    approach, where it's heading this think
    failed, why it can't, until failedUntil, then WantsGoal asks for another go
    unstucking, see Stuck
    outdated, why it wants the same request built again, the next think does it, see PathFollow
--------------------------------------]]

-- the name of the task the request's for, what Paths.Release is handed
local function taskOf( request )
    return request.parentTask.myTaskName

end

-- whether pos counts as at goal, or at corner, the pathfinder's say, see Pathfinders
local function arrived( self, pathfinder, pos, goal, radius )
    if pathfinder.Arrived then return pathfinder.Arrived( self, pos, goal, radius ) end
    return pos:DistToSqr( goal ) <= radius * radius

end

local function reached( self, pathfinder, pos, corner, radius )
    if pathfinder.Reached then return pathfinder.Reached( self, pos, corner, radius ) end
    return pos:DistToSqr( corner ) < radius * radius

end

-- how far it has left, along the corners, or straight to the goal without any
local function distanceToGoal( plan, pos )
    local points = plan.found.points
    local index = plan.index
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

-- a fresh plan for request, kept already, the pathfinder's build, then what it found, all at once
-- the build can yield, the plan it'd replace is still the one followed and read meanwhile, see PathApproach
-- PathStop, the task ending, or another build starting while it's yielded cancels it, see Paths.Release
-- returns the plan, nil cancelled
local function build( self, myTbl, request )
    local cfg = myTbl.m_Pathfinder.cfg
    local flags = flagsOf( myTbl )
    pruneFlags( flags, CurTime() )

    local plan = { request = request }
    myTbl.m_PathBuilding = plan
    local found = myTbl.m_Pathfinder.Build( self, self:GetPos(), request.pos, flags, function() return myTbl.m_PathBuilding == plan end )
    if myTbl.m_PathBuilding ~= plan then return end
    myTbl.m_PathBuilding = nil
    -- from here nothing yields
    local now = CurTime()
    plan.found = found
    plan.index = math.min( 2, #found.points )
    plan.nextApproach = 0
    plan.nextReplanCheck = now + cfg.replanCheckSeconds

    local points = found.points
    local leftFrom = {}
    local left = 0
    leftFrom[#points] = 0
    for i = #points - 1, 1, -1 do
        left = left + points[i]:Distance( points[i + 1] )
        leftFrom[i] = left

    end
    plan.leftFrom = leftFrom
    plan.approach = points[plan.index] and Vector( points[plan.index] ) or Vector( request.pos )

    if found.status == "none" then
        plan.failed = "unreachable"
        plan.failedUntil = now + cfg.unreachableSeconds

    end
    return plan

end

-- whether two goals are the same place, the pathfinder's SameGoal, the same spot without one
local function sameGoal( self, pathfinder, a, b )
    if a == b then return true end
    return pathfinder.SameGoal ~= nil and pathfinder.SameGoal( self, a, b )

end

-- the new plan in place of the old, the stuck clock carries on for the same task and the same place, see Stuck
-- how far it has left means something else on the new plan, the best moves by the difference, so it keeps what it's earned
-- a failed one's clock was on the straight line to the goal, see stuckStraightAt, it starts over
local function takeOver( self, myTbl, old, new )
    myTbl.m_PathPlan = new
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
    only something else taking over moving it holds the clock, see PathHold
    a new plan to the same place keeps the clock, see takeOver, a goal that keeps moving, a chase, still gets stuck
--------------------------------------]]

-- walking back over the corners behind index, backOffDistance from pos
local function backOffTo( plan, pos, distance )
    local points = plan.found.points
    local at = pos
    for i = plan.index - 1, 1, -1 do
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
    flag( myTbl, plan.found.keys[plan.index], now )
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
    plan.approach = Vector( to )

end

-- whether it's got nowhere for a while, the clock starts over while it's held
local function noProgress( myTbl, plan, left, now )
    local cfg = myTbl.m_Pathfinder.cfg
    if now < myTbl.m_PathHeldUntil or not plan.progressSince or left < plan.progressBest - cfg.progressDistance then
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
    if noProgress( myTbl, plan, pos:Distance( goal ), now ) and pathfinder.OnStuck then pathfinder.OnStuck( self, pos, goal ) end

end

--[[------------------------------------
    Following
    the index moves on within reachedWithin of its corner, once it's past it and can head straight for the next, or once it heads straight for one further on
    it heads for a corner further on, so it doesn't zig zag corner to corner, a look walks the corners from the next, see lookForApproach
    on past each whose straight line is as straight as the plan's way there, a diagonal of steps is, see goodShortcutShare
    a real shortcut, the plan went round something, it takes the best one, the first worse one after it ends the look
    across a valley that's the far side at its own height, further up it'd lean for the roof
    a line nothing holds it along ends the look too, nothing in the way isn't a way, see HeldAlong in Pathfinders
    then a few CanWalkLineTos, from that corner back toward the next, see approachChecks
    a fixed distance along the plan was too short on open ground, and too long among buildings, it aimed across a street to the next roof through the air
    it builds again only when it has to, a partial plan running out, nothing known yet, the pathfinder changing under it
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
    local points = plan.found.points
    local count = #points
    local within = pathfinder.cfg.reachedWithin
    while plan.index < count and reached( self, pathfinder, pos, points[plan.index], within ) do
        plan.index = plan.index + 1

    end
    if looking and plan.index < count and pastCorner( points, plan.index, pos ) and pathfinder.CanWalkLineTo( self, points[plan.index + 1] ) then
        plan.index = plan.index + 1

    end
end

-- where the share's lowest on the segment from points[k - 1] to points[k], alongFrom the plan's way from pos to points[k - 1]
-- a line over a line between where the segment crosses pos on an axis, so its lowest is at an end or one of those
-- a climb up a wall is one segment, corners only at its foot and its top, its lowest is level with pos
-- returns the share and the point, nil when the segment's nothing
local crossings = {}
local function lowestOnSegment( points, k, pos, alongFrom, length )
    if length < 1 then return end
    local ax, ay, az = points[k - 1]:Unpack()
    local bx, by, bz = points[k]:Unpack()
    local px, py, pz = pos:Unpack()
    local dx, dy, dz = bx - ax, by - ay, bz - az
    crossings[1], crossings[2] = 0, 1
    local count = 2
    if dx ~= 0 then count = count + 1 crossings[count] = ( px - ax ) / dx end
    if dy ~= 0 then count = count + 1 crossings[count] = ( py - ay ) / dy end
    if dz ~= 0 then count = count + 1 crossings[count] = ( pz - az ) / dz end

    local bestT, bestShare
    for c = 1, count do
        local t = crossings[c]
        if t < 0 or t > 1 then continue end
        local gridWalk = math.abs( ax + dx * t - px ) + math.abs( ay + dy * t - py ) + math.abs( az + dz * t - pz )
        local share = gridWalk / math.max( alongFrom + length * t, 1 )
        if not bestShare or share < bestShare then bestT, bestShare = t, share end

    end
    return bestShare, Vector( ax + dx * bestT, ay + dy * bestT, az + dz * bestT )

end

-- the corner it'll head for, and where along the way there it heads, see Following
-- the look's why goes on the plan for the readout, approachWhy "held", "worse" or "end", approachStop the corner that ended it, approachShare the best shortcut's
local function lookForApproach( self, pathfinder, plan, pos )
    local points = plan.found.points
    local index = plan.index
    local cfg = pathfinder.cfg
    local heldAlong = pathfinder.HeldAlong
    local leftFrom = plan.leftFrom
    local px, py, pz = pos:Unpack()
    local nx, ny, nz = points[index]:Unpack()
    -- grid walked too, both sides of the share have to be, or the first leg alone read as a shortcut
    local toNext = math.abs( nx - px ) + math.abs( ny - py ) + math.abs( nz - pz )
    local shortcut = cfg.goodShortcutShare

    local furthest, best, bestShare = index, nil, nil
    local why, stop = "end", nil
    for j = index + 1, #points do
        if heldAlong and not heldAlong( self, pos, points[j] ) then
            why, stop = "held", j
            break

        end
        local cx, cy, cz = points[j]:Unpack()
        local gridWalk = math.abs( cx - px ) + math.abs( cy - py ) + math.abs( cz - pz )
        local share = gridWalk / math.max( toNext + leftFrom[index] - leftFrom[j], 1 )
        if bestShare and share > bestShare then
            why, stop = "worse", j
            break

        end
        if share < shortcut then best, bestShare = j, share end
        furthest = j

    end
    -- the best shortcut can be partway along a segment either side of its corner
    if best then
        local bestK, bestPoint
        for k = best, math.min( best + 1, #points ) do
            local share, point = lowestOnSegment( points, k, pos, toNext + leftFrom[index] - leftFrom[k - 1], leftFrom[k - 1] - leftFrom[k] )
            if share and share <= bestShare and ( not heldAlong or heldAlong( self, pos, point ) ) then bestK, bestShare, bestPoint = k, share, point end

        end
        if bestPoint and pathfinder.CanWalkLineTo( self, bestPoint ) then
            plan.approachWhy, plan.approachStop, plan.approachShare = why, stop, bestShare
            return bestK, bestPoint

        end
    end
    plan.approachWhy, plan.approachStop, plan.approachShare = why, stop, bestShare

    -- the checks spread from there back to the next corner, with more corners than checks the near ones still get a look
    local aim = best or furthest
    local span = aim - index
    if span <= 0 then return index, Vector( points[index] ) end
    local checks = math.min( cfg.approachChecks, span )
    for check = 0, checks - 1 do
        local j = checks == 1 and aim or aim - math.Round( check * ( span - 1 ) / ( checks - 1 ) )
        if pathfinder.CanWalkLineTo( self, points[j] ) then return j, Vector( points[j] ) end

    end
    return index, Vector( points[index] )

end

-- why the plan wants building again, nil it doesn't
local function outdatedBecause( self, pathfinder, plan )
    local status = plan.found.status
    if status == "pending" then return "pending" end
    if status == "partial" and plan.index >= #plan.found.points - 1 then return "partial" end
    if pathfinder.Changed and pathfinder.Changed( self, plan ) then return "changed" end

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
    if plan.index < 1 then
        -- nothing known yet, it heads straight there
        plan.approach = Vector( plan.request.pos )
        stuckStraightAt( self, myTbl, plan, pos, now )
        return

    end

    local looking = now >= plan.nextApproach
    moveIndexOn( self, pathfinder, plan, pos, looking )
    if looking then
        plan.nextApproach = now + cfg.approachCheckSeconds
        -- heading straight for a corner further on, the ones before it are done, how far it has left is from there
        -- left on the nearer one, cutting toward the further one takes it away from the nearer, and reads as getting nowhere
        plan.index, plan.approach = lookForApproach( self, pathfinder, plan, pos )

    end

    if noProgress( myTbl, plan, distanceToGoal( plan, pos ), now ) then
        if pathfinder.OnStuck then pathfinder.OnStuck( self, pos, plan.approach ) end
        startUnstucking( self, myTbl, plan, pos, now )

    end
end

-- what PathFollow says, anything but arrived
local function statusOf( plan )
    if plan.failed then return "failed", plan.failed end
    if plan.unstucking then return "moving", "unstucking" end
    return "moving", plan.found.status

end

--[[------------------------------------
    The follower
    every function here becomes a method of whatever Attach is handed, ENT.PathBuild and so on
    they take myTbl, the entity's table, the terminator's hot paths already have it
--------------------------------------]]

local methods = {}

--[[------------------------------------
    Name: ENT:PathWantsGoal
    Desc: Whether parentTask should build a plan to pos. No plan of its own, its plan's failed and cooled down, or the goal's moved enough to matter.
        Arrived, anywhere it wouldn't count as arriving matters.
    Arg1: table | myTbl |
    Arg2: table | parentTask | The data of the task asking, see StartTask.
    Arg3: Vector | pos | Where it wants to go now.
    Ret1: bool |
--]]------------------------------------
function methods:PathWantsGoal( myTbl, parentTask, pos )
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
        whileBuilding, string or nil, while a build for it yields, "hold", the default, PathApproach says nothing, the body stands
            "keepOld", PathApproach keeps the plan it had, a body that steps on in a coroutine of its own walks on along it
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
    Ret2: string | Why. Moving, "found", "partial", "pending" or "unstucking". Failed, "unreachable", "stuck", "notMine", or "noPlan".
--]]------------------------------------
function methods:PathFollow( myTbl, parentTask, goal )
    local plan = myTbl.m_PathPlan
    if not plan then return "failed", "noPlan" end
    if taskOf( plan.request ) ~= parentTask.myTaskName then return "failed", "notMine" end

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
        plan.outdated = outdatedBecause( self, myTbl.m_Pathfinder, plan )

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
        takeOver( self, myTbl, plan, new )
        plan = new
        -- read again, the build can have yielded
        now, pos = CurTime(), self:GetPos()

    end
    if not plan.failed then followPlan( self, myTbl, plan, pos, now ) end
    return statusOf( plan )

end

--[[------------------------------------
    Name: ENT:PathTo
    Desc: A task's every think. A new plan when PathWantsGoal says it's worth one, then a think of following it.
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
    if myTbl.PathWantsGoal( self, myTbl, parentTask, pos ) then myTbl.PathBuild( self, myTbl, request ) end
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

end

--[[------------------------------------
    Name: ENT:PathHold
    Desc: Something else is moving it for a while, it isn't getting nowhere, the plan keeps its place.
        Another mover taking over, not the body's own steps or waits, see Stuck.
    Arg1: table | myTbl |
    Arg2: number | seconds |
--]]------------------------------------
function methods:PathHold( myTbl, seconds )
    myTbl.m_PathHeldUntil = math.max( myTbl.m_PathHeldUntil, CurTime() + seconds )

end

--[[------------------------------------
    Name: ENT:PathApproach
    Desc: Where to head this think, for a body that moves itself. Nil with no plan, or a failed one, don't change it.
        Nil too while building for a request that holds, see whileBuilding in PathBuild.
        A corner's where the pathfinder says the body goes, a big vehicle's routes put it up where its body would be, the goal's wherever it was asked for.
    Arg1: table | myTbl |
    Ret1: Vector or nil |
    Ret2: bool | Whether it's the goal, heading straight there, nothing known yet, or the last stretch of a found plan.
--]]------------------------------------
function methods:PathApproach( myTbl )
    local building = myTbl.m_PathBuilding
    if building and building.request.whileBuilding ~= "keepOld" then return end
    local plan = myTbl.m_PathPlan
    if not plan or plan.failed then return end
    local atGoal = not plan.unstucking and ( plan.index < 1 or plan.found.status == "found" and plan.index >= #plan.found.points )
    return plan.approach, atGoal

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
    the task runner's way, see terminator_tasks.lua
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
    myTbl.m_PathFlags = {}
    myTbl.m_PathHeldUntil = 0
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
    if plan and taskOf( plan.request ) == task then myTbl.m_PathPlan = nil end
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
local function approachLine( plan )
    local shortcut = plan.approachShare and string.format( "best shortcut %.2f", plan.approachShare ) or "no shortcut"
    local why = plan.approachWhy
    if not why then return "not looked ahead yet" end
    if why == "held" then return string.format( "%s, nothing holds the line to corner %d", shortcut, plan.approachStop ) end
    if why == "worse" then return string.format( "%s, worse from corner %d", shortcut, plan.approachStop ) end
    return shortcut .. ", to the end"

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
    local held = now < myTbl.m_PathHeldUntil and ", held" or ""
    if myTbl.m_PathBuilding then held = held .. ", building" end
    if plan.outdated then held = held .. ", outdated " .. plan.outdated end
    return {
        string.format( "%s %s, corner %d of %d%s", taskOf( plan.request ), why, plan.index, #plan.found.points, held ),
        string.format( "%d left, best %d, %d nearer to count", distanceToGoal( plan, ent:GetPos() ), plan.progressBest or 0, cfg.progressDistance ),
        string.format( "no nearer %.1f of %ds, unstuck %d of %d", stuckFor, cfg.noProgressSeconds, #myTbl.m_PathUnstucks, cfg.mostUnstucks ),
        approachLine( plan ),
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
    local points = plan.found.points
    for i = 1, #points - 1 do debugoverlay.Line( points[i], points[i + 1], duration, planColor, true ) end
    if points[plan.index] then debugoverlay.Cross( points[plan.index], 12, duration, planColor, true ) end

    local approach = plan.approach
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
