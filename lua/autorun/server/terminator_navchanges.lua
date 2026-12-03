
-- remembers when the navmesh last changed, so hot loops can skip work that only matters after a change
-- a search saves SysTime() when it starts, and checks back with the functions at the bottom

-- wrapped on the shared navmesh functions, not at our own call sites,
-- so other addons' patchers and optimizers count too
-- edits through the nav_edit console commands bypass Lua, see navEditing below

local navMeta = FindMetaTable( "CNavArea" )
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


-- the wrappers

-- kept across autorefresh, or we'd end up wrapping our own wrappers
local originals = terminator_Extras.navChangeOriginals or {
    CreateNavArea = navmesh.CreateNavArea,
    Reset = navmesh.Reset,
    Load = navmesh.Load,
    BeginGeneration = navmesh.BeginGeneration,
    Remove = navMeta.Remove,
    ConnectTo = navMeta.ConnectTo,
    Disconnect = navMeta.Disconnect,

}
terminator_Extras.navChangeOriginals = originals

local function wrap( owner, name, onChange )
    local original = originals[name]
    if not original then return end -- older gmod

    owner[name] = function( ... )
        onChange()
        return original( ... )

    end
end

wrap( navmesh, "CreateNavArea", areasChanged )
wrap( navmesh, "Reset", areasChanged )
wrap( navmesh, "Load", areasChanged )
wrap( navmesh, "BeginGeneration", areasChanged )
wrap( navMeta, "Remove", areasChanged )
wrap( navMeta, "ConnectTo", connectionsChanged )
wrap( navMeta, "Disconnect", connectionsChanged )


-- what the hot loops call

local navEdit = GetConVar( "nav_edit" )

local function navEditing()
    return navEdit and navEdit:GetBool()

end

-- true when an area may have been removed since then, so IsValid checks matter again
function terminator_Extras.NavAreasChangedSince( since )
    return terminator_Extras.navAreasChangedAt >= since or navEditing()

end

-- true when anything cached from GetAdjacentAreas since then may be stale
function terminator_Extras.NavConnectionsChangedSince( since )
    return terminator_Extras.navConnectionsChangedAt >= since or navEditing()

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
