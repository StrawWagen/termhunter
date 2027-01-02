terminator_Extras = terminator_Extras or {}

-- a body's routes, as a pathfinder for the path follower, terminator-hunter's autorun/server/terminator_paths.lua
-- the follower walks it, flags where it got stuck, and asks again, this only says how to build and how to check a line
--
-- local pathfinder = routePathfinder.New( "crawler", {} ) -- once, as the body's file loads
-- terminator_Extras.Paths.Init( ent, pathfinder ) -- as each one spawns
--
-- a flag is on a chunk, it costs that chunk more in this body's own routes, every strider getting stuck rerouted all of them
local routePathfinder = terminator_Extras.bigVehicleRoutePathfinder or {}
terminator_Extras.bigVehicleRoutePathfinder = routePathfinder

local routes = terminator_Extras.bigVehicleRoutes
local surfacePoints = terminator_Extras.bigVehicleSurfacePoints
local walkCfg = terminator_Extras.bigVehicleCfg.RouteWalk

-- the surface points where it's stuck, and the next chunk toward where it's heading, what's blocking it can be just past the edge
-- they could be missing what's been frozen since they were built, a prop wall, a dupe
local function refreshAround( pos, approach )
    surfacePoints.Refresh( surfacePoints.ChunkKey( surfacePoints.ChunkAt( pos ) ) )
    local toApproach = approach - pos
    local dist = toApproach:Length()
    if dist <= 1 then return end
    local ahead = pos + toApproach * ( math.min( dist, surfacePoints.ChunkSize ) / dist )
    surfacePoints.Refresh( surfacePoints.ChunkKey( surfacePoints.ChunkAt( ahead ) ) )

end

-- by tier, the second is flagged again while the first was still on
local flagColors = {
    Color( 255, 140, 0, 20 ),
    Color( 255, 0, 0, 30 ),
}

--[[---
    routePathfinder.New
    @desc The body's routes as a pathfinder for the path follower, see Pathfinders in terminator_paths.lua.
    @param name string, the body's routes, see routes.Register
    @param args table
        reachedGoal, reachedPoint, functions, optional, a body that stands off what holds it measures closeness its own way, see Pathfinders.
        legSpeed, function( ent, from, to ), optional, how fast the body'd go along a stretch, see LegSpeed in Pathfinders.
        onPathStuck, function( ent ), optional, the body's getting nowhere, see OnPathStuck in Pathfinders.
        costs, function( ent ), optional, the body's own extra cost per chunk, { [chunkKey] = extra }, as routes.Route's, asked once a build.
            Eg somewhere another one like it is standing. A flag's is added on top. A fresh table, it's changed.
        cfg, table, optional, the follower's numbers that differ, see Paths.Defaults.
    @param pathfinder table or nil, one New made before, refilled in place, so a save reaches bodies already out
    @return table, the pathfinder, hand it to Paths.Init
---]]
function routePathfinder.New( name, args, pathfinder )
    pathfinder = pathfinder or {}
    -- shared by every body walking it, see the top, kept through a refill, see Flags in terminator_paths.lua
    pathfinder.flags = pathfinder.flags or {}
    -- the same cfg table, Paths.Init gave it the defaults
    terminator_Extras.TuningTable( pathfinder, "cfg", args.cfg or {} )

    local costsFor = args.costs
    function pathfinder.Build( ent, from, to, flags, stillWanted )
        local costs = costsFor and costsFor( ent ) or {}
        for key, flag in pairs( flags ) do costs[key] = ( costs[key] or 0 ) + walkCfg.flagCosts[flag.tier] end
        return routes.Route( name, from, to, costs, stillWanted )

    end

    function pathfinder.CanWalkLineTo( ent, pos )
        return routes.MoveOk( name, ent:GetPos(), pos )

    end

    -- from its eyes, to where its eyes would be there, a corner's where its body would be, not the floor under it
    -- GetShootPos where the body has one, a terminator's is its head
    function pathfinder.CanSeePoint( ent, pos )
        local myPos = ent:GetPos()
        local eyes = ent.GetShootPos and ent:GetShootPos() or myPos
        return routes.InSight( eyes, pos + ( eyes - myPos ) )

    end

    pathfinder.ReachedGoal = args.reachedGoal
    pathfinder.ReachedPoint = args.reachedPoint
    pathfinder.LegSpeed = args.legSpeed

    -- any chunk still ahead built over since the build read it, or gone, behind it doesn't matter
    function pathfinder.Changed( _, plan )
        local path = plan.path
        local segKeys = path.segKeys
        local versions = path.versions
        -- asked as it walks, so this is where it's known to still want the ground ahead
        if CurTime() >= ( path.keepAt or 0 ) then
            path.keepAt = CurTime() + walkCfg.keepEverySeconds
            routes.KeepAhead( name, segKeys, plan.passedIndex + 1 )

        end
        local last
        for i = plan.passedIndex + 1, #segKeys do
            local key = segKeys[i]
            if key ~= last then
                local at = routes.ChunkBuiltAt( name, key )
                if not at or at ~= versions[key] then return true end
                last = key

            end
        end
        return false

    end

    -- everything a partial route asked for is built
    function pathfinder.Grown( _, plan )
        local asked = plan.path.asked
        if not asked then return false end
        for key in pairs( asked ) do
            if not routes.ChunkBuiltAt( name, key ) then return false end

        end
        return true

    end

    -- a goal anywhere in the same chunk is the same place
    function pathfinder.SameGoal( _, a, b )
        return routes.ChunkKeyAt( name, a ) == routes.ChunkKeyAt( name, b )

    end

    local onPathStuck = args.onPathStuck
    function pathfinder.OnPathStuck( ent, pos, approach )
        refreshAround( pos, approach )
        if onPathStuck then onPathStuck( ent ) end

    end

    function pathfinder.DrawKey( _, key, flag, duration )
        local mins, maxs = routes.ChunkBounds( name, key )
        local centre = ( mins + maxs ) / 2
        debugoverlay.Box( centre, mins - centre, maxs - centre, duration, flagColors[flag.tier] )
        debugoverlay.Text( centre, string.format( "flagged, tier %d, %ds left", flag.tier, math.ceil( flag.expires - CurTime() ) ), duration, false )

    end

    return pathfinder

end
