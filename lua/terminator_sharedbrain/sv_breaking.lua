-- the breaking hemisphere, what a bot can go through, or shoot through, and what's in its way, glass, crates, doors, people
-- and what it remembers about each kind of prop, the terminators learn that with their fists, see understandObject in terminator_nextbot/shared.lua
--
-- terminator_Extras.SharedBrain.Include( ENT, "breaking" ) -- needs GetBrainEnemy, the enemies hemisphere's
-- ENT.BreaksThroughMass = 100 -- loose props this heavy or lighter won't stop it
-- function ENT:BoundsAdjusted( hullMul ) end -- mins and maxs of the hull it checks with, the base's own
-- function ENT:SolidPieces() end -- optional, a sequential table of entities its body's made of, besides itself and its children
-- myTbl.awarenessMemory = {} -- before it's asked anything, what it remembers, [getAwarenessKey] = a botMemoryTypes
local SharedBrain = terminator_Extras.SharedBrain
local methods = SharedBrain.Hemisphere( "breaking" )

local entMeta = FindMetaTable( "Entity" )
local vecMeta = FindMetaTable( "Vector" )
local physMeta = FindMetaTable( "PhysObj" )
local npcMeta = FindMetaTable( "NPC" )
local nextbotMeta = FindMetaTable( "NextBot" )
local plyMeta = FindMetaTable( "Player" )

local IsValid = IsValid
local isstring = isstring
local isentity = isentity
local isnumber = isnumber
local isfunction = isfunction
local getmetatable = getmetatable
local table_insert = table.insert
local coroutine_yield = coroutine.yield

--[[------------------------------------
    What things are
--------------------------------------]]

-- 2x as fast as :IsNPC(), which isnt really much faster but hey. credit to zaurzo for the method
function methods:IsNextbotOrNpcEnt( ent )
    local meta = getmetatable( ent )
    return meta == npcMeta or meta == nextbotMeta

end

function methods:IsPlyNoIndex( ent )
    return getmetatable( ent ) == plyMeta

end

local cachedFilters = nil

--[[------------------------------------
    Name: terminator_Extras.TrFilterNoSelf
    Desc: A trace filter of me, everything parented to me, and its ENT:SolidPieces, if it's got any. Shared for a second, don't mutate it.
    Arg1: Entity | me |
    Ret1: table | sequential, of entities
--]]------------------------------------
local function TrFilterNoSelf( me )
    if not cachedFilters then
        cachedFilters = {}
        timer.Simple( 1, function()
            cachedFilters = nil

        end )
    end
    local filterTbl = cachedFilters[me]
    if not filterTbl then
        filterTbl = { me }
        for _, child in ipairs( entMeta.GetChildren( me ) ) do
            table_insert( filterTbl, child )

        end
        local solidPieces = entMeta.GetTable( me ).SolidPieces
        if solidPieces then
            for _, piece in ipairs( solidPieces( me ) ) do table_insert( filterTbl, piece ) end

        end
        cachedFilters[me] = filterTbl

    end

    return filterTbl

end

terminator_Extras.TrFilterNoSelf = TrFilterNoSelf

function methods:GetSafeCollisionBounds() -- collision bounds that can be messed with safely
    local mins, maxs = entMeta.GetCollisionBounds( self )
    local b1 = Vector( mins.x, mins.y, mins.z )
    local b2 = Vector( maxs.x, maxs.y, maxs.z )
    return b1, b2

end

--[[------------------------------------
    What it remembers
    by class and model, so one crate it's broken is every crate like it
--------------------------------------]]

-- i love overoptimisation
-- [ent] = true, crowdsourced between all the bots, emptied, never replaced, so the hot loops can keep it in a local
local notInterestingCache = terminator_Extras.shared_notInterestingCache or {}
terminator_Extras.shared_notInterestingCache = notInterestingCache
timer.Create( "term_cache_isnotinteresting", 30, 0, function() table.Empty( notInterestingCache ) end )

local function boring( ent )
    if not ent then return end
    notInterestingCache[ent] = true

end

function methods:getAwarenessKey( ent )
    if notInterestingCache[ent] then return end

    if not IsValid( ent ) then boring( ent ) return end
    local model = entMeta.GetModel( ent )
    local class = entMeta.GetClass( ent )
    if not isstring( class ) or not isstring( model ) then boring( ent ) return end
    return class .. " " .. model

end

function methods:memorizeEntAs( dat1, memory )
    local key = nil
    if isentity( dat1 ) then
        key = self:getAwarenessKey( dat1 )
    elseif isstring( dat1 ) then
        key = dat1
    end
    if not key then return end
    self.awarenessMemory[key] = memory
end

function methods:getMemoryOfObject( myTbl, ent )
    if not ent then ErrorNoHaltWithStack() end
    local key = myTbl.getAwarenessKey( self, ent )
    local memory = nil
    local overrideResponse = ent.terminatorHunterInnateReaction
    if overrideResponse and isfunction( overrideResponse ) then
        memory = overrideResponse( ent, self )
    else
        memory = myTbl.awarenessMemory[key]
    end
    return memory, key

end

function methods:memorizedAsBreakable( myTbl, ent )
    local memory, _ = myTbl.getMemoryOfObject( self, myTbl, ent )

    if isnumber( memory ) and memory == terminator_Extras.botMemoryTypes.MEMORY_BREAKABLE then
        return true

    end
end

--[[------------------------------------
    What's in the way
--------------------------------------]]

local smallHull = Vector( 2, 2, 2 )

--[[------------------------------------
    Name: ENT:ClearOrBreakable
    Desc: Whether nothing's between start and endpos, or only something it'd get through, or its enemy.
        True too if its enemy's in a vehicle, and it got within 500 of endpos.
    Arg1: Vector | start |
    Arg2: Vector | endpos |
    Arg3: bool or nil | doSmallHull | A 4 unit wide hull, for shooting. Otherwise it's its BoundsAdjusted.
    Arg4: number or nil | hullMul | For BoundsAdjusted, 0.5 by default.
    Ret1: bool or nil | nil when it's blocked
    Ret2: table | The trace's result.
    Ret3: bool or nil | True when nothing at all was in the way, or its enemy was.
--]]------------------------------------
function methods:ClearOrBreakable( start, endpos, doSmallHull, hullMul )
    local b1
    local b2
    if doSmallHull then
        b1 = -smallHull
        b2 = smallHull

    else
        hullMul = hullMul or 0.5
        b1, b2 = self:BoundsAdjusted( hullMul )

    end
    local traceStruct = {
        start = start,
        endpos = endpos,
        mask = MASK_SOLID,
        filter = TrFilterNoSelf( self ),
        mins = b1,
        maxs = b2,
    }

    local traceRes = util.TraceHull( traceStruct )

    local hitNothingOrHitBreakable = true
    local hitNothing = true
    local hitEnt = traceRes.Entity
    if traceRes.Hit or traceRes.StartSolid then
        hitNothing = nil
        hitNothingOrHitBreakable = nil

    end
    if self.EnemiesVehicle and traceRes.HitPos:Distance( endpos ) < 500 then
        hitNothingOrHitBreakable = true

    end
    if IsValid( hitEnt ) then
        local enemy = self:GetBrainEnemy()
        if self:hitBreakable( traceStruct, traceRes ) then
            hitNothingOrHitBreakable = true

        elseif enemy == hitEnt then
            hitNothingOrHitBreakable = true
            hitNothing = true

        end
    end

    return hitNothingOrHitBreakable, traceRes, hitNothing

end

--[[------------------------------------
    Name: ENT:hitBreakable
    Desc: Whether it'd get through what a trace hit, glass, a door it can bash, a loose light prop, something it remembers breaking, or anyone not on its team.
        Some answers are cached on what was hit, for every bot.
    Arg1: table | traceStruct |
    Arg2: table | traceResult |
    Arg3: bool or nil | skipDistCheck | Glass counts anywhere along the trace, not just by its end.
    Arg4: bool or nil | yieldable | Yield once, before the slower checks.
    Ret1: bool or nil | nil or false when it's not
--]]------------------------------------
function methods:hitBreakable( traceStruct, traceResult, skipDistCheck, yieldable )
    if not traceResult.Hit then return end

    local hitEnt = traceResult.Entity
    if not IsValid( hitEnt ) then return end -- we cant break it if its not an entity!

    local hitEntsTbl = entMeta.GetTable( hitEnt )
    local cached = hitEntsTbl.term_CachedAsBreakable
    if cached ~= nil then return cached end

    local myTbl = entMeta.GetTable( self )
    local looseMass = hitEntsTbl.term_CachedLooseMass
    if looseMass and looseMass <= myTbl.BreaksThroughMass then return true end

    if traceResult.MatType == MAT_GLASS and ( skipDistCheck or vecMeta.DistToSqr( traceResult.HitPos, traceStruct.endpos ) < 55^2 ) then -- got to the end or its glass
        local class = entMeta.GetClass( hitEnt )
        local isSurf = class == "func_breakable_surf"
        local hasHealth = isnumber( entMeta.Health( hitEnt ) ) and entMeta.Health( hitEnt ) < 2000

        local hpOrBreakableSurf = isSurf or hasHealth

        if hpOrBreakableSurf then
            return true

        else
            return false

        end
    end

    if yieldable then coroutine_yield() end

    -- didnt hit close to end, or hit glass
    local class = entMeta.GetClass( hitEnt )
    local isDoor = string.find( class, "door" ) and entMeta.IsSolid( hitEnt )
    local enemy = myTbl.GetBrainEnemy( self )
    if hitEnt == enemy then
        hitEntsTbl.term_CachedAsBreakable = true
        return true

    elseif myTbl.memorizedAsBreakable( self, myTbl, hitEnt ) or myTbl.IsNextbotOrNpcEnt( self, hitEnt ) or myTbl.IsPlyNoIndex( self, hitEnt ) or isDoor then
        if isDoor and class == "prop_door_rotating" and not terminator_Extras.CanBashDoor( hitEnt ) then
            return nil

        elseif hitEnt.isTerminatorHunterChummy == myTbl.isTerminatorHunterChummy then
            return nil

        else
            return true

        end
    elseif hitEnt.GetDriver and IsValid( hitEnt:GetDriver() ) and hitEnt:GetDriver() == enemy then
        hitEntsTbl.term_CachedAsBreakable = true
        return true

    else
        local obj = entMeta.GetPhysicsObject( hitEnt )
        if not ( IsValid( obj ) and physMeta.IsMoveable( obj ) and physMeta.IsMotionEnabled( obj ) ) then return nil end

        -- its mass, not the answer, what an apc drives through stops a terminator
        looseMass = physMeta.GetMass( obj )
        hitEntsTbl.term_CachedLooseMass = looseMass
        if looseMass <= myTbl.BreaksThroughMass then return true end

    end
    return nil

end

SharedBrain.Reattach( "breaking" )
