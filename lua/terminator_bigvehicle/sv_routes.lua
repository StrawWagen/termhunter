terminator_Extras = terminator_Extras or {}

-- routes for big vehicles, across every surface footholds are built on, walls and ceilings too for a body that climbs
-- each body cuts the world into chunks of its own size, a chunk's spots that can hold the body are joined into islands
-- islands meet their neighbours' at portals on the chunk faces
-- A* runs over the portals, never over spots, so a long route costs about what a short one does
-- baked lazily, wherever footholds get built, and wherever a route asks to look further
--
-- routes.Register( "crawler", { spotOk = canHold, hull = Vector( 40, 40, 30 ), reach = 600, attachRadius = 500 } ) -- once, as the body's file loads
-- local route = routes.Route( "crawler", from, to ) -- route.status, route.points to walk, see routes.Route
--
-- nothing here knows who's moving, a body only says where it can be held, how big it is moving, and how it prices a chunk
-- footholds chunks are only where footholds are kept, a body's chunks are its own grid, they wait on the footholds chunks they read
-- start at routes.Route, near the bottom, Building is what it reads, Bodies says what a body can ask for
-- terminator_bigvehicle_debug_routes draws it, terminator_bigvehicle_route tries a route, see Debugging
local routes = terminator_Extras.bigVehicleRoutes or {}
terminator_Extras.bigVehicleRoutes = routes

local footholds = terminator_Extras.bigVehicleFootholds
local routesCfg = terminator_Extras.bigVehicleCfg.Routes

routes.Debugging = CreateConVar( "terminator_bigvehicle_debug_routes", "0", { FCVAR_NONE }, "Draw every body's routes near each player? 1 its chunks, portals and edges, 2 the spots of the chunk you're in too" )

local math_floor = math.floor
local band, bor, lshift = bit.band, bit.bor, bit.lshift

-- built chunks outlive autorefresh, each is a thousand spotOk calls
routes.profiles = routes.profiles or {} -- [name] = the body's def, its layout, plus chunks = { [chunkKey] = chunk }, queued = { [chunkKey] = true }, penalties
routes.queue = routes.queue or {} -- { name, key } each, every profile's chunks to build, oldest first
routes.nextEndId = routes.nextEndId or 0

-- brutal combine's strider timing, when it's loaded, nothing here needs it
local timing = terminator_Extras.bc_StriderTiming
local function timed( name, fn )
    if not timing then return fn end
    return timing.Wrap( name, fn )

end

--[[------------------------------------
    Chunks
    a body's chunks are cubes of profile.chunkSize from the world's origin, keyed by these, not footholds.ChunkKey
    their spots are profile.spacing apart, on a grid from the origin too, so it lines up with the chunk faces
--------------------------------------]]

-- ±16384 maps in chunks no smaller than a footholds cell, the offsets keep every index positive
local function chunkKey( cx, cy, cz )
    return ( cx + 512 ) + ( cy + 512 ) * 1024 + ( cz + 512 ) * 1048576

end

local function chunkCoords( key )
    return key % 1024 - 512, math_floor( key / 1024 ) % 1024 - 512, math_floor( key / 1048576 ) - 512

end

local function chunkAt( profile, pos )
    local size = profile.chunkSize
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

local function localIndex( profile, lx, ly, lz )
    return lx + ly * profile.perSide + lz * profile.perLayer + 1

end

local function localCoords( profile, index )
    index = index - 1
    local perSide = profile.perSide
    return index % perSide, math_floor( index / perSide ) % perSide, math_floor( index / profile.perLayer )

end

-- a new Vector each call
local function spotPos( profile, chunk, index )
    local lx, ly, lz = localCoords( profile, index )
    local spacing = profile.spacing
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
local function faceSpot( profile, d, u, v )
    local dir = profile.dirs[d]
    local layer = dir.sign > 0 and profile.perSide - 1 or 0
    if dir.axis == 1 then return localIndex( profile, layer, u, v ) end
    if dir.axis == 2 then return localIndex( profile, u, layer, v ) end
    return localIndex( profile, u, v, layer )

end

-- steps from source to every spot of its island, dist[index], along clear moves only
-- parent[index] is the spot before it, back toward source
local function spread( profile, chunk, source, dist, parent )
    table.Empty( dist )
    table.Empty( parent )
    local dirs = profile.dirs
    local links = chunk.links
    local open, head = { source }, 1
    dist[source] = 0
    while head <= #open do
        local index = open[head]
        head = head + 1
        local mask = links[index]
        if not mask then continue end

        local steps = dist[index] + 1
        for d = 1, 6 do
            local dir = dirs[d]
            local other = index + dir.step
            if band( mask, dir.bit ) ~= 0 and not dist[other] then
                dist[other] = steps
                parent[other] = index
                open[#open + 1] = other

            end
        end
    end
end

-- the way along parent between index and its source, as Vectors, only where it turns, and its far end
-- fromSource, it's read source to index, otherwise index to source, either way the spot it starts from is left off
local function pathPoints( profile, chunk, parent, index, fromSource )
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
        if i == #chain or chain[i] - chain[i - 1] ~= chain[i + 1] - chain[i] then points[#points + 1] = spotPos( profile, chunk, chain[i] ) end

    end
    return points

end

-- what a unit of moving through chunk costs, its multiplier and any penalty still fading, never under 1, see weights in routes.Register
local function chunkCost( profile, chunk )
    local penalty = profile.penalties[chunk.key]
    if not penalty then return chunk.multiplier end

    local fade = 1 - ( CurTime() - penalty.at ) / routesCfg.penaltyFadeSeconds
    if fade <= 0 then
        profile.penalties[chunk.key] = nil
        return chunk.multiplier

    end
    return chunk.multiplier * ( 1 + penalty.amount * fade )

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
    mask = MASK_SOLID_BRUSHONLY,
    output = trResult,
}

-- can a body of hull get straight from a to b, what a body's moveOk is when it doesn't bring its own
-- both ways, displacements only stop a trace coming from the side they face, one way alone joined islands under the terrain to the ones on it
local function hullClear( profile, a, b )
    moveTrData.mins = profile.hullMins
    moveTrData.maxs = profile.hull
    moveTrData.start = a
    moveTrData.endpos = b
    util.TraceHull( moveTrData )
    if trResult.Hit or trResult.StartSolid then return false end

    moveTrData.start = b
    moveTrData.endpos = a
    util.TraceHull( moveTrData )
    return not trResult.Hit and not trResult.StartSolid

end

local sightTrData = {
    start = Vector( 0, 0, 0 ),
    endpos = Vector( 0, 0, 0 ),
    mask = MASK_SOLID_BRUSHONLY,
    output = trResult,
}

-- nothing solid on the line between a and b, both ways, for the same reason as hullClear
local function inSight( a, b )
    sightTrData.start = a
    sightTrData.endpos = b
    util.TraceLine( sightTrData )
    if trResult.Hit then return false end

    sightTrData.start = b
    sightTrData.endpos = a
    util.TraceLine( sightTrData )
    return not trResult.Hit

end

-- which of the chunk's spots can hold the body, and the clear moves between them, into chunk.links
-- returns the supported spots, [index] = true
local function scanSpots( profile, chunk )
    local supported = {}
    for index = 1, profile.perChunk do
        if profile.spotOk( spotPos( profile, chunk, index ) ) then supported[index] = true end
        coroutine.yield()

    end

    local dirs = profile.dirs
    local perSide = profile.perSide
    local links = {}
    chunk.links = links
    for index in pairs( supported ) do
        local lx, ly, lz = localCoords( profile, index )
        -- up each axis only, coming back down is the same move
        for d = 1, 5, 2 do
            local dir = dirs[d]
            local along = dir.axis == 1 and lx or dir.axis == 2 and ly or lz
            local other = index + dir.step
            if along + 1 >= perSide or not supported[other] then continue end

            if profile.moveOk( spotPos( profile, chunk, index ), spotPos( profile, chunk, other ) ) then
                links[index] = bor( links[index] or 0, dir.bit )
                links[other] = bor( links[other] or 0, dirs[d + 1].bit )

            end
            coroutine.yield()

        end
    end
    return supported

end

-- spots joined by clear moves, into chunk.island and chunk.islandCount
local function findIslands( profile, chunk, supported )
    local dirs = profile.dirs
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
local function chunkMultiplier( profile, chunk )
    local weights = profile.weights
    local chunkSize = profile.chunkSize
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
local function placeEnds( profile, candidates )
    local perSide = profile.perSide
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

local function newEnd( profile, chunk, island, index, face )
    local dir = profile.dirs[face]
    routes.nextEndId = routes.nextEndId + 1
    return {
        id = routes.nextEndId, -- only so the debug draws each edge once
        chunk = chunk,
        island = island,
        index = index,
        face = face,
        pos = spotPos( profile, chunk, index ),
        past = chunkKey( chunk.cx + dir.dx, chunk.cy + dir.dy, chunk.cz + dir.dz ), -- the chunk across face
        edges = {}, -- { to, cost, path } each, to the other ends of its island, see islandEdges
        -- partner, the end across the face, and crossing, { partner.pos }, a route's points for stepping over, portals only
    }

end

-- portals across face d, between chunk and other, the built chunk past it
-- returns chunk's ends, then other's, each the other's partner
local function portalsBetween( profile, chunk, d, other )
    local opposite = profile.dirs[d].opposite
    local perSide, perChunk = profile.perSide, profile.perChunk
    local crossings = {}
    for u = 0, perSide - 1 do
        for v = 0, perSide - 1 do
            local a, b = faceSpot( profile, d, u, v ), faceSpot( profile, opposite, u, v )
            local islandA, islandB = chunk.island[a], other.island[b]
            if not islandA or not islandB then continue end

            if profile.moveOk( spotPos( profile, chunk, a ), spotPos( profile, other, b ) ) then
                crossings[#crossings + 1] = { u = u, v = v, group = islandA * perChunk + islandB, a = a, b = b, islandA = islandA, islandB = islandB }

            end
            coroutine.yield()

        end
    end

    local mine, theirs = {}, {}
    for _, c in ipairs( placeEnds( profile, crossings ) ) do
        local here = newEnd( profile, chunk, c.islandA, c.a, d )
        local there = newEnd( profile, other, c.islandB, c.b, opposite )
        here.partner, there.partner = there, here
        here.crossing, there.crossing = { there.pos }, { here.pos }
        mine[#mine + 1] = here
        theirs[#theirs + 1] = there

    end
    return mine, theirs

end

-- stubs on face d, toward a chunk that isn't built, wherever an island could step out
local function stubsOn( profile, chunk, d )
    local out = profile.dirs[d].offset
    local perSide = profile.perSide
    local candidates = {}
    for u = 0, perSide - 1 do
        for v = 0, perSide - 1 do
            local index = faceSpot( profile, d, u, v )
            local island = chunk.island[index]
            if not island then continue end

            local from = spotPos( profile, chunk, index )
            if profile.moveOk( from, from + out ) then
                candidates[#candidates + 1] = { u = u, v = v, group = island, index = index }

            end
            coroutine.yield()

        end
    end

    local stubs = {}
    for _, c in ipairs( placeEnds( profile, candidates ) ) do
        stubs[#stubs + 1] = newEnd( profile, chunk, c.group, c.index, d )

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
-- cost is the bare length, chunkCost goes on as a route reads it, so a penalty needs no rebuild
local function islandEdges( profile, chunk, ends )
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

            spread( profile, chunk, e.index, buildDist, buildParent )
            for _, other in ipairs( list ) do
                if other == e then continue end
                edges[#edges + 1] = { to = other, cost = buildDist[other.index] * profile.spacing, path = pathPoints( profile, chunk, buildParent, other.index, true ) }

            end
            coroutine.yield()

        end
    end
    return edgesOf

end

-- builds the chunk, and the faces of the built chunks round it that face it
-- nothing goes into the graph until the very end, a route mid build sees the old graph whole
local function buildChunk( profile, key, level )
    local cx, cy, cz = chunkCoords( key )
    local size = profile.chunkSize
    local chunk = { key = key, cx = cx, cy = cy, cz = cz, minX = cx * size, minY = cy * size, minZ = cz * size, level = level }
    findIslands( profile, chunk, scanSpots( profile, chunk ) )
    chunk.multiplier = chunkMultiplier( profile, chunk )

    chunk.faceEnds = {}
    local neighbours = {} -- { chunk, faceEnds, ends, edgesOf } each, what a built neighbour's getting
    for d = 1, 6 do
        local dir = profile.dirs[d]
        local other = profile.chunks[chunkKey( cx + dir.dx, cy + dir.dy, cz + dir.dz )]
        if other then
            local mine, theirs = portalsBetween( profile, chunk, d, other )
            chunk.faceEnds[d] = mine
            local faces = {}
            for f = 1, 6 do faces[f] = other.faceEnds[f] end
            faces[dir.opposite] = theirs
            neighbours[#neighbours + 1] = { chunk = other, faceEnds = faces }

        else
            chunk.faceEnds[d] = stubsOn( profile, chunk, d )

        end
    end

    chunk.ends = allEnds( chunk.faceEnds )
    local edgesOf = islandEdges( profile, chunk, chunk.ends )
    for _, n in ipairs( neighbours ) do
        n.ends = allEnds( n.faceEnds )
        n.edgesOf = islandEdges( profile, n.chunk, n.ends )

    end

    -- nothing yields from here on
    for _, e in ipairs( chunk.ends ) do e.edges = edgesOf[e] end
    for _, n in ipairs( neighbours ) do
        local other = n.chunk
        other.faceEnds, other.ends = n.faceEnds, n.ends
        for _, e in ipairs( n.ends ) do e.edges = n.edgesOf[e] end

    end
    profile.chunks[key] = chunk

end

--[[------------------------------------
    Waking
    footholds landing wake the chunks that read them, so the routes bake themselves wherever anyone asked for footholds
    footholds gone build the chunks that read them over, a reset drops every body's graph, see Telling climbers in sv_footholds.lua
--------------------------------------]]

-- "full" when the footholds chunks in the chunk's own box are built in full, and the rest within reach at least coarse
-- "coarse" when they're all at least coarse, nil otherwise
local function neighbourhoodLevel( profile, key )
    local cx, cy, cz = chunkCoords( key )
    local size, reach = profile.chunkSize, profile.reach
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

-- fn( profile, key ) on every chunk of the body that reads footholds in the box, its own box grown by its reach touches it
local function eachChunkReading( profile, mins, maxs, fn )
    local size, reach = profile.chunkSize, profile.reach
    local x0, x1 = span( mins.x - reach, maxs.x + reach, size )
    local y0, y1 = span( mins.y - reach, maxs.y + reach, size )
    local z0, z1 = span( mins.z - reach, maxs.z + reach, size )
    for cx = x0, x1 do
        for cy = y0, y1 do
            for cz = z0, z1 do
                fn( profile, chunkKey( cx, cy, cz ) )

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

local function queueBuild( profile, key )
    if profile.queued[key] then return end
    profile.queued[key] = true
    routes.queue[#routes.queue + 1] = { name = profile.name, key = key }

end

local function isBuilding( profile, key )
    local job = routes.building
    return job ~= nil and job.profile == profile and job.key == key

end

-- queues the chunk if it can be built and isn't, or it's coarse and could be full now
-- one mid build is looked at again once it's done
local function wake( profile, key )
    if profile.queued[key] or isBuilding( profile, key ) then return end

    local level = neighbourhoodLevel( profile, key )
    if not level then return end
    local chunk = profile.chunks[key]
    if chunk and ( chunk.level == "full" or level == "coarse" ) then return end
    queueBuild( profile, key )

end

-- built over, its footholds changed, one mid build goes again once it's done
local function rebuild( profile, key )
    if isBuilding( profile, key ) then
        routes.building.again = true

    elseif profile.chunks[key] then
        queueBuild( profile, key )

    end
end

-- every chunk that could be built now, for a body that's new, or a graph that was dropped
-- a chunk can only build once footholds within its reach are, so only the chunks reading built ones need asking
local function wakeAll( profile )
    local seen = {}
    local function wakeOnce( _, key )
        if seen[key] then return end
        seen[key] = true
        wake( profile, key )

    end
    for footholdsKey, built in pairs( footholds.coarse ) do
        if built ~= true then continue end
        local mins, maxs = footholdsBox( footholdsKey )
        eachChunkReading( profile, mins, maxs, wakeOnce )

    end
end

-- coarse footholds for everything the chunk reads, the body builds it when they land
local function requestAround( profile, key )
    local cx, cy, cz = chunkCoords( key )
    local size, reach = profile.chunkSize, profile.reach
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
    wake( profile, key )

end

-- the next chunk to build, skipping any whose footholds went since it was queued
local function nextJob()
    while #routes.queue > 0 do
        local entry = table.remove( routes.queue, 1 )
        local profile = routes.profiles[entry.name]
        profile.queued[entry.key] = nil
        local level = neighbourhoodLevel( profile, entry.key )
        if level then
            return { profile = profile, key = entry.key, level = level, thread = coroutine.create( buildChunk ) }

        end
    end
end

local function finishJob( job )
    routes.building = nil
    if job.again then
        queueBuild( job.profile, job.key )

    else
        -- its footholds could have gone full while it built coarse
        wake( job.profile, job.key )

    end
end

local buildTick = timed( "routes build", function()
    if not routes.building and #routes.queue == 0 then return end

    local giveUpAt = SysTime() + routesCfg.buildSecondsPerTick
    while SysTime() < giveUpAt do
        local job = routes.building
        if not job then
            job = nextJob()
            if not job then return end
            routes.building = job

        end

        local ok, err = coroutine.resume( job.thread, job.profile, job.key, job.level )
        if not ok then
            ErrorNoHaltWithStack( "bigvehicle routes, chunk build failed: " .. tostring( err ) )
            routes.building = nil -- not again, it'd only fail again

        elseif coroutine.status( job.thread ) == "dead" then
            finishJob( job )

        end
    end
end )
hook.Add( "Tick", "terminator_bigvehicle_buildroutes", buildTick )

-- a full build is where a body really is, the chunks reading it ask for the rest of what they read, coarse
-- a body only asks for footholds about its reach out, a chunk reads its box plus reach, so on their own they never all landed
-- only full builds ask, coarse ones landing never ask for more, or it'd spread over the whole map
hook.Add( "terminator_bigvehicle_footholds_built", "terminator_bigvehicle_routes", function( footholdsKey, full )
    local mins, maxs = footholdsBox( footholdsKey )
    for _, profile in pairs( routes.profiles ) do
        eachChunkReading( profile, mins, maxs, full and requestAround or wake )

    end
end )

-- runs mid Gather, the builder's own included, so it only queues
hook.Add( "terminator_bigvehicle_footholds_gone", "terminator_bigvehicle_routes", function( mins, maxs )
    for _, profile in pairs( routes.profiles ) do
        eachChunkReading( profile, mins, maxs, rebuild )

    end
end )

-- every body's graph, gone, built again wherever its footholds already are
local function forgetAll()
    routes.building = nil
    table.Empty( routes.queue )
    for _, profile in pairs( routes.profiles ) do
        table.Empty( profile.chunks )
        table.Empty( profile.queued )
        table.Empty( profile.penalties )
        wakeAll( profile )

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

-- a body laid out anew, its chunks can't be read at the new size, they go and are built again
local function dropLayout( profile )
    if routes.building and routes.building.profile == profile then routes.building = nil end
    for i = #routes.queue, 1, -1 do
        if routes.queue[i].name == profile.name then table.remove( routes.queue, i ) end

    end
    table.Empty( profile.chunks )
    table.Empty( profile.queued )
    table.Empty( profile.penalties )

end

--[[---
    routes.Register
    @desc Adds a body the routes are baked for. Its chunks build round every footholds already built, and wherever more land.
        Registered again, on autorefresh, the chunks it has are kept, terminator_bigvehicle_rebuildroutes builds them over.
        A new chunkCells or spotCells drops them, they're built again at the new size.
    @param name string
    @param def table
        spotOk, function( pos ), whether the body could be held at a spot, from whatever footholds are built, coarse included.
            It's asked about every spot of a chunk, and may only read footholds within reach, the chunk only waits for those.
        reach, number, the furthest a foothold can be and still change spotOk.
        attachRadius, number, how far from a route's start and goal to look for a spot the body can be held at.
        hull, Vector, half the body's size moving between spots, the move trace is -hull to hull. Only read by the default moveOk.
        moveOk, function( a, b ), optional, whether the body can get straight from spot a to spot b, asked both ways round.
            Defaults to a hull trace each way, a displacement only stops a trace from the side it faces.
        chunkCells, number, optional, how big its chunks are, in footholds lattice cells, see footholds.Cell. Defaults to 30, 1050 units.
            Smaller chunks build sooner and wait on less, a long route crosses more of them.
        spotCells, number, optional, how far apart its spots are, in lattice cells, has to divide chunkCells. Defaults to 3.
        weights, table, optional, how it prices its chunks, any it leaves out are defaultWeights', every multiplier 1 or more.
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

    local profile = routes.profiles[name] or { chunks = {}, queued = {}, penalties = {} }
    profile.name = name
    if profile.chunkCells and ( profile.chunkCells ~= chunkCells or profile.spotCells ~= spotCells ) then dropLayout( profile ) end

    local spacing = cell * spotCells
    local perSide = chunkCells / spotCells
    profile.chunkCells, profile.spotCells = chunkCells, spotCells
    profile.chunkSize = cell * chunkCells
    profile.spacing = spacing
    profile.perSide = perSide -- spots along a chunk's edge
    profile.perLayer = perSide * perSide
    profile.perChunk = perSide * perSide * perSide
    profile.dirs = makeDirs( perSide, spacing )

    profile.spotOk = def.spotOk
    profile.hull = def.hull
    profile.hullMins = def.hull and -def.hull
    profile.moveOk = def.moveOk or function( a, b ) return hullClear( profile, a, b ) end
    profile.reach = def.reach
    profile.weights = weights
    profile.attachOffsets = attachOffsets( def.attachRadius, spacing )
    routes.profiles[name] = profile
    wakeAll( profile )

end

--[[------------------------------------
    Routes
    A* over ends, the estimate's the straight line, every move costs its length at least, see weights in routes.Register
    the start and goal spots are stand ins, joined to the ends of their own islands
--------------------------------------]]

-- the nearest spot to pos within the profile's attachRadius that's on an island of a built chunk, and that pos can see
-- seeing it keeps someone standing on terrain off the pockets under it, a spot below the ground can be nearer than any above it
-- returns that chunk and the spot's index in it, nothing when there's none
local function attach( profile, pos )
    local spacing, perSide = profile.spacing, profile.perSide
    local ix, iy, iz = math_floor( pos.x / spacing + 0.5 ), math_floor( pos.y / spacing + 0.5 ), math_floor( pos.z / spacing + 0.5 )
    for _, offset in ipairs( profile.attachOffsets ) do
        local sx, sy, sz = ix + offset[1], iy + offset[2], iz + offset[3]
        local cx, cy, cz = math_floor( sx / perSide ), math_floor( sy / perSide ), math_floor( sz / perSide )
        local chunk = profile.chunks[chunkKey( cx, cy, cz )]
        if chunk then
            local index = localIndex( profile, sx - cx * perSide, sy - cy * perSide, sz - cz * perSide )
            if chunk.island[index] and inSight( pos, spotPos( profile, chunk, index ) ) then return chunk, index end

        end
    end
end

-- a binary heap of nodes, by key, cheapest on top, every route's
local heapNodes, heapKeys, heapSize = {}, {}, 0

local function heapPush( node, key )
    heapSize = heapSize + 1
    local i = heapSize
    while i > 1 do
        local parent = math_floor( i / 2 )
        if heapKeys[parent] <= key then break end
        heapNodes[i], heapKeys[i] = heapNodes[parent], heapKeys[parent]
        i = parent

    end
    heapNodes[i], heapKeys[i] = node, key

end

local function heapPop()
    if heapSize == 0 then return end

    local top = heapNodes[1]
    local lastNode, lastKey = heapNodes[heapSize], heapKeys[heapSize]
    heapNodes[heapSize] = nil
    heapSize = heapSize - 1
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

-- one route's search, set as it starts
local startNode, goalNode = {}, {} -- stand ins for the start and goal spots
local startDist, startParent, goalDist, goalParent = {}, {}, {}, {}
local gScore, came, closed = {}, {}, {}

-- path, a route's points for the move, or "start", "goal" or "direct", worked out only for the route that's kept
local function relax( node, g, previous, path )
    if closed[node] then return end
    local known = gScore[node]
    if known and known <= g then return end

    gScore[node] = g
    came[node] = { previous = previous, path = path }
    heapPush( node, g + node.pos:Distance( goalNode.pos ) )

end

-- the points from the start to target, each a new Vector
-- search is the route's own, { profile, from, to, startChunk, startIndex, goalChunk, goalIndex }
local function routePoints( search, target )
    local profile = search.profile
    local moves = {}
    local node = target
    while node ~= startNode do
        local move = came[node]
        moves[#moves + 1] = { reached = node, previous = move.previous, path = move.path }
        node = move.previous

    end

    local startChunk = search.startChunk
    local points = { Vector( search.from ), spotPos( profile, startChunk, search.startIndex ) }
    for i = #moves, 1, -1 do
        local move = moves[i]
        local path = move.path
        if path == "start" then
            path = pathPoints( profile, startChunk, startParent, move.reached.index, true )

        elseif path == "goal" then
            path = pathPoints( profile, search.goalChunk, goalParent, move.previous.index, false )

        elseif path == "direct" then
            path = pathPoints( profile, startChunk, startParent, search.goalIndex, true )

        end
        for _, point in ipairs( path ) do points[#points + 1] = Vector( point ) end

    end
    if target == goalNode then points[#points + 1] = Vector( search.to ) end
    return points

end

-- asks for what's past the cheapest dead ends, stubs cheapest first
local function expandStubs( profile, stubs )
    local asked, count = {}, 0
    for _, stub in ipairs( stubs ) do
        if count >= routesCfg.expandPerRoute then return end
        if asked[stub.past] then continue end

        asked[stub.past] = true
        count = count + 1
        requestAround( profile, stub.past )

    end
end

--[[---
    routes.Route
    @desc The cheapest way the body can get from one place to another, over what's built of its graph so far.
        Ask again as it goes, it bakes further each time it can't get there.
    @param name string, the body's, see Register
    @param from Vector
    @param to Vector
    @return table, { status, points, cost }
        status, "found", all the way to a spot near to.
            "partial", to the end of what's built that looks cheapest, it's asked for what's past there.
            "pending", nothing's built where it starts, it's asked for that.
            "none", it can't get anywhere from there, or can't start at all.
        points, Vectors from from to to, or to where a partial route stops, the turns only, empty when there's no route.
        cost, of the points, 0 when there are none.
---]]
function routes.Route( name, from, to )
    local profile = routes.profiles[name]
    assert( profile, "bigvehicle routes, no body registered as " .. tostring( name ) )

    local startChunk, startIndex = attach( profile, from )
    if not startChunk then
        local key = chunkKey( chunkAt( profile, from ) )
        if profile.chunks[key] then return { status = "none", points = {}, cost = 0 } end
        requestAround( profile, key )
        return { status = "pending", points = {}, cost = 0 }

    end
    local startIsland = startChunk.island[startIndex]
    local goalChunk, goalIndex = attach( profile, to )
    local goalIsland = goalChunk and goalChunk.island[goalIndex]
    goalNode.pos = goalChunk and spotPos( profile, goalChunk, goalIndex ) or to
    local search = { profile = profile, from = from, to = to, startChunk = startChunk, startIndex = startIndex, goalChunk = goalChunk, goalIndex = goalIndex }

    table.Empty( gScore )
    table.Empty( came )
    table.Empty( closed )
    table.Empty( heapNodes )
    heapSize = 0
    spread( profile, startChunk, startIndex, startDist, startParent )
    if goalChunk then spread( profile, goalChunk, goalIndex, goalDist, goalParent ) end

    local spacing = profile.spacing
    local startCost = chunkCost( profile, startChunk )
    for _, e in ipairs( startChunk.ends ) do
        if e.island == startIsland then relax( e, startDist[e.index] * spacing * startCost, startNode, "start" ) end

    end
    if goalChunk == startChunk and goalIsland == startIsland then
        relax( goalNode, startDist[goalIndex] * spacing * startCost, startNode, "direct" )

    end

    local found = false
    local stubs = {} -- in the order they're reached, so cheapest first
    while true do
        local node = heapPop()
        if not node then break end
        if node == goalNode then
            found = true
            break

        end
        if closed[node] then continue end

        closed[node] = true
        local g = gScore[node]
        local partner = node.partner
        if not partner then stubs[#stubs + 1] = node end

        local chunk = node.chunk
        local cost = chunkCost( profile, chunk )
        for _, edge in ipairs( node.edges ) do relax( edge.to, g + edge.cost * cost, node, edge.path ) end
        if partner then relax( partner, g + spacing, node, node.crossing ) end
        if chunk == goalChunk and node.island == goalIsland then
            relax( goalNode, g + goalDist[node.index] * spacing * cost, node, "goal" )

        end
    end

    if found then
        return { status = "found", points = routePoints( search, goalNode ), cost = gScore[goalNode] }

    end

    expandStubs( profile, stubs )
    local best = stubs[1]
    if not best then return { status = "none", points = {}, cost = 0 } end
    return { status = "partial", points = routePoints( search, best ), cost = gScore[best] }

end
routes.Route = timed( "routes.Route", routes.Route )

--[[---
    routes.Penalize
    @desc Makes the body's chunk at pos cost more to move through for a while, for a body that's getting nowhere there.
        Moving through it costs 1 + amount times more, fading to nothing over penaltyFadeSeconds, see Routes in sv_bigvehiclecfg.lua.
        Penalized again before it's faded, what's left of the last adds on.
    @param name string, the body's, see Register
    @param pos Vector
    @param amount number, 0 or more
---]]
function routes.Penalize( name, pos, amount )
    local profile = routes.profiles[name]
    assert( profile, "bigvehicle routes, no body registered as " .. tostring( name ) )
    local key = chunkKey( chunkAt( profile, pos ) )
    local now = CurTime()
    local penalty = profile.penalties[key]
    local left = penalty and penalty.amount * math.max( 1 - ( now - penalty.at ) / routesCfg.penaltyFadeSeconds, 0 ) or 0
    profile.penalties[key] = { amount = left + math.max( amount, 0 ), at = now }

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

local function centreOf( profile, chunk )
    local half = profile.chunkSize / 2
    return Vector( chunk.minX + half, chunk.minY + half, chunk.minZ + half )

end

-- what face d does, a faceColors key, nil when no island reaches it
local function faceKind( profile, chunk, d )
    local ends = chunk.faceEnds[d]
    if ends and ends[1] then return ends[1].partner and "portals" or "frontier" end

    local dir = profile.dirs[d]
    if profile.chunks[chunkKey( chunk.cx + dir.dx, chunk.cy + dir.dy, chunk.cz + dir.dz )] then return "closed" end

end

local function drawBox( profile, chunk )
    local lo = Vector( chunk.minX, chunk.minY, chunk.minZ )
    local size = profile.chunkSize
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

local function drawFaces( profile, chunk )
    local half = profile.chunkSize / 2
    local centre = centreOf( profile, chunk )
    for d = 1, 6 do
        local kind = faceKind( profile, chunk, d )
        if not kind then continue end

        local dir = profile.dirs[d]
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
local function drawEdges( profile, chunk, looked, detailed )
    local cost = chunkCost( profile, chunk )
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

local function drawSpots( profile, chunk )
    for index, island in pairs( chunk.island ) do
        debugoverlay.Cross( spotPos( profile, chunk, index ), 4, drawSeconds, HSVToColor( ( island * 67 ) % 360, 1, 1 ), true )

    end
end

-- the built chunk you're looking at, or the one you're in, nil when neither's built
local function lookedAt( profile, ply )
    local seen = profile.chunks[chunkKey( chunkAt( profile, ply:GetEyeTrace().HitPos ) )]
    return seen or profile.chunks[chunkKey( chunkAt( profile, ply:GetPos() ) )]

end

local function drawNear( profile, ply, level )
    local pos = ply:GetPos()
    local looked = lookedAt( profile, ply )
    local most = math.ceil( drawRange / profile.chunkSize )
    local px, py, pz = chunkAt( profile, pos )
    for dx = -most, most do
        for dy = -most, most do
            for dz = -most, most do
                local chunk = profile.chunks[chunkKey( px + dx, py + dy, pz + dz )]
                if not chunk or centreOf( profile, chunk ):DistToSqr( pos ) > drawRange * drawRange then continue end

                drawBox( profile, chunk )
                drawFaces( profile, chunk )
                drawEdges( profile, chunk, chunk == looked, chunk == looked and level >= 2 )

            end
        end
    end

    if not looked then return end
    debugoverlay.Text( centreOf( profile, looked ), string.format( "%s x%.2f, %s, %d island%s", profile.name, chunkCost( profile, looked ), looked.level, looked.islandCount, looked.islandCount == 1 and "" or "s" ), drawSeconds, false )
    if level >= 2 then drawSpots( profile, looked ) end

end

timer.Create( "terminator_bigvehicle_routes_debug", 1, 0, function()
    local level = routes.Debugging:GetInt()
    if level <= 0 then return end

    for _, ply in ipairs( player.GetHumans() ) do
        for _, profile in pairs( routes.profiles ) do drawNear( profile, ply, level ) end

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

    local name = args[1] or next( routes.profiles )
    local profile = name and routes.profiles[name]
    if not profile then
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
            name, route.status, route.cost, #route.points, table.Count( profile.chunks ), #routes.queue )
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
if lost then queueBuild( lost.profile, lost.key ) end
