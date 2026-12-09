-- Where players are, and where they've been.
--
--  local popularAreas = terminator_Extras.PopularAreas
--  popularAreas.Want( self ) -- in Initialize, it tracks while anything that wants it is around
--  local heat = popularAreas.Get( area ) -- how much time players have spent on it
--  local area = popularAreas.FindNearest( pos, 4000, function( candidate, center ) return center.z > pos.z end )
--
--  local area, sqrDist = terminator_Extras.GetPlayerNavArea( ply ) -- the area under them, cached
--
-- Heat never fades, and outlives a map cleanup, it's about the whole session.
-- A gamemode that always wants it calls popularAreas.WantForSession() once.

terminator_Extras = terminator_Extras or {}

local term_Heat = terminator_Extras.term_Heat
local popularAreas = terminator_Extras.PopularAreas or {}
terminator_Extras.PopularAreas = popularAreas

local IsValid = IsValid
local CurTime = CurTime
local SysTime = SysTime
local util_IsInWorld = util.IsInWorld
local fastAreaIsValid = terminator_Extras.fastAreaIsValid

local LAYER = "player_popular_areas"
-- each tick, every living player on the ground adds 1 to the area under them
local TICK_INTERVAL = 0.1
local TIMER_NAME = "terminator_popularareas_track"

term_Heat.RegisterLayer( LAYER, { decay = false, keepOnCleanup = true } )

--[[------------------------------------
    The area under each player
--------------------------------------]]

local function refreshNavArea( ply )
    ply.term_NavAreaCachedAt = CurTime()
    ply.term_NavAreaFoundAt = SysTime() -- before the search, see fastAreaIsValid

    local myPos = ply:GetPos()
    if not util_IsInWorld( myPos ) then -- stuck in something
        ply.term_NavArea = nil
        ply.term_NavAreaDistSqr = math.huge
        return

    end

    local area = navmesh.GetNearestNavArea( myPos, true, terminator_Extras.OffNavmeshDist, false, true )
    ply.term_NavArea = area
    if not area then
        ply.term_NavAreaDistSqr = math.huge
        return

    end
    ply.term_NavAreaDistSqr = myPos:DistToSqr( area:GetClosestPointOnArea( myPos ) )

    local oldArea = ply.term_NavAreaLast
    ply.term_NavAreaLast = area
    if oldArea and oldArea ~= area then
        hook.Run( "terminator_PlayerChangedNavArea", ply, oldArea, area )

    end
end

--[[---
    terminator_Extras.GetPlayerNavArea
    @desc The navarea under a player, and how far off it they are, refreshed at most once a tick.
    @param ply Player
    @return CNavArea or nil, nil when they're further than terminator_Extras.OffNavmeshDist off the navmesh, or stuck in something
    @return number, squared distance to the area, math.huge when there's none
---]]
function terminator_Extras.GetPlayerNavArea( ply )
    local cachedAt = ply.term_NavAreaCachedAt or 0
    local stale = CurTime() - cachedAt >= TICK_INTERVAL
    local area = ply.term_NavArea
    -- no area is a result too, off the navmesh waits out the tick like anything else
    if stale or ( area and not fastAreaIsValid( area, ply.term_NavAreaFoundAt ) ) then
        refreshNavArea( ply )

    end
    return ply.term_NavArea, ply.term_NavAreaDistSqr

end

--[[------------------------------------
    Every popular area, where it is
    so searching them is Lua, not an engine call per area
--------------------------------------]]

-- area -> { area, x, y, z, smallestSide }, kept beside the heat layer, an area's in both or neither
popularAreas.Known = popularAreas.Known or {}
local known = popularAreas.Known

local function remember( area )
    local center = area:GetCenter()
    known[area] = {
        area = area,
        x = center.x,
        y = center.y,
        z = center.z,
        smallestSide = math.min( area:GetSizeX(), area:GetSizeY() ),
    }
end

local function heatUp( area )
    if not known[area] then remember( area ) end
    term_Heat.AddToArea( LAYER, nil, area, 1 )

end

local function forget( area )
    known[area] = nil
    term_Heat.ClearArea( LAYER, nil, area )

end

--[[------------------------------------
    Tracking
    only while something wants it
--------------------------------------]]

popularAreas.Wanters = popularAreas.Wanters or {}
local wanters = popularAreas.Wanters

local function anyoneWants()
    if popularAreas.WantedForSession then return true end
    for wanter in pairs( wanters ) do
        if IsValid( wanter ) then return true end
        wanters[wanter] = nil

    end
    return false

end

local function track()
    if not anyoneWants() then
        timer.Remove( TIMER_NAME )
        return

    end

    for _, ply in player.Iterator() do
        if ply:Health() <= 0 then continue end

        local area = terminator_Extras.GetPlayerNavArea( ply )
        if area and ply:IsOnGround() then
            heatUp( area )

        end
    end
end

-- made fresh every call, so an autorefresh's new track is the one that runs
local function startTracking()
    timer.Create( TIMER_NAME, TICK_INTERVAL, 0, track )

end

--[[---
    PopularAreas.Want
    @desc Tracks where players go while ent is around, its heat stays once nothing wants it.
    @param ent Entity
---]]
function popularAreas.Want( ent )
    if not IsValid( ent ) then return end
    wanters[ent] = true
    startTracking()

end

--[[---
    PopularAreas.WantForSession
    @desc Tracks where players go until the map changes, for a gamemode that always wants it.
---]]
function popularAreas.WantForSession()
    popularAreas.WantedForSession = true
    startTracking()

end

-- autorefreshed while tracking, pick back up with this file's track
if anyoneWants() then startTracking() end

--[[------------------------------------
    Deaths
    an area someone fell to their death on isn't a good one to send anything to
--------------------------------------]]

-- a death this far off its area wasn't on it
local deathOnAreaDistSqr = 250^2

hook.Add( "PlayerDeath", "terminator_popularareas_worlddeaths", function( victim, inflictor )
    if inflictor ~= game.GetWorld() then return end

    local area, sqrDist = terminator_Extras.GetPlayerNavArea( victim )
    if not area or sqrDist > deathOnAreaDistSqr then return end
    forget( area )

end )

--[[------------------------------------
    Reading it
--------------------------------------]]

--[[---
    PopularAreas.Get
    @desc How much time players have spent on an area, in ticks.
    @param area CNavArea
    @return number, 0 when nobody has
---]]
function popularAreas.Get( area )
    return term_Heat.Get( LAYER, nil, area )

end

--[[---
    PopularAreas.GetHeatTable
    @desc Every area players have been on, live, don't write to it.
    @return table, area id -> heat, nil when nobody's been anywhere
---]]
function popularAreas.GetHeatTable()
    return term_Heat.GetHeatTable( LAYER, nil )

end

-- reused every search, the hard unstuck searches every known area
local nearEntries = {}
local nearDists = {}
local nearOrder = {}

local function byDist( a, b )
    return nearDists[a] < nearDists[b]

end

--[[---
    PopularAreas.FindNearest
    @desc The nearest area players have been on that isGood takes, checked closest first.
    @param pos Vector
    @param radius number, nothing further than this is checked
    @param isGood function( area, center, smallestSide ), true takes it, its other checks only run on what's close, it can't search too
    @return CNavArea or nil, nil when none in radius is good
---]]
function popularAreas.FindNearest( pos, radius, isGood )
    local x, y, z = pos.x, pos.y, pos.z
    local radiusSqr = radius * radius

    local count = 0
    for _, entry in pairs( known ) do
        local dx, dy, dz = entry.x - x, entry.y - y, entry.z - z
        local distSqr = dx * dx + dy * dy + dz * dz
        if distSqr > radiusSqr then continue end

        count = count + 1
        nearEntries[count] = entry
        nearDists[count] = distSqr
        nearOrder[count] = count

    end
    for i = count + 1, #nearOrder do
        nearEntries[i] = nil
        nearDists[i] = nil
        nearOrder[i] = nil

    end
    table.sort( nearOrder, byDist )

    for i = 1, count do
        local entry = nearEntries[nearOrder[i]]
        local area = entry.area
        -- IsValid is an engine call, so dead areas are only noticed once a search reaches them
        if not IsValid( area ) then
            known[area] = nil
            continue

        end
        if isGood( area, Vector( entry.x, entry.y, entry.z ), entry.smallestSide ) then return area end

    end
end

--[[---
    PopularAreas.Clear
    @desc Forgets everywhere players have been.
---]]
function popularAreas.Clear()
    term_Heat.ClearLayer( LAYER )
    table.Empty( known )

end
