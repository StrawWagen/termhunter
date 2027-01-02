terminator_Extras = terminator_Extras or {}

-- every number you'd tune on what big vehicles share, the surface points and the routes over them, grouped by what it changes
-- nothing here is one body's, a body's own numbers go to routes.Register, or live with the body
-- saving this file reaches every bigvehicle file, they all read these same tables
local cfg = terminator_Extras.bigVehicleCfg or {}
terminator_Extras.bigVehicleCfg = cfg

local function define( name, values )
    return terminator_Extras.TuningTable( cfg, name, values )

end

define( "SurfacePoint", {
    -- what a surface point's on, a door, a breakable wall, moved this far or turned this much, it's gone, and a foot on it lets go
    -- a loose prop settling shouldn't count
    hostMovedDistance = 2,
    hostMovedDegrees = 2,
    -- how often Gather asks whether a host's still there, ~115 near a house of props, ~7 engine calls each, every tick was a third of a Gather
    -- a foot asks for its own every think, see groundGone in Brutal Combine's sv_striderlegs.lua
    hostRecheckSeconds = 0.1,
    -- the map's own loose entities only count as ground this long along their longest side, bridges and beams, not barrels and crates
    looseMapEntityMinSize = 200,
    -- whether something's still ground is asked again after this long, for the traces deciding where a body can go, see surfacePoints.SolidTrace
    steppableRecheckSeconds = 1,
    -- a chunk is looked over again for what's been frozen since at most this often, see surfacePoints.Refresh
    refreshCooldownSeconds = 30,
    -- a coarse build traces every this many lattice lines each way, 2 is a quarter of them, see Coarse in sv_surfacepoints.lua
    -- has to divide a chunk's 30 cells, changed live, chunks already built keep the old lines, terminator_bigvehicle_rebuildsurfacepoints after
    coarseEvery = 2,
} )

-- once nobody's asking for ground, no big vehicles out, or they're all frozen, seconds since the last ask, see Forgetting in sv_surfacepoints.lua
define( "Idle", {
    pauseBuildsAfter = 5, -- nothing new's built, surface points or routes
    thinAfter = 120, -- every full chunk goes back to coarse, the routes stay
    forgetAfter = 360, -- all of it's dropped, routes too, the next one out starts cold
} )

-- while there's big vehicles out, ground none of them have used in a while, see Ground nobody uses in sv_surfacepoints.lua
-- 3 striders had 150 MB of it after an hour or two, most of it nowhere near them
define( "Unused", {
    forgetAfter = 60 * 15, -- seconds since one was near it, or on a route through it
    nearDistance = 5000, -- this close is near, further than a body ever asks for ground around itself, or it'd be dropped and built over and over
} )

-- the routes, over chunks of surface points, see sv_routes.lua
-- how a body prices its chunks is its own, see weights in routes.Register, when they're built is terminator_regions/sv_regions.lua's
define( "Routes", {
    portalSpacing = 3, -- in spots, along a run of crossings between two islands, no crossing is further than this from a portal
    expandPerRoute = 2, -- a route that can't get there asks for the chunks past this many of its cheapest dead ends
    deadEndSeconds = 30, -- those are built ahead of the rest for this long, or till they're built, see surfacePoints.AddConsumer
} )

-- walking a route, see sv_routepathfinder.lua, the follower's own numbers are in terminator_paths.lua's Paths.Defaults
define( "RouteWalk", {
    -- a chunk it got stuck in costs this much more, then flagged again while that's on, one per flag tier, see flagSeconds in terminator_paths.lua
    flagCosts = { 2, 10 },
    -- the ground along a route's kept while it's walked, marked this often, well under Unused.forgetAfter
    keepEverySeconds = 30,
} )

-- guessing where someone went inside, see sv_interior.lua
define( "Interior", {
    -- how much time a body looking for someone gets a tick, of baseCoroutineThresh, on top of what its coroutines get
    -- a search always uses all of it, 1ms each was nearly half of what 5 striders cost
    sliceShare = 1 / 40,
    mostCells = 3000, -- outdoors it'd never stop, each is a surface point, 35 across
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
    outsideRoom = 600, -- nor did one that never has this much room over it, across a big room's a long way too
    peekOuts = { 450, 700, 1000, 1500, 2200 }, -- how far out along one's worth looking in from, see interior.PeekSpots
    peekLookouts = 60, -- the likeliest, how many it finds spots for at once, a few rooms' worth is only ever one side of a house
    strikeWithin = 150, -- this near a spot that didn't see in, neither will this one
    quietSpeed = 50, -- heard, how fast they'd get about after, any faster and it'd hear them again
    heardWithin = 250, -- someone's lost again, someone else is still in there, they could be anywhere this near where that was
    -- someone else is lost in there too, the cells near a noise count for this many, back to 1 over this long
    heardLikely = 4,
    heardSeconds = 10,
} )

-- how much it costs the server
define( "Cost", {
    buildSecondsPerTick = 0.003, -- building surface points, shared by every body, at most, see busyShare
    -- of a tick, the bodies' thinking and the builds together, the builds slow down to fit, see Room for the builds in sv_thinking.lua
    busyShare = 0.5,
    leastBuildShare = 0.2, -- of the builds' own time, however busy it is, a body's stood waiting on them
} )
