terminator_Extras = terminator_Extras or {}

-- where someone who went out of sight could be by now, and where to look in on them from
-- for something too big to follow them inside, the strider works a house window by window with it
--
-- local rooms = interior.New( lastSeenPos )
-- interior.Think( rooms, ent:GetShootPos() ) -- every tick, a slice of work, whatever it can see from there isn't where they are
-- local spots = interior.PeekSpots( rooms, only, score ) -- where a gun could be to see in, best first, a body still has to fit there
-- interior.Heard( rooms, pos, within ) -- a noise, they're within that of pos
-- interior.LookoutAt( rooms, pos ), interior.SpotsOnto( rooms, lookout, score ) -- it still sees them, where to see that one place from
-- interior.LostAgain( rooms, lastSeenPos, others ) -- seen, and gone again, or someone else is, nothing it's worked out about the place is lost
--
-- it walks the floor surface points, every one a person could stand on, see Floors
-- it doesn't know indoors from outdoors, nothing can tell that reliably, whoever's looking says what it can get at, with its own body
-- it's guesses, it never asks where they really are, something that always knew would feel like cheating
-- terminator_bigvehicle_debug_interior starts one where you're looking, and draws it, start reading at interior.Think
local interior = terminator_Extras.bigVehicleInterior or {}
terminator_Extras.bigVehicleInterior = interior

local surfacePoints = terminator_Extras.bigVehicleSurfacePoints
local timing = terminator_Extras.bigVehicleTiming
local cfg = terminator_Extras.bigVehicleCfg.Interior

local SysTime = SysTime
local math_floor = math.floor
local math_sqrt = math.sqrt
local util_TraceLine = util.TraceLine

local cellSize = surfacePoints.Cell
-- how high over the floor it's traced at, someone's chest, over furniture and railings
local chest = Vector( 0, 0, 50 )
-- crawling, through a vent, or a hole in a wall
local crouched = 24
-- how far up or down the next bit of floor can be, a jump up, a drop
local mostUp = 64
local mostDown = 100
-- two floors on top of each other are never this close
local sameFloor = 60

--[[------------------------------------
    Tracing
    walls and anything frozen stop it, a prop base is a house too, doors and what's loose don't
--------------------------------------]]

local function stopsPeople( ent )
    if string.find( ent:GetClass(), "door", 1, true ) then return false end
    return surfacePoints.Steppable( ent )

end

local trResult = {}
local trData = {
    start = Vector( 0, 0, 0 ),
    endpos = Vector( 0, 0, 0 ),
    mask = MASK_PLAYERSOLID,
    filter = stopsPeople,
    output = trResult,
}

local function clearBetween( from, to )
    trData.start = from
    trData.endpos = to
    util_TraceLine( trData )
    return not trResult.Hit

end

-- the floor under pos, down to below, nil over nothing, or where it's too steep to stand
local function floorUnder( pos, below )
    trData.start = pos
    trData.endpos = pos - Vector( 0, 0, below )
    util_TraceLine( trData )
    if not trResult.Hit or trResult.StartSolid or trResult.HitNormal.z < 0.7 then return end
    return Vector( trResult.HitPos )

end

local sightTrResult = {}
local sightTrData = { output = sightTrResult }
local sightEnd = Vector( 0, 0, 0 ) -- reused, for an end worked out in numbers

-- as the bots see, through props
local function sees( from, to )
    sightTrData.start = from
    sightTrData.endpos = to
    sightTrData.mask = terminator_Extras.LineOfSightMask
    util_TraceLine( sightTrData )
    return not sightTrResult.Hit

end

-- whether someone looking from eye has to in view, near enough to make anything out, facing as interior.Think's
local function inView( eye, facing, to )
    if not eye or eye:DistToSqr( to ) >= cfg.peekDistance * cfg.peekDistance then return false end
    if facing then
        local x, y = to.x - eye.x, to.y - eye.y
        if x * facing.x + y * facing.y < facing.cos * math_sqrt( x * x + y * y ) then return false end

    end
    return sees( eye, to )

end

--[[------------------------------------
    Floors
    every surface point someone could stand on, and which ones they could step between, worked out as someone's looked for there
    shared by everyone looking, and kept, till surface points there change
    a box of them is read off the surface points at once, a chunk that isn't built is asked for, and waited on
    one only built coarse has every second surface point, so a step there is two cells
    not a body of the routes', those bake wherever surface points are built, it'd be baking people's routes over the whole map
--------------------------------------]]

local boxCells = 5 -- has to divide a surface points chunk's 30
local boxSize = cellSize * boxCells

-- { mins, columns, coarse } each, columns[columnKey] = { floor, ... }
-- a floor, { gx, gy, key, floor, chest, steps, gone, opened }, steps[way], what's one step that way, see stepsFrom
-- gone, forgotten, its box is read again, cells keep theirs and swap it for the new one, see floorNow
-- opened, something there broke or moved, not just built finer, so there could be a new way through
interior.boxes = interior.boxes or {}
local boxes = interior.boxes

local function boxKey( bx, by, bz )
    return ( bx + 256 ) + ( by + 256 ) * 512 + ( bz + 256 ) * 262144

end

local function columnKey( gx, gy )
    return ( gx + 512 ) + ( gy + 512 ) * 1024

end

local gathered = {}

-- nil while the surface points there aren't built
local function boxAt( bx, by, bz )
    local key = boxKey( bx, by, bz )
    local box = boxes[key]
    if box then return box end

    local mins = Vector( bx * boxSize, by * boxSize, bz * boxSize )
    local middle = mins + Vector( boxSize, boxSize, boxSize ) * 0.5
    local chunk = surfacePoints.ChunkKey( surfacePoints.ChunkAt( middle ) )
    local level = surfacePoints.ChunkLevel( chunk )
    if level ~= "full" then surfacePoints.RequestChunk( chunk, true ) end
    if not level then return end

    box = {
        mins = mins,
        columns = {},
        coarse = level == "coarse",
    }
    local count = surfacePoints.Gather( middle, 0, boxSize * 0.5 * math.sqrt( 3 ) + 2, gathered )
    for i = 0, count - 1 do
        local k = i * 6
        if gathered[k + 6] < 0.7 then continue end
        local x, y, z = gathered[k + 1], gathered[k + 2], gathered[k + 3]
        local gx, gy = math_floor( x / cellSize + 0.5 ), math_floor( y / cellSize + 0.5 )
        -- only the lines that came straight down, the ones across land anywhere along a slope
        if math.abs( x - gx * cellSize ) > 0.5 or math.abs( y - gy * cellSize ) > 0.5 then continue end
        if math_floor( gx / boxCells ) ~= bx or math_floor( gy / boxCells ) ~= by or math_floor( z / boxSize ) ~= bz then continue end

        local column = columnKey( gx, gy )
        local floors = box.columns[column]
        if not floors then
            floors = {}
            box.columns[column] = floors

        end
        local pos = Vector( x, y, z )
        floors[#floors + 1] = {
            gx = gx,
            gy = gy,
            key = column + math_floor( ( z + 32768 ) / 4 ) * 1048576,
            floor = pos,
            chest = pos + chest,
            steps = {},
        }

    end
    boxes[key] = box
    return box

end

local columnFloors = {}

-- the floors in a column between low and high, one table, refilled every call
-- false while some of it isn't built, then whether any of it's coarse
local function floorsIn( gx, gy, low, high )
    table.Empty( columnFloors )
    local column = columnKey( gx, gy )
    local bx, by = math_floor( gx / boxCells ), math_floor( gy / boxCells )
    local anyCoarse = false
    for bz = math_floor( low / boxSize ), math_floor( high / boxSize ) do
        local box = boxAt( bx, by, bz )
        if not box then return false end
        anyCoarse = anyCoarse or box.coarse
        local floors = box.columns[column]
        if not floors then continue end
        for _, floor in ipairs( floors ) do
            local z = floor.floor.z
            if z >= low and z <= high then columnFloors[#columnFloors + 1] = floor end

        end
    end
    return columnFloors, anyCoarse

end

-- reused
local stepFrom = Vector( 0, 0, 0 )
local stepTo = Vector( 0, 0, 0 )

-- stood up, crawling, or up over whatever's between them
local function canStep( from, to )
    if clearBetween( from.chest, to.chest ) then return true end
    local fromX, fromY, fromZ = from.floor:Unpack()
    local toX, toY, toZ = to.floor:Unpack()
    stepFrom:SetUnpacked( fromX, fromY, fromZ + crouched )
    stepTo:SetUnpacked( toX, toY, toZ + crouched )
    if clearBetween( stepFrom, stepTo ) then return true end
    local over = math.max( fromZ, toZ ) + chest.z
    stepFrom:SetUnpacked( fromX, fromY, over )
    stepTo:SetUnpacked( toX, toY, over )
    return clearBetween( from.chest, stepFrom ) and clearBetween( stepFrom, stepTo ) and clearBetween( stepTo, to.chest )

end

local ways = {
    { 1, 0 },
    { -1, 0 },
    { 0, 1 },
    { 0, -1 },
}

-- the floors one step from floor that way, nil while it isn't built there, then true when it's only coarse, there'll be more
local function stepsFrom( floor, way )
    local known = floor.steps[way]
    if known then return known end

    local dir = ways[way]
    local low, high = floor.floor.z - mostDown, floor.floor.z + mostUp
    local steps = {}
    local coarse = false
    for far = 1, 2 do
        local floors, anyCoarse = floorsIn( floor.gx + dir[1] * far, floor.gy + dir[2] * far, low, high )
        if not floors then return end
        coarse = coarse or anyCoarse
        for _, other in ipairs( floors ) do
            if canStep( floor, other ) then steps[#steps + 1] = other end

        end
        -- the one in between's only missing where it's coarse
        if #steps > 0 or not anyCoarse then break end

    end
    -- worked out again once it's all there
    if not coarse then floor.steps[way] = steps end
    return steps, coarse

end

local function forgetBox( key, box, opened )
    boxes[key] = nil
    for _, floors in pairs( box.columns ) do
        for _, floor in ipairs( floors ) do
            floor.gone = true
            floor.opened = opened

        end
    end
end

-- floors nearby step onto the ones that went, so theirs go too
local function forgetFloors( mins, maxs, opened )
    local grown = Vector( boxSize, boxSize, boxSize )
    local low, high = mins - grown * 2, maxs + grown
    for key, box in pairs( boxes ) do
        if box.mins:WithinAABox( low, high ) then forgetBox( key, box, opened ) end

    end
end

hook.Add( "terminator_bigvehicle_surfacepoints_changed", "terminator_bigvehicle_interior", function( mins, maxs ) forgetFloors( mins, maxs, true ) end )

hook.Add( "terminator_bigvehicle_surfacepoints_reset", "terminator_bigvehicle_interior", function()
    for key, box in pairs( boxes ) do forgetBox( key, box, false ) end

end )

-- what it's read off isn't kept any more, something breaking there wouldn't be noticed
hook.Add( "terminator_bigvehicle_surfacepoints_forgotten", "terminator_bigvehicle_interior", function( mins, maxs ) forgetFloors( mins, maxs, false ) end )

-- coarse till now
hook.Add( "terminator_bigvehicle_surfacepoints_built", "terminator_bigvehicle_interior", function( chunk, full )
    if not full then return end
    local size = surfacePoints.ChunkSize
    local cx, cy, cz = surfacePoints.ChunkCoords( chunk )
    local mins = Vector( cx * size, cy * size, cz * size )
    forgetFloors( mins, mins + Vector( size, size, size ), false )

end )

--[[------------------------------------
    Cells
    a floor they could be on, for whoever's looking, { key, gx, gy, floor, chest, likely, at, walk, on, neighbors, lookout, lookedAt, tried }
    likely, 0 they're not there, 1 they could be, over 1 something was heard near it
    at, when they could first have got there, math.huge, it knows of it, and they couldn't have yet, see interior.LostAgain, walk, how far they'd have gone to, on, the floor it is
    tried, how many goes something's had at them in there, blind, see interior.Tried

    every cell's only for where they could've gone, and what's been seen, anything dearer is only done on the lookouts
    a lookout stands for the cells round it, rooms.lookouts, about a hundred apart, never through a wall
    cell.lookout's its own, lookout.beside, the lookouts one step from anywhere it stands for, [lookout] = true
--------------------------------------]]

local lookoutCells = 2 -- a cell this near one, that sees it, has no need to be one

local function nearLookout( rooms, cell )
    for gx = cell.gx - lookoutCells, cell.gx + lookoutCells do
        for gy = cell.gy - lookoutCells, cell.gy + lookoutCells do
            local others = rooms.lookoutsAt[columnKey( gx, gy )]
            if not others then continue end
            for _, other in ipairs( others ) do
                if math.abs( other.floor.z - cell.floor.z ) < sameFloor and clearBetween( cell.chest, other.chest ) then return other end

            end
        end
    end
end

local function addCell( rooms, on, at, walk )
    local cell = {
        key = on.key,
        gx = on.gx,
        gy = on.gy,
        floor = on.floor,
        chest = on.chest,
        on = on,
        likely = 1,
        at = at,
        walk = walk,
        neighbors = {},
        lookedAt = 0,
        tried = 0,
    }
    rooms.byKey[on.key] = cell
    rooms.cells[#rooms.cells + 1] = cell
    rooms.toSpread[#rooms.toSpread + 1] = cell
    cell.lookout = nearLookout( rooms, cell )
    if cell.lookout then return cell end

    cell.lookout = cell
    cell.beside = {}
    rooms.lookouts[#rooms.lookouts + 1] = cell
    local column = columnKey( cell.gx, cell.gy )
    rooms.lookoutsAt[column] = rooms.lookoutsAt[column] or {}
    table.insert( rooms.lookoutsAt[column], cell )
    return cell

end

local function join( a, b )
    a.neighbors[b] = true
    b.neighbors[a] = true
    local lookoutA, lookoutB = a.lookout, b.lookout
    if lookoutA == lookoutB then return end
    lookoutA.beside[lookoutB] = true
    lookoutB.beside[lookoutA] = true

end

-- the floor a cell's on, as it is now, nil when there's none anymore, false while it isn't all built there
-- nearly always the one it's got, one check
local function floorNow( cell )
    local on = cell.on
    if not on.gone then return on end
    local z = on.floor.z
    local floors, anyCoarse = floorsIn( cell.gx, cell.gy, z - 1, z + 1 )
    if not floors then return false end
    for _, floor in ipairs( floors ) do
        if floor.key == cell.key then return floor end

    end
    -- coarse, it could only be missing till it's built in full
    if anyCoarse then return false end

end

-- the floor nearest from, nil for none, false while it isn't built there
local function floorNear( from )
    local gx, gy = math_floor( from.x / cellSize + 0.5 ), math_floor( from.y / cellSize + 0.5 )
    local best, bestDist
    for x = gx - 2, gx + 2 do
        for y = gy - 2, gy + 2 do
            local floors = floorsIn( x, y, from.z - mostDown, from.z + mostUp )
            if not floors then return false end
            for _, floor in ipairs( floors ) do
                local dist = floor.floor:DistToSqr( from )
                if not bestDist or dist < bestDist then best, bestDist = floor, dist end

            end
        end
    end
    return best

end

-- the floor nearest where they were, once it's built there
local function begin( rooms )
    if rooms.begun then return true end
    local best = floorNear( rooms.from )
    if best == false then return false end
    if best then
        addCell( rooms, best, rooms.startedAt, 0 )

    else
        -- up on something loose, or a ledge too thin for a surface point
        rooms.nowhere = true

    end
    rooms.begun = true
    return true

end

-- the floors round one cell, once they've had time to run there
-- never on from somewhere it's looking at, they'd have been seen crossing it, that guessed its way down every street
--   but for the first moment, they got out of sight somehow
local function spread( rooms, eye, facing, now )
    local cell = rooms.toSpread[rooms.spreadTo]
    if not cell or cell.at > now then return false end
    rooms.spreadTo = rooms.spreadTo + 1

    -- from before it lost them again, see interior.LostAgain, that's had its head start
    local headStart = cell.at >= rooms.startedAt and cell.at - rooms.startedAt < cfg.headStartSeconds
    if not headStart and inView( eye, facing, cell.chest ) then
        cell.likely = 0
        cell.watched = true -- goes on from here once they could have doubled back into it, see goOnFrom
        return true

    end

    -- it broke under them, they still went on from there
    cell.on = floorNow( cell ) or cell.on
    local leftAt = cell.spreadFrom or cell.at
    local anyCoarse = false
    for way = 1, #ways do
        local steps, coarse = stepsFrom( cell.on, way )
        if not steps then
            rooms.waiting[#rooms.waiting + 1] = cell
            return true

        end
        anyCoarse = anyCoarse or coarse
        for _, on in ipairs( steps ) do
            local next = rooms.byKey[on.key]
            local dist = cell.floor:Distance( on.floor )
            local at, walk = leftAt + dist / rooms.speed, cell.walk + dist
            if not next and #rooms.cells < cfg.mostCells then
                next = addCell( rooms, on, at, walk )

            elseif next and next.at == math.huge then
                next.at = at
                next.walk = walk
                next.likely = 1
                rooms.toSpread[#rooms.toSpread + 1] = next

            end
            if next and next ~= cell then join( cell, next ) end

        end
    end
    -- a doorway can fall between coarse ones, it goes again once it's all there
    if anyCoarse then rooms.waiting[#rooms.waiting + 1] = cell end
    return true

end

--[[------------------------------------
    Peeks
    each lookout looks out once, every way, a line that gets a long way, and has the sky over it somewhere, went out of a window or a door
    a gun anywhere along that line sees the cell, so the line's noted in every bit of air it passes through, rooms.views
    the other way round, every spot outside to every cell, is spots times cells
    lookout.outs, its lines that got out, { dir, from, length } each, out from from on, anywhere past there sees in, see interior.PeekSpots, lookout.lookedOut once that's all of them
    a bit of air's big, so it's only somewhere worth trying, interior.LookFor traces from where it'd really be
--------------------------------------]]

local viewSize = 300

local function viewKey( x, y, z )
    return boxKey( math_floor( x / viewSize ), math_floor( y / viewSize ), math_floor( z / viewSize ) )

end

local function noteView( rooms, key, cell )
    local view = rooms.views[key]
    if not view then
        view = {}
        rooms.views[key] = view

    end
    view[cell] = true

end

-- every way a lookout looks, in order, made again when the cfg's saved
local peekDirs = {}
local peekDirsWays, peekDirsPitches

local function getPeekDirs()
    local pitches = cfg.peekPitches
    if peekDirsWays == cfg.peekWays and peekDirsPitches == pitches then return peekDirs end

    peekDirsWays = cfg.peekWays
    peekDirsPitches = pitches
    peekDirs = {}
    for way = 0, cfg.peekWays - 1 do
        for _, pitch in ipairs( pitches ) do
            peekDirs[#peekDirs + 1] = Angle( -pitch, way * 360 / cfg.peekWays, 0 ):Forward()

        end
    end
    return peekDirs

end

-- the next lookout that hasn't looked out yet, nil when they all have
-- the ones only leaves out are gone back for now and then, it could want them later
local function nextToLookOut( rooms, only, now )
    while true do
        local cell = rooms.lookouts[rooms.peekFrom]
        if cell then
            rooms.peekFrom = rooms.peekFrom + 1
            if cell.lookedOut then continue end
            if not only or only[cell] then return cell end
            rooms.peeksSkipped = true

        else
            if not rooms.peeksSkipped or now < rooms.nextPeekPass then return end
            rooms.nextPeekPass = now + cfg.lookEverySeconds
            rooms.peeksSkipped = false
            rooms.peekFrom = 1

        end
    end
end

local overhead = Vector( 0, 0, 0 ) -- reused

local function roomOver( x, y, z )
    sightEnd:SetUnpacked( x, y, z )
    overhead:SetUnpacked( x, y, z + cfg.outsideRoom )
    trData.start = sightEnd
    trData.endpos = overhead
    util_TraceLine( trData )
    return not trResult.Hit or trResult.HitSky

end

-- how far along a line it's out from under a roof, nil for never, it only crossed the room
local function getsOutAt( start, dir, length )
    local x, y, z = start:Unpack()
    local dirX, dirY, dirZ = dir:Unpack()
    for _, far in ipairs( cfg.peekOuts ) do
        if far >= length then break end
        if roomOver( x + dirX * far, y + dirY * far, z + dirZ * far ) then return far end

    end
    local last = length - cellSize
    if roomOver( x + dirX * last, y + dirY * last, z + dirZ * last ) then return last end

end

-- one of a lookout's lines, false once they've all looked every way
local function lookOut( rooms, only, now )
    local cell = rooms.peeking
    if not cell then
        cell = nextToLookOut( rooms, only, now )
        if not cell then return false end
        rooms.peeking = cell
        rooms.peekLine = 0
        cell.outs = {}

    end

    local line = rooms.peekLine
    local dirs = getPeekDirs()
    local dir = dirs[line % #dirs + 1] -- wraps, tuning can shorten it halfway round
    local x, y, z = cell.chest:Unpack()
    local dirX, dirY, dirZ = dir:Unpack()
    local far = cfg.peekDistance
    sightEnd:SetUnpacked( x + dirX * far, y + dirY * far, z + dirZ * far )
    sightTrData.start = cell.chest
    sightTrData.endpos = sightEnd
    sightTrData.mask = terminator_Extras.LineOfSightMask
    util_TraceLine( sightTrData )
    local length = sightTrResult.Fraction * far
    local from = length > cfg.peekLeast and getsOutAt( cell.chest, dir, length ) or nil
    if from then
        cell.outs[#cell.outs + 1] = {
            dir = dir, -- every lookout's, don't change it
            from = from,
            length = length,
        }
        for along = from, length, viewSize * 0.5 do
            noteView( rooms, viewKey( x + dirX * along, y + dirY * along, z + dirZ * along ), cell )

        end

    end

    rooms.peekLine = line + 1
    if rooms.peekLine >= #dirs then
        rooms.peeking = nil
        cell.lookedOut = true

    end
    return true

end

--[[------------------------------------
    Looking
--------------------------------------]]

local function likeliestBeside( cell )
    local likeliest = 0
    for other in pairs( cell.neighbors ) do likeliest = math.max( likeliest, math.min( other.likely, 1 ) ) end
    return likeliest

end

-- they could have got back into somewhere it was watching, so they could have gone on from there
local function goOnFrom( rooms, cell, now )
    if not cell.watched or cell.likely < 0.5 then return end
    cell.watched = nil
    cell.spreadFrom = now
    rooms.toSpread[#rooms.toSpread + 1] = cell

end

-- one cell, seen, they're not in it, unseen, they could've doubled back into it from the ones beside it, slowly
-- at a run a house filled back up quicker than you'd walk to its next window
-- false once it's been round them all this pass
local function lookAt( rooms, eye, facing, now )
    local cell = rooms.cells[rooms.lookFrom]
    if not cell then
        if now < rooms.nextPass then return false end
        rooms.nextPass = now + cfg.lookEverySeconds
        rooms.left = rooms.counting
        rooms.counting = 0
        rooms.lookFrom = 1
        for _, waiting in ipairs( rooms.waiting ) do rooms.toSpread[#rooms.toSpread + 1] = waiting end
        rooms.waiting = {}
        return true

    end
    rooms.lookFrom = rooms.lookFrom + 1

    if cell.at == math.huge then return true end
    local dt = now - ( cell.lookedAt > 0 and cell.lookedAt or now )
    cell.lookedAt = now
    -- nobody's had time to get there yet, but they're on their way
    if cell.at > now then
        rooms.counting = rooms.counting + 1
        return true

    end

    if cell.on.gone then
        local opened = cell.on.opened
        local on = floorNow( cell )
        if on == nil then
            -- nowhere to stand there now
            cell.at = math.huge
            cell.likely = 0
            return true

        end
        if on then
            cell.on = on
            -- its steps are worked out again, from now, there was no way through before
            if opened then cell.watched = true end

        end
    end

    local beside = cell.likely < 1 and likeliestBeside( cell ) or 0
    -- nowhere near anywhere they could be, no need to look
    if cell.likely <= 0 and beside <= 0 then return true end
    if inView( eye, facing, cell.chest ) then
        cell.likely = 0
        return true

    end
    if cell.likely > 1 then
        cell.likely = math.max( cell.likely - dt / cfg.heardSeconds, 1 )

    elseif beside > cell.likely then
        cell.likely = math.min( beside, cell.likely + dt * cfg.runSpeed * cfg.refillShare / cellSize )

    end
    goOnFrom( rooms, cell, now )
    rooms.counting = rooms.counting + cell.likely
    return true

end

-- they could be here after all, however they'd have got here, and go on from here
local function gotHere( rooms, cell, now )
    if cell.at < math.huge then return end
    cell.at = now
    cell.walk = cell.floor:Distance( rooms.from )
    cell.likely = 1
    rooms.toSpread[#rooms.toSpread + 1] = cell

end

--[[---
    interior.New
    @desc Starts guessing where they could be, from where they were last seen.
    @param pos Vector, anywhere over the floor they were on
    @return table or nil, the rooms, keep it and hand it to the rest, nil with no floor under pos
        startedAt, when. left, how many cells they could still be in, as of the last time it looked at them all.
        lookouts, the cells worth working anything dear out for, see Cells, whoever's looking can keep its own notes on them.
        nowhere, true, there's no surface point near there to start from.
---]]
function interior.New( pos )
    local floor = floorUnder( pos + Vector( 0, 0, 10 ), 400 )
    if not floor then return end

    local now = CurTime()
    return {
        from = floor,
        startedAt = now,
        speed = cfg.runSpeed, -- how fast they're getting about, see interior.Heard

        cells = {}, -- in the order they could have got to them
        byKey = {}, -- [cell.key] = cell
        toSpread = {}, -- cells, whose neighbours are worked out next
        waiting = {}, -- cells beside surface points that aren't built yet, or only coarse
        lookouts = {},
        lookoutsAt = {}, -- [columnKey] = { lookout, ... }
        views = {}, -- [viewKey] = { [cell] = true }, what a gun there would see
        struckOff = {}, -- Vectors, see interior.StrikeOff
        spreadTo = 1,
        peekFrom = 1,
        peekLine = 0, -- of rooms.peeking's
        peeksSkipped = false,
        nextPeekPass = 0,
        lookFrom = 1,
        nextPass = now + cfg.lookEverySeconds,
        left = 1,
        counting = 0,
    }

end

--[[---
    interior.Think
    @desc A slice of work, cfg.sliceShare, spreading, finding peeks, and looking. Every tick, somewhere slow's fine.
    @param rooms table, from interior.New
    @param eye Vector or nil, where it sees from, nil and it isn't looking
    @param only table or nil, [lookout] = true, only finds peeks into these, out in the open nearly every line gets out, it's dear, and nobody needs a window
    @param facing table or nil, { x, y, cos }, which way it's looking across the ground, unit, and the cosine of how far round that it sees, nil sees all round
---]]
function interior.Think( rooms, eye, only, facing )
    if not begin( rooms ) then return end
    local now = CurTime()
    local stopAt = SysTime() + terminator_Extras.baseCoroutineThresh * cfg.sliceShare
    -- turns, so a big house doesn't hold up looking at the bit that's already spread
    repeat
        local spreading = spread( rooms, eye, facing, now )
        local peeking = lookOut( rooms, only, now )
        local looking = lookAt( rooms, eye, facing, now )
    until not ( spreading or peeking or looking ) or SysTime() >= stopAt

end
interior.Think = timing.Wrap( "interior.Think", interior.Think )

--[[---
    interior.StartOver
    @desc It's looked everywhere they could be, and they weren't there, so it missed them, they could be in any of it again.
    @param rooms table
---]]
function interior.StartOver( rooms )
    for _, cell in ipairs( rooms.cells ) do
        cell.lookedOut = nil
        gotHere( rooms, cell, CurTime() )
        cell.likely = math.max( cell.likely, 1 )
        goOnFrom( rooms, cell, CurTime() )

    end
    rooms.struckOff = {}
    rooms.views = {}
    rooms.peekFrom = 1
    rooms.peeking = nil
    rooms.left = #rooms.cells

end

-- the cell nearest floor, nil when there's none within cfg.lostAgainWithin
local function cellNear( rooms, floor )
    local nearest
    local nearestDist = cfg.lostAgainWithin * cfg.lostAgainWithin
    for _, cell in ipairs( rooms.cells ) do
        local dist = cell.floor:DistToSqr( floor )
        if dist < nearestDist then nearest, nearestDist = cell, dist end

    end
    return nearest

end

--[[---
    interior.LookoutAt
    @desc The lookout standing for where someone is, someone it can see. Somewhere new gets added to the rooms.
    @param rooms table
    @param pos Vector, anywhere over the floor they're on
    @return table or nil, the lookout, nil with no floor there, or it's not built yet
---]]
function interior.LookoutAt( rooms, pos )
    if not rooms.begun then return end
    local floor = floorUnder( pos + Vector( 0, 0, 10 ), 400 )
    if not floor then return end
    local cell = cellNear( rooms, floor )
    if cell then return cell.lookout end
    local on = floorNear( floor )
    if not on then return end
    cell = rooms.byKey[on.key] or addCell( rooms, on, CurTime(), on.floor:Distance( rooms.from ) )
    return cell.lookout

end

-- they're in one of these, [cell] = true, and nowhere else, they go on from there, pos, where that is
local function onlyThese( rooms, these, pos )
    local now = CurTime()
    for _, cell in ipairs( rooms.cells ) do
        if these[cell] then continue end
        cell.at = math.huge
        cell.walk = math.huge
        cell.likely = 0
        cell.lookedAt = 0
        cell.tried = 0
        cell.watched = nil
        cell.spreadFrom = nil

    end
    rooms.toSpread = {}
    rooms.left = 0
    for cell in pairs( these ) do
        cell.at = math.min( cell.at, now )
        cell.walk = cell.floor:Distance( pos )
        cell.likely = math.max( cell.likely, 1 )
        cell.spreadFrom = now
        rooms.toSpread[#rooms.toSpread + 1] = cell
        rooms.left = rooms.left + 1

    end
    rooms.spreadTo = 1
    rooms.waiting = {}
    rooms.lookFrom = 1
    rooms.nextPass = now + cfg.lookEverySeconds
    rooms.counting = 0

end

--[[---
    interior.LostAgain
    @desc Seen again, and gone again, the guessing starts over from there, in the same rooms.
        Every floor, and every window, it's worked out already stays, someone peeking in and out would have it start from nothing every time.
    @param rooms table
    @param pos Vector, where they were last seen
    @param others bool, someone else is still lost in there, so everywhere they could be still counts
    @return table or nil, the lookout nearest there, nil when that's nowhere it knows, it needs an interior.New
---]]
function interior.LostAgain( rooms, pos, others )
    local floor = floorUnder( pos + Vector( 0, 0, 10 ), 400 )
    if not floor then return end
    local start = cellNear( rooms, floor )
    if not start then return end

    local now = CurTime()
    rooms.from = floor
    rooms.startedAt = now
    rooms.speed = cfg.runSpeed
    if others then
        local within = cfg.heardWithin * cfg.heardWithin
        for _, cell in ipairs( rooms.cells ) do
            if cell.floor:DistToSqr( floor ) > within then continue end
            gotHere( rooms, cell, now )
            cell.likely = math.max( cell.likely, 1 )
            goOnFrom( rooms, cell, now )

        end
        return start.lookout

    end

    -- it starts from nothing too, or it doesn't get its head start, see spread
    onlyThese( rooms, {}, floor )
    onlyThese( rooms, { [start] = true }, start.floor )
    return start.lookout

end

--[[---
    interior.Heard
    @desc Something gave them away, they're within so far of it, and nowhere else it knows of.
        A faint noise only narrows down where they already could be, it's no news that they're somewhere in the building.
    @param rooms table
    @param pos Vector
    @param within number
    @param others bool or nil, someone else is still lost in there, so everywhere else still counts, only less, for a while
    @return table or nil, the lookout nearest there, nil when it's nowhere near any of them
    @return bool or nil, true when it only narrowed down where they already could be
---]]
function interior.Heard( rooms, pos, within, others )
    local now = CurTime()
    local near = {}
    local nearCount = 0
    local both = {} -- near it, and they could already be there
    local likelyCount = 0
    local nearest
    local nearestDist = within * within
    for _, cell in ipairs( rooms.cells ) do
        local couldBe = cell.likely > 0.1 and cell.at <= now
        if couldBe then likelyCount = likelyCount + 1 end
        local dist = cell.chest:DistToSqr( pos )
        if dist > within * within then continue end
        near[cell] = true
        nearCount = nearCount + 1
        if couldBe then both[cell] = true end
        if dist <= nearestDist then nearest, nearestDist = cell, dist end

    end
    if not nearest then return end
    if others then
        for cell in pairs( near ) do
            gotHere( rooms, cell, now )
            cell.likely = cfg.heardLikely

        end
        return nearest.lookout

    end

    rooms.from = nearest.floor
    rooms.speed = cfg.quietSpeed
    if nearCount > likelyCount and next( both ) then
        onlyThese( rooms, both, pos )
        return nearest.lookout, true

    end
    -- it knows better now, whatever it tried round here before
    for cell in pairs( near ) do cell.tried = 0 end
    onlyThese( rooms, near, pos )
    return nearest.lookout

end

--[[---
    interior.PeekScore
    @desc How much of what it hasn't looked at a gun about at pos might see, 0 for nothing. Cheap, a lookup, interior.LookFor makes sure.
    @param rooms table
    @param pos Vector
    @param only table or nil, [lookout] = true, only these count
    @return number
---]]
function interior.PeekScore( rooms, pos, only )
    local view = rooms.views[viewKey( pos:Unpack() )]
    if not view then return 0 end
    local score = 0
    for cell in pairs( view ) do
        if not only or only[cell] then score = score + cell.likely end

    end
    return score

end

--[[---
    interior.LookFor
    @desc The likeliest cell a gun at pos really sees, what to look at from there. A few traces.
    @param rooms table
    @param pos Vector
    @param only table or nil, [lookout] = true, only these count
    @return Vector or nil, someone's chest, stood in it
---]]
function interior.LookFor( rooms, pos, only )
    local found = {}
    for cell in pairs( rooms.views[viewKey( pos:Unpack() )] or {} ) do
        if cell.likely > 0.1 and ( not only or only[cell] ) then found[#found + 1] = cell end

    end
    table.sort( found, function( a, b ) return a.likely > b.likely end )
    for i = 1, math.min( #found, cfg.lookForTries ) do
        if sees( pos, found[i].chest ) then return found[i].chest end

    end
end

--[[---
    interior.StrikeOff
    @desc It stood there and couldn't see in, or it's seen all there is, interior.PeekSpots never offers it, or anywhere right by it, again.
    @param rooms table
    @param pos Vector, the spot's
---]]
function interior.StrikeOff( rooms, pos )
    rooms.struckOff[#rooms.struckOff + 1] = Vector( pos )

end

local function isStruckOff( rooms, pos )
    for _, struck in ipairs( rooms.struckOff ) do
        if struck:DistToSqr( pos ) < cfg.strikeWithin * cfg.strikeWithin then return true end

    end
    return false

end

--[[---
    interior.SpotsOnto
    @desc Where a gun could be to see one lookout, along the lines that got out of it.
    @param rooms table
    @param lookout table
    @param score function( pos ), bigger is better, nil to pass it by
    @param spots table or nil, adds to these
    @return table, of { pos, into, score }, in no order, into's the lookout's chest, empty till it's looked out
---]]
function interior.SpotsOnto( rooms, lookout, score, spots )
    spots = spots or {}
    for _, line in ipairs( lookout.outs or {} ) do
        for _, far in ipairs( cfg.peekOuts ) do
            if far > line.length then break end
            if far < line.from then continue end
            local pos = lookout.chest + line.dir * far
            if isStruckOff( rooms, pos ) then continue end
            local scored = score( pos )
            if not scored then continue end
            spots[#spots + 1] = {
                pos = pos,
                into = lookout.chest,
                score = scored,
            }

        end
    end
    return spots

end

--[[---
    interior.PeekSpots
    @desc Where a gun could be to see in on them, along the lines that got out of where they likeliest are.
        They're spots in the air, whoever's looking still has to fit there. Only in a coroutine, it yields between lookouts.
    @param rooms table
    @param only table or nil, [lookout] = true, only these count
    @param score function( pos, sees ), bigger is better, nil to pass it by, sees is interior.PeekScore's
    @return table, of { pos, into, score }, best first, into's the chest it'd see, stood in there
---]]
function interior.PeekSpots( rooms, only, score )
    local now = CurTime()
    local likeliest = {}
    for _, cell in ipairs( rooms.lookouts ) do
        if cell.likely > 0.1 and cell.at <= now and cell.outs and #cell.outs > 0 and ( not only or only[cell] ) then likeliest[#likeliest + 1] = cell end

    end
    -- a tie goes to whichever's nearer where it lost them
    table.sort( likeliest, function( a, b )
        if a.likely ~= b.likely then return a.likely > b.likely end
        return a.walk < b.walk

    end )

    local spots = {}
    local function scoreSeen( pos ) return score( pos, interior.PeekScore( rooms, pos, only ) ) end
    for i = 1, math.min( #likeliest, cfg.peekLookouts ) do
        timing.Yield()
        interior.SpotsOnto( rooms, likeliest[i], scoreSeen, spots )

    end
    table.sort( spots, function( a, b ) return a.score > b.score end )
    return spots

end

--[[---
    interior.Likeliest
    @desc The lookouts they're likeliest near, guesses, for something that can't look. Ones it's had a go at come after the rest.
    @param rooms table
    @param within number, how far they'd have gone from where it lost them, walking, next door's right there through the wall
    @param only table or nil, [lookout] = true, only these count
    @return table, of { floor, score, cell }, likeliest first, empty with none of them near enough, floor's a Vector, score's about 1 at best
---]]
function interior.Likeliest( rooms, within, only )
    local now = CurTime()
    local found = {}
    for _, cell in ipairs( rooms.lookouts ) do
        if only and not only[cell] or cell.at > now or cell.likely <= 0.1 or cell.walk > within then continue end
        found[#found + 1] = {
            floor = cell.floor,
            cell = cell,
            -- a tie goes to the nearer, a little at random, or it'd be the same one every time
            score = cell.likely * math.Rand( 0.9, 1 ) / ( 1 + cell.tried ) - cell.walk / within * 0.5,
        }

    end
    table.sort( found, function( a, b ) return a.score > b.score end )
    return found

end

--[[---
    interior.Tried
    @desc It had a go at them round here, blind, or couldn't get at it, so interior.Likeliest offers somewhere else first.
        They could still be in there, only seeing it's empty says they aren't.
    @param rooms table
    @param pos Vector
    @param within number
---]]
function interior.Tried( rooms, pos, within )
    for _, cell in ipairs( rooms.lookouts ) do
        if cell.floor:DistToSqr( pos ) <= within * within then cell.tried = cell.tried + 1 end

    end
end

--[[------------------------------------
    Debugging
    terminator_bigvehicle_debug_interior, needs developer 1, starts one where you're looking, for a minute, you're what's looking
    again and it stops
    a box for each lookout, not each cell, there's thousands, red they could be round there, green you've seen they're not, yellow something was heard
--------------------------------------]]

local cellMins, cellMaxs = Vector( -40, -40, 0 ), Vector( 40, 40, 4 )

--[[---
    interior.Draw
    @desc Draws the rooms, for debugging, needs developer 1.
    @param rooms table
    @param duration number
---]]
function interior.Draw( rooms, duration )
    local now = CurTime()
    local lookedOut = 0
    for _, cell in ipairs( rooms.lookouts ) do
        if cell.lookedOut then lookedOut = lookedOut + 1 end
        if cell.at > now then continue end
        local color = Color( 255 * math.min( cell.likely, 1 ), 255 * math.max( 1 - cell.likely, 0 ), 0, 40 )
        if cell.likely > 1 then color = Color( 255, 255, 0, 80 ) end
        debugoverlay.Box( cell.floor, cellMins, cellMaxs, duration, color )

    end
    debugoverlay.Text( rooms.from, string.format( "%d cells, %d left, %d waiting on surface points, %d of %d looked out of", #rooms.cells, rooms.left, #rooms.waiting, lookedOut, #rooms.lookouts ), duration, false )

end

concommand.Add( "terminator_bigvehicle_debug_interior", function( ply )
    if not IsValid( ply ) or not ply:IsAdmin() then return end
    local name = "terminator_bigvehicle_debug_interior"
    if timer.Exists( name ) then
        timer.Remove( name )
        return

    end
    local rooms = interior.New( ply:GetEyeTrace().HitPos )
    if not rooms then return end
    local nextDraw = 0
    timer.Create( name, 0, 66 * 60, function()
        if not IsValid( ply ) then
            timer.Remove( name )
            return

        end
        interior.Think( rooms, ply:EyePos() )
        if CurTime() < nextDraw then return end
        nextDraw = CurTime() + 0.5
        interior.Draw( rooms, 0.55 )

    end )
end )
