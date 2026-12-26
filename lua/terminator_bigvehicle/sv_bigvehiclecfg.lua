terminator_Extras = terminator_Extras or {}

-- every number you'd tune on what big vehicles share, the footholds and the routes over them, grouped by what it changes
-- nothing here is one body's, a body's own numbers go to routes.Register, or live with the body
-- saving this file reaches every bigvehicle file, they all read these same tables
local cfg = terminator_Extras.bigVehicleCfg or {}
terminator_Extras.bigVehicleCfg = cfg

local function define( name, values )
    return terminator_Extras.TuningTable( cfg, name, values )

end

define( "Foothold", {
    -- what a foothold's on, a door, a breakable wall, moved this far or turned this much, it's gone, and a foot on it lets go
    -- a loose prop settling shouldn't count
    hostMovedDistance = 2,
    hostMovedDegrees = 2,
    -- how often Gather asks whether a host's still there, ~115 near a house of props, ~7 engine calls each, every tick was a third of a Gather
    -- a foot asks for its own every think, see groundGone in Brutal Combine's sv_striderlegs.lua
    hostRecheckSeconds = 0.1,
    -- the map's own loose entities only count as ground this long along their longest side, bridges and beams, not barrels and crates
    looseMapEntityMinSize = 200,
    -- whether something's still ground is asked again after this long, for the traces deciding where a body can go, see footholds.SolidTrace
    steppableRecheckSeconds = 1,
    -- a chunk is looked over again for what's been frozen since at most this often, see footholds.Refresh
    refreshCooldownSeconds = 30,
    -- a coarse build traces every this many lattice lines each way, 2 is a quarter of them, see Coarse in sv_footholds.lua
    -- has to divide a chunk's 30 cells, changed live, chunks already built keep the old lines, terminator_bigvehicle_rebuildfootholds after
    coarseEvery = 2,
} )

-- the routes, over chunks of footholds, see sv_routes.lua
-- how a body prices its chunks is its own, see weights in routes.Register
define( "Routes", {
    portalSpacing = 3, -- in spots, along a run of crossings between two islands, no crossing is further than this from a portal
    buildSecondsPerTick = 0.002, -- building the routes, shared by every body
    expandPerRoute = 2, -- a route that can't get there asks for the chunks past this many of its cheapest dead ends
    -- a search in a coroutine yields every this many nodes it opens, every yield's one of the pathing budget every bot shares
    searchYieldEvery = 16,
    -- a chunk whose footholds changed is built again once they've stopped changing this long
    -- props tumbling and a wall coming down change them over and over, every rebuild in between was thrown away
    settleSeconds = 0.5,
} )

-- walking a route, see sv_routepathfinder.lua, the follower's own numbers are in terminator_paths.lua's Paths.Defaults
define( "RouteWalk", {
    -- a chunk it got stuck in costs this much more, then flagged again while that's on, one per flag tier, see flagSeconds in terminator_paths.lua
    flagCosts = { 2, 10 },
} )

-- how much it costs the server
define( "Cost", {
    buildSecondsPerTick = 0.003, -- building footholds, shared by every body
} )
