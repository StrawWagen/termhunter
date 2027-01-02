-- the navmesh in regions, patches you can walk all over, both ways, without a jump, a drop or a ladder
-- they whittle a navmesh of 40k areas down to the corridor A* has to worry about, that's it
--
-- local corridor = navRegions.Corridor( bot, locoData, startArea, goalArea )
-- if corridor then generator = navRegions.KeepInside( corridor, generator ) end -- and A* as usual
--
-- a corridor isn't a promise, a locked door can still be in the way. A* failing inside one has to search without it
-- bots path with these, see astarInRegions in pathoverrides.lua
--
-- Trips say which cubes of navmesh to build first, the ones between a bot and where it's going, the rest fill in slowly
-- Building cuts up a cube, Crossings are the ways between regions, The corridor walks them
-- the cubes, the builder and the search are terminator_regions/sv_regions.lua's
terminator_Extras.navRegions = terminator_Extras.navRegions or {}
local navRegions = terminator_Extras.navRegions

local regions = terminator_Extras.regions
local timing = terminator_Extras.bigVehicleTiming

local cfg = terminator_Extras.TuningTable( navRegions, "Cfg", {
    regionSize = 512, -- at 1024 the worst searches on gm_fork checked 10 times as much
    tripSeconds = 30, -- a bot's cubes are built first for this long after it last built a path
    -- a trip's cubes are in an oval round it, going through one is at most this much longer than straight there
    -- on gm_fork, 20 far paths got as far with these as with the whole map built, and that was 29% of it
    -- 1.1 and 1000 was 15%, but 3 of them didn't get there
    ovalStretch = 1.3, -- times as far
    ovalExtra = 1500, -- plus this, or a short trip gets no room to go round anything
    forgetAfter = 300, -- seconds since the last bot went, then they go one a tick
} )

local debugVar = CreateConVar( "term_debug_navregions", 0, FCVAR_NONE, "Draw the navmesh regions near you, and the ways out of the ones you're looking at, and print how building them's going? Drawing needs developer 1", 0, 1 )

local entMeta = FindMetaTable( "Entity" )
local navMeta = FindMetaTable( "CNavArea" )
local GetID = navMeta.GetID
local GetCenter = navMeta.GetCenter
local SysTime = SysTime

-- [area id] = its region. a region has its areaIds, and its exits, every connection that leaves it
-- kept over autorefresh with the chunks, they're expensive
navRegions.regionOf = navRegions.regionOf or {}
-- [chunk key] = { [chunk key] = true }, which chunks have exits into it
navRegions.leadsInto = navRegions.leadsInto or {}
navRegions.usedAt = navRegions.usedAt or {} -- [chunk key] = CurTime() there was last a bot out, see regions.ForgetUnused
-- [bot] = where it's going, see Trips
navRegions.trips = navRegions.trips or {}

local regionOf = navRegions.regionOf
local leadsInto = navRegions.leadsInto
local usedAt = navRegions.usedAt
local trips = navRegions.trips

local function keyAt( kind, pos )
    return regions.ChunkKey( regions.ChunkAt( kind, pos ) )

end

--[[------------------------------------
    Trips
    each bot's own, from where it is to where it's going, noted whenever it asks for a corridor
    the cubes round a bot aren't worth much, it's the whole way there being built that makes a corridor
--------------------------------------]]

local ovals = {} -- every live trip's, ones between the same two cubes are only in here once
local ovalsWorkedOutAt = -math.huge

local function workOutOvals()
    ovalsWorkedOutAt = CurTime()
    ovals = {}
    local seen = {}
    for bot, trip in pairs( trips ) do
        if CurTime() > trip.till then
            trips[bot] = nil
            continue

        end
        local name = trip.fromKey .. " " .. trip.toKey
        if seen[name] then continue end
        seen[name] = true
        ovals[#ovals + 1] = trip.oval

    end
end

local function liveOvals()
    if CurTime() - ovalsWorkedOutAt > 1 then workOutOvals() end
    return ovals

end

local function makeOval( from, to )
    local direct = from:Distance( to )
    local fromX, fromY, fromZ = from:Unpack()
    local toX, toY, toZ = to:Unpack()
    return {
        fromX = fromX,
        fromY = fromY,
        fromZ = fromZ,
        toX = toX,
        toY = toY,
        toZ = toZ,
        direct = direct,
        most = direct * ( cfg.ovalStretch - 1 ) + cfg.ovalExtra,
    }
end

-- how much longer a trip gets by going through the middle of a cube, nil when that's outside its oval
local function detourThrough( oval, key )
    local size = cfg.regionSize
    local cx, cy, cz = regions.ChunkCoords( key )
    local x = ( cx + 0.5 ) * size
    local y = ( cy + 0.5 ) * size
    local z = ( cz + 0.5 ) * size
    local fromStart = math.sqrt( ( x - oval.fromX ) ^ 2 + ( y - oval.fromY ) ^ 2 + ( z - oval.fromZ ) ^ 2 )
    local toGoal = math.sqrt( ( x - oval.toX ) ^ 2 + ( y - oval.toY ) ^ 2 + ( z - oval.toZ ) ^ 2 )
    local detour = math.max( fromStart + toGoal - oval.direct, 0 )
    return detour <= oval.most and detour or nil

end

local function leastDetour( key )
    local least
    for _, oval in ipairs( liveOvals() ) do
        local detour = detourThrough( oval, key )
        if detour and ( not least or detour < least ) then least = detour end

    end
    return least

end

-- there's more of this trip's oval on the way
local function stillBuilding( kind, trip )
    local job = kind.building
    if job and detourThrough( trip.oval, job.key ) then return true end
    for _, key in ipairs( kind.queue ) do
        if detourThrough( trip.oval, key ) then return true end

    end
    return false

end

-- where the bot's going now, and both ends get built
local function noteTrip( kind, me, startArea, goalArea )
    local from = GetCenter( startArea )
    local to = GetCenter( goalArea )
    local fromKey = keyAt( kind, from )
    local toKey = keyAt( kind, to )
    local trip = trips[me]
    if not trip or trip.fromKey ~= fromKey or trip.toKey ~= toKey then
        local sameGoal = trip and trip.toKey == toKey
        trip = {
            fromKey = fromKey,
            toKey = toKey,
            oval = makeOval( from, to ),
            foundNoWay = sameGoal and trip.foundNoWay, -- the last walk got nowhere, see Corridor
        }
        trips[me] = trip
        ovalsWorkedOutAt = -math.huge
        kind.nextSort = 0

    end
    trip.till = CurTime() + cfg.tripSeconds
    regions.Wake( kind, fromKey )
    regions.Wake( kind, toKey )
    return trip

end

--[[------------------------------------
    Building
    an area's in the cube its centre's in
--------------------------------------]]

local stepHeight = 18 -- every bot can walk this, anything taller is a climb

local touchRoom = Vector( 1, 1, 1 ) -- so what the cube's areas touch comes along, see CacheAdjacentDatas

-- the cube's areas, and every area that overlaps it, as boxes, see AreaBox
local function boxesInChunk( kind, chunk )
    local here = {}
    local nearby = {}
    local mins, maxs = regions.ChunkBounds( kind, chunk.key )
    for _, area in ipairs( navmesh.FindInBox( mins - touchRoom, maxs + touchRoom ) ) do
        local box = terminator_Extras.AreaBox( area )
        nearby[#nearby + 1] = box
        if keyAt( kind, box ) == chunk.key then here[#here + 1] = box end

    end
    return here, nearby

end

-- [area id] = { [area id] = true }, where you can walk to from each area, without leaving the cube
local function walksFrom( here, nearby, foundAt )
    local fastAreaIsValid = terminator_Extras.fastAreaIsValid
    local isHere = {}
    for _, box in ipairs( here ) do isHere[box.id] = true end

    local walks = {}
    for _, box in ipairs( here ) do
        timing.Yield()
        -- the boxes are from before the yields, an area could have gone, or been moved
        if terminator_Extras.NavConnectionsChangedSince( foundAt ) then
            if not fastAreaIsValid( box.area, foundAt ) then continue end

        else
            terminator_Extras.CacheAdjacentDatas( box, nearby )

        end

        local walksTo = {}
        walks[box.id] = walksTo
        for _, way in ipairs( terminator_Extras.SharedAdjacentDatas( box.area, true ) ) do
            local toId = GetID( way.area )
            if way.ladder or not isHere[toId] then continue end
            if math.abs( navMeta.ComputeAdjacentConnectionHeightChange( box.area, way.area ) ) >= stepHeight then continue end
            walksTo[toId] = true

        end
    end
    return walks

end

-- everything you can walk to from firstId and back, without leaving the chunk
local function floodRegion( firstId, walks, regionHere )
    local region = {
        areaIds = {},
        exits = {},
    }
    local areaIds = region.areaIds
    local toDo = { firstId }
    regionHere[firstId] = region
    while #toDo > 0 do
        local id = table.remove( toDo )
        areaIds[#areaIds + 1] = id
        for nextId in pairs( walks[id] ) do
            local back = walks[nextId]
            if not back or not back[id] or regionHere[nextId] then continue end
            regionHere[nextId] = region
            toDo[#toDo + 1] = nextId

        end
    end
    return region

end

local function addExits( kind, area, regionHere, foundAt )
    local region = regionHere[GetID( area )]
    local fromPos = GetCenter( area )
    for _, way in ipairs( terminator_Extras.SharedAdjacentDatas( area, true ) ) do
        local toArea = way.area
        local toId = GetID( toArea )
        if regionHere[toId] == region then continue end

        local pos = GetCenter( toArea )
        region.exits[#region.exits + 1] = {
            fromArea = area,
            fromPos = fromPos,
            toArea = toArea,
            toId = toId,
            toKey = keyAt( kind, pos ),
            pos = pos, -- where it lets you out, what the search estimates from
            ladder = way.ladder,
            dist = way.dist,
            height = way.ladder and 0 or navMeta.ComputeAdjacentConnectionHeightChange( area, toArea ),
            foundAt = foundAt, -- see fastAreaIsValid
        }

    end
end

-- the regions with ways into this cube work out theirs again, they went to its old regions, or nowhere
local function forgetCrossingsInto( kind, key )
    for fromKey in pairs( leadsInto[key] or {} ) do
        local from = kind.chunks[fromKey]
        if not from then continue end
        for _, region in ipairs( from.regions ) do
            region.crossings = nil
            region.unbuilt = nil

        end
    end
end

local function takeOut( kind, chunk )
    local key = chunk.key
    for _, region in ipairs( chunk.regions ) do
        for _, id in ipairs( region.areaIds ) do
            -- an area made since can have its id
            if regionOf[id] == region then regionOf[id] = nil end

        end
        for _, exit in ipairs( region.exits ) do
            local froms = leadsInto[exit.toKey]
            if not froms then continue end
            froms[key] = nil
            if next( froms ) == nil then leadsInto[exit.toKey] = nil end

        end
    end
    forgetCrossingsInto( kind, key )

end

local function putIn( kind, chunk, regionHere )
    local key = chunk.key
    local old = kind.chunks[key]
    if old then takeOut( kind, old ) end
    for id, region in pairs( regionHere ) do regionOf[id] = region end

    for _, region in ipairs( chunk.regions ) do
        for _, exit in ipairs( region.exits ) do
            local toKey = exit.toKey
            leadsInto[toKey] = leadsInto[toKey] or {}
            leadsInto[toKey][key] = true
            -- carry on outwards, till that's the whole map
            if toKey ~= key and not kind.chunks[toKey] then regions.Wake( kind, toKey ) end

        end
    end
    forgetCrossingsInto( kind, key )

end

local function buildChunk( kind, chunk )
    local foundAt = SysTime()
    local here, nearby = boxesInChunk( kind, chunk )
    local walks = walksFrom( here, nearby, foundAt )

    chunk.regions = {}
    local regionHere = {}
    for id in pairs( walks ) do
        if regionHere[id] then continue end
        chunk.regions[#chunk.regions + 1] = floodRegion( id, walks, regionHere )
        timing.Yield()

    end

    for _, box in ipairs( here ) do
        timing.Yield()
        if not terminator_Extras.fastAreaIsValid( box.area, foundAt ) then continue end
        if regionHere[box.id] then addExits( kind, box.area, regionHere, foundAt ) end

    end

    return function() putIn( kind, chunk, regionHere ) end

end

-- a cube nobody's used, or one that's being wiped
local function forgetCube( key )
    local kind = navRegions.kind
    local chunk = kind.chunks[key]
    if chunk then takeOut( kind, chunk ) end
    usedAt[key] = nil
    regions.Remove( kind, key )

end

--[[------------------------------------
    Crossings
    two regions can touch along a hundred areas, the walk only needs the best way of each sort
--------------------------------------]]

-- what sort of way it is, and how bad it is for one
local function sortOf( exit )
    if exit.ladder then return "ladder", exit.dist end
    if exit.height >= stepHeight then return "climb", exit.height end
    if exit.height <= -stepHeight then return "drop", -exit.height end
    return "walk", exit.dist

end

-- a region's crossings are the exits worth walking, worked out the first time they're asked for after it, or a neighbour, is built
-- second, { [chunk key] = true }, the cubes it leads to that aren't built
local function crossingsOf( region )
    if region.unbuilt then return region.crossings, region.unbuilt end

    local chunks = navRegions.kind.chunks
    local unbuilt = {}
    local best = {} -- [region it goes to] = { [sort] = exit }
    for _, exit in ipairs( region.exits ) do
        local to = regionOf[exit.toId]
        if not to then
            -- it can be built without that area, it was made since, that cube's built again any moment
            if not chunks[exit.toKey] then unbuilt[exit.toKey] = true end
            continue

        end

        exit.to = to
        best[to] = best[to] or {}
        local sort, badness = sortOf( exit )
        local known = best[to][sort]
        if known and select( 2, sortOf( known ) ) <= badness then continue end
        best[to][sort] = exit

    end

    local crossings = {}
    for _, sorts in pairs( best ) do
        for _, exit in pairs( sorts ) do crossings[#crossings + 1] = exit end

    end
    region.crossings = crossings
    region.unbuilt = unbuilt
    return crossings, unbuilt

end

--[[------------------------------------
    The corridor
--------------------------------------]]

-- what's extra to walk through, flanks, heat, places it got hurt, averaged over each region
-- [region] = how many times its length on top
local function extraCosts( locoData )
    local extra = {}
    local function add( id, amount )
        local region = regionOf[id]
        if not region then return end
        extra[region] = ( extra[region] or 0 ) + amount / #region.areaIds

    end

    for id, multiplier in pairs( locoData.pathAreasAdditionalCost or {} ) do add( id, multiplier - 1 ) end
    for _, heatCost in ipairs( locoData.heatCosts or {} ) do
        for id, heat in pairs( heatCost.heat ) do add( id, heat * heatCost.weight ) end

    end
    return extra

end

-- what the bot's own costs say about a crossing, -1 when it can't
local function priceOf( me, locoData, crossing, startedAt )
    local fastAreaIsValid = terminator_Extras.fastAreaIsValid
    if not fastAreaIsValid( crossing.fromArea, crossing.foundAt ) then return -1 end
    if not fastAreaIsValid( crossing.toArea, crossing.foundAt ) then return -1 end
    crossing.foundAt = startedAt -- or every walk pays for the IsValids again, once the navmesh has changed
    return me:NavMeshPathCostGenerator( locoData, crossing.toArea, crossing.fromArea, crossing.ladder, crossing.dist, startedAt )

end

-- for term_debug_pathsteps, how far the walk spread, and the step that cost the most over its length
-- one step costing a fortune, and it tried everything cheaper on the map first
local function worstStep( search, goal )
    local worst
    local worstExtra = -math.huge
    local node = goal
    while search.cameFrom[node] do
        local previous = search.cameFrom[node]
        local cost = search.gScore[node] - search.gScore[previous]
        local length = previous.pos:Distance( node.pos )
        if cost - length > worstExtra then
            worstExtra = cost - length
            worst = string.format( "cost %d for %d units, height %d, at ( %.0f %.0f %.0f )", cost, length, node.height or 0, node.pos:Unpack() )

        end
        node = previous

    end
    return worst

end

-- walk, its search, startArea, goalArea, goal, nil when it found no way, prices, and unbuiltMet, [chunk key] = true
local function noteWalk( myTbl, walk )
    if not myTbl.term_PathRecord then return end

    local refused = 0
    for _, price in pairs( walk.prices ) do
        if price <= -1 then refused = refused + 1 end

    end
    local startPos = GetCenter( walk.startArea )
    local goalPos = GetCenter( walk.goalArea )
    local kind = navRegions.kind
    terminator_Extras.term_Profilers.Path.Note( myTbl, "regionsWalk", string.format(
        "from area %d ( %.0f %.0f %.0f ) to area %d ( %.0f %.0f %.0f ), %d crossings opened, %d refused, ran into %d unbuilt cubes, %d built, %d waiting, %s",
        GetID( walk.startArea ), startPos.x, startPos.y, startPos.z,
        GetID( walk.goalArea ), goalPos.x, goalPos.y, goalPos.z,
        walk.search.opened, refused, table.Count( walk.unbuiltMet ), table.Count( kind.chunks ), #kind.queue + #kind.slowQueue,
        walk.goal and "worst step " .. worstStep( walk.search, walk.goal ) or "no way there"
    ) )

end

--[[------------------------------------
    Name: terminator_Extras.navRegions.Corridor
    Desc: Finds the areas worth searching between two areas, by walking the regions between them.
        It only ever goes over what's built, and has what's missing between them built first for next time.
        Only in a coroutine, the bot's costs yield. Anything cancelling the bot's path stops it.
    Arg1: Entity | me | The bot, it's priced with its NavMeshPathCostGenerator.
    Arg2: table | locoData | See terminator_Extras.BuildPathLocoData.
    Arg3: CNavArea | startArea |
    Arg4: CNavArea | goalArea |
    Ret1: table, nil | [area id] = true, nil when it has to search everywhere.
    Ret2: string | "found", or why not, for debugging.
--]]------------------------------------
function navRegions.Corridor( me, locoData, startArea, goalArea )
    if not IsValid( startArea ) or not IsValid( goalArea ) then return nil, "no area" end

    local startedAt = SysTime()
    local kind = navRegions.kind
    local trip = noteTrip( kind, me, startArea, goalArea )
    local myTbl = entMeta.GetTable( me )
    local function stillWanted() return not myTbl.term_cancelPathGen end
    local startRegion = regionOf[GetID( startArea )]
    local goalRegion = regionOf[GetID( goalArea )]
    if not startRegion or not goalRegion then return nil, "not built there" end
    -- finding no way walks everything it can get to, don't do that over and over while the rest's on its way
    if trip.foundNoWay and stillBuilding( kind, trip ) then return nil, "still building" end

    local extra = extraCosts( locoData )
    local prices = {} -- a region's walked into many ways, each one tries the same crossings out
    local unbuiltMet = {} -- [chunk key] = true

    local first = {
        pos = GetCenter( startArea ),
        to = startRegion,
    }
    local goal = { pos = GetCenter( goalArea ) }
    local search = regions.StartSearch( goal.pos )
    regions.Reach( search, first, 0 )

    local node, g = regions.NextNode( search )
    while node and node ~= goal do
        local region = node.to
        local times = 1 + ( extra[region] or 0 )
        if region == goalRegion then regions.Reach( search, goal, g + node.pos:Distance( goal.pos ) * times, node ) end

        local crossings, unbuilt = crossingsOf( region )
        for key in pairs( unbuilt ) do
            unbuiltMet[key] = true
            regions.Wake( kind, key )

        end

        for _, crossing in ipairs( crossings ) do
            local price = prices[crossing]
            if not price then
                price = priceOf( me, locoData, crossing, startedAt )
                prices[crossing] = price

            end
            if price <= -1 then continue end
            regions.Reach( search, crossing, g + node.pos:Distance( crossing.fromPos ) * times + price, node )

        end
        if not regions.CarryOn( search, stillWanted ) then
            regions.EndSearch( search )
            return nil, "cancelled"

        end
        node, g = regions.NextNode( search )

    end

    noteWalk( myTbl, {
        search = search,
        startArea = startArea,
        goalArea = goalArea,
        goal = node,
        prices = prices,
        unbuiltMet = unbuiltMet,
    } )
    if not node then
        regions.EndSearch( search )
        trip.foundNoWay = true
        return nil, stillBuilding( kind, trip ) and "still building" or "no way through"

    end
    trip.foundNoWay = nil

    local corridor = {}
    node = search.cameFrom[goal]
    while node do
        for _, id in ipairs( node.to.areaIds ) do corridor[id] = true end
        node = search.cameFrom[node]

    end
    regions.EndSearch( search )
    return corridor, "found"

end

--[[------------------------------------
    Name: terminator_Extras.navRegions.KeepInside
    Desc: Wraps a cost generator, so A* never leaves the corridor.
    Arg1: table | corridor | See Corridor.
    Arg2: function | generator | See ENT:NavMeshPathCostGenerator.
    Ret1: function | The one to hand to A*.
--]]------------------------------------
function navRegions.KeepInside( corridor, generator )
    return function( me, locoData, toArea, ... )
        if not corridor[GetID( toArea )] then return -1 end
        return generator( me, locoData, toArea, ... )

    end
end

--[[------------------------------------
    What's built, and for how long
    it spreads out from wherever bots path, full speed between them and where they're going, a tenth of it everywhere else
    the last bot gone, nothing new's built, and it's let go a cube at a time if that lasts
--------------------------------------]]

-- what's wanted is built again, next time a bot asks for a corridor
local function forgetAll()
    table.Empty( regionOf )
    table.Empty( leadsInto )
    table.Empty( usedAt )
    if navRegions.kind then regions.Forget( navRegions.kind ) end

end

-- a new size drops the chunks, what points at them goes too
if navRegions.kind and navRegions.kind.chunkSize ~= cfg.regionSize then forgetAll() end

local function isInUse()
    return ( terminator_Extras.old_TermCount or 0 ) > 0

end

local kind = regions.Register( "navmesh", {
    chunkSize = cfg.regionSize,
    isWanted = isInUse,
    levelFor = function() return "full" end,
    build = buildChunk,
    isSlow = function( _, key ) return leastDetour( key ) == nil end, -- not on anyone's way
    rank = function( _, key ) return leastDetour( key ) or 0 end,
} )
navRegions.kind = kind

regions.ForgetUnused( "terminator_navregions_forgetunused", {
    built = kind.chunks,
    usedAt = usedAt,
    cfg = cfg,
    forget = forgetCube,
    allInUse = isInUse,
} )

-- the edges of what's built, so it carries on from where it was left, or fills in what's gone since
local function wakeEdges()
    for key in pairs( leadsInto ) do
        if not kind.chunks[key] then regions.Wake( kind, key ) end

    end
end

hook.Add( "terminator_nextbot_oneterm_exists", "terminator_navregions", wakeEdges )
if isInUse() then wakeEdges() end -- saved with bots out

-- only the cube that changed is built again, and the ways into it worked out again, see putIn
-- what's there is read until then, a bit wrong
hook.Add( "terminator_navmesh_changed", "terminator_navregions", function( pos )
    if not pos then
        forgetAll()
        return

    end
    regions.Rebuild( kind, keyAt( kind, pos ) )

end )

-- for when the code that builds them changes, they outlive autorefresh
-- and after a nav_load typed into console, nothing in Lua sees that one
concommand.Add( "term_rebuildnavregions", function( ply )
    if IsValid( ply ) and not ply:IsAdmin() then return end
    terminator_Extras.WholeNavmeshChanged()

end, nil, "Forget everything that's been worked out from the navmesh, the regions, and what's next to what. It's worked out again as bots need it" )

--[[------------------------------------
    Drawing
    each region its own color, and its crossings by sort
--------------------------------------]]

local sortColors = {
    walk = Color( 0, 255, 0 ),
    climb = Color( 255, 150, 0 ),
    drop = Color( 255, 0, 0 ),
    ladder = Color( 0, 150, 255 ),
}

local function drawChunk( _, chunk, looked )
    if not looked then return end
    for index, region in ipairs( chunk.regions ) do
        local color = HSVToColor( ( index * 67 ) % 360, 1, 1 )
        for _, id in ipairs( region.areaIds ) do
            local area = navmesh.GetNavAreaByID( id )
            if area then debugoverlay.Cross( GetCenter( area ), 8, regions.DrawSeconds, color, true ) end

        end
        for _, crossing in ipairs( crossingsOf( region ) ) do
            debugoverlay.Line( crossing.fromPos, crossing.pos, regions.DrawSeconds, sortColors[sortOf( crossing )], true )

        end
    end
end

local function describeChunk( _, chunk )
    return string.format( "%d regions, built %ds ago", #chunk.regions, CurTime() - chunk.builtAt )

end

local wasBuilding = false

-- how it's going, once a second, and when that's the whole map
local function sayProgress()
    local isBuilding = kind.isWanted() and ( kind.building ~= nil or #kind.queue + #kind.slowQueue > 0 )
    if isBuilding then
        permaPrint( string.format( "navmesh regions, %d cubes built, %d to go on %d trips, %d more found in the background", table.Count( kind.chunks ), #kind.queue, #liveOvals(), #kind.slowQueue ) )

    elseif wasBuilding then
        permaPrint( string.format( "navmesh regions, that's all of them, %d cubes built", table.Count( kind.chunks ) ) )

    end
    wasBuilding = isBuilding

end

timer.Create( "terminator_navregions_debug", 1, 0, function()
    if not debugVar:GetBool() then return end
    sayProgress()
    for _, ply in ipairs( player.GetHumans() ) do regions.DrawNear( kind, ply, drawChunk, describeChunk ) end

end )
