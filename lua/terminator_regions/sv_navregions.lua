-- the navmesh in regions, patches you can walk all over, both ways, without a jump, a drop or a ladder
-- they whittle a navmesh of 40k areas down to the corridor A* has to worry about, that's it
--
-- local corridor = navRegions.Corridor( bot, locoData, startArea, goalArea )
-- if corridor then generator = navRegions.KeepInside( corridor, generator ) end -- and A* as usual
--
-- a corridor isn't a promise, a locked door can still be in the way. A* failing inside one has to search without it
-- bots path with these with term_navregions 1, see astarInRegions in pathoverrides.lua
--
-- Building cuts up a cube of navmesh, Crossings are the ways between regions, The corridor walks them
-- the cubes, the builder and the search are terminator_regions/sv_regions.lua's
terminator_Extras.navRegions = terminator_Extras.navRegions or {}
local navRegions = terminator_Extras.navRegions

local regions = terminator_Extras.regions
local timing = terminator_Extras.bigVehicleTiming

local cfg = terminator_Extras.TuningTable( navRegions, "Cfg", {
    regionSize = 512, -- at 1024 the worst searches on gm_fork checked 10 times as much
    wakesPerTick = 1000, -- areas looked at a tick, to find which cubes have navmesh in them
} )

local enabledVar = CreateConVar( "term_navregions", 0, FCVAR_NONE, "Split the navmesh into regions while there's bots, so their paths search less of it?", 0, 1 )
local debugVar = CreateConVar( "term_debug_navregions", 0, FCVAR_NONE, "Draw the navmesh regions near you, and the ways out of the ones you're looking at? Needs developer 1", 0, 1 )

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

local regionOf = navRegions.regionOf
local leadsInto = navRegions.leadsInto

--[[------------------------------------
    Building
    an area's in the cube its centre's in
--------------------------------------]]

local stepHeight = 18 -- every bot can walk this, anything taller is a climb

local function keyAt( kind, pos )
    return regions.ChunkKey( regions.ChunkAt( kind, pos ) )

end

local function areasInChunk( kind, chunk )
    local areas = {}
    for _, area in ipairs( navmesh.FindInBox( regions.ChunkBounds( kind, chunk.key ) ) ) do
        if keyAt( kind, GetCenter( area ) ) == chunk.key then areas[#areas + 1] = area end

    end
    return areas

end

-- [area id] = { [area id] = true }, where you can walk to from each area
local function walksFrom( areas, foundAt )
    local walks = {}
    for _, area in ipairs( areas ) do
        timing.Yield() -- an area's neighbours can take the engine hundreds of us
        if not terminator_Extras.fastAreaIsValid( area, foundAt ) then continue end

        local walksTo = {}
        walks[GetID( area )] = walksTo
        for _, way in ipairs( terminator_Extras.SharedAdjacentDatas( area, true ) ) do
            if way.ladder then continue end
            if math.abs( navMeta.ComputeAdjacentConnectionHeightChange( area, way.area ) ) >= stepHeight then continue end
            walksTo[GetID( way.area )] = true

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

local function takeOut( chunk )
    for _, region in ipairs( chunk.regions ) do
        for _, id in ipairs( region.areaIds ) do
            -- an area made since can have its id
            if regionOf[id] == region then regionOf[id] = nil end

        end
    end
end

local function putIn( kind, chunk, regionHere )
    local key = chunk.key
    local old = kind.chunks[key]
    if old then takeOut( old ) end
    for id, region in pairs( regionHere ) do regionOf[id] = region end

    for _, region in ipairs( chunk.regions ) do
        for _, exit in ipairs( region.exits ) do
            leadsInto[exit.toKey] = leadsInto[exit.toKey] or {}
            leadsInto[exit.toKey][key] = true

        end
    end

    -- their ways in here went to the old regions, or nowhere
    for fromKey in pairs( leadsInto[key] or {} ) do
        local from = kind.chunks[fromKey]
        if not from then continue end
        for _, region in ipairs( from.regions ) do region.crossings = nil end

    end
end

local function buildChunk( kind, chunk )
    local foundAt = SysTime()
    local areas = areasInChunk( kind, chunk )
    local walks = walksFrom( areas, foundAt )

    chunk.regions = {}
    local regionHere = {}
    for id in pairs( walks ) do
        if regionHere[id] then continue end
        chunk.regions[#chunk.regions + 1] = floodRegion( id, walks, regionHere )
        timing.Yield()

    end

    for _, area in ipairs( areas ) do
        timing.Yield()
        if not terminator_Extras.fastAreaIsValid( area, foundAt ) then continue end
        if regionHere[GetID( area )] then addExits( kind, area, regionHere, foundAt ) end

    end

    return function() putIn( kind, chunk, regionHere ) end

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
local function crossingsOf( region )
    if region.crossings then return region.crossings end

    local best = {} -- [region it goes to] = { [sort] = exit }
    for _, exit in ipairs( region.exits ) do
        local to = regionOf[exit.toId]
        if not to then continue end -- not built yet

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
    return crossings

end

--[[------------------------------------
    The corridor
--------------------------------------]]

-- half built, the only way through what's there can be a long way round
-- once it's all been built it stays true, a cube being built over is still there meanwhile
local function allBuilt()
    if navRegions.allBuilt then return true end
    local kind = navRegions.kind
    if navRegions.waking or kind.building or #kind.queue > 0 then return false end

    navRegions.allBuilt = next( kind.chunks ) ~= nil
    return navRegions.allBuilt

end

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

--[[------------------------------------
    Name: terminator_Extras.navRegions.Corridor
    Desc: Finds the areas worth searching between two areas, by walking the regions between them.
        Only in a coroutine, the bot's costs yield. Anything cancelling the bot's path stops it.
    Arg1: Entity | me | The bot, it's priced with its NavMeshPathCostGenerator.
    Arg2: table | locoData | See terminator_Extras.BuildPathLocoData.
    Arg3: CNavArea | startArea |
    Arg4: CNavArea | goalArea |
    Ret1: table, nil | [area id] = true, nil when it has to search everywhere.
    Ret2: string | "found", or why not, for debugging.
--]]------------------------------------
function navRegions.Corridor( me, locoData, startArea, goalArea )
    if not allBuilt() then return nil, "not built yet" end
    if not IsValid( startArea ) or not IsValid( goalArea ) then return nil, "no area" end

    local startedAt = SysTime()
    local myTbl = entMeta.GetTable( me )
    local function stillWanted() return not myTbl.term_cancelPathGen end
    local startRegion = regionOf[GetID( startArea )]
    local goalRegion = regionOf[GetID( goalArea )]
    if not startRegion or not goalRegion then return nil, "not built there" end

    local extra = extraCosts( locoData )
    local prices = {} -- a region's walked into many ways, each one tries the same crossings out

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

        for _, crossing in ipairs( crossingsOf( region ) ) do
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

    if not node then
        regions.EndSearch( search )
        return nil, "no way through"

    end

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
    Turning it on and off
    built once the first bot's out, dropped when the last one goes
--------------------------------------]]

local function botsOut()
    return ( terminator_Extras.old_TermCount or 0 ) > 0

end

local function forget()
    hook.Remove( "Tick", "terminator_navregions_wake" )
    navRegions.waking = nil
    navRegions.allBuilt = nil
    table.Empty( regionOf )
    table.Empty( leadsInto )
    if navRegions.kind then regions.Forget( navRegions.kind ) end

end

-- a new size drops the chunks, what points at them goes too
if navRegions.kind and navRegions.kind.chunkSize ~= cfg.regionSize then forget() end

local kind = regions.Register( "navmesh", {
    chunkSize = cfg.regionSize,
    isWanted = function() return enabledVar:GetBool() and botsOut() end,
    levelFor = function() return "full" end,
    build = buildChunk,
} )
navRegions.kind = kind

-- a cube's only worth building with navmesh in it
local function wakeAll()
    local foundAt = SysTime()
    local areas = navmesh.GetAllNavAreas()
    local done = 0
    navRegions.waking = true
    hook.Add( "Tick", "terminator_navregions_wake", function()
        local last = math.min( done + cfg.wakesPerTick, #areas )
        for i = done + 1, last do
            local area = areas[i]
            if terminator_Extras.fastAreaIsValid( area, foundAt ) then regions.Wake( kind, keyAt( kind, GetCenter( area ) ) ) end

        end
        done = last
        if done < #areas then return end
        navRegions.waking = nil
        hook.Remove( "Tick", "terminator_navregions_wake" )

    end )
end

hook.Add( "terminator_nextbot_oneterm_exists", "terminator_navregions", function()
    if enabledVar:GetBool() then wakeAll() end

end )
hook.Add( "terminator_nextbot_noterms_exist", "terminator_navregions", forget )

cvars.AddChangeCallback( "term_navregions", function()
    if not enabledVar:GetBool() then
        forget()

    elseif botsOut() then
        wakeAll()

    end
end, "terminator_navregions" )

if enabledVar:GetBool() and botsOut() then wakeAll() end -- saved with bots out

-- only the cube that changed is built again, and the ways into it worked out again, see putIn
-- what's there is read until then, a bit wrong
hook.Add( "terminator_navmesh_changed", "terminator_navregions", function( pos )
    if not enabledVar:GetBool() or not botsOut() then return end
    if not pos then
        forget()
        wakeAll()
        return

    end
    local key = keyAt( kind, pos )
    regions.Rebuild( kind, key )
    regions.Wake( kind, key ) -- Rebuild skips a cube that was never built, there was no navmesh in it

end )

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

timer.Create( "terminator_navregions_debug", 1, 0, function()
    if not debugVar:GetBool() then return end
    for _, ply in ipairs( player.GetHumans() ) do regions.DrawNear( kind, ply, drawChunk, describeChunk ) end

end )
