terminator_Extras = terminator_Extras or {}

-- a body's routes, as a graph for the path follower, terminator-hunter's autorun/server/terminator_paths.lua
-- the follower walks it, flags where it got stuck, and asks again, this only says how to search and how to check a line
--
-- local graph = routeGraph.New( "crawler", { lookAhead = function( ent ) return 300 end } ) -- once, as the body's file loads
-- terminator_Extras.Paths.Init( ent, graph ) -- as each one spawns
--
-- a flag is on a chunk, it costs that chunk more in this body's own routes, every strider getting stuck rerouted all of them
local routeGraph = terminator_Extras.bigVehicleRouteGraph or {}
terminator_Extras.bigVehicleRouteGraph = routeGraph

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
    routeGraph.New
    @desc The body's routes as a graph for the path follower, see Graphs in terminator_paths.lua.
    @param name string, the body's routes, see routes.Register
    @param args table
        lookAhead, function( ent ), number, how far along its plan it heads for.
        cfg, table, optional, the follower's numbers that differ, see Paths.Defaults.
    @param graph table or nil, one New made before, refilled in place, so a save reaches bodies already out
    @return table, the graph, hand it to Paths.Init
---]]
function routeGraph.New( name, args, graph )
    graph = graph or {}
    -- the same cfg table, Paths.Init gave it the defaults
    terminator_Extras.TuningTable( graph, "cfg", args.cfg or {} )

    function graph.Search( _, from, to, flags )
        local costs = {}
        for key, flag in pairs( flags ) do costs[key] = walkCfg.flagCosts[flag.tier] end
        return routes.Route( name, from, to, costs )

    end

    function graph.Clear( _, a, b )
        return routes.MoveOk( name, a, b )

    end

    graph.LookAhead = args.lookAhead

    -- any chunk still ahead built over since, or gone, behind it doesn't matter
    function graph.Changed( _, plan )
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

    function graph.OnStuck( _, pos, aim )
        refreshAround( pos, aim )

    end

    function graph.DrawKey( _, key, flag, duration )
        local mins, maxs = routes.ChunkBounds( name, key )
        local centre = ( mins + maxs ) / 2
        debugoverlay.Box( centre, mins - centre, maxs - centre, duration, flagColors[flag.tier] )
        debugoverlay.Text( centre, string.format( "flagged, tier %d, %ds left", flag.tier, math.ceil( flag.expires - CurTime() ) ), duration, false )

    end

    return graph

end
