terminator_Extras = terminator_Extras or {}

-- every surface a body's foot could go, floors, walls and ceilings alike
-- lines are traced along all three axes, both ways, on a lattice, every hit is a foothold
-- built in chunks, only where a body asks, a few ms a tick, then kept for the rest of the map
--
-- footholds.Request( pos, 600 ) -- true once everything within 600 of pos is built, queues it otherwise
-- local count = footholds.Gather( pos, 150, 500, out ) -- out is x, y, z, nx, ny, nz, then the next
-- footholds.RequestChunk( footholds.ChunkKey( footholds.ChunkAt( pos ) ), false ) -- a coarse look at one chunk, for planning far ahead, see Coarse
--
-- nothing here knows who's climbing, any body that stands on surfaces can ask
-- a body's own pieces set ENT.bigVehicle_NoFootholds, so a foot never lands on its own leg
-- whatever a body works out from footholds, it forgets when they go, see Telling bodies
--
-- brush only, whoever plants a foot traces again, live, and lands on props too
-- the world's are kept for good, ones on anything else, a door, a breakable wall, go when it breaks or moves, see Ground that breaks
-- never on glass, legs go through it, see Glass
local footholds = terminator_Extras.bigVehicleFootholds or {}
terminator_Extras.bigVehicleFootholds = footholds
local cfg = terminator_Extras.bigVehicleCfg
local costCfg = cfg.Cost
local footholdCfg = cfg.Foothold

local timing = terminator_Extras.bigVehicleTiming

footholds.Debugging = CreateConVar( "terminator_bigvehicle_debug_footholds", "0", { FCVAR_NONE }, "Draw the built footholds near each player?" )

-- the lattice spacing, a body's own nodes can sit on it too, the strider's do
-- the routes count their chunks and spots in these cells, see sv_routes.lua
footholds.Cell = 35

local cell = footholds.Cell
local chunkCells = 30
local chunkSize = cell * chunkCells
assert( chunkCells % footholdCfg.coarseEvery == 0, "bigvehicle footholds, coarseEvery has to divide a chunk's " .. chunkCells .. " cells" )

-- how big a chunk is, a cube from cx * ChunkSize, built and asked for whole
footholds.ChunkSize = chunkSize
-- footholds are stored in buckets this big, so a reach sized query only reads a few
local bucketSize = cell * 4

-- a line stops at most this many times, a wall of thin brushes shouldn't hang the builder
local maxHitsPerLine = 16

-- built chunks and their footholds outlive autorefresh, they're expensive and the world doesn't change
footholds.buckets = footholds.buckets or {} -- [bucketKey] = { x, y, z, nx, ny, nz, x, ... }
footholds.chunks = footholds.chunks or {} -- [chunkKey] = "queued" or true once built in full
footholds.coarse = footholds.coarse or {} -- [chunkKey] = "queued" or true once its coarse lines are in, a chunk built in full is true here too
footholds.queue = footholds.queue or {} -- chunk keys to build in full, nearest to whoever asked first
footholds.coarseQueue = footholds.coarseQueue or {} -- chunk keys to build coarse, only once the full queue's empty
footholds.worldIn = footholds.worldIn or {} -- [chunkKey] = "coarse" or "full", whose lines' world footholds are in buckets, built again those only add what's on something
footholds.hosts = footholds.hosts or {} -- [ent] = its host, see footholds.Host
footholds.heldBuckets = footholds.heldBuckets or {} -- [bucketKey] = { x, y, z, nx, ny, nz, host, x, ... }
footholds.heldChunks = footholds.heldChunks or {} -- [chunkKey] = true, it has footholds on something

local buckets = footholds.buckets
local chunks = footholds.chunks
local coarse = footholds.coarse
local queue = footholds.queue
local coarseQueue = footholds.coarseQueue
local worldIn = footholds.worldIn
local hosts = footholds.hosts
local heldBuckets = footholds.heldBuckets
local heldChunks = footholds.heldChunks

-- the chunk being built was lost with the old file's locals, and Request and RequestChunk never queue a "queued" one again
-- so whatever was waiting is forgotten, whoever wanted it asks again
for key, built in pairs( chunks ) do
    if built ~= true then chunks[key] = nil end

end
for key, built in pairs( coarse ) do
    if built ~= true then coarse[key] = nil end

end
table.Empty( queue )
table.Empty( coarseQueue )

local math_floor = math.floor

-- maps are ±16384, so these offsets keep every index positive
local function bucketKey( bx, by, bz )
    return ( bx + 128 ) + ( by + 128 ) * 256 + ( bz + 128 ) * 65536

end

--[[---
    footholds.ChunkKey
    @desc A number naming a chunk, for keying tables by chunk.
    @param cx number
    @param cy number
    @param cz number
    @return number
---]]
function footholds.ChunkKey( cx, cy, cz )
    return ( cx + 32 ) + ( cy + 32 ) * 64 + ( cz + 32 ) * 4096

end

--[[---
    footholds.ChunkCoords
    @desc The chunk a key names, ChunkKey backwards.
    @param key number
    @return number cx
    @return number cy
    @return number cz
---]]
function footholds.ChunkCoords( key )
    local cx = key % 64 - 32
    local cy = math_floor( key / 64 ) % 64 - 32
    local cz = math_floor( key / 4096 ) - 32
    return cx, cy, cz

end

--[[---
    footholds.ChunkAt
    @desc The chunk pos is in.
    @param pos Vector
    @return number cx
    @return number cy
    @return number cz
---]]
function footholds.ChunkAt( pos )
    return math_floor( pos.x / chunkSize ), math_floor( pos.y / chunkSize ), math_floor( pos.z / chunkSize )

end

local chunkKey = footholds.ChunkKey
local chunkCoords = footholds.ChunkCoords

local function addFoothold( pos, normal )
    local key = bucketKey( math_floor( pos.x / bucketSize ), math_floor( pos.y / bucketSize ), math_floor( pos.z / bucketSize ) )
    local bucket = buckets[key]
    if not bucket then
        bucket = {}
        buckets[key] = bucket

    end
    local n = #bucket
    bucket[n + 1] = pos.x
    bucket[n + 2] = pos.y
    bucket[n + 3] = pos.z
    bucket[n + 4] = normal.x
    bucket[n + 5] = normal.y
    bucket[n + 6] = normal.z

end

--[[------------------------------------
    Telling bodies
    whatever a body works out from footholds, support scores, a graph, is stale once they go
    hook.Add( "terminator_bigvehicle_footholds_gone", ... ) gets the box they were in, mins, maxs
    hook.Add( "terminator_bigvehicle_footholds_reset", ... ) means they could have changed anywhere, a cleanup or a rebuild, forget it all
    hook.Add( "terminator_bigvehicle_footholds_built", ... ) gets a chunk's key once it's built, and true when that was in full, for whatever waits on footholds
--------------------------------------]]

local function gone( mins, maxs )
    hook.Run( "terminator_bigvehicle_footholds_gone", mins, maxs )

end

local function reset()
    hook.Run( "terminator_bigvehicle_footholds_reset" )

end

--[[------------------------------------
    Ground that breaks
    a foothold on anything but the world is kept with its host, the thing it's on, and where that was
    broken or moved, its footholds are gone, checked lazily, the first search to reach them that tick
    nothing builds them again where it moved to, a breakable house's pieces only ever fall down
    a map cleanup builds the chunks they were in again, for what's on something, see Building
--------------------------------------]]

--[[---
    footholds.Host
    @desc Something a foot can stand on, and where it is now, for footholds.HostThere.
    @param hitEnt Entity, a trace's
    @return table or nil, nil for the world, and for what isn't ground, someone, a ragdoll, a body's own piece
---]]
function footholds.Host( hitEnt )
    if not IsValid( hitEnt ) or hitEnt:IsWorld() then return end
    if hitEnt:IsNPC() or hitEnt:IsPlayer() or hitEnt:IsNextBot() or hitEnt:IsRagdoll() then return end
    if hitEnt.bigVehicle_NoFootholds then return end

    return { ent = hitEnt, pos = hitEnt:GetPos(), forward = hitEnt:GetForward(), up = hitEnt:GetUp() }

end

--[[---
    footholds.HostThere
    @desc Whether host is still where it was, unbroken, see hostMovedDistance in sv_bigvehiclecfg.lua.
    @param host table, footholds.Host's
    @return bool
---]]
function footholds.HostThere( host )
    local ent = host.ent
    if not IsValid( ent ) then return false end

    local moved = footholdCfg.hostMovedDistance
    if ent:GetPos():DistToSqr( host.pos ) > moved * moved then return false end
    local within = math.cos( math.rad( footholdCfg.hostMovedDegrees ) )
    return ent:GetForward():Dot( host.forward ) >= within and ent:GetUp():Dot( host.up ) >= within

end

local function addHeldFoothold( chunk, hitEnt, pos, normal )
    local host = hosts[hitEnt]
    if not host then
        host = footholds.Host( hitEnt )
        if not host then return end
        host.mins, host.maxs = Vector( pos ), Vector( pos )
        hosts[hitEnt] = host

    end
    host.mins:SetUnpacked( math.min( host.mins.x, pos.x ), math.min( host.mins.y, pos.y ), math.min( host.mins.z, pos.z ) )
    host.maxs:SetUnpacked( math.max( host.maxs.x, pos.x ), math.max( host.maxs.y, pos.y ), math.max( host.maxs.z, pos.z ) )
    heldChunks[chunk] = true

    local key = bucketKey( math_floor( pos.x / bucketSize ), math_floor( pos.y / bucketSize ), math_floor( pos.z / bucketSize ) )
    local bucket = heldBuckets[key]
    if not bucket then
        bucket = {}
        heldBuckets[key] = bucket

    end
    local n = #bucket
    bucket[n + 1] = pos.x
    bucket[n + 2] = pos.y
    bucket[n + 3] = pos.z
    bucket[n + 4] = normal.x
    bucket[n + 5] = normal.y
    bucket[n + 6] = normal.z
    bucket[n + 7] = host

end

-- host broke or moved, its footholds are skipped from now on, they stay in heldBuckets till a cleanup
-- runs mid Gather, a footholds_gone hook that gathers would scramble the Gather it's inside
local function forgetHost( host )
    host.gone = true
    if hosts[host.ent] == host then hosts[host.ent] = nil end
    gone( host.mins, host.maxs )

end

--[[------------------------------------
    Glass
    a leg goes straight through glass, there are no footholds on it, and every trace that checks where a leg can go sees past it
    glass breaks, and footholds are kept for the whole map, one on a window outlived the window
    the leg should shatter what it goes through, the strider's do, see Contact in brutal combine's sv_stridersolid.lua
    the body still won't fit through a window, its own traces stop at glass
--------------------------------------]]

local mostPanes = 8 -- glass after glass, this many, then whatever's next counts, glass or not

--[[---
    footholds.GlassSmashingTrace
    @desc util.TraceLine as a leg that smashes glass sees the world, straight through it, the result is the first thing past it.
        Fraction is of the last stretch it traced, not the whole line, read HitPos instead.
    @param data table, util.TraceLine's, with output, its start is put back after
    @return table, data.output
---]]
function footholds.GlassSmashingTrace( data )
    local result = data.output
    util.TraceLine( data )
    if not result.Hit or result.MatType ~= MAT_GLASS then return result end

    local start = data.start
    local dir = data.endpos - start
    local length = dir:Length()
    dir:Div( length )
    local travelled = 0
    for _ = 1, mostPanes do
        local left = length - travelled
        if result.StartSolid then
            -- inside the pane, out the far side
            if result.AllSolid then break end
            travelled = travelled + left * result.FractionLeftSolid + 1

        elseif result.Hit and result.MatType == MAT_GLASS then
            -- 1 unit in, the next trace starts inside it
            travelled = travelled + left * result.Fraction + 1

        else
            break

        end
        if travelled >= length then
            result.Hit, result.HitPos, result.Fraction = false, Vector( data.endpos ), 1
            break

        end
        data.start = start + dir * travelled
        util.TraceLine( data )

    end
    data.start = start
    return result

end

--[[------------------------------------
    Building
--------------------------------------]]

local trResult = {}
local trData = {
    start = Vector( 0, 0, 0 ),
    endpos = Vector( 0, 0, 0 ),
    mask = MASK_SOLID_BRUSHONLY,
    output = trResult,
}

-- one lattice line, every surface it passes through the front of, for chunk
-- the opposite direction's line catches the backs
-- keepWorld false, the chunk's world footholds are already in, it only adds what's on something
local function traceLatticeLine( chunk, keepWorld, startPos, dir, length )
    local travelled = 0

    for _ = 1, maxHitsPerLine do
        if travelled >= length then return end

        trData.start = startPos + dir * travelled
        trData.endpos = startPos + dir * length
        util.TraceLine( trData )

        local left = length - travelled
        if trResult.StartSolid then
            if trResult.AllSolid then return end -- out in the void, or a solid block
            travelled = travelled + left * trResult.FractionLeftSolid + 1

        elseif trResult.Hit then
            -- displacements are one sided, hit from under, they'd read as a ceiling lying on the floor
            if not trResult.HitSky and trResult.MatType ~= MAT_GLASS and trResult.HitNormal:Dot( dir ) < 0 then
                if trResult.HitWorld then
                    if keepWorld then addFoothold( trResult.HitPos, trResult.HitNormal ) end

                else
                    addHeldFoothold( chunk, trResult.Entity, trResult.HitPos, trResult.HitNormal )

                end
            end
            -- 1 unit in, the next trace starts solid and skips to the far side
            travelled = travelled + left * trResult.Fraction + 1

        else
            return

        end
    end
end

-- the three axes, each with the two it's spread over
local lineAxes = {
    { along = Vector( 1, 0, 0 ), spreadA = Vector( 0, 1, 0 ), spreadB = Vector( 0, 0, 1 ) },
    { along = Vector( 0, 1, 0 ), spreadA = Vector( 1, 0, 0 ), spreadB = Vector( 0, 0, 1 ) },
    { along = Vector( 0, 0, 1 ), spreadA = Vector( 1, 0, 0 ), spreadB = Vector( 0, 1, 0 ) },
}

--[[------------------------------------
    Coarse
    a coarse build traces only the lines on every coarseEvery'th row each way, a quarter of them, see sv_bigvehiclecfg.lua
    for a first look somewhere nobody's standing yet, a route planning far ahead
    chunks[key] stays the full build's, so Request, and anyone standing there, never takes coarse for built
    built in full afterward, it only traces the lines the coarse build skipped
--------------------------------------]]

-- yields after every line, the tick hook decides when it's spent enough
-- full, every line the chunk doesn't have yet, otherwise only its coarse lines
local function buildChunk( key, full )
    local cx, cy, cz = chunkCoords( key )
    local chunkMin = Vector( cx * chunkSize, cy * chunkSize, cz * chunkSize )
    local every = footholdCfg.coarseEvery
    local coarseIn = coarse[key] == true
    local world = worldIn[key]

    for _, axis in ipairs( lineAxes ) do
        local along = axis.along
        local backwards = -along
        for a = 0, chunkCells - 1 do
            for b = 0, chunkCells - 1 do
                local coarseLine = a % every == 0 and b % every == 0
                if coarseLine and coarseIn then continue end
                if not coarseLine and not full then continue end

                local keepWorld = world ~= "full" and not ( coarseLine and world == "coarse" )
                local lineStart = chunkMin + axis.spreadA * ( a * cell ) + axis.spreadB * ( b * cell )
                traceLatticeLine( key, keepWorld, lineStart, along, chunkSize )
                traceLatticeLine( key, keepWorld, lineStart + along * chunkSize, backwards, chunkSize )
                coroutine.yield()

            end
        end
    end
end

local building -- { key, full, thread, again }, again, a cleanup came mid build, what's on something gets built over

-- full builds first, someone's standing there, coarse ones only once there are none
local function nextBuild()
    local key = table.remove( queue, 1 )
    if key then return { key = key, full = true, thread = coroutine.create( buildChunk ) } end

    while #coarseQueue > 0 do
        key = table.remove( coarseQueue, 1 )
        -- built in full since it was asked for, or asked for again after a cleanup
        if coarse[key] ~= true and chunks[key] ~= true then return { key = key, full = false, thread = coroutine.create( buildChunk ) } end

    end
end

-- done, the world's footholds are in, and what was on something, unless a cleanup came mid build
local function finishBuilding()
    local key, full = building.key, building.full
    if full then
        worldIn[key] = "full"

    elseif not worldIn[key] then
        worldIn[key] = "coarse"

    end

    local again = building.again
    building = nil
    if again then
        if full then
            chunks[key] = nil

        else
            coarse[key] = nil

        end
        return

    end

    if full then chunks[key] = true end
    coarse[key] = true
    hook.Run( "terminator_bigvehicle_footholds_built", key, full )

end

hook.Add( "Tick", "terminator_bigvehicle_buildfootholds", function()
    if not building and #queue == 0 and #coarseQueue == 0 then return end

    local giveUpAt = SysTime() + costCfg.buildSecondsPerTick
    while SysTime() < giveUpAt do
        if not building then
            building = nextBuild()
            if not building then return end

        end

        local ok, err = coroutine.resume( building.thread, building.key, building.full )
        if not ok then
            ErrorNoHaltWithStack( "bigvehicle footholds, chunk build failed: " .. tostring( err ) )
            building.again = false -- don't retry it forever
            finishBuilding()

        elseif coroutine.status( building.thread ) == "dead" then
            finishBuilding()

        end
    end
end )

--[[------------------------------------
    Asking
--------------------------------------]]

--[[---
    footholds.Request
    @desc Have the chunks within radius of pos built, nearest first.
    @param pos Vector
    @param radius number
    @return bool, true when they're all built already.
---]]
function footholds.Request( pos, radius )
    local allBuilt = true
    local x0, x1 = math_floor( ( pos.x - radius ) / chunkSize ), math_floor( ( pos.x + radius ) / chunkSize )
    local y0, y1 = math_floor( ( pos.y - radius ) / chunkSize ), math_floor( ( pos.y + radius ) / chunkSize )
    local z0, z1 = math_floor( ( pos.z - radius ) / chunkSize ), math_floor( ( pos.z + radius ) / chunkSize )

    for cx = x0, x1 do
        for cy = y0, y1 do
            for cz = z0, z1 do
                local key = chunkKey( cx, cy, cz )
                local state = chunks[key]
                if state == true then continue end

                allBuilt = false
                if state == "queued" then continue end

                chunks[key] = "queued"
                -- the chunk we're in jumps the queue, further ones wait their turn
                local inside = math_floor( pos.x / chunkSize ) == cx and math_floor( pos.y / chunkSize ) == cy and math_floor( pos.z / chunkSize ) == cz
                if inside then
                    table.insert( queue, 1, key )

                else
                    queue[#queue + 1] = key

                end
            end
        end
    end

    return allBuilt

end
footholds.Request = timing.Wrap( "footholds.Request", footholds.Request )

--[[---
    footholds.IsBuilt
    @desc Whether every chunk within radius of pos is built in full, Request without asking for anything.
    @param pos Vector
    @param radius number
    @return bool
---]]
function footholds.IsBuilt( pos, radius )
    for cx = math_floor( ( pos.x - radius ) / chunkSize ), math_floor( ( pos.x + radius ) / chunkSize ) do
        for cy = math_floor( ( pos.y - radius ) / chunkSize ), math_floor( ( pos.y + radius ) / chunkSize ) do
            for cz = math_floor( ( pos.z - radius ) / chunkSize ), math_floor( ( pos.z + radius ) / chunkSize ) do
                if chunks[chunkKey( cx, cy, cz )] ~= true then return false end

            end
        end
    end
    return true

end

--[[---
    footholds.ChunkLevel
    @desc How much of a chunk is built, see Coarse.
    @param key number, see ChunkKey
    @return string or nil, "full", "coarse", or nil when neither's done yet
---]]
function footholds.ChunkLevel( key )
    if chunks[key] == true then return "full" end
    if coarse[key] == true then return "coarse" end

end

--[[---
    footholds.RequestChunk
    @desc Have one chunk built, at the back of the queue, coarse ones behind every full one, see Coarse.
        terminator_bigvehicle_footholds_built says when it's done.
    @param key number, see ChunkKey
    @param full bool, false for a coarse build
---]]
function footholds.RequestChunk( key, full )
    -- built in full or queued to be, either covers a coarse build too
    if chunks[key] ~= nil then return end

    if full then
        chunks[key] = "queued"
        queue[#queue + 1] = key
        return

    end

    if coarse[key] ~= nil then return end
    coarse[key] = "queued"
    coarseQueue[#coarseQueue + 1] = key

end

-- what Gather is asked for, set as it starts, read by gatherBucket
local gatherX, gatherY, gatherZ, gatherMinSqr, gatherMaxSqr, gatherTick

-- whether host is still there, looked at once a tick, gone, it's forgotten then and there, see Ground that breaks
local function stillHeld( host )
    if host.gone then return false end
    if host.checked == gatherTick then return true end
    host.checked = gatherTick
    if footholds.HostThere( host ) then return true end
    forgetHost( host )
    return false

end

-- the footholds in bucket Gather wants, onto out after its first n numbers, returns n after them
-- stride 7 for heldBuckets, the 7th is the host
local function gatherBucket( bucket, stride, out, n )
    for k = 1, #bucket, stride do
        if stride == 7 and not stillHeld( bucket[k + 6] ) then continue end

        local dx, dy, dz = bucket[k] - gatherX, bucket[k + 1] - gatherY, bucket[k + 2] - gatherZ
        local distSqr = dx * dx + dy * dy + dz * dz
        if distSqr < gatherMinSqr or distSqr > gatherMaxSqr then continue end

        out[n + 1] = bucket[k]
        out[n + 2] = bucket[k + 1]
        out[n + 3] = bucket[k + 2]
        out[n + 4] = bucket[k + 3]
        out[n + 5] = bucket[k + 4]
        out[n + 6] = bucket[k + 5]
        n = n + 6

    end
    return n

end

--[[---
    footholds.Gather
    @desc Fill out with every foothold between minDist and maxDist of pos, six numbers each, x, y, z, nx, ny, nz.
        Only what's built, Request first. The world's, and what's on something still where it was.
    @param pos Vector
    @param minDist number
    @param maxDist number
    @param out table, reused, entries past the returned count are stale
    @return number, how many footholds, out holds 6 times this many numbers
---]]
function footholds.Gather( pos, minDist, maxDist, out )
    local px, py, pz = pos.x, pos.y, pos.z
    gatherX, gatherY, gatherZ = px, py, pz
    gatherMinSqr, gatherMaxSqr = minDist * minDist, maxDist * maxDist
    gatherTick = engine.TickCount()
    local n = 0

    for bx = math_floor( ( px - maxDist ) / bucketSize ), math_floor( ( px + maxDist ) / bucketSize ) do
        for by = math_floor( ( py - maxDist ) / bucketSize ), math_floor( ( py + maxDist ) / bucketSize ) do
            for bz = math_floor( ( pz - maxDist ) / bucketSize ), math_floor( ( pz + maxDist ) / bucketSize ) do
                local key = bucketKey( bx, by, bz )
                local held = heldBuckets[key]
                if held then n = gatherBucket( held, 7, out, n ) end
                local bucket = buckets[key]
                if bucket then n = gatherBucket( bucket, 6, out, n ) end

            end
        end
    end

    return n / 6

end

--[[------------------------------------
    Debugging
--------------------------------------]]

local debugGather = {}
local drawRadius = 600
local drawSeconds = 1.05 -- a hair past the second between draws, so nothing flickers

-- a short line out of every foothold near pos, along its normal
local function drawNear( pos )
    local count = footholds.Gather( pos, 0, drawRadius, debugGather )
    local color = Color( 255, 255, 255 )
    for i = 0, count - 1 do
        local k = i * 6
        local spot = Vector( debugGather[k + 1], debugGather[k + 2], debugGather[k + 3] )
        local normal = Vector( debugGather[k + 4], debugGather[k + 5], debugGather[k + 6] )
        -- floors green, walls yellow, ceilings red
        color.r = 255 * math.Clamp( 1 - normal.z, 0, 1 )
        color.g = 255 * math.Clamp( 1 + normal.z, 0, 1 )
        color.b = 0
        debugoverlay.Line( spot, spot + normal * 12, drawSeconds, color, true )

    end
end

timer.Create( "terminator_bigvehicle_footholds_debug", 1, 0, function()
    if not footholds.Debugging:GetBool() then return end

    for _, ply in ipairs( player.GetHumans() ) do
        drawNear( ply:GetPos() )

    end
end )

-- forget every chunk, for when the foothold code changes, the cache outlives autorefresh
concommand.Add( "terminator_bigvehicle_rebuildfootholds", function( ply )
    if IsValid( ply ) and not ply:IsAdmin() then return end
    table.Empty( buckets )
    table.Empty( chunks )
    table.Empty( coarse )
    table.Empty( queue )
    table.Empty( coarseQueue )
    table.Empty( worldIn )
    table.Empty( hosts )
    table.Empty( heldBuckets )
    table.Empty( heldChunks )
    building = nil
    reset()

end )

-- the cleanup put back everything that broke, as new entities, the chunks they were in are built again for what's on something
-- coarse and full alike, they're unbuilt till someone asks again
hook.Add( "PostCleanupMap", "terminator_bigvehicle_footholds", function()
    for key in pairs( heldChunks ) do
        if chunks[key] == true then chunks[key] = nil end
        if coarse[key] == true then coarse[key] = nil end

    end
    if building then building.again = true end
    table.Empty( hosts )
    table.Empty( heldBuckets )
    table.Empty( heldChunks )
    reset()

end )
