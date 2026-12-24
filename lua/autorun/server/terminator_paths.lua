-- the path follower, for anything with a wayfinder to search and check lines with, terminators and big vehicles alike, see PATH_REWRITE_PLAN.md
-- the task asks where to go, the follower takes it from there, and says how it's going, "moving", "arrived", or "failed" and why
--
-- terminator_Extras.Paths.Init( ent, wayfinder ) -- first thing when it spawns, readies its tables, wayfinder is how it searches, see Wayfinders
-- terminator_Extras.Paths.Attach( ENT ) -- optional, as a class's file loads, every one of it gets the methods without a copy each
--
-- if myTbl.PathWantsGoal( self, myTbl, "movement_wander", pos ) then
--     myTbl.PathGo( self, myTbl, { owner = "movement_wander", pos = pos } )
-- end
-- local status, reason = myTbl.PathFollow( self, myTbl, "movement_wander" ) -- every think
-- local aim = myTbl.PathAim( self, myTbl ) -- where to head, for a body that moves itself
--
-- start at PathFollow, Following is what it does every think, Stuck is getting free
-- a task that ends lets go of the plan it owns, see terminator_tasks.lua's endTask
-- terminator_debug_paths draws every plan, see Debugging
terminator_Extras = terminator_Extras or {}

local Paths = terminator_Extras.Paths or {}
terminator_Extras.Paths = Paths

local entMeta = FindMetaTable( "Entity" )
local CurTime = CurTime

--[[------------------------------------
    Wayfinders
    what a body searches over, and how it checks a line, handed to Init, kept, not copied
    a wayfinder doesn't know the follower, the follower doesn't know the wayfinder, a crossing's key is only ever handed back

    Search( ent, from, to, flags ), returns { status, points, keys }, anything else on it is the wayfinder's own
        status, "found", "partial" to the end of what it knows, "pending" nothing known where it starts yet, "none" no way there
        points, Vectors, from where it starts, the corners to walk
        keys, [i] = the crossing into points[i], what a flag goes on
        flags, [key] = { tier, expires }, every crossing it got stuck on, the wayfinder prices them
    Clear( ent, a, b ), bool, whether it can head straight from a to b
    LookAhead( ent ), number, how far along the plan it heads for, further at speed
    Changed( ent, plan ), bool, optional, what the plan was built from has changed since plan.builtAt
    OnStuck( ent, pos, aim ), optional, it's getting nowhere, anything the wayfinder can look at again
    Arrived( ent, pos, goal, radius ), bool, optional, whether pos counts as at the task's goal, straight line distance without one
    Reached( ent, pos, corner, radius ), bool, optional, the same for a corner of its plan, or where it's backing off to
        a body that stands off what holds it, its corners up where it'd stand, measures across what holds it
    DrawKey( ent, key, flag, duration ), optional, where a flagged crossing is, for Paths.Draw
    flags, table, optional, one store every body on this wayfinder shares, without one each keeps its own
    cfg, table, optional, numbers that differ from Paths.Defaults
--------------------------------------]]

-- a wayfinder's cfg falls back to these, refilled in place, so it still does after a save
local defaults = terminator_Extras.TuningTable( Paths, "Defaults", {
    tolerance = 50, -- this close to the goal, it's arrived
    reachedWithin = 100, -- this close to a corner, it's on to the next, this close to where it's backing off to, it's there
    aimCheckSeconds = 0.2, -- how often it looks for the furthest corner it can head straight for, each look a few Clears
    aimChecks = 4, -- Clears a look at most, spread over the corners in reach, furthest first
    -- a corner further on is only headed straight for when the straight line's at least this share of the plan's way there
    -- shorter, the plan went round something, down a wall, across a street and up the next, a line through the air between had nothing in the way
    -- a plan stepping diagonally over a grid is at most ~1.4 times the straight line, so 0.7 still cuts those
    leastStraightShare = 0.7,
    replanCheckSeconds = 0.5, -- how often it asks whether the plan needs searching again
    -- a goal that's moved this far, or this share of how far off it is, a far goal can drift further, wants a new plan
    regoalLeast = 150,
    regoalShare = 0.25,
    unreachableSeconds = 3, -- failed, it won't search for that goal again for this long
    -- getting nowhere, no nearer by progressDistance in noProgressSeconds, see Stuck
    noProgressSeconds = 10,
    progressDistance = 100,
    backOffDistance = 200, -- back over what it just walked
    backOffSeconds = 6, -- backing off, it gives up and searches again after this
    mostRecoveries = 3, -- getting free this many times inside recoveryWindowSeconds, it gives up, "stuck"
    recoveryWindowSeconds = 30,
    stuckSeconds = 5, -- given up, it won't search again for this long
    followGapSeconds = 1, -- not followed this long, nothing was trying to move it, getting nowhere starts over
} )

--[[------------------------------------
    Flags
    every crossing it got stuck on, one store per wayfinder if it shares one, otherwise each body's own
    the wayfinder prices them, it only ever sees the ones still on
--------------------------------------]]

-- how long a flag's on, then flagged again while it's still on, the terminator's flagConnectionAsShit
-- a wayfinder prices each tier, see RouteWalk.flagCosts in sv_bigvehiclecfg.lua
local flagSeconds = { 120, 520 }

local function flagsOf( myTbl )
    return myTbl.m_PathWayfinder.flags or myTbl.m_PathFlags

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
    request, the table Go was handed, owner, pos, tolerance
    found, what the wayfinder's Search handed back, status, points, keys
    index, the corner it's heading for, points[1] is where it started
    leftFrom, [i] = how far it is along the corners from points[i] to the end
    aim, where it's heading this think
    failed, why it can't, until failedUntil, then WantsGoal asks for another go
    recovering, getting free, see Stuck
--------------------------------------]]

-- whether pos counts as at goal, or at corner, the wayfinder's say, see Wayfinders
local function arrived( self, wayfinder, pos, goal, radius )
    if wayfinder.Arrived then return wayfinder.Arrived( self, pos, goal, radius ) end
    return pos:DistToSqr( goal ) <= radius * radius

end

local function reached( self, wayfinder, pos, corner, radius )
    if wayfinder.Reached then return wayfinder.Reached( self, pos, corner, radius ) end
    return pos:DistToSqr( corner ) < radius * radius

end

-- how far it has left, along the corners, or straight to the goal without any
local function leftToGo( plan, pos )
    local points = plan.found.points
    local index = plan.index
    if index < 1 then return pos:Distance( plan.request.pos ) end
    return pos:Distance( points[index] ) + plan.leftFrom[index]

end

local function search( self, myTbl, plan )
    local now = CurTime()
    local cfg = myTbl.m_PathWayfinder.cfg
    local flags = flagsOf( myTbl )
    pruneFlags( flags, now )

    local pos = self:GetPos()
    local oldLeft = plan.progressSince and leftToGo( plan, pos )
    local found = myTbl.m_PathWayfinder.Search( self, pos, plan.request.pos, flags )
    plan.found = found
    plan.builtAt = now
    plan.index = math.min( 2, #found.points )
    plan.nextAim = 0
    plan.nextReplanCheck = now + cfg.replanCheckSeconds
    plan.failed = nil

    local points = found.points
    local leftFrom = {}
    local left = 0
    leftFrom[#points] = 0
    for i = #points - 1, 1, -1 do
        left = left + points[i]:Distance( points[i + 1] )
        leftFrom[i] = left

    end
    plan.leftFrom = leftFrom
    plan.aim = points[plan.index] and Vector( points[plan.index] ) or Vector( plan.request.pos )

    -- how far it has left means something else on a new plan, a partial one's shorter than the found one after it
    -- the best moves by the difference, so it keeps what it's earned, and the clock keeps running, searching again isn't getting anywhere
    if oldLeft then plan.progressBest = plan.progressBest + leftToGo( plan, pos ) - oldLeft end

    if found.status == "none" then
        plan.failed = "unreachable"
        plan.failedUntil = now + cfg.unreachableSeconds

    end
end

--[[------------------------------------
    Stuck
    no nearer for a while, it flags the crossing it's failing, the wayfinder prices it, the next search goes round
    then it backs off over what it just walked, it knows it can, and searches again from there, the task just keeps getting "moving"
    getting free too often too quickly, it gives up, "failed", "stuck"
    it audits, it only asks whether it got nearer, never why not, a body excused while busy got stuck in a loop of being busy
    only something else taking over moving it holds the clock, see PathHold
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

local function startRecovering( self, myTbl, plan, pos, now )
    local cfg = myTbl.m_PathWayfinder.cfg

    local recoveries = myTbl.m_PathRecoveries
    for i = #recoveries, 1, -1 do
        if now - recoveries[i] > cfg.recoveryWindowSeconds then table.remove( recoveries, i ) end

    end
    recoveries[#recoveries + 1] = now
    flag( myTbl, plan.found.keys[plan.index], now )
    if #recoveries > cfg.mostRecoveries then
        plan.failed = "stuck"
        plan.failedUntil = now + cfg.stuckSeconds
        return

    end

    local to = backOffTo( plan, pos, cfg.backOffDistance )
    if not to then
        search( self, myTbl, plan )
        return

    end
    plan.recovering = { to = to, giveUpAt = now + cfg.backOffSeconds }
    plan.aim = Vector( to )

end

-- whether it's got nowhere for a while, the clock starts over while it's held
local function noProgress( myTbl, plan, left, now )
    local cfg = myTbl.m_PathWayfinder.cfg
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

-- getting nowhere straight at the goal, failed or nothing known yet, there's no plan to back off over, the wayfinder gets a look
local function stuckStraightAt( self, myTbl, plan, pos, now )
    local goal = plan.request.pos
    local wayfinder = myTbl.m_PathWayfinder
    if noProgress( myTbl, plan, pos:Distance( goal ), now ) and wayfinder.OnStuck then wayfinder.OnStuck( self, pos, goal ) end

end

--[[------------------------------------
    Following
    the index moves on within reachedWithin of its corner, once it's past it and can head straight for the next, or once it heads straight for one further on
    it heads for the furthest corner within LookAhead it can head straight for, so it doesn't zig zag corner to corner
    one it can head straight for is clear, and the plan didn't go round something to get there, see leastStraightShare
    it searches again only when it has to, a partial plan running out, nothing known yet, the wayfinder changing under it
    every search from scratch, two near equal ways round a building swapped, and it dithered
--------------------------------------]]

-- past the corner it's heading for, along the way it came in
local function pastCorner( points, index, pos )
    local from, to = points[index - 1], points[index]
    if not from then return false end
    local seg = to - from
    return ( pos - to ):Dot( seg ) > 0

end

local function moveIndexOn( self, wayfinder, plan, pos, looking )
    local points = plan.found.points
    local count = #points
    local within = wayfinder.cfg.reachedWithin
    while plan.index < count and reached( self, wayfinder, pos, points[plan.index], within ) do
        plan.index = plan.index + 1

    end
    if looking and plan.index < count and pastCorner( points, plan.index, pos ) and wayfinder.Clear( self, pos, points[plan.index + 1] ) then
        plan.index = plan.index + 1

    end
end

local function lookForAim( self, wayfinder, plan, pos )
    local points = plan.found.points
    local index = plan.index
    local ahead = wayfinder.LookAhead( self )
    local furthest = index
    local along = pos:Distance( points[index] )
    while furthest < #points do
        along = along + points[furthest]:Distance( points[furthest + 1] )
        if along > ahead then break end
        furthest = furthest + 1

    end

    -- the checks spread from the furthest to the next corner, with more corners in reach than checks the near ones still get a look
    local span = furthest - index
    if span <= 0 then return index end
    local cfg = wayfinder.cfg
    local checks = math.min( cfg.aimChecks, span )
    local toNext = pos:Distance( points[index] )
    local leftFrom = plan.leftFrom
    for check = 0, checks - 1 do
        local j = checks == 1 and furthest or furthest - math.Round( check * ( span - 1 ) / ( checks - 1 ) )
        -- the plan went round something to get there, nothing in the way isn't a way, a straight line over a street cleared, see leastStraightShare
        local alongTo = toNext + leftFrom[index] - leftFrom[j]
        if pos:Distance( points[j] ) >= alongTo * cfg.leastStraightShare and wayfinder.Clear( self, pos, points[j] ) then return j end

    end
    return index

end

local function needsSearch( self, wayfinder, plan )
    local status = plan.found.status
    if status == "pending" then return true end
    if status == "partial" and plan.index >= #plan.found.points - 1 then return true end
    return wayfinder.Changed ~= nil and wayfinder.Changed( self, plan )

end

-- backing off, true while it still is, then it searches again from where it got to
local function followRecovering( self, myTbl, plan, pos, now )
    local recovering = plan.recovering
    local wayfinder = myTbl.m_PathWayfinder
    if not reached( self, wayfinder, pos, recovering.to, wayfinder.cfg.reachedWithin ) and now < recovering.giveUpAt then return true end

    plan.recovering = nil
    plan.progressSince = nil
    search( self, myTbl, plan )
    return false

end

-- one think along the plan, searching again if it has to, the next corner, where to head, and whether it's getting nowhere
local function followPlan( self, myTbl, plan, pos, now )
    local wayfinder = myTbl.m_PathWayfinder
    local cfg = wayfinder.cfg
    if now >= plan.nextReplanCheck then
        plan.nextReplanCheck = now + cfg.replanCheckSeconds
        if needsSearch( self, wayfinder, plan ) then
            search( self, myTbl, plan )
            if plan.failed then return end

        end
    end

    if plan.index < 1 then
        -- nothing known yet, it heads straight there
        plan.aim = Vector( plan.request.pos )
        stuckStraightAt( self, myTbl, plan, pos, now )
        return

    end

    local looking = now >= plan.nextAim
    moveIndexOn( self, wayfinder, plan, pos, looking )
    if looking then
        plan.nextAim = now + cfg.aimCheckSeconds
        -- heading straight for a corner further on, the ones before it are done, how far it has left is from there
        -- left on the nearer one, cutting toward the further one took it away from the nearer, and it read as getting nowhere
        plan.index = lookForAim( self, wayfinder, plan, pos )
        plan.aim = Vector( plan.found.points[plan.index] )

    end

    if noProgress( myTbl, plan, leftToGo( plan, pos ), now ) then
        if wayfinder.OnStuck then wayfinder.OnStuck( self, pos, plan.aim ) end
        startRecovering( self, myTbl, plan, pos, now )

    end
end

-- what PathFollow says, anything but arrived
local function statusOf( plan )
    if plan.failed then return "failed", plan.failed end
    if plan.recovering then return "moving", "recovering" end
    return "moving", plan.found.status

end

--[[------------------------------------
    The follower
    every function here becomes a method of whatever Attach is handed, ENT.PathGo and so on
    they take myTbl, the entity's table, the terminator's hot paths already have it
--------------------------------------]]

local methods = {}

--[[------------------------------------
    Name: ENT:PathWantsGoal
    Desc: Whether owner should Go to pos. No plan of its, its plan's failed and cooled down, or the goal's moved enough to matter.
        Arrived, anywhere it wouldn't count as arriving matters.
    Arg1: table | myTbl |
    Arg2: string | owner | The task asking.
    Arg3: Vector | pos | Where it wants to go now.
    Ret1: bool |
--]]------------------------------------
function methods:PathWantsGoal( myTbl, owner, pos )
    local plan = myTbl.m_PathPlan
    if not plan or plan.request.owner ~= owner then return true end
    if plan.failed then return CurTime() >= plan.failedUntil end

    local here = self:GetPos()
    local request = plan.request
    local tolerance = request.tolerance
    local wayfinder = myTbl.m_PathWayfinder
    if arrived( self, wayfinder, here, request.pos, tolerance ) then return not arrived( self, wayfinder, here, pos, tolerance ) end

    local cfg = wayfinder.cfg
    local allowed = math.max( cfg.regoalLeast, cfg.regoalShare * here:Distance( pos ) )
    return request.pos:DistToSqr( pos ) > allowed * allowed

end

--[[------------------------------------
    Name: ENT:PathGo
    Desc: A new plan, searched now. Getting free, it only changes where it goes back to, it doesn't search over the top.
    Arg1: table | myTbl |
    Arg2: table | request | A fresh table each call, kept.
        owner, string, the task asking, the same string it passes to TaskFail.
        pos, Vector, where to.
        tolerance, number or nil, this close it's arrived, the wayfinder's cfg.tolerance by default.
--]]------------------------------------
function methods:PathGo( myTbl, request )
    request.tolerance = request.tolerance or myTbl.m_PathWayfinder.cfg.tolerance
    local plan = myTbl.m_PathPlan
    if plan and plan.recovering and plan.request.owner == request.owner then
        plan.request = request
        return

    end
    plan = { request = request }
    myTbl.m_PathPlan = plan
    search( self, myTbl, plan )

end

--[[------------------------------------
    Name: ENT:PathFollow
    Desc: One think of following, every think. See Following and Stuck.
    Arg1: table | myTbl |
    Arg2: string | owner | Only the task that asked follows.
    Ret1: string | "moving", "arrived" or "failed".
    Ret2: string | Why. Moving, "found", "partial", "pending" or "recovering". Failed, "unreachable", "stuck", "notMine", or "noPlan".
--]]------------------------------------
function methods:PathFollow( myTbl, owner )
    local plan = myTbl.m_PathPlan
    if not plan then return "failed", "noPlan" end
    if plan.request.owner ~= owner then return "failed", "notMine" end

    local now = CurTime()
    local pos = self:GetPos()
    if plan.lastFollow and now - plan.lastFollow > myTbl.m_PathWayfinder.cfg.followGapSeconds then plan.progressSince = nil end
    plan.lastFollow = now

    if plan.failed then
        stuckStraightAt( self, myTbl, plan, pos, now )
        return "failed", plan.failed

    end
    if arrived( self, myTbl.m_PathWayfinder, pos, plan.request.pos, plan.request.tolerance ) then return "arrived" end

    if plan.recovering and followRecovering( self, myTbl, plan, pos, now ) then return "moving", "recovering" end
    if not plan.failed then followPlan( self, myTbl, plan, pos, now ) end
    return statusOf( plan )

end

--[[------------------------------------
    Name: ENT:PathStop
    Desc: Lets go of the plan, whoever owns it.
    Arg1: table | myTbl |
--]]------------------------------------
function methods:PathStop( myTbl )
    myTbl.m_PathPlan = nil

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
    Name: ENT:PathAim
    Desc: Where to head this think, for a body that moves itself. Nil with no plan, or a failed one, don't change it.
        A corner's where the wayfinder says the body goes, a big vehicle's routes put it up where its body would be, the goal's wherever it was asked for.
    Arg1: table | myTbl |
    Ret1: Vector or nil |
    Ret2: bool | Whether it's the goal, heading straight there, nothing known yet, or the last stretch of a found plan.
--]]------------------------------------
function methods:PathAim( myTbl )
    local plan = myTbl.m_PathPlan
    if not plan or plan.failed then return end
    local atGoal = not plan.recovering and ( plan.index < 1 or plan.found.status == "found" and plan.index >= #plan.found.points )
    return plan.aim, atGoal

end

--[[------------------------------------
    Name: ENT:PathLeftToGo
    Desc: How far it has left along its plan, straight to the goal with nothing known yet. Nil with no plan.
    Arg1: table | myTbl |
    Ret1: number or nil |
--]]------------------------------------
function methods:PathLeftToGo( myTbl )
    local plan = myTbl.m_PathPlan
    if not plan then return end
    return leftToGo( plan, self:GetPos() )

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
    Desc: Makes the follower a table's methods, PathGo, PathFollow and the rest. A method the table defines itself is left alone.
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
    Arg2: table | wayfinder | How it searches, see Wayfinders. Kept, not copied.
--]]------------------------------------
function Paths.Init( ent, wayfinder )
    local myTbl = entMeta.GetTable( ent )
    if not ent.PathGo then Paths.Attach( myTbl ) end
    -- everything reads wayfinder.cfg from here on
    wayfinder.cfg = wayfinder.cfg or {}
    if getmetatable( wayfinder.cfg ) == nil then setmetatable( wayfinder.cfg, { __index = defaults } ) end
    myTbl.m_PathWayfinder = wayfinder
    myTbl.m_PathPlan = nil
    myTbl.m_PathFlags = {}
    myTbl.m_PathHeldUntil = 0
    myTbl.m_PathRecoveries = {}
    Paths.following[ent] = true

end

--[[------------------------------------
    Name: Paths.Release
    Desc: The task that owns ent's plan ended, it lets go of it. From the task runner's endTask.
    Arg1: Entity | ent |
    Arg2: string | task |
--]]------------------------------------
function Paths.Release( ent, task )
    local myTbl = entMeta.GetTable( ent )
    local plan = myTbl.m_PathPlan
    if plan and plan.request.owner == task then myTbl.m_PathPlan = nil end

end

--[[------------------------------------
    Debugging
    terminator_debug_paths, needs developer 1, every plan, yellow its corners, the cross the one it's heading for
    orange where it's aiming, red while it's backing off, and over the aim how it's going, flagged crossings the wayfinder draws
--------------------------------------]]

-- everything Init readied, for the debug view
Paths.following = Paths.following or setmetatable( {}, { __mode = "k" } )

local planColor = Color( 255, 220, 60 )
local aimColor = Color( 255, 150, 0 )
local recoverColor = Color( 255, 60, 60 )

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
    local cfg = myTbl.m_PathWayfinder.cfg
    local _, why = statusOf( plan )
    local stuckFor = plan.progressSince and now - plan.progressSince or 0
    local held = now < myTbl.m_PathHeldUntil and ", held" or ""
    return {
        string.format( "%s %s, corner %d of %d%s", plan.request.owner, why, plan.index, #plan.found.points, held ),
        string.format( "%d left, best %d, %d nearer to count", leftToGo( plan, ent:GetPos() ), plan.progressBest or 0, cfg.progressDistance ),
        string.format( "no nearer %.1f of %ds, got free %d of %d", stuckFor, cfg.noProgressSeconds, #myTbl.m_PathRecoveries, cfg.mostRecoveries ),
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
    local wayfinder = myTbl.m_PathWayfinder
    if wayfinder and wayfinder.DrawKey then
        local now = CurTime()
        for key, on in pairs( flagsOf( myTbl ) ) do
            if on.expires > now then wayfinder.DrawKey( ent, key, on, duration ) end
        end
    end

    local plan = myTbl.m_PathPlan
    if not plan then return end
    local pos = ent:GetPos()
    local points = plan.found.points
    for i = 1, #points - 1 do debugoverlay.Line( points[i], points[i + 1], duration, planColor, true ) end
    if points[plan.index] then debugoverlay.Cross( points[plan.index], 12, duration, planColor, true ) end

    local aim = plan.aim
    local color = plan.recovering and recoverColor or aimColor
    debugoverlay.Line( pos, aim, duration, color, true )
    debugoverlay.Sphere( aim, 16, duration, color, true )

    local textPos = aim + Vector( 0, 0, 30 )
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
