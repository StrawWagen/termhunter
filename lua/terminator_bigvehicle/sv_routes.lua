terminator_Extras = terminator_Extras or {}

-- routes for big vehicles, across every surface footholds are built on, walls and ceilings too for a body that climbs
-- each body cuts the world into chunks of its own size, a chunk's spots that can hold the body are joined into islands
-- islands meet their neighbours' at portals on the chunk faces
-- A* runs over the portals, never over spots, so a long route costs about what a short one does
-- baked lazily, wherever footholds get built, and wherever a route asks to look further
--
-- routes.Register( "crawler", { spotOk = canHold, hull = Vector( 40, 40, 30 ), reach = 600, attachRadius = 500 } ) -- once, as the body's file loads
-- local route = routes.Route( "crawler", from, to, costs ) -- route.status, route.points to walk, see routes.Route
-- local spot = routes.Flood( "crawler", { from = pos, most = 6000, score = scoreFn } ) -- the best place in reach by your own score, see routes.Flood
--
-- nothing here knows who's moving, a body only says where it can be held and what a step there costs, how big it is moving, and how it prices a chunk
-- footholds chunks are only where footholds are kept, a body's chunks are its own grid, they wait on the footholds chunks they read
-- start at routes.Route and routes.Flood, near the bottom, Building is what it reads, Bodies says what a body can ask for
-- terminator_bigvehicle_debug_routes draws it, terminator_bigvehicle_route tries a route, terminator_bigvehicle_flood a flood, see Debugging
local routes = terminator_Extras.bigVehicleRoutes or {}
terminator_Extras.bigVehicleRoutes = routes

local footholds = terminator_Extras.bigVehicleFootholds
local routesCfg = terminator_Extras.bigVehicleCfg.Routes
local thinking = terminator_Extras.bigVehicleThinking

routes.Debugging = CreateConVar( "terminator_bigvehicle_debug_routes", "0", { FCVAR_NONE }, "Draw every body's routes near each player? 1 its chunks, portals and edges, 2 the spots of the chunk you're looking at too" )

local math_floor = math.floor
local band, bor, lshift = bit.band, bit.bor, bit.lshift

-- built chunks outlive autorefresh, each is a thousand spotOk calls
routes.bodies = routes.bodies or {} -- [name] = the body's def, its layout, plus chunks = { [chunkKey] = chunk }, queued = { [chunkKey] = true }, settling = { [chunkKey] = readyAt }
routes.queue = routes.queue or {} -- { name, key } each, every body's chunks to build, oldest first
routes.nextEndId = routes.nextEndId or 0

local timing = terminator_Extras.bigVehicleTiming

--[[------------------------------------
    Chunks
    a body's chunks are cubes of body.chunkSize from the world's origin, keyed by these, not footholds.ChunkKey
    their spots are body.spacing apart, on a grid from the origin too, so it lines up with the chunk faces
--------------------------------------]]

-- ±16384 maps in chunks no smaller than a footholds cell, the offsets keep every index positive
local function chunkKey( cx, cy, cz )
    return ( cx + 512 ) + ( cy + 512 ) * 1024 + ( cz + 512 ) * 1048576

end

local function chunkCoords( key )
    return key % 1024 - 512, math_floor( key / 1024 ) % 1024 - 512, math_floor( key / 1048576 ) - 512

end

local function chunkAt( body, pos )
    local size = body.chunkSize
    return math_floor( pos.x / size ), math_floor( pos.y / size ), math_floor( pos.z / size )

end

-- the cells of size that [lo, hi) touches, never none, a box of one point still touches its own
local function span( lo, hi, size )
    local first = math_floor( lo / size )
    return first, math.max( math.ceil( hi / size ) - 1, first )

end

--[[------------------------------------
    Spots
    a chunk's spots are numbered 1 to perChunk, x fastest, so a step along an axis is a fixed step in the number
    chunk.island[index] is the island a spot's in, nil when it can't hold the body
    chunk.links[index] says which of the six moves out of it are clear, a bit per dir
--------------------------------------]]

local function localIndex( body, lx, ly, lz )
    return lx + ly * body.perSide + lz * body.perLayer + 1

end

local function localCoords( body, index )
    index = index - 1
    local perSide = body.perSide
    return index % perSide, math_floor( index / perSide ) % perSide, math_floor( index / body.perLayer )

end

-- a new Vector each call
local function spotPos( body, chunk, index )
    local lx, ly, lz = localCoords( body, index )
    local spacing = body.spacing
    return Vector( chunk.minX + lx * spacing, chunk.minY + ly * spacing, chunk.minZ + lz * spacing )

end

-- the six ways out of a spot, and a chunk's six faces, numbered alike, face d is toward the chunk past it that way
-- odd ones go up an axis, the even one after comes back down it
-- step and offset depend on the body's layout, so each body has its own
local function makeDirs( perSide, spacing )
    local dirs = {}
    for axis = 1, 3 do
        for _, sign in ipairs( { 1, -1 } ) do
            local d = #dirs + 1
            local dx, dy, dz = axis == 1 and sign or 0, axis == 2 and sign or 0, axis == 3 and sign or 0
            dirs[d] = {
                axis = axis,
                sign = sign,
                dx = dx, dy = dy, dz = dz,
                bit = lshift( 1, d - 1 ),
                opposite = sign > 0 and d + 1 or d - 1,
                step = sign * ( axis == 1 and 1 or axis == 2 and perSide or perSide * perSide ),
                offset = Vector( dx, dy, dz ) * spacing,
            }

        end
    end
    return dirs

end

-- the spot at u, v on face d of a chunk, u and v along the other two axes, lowest first
-- the same u, v on the opposite face of the chunk past it is the spot across from it
local function faceSpot( body, d, u, v )
    local dir = body.dirs[d]
    local layer = dir.sign > 0 and body.perSide - 1 or 0
    if dir.axis == 1 then return localIndex( body, layer, u, v ) end
    if dir.axis == 2 then return localIndex( body, u, layer, v ) end
    return localIndex( body, u, v, layer )

end

--[[------------------------------------
    Within a chunk
    the cheapest way between spots of one island, building prices its ends' edges with it, a route its first and last stretch
--------------------------------------]]

-- spread's own heap of spots, by dist, cheapest on top, a route's search holds the other one while it spreads
local spreadIndices, spreadKeys, spreadSize = {}, {}, 0

local function spreadPush( index, key )
    spreadSize = spreadSize + 1
    local i = spreadSize
    while i > 1 do
        local parent = math_floor( i / 2 )
        if spreadKeys[parent] <= key then break end
        spreadIndices[i], spreadKeys[i] = spreadIndices[parent], spreadKeys[parent]
        i = parent

    end
    spreadIndices[i], spreadKeys[i] = index, key

end

local function spreadPop()
    local top, topKey = spreadIndices[1], spreadKeys[1]
    local lastIndex, lastKey = spreadIndices[spreadSize], spreadKeys[spreadSize]
    spreadIndices[spreadSize], spreadKeys[spreadSize] = nil, nil
    spreadSize = spreadSize - 1
    if spreadSize == 0 then return top, topKey end

    local i = 1
    while true do
        local child = i * 2
        if child > spreadSize then break end
        if child < spreadSize and spreadKeys[child + 1] < spreadKeys[child] then child = child + 1 end
        if spreadKeys[child] >= lastKey then break end
        spreadIndices[i], spreadKeys[i] = spreadIndices[child], spreadKeys[child]
        i = child

    end
    spreadIndices[i], spreadKeys[i] = lastIndex, lastKey
    return top, topKey

end

-- what a step between spots costing a and b costs, in steps, see spotOk in routes.Register
-- their average, 1 or more each, so never under a plain step, and changeSteps for every unit they differ by, see changeCost there
-- crossing a chunk face is a step too, see expand
local function stepCost( a, b, changeSteps )
    local change = a > b and a - b or b - a
    return ( a + b ) * 0.5 + change * changeSteps

end

-- steps from source to every spot of its island, dist[index], along clear moves only, cheapest first, see stepCost
-- parent[index] is the spot before it, back toward source
local function spread( body, chunk, source, dist, parent )
    table.Empty( dist )
    table.Empty( parent )
    local dirs = body.dirs
    local links = chunk.links
    local changeSteps = body.changeSteps
    local spotCosts = chunk.spotCosts
    dist[source] = 0
    spreadSize = 0
    spreadPush( source, 0 )
    while spreadSize > 0 do
        local index, at = spreadPop()
        local mask = links[index]
        if at > dist[index] or not mask then continue end

        local here = spotCosts[index] or 1
        for d = 1, 6 do
            local dir = dirs[d]
            local other = index + dir.step
            if band( mask, dir.bit ) ~= 0 then
                local steps = at + stepCost( here, spotCosts[other] or 1, changeSteps )
                local was = dist[other]
                if not was or steps < was then
                    dist[other] = steps
                    parent[other] = index
                    spreadPush( other, steps )

                end
            end
        end
    end
end

-- the way along parent between index and its source, as Vectors, only where it turns, and its far end
-- fromSource, it's read source to index, otherwise index to source, either way the spot it starts from is left off
local function pathPoints( body, chunk, parent, index, fromSource )
    local chain = {}
    while index do
        chain[#chain + 1] = index
        index = parent[index]

    end
    if fromSource then
        local count = #chain
        for i = 1, math_floor( count / 2 ) do chain[i], chain[count + 1 - i] = chain[count + 1 - i], chain[i] end

    end

    local points = {}
    for i = 2, #chain do
        if i == #chain or chain[i] - chain[i - 1] ~= chain[i + 1] - chain[i] then points[#points + 1] = spotPos( body, chunk, chain[i] ) end

    end
    return points

end

--[[------------------------------------
    Building
    a chunk is built once every footholds chunk within the body's reach of it has footholds, coarse at least, spotOk reads that far
    it's "full" once the footholds chunks inside its own box are built in full, until then it's "coarse", priced higher, and built over when they are
    an end is where a route comes into or leaves an island, a portal's end has a partner across the face, a stub has none
    a stub faces a chunk that isn't built, a route that can't get there asks for what's past its cheapest ones
    everything here yields, it runs in the builder's coroutine, a little each tick
--------------------------------------]]

local trResult = {}
local moveTrData = {
    start = Vector( 0, 0, 0 ),
    endpos = Vector( 0, 0, 0 ),
    mask = footholds.SolidMask,
    collisiongroup = footholds.SolidGroup,
    output = trResult,
}

-- can a body of hull get straight from a to b, what a body's moveOk is when it doesn't bring its own
-- both ways, displacements only stop a trace coming from the side they face, one way alone joined islands under the terrain to the ones on it
local function hullClear( body, a, b )
    moveTrData.mins = body.hullMins
    moveTrData.maxs = body.hull
    moveTrData.start = a
    moveTrData.endpos = b
    footholds.SolidTrace( moveTrData, util.TraceHull )
    if trResult.Hit or trResult.StartSolid then return false end

    moveTrData.start = b
    moveTrData.endpos = a
    footholds.SolidTrace( moveTrData, util.TraceHull )
    return not trResult.Hit and not trResult.StartSolid

end

local sightTrData = {
    start = Vector( 0, 0, 0 ),
    endpos = Vector( 0, 0, 0 ),
    mask = footholds.SolidMask,
    collisiongroup = footholds.SolidGroup,
    output = trResult,
}

-- nothing solid on the line between a and b, both ways, for the same reason as hullClear
local function inSight( a, b )
    sightTrData.start = a
    sightTrData.endpos = b
    footholds.SolidTrace( sightTrData )
    if trResult.Hit then return false end

    sightTrData.start = b
    sightTrData.endpos = a
    footholds.SolidTrace( sightTrData )
    return not trResult.Hit

end

-- which of the chunk's spots can hold the body, what each costs, into chunk.spotCosts, and the clear moves between them, into chunk.links
-- returns the supported spots, [index] = true
local function scanSpots( body, chunk )
    local supported = {}
    local spotCosts = {}
    chunk.spotCosts = spotCosts
    for index = 1, body.perChunk do
        local pos = spotPos( body, chunk, index )
        -- nearly half of gm_construct_backrooms' spots were outside the map, and scoring one's the slow part
        if not util.IsInWorld( pos ) then continue end

        local ok, cost = body.spotOk( pos )
        if ok then
            supported[index] = true
            -- under 1 and a route's straight line estimate could overshoot, see weights in routes.Register
            if cost and cost > 1 then spotCosts[index] = cost end

        end
        coroutine.yield()

    end

    local dirs = body.dirs
    local perSide = body.perSide
    local links = {}
    chunk.links = links
    for index in pairs( supported ) do
        local lx, ly, lz = localCoords( body, index )
        -- up each axis only, coming back down is the same move
        for d = 1, 5, 2 do
            local dir = dirs[d]
            local along = dir.axis == 1 and lx or dir.axis == 2 and ly or lz
            local other = index + dir.step
            if along + 1 >= perSide or not supported[other] then continue end

            if body.moveOk( spotPos( body, chunk, index ), spotPos( body, chunk, other ) ) then
                links[index] = bor( links[index] or 0, dir.bit )
                links[other] = bor( links[other] or 0, dirs[d + 1].bit )

            end
            coroutine.yield()

        end
    end
    return supported

end

-- spots joined by clear moves, into chunk.island and chunk.islandCount
local function findIslands( body, chunk, supported )
    local dirs = body.dirs
    local island, count = {}, 0
    local links = chunk.links
    for index in pairs( supported ) do
        if island[index] then continue end

        count = count + 1
        island[index] = count
        local stack = { index }
        while #stack > 0 do
            local at = table.remove( stack )
            local mask = links[at]
            if not mask then continue end

            for d = 1, 6 do
                local dir = dirs[d]
                local other = at + dir.step
                if band( mask, dir.bit ) ~= 0 and not island[other] then
                    island[other] = count
                    stack[#stack + 1] = other

                end
            end
        end
    end
    chunk.island, chunk.islandCount = island, count

end

local gatheredFootholds = {}

-- what moving through the chunk costs, from how open it is, see weights in routes.Register
local function chunkMultiplier( body, chunk )
    local weights = body.weights
    local chunkSize = body.chunkSize
    local faceBand = weights.clearFaceBand
    local half, quarter = chunkSize / 2, chunkSize / 4
    local nearFace = {} -- [face] = true once a foothold's within faceBand of it
    local inside = 0
    local centre = Vector( 0, 0, 0 )

    -- an octant a yield, a whole chunk's footholds can be thousands
    for octant = 0, 7 do
        local ox = ( octant % 2 ) * half
        local oy = ( math_floor( octant / 2 ) % 2 ) * half
        local oz = math_floor( octant / 4 ) * half
        centre:SetUnpacked( chunk.minX + ox + quarter, chunk.minY + oy + quarter, chunk.minZ + oz + quarter )
        local count = footholds.Gather( centre, 0, quarter * math.sqrt( 3 ), gatheredFootholds )
        for i = 0, count - 1 do
            local k = i * 6
            local x, y, z = gatheredFootholds[k + 1] - chunk.minX, gatheredFootholds[k + 2] - chunk.minY, gatheredFootholds[k + 3] - chunk.minZ
            -- each octant only counts its own, the spheres overlap
            if x < ox or x >= ox + half or y < oy or y >= oy + half or z < oz or z >= oz + half then continue end

            inside = inside + 1
            if x >= chunkSize - faceBand then nearFace[1] = true end
            if x < faceBand then nearFace[2] = true end
            if y >= chunkSize - faceBand then nearFace[3] = true end
            if y < faceBand then nearFace[4] = true end
            if z >= chunkSize - faceBand then nearFace[5] = true end
            if z < faceBand then nearFace[6] = true end

        end
        coroutine.yield()

    end

    local multiplier = weights.plainMultiplier
    if inside == 0 or 6 - table.Count( nearFace ) >= weights.openFacesNeeded then
        multiplier = weights.openMultiplier

    elseif chunk.islandCount > 1 then
        multiplier = weights.islandsMultiplier

    end
    if chunk.level == "coarse" then multiplier = multiplier * weights.coarseMultiplier end
    return multiplier

end

-- the candidates that get an end, each { u, v, group }, on one face
-- split by group, then into runs that touch along the face, ends go in from each run's middle outward
-- so none is further than portalSpacing spots from an end
local function placeEnds( body, candidates )
    local perSide = body.perSide
    local reach = routesCfg.portalSpacing
    local at = {} -- [group][u * perSide + v] = candidate
    for _, c in ipairs( candidates ) do
        at[c.group] = at[c.group] or {}
        at[c.group][c.u * perSide + c.v] = c

    end

    local seen, chosen = {}, {}
    for _, first in ipairs( candidates ) do
        if seen[first] then continue end

        local run, stack = {}, { first }
        local sameGroup = at[first.group]
        seen[first] = true
        local sumU, sumV = 0, 0
        while #stack > 0 do
            local c = table.remove( stack )
            run[#run + 1] = c
            sumU, sumV = sumU + c.u, sumV + c.v
            for _, step in ipairs( { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } ) do
                local u, v = c.u + step[1], c.v + step[2]
                local other = u >= 0 and u < perSide and v >= 0 and v < perSide and sameGroup[u * perSide + v]
                if other and not seen[other] then
                    seen[other] = true
                    stack[#stack + 1] = other

                end
            end
        end

        local midU, midV = sumU / #run, sumV / #run
        table.sort( run, function( a, b ) return ( a.u - midU ) ^ 2 + ( a.v - midV ) ^ 2 < ( b.u - midU ) ^ 2 + ( b.v - midV ) ^ 2 end )
        local placed = {}
        for _, c in ipairs( run ) do
            local covered = false
            for _, p in ipairs( placed ) do
                if ( c.u - p.u ) ^ 2 + ( c.v - p.v ) ^ 2 <= reach * reach then
                    covered = true
                    break

                end
            end
            if not covered then
                placed[#placed + 1] = c
                chosen[#chosen + 1] = c

            end
        end
    end
    return chosen

end

local function newEnd( body, chunk, island, index, face )
    local dir = body.dirs[face]
    routes.nextEndId = routes.nextEndId + 1
    return {
        id = routes.nextEndId, -- only so the debug draws each edge once
        chunk = chunk,
        island = island,
        index = index,
        face = face,
        pos = spotPos( body, chunk, index ),
        past = chunkKey( chunk.cx + dir.dx, chunk.cy + dir.dy, chunk.cz + dir.dz ), -- the chunk across face
        edges = {}, -- { to, cost, path } each, to the other ends of its island, see islandEdges
        -- partner, the end across the face, and crossing, { partner.pos }, a route's points for stepping over, portals only
    }

end

-- portals across face d, between chunk and other, the built chunk past it
-- returns chunk's ends, then other's, each the other's partner
local function portalsBetween( body, chunk, d, other )
    local opposite = body.dirs[d].opposite
    local perSide, perChunk = body.perSide, body.perChunk
    local crossings = {}
    for u = 0, perSide - 1 do
        for v = 0, perSide - 1 do
            local a, b = faceSpot( body, d, u, v ), faceSpot( body, opposite, u, v )
            local islandA, islandB = chunk.island[a], other.island[b]
            if not islandA or not islandB then continue end

            if body.moveOk( spotPos( body, chunk, a ), spotPos( body, other, b ) ) then
                crossings[#crossings + 1] = { u = u, v = v, group = islandA * perChunk + islandB, a = a, b = b, islandA = islandA, islandB = islandB }

            end
            coroutine.yield()

        end
    end

    local mine, theirs = {}, {}
    for _, c in ipairs( placeEnds( body, crossings ) ) do
        local here = newEnd( body, chunk, c.islandA, c.a, d )
        local there = newEnd( body, other, c.islandB, c.b, opposite )
        here.partner, there.partner = there, here
        here.crossing, there.crossing = { there.pos }, { here.pos }
        mine[#mine + 1] = here
        theirs[#theirs + 1] = there

    end
    return mine, theirs

end

-- stubs on face d, toward a chunk that isn't built, wherever an island could step out
local function stubsOn( body, chunk, d )
    local out = body.dirs[d].offset
    local perSide = body.perSide
    local candidates = {}
    for u = 0, perSide - 1 do
        for v = 0, perSide - 1 do
            local index = faceSpot( body, d, u, v )
            local island = chunk.island[index]
            if not island then continue end

            local from = spotPos( body, chunk, index )
            if body.moveOk( from, from + out ) then
                candidates[#candidates + 1] = { u = u, v = v, group = island, index = index }

            end
            coroutine.yield()

        end
    end

    local stubs = {}
    for _, c in ipairs( placeEnds( body, candidates ) ) do
        stubs[#stubs + 1] = newEnd( body, chunk, c.group, c.index, d )

    end
    return stubs

end

local function allEnds( faceEnds )
    local ends = {}
    for d = 1, 6 do
        for _, e in ipairs( faceEnds[d] ) do ends[#ends + 1] = e end

    end
    return ends

end

local buildDist, buildParent = {}, {}

-- every end's way to each other end of its island, edgesOf[end] = { { to, cost, path }, ... }
-- cost is the length, each step priced by its spots, see spread, chunkCost goes on as a route reads it, so a caller's costs need no rebuild
local function islandEdges( body, chunk, ends )
    local byIsland = {}
    for _, e in ipairs( ends ) do
        local list = byIsland[e.island]
        if not list then
            list = {}
            byIsland[e.island] = list

        end
        list[#list + 1] = e

    end

    local edgesOf = {}
    for _, list in pairs( byIsland ) do
        for _, e in ipairs( list ) do
            local edges = {}
            edgesOf[e] = edges
            if #list < 2 then continue end

            spread( body, chunk, e.index, buildDist, buildParent )
            for _, other in ipairs( list ) do
                if other == e then continue end
                edges[#edges + 1] = { to = other, cost = buildDist[other.index] * body.spacing, path = pathPoints( body, chunk, buildParent, other.index, true ) }

            end
            coroutine.yield()

        end
    end
    return edgesOf

end

-- builds the chunk, and the faces of the built chunks round it that face it
-- nothing goes into the graph until the very end, a route mid build sees the old graph whole
local function buildChunk( body, key, level )
    local cx, cy, cz = chunkCoords( key )
    local size = body.chunkSize
    local chunk = { key = key, cx = cx, cy = cy, cz = cz, minX = cx * size, minY = cy * size, minZ = cz * size, level = level }
    findIslands( body, chunk, scanSpots( body, chunk ) )
    chunk.multiplier = chunkMultiplier( body, chunk )

    chunk.faceEnds = {}
    local neighbours = {} -- { chunk, faceEnds, ends, edgesOf } each, what a built neighbour's getting
    for d = 1, 6 do
        local dir = body.dirs[d]
        local other = body.chunks[chunkKey( cx + dir.dx, cy + dir.dy, cz + dir.dz )]
        if other then
            local mine, theirs = portalsBetween( body, chunk, d, other )
            chunk.faceEnds[d] = mine
            local faces = {}
            for f = 1, 6 do faces[f] = other.faceEnds[f] end
            faces[dir.opposite] = theirs
            neighbours[#neighbours + 1] = { chunk = other, faceEnds = faces }

        else
            chunk.faceEnds[d] = stubsOn( body, chunk, d )

        end
    end

    chunk.ends = allEnds( chunk.faceEnds )
    local edgesOf = islandEdges( body, chunk, chunk.ends )
    for _, n in ipairs( neighbours ) do
        n.ends = allEnds( n.faceEnds )
        n.edgesOf = islandEdges( body, n.chunk, n.ends )

    end

    -- nothing yields from here on
    for _, e in ipairs( chunk.ends ) do e.edges = edgesOf[e] end
    for _, n in ipairs( neighbours ) do
        local other = n.chunk
        other.faceEnds, other.ends = n.faceEnds, n.ends
        for _, e in ipairs( n.ends ) do e.edges = n.edgesOf[e] end

    end
    -- which build this is, a route records the one it read, see routes.ChunkBuiltAt, stamped as it lands, a route mid build used the old one
    chunk.builtAt = CurTime()
    body.chunks[key] = chunk

end

--[[------------------------------------
    Waking
    footholds landing wake the chunks that read them, so the routes bake themselves wherever anyone asked for footholds
    footholds gone build the chunks that read them over, a reset drops every body's graph, see Telling bodies in sv_footholds.lua
--------------------------------------]]

-- "full" when the footholds chunks in the chunk's own box are built in full, and the rest within reach at least coarse
-- "coarse" when they're all at least coarse, nil otherwise
local function neighbourhoodLevel( body, key )
    local cx, cy, cz = chunkCoords( key )
    local size, reach = body.chunkSize, body.reach
    local footholdsSize = footholds.ChunkSize
    local minX, minY, minZ = cx * size, cy * size, cz * size
    local ownX0, ownX1 = span( minX, minX + size, footholdsSize )
    local ownY0, ownY1 = span( minY, minY + size, footholdsSize )
    local ownZ0, ownZ1 = span( minZ, minZ + size, footholdsSize )

    local level = "full"
    local x0, x1 = span( minX - reach, minX + size + reach, footholdsSize )
    local y0, y1 = span( minY - reach, minY + size + reach, footholdsSize )
    local z0, z1 = span( minZ - reach, minZ + size + reach, footholdsSize )
    for fx = x0, x1 do
        for fy = y0, y1 do
            for fz = z0, z1 do
                local built = footholds.ChunkLevel( footholds.ChunkKey( fx, fy, fz ) )
                if not built then return end
                if built == "coarse" and fx >= ownX0 and fx <= ownX1 and fy >= ownY0 and fy <= ownY1 and fz >= ownZ0 and fz <= ownZ1 then level = "coarse" end

            end
        end
    end
    return level

end

-- fn( body, key ) on every chunk of the body that reads footholds in the box, its own box grown by its reach touches it
local function eachChunkReading( body, mins, maxs, fn )
    local size, reach = body.chunkSize, body.reach
    local x0, x1 = span( mins.x - reach, maxs.x + reach, size )
    local y0, y1 = span( mins.y - reach, maxs.y + reach, size )
    local z0, z1 = span( mins.z - reach, maxs.z + reach, size )
    for cx = x0, x1 do
        for cy = y0, y1 do
            for cz = z0, z1 do
                fn( body, chunkKey( cx, cy, cz ) )

            end
        end
    end
end

-- a footholds chunk's box, two new Vectors
local function footholdsBox( footholdsKey )
    local size = footholds.ChunkSize
    local fx, fy, fz = footholds.ChunkCoords( footholdsKey )
    local mins = Vector( fx * size, fy * size, fz * size )
    return mins, mins + Vector( size, size, size )

end

local function queueBuild( body, key )
    if body.queued[key] then return end
    body.queued[key] = true
    routes.queue[#routes.queue + 1] = { name = body.name, key = key }

end

local function isBuilding( body, key )
    local job = routes.building
    return job ~= nil and job.body == body and job.key == key

end

-- queues the chunk if it can be built and isn't, or it's coarse and could be full now
-- one mid build is looked at again once it's done
local function wake( body, key )
    if body.queued[key] or isBuilding( body, key ) then return end

    local level = neighbourhoodLevel( body, key )
    if not level then return end
    local chunk = body.chunks[key]
    if chunk and ( chunk.level == "full" or level == "coarse" ) then return end
    queueBuild( body, key )

end

-- built over, its footholds changed, once they've settled, see settleSeconds
-- the old chunk is read till then, one mid build finishes and is built over after
local function rebuild( body, key )
    if not body.chunks[key] and not isBuilding( body, key ) then return end
    -- the timing report's churn, footholds changing under what's built, a prop moved, a wall broke
    if timing.On then timing.Work( "routes rebuilt", 1 ) end
    body.settling[key] = CurTime() + routesCfg.settleSeconds

end

-- queues every chunk that's settled
local function queueSettled()
    local now = CurTime()
    for _, body in pairs( routes.bodies ) do
        for key, readyAt in pairs( body.settling ) do
            if now < readyAt then continue end
            body.settling[key] = nil
            queueBuild( body, key )

        end
    end
end

-- every chunk that could be built now, for a body that's new, or a graph that was dropped
-- a chunk can only build once footholds within its reach are, so only the chunks reading built ones need asking
local function wakeAll( body )
    local seen = {}
    local function wakeOnce( _, key )
        if seen[key] then return end
        seen[key] = true
        wake( body, key )

    end
    for footholdsKey, built in pairs( footholds.coarse ) do
        if built ~= true then continue end
        local mins, maxs = footholdsBox( footholdsKey )
        eachChunkReading( body, mins, maxs, wakeOnce )

    end
end

-- coarse footholds for everything the chunk reads, the body builds it when they land
local function requestAround( body, key )
    local cx, cy, cz = chunkCoords( key )
    local size, reach = body.chunkSize, body.reach
    local footholdsSize = footholds.ChunkSize
    local x0, x1 = span( cx * size - reach, ( cx + 1 ) * size + reach, footholdsSize )
    local y0, y1 = span( cy * size - reach, ( cy + 1 ) * size + reach, footholdsSize )
    local z0, z1 = span( cz * size - reach, ( cz + 1 ) * size + reach, footholdsSize )
    for fx = x0, x1 do
        for fy = y0, y1 do
            for fz = z0, z1 do
                footholds.RequestChunk( footholds.ChunkKey( fx, fy, fz ), false )

            end
        end
    end
    -- they may all be in already, nothing would wake it then
    wake( body, key )

end

-- the next chunk to build, skipping any whose footholds went since it was queued
local function nextJob()
    while #routes.queue > 0 do
        local entry = table.remove( routes.queue, 1 )
        local body = routes.bodies[entry.name]
        body.queued[entry.key] = nil
        local level = neighbourhoodLevel( body, entry.key )
        if level then
            return { body = body, key = entry.key, level = level, thread = coroutine.create( buildChunk ) }

        end
    end
end

local function finishJob( job )
    if timing.On then timing.Work( "routes build", 1 ) end -- chunks finished, the report's us/work is a chunk's cost
    routes.building = nil
    -- its footholds could have gone full while it built coarse
    wake( job.body, job.key )

end

local buildTick = timing.Wrap( "routes build", function()
    queueSettled()
    -- one it's started is finished, the footholds under it could be thinned after
    local wanted = footholds.Wanted()
    if not routes.building and ( not wanted or #routes.queue == 0 ) then return end

    local giveUpAt = SysTime() + routesCfg.buildSecondsPerTick * thinking.BuildShare()
    while SysTime() < giveUpAt do
        local job = routes.building
        if not job then
            job = wanted and nextJob()
            if not job then return end
            routes.building = job

        end

        local ok, err = coroutine.resume( job.thread, job.body, job.key, job.level )
        if not ok then
            ErrorNoHaltWithStack( "bigvehicle routes, chunk build failed: " .. tostring( err ) )
            routes.building = nil -- not again, it'd only fail again

        elseif coroutine.status( job.thread ) == "dead" then
            finishJob( job )

        end
    end
end )
hook.Add( "Tick", "terminator_bigvehicle_buildroutes", buildTick )
-- still queued when the report's printed, draining or not
timing.CountOut( "route chunks queued", function() return #routes.queue end )
-- every body's, a search that doesn't reach its goal opens every node it can reach, see routes.Route
timing.CountOut( "route chunks built", function()
    local count = 0
    for _, body in pairs( routes.bodies ) do count = count + table.Count( body.chunks ) end
    return count

end )

-- a full build is where a body really is, the chunks reading it ask for the rest of what they read, coarse
-- a body only asks for footholds about its reach out, a chunk reads its box plus reach, so on their own they never all landed
-- only full builds ask, coarse ones landing never ask for more, or it'd spread over the whole map
hook.Add( "terminator_bigvehicle_footholds_built", "terminator_bigvehicle_routes", function( footholdsKey, full )
    local mins, maxs = footholdsBox( footholdsKey )
    for _, body in pairs( routes.bodies ) do
        eachChunkReading( body, mins, maxs, full and requestAround or wake )

    end
end )

-- runs mid Gather, the builder's own included, so it only queues
hook.Add( "terminator_bigvehicle_footholds_changed", "terminator_bigvehicle_routes", function( mins, maxs )
    for _, body in pairs( routes.bodies ) do
        eachChunkReading( body, mins, maxs, rebuild )

    end
end )

-- the body's graph, gone, nothing of it built, queued or settling
local function forgetBody( body )
    if routes.building and routes.building.body == body then routes.building = nil end
    for i = #routes.queue, 1, -1 do
        if routes.queue[i].name == body.name then table.remove( routes.queue, i ) end

    end
    table.Empty( body.chunks )
    table.Empty( body.queued )
    table.Empty( body.settling )

end

-- every body's graph, gone, built again wherever its footholds already are
local function forgetAll()
    for _, body in pairs( routes.bodies ) do
        forgetBody( body )
        wakeAll( body )

    end
end

hook.Add( "terminator_bigvehicle_footholds_reset", "terminator_bigvehicle_routes", forgetAll )

--[[------------------------------------
    Bodies
--------------------------------------]]

-- how a body prices its chunks, when it doesn't say
-- every multiplier has to stay 1 or more, a route's estimate is the straight line, it's only a safe guess while nothing costs less than its length
local defaultWeights = {
    openMultiplier = 1.0, -- a chunk with openFacesNeeded clear faces or more, or no footholds at all, open air's preferred, lightly
    openFacesNeeded = 5,
    plainMultiplier = 1.1,
    islandsMultiplier = 1.22, -- a chunk split into more than one island, walls and gaps to find a way round
    coarseMultiplier = 1.3, -- on top, while a chunk's read from coarse footholds, it could be worse than it looks
    clearFaceBand = 105, -- a chunk's face is clear when none of the chunk's footholds are this close to it
}
local multiplierNames = { "openMultiplier", "plainMultiplier", "islandsMultiplier", "coarseMultiplier" }

local defaultChunkCells = 30 -- 1050 units, the size footholds chunks are
local defaultSpotCells = 3 -- 105 units

-- every spot offset within radius, nearest first, { dx, dy, dz, lengthSqr } each, in spots
local function attachOffsets( radius, spacing )
    local reach = radius / spacing
    local most = math.ceil( reach )
    local offsets = {}
    for dx = -most, most do
        for dy = -most, most do
            for dz = -most, most do
                local lengthSqr = dx * dx + dy * dy + dz * dz
                if lengthSqr <= reach * reach then offsets[#offsets + 1] = { dx, dy, dz, lengthSqr } end

            end
        end
    end
    table.sort( offsets, function( a, b ) return a[4] < b[4] end )
    return offsets

end

--[[---
    routes.Register
    @desc Adds a body the routes are baked for. Its chunks build round every footholds already built, and wherever more land.
        Registered again, on autorefresh, the chunks it has are kept, terminator_bigvehicle_rebuildroutes builds them over.
        A new chunkCells or spotCells drops them, they're built again at the new size.
    @param name string
    @param def table
        spotOk, function( pos ), whether the body could be held at a spot, from whatever footholds are built, coarse included.
            It's asked about every spot of a chunk that's in the map, and may only read footholds within reach, the chunk only waits for those.
            It can return a cost too, how much more a step there costs, 1 or more, eg a wall it climbs slowly, under 1 counts as 1.
        changeCost, number, optional, units a step costs on top for every unit its two spots' costs differ by, a body that slows changing surface.
            Without it, climbing anything was only ever its length, and routes went up over a building and back down to save a little wall. Defaults to 0.
        reach, number, the furthest a foothold can be and still change spotOk.
        attachRadius, number, how far from a route's start and goal to look for a spot the body can be held at.
        hull, Vector, half the body's size moving between spots, the move trace is -hull to hull. Only read by the default moveOk.
        moveOk, function( a, b ), optional, whether the body can get straight from spot a to spot b, asked both ways round.
            Defaults to a hull trace each way, a displacement only stops a trace from the side it faces.
        chunkCells, number, optional, how big its chunks are, in footholds lattice cells, see footholds.Cell. Defaults to 30, 1050 units.
            Smaller chunks build sooner and wait on less, a long route crosses more of them.
        spotCells, number, optional, how far apart its spots are, in lattice cells, has to divide chunkCells. Defaults to 3.
        weights, table, optional, how it prices its chunks, any it leaves out are defaultWeights', every multiplier 1 or more.
        note, function( key ), optional, a string of its own about a chunk, for terminator_bigvehicle_debug_routes.
---]]
function routes.Register( name, def )
    local cell = footholds.Cell
    local chunkCells = def.chunkCells or defaultChunkCells
    local spotCells = def.spotCells or defaultSpotCells
    assert( chunkCells % spotCells == 0, "bigvehicle routes, " .. name .. "'s spotCells has to divide its chunkCells" )
    assert( def.moveOk or def.hull, "bigvehicle routes, " .. name .. " needs a hull, or its own moveOk" )

    local weights = {}
    for key, value in pairs( defaultWeights ) do weights[key] = value end
    for key, value in pairs( def.weights or {} ) do weights[key] = value end
    for _, key in ipairs( multiplierNames ) do
        assert( weights[key] >= 1, "bigvehicle routes, " .. name .. "'s " .. key .. " has to be 1 or more, the straight line estimate needs it" )

    end

    local body = routes.bodies[name] or { chunks = {}, queued = {}, settling = {} }
    body.name = name
    -- laid out anew, its chunks can't be read at the new size, they go and are built again
    if body.chunkCells and ( body.chunkCells ~= chunkCells or body.spotCells ~= spotCells ) then forgetBody( body ) end

    local spacing = cell * spotCells
    local perSide = chunkCells / spotCells
    body.chunkCells, body.spotCells = chunkCells, spotCells
    body.chunkSize = cell * chunkCells
    body.spacing = spacing
    body.changeSteps = ( def.changeCost or 0 ) / spacing -- see stepCost
    body.perSide = perSide -- spots along a chunk's edge
    body.perLayer = perSide * perSide
    body.perChunk = perSide * perSide * perSide
    body.dirs = makeDirs( perSide, spacing )

    body.spotOk = def.spotOk
    body.hull = def.hull
    body.hullMins = def.hull and -def.hull
    body.moveOk = def.moveOk or function( a, b ) return hullClear( body, a, b ) end
    body.reach = def.reach
    body.weights = weights
    body.note = def.note
    body.attachOffsets = attachOffsets( def.attachRadius, spacing )
    routes.bodies[name] = body
    wakeAll( body )

end

--[[------------------------------------
    Routes
    A* over ends, the estimate's the straight line, every move costs its length at least, see weights in routes.Register
    the start and goal spots are stand ins, joined to the ends of their own islands
--------------------------------------]]

-- the nearest spot to pos within the body's attachRadius that's on an island of a built chunk, and that pos can see
-- seeing it keeps someone standing on terrain off the pockets under it, a spot below the ground can be nearer than any above it
-- returns that chunk and the spot's index in it, nothing when there's none
local function attach( body, pos )
    local spacing, perSide = body.spacing, body.perSide
    local ix, iy, iz = math_floor( pos.x / spacing + 0.5 ), math_floor( pos.y / spacing + 0.5 ), math_floor( pos.z / spacing + 0.5 )
    for _, offset in ipairs( body.attachOffsets ) do
        local sx, sy, sz = ix + offset[1], iy + offset[2], iz + offset[3]
        local cx, cy, cz = math_floor( sx / perSide ), math_floor( sy / perSide ), math_floor( sz / perSide )
        local chunk = body.chunks[chunkKey( cx, cy, cz )]
        if chunk then
            local index = localIndex( body, sx - cx * perSide, sy - cy * perSide, sz - cz * perSide )
            if chunk.island[index] and inSight( pos, spotPos( body, chunk, index ) ) then return chunk, index end

        end
    end
end

-- one search's state, Route's and Flood's alike
-- a search in a coroutine yields as it goes, so several can be part way at once, each has its own
-- pooled, its tables emptied and kept, a table per node would be garbage every route
-- one dropped part way, its coroutine killed, is never handed back, the collector has it
local searchPool = {}

local function newSearch()
    return {
        heapNodes = {}, -- a binary heap of nodes, by heapKeys, cheapest on top
        heapKeys = {},
        heapSize = 0,
        startNode = {}, -- stand ins for the start and goal spots
        goalNode = {},
        startDist = {},
        startParent = {},
        goalDist = {},
        goalParent = {},
        gScore = {},
        closed = {},
        cameFrom = {}, -- [node] = the node it was reached from
        cameBy = {}, -- [node] = the path of that move, see relax
        goalPos = nil, -- what the estimate's toward, see beginSearch
    }
end

local function takeSearch()
    local search = table.remove( searchPool )
    if search then return search end
    return newSearch()

end

local function giveBack( search )
    table.Empty( search.heapNodes )
    table.Empty( search.heapKeys )
    search.heapSize = 0
    table.Empty( search.startDist )
    table.Empty( search.startParent )
    table.Empty( search.goalDist )
    table.Empty( search.goalParent )
    table.Empty( search.gScore )
    table.Empty( search.closed )
    table.Empty( search.cameFrom )
    table.Empty( search.cameBy )
    search.goalPos = nil
    search.goalNode.pos = nil
    searchPool[#searchPool + 1] = search

end

local function heapPush( search, node, key )
    local heapNodes, heapKeys = search.heapNodes, search.heapKeys
    local i = search.heapSize + 1
    search.heapSize = i
    while i > 1 do
        local parent = math_floor( i / 2 )
        if heapKeys[parent] <= key then break end
        heapNodes[i], heapKeys[i] = heapNodes[parent], heapKeys[parent]
        i = parent

    end
    heapNodes[i], heapKeys[i] = node, key

end

local function heapPop( search )
    local heapSize = search.heapSize
    if heapSize == 0 then return end

    local heapNodes, heapKeys = search.heapNodes, search.heapKeys
    local top = heapNodes[1]
    local lastNode, lastKey = heapNodes[heapSize], heapKeys[heapSize]
    heapNodes[heapSize] = nil
    heapSize = heapSize - 1
    search.heapSize = heapSize
    if heapSize == 0 then return top end

    local i = 1
    while true do
        local child = i * 2
        if child > heapSize then break end
        if child < heapSize and heapKeys[child + 1] < heapKeys[child] then child = child + 1 end
        if heapKeys[child] >= lastKey then break end
        heapNodes[i], heapKeys[i] = heapNodes[child], heapKeys[child]
        i = child

    end
    heapNodes[i], heapKeys[i] = lastNode, lastKey
    return top

end

-- path, a route's points for the move, or "start", "goal" or "direct", worked out only for the route that's kept
local function relax( search, node, g, previous, path )
    if search.closed[node] then return end
    local gScore = search.gScore
    local known = gScore[node]
    if known and known <= g then return end

    gScore[node] = g
    search.cameFrom[node], search.cameBy[node] = previous, path
    local goalPos = search.goalPos
    heapPush( search, node, goalPos and g + node.pos:Distance( goalPos ) or g )

end

local function noRoute( status )
    return { status = status, points = {}, cost = 0, segKeys = {}, versions = {} }

end

-- what a unit of moving through chunk costs, its multiplier, times 1 + what the caller's costs add there, see routes.Route
-- never under 1, see weights in routes.Register
local function chunkCost( chunk, costs )
    local extra = costs and costs[chunk.key]
    if not extra then return chunk.multiplier end
    return chunk.multiplier * ( 1 + extra )

end

-- a search from the spot from attaches to, the ends of that spot's island relaxed
-- goal, Vector, what the estimate's toward, nil for a Flood, it spreads out cheapest first
-- returns the search, its startChunk and startIndex set, or, when there's nowhere to start, nil and the result to hand back
local function beginSearch( body, from, costs, goal )
    footholds.askedAt = CurTime() -- a debug route has no body asking, it bakes too
    local startChunk, startIndex = attach( body, from )
    if not startChunk then
        local key = chunkKey( chunkAt( body, from ) )
        if body.chunks[key] then return nil, noRoute( "none" ) end
        requestAround( body, key )
        return nil, noRoute( "pending" )

    end

    local search = takeSearch()
    search.body, search.from = body, from
    search.startChunk, search.startIndex = startChunk, startIndex
    search.goalPos = goal
    -- spread never yields, its heap's every spread's own, see Within a chunk
    spread( body, startChunk, startIndex, search.startDist, search.startParent )

    local startDist = search.startDist
    local startIsland = startChunk.island[startIndex]
    local perStep = body.spacing * chunkCost( startChunk, costs )
    for _, e in ipairs( startChunk.ends ) do
        if e.island == startIsland then relax( search, e, startDist[e.index] * perStep, search.startNode, "start" ) end

    end
    return search

end

-- on from node, to the other ends of its island, and across its portal
local function expand( search, node, g, costs )
    local body = search.body
    local cost = chunkCost( node.chunk, costs )
    for _, edge in ipairs( node.edges ) do relax( search, edge.to, g + edge.cost * cost, node, edge.path ) end
    local partner = node.partner
    if partner then
        local crossing = stepCost( node.chunk.spotCosts[node.index] or 1, partner.chunk.spotCosts[partner.index] or 1, body.changeSteps )
        relax( search, partner, g + crossing * body.spacing, node, node.crossing )

    end

end

-- the points from the start to target, each a new Vector, [i] = the key of the chunk walked through to reach points[i]
-- and [key] = that chunk's builtAt as the search read it, see routes.ChunkBuiltAt
local function routePoints( search, target )
    local body = search.body
    local moves = {}
    local node = target
    local startNode, cameFrom, cameBy = search.startNode, search.cameFrom, search.cameBy
    while node ~= startNode do
        local previous = cameFrom[node]
        moves[#moves + 1] = { reached = node, previous = previous, path = cameBy[node] }
        node = previous

    end

    local startChunk = search.startChunk
    local points = { Vector( search.from ), spotPos( body, startChunk, search.startIndex ) }
    local segKeys = { startChunk.key, startChunk.key }
    local versions = { [startChunk.key] = startChunk.builtAt }
    for i = #moves, 1, -1 do
        local move = moves[i]
        local path = move.path
        if path == "start" then
            path = pathPoints( body, startChunk, search.startParent, move.reached.index, true )

        elseif path == "goal" then
            path = pathPoints( body, search.goalChunk, search.goalParent, move.previous.index, false )

        elseif path == "direct" then
            path = pathPoints( body, startChunk, search.startParent, search.goalIndex, true )

        end
        -- the goal's a stand in with no chunk, its path is in the goal's chunk, or the start's for a direct one
        local walked = move.reached.chunk or ( move.path == "direct" and startChunk or search.goalChunk )
        versions[walked.key] = walked.builtAt
        for _, point in ipairs( path ) do
            points[#points + 1] = Vector( point )
            segKeys[#points] = walked.key

        end
    end
    if target == search.goalNode then
        points[#points + 1] = Vector( search.to )
        segKeys[#points] = segKeys[#points - 1]

    end
    return points, segKeys, versions

end

-- asks for what's past the first few dead ends, returns { [chunkKey] = true }, what it asked for
local function expandStubs( body, stubs )
    local asked, count = {}, 0
    for _, stub in ipairs( stubs ) do
        if count >= routesCfg.expandPerRoute then break end
        if asked[stub.past] then continue end

        asked[stub.past] = true
        count = count + 1
        requestAround( body, stub.past )

    end
    return asked

end

-- the cheapest dead end that's nearer goalPos than from is goes first, so it's where a partial route walks, none is, they're left as they were
-- the cheapest of all could be the other way entirely, off a tall roof, climbing down toward the goal looked dearer than walking away over the roofs
local function towardFirst( stubs, from, goalPos )
    local nearer = from:DistToSqr( goalPos )
    for i, stub in ipairs( stubs ) do
        if stub.pos:DistToSqr( goalPos ) >= nearer then continue end
        table.insert( stubs, 1, table.remove( stubs, i ) )
        return

    end
end

local function bodyNamed( name )
    local body = routes.bodies[name]
    assert( body, "bigvehicle routes, no body registered as " .. tostring( name ) )
    return body

end

-- in a coroutine, every searchPauseEvery nodes opened, a yield, every searchYieldEvery, a PATHING one, every bot's pathing shares one budget, see AiCore.ThinkThreads
-- outside one, a console command's, it runs straight through
-- the graph can change while it's yielded, what it read stays whole, the old chunk's ends still join up, a route's versions says it's stale
-- the results are looked up here, autorun/server/terminator_aicore.lua loads after this file
-- returns false when it yielded and stillWanted, nil for always, says it's no longer wanted, the terminator's term_cancelPathGen
local function carryOn( opened, yields, stillWanted )
    if not yields then return true end
    if opened % routesCfg.searchYieldEvery == 0 then
        timing.Yield( terminator_Extras.BOT_COROUTINE_RESULTS.PATHING )

    elseif opened % routesCfg.searchPauseEvery == 0 then
        timing.Yield()

    else
        return true

    end
    return not stillWanted or stillWanted()

end

--[[---
    routes.Route
    @desc The cheapest way the body can get from one place to another, over what's built of its graph so far.
        Ask again as it goes, it bakes further each time it can't get there.
        In a coroutine it yields as it goes, see carryOn, outside one it runs straight through.
    @param name string, the body's, see Register
    @param from Vector
    @param to Vector
    @param costs table or nil, your own, [chunkKey] = extra, moving through that chunk costs 1 + extra times more
        every extra 0 or more, the estimate needs it. Your own, so one body's lessons never reroute another.
    @param stillWanted function or nil, asked after every yield, false and it stops, "cancelled"
    @return table, { status, points, cost, segKeys, versions, asked }
        status, "found", all the way to a spot near to.
            "partial", to the end of what's built that looks cheapest, of those nearer to if there's any, it's asked for what's past there.
            "pending", nothing's built where it starts, it's asked for that.
            "none", it can't get anywhere from there, or can't start at all.
            "cancelled", stillWanted said no part way.
        points, Vectors from from to to, or to where a partial route stops, the turns only, empty when there's no route.
        cost, of the points, 0 when there are none.
        segKeys, [i] = the key of the chunk walked through to reach points[i], for a costs table, see routes.ChunkKeyAt.
        versions, [key] = each of those chunks' routes.ChunkBuiltAt as the search read it, a different one now, the route's out of date there.
        asked, partial only, { [key] = true }, the chunks it asked for, once they're built asking again gets further.
---]]
function routes.Route( name, from, to, costs, stillWanted )
    local body = bodyNamed( name )
    local yields = coroutine.running() ~= nil

    local goalChunk, goalIndex = attach( body, to )
    local goalIsland = goalChunk and goalChunk.island[goalIndex]
    local goalPos = goalChunk and spotPos( body, goalChunk, goalIndex ) or to

    local search, failed = beginSearch( body, from, costs, goalPos )
    if not search then return failed end
    search.to, search.goalChunk, search.goalIndex = to, goalChunk, goalIndex
    local goalNode = search.goalNode
    goalNode.pos = goalPos

    local spacing = body.spacing
    local startChunk, startIndex = search.startChunk, search.startIndex
    local goalDist = search.goalDist
    if goalChunk then spread( body, goalChunk, goalIndex, goalDist, search.goalParent ) end
    if goalChunk == startChunk and goalIsland == startChunk.island[startIndex] then
        relax( search, goalNode, search.startDist[goalIndex] * spacing * chunkCost( startChunk, costs ), search.startNode, "direct" )

    end

    local found = false
    local stubs = {} -- in the order they're reached, so cheapest first
    local opened = 0 -- for the timing report, its us/work is a node's cost, and work per call how far each search spread
    local closed, gScore = search.closed, search.gScore
    while true do
        local node = heapPop( search )
        if not node then break end
        if node == goalNode then
            found = true
            break

        end
        if closed[node] then continue end

        closed[node] = true
        opened = opened + 1
        local g = gScore[node]
        if not node.partner then stubs[#stubs + 1] = node end

        expand( search, node, g, costs )
        local chunk = node.chunk
        if chunk == goalChunk and node.island == goalIsland then
            relax( search, goalNode, g + goalDist[node.index] * spacing * chunkCost( chunk, costs ), node, "goal" )

        end
        if not carryOn( opened, yields, stillWanted ) then
            giveBack( search )
            return noRoute( "cancelled" )

        end
    end

    if timing.On then timing.Work( "routes.Route", opened ) end
    local result
    if found then
        local points, segKeys, versions = routePoints( search, goalNode )
        result = { status = "found", points = points, cost = gScore[goalNode], segKeys = segKeys, versions = versions }

    else
        towardFirst( stubs, from, goalPos )
        local asked = expandStubs( body, stubs )
        local best = stubs[1]
        if best then
            local points, segKeys, versions = routePoints( search, best )
            result = { status = "partial", points = points, cost = gScore[best], segKeys = segKeys, versions = versions, asked = asked }

        else
            result = noRoute( "none" )

        end
    end
    giveBack( search )
    return result

end
routes.Route = timing.Wrap( "routes.Route", routes.Route )

--[[---
    routes.Flood
    @desc The best place the body can get to within args.most, by args.score, over what's built of its graph so far.
        It spreads out cheapest first and scores every end it reaches, where routes come into or leave an island, every chunk face it can cross.
        For picking where to go, wandering, searching, the terminator's findValidNavResult.
        It never asks for more to be built, a route toward a frontier end does, see routes.Route.
        In a coroutine it yields as it goes, as routes.Route does.
    @param name string, the body's, see Register
    @param args table
        from, Vector, where it starts.
        most, number, the furthest it looks, in route cost, a route costs at least its length.
        score, function( info ), bigger is better, nil to pass the place by. info is one table refilled for each end, copy what you keep:
            pos, Vector, the end's own, don't change it.
            cost, number, of getting there.
            chunkKey, number, the chunk it's in, see routes.ChunkKeyAt.
            frontier, bool, it faces a chunk that isn't built, nobody's looked past it yet.
            multiplier, number, what moving through its chunk costs, open ground is lowest, see weights in routes.Register.
        costs, table, optional, your own extra cost per chunk, as routes.Route's.
        stillWanted, function, optional, as routes.Route's.
    @return table, { status, pos, points, cost, segKeys, versions }, as routes.Route's, pos the place picked
        status, "found", "pending" when nothing's built where it starts, "none" when nothing reached scored, "cancelled".
---]]
function routes.Flood( name, args )
    local body = bodyNamed( name )
    local costs = args.costs
    local yields = coroutine.running() ~= nil

    local search, failed = beginSearch( body, args.from, costs, nil )
    if not search then return failed end

    local most, score = args.most, args.score
    local info = {}
    local best, bestScore
    local opened = 0
    local closed, gScore = search.closed, search.gScore
    while true do
        local node = heapPop( search )
        if not node then break end
        if closed[node] then continue end

        local g = gScore[node]
        -- with no estimate the heap is in cost order, everything left costs more
        if g > most then break end
        closed[node] = true
        opened = opened + 1

        local chunk = node.chunk
        info.pos = node.pos
        info.cost = g
        info.chunkKey = chunk.key
        info.frontier = not node.partner
        info.multiplier = chunk.multiplier
        local scored = score( info )
        if scored and ( not bestScore or scored > bestScore ) then best, bestScore = node, scored end

        expand( search, node, g, costs )
        if not carryOn( opened, yields, args.stillWanted ) then
            giveBack( search )
            return noRoute( "cancelled" )

        end
    end

    local result
    if best then
        local points, segKeys, versions = routePoints( search, best )
        result = { status = "found", pos = Vector( best.pos ), points = points, cost = gScore[best], segKeys = segKeys, versions = versions }

    else
        result = noRoute( "none" )

    end
    giveBack( search )
    return result

end
routes.Flood = timing.Wrap( "routes.Flood", routes.Flood )

--[[---
    routes.ChunkKeyAt
    @desc The key of the body's chunk pos is in, for a costs table. A route's segKeys are these.
    @param name string, the body's, see Register
    @param pos Vector
    @return number
---]]
function routes.ChunkKeyAt( name, pos )
    return chunkKey( chunkAt( bodyNamed( name ), pos ) )

end

--[[---
    routes.ChunkBuiltAt
    @desc When the body's chunk was last built, nil once it's gone. Not what a route's versions says it read, the route's out of date there.
    @param name string, the body's, see Register
    @param key number, a route's segKeys are these, see routes.ChunkKeyAt
    @return number or nil, CurTime
---]]
function routes.ChunkBuiltAt( name, key )
    local chunk = bodyNamed( name ).chunks[key]
    return chunk and chunk.builtAt

end

--[[---
    routes.ChunkBounds
    @desc The corners of the body's chunk, built or not.
    @param name string, the body's, see Register
    @param key number, a route's segKeys are these, see routes.ChunkKeyAt
    @return Vector, Vector, mins and maxs
---]]
function routes.ChunkBounds( name, key )
    local size = bodyNamed( name ).chunkSize
    local cx, cy, cz = chunkCoords( key )
    local mins = Vector( cx * size, cy * size, cz * size )
    return mins, mins + Vector( size, size, size )

end

-- the least any spot in the chunk costs, huge without any, see spotOk in routes.Register, kept on the chunk, a rebuild's a new one
-- spotCosts leaves out every spot costing 1, flat floor, so it goes by island, that's got them all
local function cheapestSpot( chunk )
    local cheapest = chunk.cheapestSpot
    if cheapest then return cheapest end
    cheapest = math.huge
    local spotCosts = chunk.spotCosts
    for index in pairs( chunk.island ) do cheapest = math.min( cheapest, spotCosts[index] or 1 ) end
    chunk.cheapestSpot = cheapest
    return cheapest

end

--[[---
    routes.ChunksDownTo
    @desc How many chunks down from this one the nearest with a spot costing no more than cost is, 0 this one's got one. Lookups only, it never traces.
        For a body to price how far it'd fall, its floor's its cheapest spots.
    @param name string, the body's, see Register
    @param key number, the chunk's, see routes.ChunkKeyAt
    @param cost number
    @param most number, how many down it looks, most when there's none by then
    @return number or nil, nil when it met one that isn't built first
---]]
function routes.ChunksDownTo( name, key, cost, most )
    local chunks = bodyNamed( name ).chunks
    local cx, cy, cz = chunkCoords( key )
    for down = 0, most do
        local chunk = chunks[chunkKey( cx, cy, cz - down )]
        if not chunk then return end
        if cheapestSpot( chunk ) <= cost then return down end

    end
    return most

end

--[[---
    routes.MoveOk
    @desc Whether the body can get straight from a to b, its own moveOk, or its hull traced both ways.
    @param name string, the body's, see Register
    @param a Vector
    @param b Vector
    @return bool
---]]
function routes.MoveOk( name, a, b )
    return bodyNamed( name ).moveOk( a, b ) == true

end

--[[---
    routes.InSight
    @desc Whether nothing solid's on the line between a and b, traced both ways, the check that ties a place to its spot, see attach.
    @param a Vector
    @param b Vector
    @return bool
---]]
function routes.InSight( a, b )
    return inSight( a, b )

end

--[[------------------------------------
    Debugging
--------------------------------------]]

-- every built chunk near you is a box, each face tinted by what it does
--   green, portals cross it, orange, its islands reach it but the chunk past isn't built yet
--   red, the chunk past is built and nothing crosses, untinted, no island reaches it
-- edges are straight lines from end to end, green at the straight line's cost, red at twice it, or worse
-- the chunk you're looking at gets the words, what it costs, its level and islands, and each edge's cost
-- at 2, that chunk's spots too, a colour per island, and its edges as the paths they really take

local outlineColor = Color( 255, 255, 255, 60 )
local faceColors = {
    portals = Color( 0, 255, 0, 25 ),
    frontier = Color( 255, 140, 0, 25 ),
    closed = Color( 255, 0, 0, 25 ),
}
local endColor = Color( 255, 255, 255 )
local routeColors = { found = Color( 0, 255, 0 ), partial = Color( 255, 220, 0 ) }
local noRouteColor = Color( 255, 0, 0 )

local drawRange = 3000
local drawSeconds = 1.05 -- a hair past the second between draws, so nothing flickers
-- each face is drawn as a thin slab this far inside its chunk, so the two chunks sharing a face don't draw over each other
local faceInset = 12
local faceThickness = 2

local function centreOf( body, chunk )
    local half = body.chunkSize / 2
    return Vector( chunk.minX + half, chunk.minY + half, chunk.minZ + half )

end

-- what face d does, a faceColors key, nil when no island reaches it
local function faceKind( body, chunk, d )
    local ends = chunk.faceEnds[d]
    if not ends or not ends[1] then return end
    if ends[1].partner then return "portals" end

    local dir = body.dirs[d]
    if body.chunks[chunkKey( chunk.cx + dir.dx, chunk.cy + dir.dy, chunk.cz + dir.dz )] then return "closed" end
    return "frontier"

end

local function drawBox( body, chunk )
    local lo = Vector( chunk.minX, chunk.minY, chunk.minZ )
    local size = body.chunkSize
    for axis = 1, 3 do
        -- the four edges along this axis
        for corner = 0, 3 do
            local a = Vector( lo )
            local u, v = axis % 3 + 1, ( axis + 1 ) % 3 + 1
            a[u] = a[u] + ( corner % 2 ) * size
            a[v] = a[v] + math.floor( corner / 2 ) * size
            local b = Vector( a )
            b[axis] = b[axis] + size
            debugoverlay.Line( a, b, drawSeconds, outlineColor, true )

        end
    end
end

local function drawFaces( body, chunk )
    local half = body.chunkSize / 2
    local centre = centreOf( body, chunk )
    for d = 1, 6 do
        local kind = faceKind( body, chunk, d )
        if not kind then continue end

        local dir = body.dirs[d]
        local mins, maxs = Vector( -half, -half, -half ), Vector( half, half, half )
        local out = half - faceInset
        if dir.sign > 0 then
            mins[dir.axis], maxs[dir.axis] = out - faceThickness, out
        else
            mins[dir.axis], maxs[dir.axis] = -out, -out + faceThickness
        end
        debugoverlay.Box( centre, mins, maxs, drawSeconds, faceColors[kind] )

    end
end

-- cheap to dear, by what an edge costs against the straight line between its ends
local function edgeColor( cost, from, to )
    local straight = math.max( from:Distance( to ), 1 )
    local dear = math.Clamp( cost / straight - 1, 0, 1 )
    return Color( 255 * dear, 255 * ( 1 - dear ), 0 )

end

-- looked at, its edges are labelled, detailed, they're drawn along the paths they really take
local function drawEdges( chunk, looked, detailed )
    local cost = chunk.multiplier
    for _, e in ipairs( chunk.ends ) do
        debugoverlay.Cross( e.pos, 6, drawSeconds, endColor, true )

        for _, edge in ipairs( e.edges ) do
            -- each way costs the same, drawn once
            if e.id > edge.to.id then continue end

            local total = edge.cost * cost
            local color = edgeColor( total, e.pos, edge.to.pos )
            if detailed then
                local last = e.pos
                for _, point in ipairs( edge.path ) do
                    debugoverlay.Line( last, point, drawSeconds, color, true )
                    last = point

                end
            else
                debugoverlay.Line( e.pos, edge.to.pos, drawSeconds, color, true )

            end
            if looked then debugoverlay.Text( ( e.pos + edge.to.pos ) * 0.5, string.format( "%d", total ), drawSeconds, false ) end

        end
    end
end

local function drawSpots( body, chunk )
    for index, island in pairs( chunk.island ) do
        debugoverlay.Cross( spotPos( body, chunk, index ), 4, drawSeconds, HSVToColor( ( island * 67 ) % 360, 1, 1 ), true )

    end
end

-- the built chunk you're looking at, or the one you're in, nil when neither's built
local function lookedAt( body, ply )
    local seen = body.chunks[chunkKey( chunkAt( body, ply:GetEyeTrace().HitPos ) )]
    return seen or body.chunks[chunkKey( chunkAt( body, ply:GetPos() ) )]

end

local function drawNear( body, ply, level )
    local pos = ply:GetPos()
    local looked = lookedAt( body, ply )
    local most = math.ceil( drawRange / body.chunkSize )
    local px, py, pz = chunkAt( body, pos )
    for dx = -most, most do
        for dy = -most, most do
            for dz = -most, most do
                local chunk = body.chunks[chunkKey( px + dx, py + dy, pz + dz )]
                if not chunk or centreOf( body, chunk ):DistToSqr( pos ) > drawRange * drawRange then continue end

                drawBox( body, chunk )
                drawFaces( body, chunk )
                drawEdges( chunk, chunk == looked, chunk == looked and level >= 2 )

            end
        end
    end

    if not looked then return end
    local note = body.note and ", " .. body.note( looked.key ) or ""
    debugoverlay.Text( centreOf( body, looked ), string.format( "%s x%.2f, %s, %d island%s%s", body.name, looked.multiplier, looked.level, looked.islandCount, looked.islandCount == 1 and "" or "s", note ), drawSeconds, false )
    if level >= 2 then drawSpots( body, looked ) end

end

timer.Create( "terminator_bigvehicle_routes_debug", 1, 0, function()
    local level = routes.Debugging:GetInt()
    if level <= 0 then return end

    for _, ply in ipairs( player.GetHumans() ) do
        for _, body in pairs( routes.bodies ) do drawNear( body, ply, level ) end

    end
end )

local function drawRoute( route, from, to, duration )
    local color = routeColors[route.status] or noRouteColor
    debugoverlay.Cross( from, 16, duration, color, true )
    debugoverlay.Cross( to, 16, duration, color, true )
    local points = route.points
    for i = 2, #points do
        debugoverlay.Line( points[i - 1], points[i], duration, color, true )

    end
end

local routeTries = 60 -- every half second, 30 seconds of watching it bake its way there

-- a route from where you stand to where you're looking, asked again every half second while it's still finding its way
-- the body's name is the first argument, any registered one when it's left off
concommand.Add( "terminator_bigvehicle_route", function( ply, _, args )
    if not IsValid( ply ) or not ply:IsAdmin() then return end

    local name = args[1] or next( routes.bodies )
    local body = name and routes.bodies[name]
    if not body then
        ply:PrintMessage( HUD_PRINTCONSOLE, "bigvehicle route, no body registered as " .. tostring( name ) )
        return

    end

    local from, to = ply:GetPos(), ply:GetEyeTrace().HitPos
    local timerName = "terminator_bigvehicle_route_" .. ply:EntIndex()
    local tries, lastLine = 0, nil
    local function try()
        if not IsValid( ply ) then
            timer.Remove( timerName )
            return

        end

        tries = tries + 1
        local route = routes.Route( name, from, to )
        local settled = route.status == "found" or route.status == "none" or tries >= routeTries
        drawRoute( route, from, to, settled and 10 or 0.55 )

        local line = string.format( "bigvehicle route %s, %s, cost %d, %d points, %d chunks built, %d queued",
            name, route.status, route.cost, #route.points, table.Count( body.chunks ), #routes.queue )
        if line ~= lastLine then
            ply:PrintMessage( HUD_PRINTCONSOLE, line )
            lastLine = line

        end
        if settled then timer.Remove( timerName ) end

    end
    timer.Create( timerName, 0.5, 0, try )
    try()

end )

local defaultFloodMost = 6000
local frontierColor = Color( 255, 140, 0 )

-- a flood from where you stand, picking the furthest place it can get to, its route drawn, frontier ends marked orange
-- asked again every half second while nothing's built where you stand
-- the body's name is the first argument, any registered one when it's left off, the furthest it looks the second
concommand.Add( "terminator_bigvehicle_flood", function( ply, _, args )
    if not IsValid( ply ) or not ply:IsAdmin() then return end

    local name = args[1] or next( routes.bodies )
    local body = name and routes.bodies[name]
    if not body then
        ply:PrintMessage( HUD_PRINTCONSOLE, "bigvehicle flood, no body registered as " .. tostring( name ) )
        return

    end

    local most = tonumber( args[2] ) or defaultFloodMost
    local from = ply:GetPos()
    local timerName = "terminator_bigvehicle_flood_" .. ply:EntIndex()
    local tries, lastLine = 0, nil
    local frontiers = {}
    local function furthest( info )
        if info.frontier then frontiers[#frontiers + 1] = Vector( info.pos ) end
        return info.pos:DistToSqr( from )

    end

    local function try()
        if not IsValid( ply ) then
            timer.Remove( timerName )
            return

        end

        tries = tries + 1
        table.Empty( frontiers )
        local flood = routes.Flood( name, { from = from, most = most, score = furthest } )
        local settled = flood.status ~= "pending" or tries >= routeTries
        drawRoute( flood, from, flood.pos or from, settled and 10 or 0.55 )
        if settled then
            for _, pos in ipairs( frontiers ) do debugoverlay.Cross( pos, 10, 10, frontierColor, true ) end

        end

        local line = string.format( "bigvehicle flood %s, %s, cost %d, %d points, %d frontier ends reached, %d chunks built, %d queued",
            name, flood.status, flood.cost, #flood.points, #frontiers, table.Count( body.chunks ), #routes.queue )
        if line ~= lastLine then
            ply:PrintMessage( HUD_PRINTCONSOLE, line )
            lastLine = line

        end
        if settled then timer.Remove( timerName ) end

    end
    timer.Create( timerName, 0.5, 0, try )
    try()

end )

-- every body's whole graph, built over, the footholds are kept, terminator_bigvehicle_rebuildfootholds takes the graph with them
concommand.Add( "terminator_bigvehicle_rebuildroutes", function( ply )
    if IsValid( ply ) and not ply:IsAdmin() then return end
    forgetAll()

end )

--[[------------------------------------
    Autorefresh
    built chunks are kept, the chunk mid build was the old file's coroutine, it's queued again from the start
--------------------------------------]]

local lost = routes.building
routes.building = nil
if lost then queueBuild( lost.body, lost.key ) end

-- a body's laid out by its Register, and its file saving again lays it out anew, until then it's laid out from before this file
-- a field this file reads that the old Register didn't set is nil then, a build reading it fails, and a failed build isn't tried again
for _, body in pairs( routes.bodies ) do
    body.changeSteps = body.changeSteps or 0

end
