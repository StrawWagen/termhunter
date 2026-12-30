-- the allies hemisphere, who's on its side nearby, the terminators, the soldiers, the strider, the gunship, anything with its team
--
-- terminator_Extras.SharedBrain.Include( ENT, "allies" )
-- ENT.InformRadius = 20000 -- how far it looks for allies, 0 for none
-- for _, ally in ipairs( self:GetNearbyAllies() ) do ... end
local SharedBrain = terminator_Extras.SharedBrain
local methods = SharedBrain.Hemisphere( "allies" )

local entMeta = FindMetaTable( "Entity" )
local IsValid = IsValid
local coroutine_isyieldable = coroutine.isyieldable
local coroutine_yield = coroutine.yield
local noAllies = {}

local function isAlly( self, ent, myPos, radiusSqr )
    return ent ~= self and IsValid( ent ) and SharedBrain.Pals( self, ent ) and myPos:DistToSqr( ent:GetPos() ) <= radiusSqr

end

--[[------------------------------------
    Name: ENT:GetNearbyAllies
    Desc: Bots on its team within InformRadius, itself left out. Every class sharing its name's first chunk, terminator_ for ours, and every engine body, the gunship's class is its engine npc's.
        Cached for 2 seconds, 4 for fodder, don't mutate it, copy it first. Not revalidated, an ally can die within those seconds, IsValid them.
        Not all of them are terminators, the strider's on the combine team too, check isTerminatorHunterBased before calling a terminator's methods on one.
    Ret1: table | sequential, empty if InformRadius is 0, or it has no team
--]]------------------------------------
function methods:GetNearbyAllies()
    local myTbl = entMeta.GetTable( self )
    local cache = myTbl.term_NearbyAlliesCache
    if cache then return cache end

    local informRad = myTbl.InformRadius or 0
    if informRad <= 0 or not myTbl.isTerminatorHunterChummy then return noAllies end

    -- more optimized on x64
    local yieldable = coroutine_isyieldable and coroutine_isyieldable() or false
    if yieldable then coroutine_yield() end

    local allies = {}
    local myPos = self:GetPos()
    local radiusSqr = informRad ^ 2
    local bodies = terminator_Extras.bigVehicleBodies
    local live = bodies and bodies.live
    -- first chunk of the class it is, terminator_nextbot_slower becomes terminator, not the engine npc it might live on
    -- Pals does the real filtering, this only narrows the ents scan
    local class = live and live[self] or self:GetClass()
    local classNameStart = string.match( class, "^(.-)_" ) or class
    for i, ent in ipairs( ents.FindByClass( classNameStart .. "*" ) ) do
        if yieldable and i % 20 == 19 then coroutine_yield() end
        if isAlly( self, ent, myPos, radiusSqr ) then allies[#allies + 1] = ent end

    end
    -- engine bodies keep their engine npc's class, the scan never finds them
    for npc in pairs( live or noAllies ) do
        if isAlly( self, npc, myPos, radiusSqr ) then allies[#allies + 1] = npc end

    end

    myTbl.term_NearbyAlliesCache = allies
    local invalidateDelay = myTbl.IsFodder and 4 or 2
    timer.Simple( invalidateDelay, function()
        if not IsValid( self ) then return end
        myTbl.term_NearbyAlliesCache = nil

    end )
    return allies

end

--[[------------------------------------
    Name: ENT:NearestContainedKillzone
    Desc: The nearest place its soldiers are stuck watching, too many of them died getting in there, see the csoldier's movement_contain.
        For anything with a gun big enough to clear it for them.
    Arg1: number | furthest | Only soldiers this close to it.
    Arg2: function | skip | Optional, skip( pos ), true for a place it's not interested in.
    Ret1: Vector | nil if nobody's stuck
--]]------------------------------------
function methods:NearestContainedKillzone( furthest, skip )
    local allies = self:GetNearbyAllies()
    local myPos = self:GetPos()
    local furthestSqr = furthest ^ 2
    local nearest, nearestDist
    for _, ally in ipairs( allies ) do
        if not IsValid( ally ) or not ally.m_ActiveTasks then continue end
        local containing = ally.m_ActiveTasks.movement_contain
        if not containing or ally:GetPos():DistToSqr( myPos ) > furthestSqr then continue end

        local watched = containing.WatchPos
        if skip and skip( watched ) then continue end
        local dist = watched:DistToSqr( myPos )
        if not nearest or dist < nearestDist then
            nearest = watched
            nearestDist = dist

        end
    end
    return nearest

end

SharedBrain.Reattach( "allies" )
