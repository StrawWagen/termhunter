-- what's next to what on the navmesh, for everything that searches it
-- A*, simple paths, findValidNavResult and the navmesh regions all read these
--
-- local datas = terminator_Extras.SharedAdjacentDatas( area, canUseLadders )
-- for _, data in ipairs( datas ) do print( data.area, data.dist ) end
--
-- handing an area to Lua costs the engine ~13us on a 72k area navmesh, so asking for its neighbours cost ~64
-- so each list's kept, until something in it's edited, or nobody's read it in a while

local navMeta = FindMetaTable( "CNavArea" )
local ladMeta = FindMetaTable( "CNavLadder" )
local GetID = navMeta.GetID
local GetCenter = navMeta.GetCenter
local IsConnectedAtSide = navMeta.IsConnectedAtSide
local NavBeingEdited = terminator_Extras.NavBeingEdited

--[[------------------------------------
    Keeping them
--------------------------------------]]

local forgetSeconds = 300 -- unread this long and it's gone within as long again

local function newLists()
    return {
        -- [canUseLadders][area id] = its list
        [true] = {},
        [false] = {},
        heldBy = {}, -- [area id] = { [area id] = true }, whose lists it's in
    }
end

local lists = newLists()
local olderLists = newLists() -- not read since the last swap, reading one moves it back

timer.Create( "terminator_navsearch_forget", forgetSeconds, 0, function()
    olderLists = lists
    lists = newLists()

end )

local function keep( id, canUseLadders, datas )
    lists[canUseLadders][id] = datas
    if lists[not canUseLadders][id] == datas then return end -- on no ladders, it's one list for both

    local heldBy = lists.heldBy
    for _, data in ipairs( datas ) do
        local otherId = GetID( data.area )
        local holders = heldBy[otherId]
        if not holders then
            holders = {}
            heldBy[otherId] = holders

        end
        holders[id] = true

    end
end

local function dropFrom( from, id )
    from[true][id] = nil
    from[false][id] = nil
    local holders = from.heldBy[id]
    if not holders then return end

    for holderId in pairs( holders ) do
        from[true][holderId] = nil
        from[false][holderId] = nil

    end
    from.heldBy[id] = nil

end

-- a moved area's distance is in its neighbours' lists too, and a removed one can't be left in any
hook.Add( "terminator_navmesh_changed", "terminator_navsearch", function( _, areaId )
    if not areaId then
        lists = newLists()
        olderLists = newLists()
        return

    end
    dropFrom( lists, areaId )
    dropFrom( olderLists, areaId )

end )

-- nil when nobody's kept it
local function keptList( id, canUseLadders )
    local datas = lists[canUseLadders][id]
    if datas then return datas end

    datas = olderLists[canUseLadders][id]
    if datas then keep( id, canUseLadders, datas ) end
    return datas

end

--[[------------------------------------
    Asking
--------------------------------------]]

--[[------------------------------------
    Name: terminator_Extras.LadderAreas
    Desc: The areas a ladder leads to.
    Arg1: CNavLadder | ladder |
    Ret1: table | A new list of CNavAreas.
--]]------------------------------------
function terminator_Extras.LadderAreas( ladder )
    local areas = {}
    table.insert( areas, ladMeta.GetBottomArea( ladder ) )
    table.insert( areas, ladMeta.GetTopForwardArea( ladder ) )
    table.insert( areas, ladMeta.GetTopBehindArea( ladder ) )
    table.insert( areas, ladMeta.GetTopRightArea( ladder ) )
    table.insert( areas, ladMeta.GetTopLeftArea( ladder ) )
    return areas

end

local LadderAreas = terminator_Extras.LadderAreas

-- the walking list with what its ladders lead to on the end, the same list when it's on no ladders
local function withLadders( area, id, walking )
    local ladders = navMeta.GetLadders( area )
    if #ladders <= 0 then return walking end

    local datas = terminator_Extras.tableCopySimple( walking )
    for _, ladder in ipairs( ladders ) do
        local alreadyDone = { [id] = true }
        for _, otherArea in ipairs( LadderAreas( ladder ) ) do
            local otherId = GetID( otherArea )
            if alreadyDone[otherId] then continue end

            -- an area we can walk to as well gets two entries, walking there and the ladder are priced apart
            datas[#datas + 1] = {
                area = otherArea,
                dist = ladder:GetLength(),
                ladder = ladder,
            }
            alreadyDone[otherId] = true

        end
    end
    return datas

end

--[[------------------------------------
    Name: terminator_Extras.SharedAdjacentDatas
    Desc: Everywhere you can go from an area. Every bot shares the list, never change it, or anything in it.
    Arg1: CNavArea | area |
    Arg2: bool | canUseLadders | Add where its ladders lead?
    Ret1: table | { area, dist, dir } for each neighbour, see CNavArea:GetAdjacentAreaDistances.
        Ladders are { area, dist, ladder }, an area can be in here twice, on foot and by ladder.
    Ret2: bool | True when the engine had to be asked, for profiling.
--]]------------------------------------
function terminator_Extras.SharedAdjacentDatas( area, canUseLadders )
    canUseLadders = canUseLadders and true or false
    local id = GetID( area )
    local editing = NavBeingEdited() -- those edits never reach Lua, nothing would drop the list
    local datas = not editing and keptList( id, canUseLadders )
    if datas then return datas, false end

    local walking = not editing and keptList( id, false )
    local askedEngine = not walking
    walking = walking or navMeta.GetAdjacentAreaDistances( area )
    datas = canUseLadders and withLadders( area, id, walking ) or walking
    if not editing then
        keep( id, false, walking )
        if canUseLadders then keep( id, true, datas ) end

    end
    return datas, askedEngine

end

--[[------------------------------------
    A lot at once
    areas that touch are nearly always connected, and asking if they are costs next to nothing
    so with every area around in hand already, most lists don't need the engine to hand over anything
--------------------------------------]]

--[[------------------------------------
    Name: terminator_Extras.AreaBox
    Desc: An area's outline, for CacheAdjacentDatas.
    Arg1: CNavArea | area |
    Ret1: table | { area, id, x, y, z, loX, loY, hiX, hiY }, x, y, z is its centre.
--]]------------------------------------
function terminator_Extras.AreaBox( area )
    local x, y, z = GetCenter( area ):Unpack()
    local cornerX, cornerY = navMeta.GetCorner( area, 0 ):Unpack()
    local oppositeX, oppositeY = navMeta.GetCorner( area, 2 ):Unpack()
    return {
        area = area,
        id = GetID( area ),
        x = x,
        y = y,
        z = z,
        loX = math.min( cornerX, oppositeX ),
        loY = math.min( cornerY, oppositeY ),
        hiX = math.max( cornerX, oppositeX ),
        hiY = math.max( cornerY, oppositeY ),
    }
end

local touching = 1 -- units apart, looser finds a few more, and takes longer than asking the engine for those

local north = 0 -- -y
local east = 1 -- +x
local south = 2 -- +y
local west = 3 -- -x

local function addIfConnected( datas, box, other, dir )
    if not IsConnectedAtSide( box.area, other.area, dir ) then return end
    local dx = box.x - other.x
    local dy = box.y - other.y
    local dz = box.z - other.z
    datas[#datas + 1] = {
        area = other.area,
        dist = math.sqrt( dx * dx + dy * dy + dz * dz ),
        dir = dir,
    }
end

--[[------------------------------------
    Name: terminator_Extras.CacheAdjacentDatas
    Desc: Works out an area's list from the ones around it, so SharedAdjacentDatas has it ready.
        Does nothing when it can't find them all, SharedAdjacentDatas asks the engine then.
    Arg1: table | box | The area's, see AreaBox. The area has to be valid.
    Arg2: table | nearby | A list of boxes, every area that could touch it, itself included. All valid too.
--]]------------------------------------
function terminator_Extras.CacheAdjacentDatas( box, nearby )
    if NavBeingEdited() or keptList( box.id, false ) then return end

    local onSide = {
        [north] = {},
        [east] = {},
        [south] = {},
        [west] = {},
    }
    local loX = box.loX + touching
    local loY = box.loY + touching
    local hiX = box.hiX - touching
    local hiY = box.hiY - touching
    for _, other in ipairs( nearby ) do
        if other == box then continue end
        if other.loX > box.hiX + touching or other.hiX < box.loX - touching then continue end
        if other.loY > box.hiY + touching or other.hiY < box.loY - touching then continue end

        -- corner to corner it can be on two sides, and the engine lists it twice
        if other.hiY <= loY then addIfConnected( onSide[north], box, other, north ) end
        if other.loX >= hiX then addIfConnected( onSide[east], box, other, east ) end
        if other.loY >= hiY then addIfConnected( onSide[south], box, other, south ) end
        if other.hiX <= loX then addIfConnected( onSide[west], box, other, west ) end

    end
    -- a side at a time, the same order the engine gives them
    local datas = {}
    for dir = north, west do terminator_Extras.tableAdd( datas, onSide[dir] ) end

    -- a jump across a gap, or a neighbour that's on top of it
    if #datas ~= navMeta.GetAdjacentCount( box.area ) then return end
    keep( box.id, false, datas )

end
