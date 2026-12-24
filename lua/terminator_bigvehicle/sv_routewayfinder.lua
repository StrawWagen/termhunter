terminator_Extras = terminator_Extras or {}

-- a body's routes, as a wayfinder for the path follower, terminator-hunter's autorun/server/terminator_paths.lua
-- the follower walks it, flags where it got stuck, and asks again, this only says how to search and how to check a line
--
-- local wayfinder = routeWayfinder.New( "crawler", { lookAhead = function( ent ) return 300 end } ) -- once, as the body's file loads
-- terminator_Extras.Paths.Init( ent, wayfinder ) -- as each one spawns
--
-- a flag is on a chunk, it costs that chunk more in this body's own routes, every strider getting stuck rerouted all of them
local routeWayfinder = terminator_Extras.bigVehicleRouteWayfinder or {}
terminator_Extras.bigVehicleRouteWayfinder = routeWayfinder

local routes = terminator_Extras.bigVehicleRoutes
local footholds = terminator_Extras.bigVehicleFootholds
local walkCfg = terminator_Extras.bigVehicleCfg.RouteWalk

-- the footholds where it's stuck, and the next chunk toward where it's heading, what's blocking it can be just past the edge
-- they could be missing what's been frozen since they were built, a prop wall, a dupe
local function refreshAround( pos, aim )
    footholds.Refresh( footholds.ChunkKey( footholds.ChunkAt( pos ) ) )
    local toAim = aim - pos
    local dist = toAim:Length()
    if dist <= 1 then return end
    local ahead = pos + toAim * ( math.min( dist, footholds.ChunkSize ) / dist )
    footholds.Refresh( footholds.ChunkKey( footholds.ChunkAt( ahead ) ) )

end

-- by tier, the second is flagged again while the first was still on
local flagColors = {
    Color( 255, 140, 0, 20 ),
    Color( 255, 0, 0, 30 ),
}

--[[---
    routeWayfinder.New
    @desc The body's routes as a wayfinder for the path follower, see Wayfinders in terminator_paths.lua.
    @param name string, the body's routes, see routes.Register
    @param args table
        lookAhead, function( ent ), number, how far along its plan it heads for.
        arrived, reached, functions, optional, a body that stands off what holds it measures closeness its own way, see Wayfinders.
        onStuck, function( ent ), optional, the body's getting nowhere, see OnStuck in Wayfinders.
        cfg, table, optional, the follower's numbers that differ, see Paths.Defaults.
    @param wayfinder table or nil, one New made before, refilled in place, so a save reaches bodies already out
    @return table, the wayfinder, hand it to Paths.Init
---]]
function routeWayfinder.New( name, args, wayfinder )
    wayfinder = wayfinder or {}
    -- shared by every body walking it, see the top, kept through a refill, see Flags in terminator_paths.lua
    wayfinder.flags = wayfinder.flags or {}
    -- the same cfg table, Paths.Init gave it the defaults
    terminator_Extras.TuningTable( wayfinder, "cfg", args.cfg or {} )

    function wayfinder.Search( _, from, to, flags )
        local costs = {}
        for key, flag in pairs( flags ) do costs[key] = walkCfg.flagCosts[flag.tier] end
        return routes.Route( name, from, to, costs )

    end

    function wayfinder.Clear( _, a, b )
        return routes.MoveOk( name, a, b )

    end

    wayfinder.LookAhead = args.lookAhead
    wayfinder.Arrived = args.arrived
    wayfinder.Reached = args.reached

    -- any chunk still ahead built over since, or gone, behind it doesn't matter
    function wayfinder.Changed( _, plan )
        local builtAt = plan.builtAt
        local keys = plan.found.keys
        local last
        for i = math.max( plan.index, 1 ), #keys do
            local key = keys[i]
            if key ~= last then
                local at = routes.ChunkBuiltAt( name, key )
                if not at or at > builtAt then return true end
                last = key

            end
        end
        return false

    end

    local onStuck = args.onStuck
    function wayfinder.OnStuck( ent, pos, aim )
        refreshAround( pos, aim )
        if onStuck then onStuck( ent ) end

    end

    function wayfinder.DrawKey( _, key, flag, duration )
        local mins, maxs = routes.ChunkBounds( name, key )
        local centre = ( mins + maxs ) / 2
        debugoverlay.Box( centre, mins - centre, maxs - centre, duration, flagColors[flag.tier] )
        debugoverlay.Text( centre, string.format( "flagged, tier %d, %ds left", flag.tier, math.ceil( flag.expires - CurTime() ) ), duration, false )

    end

    return wayfinder

end
