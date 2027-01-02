terminator_Extras = terminator_Extras or {}

-- every surface a body's foot could go, floors, walls and ceilings alike
-- lines are traced along all three axes, both ways, on a lattice, every hit is a surface point
-- built in chunks, only where a body asks, a few ms a tick, then kept till nobody's used it in a while, see Forgetting, and Ground nobody uses
--
-- surfacePoints.Request( pos, 600 ) -- true once everything within 600 of pos is built, queues it otherwise
-- local count = surfacePoints.Gather( pos, 150, 500, out ) -- out is x, y, z, nx, ny, nz, then the next
-- surfacePoints.AddConsumer( ent, pos ) -- every think, what's near it gets built first, see Who it's for
-- surfacePoints.RequestChunk( surfacePoints.ChunkKey( surfacePoints.ChunkAt( pos ) ), false ) -- a coarse look at one chunk, for planning far ahead, see Coarse
--
-- nothing here knows who's climbing, any body that stands on surfaces can ask
-- a body's own pieces set ENT.bigVehicle_NoSurfacePoints, so a foot never lands on its own leg
-- whatever a body works out from surface points, it forgets when they go, see Telling bodies
--
-- on the world, and what's built to stay put, the map's own big pieces and anything frozen, see surfacePoints.Steppable
-- a loose prop is looked through, never stood on, whoever plants a foot traces again, live, and lands on props too
-- the world's never go stale, ones on anything else, a door, a frozen prop, a bridge, go when it breaks or moves, see Ground that breaks
-- every trace deciding where a body can go should see the same, surfacePoints.SolidTrace, see What's solid
-- never on a window, legs go through it, see Windows
local surfacePoints = terminator_Extras.bigVehicleSurfacePoints or {}
terminator_Extras.bigVehicleSurfacePoints = surfacePoints
local cfg = terminator_Extras.bigVehicleCfg
local costCfg = cfg.Cost
local surfacePointCfg = cfg.SurfacePoint
local idleCfg = cfg.Idle
local unusedCfg = cfg.Unused

local timing = terminator_Extras.bigVehicleTiming
local thinking = terminator_Extras.bigVehicleThinking
local regions = terminator_Extras.regions

surfacePoints.Debugging = CreateConVar( "terminator_bigvehicle_debug_surfacepoints", "0", { FCVAR_NONE }, "Draw the built surface points near each player?" )

-- the lattice spacing, a body's own nodes can sit on it too, the strider's do
-- the routes count their chunks and spots in these cells, see sv_routes.lua
surfacePoints.Cell = 35

local cell = surfacePoints.Cell
local chunkCells = 30
local chunkSize = cell * chunkCells
assert( chunkCells % surfacePointCfg.coarseEvery == 0, "bigvehicle surface points, coarseEvery has to divide a chunk's " .. chunkCells .. " cells" )

-- how big a chunk is, a cube from cx * ChunkSize, built and asked for whole
surfacePoints.ChunkSize = chunkSize
-- surface points are stored in buckets this big, so a reach sized query only reads a few
local bucketSize = cell * 4

-- a line stops at most this many times, a wall of thin brushes shouldn't hang the builder
local maxHitsPerLine = 16

-- built chunks and their surface points outlive autorefresh, they're expensive and the world doesn't change
surfacePoints.buckets = surfacePoints.buckets or {} -- [bucketKey] = { x, y, z, nx, ny, nz, x, ... }
surfacePoints.chunks = surfacePoints.chunks or {} -- [chunkKey] = "queued" or true once built in full
surfacePoints.coarse = surfacePoints.coarse or {} -- [chunkKey] = "queued" or true once its coarse lines are in, a chunk built in full is true here too
surfacePoints.queue = surfacePoints.queue or {} -- chunk keys to build in full, nearest to a consumer first, see Who it's for
surfacePoints.coarseQueue = surfacePoints.coarseQueue or {} -- chunk keys to build coarse, only once the full queue's empty
surfacePoints.worldIn = surfacePoints.worldIn or {} -- [chunkKey] = "coarse" or "full", whose lines' world surface points are in buckets, built again those only add what's on something
surfacePoints.hosts = surfacePoints.hosts or {} -- [ent] = its host, see surfacePoints.Host
surfacePoints.heldBuckets = surfacePoints.heldBuckets or {} -- [bucketKey] = { x, y, z, nx, ny, nz, host, x, ... }
surfacePoints.heldChunks = surfacePoints.heldChunks or {} -- [chunkKey] = true, it has surface points on something
surfacePoints.dirtyBuckets = surfacePoints.dirtyBuckets or {} -- [bucketKey] = true, heldBuckets with a gone host's surface points still in, see Ground that breaks
surfacePoints.refreshQueue = surfacePoints.refreshQueue or {} -- chunk keys to look over again for what's been frozen since, see surfacePoints.Refresh
surfacePoints.refreshedAt = surfacePoints.refreshedAt or {} -- [chunkKey] = CurTime() it was last asked to
surfacePoints.usedAt = surfacePoints.usedAt or {} -- [chunkKey] = CurTime() it was last used, see Ground nobody uses
surfacePoints.askedAt = surfacePoints.askedAt or nil -- CurTime() a body last asked for ground, nil when nobody has since it was all forgotten
surfacePoints.thinned = surfacePoints.thinned or false -- it's all gone back to coarse, or is on its way, and nobody's asked since
surfacePoints.thinning = surfacePoints.thinning or false -- on its way, nothing's built till it's done
surfacePoints.buildSerial = surfacePoints.buildSerial or 0 -- which build this is, a host notes the build that put its surface points in each chunk, kept with hosts, see surfacePoints.Refresh

local buckets = surfacePoints.buckets
local chunks = surfacePoints.chunks
local coarse = surfacePoints.coarse
local queue = surfacePoints.queue
local coarseQueue = surfacePoints.coarseQueue
local worldIn = surfacePoints.worldIn
local hosts = surfacePoints.hosts
local heldBuckets = surfacePoints.heldBuckets
local heldChunks = surfacePoints.heldChunks
local dirtyBuckets = surfacePoints.dirtyBuckets
local refreshQueue = surfacePoints.refreshQueue
local refreshedAt = surfacePoints.refreshedAt
local usedAt = surfacePoints.usedAt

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
table.Empty( refreshQueue )

local math_floor = math.floor
local bit_band = bit.band

-- maps are ±16384, so these offsets keep every index positive
local function bucketKey( bx, by, bz )
    return ( bx + 128 ) + ( by + 128 ) * 256 + ( bz + 128 ) * 65536

end

--[[---
    surfacePoints.ChunkKey
    @desc A number naming a chunk, for keying tables by chunk.
    @param cx number
    @param cy number
    @param cz number
    @return number
---]]
function surfacePoints.ChunkKey( cx, cy, cz )
    return ( cx + 32 ) + ( cy + 32 ) * 64 + ( cz + 32 ) * 4096

end

--[[---
    surfacePoints.ChunkCoords
    @desc The chunk a key names, ChunkKey backwards.
    @param key number
    @return number cx
    @return number cy
    @return number cz
---]]
function surfacePoints.ChunkCoords( key )
    local cx = key % 64 - 32
    local cy = math_floor( key / 64 ) % 64 - 32
    local cz = math_floor( key / 4096 ) - 32
    return cx, cy, cz

end

--[[---
    surfacePoints.ChunkAt
    @desc The chunk pos is in.
    @param pos Vector
    @return number cx
    @return number cy
    @return number cz
---]]
function surfacePoints.ChunkAt( pos )
    return math_floor( pos.x / chunkSize ), math_floor( pos.y / chunkSize ), math_floor( pos.z / chunkSize )

end

local chunkKey = surfacePoints.ChunkKey
local chunkCoords = surfacePoints.ChunkCoords

local function addSurfacePoint( pos, normal )
    local x, y, z = pos:Unpack()
    local key = bucketKey( math_floor( x / bucketSize ), math_floor( y / bucketSize ), math_floor( z / bucketSize ) )
    local bucket = buckets[key]
    if not bucket then
        bucket = {}
        buckets[key] = bucket

    end
    local n = #bucket
    bucket[n + 1] = x
    bucket[n + 2] = y
    bucket[n + 3] = z
    bucket[n + 4], bucket[n + 5], bucket[n + 6] = normal:Unpack()

end

--[[------------------------------------
    Telling bodies
    whatever a body works out from surface points, support scores, a graph, is stale once they change
    hook.Add( "terminator_bigvehicle_surfacepoints_changed", ... ) gets the box they went from, or came to, mins, maxs
    hook.Add( "terminator_bigvehicle_surfacepoints_reset", ... ) means they could have changed anywhere, a cleanup or a rebuild, forget it all
    hook.Add( "terminator_bigvehicle_surfacepoints_built", ... ) gets a chunk's key once it's built, and true when that was in full, for whatever waits on surface points
    hook.Add( "terminator_bigvehicle_surfacepoints_forgotten", ... ) gets the box of a chunk nobody used, mins, maxs, nothing there changed, it's only not kept any more
--------------------------------------]]

local function changed( mins, maxs )
    hook.Run( "terminator_bigvehicle_surfacepoints_changed", mins, maxs )

end

local function reset()
    hook.Run( "terminator_bigvehicle_surfacepoints_reset" )

end

--[[------------------------------------
    Ground that breaks
    a surface point on anything but the world is kept with its host, the thing it's on, and where that was
    broken, removed or moved, its surface points are gone, checked lazily, the first search to reach them that tick, and freed the tick after
    nothing builds them again where it moved to, or finds what's been frozen since, a body getting nowhere asks, see surfacePoints.Refresh
    a map cleanup builds the chunks they were in again, for what's on something, see Building
--------------------------------------]]

-- not the world, it isn't held by anything, nor someone, a ragdoll, a body's own piece
local function couldHold( ent )
    if not IsValid( ent ) or ent:IsWorld() then return false end
    if ent:IsNPC() or ent:IsPlayer() or ent:IsNextBot() or ent:IsRagdoll() then return false end
    return not ent.bigVehicle_NoSurfacePoints

end

--[[---
    surfacePoints.Steppable
    @desc Whether ent is ground surface points go on, built to stay put. Anything frozen.
        Loose, only the map's big pieces, its heavy bridges, see looseMapEntityMinSize, a barrel's looked through.
    @param ent Entity
    @return bool, false for the world too, it isn't held by anything
---]]
function surfacePoints.Steppable( ent )
    if not couldHold( ent ) then return false end

    local physObj = ent:GetPhysicsObject()
    if not IsValid( physObj ) or not physObj:IsMotionEnabled() then return true end
    if ent:MapCreationID() == -1 then return false end
    local size = ent:OBBMaxs() - ent:OBBMins()
    return math.max( size.x, size.y, size.z ) >= surfacePointCfg.looseMapEntityMinSize

end

--[[---
    surfacePoints.Host
    @desc Something a foot can be on, and where it is now, for surfacePoints.HostThere.
        A loose prop too, a planted foot lets go when it rolls away, only surface points need surfacePoints.Steppable.
    @param hitEnt Entity, a trace's
    @return table or nil, nil for the world, and for what isn't ground, someone, a ragdoll, a body's own piece
---]]
function surfacePoints.Host( hitEnt )
    if not couldHold( hitEnt ) then return end
    return { ent = hitEnt, pos = hitEnt:GetPos(), forward = hitEnt:GetForward(), up = hitEnt:GetUp() }

end

--[[---
    surfacePoints.HostThere
    @desc Whether host is still where it was, unbroken, see hostMovedDistance in sv_bigvehiclecfg.lua.
        Not whether it's still frozen, a physics object's no free ask, a loose prop moves soon enough.
    @param host table, surfacePoints.Host's
    @return bool
---]]
function surfacePoints.HostThere( host )
    local ent = host.ent
    if not IsValid( ent ) then return false end

    local moved = surfacePointCfg.hostMovedDistance
    if ent:GetPos():DistToSqr( host.pos ) > moved * moved then return false end
    local within = math.cos( math.rad( surfacePointCfg.hostMovedDegrees ) )
    return ent:GetForward():Dot( host.forward ) >= within and ent:GetUp():Dot( host.up ) >= within

end

-- host broke, moved or was removed, its surface points are skipped from now on, and taken out of heldBuckets next tick
-- can run mid Gather, a surfacepoints_changed hook that gathers would scramble the Gather it's inside, and so would taking them out now
local function forgetHost( host )
    if host.gone then return end
    host.gone = true
    if hosts[host.ent] == host then hosts[host.ent] = nil end
    for key in pairs( host.buckets ) do dirtyBuckets[key] = true end
    changed( host.mins, host.maxs )

end

-- a gone host's surface points out of its buckets, never mid Gather, see forgetHost
hook.Add( "Tick", "terminator_bigvehicle_compactsurfacepoints", function()
    if not next( dirtyBuckets ) then return end

    for key in pairs( dirtyBuckets ) do
        dirtyBuckets[key] = nil
        local bucket = heldBuckets[key]
        if not bucket then continue end

        local n = 0
        for k = 1, #bucket, 7 do
            if bucket[k + 6].gone then continue end
            if n ~= k - 1 then
                for j = 0, 6 do bucket[n + 1 + j] = bucket[k + j] end

            end
            n = n + 7

        end
        for k = #bucket, n + 1, -1 do bucket[k] = nil end
        if n == 0 then heldBuckets[key] = nil end

    end
end )

--[[------------------------------------
    Windows
    a leg goes straight through a window, there are no surface points on it, and every trace that checks where a leg can go sees past it
    windows break, and surface points are kept for the whole map, one on a window outlived it
    only the ones that break, the world's own glass is ground like any wall, whole buildings on gm_bigcity are one block of it
    the leg should shatter what it goes through, the strider's do, see Contact in brutal combine's sv_stridersolid.lua
    the body still won't fit through a window, its own traces stop at glass
--------------------------------------]]

local mostPanes = 8 -- window after window, this many, then whatever's next counts, window or not

--[[---
    surfacePoints.IsWindow
    @desc Whether thing's a pane of glass that breaks, the world's own glass isn't.
    @param thing Entity, valid
    @return bool
---]]
function surfacePoints.IsWindow( thing )
    local class = thing:GetClass()
    return class == "func_breakable_surf" or class == "func_breakable" and thing:GetMaterialType() == MAT_GLASS

end

local function hitWindow( tr )
    return tr.Hit and tr.MatType == MAT_GLASS and not tr.HitWorld and IsValid( tr.Entity ) and surfacePoints.IsWindow( tr.Entity )

end

--[[---
    surfacePoints.GlassSmashingTrace
    @desc util.TraceLine as a leg that smashes windows sees the world, straight through them, the result is the first thing past it.
        Fraction is of the last stretch it traced, not the whole line, read HitPos instead.
    @param data table, util.TraceLine's, with output, its start is put back after
    @return table, data.output
---]]
function surfacePoints.GlassSmashingTrace( data )
    local result = data.output
    util.TraceLine( data )
    if not hitWindow( result ) then return result end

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

        elseif hitWindow( result ) then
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
    What's solid
    every trace that decides where a body can go sees what surface points stand on, the world and what's surfacePoints.Steppable
    a loose prop's looked through, it'd be swatted aside, players, npcs and nextbots too, the collision group skips them
    local result = surfacePoints.SolidTrace( trData, util.TraceHull ) -- trData.mask = surfacePoints.SolidMask, collisiongroup = surfacePoints.SolidGroup, with an output, no filter
--------------------------------------]]

-- props are only hit by masks with CONTENTS_MONSTER, a brush only mask sees the world and brush entities alone
-- CONTENTS_ORIGIN is only ever on brushes while a map compiles, it hits nothing, it marks the trace as a surface points one
-- a body's own pieces let it through by that, so they're never in its way, see the TestCollision of Brutal Combine's brutalcombine_strider_part.lua
surfacePoints.SolidMask = bit.bor( MASK_SOLID, CONTENTS_ORIGIN )
surfacePoints.SolidGroup = COLLISION_GROUP_DEBRIS -- traces with this skip players, npcs and nextbots, still hit props

-- surfacePoints.Steppable's answers, asked again after steppableRecheckSeconds, a physics object's no free ask
local steppableAnswer = {} -- [ent] = bool
local steppableAskedAt = {} -- [ent] = CurTime()

-- a live host stays steppable, frozen or not, until it moves, as its surface points do
local function steppableLately( ent )
    if hosts[ent] then return true end

    local now = CurTime()
    local askedAt = steppableAskedAt[ent]
    if askedAt and now - askedAt < surfacePointCfg.steppableRecheckSeconds then return steppableAnswer[ent] end

    local answer = surfacePoints.Steppable( ent )
    steppableAnswer[ent] = answer
    steppableAskedAt[ent] = now
    return answer

end

local solidFilter = {}
local mostLoose = 8 -- loose things on one trace, then whatever's next counts, loose or not

--[[---
    surfacePoints.SolidTrace
    @desc A trace that only stops at what surface points stand on, straight through anything loose.
    @param data table, the trace's, mask surfacePoints.SolidMask, collisiongroup surfacePoints.SolidGroup, with output, and no filter, it uses its own
    @param traceFn function or nil, util.TraceLine when nil, util.TraceHull, surfacePoints.GlassSmashingTrace
    @return table, data.output
---]]
function surfacePoints.SolidTrace( data, traceFn )
    traceFn = traceFn or util.TraceLine
    local result = data.output
    traceFn( data )

    local filtering = false
    for _ = 1, mostLoose do
        local hitEnt = result.Entity
        if not ( result.Hit or result.StartSolid ) or result.HitWorld or not IsValid( hitEnt ) then break end
        if steppableLately( hitEnt ) then break end

        if not filtering then
            table.Empty( solidFilter )
            data.filter = solidFilter
            filtering = true

        end
        solidFilter[#solidFilter + 1] = hitEnt
        traceFn( data )

    end
    if filtering then data.filter = nil end
    -- the work's every loose thing it traced again past
    if timing.On and filtering then timing.Work( "SolidTrace", #solidFilter ) end
    return result

end
surfacePoints.SolidTrace = timing.Wrap( "SolidTrace", surfacePoints.SolidTrace )

--[[------------------------------------
    Building
    a line traces past everything that isn't the world, a filter grows as it goes
    what's loose stays filtered for the chunk, what's steppable for the rest of the line, once its front face is in
    FractionLeftSolid is only the world's, a line inside anything else crept through it a unit a trace, and lost what was past it
--------------------------------------]]

local filter = {} -- the lines' trace filter
local filtered = {} -- [ent] = "chunk", loose, or "line", passed on this line

local trResult = {}
local trData = {
    start = Vector( 0, 0, 0 ),
    endpos = Vector( 0, 0, 0 ),
    mask = surfacePoints.SolidMask,
    collisiongroup = surfacePoints.SolidGroup,
    filter = filter,
    output = trResult,
}

local refreshing = false -- the build is surfacePoints.Refresh's, it only adds what's new

local function filterOut( ent, forChunk )
    filter[#filter + 1] = ent
    filtered[ent] = forChunk and "chunk" or "line"

end

-- the line's own off the filter, from its first after the chunk's first n
local function endLine( n )
    for i = n + 1, #filter do
        local ent = filter[i]
        filter[i] = nil
        if filtered[ent] == "chunk" then
            n = n + 1
            filter[n] = ent

        else
            filtered[ent] = nil

        end
    end
end

local addedAny = false -- the build put a surface point on something

local function addHeldSurfacePoint( chunk, hitEnt, pos, normal )
    local host = hosts[hitEnt]
    if not host then
        host = surfacePoints.Host( hitEnt )
        if not host then return end
        host.mins, host.maxs = Vector( pos ), Vector( pos )
        host.buckets = {} -- [bucketKey] = true, where its surface points are, freed from when it's gone
        host.builtIn = {} -- [chunkKey] = the surfacePoints.buildSerial that put them there
        hosts[hitEnt] = host

    end
    host.mins:SetUnpacked( math.min( host.mins.x, pos.x ), math.min( host.mins.y, pos.y ), math.min( host.mins.z, pos.z ) )
    host.maxs:SetUnpacked( math.max( host.maxs.x, pos.x ), math.max( host.maxs.y, pos.y ), math.max( host.maxs.z, pos.z ) )
    host.builtIn[chunk] = surfacePoints.buildSerial
    heldChunks[chunk] = true
    addedAny = true

    local key = bucketKey( math_floor( pos.x / bucketSize ), math_floor( pos.y / bucketSize ), math_floor( pos.z / bucketSize ) )
    local bucket = heldBuckets[key]
    if not bucket then
        bucket = {}
        heldBuckets[key] = bucket

    end
    host.buckets[key] = true
    local n = #bucket
    bucket[n + 1] = pos.x
    bucket[n + 2] = pos.y
    bucket[n + 3] = pos.z
    bucket[n + 4] = normal.x
    bucket[n + 5] = normal.y
    bucket[n + 6] = normal.z
    bucket[n + 7] = host

end

-- a refresh only adds what the chunk's earlier builds didn't, a host still there whose surface points here are in is passed by
local function alreadyIn( chunk, hitEnt )
    if not refreshing then return false end
    local host = hosts[hitEnt]
    if not host then return false end
    local builtBy = host.builtIn[chunk]
    if not builtBy or builtBy == surfacePoints.buildSerial then return false end
    if surfacePoints.HostThere( host ) then return true end
    forgetHost( host ) -- moved and frozen again, a fresh host takes its place
    return false

end

-- the outside of the map is marked solid, but there's no brushes out there, a line sails through it and hits the backs of the map's walls
-- over a quarter of gm_construct_backrooms' surface points were out there
local function inMap( pos )
    return bit_band( util.PointContents( pos ), CONTENTS_SOLID ) == 0

end

local midStretch = Vector( 0, 0, 0 )

-- whether the open stretch of line between two points is in the map
-- its middle, the ends can sit exactly on a wall, and read as solid
local function stretchInMap( from, to )
    midStretch:Set( from )
    midStretch:Add( to )
    midStretch:Mul( 0.5 )
    return inMap( midStretch )

end

-- one lattice line, every surface it passes through the front of, for chunk
-- the opposite direction's line catches the backs
-- keepWorld false, the chunk's world surface points are already in, it only adds what's on something
-- in plain numbers, a chunk's thousands of lines, a new Vector for each end of each trace was garbage by the megabyte
local function traceLatticeLine( chunk, keepWorld, startPos, dir, length )
    local startX, startY, startZ = startPos:Unpack()
    local dirX, dirY, dirZ = dir:Unpack()
    local from = trData.start
    trData.endpos:SetUnpacked( startX + dirX * length, startY + dirY * length, startZ + dirZ * length )
    local travelled = 0
    local hits = 0
    local mapStretch -- whether the stretch it's on is in the map, nil till something's hit, only a wall ends one
    local chunkFiltered = #filter

    while hits < maxHitsPerLine and travelled < length do
        from:SetUnpacked( startX + dirX * travelled, startY + dirY * travelled, startZ + dirZ * travelled )
        util.TraceLine( trData )

        -- anything but the world, filtered and the same stretch traced again, nothing past it is lost
        local hitEnt = trResult.Entity
        if ( trResult.Hit or trResult.StartSolid ) and not trResult.HitWorld and IsValid( hitEnt ) then
            if filtered[hitEnt] then break end -- the filter didn't take, rather than trace it forever

            local steppable = steppableLately( hitEnt )
            if steppable and not trResult.StartSolid and not trResult.HitSky and not hitWindow( trResult ) and trResult.HitNormal:Dot( dir ) < 0 and not alreadyIn( chunk, hitEnt ) then
                if mapStretch == nil then mapStretch = stretchInMap( from, trResult.HitPos ) end
                if mapStretch then addHeldSurfacePoint( chunk, hitEnt, trResult.HitPos, trResult.HitNormal ) end

            end
            filterOut( hitEnt, not steppable )
            continue

        end
        hits = hits + 1

        local left = length - travelled
        if trResult.StartSolid then
            if trResult.AllSolid then break end -- solid the rest of the way
            travelled = travelled + left * trResult.FractionLeftSolid + 1

        elseif trResult.Hit then
            -- displacements are one sided, hit from under, they'd read as a ceiling lying on the floor
            local hitWorld = keepWorld and trResult.HitWorld and not trResult.HitSky
            if hitWorld and trResult.HitNormal:Dot( dir ) < 0 then
                if mapStretch == nil then mapStretch = stretchInMap( from, trResult.HitPos ) end
                if mapStretch then addSurfacePoint( trResult.HitPos, trResult.HitNormal ) end

            end
            -- 1 unit in, the next trace starts solid and skips to the far side
            travelled = travelled + left * trResult.Fraction + 1
            mapStretch = nil

        else
            break

        end
    end
    endLine( chunkFiltered )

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

local mapCheckEvery = 70 -- has to divide chunkSize, so both ends of the chunk get checked, a gap thinner than this can be missed
local checkPos = Vector( 0, 0, 0 )

-- whether any of the chunk's in the map, bodies ask for what's around them, the void past the walls too
-- a chunk with none of it would trace thousands of lines to find nothing
local function anyMapIn( chunkMin )
    local minX, minY, minZ = chunkMin:Unpack()
    for x = 0, chunkSize, mapCheckEvery do
        for y = 0, chunkSize, mapCheckEvery do
            for z = 0, chunkSize, mapCheckEvery do
                checkPos:SetUnpacked( minX + x, minY + y, minZ + z )
                if inMap( checkPos ) then return true end

            end
        end
        coroutine.yield()

    end
    return false

end

local lineStart = Vector( 0, 0, 0 )

-- yields after every line, the tick hook decides when it's spent enough
-- full, every line the chunk doesn't have yet, otherwise only its coarse lines
-- refresh, every line, for what's on something it doesn't have yet, see surfacePoints.Refresh
local function buildChunk( key, full, refresh )
    local cx, cy, cz = chunkCoords( key )
    local chunkMin = Vector( cx * chunkSize, cy * chunkSize, cz * chunkSize )
    local minX, minY, minZ = chunkMin:Unpack()
    local every = surfacePointCfg.coarseEvery
    local coarseIn = coarse[key] == true
    local world = worldIn[key]
    surfacePoints.buildSerial = surfacePoints.buildSerial + 1
    refreshing = refresh
    addedAny = false
    table.Empty( filter )
    table.Empty( filtered )
    if not anyMapIn( chunkMin ) then return end -- it still counts as built, or it'd be asked for forever

    for _, axis in ipairs( lineAxes ) do
        local along = axis.along
        local backwards = -along
        local farSide = along * chunkSize
        local aX, aY, aZ = axis.spreadA:Unpack()
        local bX, bY, bZ = axis.spreadB:Unpack()
        for a = 0, chunkCells - 1 do
            for b = 0, chunkCells - 1 do
                local coarseLine = a % every == 0 and b % every == 0
                if not refresh then
                    if coarseLine and coarseIn then continue end
                    if not coarseLine and not full then continue end

                end

                local keepWorld = not refresh and world ~= "full" and not ( coarseLine and world == "coarse" )
                local outA, outB = a * cell, b * cell
                lineStart:SetUnpacked( minX + aX * outA + bX * outB, minY + aY * outA + bY * outB, minZ + aZ * outA + bZ * outB )
                traceLatticeLine( key, keepWorld, lineStart, along, chunkSize )
                lineStart:Add( farSide )
                traceLatticeLine( key, keepWorld, lineStart, backwards, chunkSize )
                coroutine.yield()

            end
        end
    end
end

local building -- { key, full, refresh, thread, again }, full is nil for a refresh, again, a cleanup came mid build, what's on something gets built over

-- refreshes first, a body's stuck there, then full builds, someone's standing there, coarse ones only once there are none
local function nextBuild()
    while #refreshQueue > 0 do
        local key = table.remove( refreshQueue, 1 )
        if chunks[key] == true then return { key = key, refresh = true, thread = coroutine.create( buildChunk ) } end

    end

    local key = table.remove( queue, 1 )
    if key then return { key = key, full = true, thread = coroutine.create( buildChunk ) } end

    while #coarseQueue > 0 do
        key = table.remove( coarseQueue, 1 )
        -- built in full since it was asked for, or asked for again after a cleanup
        if coarse[key] ~= true and chunks[key] ~= true then return { key = key, full = false, thread = coroutine.create( buildChunk ) } end

    end
end

-- done, the world's surface points are in, and what was on something, unless a cleanup came mid build
local function finishBuilding()
    local key, full = building.key, building.full
    if building.refresh then
        local again = building.again
        building = nil
        if again or not addedAny then return end

        local cx, cy, cz = chunkCoords( key )
        local mins = Vector( cx * chunkSize, cy * chunkSize, cz * chunkSize )
        changed( mins, mins + Vector( chunkSize, chunkSize, chunkSize ) )
        return

    end

    usedAt[key] = CurTime()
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
    hook.Run( "terminator_bigvehicle_surfacepoints_built", key, full )

end

--[[------------------------------------
    Forgetting
    nobody's asked for ground in a while, it's let go in steps, see Idle in sv_bigvehiclecfg.lua
    the builds pause, then every full chunk goes back to coarse, then it's all dropped
    coarse, the routes over it are kept, they're what takes longest to build, a body back in time only fills its surface points in
--------------------------------------]]

--[[---
    surfacePoints.Wanted
    @desc Whether a body's asked for ground lately, the builders only start something new while one has.
    @return bool
---]]
function surfacePoints.Wanted()
    local askedAt = surfacePoints.askedAt
    return askedAt ~= nil and CurTime() - askedAt < idleCfg.pauseBuildsAfter

end

-- whether a coarse line made this surface point, two of its coordinates are the line's own, the third's where it hit
local function onCoarseLine( x, y, z )
    local step = cell * surfacePointCfg.coarseEvery
    local on = 0
    -- a hit stops 0.03 short of a surface, so one that's on the lattice by luck isn't counted
    if ( x + 0.01 ) % step < 0.02 then on = on + 1 end
    if ( y + 0.01 ) % step < 0.02 then on = on + 1 end
    if ( z + 0.01 ) % step < 0.02 then on = on + 1 end
    return on >= 2

end

-- every bucket in from down to its coarse surface points, a yield a bucket
-- into new tables, emptying a table's end doesn't give its memory back
local function thinBuckets( from, stride )
    for key, bucket in pairs( from ) do
        local kept = {}
        local n = 0
        for k = 1, #bucket, stride do
            if not onCoarseLine( bucket[k], bucket[k + 1], bucket[k + 2] ) then continue end
            for j = 0, stride - 1 do kept[n + 1 + j] = bucket[k + j] end
            n = n + stride

        end
        from[key] = n > 0 and kept or nil
        coroutine.yield()

    end
end

local function thinAll()
    thinBuckets( buckets, 6 )
    thinBuckets( heldBuckets, 7 )

end

-- a reload lost the thread, thinning what's already thin changes nothing, so it starts over
local thinThread = surfacePoints.thinning and coroutine.create( thinAll ) or nil

-- never mid build, that chunk's lines are half in, and nothing says which
local function startThinning()
    table.Empty( chunks )
    for key, built in pairs( coarse ) do
        if built ~= true then coarse[key] = nil end

    end
    for key in pairs( worldIn ) do worldIn[key] = "coarse" end
    table.Empty( queue )
    table.Empty( coarseQueue )
    table.Empty( refreshQueue )
    surfacePoints.thinned = true
    surfacePoints.thinning = true
    thinThread = coroutine.create( thinAll )

end

local function thinSome()
    local ok, err = coroutine.resume( thinThread )
    if ok and coroutine.status( thinThread ) ~= "dead" then return end
    if not ok then ErrorNoHaltWithStack( "bigvehicle surface points, thinning failed: " .. tostring( err ) ) end
    surfacePoints.thinning = false
    thinThread = nil

end

--[[---
    surfacePoints.ForgetAll
    @desc Drops every surface point, and has everyone drop what they worked out from them, the routes too. Whoever still needs them asks again.
---]]
function surfacePoints.ForgetAll()
    table.Empty( buckets )
    table.Empty( chunks )
    table.Empty( coarse )
    table.Empty( queue )
    table.Empty( coarseQueue )
    table.Empty( worldIn )
    table.Empty( hosts )
    table.Empty( heldBuckets )
    table.Empty( heldChunks )
    table.Empty( dirtyBuckets )
    table.Empty( refreshQueue )
    table.Empty( refreshedAt )
    table.Empty( usedAt )
    building = nil
    surfacePoints.thinned = false
    surfacePoints.thinning = false
    thinThread = nil
    reset()

end

timer.Create( "terminator_bigvehicle_surfacepoints_forget", 10, 0, function()
    local askedAt = surfacePoints.askedAt
    if not askedAt then return end

    local idle = CurTime() - askedAt
    if idle >= idleCfg.forgetAfter then
        surfacePoints.ForgetAll()
        surfacePoints.askedAt = nil

    elseif idle >= idleCfg.thinAfter and not surfacePoints.thinned and not building then
        startThinning()

    end
end )

-- someone's back, what moved while nobody was gathering went unnoticed, and the routes still go over it
local function checkHosts()
    for _, host in pairs( hosts ) do
        if not surfacePoints.HostThere( host ) then forgetHost( host ) end

    end
end

--[[------------------------------------
    Who it's for
    what's asked for is built nearest to a consumer first, a body, or somewhere a route's waiting on, the routes' chunks too
    Request doesn't add one, scoring a far off route spot calls it as well, every chunk built would pull in the ones round it
--------------------------------------]]

-- kept through autorefresh, the routes hold the old file's Consumers till theirs is saved
surfacePoints.consumers = surfacePoints.consumers or {} -- [who] = { pos, till }
local consumers = surfacePoints.consumers

--[[---
    surfacePoints.AddConsumer
    @desc What's near pos gets built before the rest. It doesn't ask for anything to be built, see Request.
    @param who any, an entity, or a name of your own, each only has one spot, adding it again moves it
    @param pos Vector
    @param seconds number or nil, how long it counts for, Idle.pauseBuildsAfter by default
---]]
function surfacePoints.AddConsumer( who, pos, seconds )
    consumers[who] = {
        pos = Vector( pos ),
        till = CurTime() + ( seconds or idleCfg.pauseBuildsAfter ),
    }
end

--[[---
    surfacePoints.RemoveConsumer
    @param who any, what it was added as, nothing happens if it wasn't
---]]
function surfacePoints.RemoveConsumer( who )
    consumers[who] = nil

end

--[[---
    surfacePoints.Consumers
    @return table, a new list of every consumer's spot, Vectors
---]]
function surfacePoints.Consumers()
    local now = CurTime()
    local spots = {}
    for who, consumer in pairs( consumers ) do
        if now < consumer.till then
            spots[#spots + 1] = consumer.pos

        else
            consumers[who] = nil

        end
    end
    return spots

end

local function chunkCentre( key )
    local cx, cy, cz = chunkCoords( key )
    return ( cx + 0.5 ) * chunkSize, ( cy + 0.5 ) * chunkSize, ( cz + 0.5 ) * chunkSize

end

--[[------------------------------------
    Ground nobody uses
    a chunk no body's been near, or had a route through, in Unused.forgetAfter is dropped, and every route chunk that read it
    one body out kept everywhere any of them had ever been
    asked for again, it's built again, like it never was
    with nobody out at all it's Forgetting's
--------------------------------------]]

--[[---
    surfacePoints.KeepAround
    @desc Counts every built chunk the box touches as used just now. It doesn't ask for any to be built, see Request.
    @param mins Vector
    @param maxs Vector
---]]
function surfacePoints.KeepAround( mins, maxs )
    local now = CurTime()
    for cx = math_floor( mins.x / chunkSize ), math_floor( maxs.x / chunkSize ) do
        for cy = math_floor( mins.y / chunkSize ), math_floor( maxs.y / chunkSize ) do
            for cz = math_floor( mins.z / chunkSize ), math_floor( maxs.z / chunkSize ) do
                local key = chunkKey( cx, cy, cz )
                if worldIn[key] then usedAt[key] = now end

            end
        end
    end
end

local unused = {} -- chunk keys to drop, one a tick, found again every pass

-- every chunk with surface points in, worldIn has them all, near a body it's used, one it's never heard of starts now
local function findUnused()
    table.Empty( unused )
    local now = CurTime()
    -- only bodies, the routes' dead ends are consumers by name, and ask for just what they need
    local spots = {}
    for who, consumer in pairs( consumers ) do
        if isentity( who ) and now < consumer.till then spots[#spots + 1] = consumer.pos end

    end
    local nearSqr = unusedCfg.nearDistance ^ 2
    for key in pairs( worldIn ) do
        local x, y, z = chunkCentre( key )
        local used = usedAt[key] == nil
        for _, pos in ipairs( spots ) do
            if ( pos.x - x ) ^ 2 + ( pos.y - y ) ^ 2 + ( pos.z - z ) ^ 2 < nearSqr then used = true end

        end
        if used then
            usedAt[key] = now

        elseif now - usedAt[key] >= unusedCfg.forgetAfter then
            unused[#unused + 1] = key

        end
    end
end

-- what's inside the chunk out of one of its buckets, buckets don't line up with chunks, one on the edge has its neighbour's too
-- into a new table, emptying a table's end doesn't give its memory back
local function takeOut( from, stride, key, mins, maxs )
    local bucket = from[key]
    if not bucket then return end

    local kept = {}
    local n = 0
    for k = 1, #bucket, stride do
        -- a hit stops 0.03 short of a surface, this is only for float error
        local x, y, z = bucket[k] + 0.01, bucket[k + 1] + 0.01, bucket[k + 2] + 0.01
        local inside = x >= mins.x and x < maxs.x and y >= mins.y and y < maxs.y and z >= mins.z and z < maxs.z
        if inside then continue end
        for j = 0, stride - 1 do kept[n + 1 + j] = bucket[k + j] end
        n = n + stride

    end
    from[key] = n > 0 and kept or nil

end

local function forgetChunk( key )
    local cx, cy, cz = chunkCoords( key )
    local mins = Vector( cx * chunkSize, cy * chunkSize, cz * chunkSize )
    local maxs = mins + Vector( chunkSize, chunkSize, chunkSize )
    for bx = math_floor( mins.x / bucketSize ), math_floor( maxs.x / bucketSize ) do
        for by = math_floor( mins.y / bucketSize ), math_floor( maxs.y / bucketSize ) do
            for bz = math_floor( mins.z / bucketSize ), math_floor( maxs.z / bucketSize ) do
                local bucket = bucketKey( bx, by, bz )
                takeOut( buckets, 6, bucket, mins, maxs )
                takeOut( heldBuckets, 7, bucket, mins, maxs )

            end
        end
    end
    -- a host can span chunks, it's let go with the last one it had surface points in
    if heldChunks[key] then
        for ent, host in pairs( hosts ) do
            host.builtIn[key] = nil
            if next( host.builtIn ) == nil then hosts[ent] = nil end

        end
    end

    chunks[key] = nil
    coarse[key] = nil
    worldIn[key] = nil
    heldChunks[key] = nil
    refreshedAt[key] = nil
    usedAt[key] = nil
    hook.Run( "terminator_bigvehicle_surfacepoints_forgotten", mins, maxs )

end

-- asked for again since it was found, or its lines are going in right now
local function stillUnused( key )
    local last = usedAt[key]
    if not last or CurTime() - last < unusedCfg.forgetAfter then return false end
    if building and building.key == key then return false end
    return chunks[key] ~= "queued" and coarse[key] ~= "queued"

end

timer.Create( "terminator_bigvehicle_surfacepoints_forgetunused", 10, 0, function()
    if surfacePoints.Wanted() then findUnused() end

end )

local forgetTick = timing.Wrap( "surface points forget unused", function()
    if surfacePoints.thinning then return end -- it's part way through the same buckets
    local key = table.remove( unused )
    if key and stillUnused( key ) then forgetChunk( key ) end

end )
hook.Add( "Tick", "terminator_bigvehicle_forgetunused", function()
    if #unused > 0 then forgetTick() end

end )

local nextSort = 0

local function sortQueues()
    if CurTime() < nextSort then return end
    nextSort = CurTime() + regions.Cfg.sortSeconds
    local spots = surfacePoints.Consumers()
    regions.SortNearest( queue, chunkCentre, spots )
    regions.SortNearest( coarseQueue, chunkCentre, spots )

end

local buildTick = timing.Wrap( "surface points build", function()
    local wanted = surfacePoints.Wanted()
    if wanted and surfacePoints.thinned and not thinThread then
        surfacePoints.thinned = false
        checkHosts()

    end
    local waiting = wanted and ( #queue > 0 or #coarseQueue > 0 or #refreshQueue > 0 )
    if not thinThread and not building and not waiting then return end
    if waiting then sortQueues() end

    local giveUpAt = SysTime() + costCfg.buildSecondsPerTick * thinking.BuildShare()
    while SysTime() < giveUpAt do
        if thinThread then
            thinSome()
            -- done, what moved is checked next tick, before anything's built
            if not thinThread then return end
            continue

        end
        if not building then
            building = wanted and nextBuild()
            if not building then return end

        end

        local ok, err = coroutine.resume( building.thread, building.key, building.full, building.refresh )
        if not ok then
            ErrorNoHaltWithStack( "bigvehicle surface points, chunk build failed: " .. tostring( err ) )
            building.again = false -- don't retry it forever
            finishBuilding()

        elseif coroutine.status( building.thread ) == "dead" then
            if timing.On then timing.Work( "surface points build", 1 ) end -- chunks finished, the report's us/work is a chunk's cost
            finishBuilding()

        end
    end
end )
hook.Add( "Tick", "terminator_bigvehicle_buildsurfacepoints", buildTick )

-- how much is waiting, and how much ground's on something, for the timing report, see sh_timing.lua
timing.CountOut( "surface point chunks queued", function() return #queue + #coarseQueue + #refreshQueue end )
timing.CountOut( "surface point chunks kept", function() return table.Count( worldIn ) end )
timing.CountOut( "surface point hosts", function() return table.Count( hosts ) end )

--[[------------------------------------
    Asking
--------------------------------------]]

--[[---
    surfacePoints.Request
    @desc Have the chunks within radius of pos built, see AddConsumer for which go first.
    @param pos Vector
    @param radius number
    @return bool, true when they're all built already.
---]]
function surfacePoints.Request( pos, radius )
    surfacePoints.askedAt = CurTime()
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
                usedAt[key] = CurTime()
                -- the chunk we're in jumps the queue, further ones wait till it's sorted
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
surfacePoints.Request = timing.Wrap( "surfacePoints.Request", surfacePoints.Request )

--[[---
    surfacePoints.IsBuilt
    @desc Whether every chunk within radius of pos is built in full, Request without asking for anything.
    @param pos Vector
    @param radius number
    @return bool
---]]
function surfacePoints.IsBuilt( pos, radius )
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
    surfacePoints.ChunkLevel
    @desc How much of a chunk is built, see Coarse.
    @param key number, see ChunkKey
    @return string or nil, "full", "coarse", or nil when neither's done yet
---]]
function surfacePoints.ChunkLevel( key )
    if chunks[key] == true then return "full" end
    if coarse[key] == true then return "coarse" end

end

--[[---
    surfacePoints.RequestChunk
    @desc Have one chunk built, at the back of the queue, coarse ones behind every full one, see Coarse.
        terminator_bigvehicle_surfacepoints_built says when it's done.
    @param key number, see ChunkKey
    @param full bool, false for a coarse build
---]]
function surfacePoints.RequestChunk( key, full )
    -- built already too, whoever's asking is about to read it
    usedAt[key] = CurTime()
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

--[[---
    surfacePoints.Refresh
    @desc Look a chunk built in full over again, for what's been frozen or built since, ahead of every other build.
        For a body getting nowhere there, nothing else notices a prop frozen after its chunk was built.
        At most once a chunk every refreshCooldownSeconds, it's a whole chunk's lines again.
        terminator_bigvehicle_surfacepoints_changed says when it found something.
    @param key number, see ChunkKey
    @return bool, false when it isn't built in full, or was refreshed too recently
---]]
function surfacePoints.Refresh( key )
    if chunks[key] ~= true then return false end
    local now = CurTime()
    local last = refreshedAt[key]
    if last and now - last < surfacePointCfg.refreshCooldownSeconds then return false end

    refreshedAt[key] = now
    refreshQueue[#refreshQueue + 1] = key
    return true

end

-- what Gather is asked for, set as it starts, read by gatherBucket
local gatherX, gatherY, gatherZ, gatherMinSqr, gatherMaxSqr, gatherNow

-- whether host is still there, looked at every hostRecheckSeconds, gone, it's forgotten then and there, see Ground that breaks
local function stillHeld( host )
    if host.gone then return false end
    if gatherNow < ( host.recheckAt or 0 ) then return true end
    host.recheckAt = gatherNow + surfacePointCfg.hostRecheckSeconds
    if surfacePoints.HostThere( host ) then return true end
    forgetHost( host )
    return false

end

-- the surface points in bucket Gather wants, onto out after its first n numbers, returns n after them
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
    surfacePoints.Gather
    @desc Fill out with every surface point between minDist and maxDist of pos, six numbers each, x, y, z, nx, ny, nz.
        Only what's built, Request first. The world's, and what's on something still where it was.
    @param pos Vector
    @param minDist number
    @param maxDist number
    @param out table, reused, entries past the returned count are stale
    @return number, how many surface points, out holds 6 times this many numbers
---]]
function surfacePoints.Gather( pos, minDist, maxDist, out )
    local px, py, pz = pos.x, pos.y, pos.z
    gatherX, gatherY, gatherZ = px, py, pz
    gatherMinSqr, gatherMaxSqr = minDist * minDist, maxDist * maxDist
    gatherNow = CurTime()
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

surfacePoints.BucketSize = bucketSize

--[[---
    surfacePoints.FilledBuckets
    @desc Fill out with every bucket the box touches that has surface points in, three numbers each, its lowest corner, BucketSize across.
        For ruling out a lot of spots at once, looking here once is far cheaper than a Gather at each.
        A bucket can hold some of something that's gone, so one in here might have nothing left to Gather.
    @param mins Vector
    @param maxs Vector
    @param out table, reused, entries past the returned count are stale
    @return number, how many buckets, out holds 3 times this many numbers
---]]
function surfacePoints.FilledBuckets( mins, maxs, out )
    local n = 0
    for bx = math_floor( mins.x / bucketSize ), math_floor( maxs.x / bucketSize ) do
        for by = math_floor( mins.y / bucketSize ), math_floor( maxs.y / bucketSize ) do
            for bz = math_floor( mins.z / bucketSize ), math_floor( maxs.z / bucketSize ) do
                local key = bucketKey( bx, by, bz )
                if not buckets[key] and not heldBuckets[key] then continue end
                out[n + 1] = bx * bucketSize
                out[n + 2] = by * bucketSize
                out[n + 3] = bz * bucketSize
                n = n + 3

            end
        end
    end
    return n / 3

end

--[[------------------------------------
    Debugging
--------------------------------------]]

local debugGather = {}
local drawRadius = 600
local drawSeconds = 1.05 -- a hair past the second between draws, so nothing flickers

-- a short line out of every surface point near pos, along its normal
local function drawNear( pos )
    local count = surfacePoints.Gather( pos, 0, drawRadius, debugGather )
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

timer.Create( "terminator_bigvehicle_surfacepoints_debug", 1, 0, function()
    if not surfacePoints.Debugging:GetBool() then return end

    for _, ply in ipairs( player.GetHumans() ) do
        drawNear( ply:GetPos() )

    end
end )

-- forget every chunk, for when the surface point code changes, the cache outlives autorefresh
concommand.Add( "terminator_bigvehicle_rebuildsurfacepoints", function( ply )
    if IsValid( ply ) and not ply:IsAdmin() then return end
    surfacePoints.ForgetAll()

end )

-- the cleanup put back everything that broke, as new entities, the chunks they were in are built again for what's on something
-- coarse and full alike, they're unbuilt till someone asks again
local cleaningUp = false

-- removed where no Gather reaches, its host and surface points would be kept forever
hook.Add( "EntityRemoved", "terminator_bigvehicle_surfacepoints", function( ent )
    steppableAnswer[ent] = nil
    steppableAskedAt[ent] = nil
    if cleaningUp then return end -- the cleanup forgets them all at once

    local host = hosts[ent]
    if host then forgetHost( host ) end

end )

hook.Add( "PreCleanupMap", "terminator_bigvehicle_surfacepoints", function()
    cleaningUp = true

end )

hook.Add( "PostCleanupMap", "terminator_bigvehicle_surfacepoints", function()
    cleaningUp = false
    for key in pairs( heldChunks ) do
        if chunks[key] == true then chunks[key] = nil end
        if coarse[key] == true then coarse[key] = nil end

    end
    if building then building.again = true end
    table.Empty( hosts )
    table.Empty( heldBuckets )
    table.Empty( heldChunks )
    table.Empty( dirtyBuckets )
    table.Empty( refreshQueue )
    reset()

end )
