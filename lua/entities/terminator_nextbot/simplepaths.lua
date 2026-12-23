-- GotoPosSimple, but around pits.
-- GotoPosSimple goes in a straight line, off ledges and into pits.
-- SimplePathTo finds a way on foot over the navmesh, pulls a string through it, and GotoPosSimples at each corner.
--
--  ENT.SimplePathSettings = { range = 1600 } -- optional, any of simplePathDefaults' fields
--
--  -- every think, while chasing
--  myTbl.SimplePathTo( self, myTbl, enemyPos, 35, true )
--
-- When the navmesh says it can run straight there, it does, and skips the search, see ENT:CanGoStraightTo.
-- Until there's a route, or when there's no way there on foot, it goes straight too, same as GotoPosSimple.
-- Unlike a full path, it's cheap enough to rebuild every half second, so it keeps up with a moving goal.
-- terminator_simplepath_debug 1 draws them, with developer 1.
--
-- Start reading at ENT:SimplePathTo, at the bottom.

local entMeta = FindMetaTable( "Entity" )
local navMeta = FindMetaTable( "CNavArea" )

-- IsValid on an area, and its neighbour list, both cost a lot on big navmeshes. these cache them, see terminator_navchanges.lua
local fastAreaIsValid = terminator_Extras.fastAreaIsValid
local NavConnectionsChangedSince = terminator_Extras.NavConnectionsChangedSince
local NavAreasChangedSince = terminator_Extras.NavAreasChangedSince
local sharedAdjacentDatas = terminator_Extras.SharedAdjacentDatas

local debugging = CreateConVar( "terminator_simplepath_debug", "0", FCVAR_NONE, "Draw the routes of bots running SimplePathTo. Needs developer 1." ):GetBool()
cvars.AddChangeCallback( "terminator_simplepath_debug", function( _, _, new )
    debugging = tobool( new )

end, "terminator_simplepath_debug" )

-- 1 draws each line straight, 2 draws it along the floor, with every area crossing
local straightCvar = CreateConVar( "terminator_straightline_debug", "0", FCVAR_NONE, "Draw every CanGoStraightTo check, green as far as the line got, red past where it fell off. 2 draws them along the floor, with every area crossing. Needs developer 1." )
local drawingStraight = straightCvar:GetInt() >= 1
local drawingCrossings = straightCvar:GetInt() >= 2
cvars.AddChangeCallback( "terminator_straightline_debug", function( _, _, new )
    local level = tonumber( new ) or 0
    drawingStraight = level >= 1
    drawingCrossings = level >= 2

end, "terminator_straightline_debug" )

-- what ENT.SimplePathSettings falls back to, field by field
local simplePathDefaults = {
    range = 1600, -- further from the goal than this, don't start routing, go straight
    maxIterations = 800, -- connections A* may check, roughly 100 areas. past this the search fails
    maxDrop = 500, -- refuse drops deeper than this
    maxClimb = 150, -- refuse climbs taller than this
    inset = 30, -- corners sit this far in from where the floor stops, so we don't clip walls, or slide off ledges
    cornerReach = 40, -- closer than this to a corner, run at the one after
    budget = 0.001, -- seconds per tick spent finding routes, per bot
    repathInterval = 0.4, -- seconds between new routes, the goal keeps moving
    keepReach = 200, -- when a new search fails, keep the old route while the goal's this close to its end
}

local function setting( myTbl, key )
    local settings = myTbl.SimplePathSettings
    local value = settings and settings[key]
    if value == nil then return simplePathDefaults[key] end
    return value

end


--[[ Area extents, cached ]]

-- GetExtentInfo builds a new table and two Vectors every call, ~1.3µs, and a straight line check asks it ~15 times
-- same shape as GetExtentInfo, but only lo and hi, x and y. shared by every bot, read only
-- wiped whole when the navmesh changes, and every minute so areas nobody walks don't pile up
local extentCacheLifetime = 60
local extentCache
local extentCacheMadeAt = -math.huge

local function extentOf( area )
    local now = SysTime()
    if now - extentCacheMadeAt > extentCacheLifetime or NavConnectionsChangedSince( extentCacheMadeAt ) then
        extentCache = {}
        extentCacheMadeAt = now

    end

    local extent = extentCache[area]
    if extent then return extent end

    local info = navMeta.GetExtentInfo( area )
    extent = {
        lo = { x = info.lo.x, y = info.lo.y },
        hi = { x = info.hi.x, y = info.hi.y },
    }
    extentCache[area] = extent
    return extent

end

hook.Add( "terminator_nextbot_noterms_exist", "terminator_simplepaths_extentcache", function()
    extentCache = nil
    extentCacheMadeAt = -math.huge

end )


--[[ Turning the areas into portals ]]

-- a portal is the stretch of edge we can cross between two areas, { left, right } as we walk through it
-- its ends only get pulled in where the floor stops, open floor split into lots of areas would kink the string at every one

-- shrinks the span by each end's inset, or down to a point if it's too narrow for that, nearer the end with less
local function shrinkSpan( min, max, insetMin, insetMax )
    if max - min > insetMin + insetMax then return min + insetMin, max - insetMax end

    local point = min + ( max - min ) * ( insetMin / ( insetMin + insetMax ) )
    return point, point

end

local function cross2D( origin, a, b )
    return ( a.x - origin.x ) * ( b.y - origin.y ) - ( a.y - origin.y ) * ( b.x - origin.x )

end

local function distSqr2D( a, b )
    local x = a.x - b.x
    local y = a.y - b.y
    return x * x + y * y

end

-- a point on an edge, alongY means the edge runs along y, at x = across
local function edgePoint( alongY, across, along )
    if alongY then return Vector( across, along, 0 ) end
    return Vector( along, across, 0 )

end

local floorStep = 40 -- a neighbor this far up or down still carries the floor on, slopes and stairs

-- NavDir, the wiki lists them but they don't exist in game
local dirNorth = 0 -- -y
local dirEast = 1 -- +x
local dirSouth = 2 -- +y
local dirWest = 3 -- -x

-- the side of an area that faces past an edge's end
local function sideFacing( alongY, outward )
    if alongY then
        return outward < 0 and dirNorth or dirSouth

    end
    return outward < 0 and dirWest or dirEast

end

-- does the floor carry on past this end of the edge, on area's side of it?
-- either area itself goes on past the end, by inset, or a neighbor it's connected to on that side does
-- outward is -1 past the min end, 1 past the max
local function areaCarriesOn( area, alongY, across, endValue, outward, inset )
    local extent = extentOf( area )
    local areaLo = alongY and extent.lo.y or extent.lo.x
    local areaHi = alongY and extent.hi.y or extent.hi.x
    local past = outward < 0 and endValue - areaLo or areaHi - endValue
    if past >= inset then return true end

    -- a spot just inside area, beside the edge, where the neighbor has to be
    local center = navMeta.GetCenter( area )
    local centerAcross = alongY and center.x or center.y
    local sideways = inset * 0.5
    local spot = centerAcross > across and across + sideways or across - sideways

    local side = sideFacing( alongY, outward )
    for _, neighborData in ipairs( sharedAdjacentDatas( area, false ) ) do
        if neighborData.dir ~= side then continue end

        local neighbor = neighborData.area
        local neighborExtent = extentOf( neighbor )
        local lo = alongY and neighborExtent.lo.x or neighborExtent.lo.y
        local hi = alongY and neighborExtent.hi.x or neighborExtent.hi.y
        if lo <= spot and spot <= hi and math.abs( navMeta.ComputeAdjacentConnectionHeightChange( area, neighbor ) ) < floorStep then
            return true

        end
    end
    return false

end

-- areas are axis aligned boxes, so the edge they share is wherever they touch on one axis, and overlap on the other
local function buildPortal( from, to, inset )
    local fromExtent = extentOf( from )
    local toExtent = extentOf( to )
    local fromLo, fromHi = fromExtent.lo, fromExtent.hi
    local toLo, toHi = toExtent.lo, toExtent.hi

    -- how far apart they are on each axis, negative where they overlap
    local gapX = math.max( fromLo.x, toLo.x ) - math.min( fromHi.x, toHi.x )
    local gapY = math.max( fromLo.y, toLo.y ) - math.min( fromHi.y, toHi.y )

    local alongY = gapX >= gapY -- they meet along a line of constant x
    local across, spanMin, spanMax
    if alongY then
        across = ( math.max( fromLo.x, toLo.x ) + math.min( fromHi.x, toHi.x ) ) / 2
        spanMin, spanMax = math.max( fromLo.y, toLo.y ), math.min( fromHi.y, toHi.y )

    else
        across = ( math.max( fromLo.y, toLo.y ) + math.min( fromHi.y, toHi.y ) ) / 2
        spanMin, spanMax = math.max( fromLo.x, toLo.x ), math.min( fromHi.x, toHi.x )

    end

    if spanMax < spanMin then -- they only touch at a corner
        local middle = ( spanMin + spanMax ) / 2
        spanMin, spanMax = middle, middle

    end

    -- both sides of the edge, or we'd clip the corner of whichever one stops
    local minCarriesOn = areaCarriesOn( from, alongY, across, spanMin, -1, inset ) and areaCarriesOn( to, alongY, across, spanMin, -1, inset )
    local maxCarriesOn = areaCarriesOn( from, alongY, across, spanMax, 1, inset ) and areaCarriesOn( to, alongY, across, spanMax, 1, inset )
    local insetMin = minCarriesOn and 0 or inset
    local insetMax = maxCarriesOn and 0 or inset
    if insetMin + insetMax > 0 then
        spanMin, spanMax = shrinkSpan( spanMin, spanMax, insetMin, insetMax )

    end

    local a = edgePoint( alongY, across, spanMin )
    local b = edgePoint( alongY, across, spanMax )
    a.z = navMeta.GetZ( to, a )
    b.z = navMeta.GetZ( to, b )

    -- order them left then right, looking from the middle of where we are to the middle of where we're going
    local fromCenter = navMeta.GetCenter( from )
    if cross2D( fromCenter, navMeta.GetCenter( to ), a ) < 0 then
        a, b = b, a

    end
    return { a, b }

end

-- portals only change when the navmesh does, and bots chasing the same player cross the same edges
-- [inset][from id][to id] = portal, shared by every bot, read only
-- wiped whole when connections change, and every minute so edges nobody crosses don't pile up, same as pathoverrides' adjacency cache
local portalCacheLifetime = 60
local portalCache
local portalCacheMadeAt = -math.huge

local function portalBetween( from, to, inset )
    local now = SysTime()
    if now - portalCacheMadeAt > portalCacheLifetime or NavConnectionsChangedSince( portalCacheMadeAt ) then
        portalCache = {}
        portalCacheMadeAt = now

    end

    local byFrom = portalCache[inset]
    if not byFrom then
        byFrom = {}
        portalCache[inset] = byFrom

    end
    local fromId = navMeta.GetID( from )
    local byTo = byFrom[fromId]
    if not byTo then
        byTo = {}
        byFrom[fromId] = byTo

    end
    local toId = navMeta.GetID( to )
    local portal = byTo[toId]
    if not portal then
        portal = buildPortal( from, to, inset )
        byTo[toId] = portal

    end
    return portal

end

hook.Add( "terminator_nextbot_noterms_exist", "terminator_simplepaths_portalcache", function()
    portalCache = nil
    portalCacheMadeAt = -math.huge

end )

-- a route is the corridor of areas A* found, and the portals between them
-- portals[i] goes from corridor[i] into corridor[i + 1]. the last portal is the goal, it's updated as the goal moves
-- foundAt is from before A* started, so fastAreaIsValid can skip the IsValid scan until the navmesh changes
local function buildRoute( corridor, inset, foundAt )
    local areas = {}
    local indexByArea = {}
    for _, area in ipairs( corridor ) do
        if not fastAreaIsValid( area, foundAt ) then return end
        if area == areas[#areas] then continue end -- A* lists the area twice when we start in the goal's area

        areas[#areas + 1] = area
        indexByArea[area] = #areas

    end

    local portals = {}
    for i = 1, #areas - 1 do
        if i % 10 == 0 then
            coroutine.yield()
            if not fastAreaIsValid( areas[i], foundAt ) or not fastAreaIsValid( areas[i + 1], foundAt ) then return end

        end
        portals[i] = portalBetween( areas[i], areas[i + 1], inset )

    end

    local goalPortal = {}
    portals[#areas] = goalPortal

    return {
        areas = areas,
        indexByArea = indexByArea,
        portals = portals,
        goalPortal = goalPortal,
        lastIndex = 1,
        foundAt = foundAt,
    }
end


--[[ Going straight, when the navmesh says we can ]]

-- a navmesh raycast, it walks a line from area to area through their connections, like a bot running along it would
-- a slope's walkable if it's connected, an overpass isn't connected to the floor under it, a pit or a hole has nothing across it
-- so no traces, and no heights to track

local cornerTolerance = 1 -- a line leaving through a corner is on both sides' edges
local maxLineAreas = 200 -- a line crossing more areas than this isn't worth finishing
local heightReach = 80 -- the goal can be this far above or below the floor under it, a jumping player
local finishReach = 64 -- the line can leave the navmesh this close to its end, players stand on props
local startReach = 32 -- we can be this far off our area and still start from it, it lags behind us

local function inside2D( extent, pos )
    local lo, hi = extent.lo, extent.hi
    return pos.x >= lo.x and pos.x <= hi.x and pos.y >= lo.y and pos.y <= hi.y

end

-- the neighbor on that side of area, that the line crosses into at x, y
local function neighborAt( area, side, x, y, maxClimb, maxDrop )
    local alongY = side == dirEast or side == dirWest -- east and west edges run along y
    local along = alongY and y or x
    for _, neighborData in ipairs( sharedAdjacentDatas( area, false ) ) do
        if neighborData.dir ~= side then continue end

        local neighbor = neighborData.area
        local extent = extentOf( neighbor )
        local lo = alongY and extent.lo.y or extent.lo.x
        local hi = alongY and extent.hi.y or extent.hi.x
        if along >= lo - cornerTolerance and along <= hi + cornerTolerance then
            local heightChange = navMeta.ComputeAdjacentConnectionHeightChange( area, neighbor )
            if heightChange <= maxClimb and heightChange >= -maxDrop then return neighbor end

        end
    end
end

local lineDrawHeight = 4 -- drawn this far above the floor, or it z-fights with it

-- for drawing, x, y on area's floor
local function addPoint( points, area, x, y )
    local point = Vector( x, y, 0 )
    point.z = navMeta.GetZ( area, point ) + lineDrawHeight
    points[#points + 1] = point

end

-- walks the line from start, in area, to goal
-- returns the area it ended in, when it got to the area under goal, or left the navmesh within reach of it
-- nil when it fell off, and where it fell off the edge of the navmesh, if it did
-- with points, fills it with where the line crossed each area's floor, for drawing
local function walkLine( area, start, goal, reach, maxClimb, maxDrop, points )
    local startX, startY = start.x, start.y
    local dx, dy = goal.x - startX, goal.y - startY
    local length = math.sqrt( dx * dx + dy * dy )
    if points then addPoint( points, area, startX, startY ) end
    if length < 1 then return area end

    local lastExit = -math.huge -- not 0, a start on the edge we're heading out of leaves at 0
    for _ = 1, maxLineAreas do
        local extent = extentOf( area )
        if inside2D( extent, goal ) then
            if points then addPoint( points, area, goal.x, goal.y ) end
            return area

        end

        -- how far along the line, 0 to 1, it leaves area on each axis
        local lo, hi = extent.lo, extent.hi
        local exitX, sideX = math.huge, nil
        if dx > 0 then
            exitX, sideX = ( hi.x - startX ) / dx, dirEast

        elseif dx < 0 then
            exitX, sideX = ( lo.x - startX ) / dx, dirWest

        end
        local exitY, sideY = math.huge, nil
        if dy > 0 then
            exitY, sideY = ( hi.y - startY ) / dy, dirSouth

        elseif dy < 0 then
            exitY, sideY = ( lo.y - startY ) / dy, dirNorth

        end

        local exit = math.min( exitX, exitY )
        if exit <= lastExit then return end -- a neighbor picked at a corner the line only grazed, it never went through it
        lastExit = exit

        local x, y = startX + dx * exit, startY + dy * exit
        if points then addPoint( points, area, x, y ) end

        if ( 1 - exit ) * length < reach then
            if points then addPoint( points, area, goal.x, goal.y ) end
            return area

        end

        local throughCorner = math.abs( exitX - exitY ) * length < cornerTolerance
        local nextArea
        if exitX < exitY or throughCorner then
            nextArea = neighborAt( area, sideX, x, y, maxClimb, maxDrop )

        end
        if not nextArea and ( exitY < exitX or throughCorner ) then
            nextArea = neighborAt( area, sideY, x, y, maxClimb, maxDrop )

        end
        if not nextArea then
            local edge = Vector( x, y, 0 )
            edge.z = navMeta.GetZ( area, edge )
            return nil, edge

        end

        if points then addPoint( points, nextArea, x, y ) end -- the same spot on the next floor, steps show up as a vertical line
        area = nextArea

    end
end

local colorLineWalked = Color( 0, 255, 0 )
local colorLineFell = Color( 255, 0, 0 )
local lineDrawTime = 0.3 -- about how often a bot checks

-- walkLine, drawn when terminator_straightline_debug is 2
-- green along the floor as far as it got, a small cross at each area crossing, red from where it fell off to where it was going
local function walkLineDrawn( area, start, goal, reach, maxClimb, maxDrop )
    if not drawingCrossings then return walkLine( area, start, goal, reach, maxClimb, maxDrop ) end

    local points = {}
    local endArea, edge = walkLine( area, start, goal, reach, maxClimb, maxDrop, points )
    for i = 2, #points do
        debugoverlay.Line( points[i - 1], points[i], lineDrawTime, colorLineWalked, true )
        debugoverlay.Cross( points[i], 2, lineDrawTime, colorLineWalked, true )

    end
    if not endArea then
        local fellPos = points[#points]
        debugoverlay.Line( fellPos, goal, lineDrawTime, colorLineFell, true )
        debugoverlay.Cross( fellPos, 10, lineDrawTime, colorLineFell, true )

    end
    return endArea, edge

end

-- m_NavArea can be removed under us. IsValid on an area costs a scan of the whole navmesh, so only check when it changes, or the navmesh does
-- not fastAreaIsValid, after a change that falls back to IsValid every call, and never moves the time on
local function myAreaIsValid( myTbl, area )
    if area == myTbl.term_StraightArea and not NavAreasChangedSince( myTbl.term_StraightAreaValidSince ) then return true end

    local checkedAt = SysTime() -- before the check, see fastAreaIsValid
    if not IsValid( area ) then return false end

    myTbl.term_StraightArea = area
    myTbl.term_StraightAreaValidSince = checkedAt
    return true

end

-- our area, and where on it our lines start. nil when we're off the navmesh
local function lineStart( me, myTbl, myPos )
    local area = myTbl.GetCurrentNavArea( me, myTbl )
    if not area or not myAreaIsValid( myTbl, area ) then return end

    local start = myPos
    if not inside2D( extentOf( area ), myPos ) then
        start = navMeta.GetClosestPointOnArea( area, myPos )
        if distSqr2D( start, myPos ) > startReach ^ 2 then return end

    end
    return area, start

end

-- returns whether we can, and where the first line to fall off the navmesh did, if one did
local function canGoStraight( me, myTbl, myPos, goal )
    local area, start = lineStart( me, myTbl, myPos )
    if not area then return false end

    local maxClimb = setting( myTbl, "maxClimb" )
    local maxDrop = setting( myTbl, "maxDrop" )

    -- when drawing them all, every line gets tried, even after one's already said no
    local canGo = true

    local endArea, edge = walkLineDrawn( area, start, goal, finishReach, maxClimb, maxDrop )
    if not endArea then
        canGo = false

    elseif math.abs( goal.z - navMeta.GetZ( endArea, goal ) ) > heightReach then -- they're up on an overpass, or down under one
        if drawingCrossings then debugoverlay.Text( goal, "other floor", lineDrawTime, false ) end
        canGo = false

    end
    if not canGo and not drawingCrossings then return false, edge end

    -- the line's thin, we aren't. one either side, our half width out, so we don't run along a ledge half hanging off it
    local dx, dy = goal.x - start.x, goal.y - start.y
    local length = math.sqrt( dx * dx + dy * dy )
    if length < 1 then return canGo, edge end

    local halfWidth = entMeta.OBBMaxs( me ).x
    local offsetX, offsetY = -dy / length * halfWidth, dx / length * halfWidth
    for side = -1, 1, 2 do
        local sideStart = Vector( start.x + offsetX * side, start.y + offsetY * side, start.z )
        -- already hugging the edge on this side, the middle line still catches pits
        local sideArea = walkLineDrawn( area, start, sideStart, 0, maxClimb, maxDrop )
        if sideArea and inside2D( extentOf( sideArea ), sideStart ) then
            local sideGoal = Vector( goal.x + offsetX * side, goal.y + offsetY * side, goal.z )
            local sideEnd, sideEdge = walkLineDrawn( sideArea, sideStart, sideGoal, finishReach, maxClimb, maxDrop )
            if not sideEnd then
                edge = edge or sideEdge
                if not drawingCrossings then return false, edge end
                canGo = false

            end
        end
    end
    return canGo, edge

end

local straightCacheTime = 0.3 -- seconds
local straightCacheReach = 32 -- a goal, and us, this close to last time's counts as the same check

--[[---------------------------------------------------------
    ENT:CanGoStraightTo
    @desc Can we GotoPosSimple straight there, without running into a pit, a wall, or off a ledge?
        Walks the line over the navmesh, through its connections, so a hole in the navmesh says no, even over real floor.
        Remembers its last two answers for a moment, so callers can ask every tick.
    @param myTbl: The bot's entity table.
    @param pos: Where we'd go.
    @return: bool
    @return: Where a line fell off the edge of the navmesh, when one did. Shared, don't mutate it.
--]]---------------------------------------------------------
function ENT:CanGoStraightTo( myTbl, pos )
    local myPos = entMeta.GetPos( self )
    local cur = CurTime()

    -- two, GotoPosSimple asks about corners while SimplePathTo asks about the goal
    local cache = myTbl.term_StraightCache
    if not cache then
        cache = { {}, {} }
        myTbl.term_StraightCache = cache

    end
    local reachSqr = straightCacheReach ^ 2
    for _, entry in ipairs( cache ) do
        if entry.at and cur - entry.at < straightCacheTime and entry.goal:DistToSqr( pos ) < reachSqr and entry.from:DistToSqr( myPos ) < reachSqr then
            return entry.result, entry.edge

        end
    end

    local result, edge = canGoStraight( self, myTbl, myPos, pos )
    if drawingStraight and not drawingCrossings then -- one line a check, for watching a horde
        debugoverlay.Line( myPos, pos, lineDrawTime, result and colorLineWalked or colorLineFell, true )

    end

    local oldest = ( cache[1].at or 0 ) <= ( cache[2].at or 0 ) and cache[1] or cache[2]
    oldest.goal = Vector( pos )
    oldest.from = myPos
    oldest.result = result
    oldest.edge = edge
    oldest.at = cur
    return result, edge

end

local walkLineReach = 8 -- the path's corners sit on area edges, this covers rounding

--[[---------------------------------------------------------
    ENT:CanWalkLineTo
    @desc Only CanGoStraightTo's middle line, and it has to get right up to pos.
        For a corner we're about to head for, like our path's next segment.
        Not cached, ask when the corner changes, not every tick.
    @param myTbl: The bot's entity table.
    @param pos: Where we'd go.
    @return: bool
    @return: Where the line fell off the edge of the navmesh. nil when it didn't, or we're off the navmesh.
--]]---------------------------------------------------------
function ENT:CanWalkLineTo( myTbl, pos )
    local area, start = lineStart( self, myTbl, entMeta.GetPos( self ) )
    if not area then return false end

    local endArea, edge = walkLineDrawn( area, start, pos, walkLineReach, setting( myTbl, "maxClimb" ), setting( myTbl, "maxDrop" ) )
    return endArea ~= nil, edge

end


--[[ Running off a cliff ]]

-- CanGoStraightTo finds where the navmesh ends, then we probe past it, a bot's width a step
-- a wall stops us, so it isn't a cliff. floor we could jump back up from isn't one either, it's a hole in the navmesh

local cliffProbes = 3
local cliffResult = {}
local cliffTrace = { mask = MASK_NPCSOLID, output = cliffResult }
local colorProbeWall = Color( 255, 150, 0 )

--[[---------------------------------------------------------
    ENT:IsAboutToRunOffCliff
    @desc Would running straight at pos take us off a drop deeper than our JumpHeight? We couldn't get back up.
        Traces only when the line to pos falls off the navmesh, up to 3 hull traces down past the edge.
    @param myTbl: The bot's entity table.
    @param pos: Where we're heading.
    @return: bool
--]]---------------------------------------------------------
function ENT:IsAboutToRunOffCliff( myTbl, pos )
    local canGo, edge = myTbl.CanGoStraightTo( self, myTbl, pos )
    if canGo or not edge then return false end -- no edge, the line can fail by ending under an overpass, or starting off the navmesh

    local myPos = entMeta.GetPos( self )
    local dx, dy = pos.x - myPos.x, pos.y - myPos.y
    local length = math.sqrt( dx * dx + dy * dy )
    if length < 1 then return false end

    local mins, maxs = entMeta.OBBMins( self ), entMeta.OBBMaxs( self )
    local stepX, stepY = dx / length * ( maxs.x - mins.x ), dy / length * ( maxs.y - mins.y )
    local stepHeight = myTbl.StepHeight
    local depth = Vector( 0, 0, stepHeight + myTbl.JumpHeight )

    cliffTrace.mins = mins
    cliffTrace.maxs = maxs
    cliffTrace.filter = self
    for i = 1, cliffProbes do
        local start = Vector( edge.x + stepX * i, edge.y + stepY * i, edge.z + stepHeight )
        if bit.band( util.PointContents( start ), CONTENTS_SOLID ) ~= 0 then -- inside the world, a wall
            if drawingCrossings then debugoverlay.Cross( start, 10, lineDrawTime, colorProbeWall, true ) end
            return false

        end

        cliffTrace.start = start
        cliffTrace.endpos = start - depth
        util.TraceHull( cliffTrace )

        if drawingCrossings then
            local color = colorLineWalked
            if cliffResult.StartSolid then
                color = colorProbeWall

            elseif not cliffResult.Hit then
                color = colorLineFell

            end
            debugoverlay.Line( start, cliffResult.HitPos, lineDrawTime, color, true )

        end

        if cliffResult.StartSolid then return false end -- a wall
        if not cliffResult.Hit then return true end

    end
    return false

end

hook.Add( "terminator_nextbot_noterms_exist", "terminator_simplepaths_clifftrace", function()
    table.Empty( cliffResult )
    cliffTrace.filter = nil

end )


--[[ Finding the route, a slice per tick ]]

-- state.status says how the last search went, for the debug drawing

local function startSearch( me, myTbl, state, goal )
    local startArea = myTbl.GetCurrentNavArea( me, myTbl )
    local goalArea = terminator_Extras.getNearestNav( goal )

    -- the bot's usual costs, avoided areas, heat and all, but on foot
    local locoData = terminator_Extras.BuildPathLocoData( me, myTbl )
    locoData.canUseLadders = false
    locoData.jumpHeight = setting( myTbl, "maxClimb" ) -- the cost generator refuses climbs this tall
    locoData.maxDrop = setting( myTbl, "maxDrop" )
    locoData.pathAreasAdditionalCost = locoData.pathAreasAdditionalCost or {} -- only exists while SetupPathShell runs

    local searchTbl = { MaxPathingIterations = setting( myTbl, "maxIterations" ) }
    local inset = setting( myTbl, "inset" )

    -- counts the connections A* checks, so the drawing can show how hard it tried
    local generator = myTbl.NavMeshPathCostGenerator
    state.checked = 0
    local function costGenerator( ... )
        state.checked = state.checked + 1
        return generator( ... )

    end

    state.searchGoal = goal
    state.search = coroutine.create( function()
        local foundAt = SysTime() -- before A* checks the areas are valid, see fastAreaIsValid
        local _, corridor, reached, status = terminator_Extras.Astar( me, searchTbl, startArea, goal, goalArea, costGenerator, locoData )
        -- A* checks these itself, no point paying for the IsValid scans twice
        if status == "fail1" then return nil, "no navarea under us, or them" end
        -- when A* runs out of iterations, its corridor goes to whatever got closest. with a pit in the way, that's the edge of it
        if status == "succeed2" then return nil, "ran out of searching" end
        if not reached or not corridor then return nil, "no way there on foot, " .. tostring( status ) end

        local route = buildRoute( corridor, inset, foundAt )
        if not route then return nil, "navmesh changed while searching" end

        return route, "found a route"

    end )
end

-- a failed search shouldn't throw away a route that still gets us there
local function stillGetsThere( route, goal, keepReach )
    if not route then return false end

    local lastArea = route.areas[#route.areas]
    if not fastAreaIsValid( lastArea, route.foundAt ) then return false end

    return navMeta.GetClosestPointOnArea( lastArea, goal ):DistToSqr( goal ) < keepReach ^ 2

end

local function searchFinished( myTbl, state, route, status )
    state.search = nil
    state.status = status
    if route then
        state.route = route
        state.stale = nil

    elseif stillGetsThere( state.route, state.searchGoal, setting( myTbl, "keepReach" ) ) then
        state.stale = true

    else
        state.route = nil

    end
end

-- A* yields constantly, so it runs in its own coroutine, inside whichever one called us
local function pumpSearch( myTbl, state, budget )
    local search = state.search
    local started = SysTime()
    while SysTime() - started < budget do
        local noErrors, result, status = coroutine.resume( search )
        if not noErrors then
            ErrorNoHalt( "terminator simplepath search errored: " .. tostring( result ) .. "\n" )
            searchFinished( myTbl, state, nil, "search errored, see console" )
            return

        end
        if coroutine.status( search ) == "dead" then
            searchFinished( myTbl, state, result, status )
            return

        end
    end
end


--[[ Pulling the string through the portals ]]

local function same2D( a, b )
    return distSqr2D( a, b ) < 1

end

-- Mikko Mononen's simple stupid funnel algorithm
-- walks the portals from index from, returns the first corner further than minDistSqr from start, or the goal
-- with allCorners, collects every corner into it instead, for drawing
local function pullString( start, portals, from, minDistSqr, allCorners )
    local apex, left, right = start, start, start
    local apexI, leftI, rightI = from - 1, from - 1, from - 1

    local i = from
    while i <= #portals do
        local portal = portals[i]
        local newLeft, newRight = portal[1], portal[2]
        local newApex

        -- tighten the right side of the funnel
        if cross2D( apex, right, newRight ) >= 0 then
            if same2D( apex, right ) or cross2D( apex, left, newRight ) < 0 then
                right, rightI = newRight, i

            else -- it crossed over the left side, so the left is a corner
                newApex, apexI = left, leftI

            end
        end

        -- tighten the left side
        if not newApex and cross2D( apex, left, newLeft ) <= 0 then
            if same2D( apex, left ) or cross2D( apex, right, newLeft ) > 0 then
                left, leftI = newLeft, i

            else
                newApex, apexI = right, rightI

            end
        end

        if newApex then
            apex = newApex
            if allCorners then
                allCorners[#allCorners + 1] = apex

            elseif distSqr2D( start, apex ) > minDistSqr then
                return apex

            end
            -- start a new funnel from the corner
            left, right = apex, apex
            leftI, rightI = apexI, apexI
            i = apexI + 1

        else
            i = i + 1

        end
    end

    local goal = portals[#portals][1]
    if allCorners then
        allCorners[#allCorners + 1] = goal

    end
    return goal

end


--[[ Drawing ]]

local debugDrawInterval = 0.1
local colorPortal = Color( 0, 150, 255 )
local colorString = Color( 0, 255, 0 )
local colorStaleString = Color( 0, 90, 0 ) -- the last search failed, we're still running the one before
local colorStraight = Color( 0, 255, 255 )
local colorSearching = Color( 255, 255, 0 )
local colorNoRoute = Color( 255, 0, 0 )

-- how the last search went, above our head
local function drawStatus( me, state, myPos, lifetime )
    local text
    if state.search then
        text = "searching, " .. state.checked .. " connections so far"

    else
        text = ( state.status or "not searched yet" ) .. ", " .. ( state.checked or 0 ) .. " connections"

    end
    if state.route and state.stale then
        text = text .. ", running the last route"

    end

    local textPos = Vector( myPos.x, myPos.y, myPos.z + entMeta.OBBMaxs( me ).z + 10 )
    debugoverlay.Text( textPos, text, lifetime, false )

end

local function debugDraw( me, state, myPos, goal, from )
    local cur = CurTime()
    if ( state.nextDebugDraw or 0 ) > cur then return end
    state.nextDebugDraw = cur + debugDrawInterval
    local lifetime = debugDrawInterval + 0.02

    drawStatus( me, state, myPos, lifetime )

    local route = state.route
    if not route then
        -- straight at them. cyan when the navmesh says we can, yellow while a route's being found, red when there's none
        local color = colorNoRoute
        if state.straight then
            color = colorStraight

        elseif state.search then
            color = colorSearching

        end
        debugoverlay.Line( myPos, goal, lifetime, color, true )
        return

    end

    local portals = route.portals
    for i = from, #portals - 1 do
        debugoverlay.Line( portals[i][1], portals[i][2], lifetime, colorPortal, true )

    end

    local stringColor = state.stale and colorStaleString or colorString
    local corners = {}
    pullString( myPos, portals, from, 0, corners )
    local last = myPos
    for _, corner in ipairs( corners ) do
        debugoverlay.Line( last, corner, lifetime, stringColor, true )
        debugoverlay.Cross( corner, 8, lifetime, stringColor, true )
        last = corner

    end
end


--[[ Following it ]]

local followGap = 0.5 -- seconds without a SimplePathTo call, and we've stopped following

-- the next corner on the route to goal, nil to go straight
-- returns true too when the corner is the end of the route
local function nextCorner( me, myTbl, goal )
    local state = myTbl.term_SimplePath
    if not state then
        state = { nextSearch = 0 }
        myTbl.term_SimplePath = state

    end
    -- we went off doing something else, the route's from wherever we were back then
    if state.route and CurTime() - state.lastUsed > followGap then
        state.route = nil

    end
    state.lastUsed = CurTime()

    -- range only decides when to start routing. a route can lead away from the goal, out past range, before it leads back
    -- once on one, it ends when searches fail, and the old route no longer gets us there
    local myPos = entMeta.GetPos( me )
    if not state.route and myPos:DistToSqr( goal ) > setting( myTbl, "range" ) ^ 2 then
        state.search = nil
        state.status = "goal out of range"
        if debugging then debugDraw( me, state, myPos, goal ) end
        return

    end

    -- straight there beats any route, and costs no search
    if CurTime() > state.nextSearch then
        state.nextSearch = CurTime() + setting( myTbl, "repathInterval" )
        state.straight = myTbl.CanGoStraightTo( me, myTbl, goal )
        if state.straight then
            state.search = nil
            state.route = nil
            state.status = "straight there"

        elseif not state.search then
            startSearch( me, myTbl, state, goal )

        end
    end
    if state.straight then
        if debugging then debugDraw( me, state, myPos, goal ) end
        return

    end
    if state.search then
        pumpSearch( myTbl, state, setting( myTbl, "budget" ) )

    end

    local route = state.route
    if not route then
        if debugging then debugDraw( me, state, myPos, goal ) end
        return

    end

    local areas = route.areas
    local lastArea = areas[#areas]
    if not fastAreaIsValid( lastArea, route.foundAt ) then
        state.route = nil
        state.status = "navmesh changed under us"
        return

    end

    -- off the corridor, keep going from where we last were on it until the next route
    -- keyed by the area itself, nil and removed areas just aren't in it, no IsValid needed
    local myArea = myTbl.GetCurrentNavArea( me, myTbl )
    local from = myArea and route.indexByArea[myArea] or route.lastIndex
    route.lastIndex = from

    local goalPoint = navMeta.GetClosestPointOnArea( lastArea, goal )
    local goalPortal = route.goalPortal
    goalPortal[1] = goalPoint
    goalPortal[2] = goalPoint

    if debugging then debugDraw( me, state, myPos, goal, from ) end

    local corner = pullString( myPos, route.portals, from, setting( myTbl, "cornerReach" ) ^ 2 )
    return corner, corner == goalPoint

end

--[[---------------------------------------------------------
    ENT:SimplePathTo
    @desc GotoPosSimple, but around pits.
        Call it every think, it spends a slice of time per call finding the route.
        Goes straight while there's no route yet, or no way there on foot. Only starts routing within the range setting.
    @param myTbl: The bot's entity table.
    @param pos: Where we're going.
    @param distance: How close to get to pos, same as GotoPosSimple's.
    @param noAdapt: Same as GotoPosSimple's.
--]]---------------------------------------------------------
function ENT:SimplePathTo( myTbl, pos, distance, noAdapt )
    local corner, isEnd = nextCorner( self, myTbl, pos )
    if not corner or isEnd then
        myTbl.GotoPosSimple( self, myTbl, pos, distance, noAdapt )

    else
        myTbl.GotoPosSimple( self, myTbl, corner, 5, noAdapt ) -- measured from our hull, so well under cornerReach

    end
end

--[[---------------------------------------------------------
    ENT:IsOnSimplePath
    @desc Is SimplePathTo running us along a route right now, not straight at the goal?
    @param myTbl: The bot's entity table.
    @return: bool
--]]---------------------------------------------------------
function ENT:IsOnSimplePath( myTbl )
    local state = myTbl.term_SimplePath
    if not state or not state.route then return false end

    return CurTime() - state.lastUsed < followGap -- SimplePathTo stopped being called, we're doing something else

end

local distanceLeftInterval = 0.2 -- seconds it's cached for, pulling the whole string every tick adds up

--[[---------------------------------------------------------
    ENT:SimplePathDistanceLeft
    @desc How far we have left to run along the route, around corners.
        Use it to tell if we're getting anywhere, a route can lead away from the goal before it leads to it.
    @param myTbl: The bot's entity table.
    @return: The distance, nil when IsOnSimplePath is false.
--]]---------------------------------------------------------
function ENT:SimplePathDistanceLeft( myTbl )
    if not myTbl.IsOnSimplePath( self, myTbl ) then return end

    local state = myTbl.term_SimplePath
    local route = state.route
    local cur = CurTime()
    if state.distanceLeftRoute == route and state.distanceLeftAt > cur then return state.distanceLeft end

    local last = entMeta.GetPos( self )
    local corners = {}
    pullString( last, route.portals, route.lastIndex, 0, corners )

    local distance = 0
    for _, corner in ipairs( corners ) do
        distance = distance + last:Distance( corner )
        last = corner

    end

    state.distanceLeft = distance
    state.distanceLeftRoute = route
    state.distanceLeftAt = cur + distanceLeftInterval
    return distance

end
