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

-- once nobody's asking for ground, no big vehicles out, or they're all frozen, seconds since the last ask, see Forgetting in sv_footholds.lua
define( "Idle", {
    pauseBuildsAfter = 5, -- nothing new's built, footholds or routes
    thinAfter = 120, -- every full chunk goes back to coarse, the routes stay
    forgetAfter = 360, -- all of it's dropped, routes too, the next one out starts cold
} )

-- the routes, over chunks of footholds, see sv_routes.lua
-- how a body prices its chunks is its own, see weights in routes.Register
define( "Routes", {
    portalSpacing = 3, -- in spots, along a run of crossings between two islands, no crossing is further than this from a portal
    buildSecondsPerTick = 0.002, -- building the routes, shared by every body, at most, see busyShare
    expandPerRoute = 2, -- a route that can't get there asks for the chunks past this many of its cheapest dead ends
    -- a search in a coroutine yields every this many nodes it opens, every yield's one of the pathing budget every bot shares
    searchYieldEvery = 16,
    -- and it can stop for the tick every this many, that costs none of that budget
    -- wandering, scoring 16 places took 0.7ms, most of what a coroutine gets
    searchPauseEvery = 4,
    -- a chunk whose footholds changed is built again once they've stopped changing this long
    -- props tumbling and a wall coming down change them over and over, every rebuild in between was thrown away
    settleSeconds = 0.5,
} )

-- walking a route, see sv_routepathfinder.lua, the follower's own numbers are in terminator_paths.lua's Paths.Defaults
define( "RouteWalk", {
    -- a chunk it got stuck in costs this much more, then flagged again while that's on, one per flag tier, see flagSeconds in terminator_paths.lua
    flagCosts = { 2, 10 },
} )

-- guessing where someone went inside, see sv_interior.lua
define( "Interior", {
    -- how much time a body looking for someone gets a tick, of baseCoroutineThresh, on top of what its coroutines get
    -- a search always uses all of it, 1ms each was nearly half of what 5 striders cost
    sliceShare = 1 / 40,
    mostCells = 3000, -- outdoors it'd never stop, each is a foothold, 35 across
    headStartSeconds = 1.5, -- they got out of sight somehow, after that they'd have been seen crossing anywhere it's looking at
    runSpeed = 300, -- how fast they'd get about in there
    lostAgainWithin = 100, -- of somewhere it knows, seen and lost there again, it goes on with what it's worked out
    refillShare = 0.1, -- of that, a cell it's looked in fills back up from the ones beside it
    lookEverySeconds = 0.3, -- every cell's looked at again this often
    lookForTries = 6, -- cells it traces to from one spot, likeliest first, before that spot sees nothing
    -- each lookout looks out this many ways round, at each of these degrees up
    peekWays = 24, -- a window's narrow, across a room 16 went either side of it
    peekPitches = { 8, 22, 42 },
    peekDistance = 3000, -- it's seen from no further than this
    peekLeast = 400, -- a line shorter than this never got outside
    peekOuts = { 450, 700, 1000, 1500, 2200 }, -- how far out along one's worth looking in from, see interior.PeekSpots
    peekLookouts = 60, -- the likeliest, how many it finds spots for at once, a few rooms' worth is only ever one side of a house
    strikeWithin = 150, -- this near a spot that didn't see in, neither will this one
    -- a gunshot, the cells this near it count for this many, back to 1 over this long
    heardWithin = 250,
    heardLikely = 4,
    heardSeconds = 10,
} )

-- how much it costs the server
define( "Cost", {
    buildSecondsPerTick = 0.003, -- building footholds, shared by every body, at most, see busyShare
    -- of a tick, the bodies' thinking and the builds together, the builds slow down to fit, see Room for the builds in sv_thinking.lua
    busyShare = 0.5,
    leastBuildShare = 0.2, -- of the builds' own time, however busy it is, a body's stood waiting on them
} )
