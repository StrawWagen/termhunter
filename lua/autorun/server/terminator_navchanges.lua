
-- remembers when the navmesh last changed, so hot loops can skip work that only matters after a change
-- a search saves SysTime() when it starts, and checks back with the functions at the bottom
--
-- and says where, for whatever keeps its own copy of a part of it, see sv_navregions.lua
-- hook.Add( "terminator_navmesh_changed", "me", function( pos, areaId ) end ) -- once an edit, after it, both nil, the whole navmesh
-- pos is the centre of an area that changed, or whose ways out did, it can be gone already. patchers edit hundreds in a row, only note it down in there

-- wrapped on the shared navmesh functions, not at our own call sites,
-- so other addons' patchers and optimizers count too
-- edits through the nav_edit console commands bypass Lua, see NavBeingEdited below

local navMeta = FindMetaTable( "CNavArea" )
local ladMeta = FindMetaTable( "CNavLadder" )
local SysTime = SysTime

terminator_Extras.navAreasChangedAt = terminator_Extras.navAreasChangedAt or 0 -- an area got created or removed
terminator_Extras.navConnectionsChangedAt = terminator_Extras.navConnectionsChangedAt or 0 -- an area's neighbours changed

local function areasChanged()
    local now = SysTime()
    terminator_Extras.navAreasChangedAt = now
    terminator_Extras.navConnectionsChangedAt = now -- a new or removed area changes its neighbours too

end

local function connectionsChanged()
    terminator_Extras.navConnectionsChangedAt = SysTime()

end


-- where it changed
-- each takes what the wrapped function was handed, and adds the areas to places

local function addCentre( places, area )
    if not area then return end
    places[#places + 1] = {
        pos = navMeta.GetCenter( area ),
        id = navMeta.GetID( area ),
    }

end

-- every area on a ladder has ways out to the others on it
local ladderAreaGetters = { "GetBottomArea", "GetTopForwardArea", "GetTopBehindArea", "GetTopLeftArea", "GetTopRightArea" }

local function addLadder( places, ladder )
    if not ladder then return end
    for _, getter in ipairs( ladderAreaGetters ) do
        local area = ladMeta[getter]( ladder )
        if area and area:IsValid() then addCentre( places, area ) end

    end
end

local function sayWhere( places )
    for _, place in ipairs( places ) do hook.Run( "terminator_navmesh_changed", place.pos, place.id ) end

end


-- the wrappers

-- kept across autorefresh, or we'd end up wrapping our own wrappers
local originals = terminator_Extras.navChangeOriginals or {}
terminator_Extras.navChangeOriginals = originals

-- onChange marks when, before and after add where, before it runs and after, after gets what it made first
-- key is its name in originals, when name's taken by another owner's
local function wrap( args )
    local owner = args.owner
    local name = args.name
    local key = args.key or name
    local original = originals[key] or owner[name]
    if not original then return end -- older gmod
    originals[key] = original

    local onChange = args.onChange
    local before = args.before
    local after = args.after
    owner[name] = function( ... )
        onChange()
        local places = {}
        if before then before( places, ... ) end
        local made = original( ... )
        if after then after( places, made, ... ) end
        sayWhere( places )
        return made

    end
end

local function wrapWholeNavmesh( name )
    wrap( {
        owner = navmesh,
        name = name,
        onChange = areasChanged,
        after = function() hook.Run( "terminator_navmesh_changed" ) end,
    } )
end

wrapWholeNavmesh( "Reset" )
wrapWholeNavmesh( "Load" )
wrapWholeNavmesh( "BeginGeneration" )

wrap( {
    owner = navmesh,
    name = "CreateNavArea",
    onChange = areasChanged,
    after = addCentre,
} )
wrap( {
    owner = navMeta,
    name = "Remove",
    onChange = areasChanged,
    before = addCentre, -- it's gone after
} )
-- one way, only the area it's called on has new ways out
for _, name in ipairs( { "ConnectTo", "Disconnect" } ) do
    wrap( {
        owner = navMeta,
        name = name,
        onChange = connectionsChanged,
        before = addCentre,
    } )
end
-- a moved corner moves the centre, so both
for _, name in ipairs( { "SetCorner", "PlaceOnGround" } ) do
    wrap( {
        owner = navMeta,
        name = name,
        onChange = connectionsChanged,
        before = addCentre,
        after = function( places, _, area ) addCentre( places, area ) end,
    } )
end

-- making one connects it to the areas round it by itself
wrap( {
    owner = navmesh,
    name = "CreateNavLadder",
    onChange = connectionsChanged,
    after = addLadder,
} )
wrap( {
    owner = ladMeta,
    name = "Remove",
    key = "LadderRemove",
    onChange = connectionsChanged,
    before = addLadder,
} )
-- whatever it was on, and whatever it's on now
for _, name in ipairs( { "ConnectTo", "Disconnect", "SetBottomArea", "SetTopForwardArea", "SetTopBehindArea", "SetTopLeftArea", "SetTopRightArea" } ) do
    wrap( {
        owner = ladMeta,
        name = name,
        key = "Ladder" .. name,
        onChange = connectionsChanged,
        before = addLadder,
        after = function( places, _, ladder ) addLadder( places, ladder ) end,
    } )
end


-- what the hot loops call

local navEdit = GetConVar( "nav_edit" )

-- true while someone could be editing it by hand, none of that reaches Lua, so don't keep anything worked out from it
function terminator_Extras.NavBeingEdited()
    return navEdit and navEdit:GetBool()

end

local NavBeingEdited = terminator_Extras.NavBeingEdited

-- for edits nothing in here could see, everything kept from the navmesh is dropped
function terminator_Extras.WholeNavmeshChanged()
    areasChanged()
    hook.Run( "terminator_navmesh_changed" )

end

cvars.AddChangeCallback( "nav_edit", function( _, _, new )
    if not tobool( new ) then terminator_Extras.WholeNavmeshChanged() end

end, "terminator_navchanges" )

-- true when an area may have been removed since then, so IsValid checks matter again
function terminator_Extras.NavAreasChangedSince( since )
    return terminator_Extras.navAreasChangedAt >= since or NavBeingEdited()

end

-- true when anything cached from GetAdjacentAreas since then may be stale
function terminator_Extras.NavConnectionsChangedSince( since )
    return terminator_Extras.navConnectionsChangedAt >= since or NavBeingEdited()

end

local NavAreasChangedSince = terminator_Extras.NavAreasChangedSince
local IsValid = IsValid

-- IsValid on an area scans the whole navmesh, ~20µs on big maps. skips it when nothing was removed since areaFoundTime
-- areaFoundTime has to be taken BEFORE the area was last known valid, a search's SysTime() from its first line
-- no areaFoundTime, falls back to a real IsValid
function terminator_Extras.fastAreaIsValid( area, areaFoundTime )
    if not area then return false end
    if areaFoundTime and not NavAreasChangedSince( areaFoundTime ) then return true end
    return IsValid( area )

end
