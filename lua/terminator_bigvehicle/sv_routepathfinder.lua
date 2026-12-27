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
local footholds = terminator_Extras.bigVehicleFootholds
local walkCfg = terminator_Extras.bigVehicleCfg.RouteWalk

-- the footholds where it's stuck, and the next chunk toward where it's heading, what's blocking it can be just past the edge
-- they could be missing what's been frozen since they were built, a prop wall, a dupe
local function refreshAround( pos, approach )
    footholds.Refresh( footholds.ChunkKey( footholds.ChunkAt( pos ) ) )
    local toApproach = approach - pos
    local dist = toApproach:Length()
    if dist <= 1 then return end
    local ahead = pos + toApproach * ( math.min( dist, footholds.ChunkSize ) / dist )
    footholds.Refresh( footholds.ChunkKey( footholds.ChunkAt( ahead ) ) )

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
        arrived, reached, functions, optional, a body that stands off what holds it measures closeness its own way, see Pathfinders.
        onStuck, function( ent ), optional, the body's getting nowhere, see OnStuck in Pathfinders.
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

    function pathfinder.Build( _, from, to, flags, stillWanted )
        local costs = {}
        for key, flag in pairs( flags ) do costs[key] = walkCfg.flagCosts[flag.tier] end
        return routes.Route( name, from, to, costs, stillWanted )

    end

    function pathfinder.CanWalkLineTo( ent, pos )
        return routes.MoveOk( name, ent:GetPos(), pos )

    end

    -- across a street too wide for it, the line's in the air, nothing in the way, and nothing holding it
    function pathfinder.HeldAlong( _, pos, to )
        return routes.HeldAlong( name, pos, to )

    end

    pathfinder.Arrived = args.arrived
    pathfinder.Reached = args.reached

    -- any chunk still ahead built over since the build read it, or gone, behind it doesn't matter
    function pathfinder.Changed( _, plan )
        local found = plan.found
        local keys, versions = found.keys, found.versions
        local last
        for i = math.max( plan.index, 1 ), #keys do
            local key = keys[i]
            if key ~= last then
                local at = routes.ChunkBuiltAt( name, key )
                if not at or at ~= versions[key] then return true end
                last = key

            end
        end
        return false

    end

    -- a goal anywhere in the same chunk is the same place
    function pathfinder.SameGoal( _, a, b )
        return routes.ChunkKeyAt( name, a ) == routes.ChunkKeyAt( name, b )

    end

    local onStuck = args.onStuck
    function pathfinder.OnStuck( ent, pos, approach )
        refreshAround( pos, approach )
        if onStuck then onStuck( ent ) end

    end

    function pathfinder.DrawKey( _, key, flag, duration )
        local mins, maxs = routes.ChunkBounds( name, key )
        local centre = ( mins + maxs ) / 2
        debugoverlay.Box( centre, mins - centre, maxs - centre, duration, flagColors[flag.tier] )
        debugoverlay.Text( centre, string.format( "flagged, tier %d, %ds left", flag.tier, math.ceil( flag.expires - CurTime() ) ), duration, false )

    end

    return pathfinder

end
