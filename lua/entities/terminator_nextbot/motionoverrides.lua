local entMeta = FindMetaTable( "Entity" )
local vecMeta = FindMetaTable( "Vector" )
local pathMeta = FindMetaTable( "PathFollower" )
local locoMeta = FindMetaTable( "CLuaLocomotion" )
local physMeta = FindMetaTable( "PhysObj" )

local coroutine_yield = coroutine.yield
local coroutine_running = coroutine.running

local Vector = Vector
local table_insert = table.insert
local util_IsInWorld = util.IsInWorld

local MDLSCALE_LARGE = terminator_Extras.MDLSCALE_LARGE
local gapJumpHull = Vector( 5, 5, 5 )
local down = Vector( 0, 0, -1 )
local vecZero = Vector( 0, 0, 0 )
local vector_up = Vector( 0, 0, 1 )
local vec_up25 = Vector( 0, 0, 25 )
local vec_up15 = Vector( 0, 0, 15 )
local simpleJumpMinHeight = 64

local function TraceHit( tr )
    return tr.Hit-- or !tr.HitNoDraw and tr.HitTexture!="**empty**"
end

local CurTime = CurTime
local math = math
local math_Rand = math.Rand

local cachedFilters = nil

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
        cachedFilters[me] = filterTbl

    end

    return filterTbl

end

terminator_Extras.TrFilterNoSelf = TrFilterNoSelf

function ENT:GetSafeCollisionBounds() -- collision bounds that can be messed with safely
    local mins, maxs = entMeta.GetCollisionBounds( self )
    local b1 = Vector( mins.x, mins.y, mins.z )
    local b2 = Vector( maxs.x, maxs.y, maxs.z )
    return b1, b2

end

local singleplayer = game.SinglePlayer()

function ENT:SetPosNoTeleport( pos )
    if not singleplayer then self:PhysicsDestroy() end -- HACK to fix stupid buggy movement that's plauged the bots for years, literally just CTRL-V'ed it from drgbase
    self:SetPos( pos )
    if not singleplayer then self:SetupCollisionBounds() end

end

local smallHull = Vector( 2, 2, 2 )

function ENT:ClearOrBreakable( start, endpos, doSmallHull, hullMul )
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
        local enemy = self:GetEnemy()
        if self:hitBreakable( traceStruct, traceRes ) then
            hitNothingOrHitBreakable = true

        elseif enemy == hitEnt then
            hitNothingOrHitBreakable = true
            hitNothing = true

        end
    end

    return hitNothingOrHitBreakable, traceRes, hitNothing

end

-- should we assume that we will break this upon doing our path?
function ENT:hitBreakable( traceStruct, traceResult, skipDistCheck, yieldable )
    if not traceResult.Hit then return end

    local hitEnt = traceResult.Entity
    if not IsValid( hitEnt ) then return end -- we cant break it if its not an entity!

    local hitEntsTbl = entMeta.GetTable( hitEnt )
    local cached = hitEntsTbl.term_CachedAsBreakable
    if cached ~= nil then return cached end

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
    local myTbl = entMeta.GetTable( self )
    local class = entMeta.GetClass( hitEnt )
    local isDoor = string.find( class, "door" ) and entMeta.IsSolid( hitEnt )
    local enemy = myTbl.GetEnemy( self )
    if hitEnt == enemy then
        hitEntsTbl.term_CachedAsBreakable = true
        return true

    elseif myTbl.memorizedAsBreakable( self, myTbl, hitEnt ) or myTbl.IsNextbotOrNpcEnt( hitEnt ) or myTbl.IsPlyNoIndex( self, hitEnt ) or isDoor then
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
        if IsValid( obj ) and physMeta.IsMoveable( obj ) and physMeta.IsMotionEnabled( obj ) and physMeta.GetMass( obj ) <= 100 then
            hitEntsTbl.term_CachedAsBreakable = true
            return true

        else
            return nil

        end
    end
    return nil

end

--[[------------------------------------
Name: NEXTBOT:DisableBehaviour
Desc: Decides should behaviour be disabled.
Arg1: 
Ret1: bool | Return true to disable.
--]]------------------------------------
function ENT:DisableBehaviour( myTbl )
    local disabledThinking = myTbl.DisabledThinking( self ) and not myTbl.IsControlledByPlayer( self, myTbl )
    if disabledThinking then return true end

    return myTbl.IsPostureActive( self ) or myTbl.IsGestureActive( self, true ) or myTbl.RunTask( self, "DisableBehaviour" )

end

function ENT:PhysicallyPushEnt( ent, strength )
    local itsObj = ent:GetPhysicsObject()
    if not IsValid( itsObj ) or not itsObj:IsMotionEnabled() then return end

    local myNearestPointToIt = self:NearestPoint( itsObj:GetMassCenter() )
    local itsNearestPointToMyNearestPoint = ent:NearestPoint( myNearestPointToIt )
    local forceStart = self:WorldSpaceCenter()
    local awayFromMe = terminator_Extras.dirToPos( forceStart, itsNearestPointToMyNearestPoint )
    itsObj:ApplyForceOffset( ( self:GetForward() + awayFromMe ) * strength, itsNearestPointToMyNearestPoint )

end

--[[------------------------------------
    Name: NEXTBOT:StuckCheck
    Desc: (INTERNAL) Updates bot stuck status.
    Arg1: 
    Ret1: 
--]]------------------------------------
local vertOffs = Vector( 0, 0, 5 )

function ENT:StuckCheck( myTbl )
    if myTbl.DisabledThinking( self ) then return end
    local myPos = entMeta.GetPos( self )
    local cur = CurTime()
    local intersecting
    local moving

    if cur < myTbl.m_StuckTime then return end
    local added = math_Rand( 0.15, 0.50 )
    myTbl.m_StuckTime = cur + added

    if not util_IsInWorld( myPos ) then
        intersecting = true

    else

        local loco = myTbl.loco

        if myTbl.m_StuckPos ~= myPos then -- if we moved, reset all this stuff
            myTbl.m_StuckPos = myPos
            myTbl.m_StuckTime2 = 0
            moving = true

            if myTbl.m_Stuck then
                self:OnUnStuck()
            end
        end

        local b1, b2 = myTbl.GetSafeCollisionBounds( self )

        local sizeIncrease = -0.5
        local checkOrigin = myPos

        if not loco:IsOnGround() then
            sizeIncrease = sizeIncrease + 6
            if vecMeta.LengthSqr( entMeta.GetVelocity( self ) ) < 5^2 then
                sizeIncrease = sizeIncrease + 5

            end
        else
            checkOrigin = checkOrigin + vertOffs -- dont get stuck on irregular floors

        end
        if myTbl.isUnstucking then
            sizeIncrease = sizeIncrease + 1

        end

        if sizeIncrease > 0 then
            -- prevents getting stuck in air, and getting stuck in doors that slide into us
            b1.x = b1.x - sizeIncrease
            b1.y = b1.y - sizeIncrease
            b2.x = b2.x + sizeIncrease
            b2.y = b2.y + sizeIncrease

        end

        local tr = util.TraceHull( {
            start = checkOrigin,
            endpos = checkOrigin,
            filter = TrFilterNoSelf( self ),
            mask = self:GetSolidMask(),
            collisiongroup = self:GetCollisionGroup(),
            mins = b1,
            maxs = b2,
        } )

        --debugoverlay.Box( pos, b1, b2, 0.5, Color( 255, 255, 255, 150 ) )

        -- push thing out the way!
        local hitEnt = tr.Entity
        if hitEnt and IsValid( hitEnt ) then
            myTbl.PhysicallyPushEnt( self, hitEnt, 15000 )

        end

        intersecting = TraceHit( tr )

        if intersecting then
            -- fix bot getting stuck running up stairs ( by not running up stairs.. )
            local mul = 1.1
            local oldWalk = myTbl.forcedShouldWalk or 0
            myTbl.forcedShouldWalk = math.max( oldWalk + added * mul, cur + added * mul )

            local overrideCr = ( myTbl.overrideCrouch or 0 ) + 0.3
            overrideCr = math.Clamp( overrideCr, 0, cur + 3 )
            myTbl.overrideCrouch = math.max( cur + -1, overrideCr )

        end
    end

    local stuck = not moving

    if stuck and not myTbl.m_Stuck then
        if intersecting then
            myTbl.m_StuckTime2 = myTbl.m_StuckTime2 + math_Rand( 0.5, 0.75 )

            if myTbl.m_StuckTime2 >= 1 then -- changed from 5 to 1
                self:OnStuck()

            end
        else
            myTbl.lastNotStuckPos = myPos
            myTbl.m_StuckTime2 = 0

        end
    else
        if not intersecting then
            self:OnUnStuck()

        end
    end
end

-- Unstuck search
-- tries spots around the bot, nearest first, until one fits and isn't behind a wall

local stuckRadius = 12 -- how far out to look, in steps. OnStuck picks the step size
local stuckTraceBudget = 6 -- traces between yields
local fodderTraceBudget = 1 -- fodder come in hordes, so spread them thinner
local unyieldedCandidateCap = 100 -- outside a coroutine we can't yield, so give up early instead of hitching
local wideBotWidth = 64 -- wider than this gets side rays too, so it can't slip through bars
local stuckDriftAbortSqr = 16 ^ 2 -- moved this far during a yield? the search is stale

-- every spot within stuckRadius, nearest first
local stuckOffsets = {}

do
    local math_abs = math.abs
    local function dirKey( axis ) return math.Round( axis * 8 ) + 8 end -- coarser than this and a low ceiling rules out good spots under it

    for x = -stuckRadius, stuckRadius do
        for y = -stuckRadius, stuckRadius do
            for z = -stuckRadius, stuckRadius do
                local len = math.sqrt( x * x + y * y + z * z )
                if len <= stuckRadius then
                    -- rough direction, a wall found along it blocks everything further out
                    local dir = -1
                    if len > 0 then
                        dir = dirKey( x / len ) * 289 + dirKey( y / len ) * 17 + dirKey( z / len )

                    end
                    stuckOffsets[#stuckOffsets + 1] = { x = x, y = y, z = z, len = len, dir = dir }

                end
            end
        end
    end

    -- on ties prefer staying level, then going up
    table.sort( stuckOffsets, function( a, b )
        if a.len ~= b.len then return a.len < b.len end
        local aZ, bZ = math_abs( a.z ), math_abs( b.z )
        if aZ ~= bZ then return aZ < bZ end
        return a.z > b.z

    end )
end

local debugStuckCvar = CreateConVar( "term_debug_onstuck", 0, FCVAR_NONE, "Print and draw terminator unstuck searches? Drawing needs developer 1", 0, 1 )
local debugStuck = debugStuckCvar:GetBool()
cvars.AddChangeCallback( "term_debug_onstuck", function( _, _, new )
    debugStuck = tobool( new )

end, "TerminatorDebugOnStuck" )

local debugDrawTime = 10
local debugStartColor = Color( 255, 255, 255, 10 )
local debugLandedColor = Color( 0, 255, 0, 40 )
local debugPathColor = Color( 0, 255, 0 )
local debugNoFitColor = Color( 255, 150, 0 )
local debugRayHitColor = Color( 255, 0, 0 )

local function DebugCount( search, key )
    search.dbg[key] = search.dbg[key] + 1

end

local function DebugResult( search, outcome )
    local dbg = search.dbg
    local msg = string.format(
        "debugonstuck: %s %s after %.2fs, %i traces. Skipped %i behind walls, %i didn't fit, %i rays hit, %i rays started solid",
        tostring( search.self ), outcome, CurTime() - dbg.startTime, dbg.traces, dbg.pruned, dbg.noFit, dbg.rayHit, dbg.startSolid
    )
    permaPrint( msg )
    debugoverlay.Text( search.pos, outcome, debugDrawTime, false )

end

local function SpendTrace( search )
    if search.dbg then DebugCount( search, "traces" ) end

    search.used = search.used + 1
    if search.used < search.budget then return end

    search.used = 0
    if not search.yieldable then return end

    coroutine_yield()
    if entMeta.GetPos( search.self ):DistToSqr( search.pos ) > stuckDriftAbortSqr then
        search.aborted = true

    end
end

local function RayBlocked( search, offset, startOff )
    local rt = search.rayTrace
    local start, endpos = rt.start, rt.endpos
    local pos, candidate = search.pos, search.candidate
    start.x = pos.x + startOff.x
    start.y = pos.y + startOff.y
    start.z = pos.z + startOff.z
    endpos.x = candidate.x + startOff.x
    endpos.y = candidate.y + startOff.y
    endpos.z = candidate.z + startOff.z

    util.TraceLine( rt )
    SpendTrace( search )

    local res = search.rayRes
    if res.StartSolid then -- this part of us is inside something, let it through and leave walls to the other rays
        if search.dbg then DebugCount( search, "startSolid" ) end
        return false

    end
    if res.Hit then
        if search.dbg then
            DebugCount( search, "rayHit" )
            debugoverlay.Line( start, res.HitPos, debugDrawTime, debugRayHitColor, true )

        end
        local hitDist = res.Fraction * offset.len
        local blockedDist = search.blockedDist
        if hitDist < ( blockedDist[offset.dir] or math.huge ) then
            blockedDist[offset.dir] = hitDist

        end
        return true

    end
    return false

end

local function TryStuck( search, offset )
    if offset.len >= ( search.blockedDist[offset.dir] or math.huge ) then
        if search.dbg then DebugCount( search, "pruned" ) end
        return false

    end

    local pos, candidate = search.pos, search.candidate
    candidate.x = pos.x + offset.x * search.stepXY
    candidate.y = pos.y + offset.y * search.stepXY
    candidate.z = pos.z + offset.z * search.stepZ

    -- before the hull, so walls rule out everything behind them without big hull traces
    if RayBlocked( search, offset, search.midOffset ) or search.aborted then return false end

    -- do we fit there
    local hullTrace = search.hullTrace
    hullTrace.start = candidate
    hullTrace.endpos = candidate
    util.TraceHull( hullTrace )
    SpendTrace( search )
    if search.tr.Hit and search.dbg then
        DebugCount( search, "noFit" )
        debugoverlay.Cross( candidate, 2, debugDrawTime, debugNoFitColor, true )

    end
    if search.tr.Hit or search.aborted then return false end

    -- is anything in the way of getting there
    for _, startOff in ipairs( search.rayOffsets ) do
        if RayBlocked( search, offset, startOff ) or search.aborted then return false end

    end

    if search.sideDist and ( offset.x ~= 0 or offset.y ~= 0 ) then
        local side = search.side
        local scale = search.sideDist / math.sqrt( offset.x * offset.x + offset.y * offset.y )
        side.x = -offset.y * scale
        side.y = offset.x * scale
        if RayBlocked( search, offset, side ) or search.aborted then return false end

        side.x = -side.x
        side.y = -side.y
        if RayBlocked( search, offset, side ) or search.aborted then return false end

    end

    if search.dbg then
        debugoverlay.Box( candidate, search.hullTrace.mins, search.hullTrace.maxs, debugDrawTime, debugLandedColor )
        debugoverlay.Line( pos, candidate, debugDrawTime, debugPathColor, true )

    end

    local bot = search.self
    bot:SetPosNoTeleport( candidate )
    bot.loco:ClearStuck()
    bot:OnUnStuck()

    return true

end

--[[------------------------------------
    NEXTBOT:OnStuck
    Trying teleport if we stuck
--]]------------------------------------
function ENT:OnStuck()
    local myTbl = entMeta.GetTable( self )

    myTbl.m_Stuck = true

    local trapped = IsValid( myTbl.terminatorStucker )
    if not trapped then -- trapped bots carry on along their path once they're let go
        myTbl.InvalidatePath( self, "onstuck" )

    end

    myTbl.RunTask( self, "OnStuck" )

    if trapped then
        if debugStuck then permaPrint( "debugonstuck: " .. tostring( self ) .. " not searching, has terminatorStucker " .. tostring( myTbl.terminatorStucker ) ) end
        return

    end

    local pos = entMeta.GetPos( self )
    local b1, b2 = myTbl.GetSafeCollisionBounds( self )
    local w = b2.x - b1.x
    local h = b2.z - b1.z

    local outOfWorld = not util_IsInWorld( pos )
    local stepXY = math.Clamp( w * 0.2, 8, 32 )
    local stepZ = math.Clamp( h * 0.2, 8, 32 )
    if outOfWorld then
        stepXY = stepXY * 2
        stepZ = stepZ * 2

    end

    local midHeight = ( b1.z + b2.z ) * 0.5
    local feetHeight = math.min( b1.z + self.loco:GetStepHeight(), midHeight )
    local headHeight = math.max( b2.z - 4, midHeight )

    -- a little breathing room around wherever we land
    b1.x = b1.x - 4
    b1.y = b1.y - 4
    b2.x = b2.x + 4
    b2.y = b2.y + 4

    local tr = {}
    local rayRes = {}
    local filter = TrFilterNoSelf( self )
    local yieldable = coroutine_running() ~= nil

    local sSearch = {
        self = self,
        pos = pos,
        candidate = Vector( pos.x, pos.y, pos.z ),
        stepXY = stepXY,
        stepZ = stepZ,

        hullTrace = {
            mask = self:GetSolidMask(),
            collisiongroup = entMeta.GetCollisionGroup( self ),
            output = tr,
            filter = filter,
            mins = b1,
            maxs = b2,

        },
        tr = tr,
        rayTrace = {
            start = Vector(),
            endpos = Vector(),
            mask = MASK_NPCSOLID,
            filter = filter,
            output = rayRes,

        },
        rayRes = rayRes,
        rayOffsets = {
            Vector( 0, 0, feetHeight ),
            Vector( 0, 0, headHeight ),

        },
        midOffset = Vector( 0, 0, midHeight ),
        sideDist = w > wideBotWidth and ( w * 0.5 - 4 ) or nil,
        side = Vector( 0, 0, midHeight ),

        blockedDist = {},

        yieldable = yieldable,
        budget = myTbl.IsFodder and fodderTraceBudget or stuckTraceBudget,
        used = 0,
        aborted = false,

    }

    if debugStuck then
        sSearch.dbg = { startTime = CurTime(), traces = 0, pruned = 0, noFit = 0, rayHit = 0, startSolid = 0 }
        permaPrint( string.format(
            "debugonstuck: %s searching. Size %.0f wide %.0f tall, steps %.1f/%.1f, outOfWorld %s, yieldable %s, %i traces per yield",
            tostring( self ), w, h, stepXY, stepZ, tostring( outOfWorld ), tostring( yieldable ), sSearch.budget
        ) )
        debugoverlay.Box( pos, b1, b2, debugDrawTime, debugStartColor )

    end

    local candidateCap = yieldable and #stuckOffsets or unyieldedCandidateCap
    for i = 1, candidateCap do
        if TryStuck( sSearch, stuckOffsets[i] ) then
            if sSearch.dbg then DebugResult( sSearch, "moved on spot " .. i ) end
            return

        end
        if sSearch.aborted then
            if sSearch.dbg then DebugResult( sSearch, "aborted, bot drifted, on spot " .. i ) end
            return

        end
    end

    myTbl.overrideVeryStuck = true -- everything failed, let the reallystuck_handler take over
    if sSearch.dbg then DebugResult( sSearch, "gave up on all " .. candidateCap .. " spots" ) end

end

--[[------------------------------------
    NEXTBOT:OnUnStuck
    Handling OnUnStuck
--]]------------------------------------
function ENT:OnUnStuck()
    self.m_Stuck = false
    self.m_StuckTime = CurTime() + 1
    self.m_StuckTime2 = 0

    self:RunTask( "OnUnStuck" )

end

function ENT:isUnderWater()
    local currentNavArea = self:GetCurrentNavArea()
    if not IsValid( currentNavArea ) then return false end
    return currentNavArea:IsUnderwater()

end

local vectorPositive125Z = Vector( 0,0,125 )

function ENT:confinedSlope( area1, area2 )
    if not IsValid( area1 ) then return end
    local ConfinedSlope = nil
    local HistoricArea1 = self.HistoricCSlopeArea1Id or -1
    if HistoricArea1 ~= area1:GetID() then
        self.HistoricCSlopeArea1Id = area1:GetID()
        self.IsConfined1 = self:isConfinedSlope( area1 )
    end
    if self.IsConfined1 then
        ConfinedSlope = true
        --print( ConfinedSlope )
    end

    if not IsValid( area2 ) or area1 == area2 then return ConfinedSlope end
    local difference = math.abs( area1:GetCenter().z - area2:GetCenter().z )
    if difference < 5 then return end

    local HistoricArea2 = self.HistoricCSlopeArea2Id or -1
    if HistoricArea2 ~= area2:GetID() then
        self.HistoricCSlopeArea2Id = area2:GetID()
        self.IsConfined2 = self:isConfinedSlope( area2 )
    end
    if self.IsConfined2 then
        ConfinedSlope = true
    end
    return ConfinedSlope
end

function ENT:isConfinedSlope( area )
    if not IsValid( area ) then return end
    local myShootPos = self:GetShootPos()
    local areaCenterOffsetted = area:GetCenter() + vectorPositive125Z
    local endZ = math.max( myShootPos.z, areaCenterOffsetted.z )
    local traceCheckPos = Vector( areaCenterOffsetted.x, areaCenterOffsetted.y, endZ )
    local traceData = {
        start = areaCenterOffsetted,
        endpos = traceCheckPos,
        mask = MASK_SOLID_BRUSHONLY,
    }
    local trace = util.TraceLine( traceData )

    --debugoverlay.Line( areaC, trace.HitPos )
    if not trace.Hit then return end
    if trace.HitPos.z >= myShootPos.z then return end
    if trace.HitPos:DistToSqr( myShootPos ) > self.MoveSpeed^2 then return end

    local normal = trace.HitNormal
    local angle = normal:Angle()
    if math.cos( angle.p ) < 0 then return end

    return true

end

function ENT:ReallyAnger( time )
    local reallyAngryTime = self.terminator_ReallyAngryTime or CurTime() + -0.1
    if reallyAngryTime < CurTime() then
        self:RunTask( "OnReallyAnger" )

    end
    self.terminator_ReallyAngryTime = math.max( reallyAngryTime + time, CurTime() + time * 0.5 )

end

function ENT:IsReallyAngry()
    local reallyAngryTime = self.terminator_ReallyAngryTime or CurTime()
    local checkIsReallyAngry = self.terminator_CheckIsReallyAngry

    if checkIsReallyAngry < CurTime() then
        self.terminator_CheckIsReallyAngry = CurTime() + 1
        local oldReallyAngryTime = reallyAngryTime
        local enemy = self:GetEnemy()
        local validEnemy = IsValid( enemy )

        if validEnemy and enemy.isTerminatorHunterKiller then
            reallyAngryTime = reallyAngryTime + 60

        elseif self:Health() < ( self:GetMaxHealth() * 0.5 ) then
            reallyAngryTime = reallyAngryTime + 10

        elseif self.isUnstucking then
            reallyAngryTime = reallyAngryTime + 20

        elseif self:inSeriousDanger() then
            reallyAngryTime = reallyAngryTime + 60

        elseif self:EnemyIsUnkillable() then
            reallyAngryTime = reallyAngryTime + 10

        end
        if reallyAngryTime ~= oldReallyAngryTime and oldReallyAngryTime <= CurTime() then
            self:RunTask( "OnReallyAnger" )

        end
    end

    local reallyAngry = reallyAngryTime > CurTime()
    self.terminator_ReallyAngryTime = math.max( reallyAngryTime, CurTime() )

    return reallyAngry

end


function ENT:Anger( time )
    local angryTime = self.terminator_AngryTime or CurTime() + -0.1
    if angryTime < CurTime() then
        self:RunTask( "OnAnger" )

    end
    self.terminator_AngryTime = math.max( angryTime + time, CurTime() + time * 0.5 )

end

function ENT:IsAngry()
    local permaAngry = self.terminator_PermanentAngry

    if permaAngry then return true end
    local cur = CurTime()
    local angryTime = self.terminator_AngryTime or cur
    local checkIsAngry = self.terminator_CheckIsAngry

    if checkIsAngry < cur then
        self.terminator_CheckIsAngry = cur + math_Rand( 0.9, 1.1 )
        local oldAngryTime = angryTime
        local enemy = self:GetEnemy()
        local validEnemy = IsValid( enemy )

        local reallyAngryTime = self.terminator_ReallyAngryTime
        if reallyAngryTime and reallyAngryTime > cur then
            angryTime = self.terminator_ReallyAngryTime

        elseif validEnemy and ( enemy.isTerminatorHunterKiller or enemy.terminator_CantConvinceImFriendly ) then
            self.terminator_PermanentAngry = true

        elseif self:Health() < ( self:GetMaxHealth() * 0.9 ) or self:IsOnFire() then
            self.terminator_PermanentAngry = true

        elseif self.isUnstucking then
            angryTime = angryTime + 6

        elseif self:inSeriousDanger() or self:EnemyIsUnkillable() or ( validEnemy and enemy.InVehicle and enemy:InVehicle() ) then
            angryTime = angryTime + math.random( 5, 15 )

        elseif self:getLostHealth() > 0.5 then
            angryTime = angryTime + math.random( 1, 10 )

        elseif validEnemy and ( not self.IsSeeEnemy or self.DistToEnemy > self.MoveSpeed * 10 ) then
            angryTime = angryTime + 1.1

        elseif not validEnemy and self:GetPath() and self:GetPath():GetLength() > 1000 then
            angryTime = angryTime + 3

        elseif self.terminator_FellOffPath then
            angryTime = angryTime + 8
            self.terminator_FellOffPath = nil

        elseif self.DistToEnemy > 0 and self.terminator_AngryNotSeeing and self.terminator_AngryNotSeeing > 60 then
            self.terminator_PermanentAngry = true

        end

        if not self.IsSeeEnemy then
            local angrynotseeing_Increment = self.terminator_AngryNotSeeing or 0
            self.terminator_AngryNotSeeing = angrynotseeing_Increment + 1

        end
        local becamePermaAngry = self.terminator_PermanentAngry
        if ( angryTime ~= oldAngryTime or becamePermaAngry ) and oldAngryTime <= cur then
            self:RunTask( "OnAnger" )

        end
    end

    local angry = angryTime > cur or self.terminator_PermanentAngry == true
    self.terminator_AngryTime = math.max( angryTime, cur )

    return angry

end

function ENT:canRunOnPath( myTbl )
    myTbl = myTbl or entMeta.GetTable( self )

    if myTbl.forcedShouldWalk and myTbl.forcedShouldWalk > CurTime() then return end
    if myTbl.isInTheMiddleOfJump then return end
    local nearObstacleBlockRunning = myTbl.nearObstacleBlockRunning or 0
    if nearObstacleBlockRunning > CurTime() and not myTbl.IsSeeEnemy then return end

    local myArea = myTbl.GetCurrentNavArea( self, myTbl )
    if not IsValid( myArea ) then return end
    if myArea:HasAttributes( NAV_MESH_CLIFF ) then return end
    if myArea:HasAttributes( NAV_MESH_CROUCH ) then return end
    if myTbl.getMaxPathCurvature( self, myTbl, myArea, myTbl.MoveSpeed ) > 0.45 then return end

    local nextArea = myTbl.GetNextPathArea( self, myArea )
    if myTbl.confinedSlope( self, myArea, nextArea ) == true then return end -- running down slopes can get us stuck in the ceiling 
    if not IsValid( nextArea ) then return true end
    if nextArea:HasAttributes( NAV_MESH_CLIFF ) then return end
    if nextArea:HasAttributes( NAV_MESH_CROUCH ) then return end

    local myPos = self:GetPos()
    if myPos:DistToSqr( nextArea:GetClosestPointOnArea( myPos ) ) > ( myTbl.MoveSpeed * 1.25 ) ^ 2 then return true end

    local minSizeNext = math.min( nextArea:GetSizeX(), nextArea:GetSizeY() )
    if minSizeNext < 25 then return end

    return true

end

function ENT:canDoRun( myTbl )
    myTbl = myTbl or entMeta.GetTable( self )

    local angry = myTbl.IsAngry( self )
    if not angry and myTbl.IsSeeEnemy and entMeta.Health( self ) == entMeta.GetMaxHealth( self ) then return end

    if not myTbl.canRunOnPath( self, myTbl ) then return end

    return true

end

function ENT:shouldDoWalkOnPath( myTbl )
    myTbl = myTbl or entMeta.GetTable( self )

    if myTbl.forcedShouldWalk and myTbl.forcedShouldWalk > CurTime() then return true end

    local myArea = myTbl.GetCurrentNavArea( self, myTbl )
    if not IsValid( myArea ) then return end
    local minSize = math.min( myArea:GetSizeX(), myArea:GetSizeY() )
    if minSize < 45 then return true end
    if myTbl.getMaxPathCurvature( self, myTbl, myArea, myTbl.WalkSpeed ) > 0.85 then return true end

    local nextArea = myTbl.GetNextPathArea( self )
    if myTbl.confinedSlope( self, myArea, nextArea ) then return true end
    if not IsValid( nextArea ) then return end

    return true

end

function ENT:shouldDoWalk( myTbl )
    myTbl = myTbl or entMeta.GetTable( self )

    if myTbl.IsSeeEnemy and entMeta.Health( self ) == entMeta.GetMaxHealth( self ) and not myTbl.IsReallyAngry( self ) then return true end

    -- TODO: both branches walk. off a path, bots that can't run walk instead of going MoveSpeed like they did before e3a4488
    -- feels intentional, think about it more later
    return true

end

local sideOffs = 10
local aboveHead = 71
local middleHead = 55
local belowHead = 40

local headclearanceOffsets = {
    Vector( sideOffs, sideOffs, aboveHead ),
    Vector( -sideOffs, sideOffs, aboveHead ),
    Vector( -sideOffs, -sideOffs, aboveHead ),
    Vector( sideOffs, -sideOffs, aboveHead ),
    Vector( sideOffs, sideOffs, belowHead ),
    Vector( -sideOffs, -sideOffs, belowHead ),

}

local headclearanceOffsetsOversized = { -- more inworld checks for oversized bots
    Vector( sideOffs, sideOffs, aboveHead ),
    Vector( -sideOffs, sideOffs, aboveHead ),
    Vector( -sideOffs, -sideOffs, aboveHead ),
    Vector( sideOffs, -sideOffs, aboveHead ),
    Vector( sideOffs, sideOffs, middleHead ),
    Vector( -sideOffs, sideOffs, middleHead ),
    Vector( -sideOffs, -sideOffs, middleHead ),
    Vector( sideOffs, -sideOffs, middleHead ),
    Vector( sideOffs, sideOffs, belowHead ),
    Vector( -sideOffs, sideOffs, belowHead ),
    Vector( -sideOffs, -sideOffs, belowHead ),
    Vector( sideOffs, -sideOffs, belowHead ),

}

local function canFitSimple( pos, scale ) -- see if we can fit somewhere, cheap ver that uses isInWorld to skip traces
    local blockedCount = 0
    local offsets
    if scale >= MDLSCALE_LARGE then
        offsets = headclearanceOffsetsOversized

    else
        offsets = headclearanceOffsets

    end
    for _, check in ipairs( offsets ) do
        local scaledCheck = ( check * scale )
        --debugoverlay.Cross( pos + scaledCheck, 1, 0.1 )
        if not util_IsInWorld( pos + scaledCheck ) then
            blockedCount = blockedCount + 1

        end
        if blockedCount >= 2 then
            return false

        end
    end
    return true
end

function ENT:ShouldCrouch( myTbl )
    myTbl = myTbl or self:GetTable()
    if not myTbl.CanCrouch then return false end
    if myTbl.AlwaysCrouching then return false end -- HACK, for when this bot is always crouching size

    if myTbl.IsControlledByPlayer( self, myTbl ) then
        if self:ControlPlayerKeyDown( IN_DUCK ) then
            return true
        end

        local myPos = self:GetPos()
        local myScale = self:GetModelScale()

        if not canFitSimple( myPos, myScale ) then
            return true

        end

        return false

    else
        if myTbl.overrideCrouch and myTbl.overrideCrouch > CurTime() then return true end

        if myTbl.m_Jumping then return true end

        local myPos = self:GetPos()
        local myScale = self:GetModelScale()

        if not canFitSimple( myPos, myScale ) then
            myTbl.overrideCrouch = CurTime() + 0.75 -- dont check as soon!
            return true

        end

        local currArea = myTbl.GetCurrentNavArea( self, myTbl )
        if IsValid( currArea ) and currArea:HasAttributes( NAV_MESH_CROUCH ) then
            myTbl.overrideCrouch = CurTime() + 0.35
            return true

        end

        local approachPos = myTbl.term_LastApproachPos
        if approachPos then
            local crouchToApproach = myPos:DistToSqr( approachPos ) < 3600 and not canFitSimple( approachPos, myScale )

            if not crouchToApproach and myScale >= MDLSCALE_LARGE then -- if we're very large
                local flattenedDirToApproach = terminator_Extras.dirToPos( myPos, approachPos )
                flattenedDirToApproach.z = flattenedDirToApproach.z * 0.1 -- flatten it, 'dir to approach pos' is straight down when we're about to get there

                crouchToApproach = not myTbl.CanStandAtPos( self, myTbl, myPos, myPos + flattenedDirToApproach * 25 * myScale )

            end

            if crouchToApproach then
                myTbl.overrideCrouch = CurTime() + 0.35
                return true

            end
        end

        local hasToCrouchToSee = myTbl.HasToCrouchToSeeEnemy( self )
        if hasToCrouchToSee == true then
            return true

        end

        return myTbl.RunTask( self, "ShouldCrouch" ) or false
    end
end

--[[------------------------------------
    Name: NEXTBOT:CanStandUp
    Desc: (INTERNAL) Can bot stand up from crouch and dont stuck anywhere.
    Arg1: 
    Ret1: bool | Can stand up or not
--]]------------------------------------
function ENT:CanStandUp( myTbl )
    if not myTbl.IsCrouching( self ) then return true end
    return myTbl.CanStandAtPos( self, myTbl, self:GetPos() )

end

function ENT:CanStandAtPos( myTbl, pos, endPos )
    local scale = self:GetModelScale()
    if not canFitSimple( pos, scale ) then return false end -- skip the trace if we can

    endPos = endPos or pos

    local bounds = myTbl.CollisionBounds
    local trDat = {
        start = pos,
        endpos = endPos,
        mask = self:GetSolidMask(),
        collisiongroup = self:GetCollisionGroup(),
        filter = TrFilterNoSelf( self ),
        mins = bounds[1] * scale, -- this creates a new vector, so we can safely modify it below
        maxs = bounds[2] * scale,
    }

    trDat.mins.z = trDat.mins.z + myTbl.loco:GetStepHeight() -- dont hit it if we can step over it!

    local result = util.TraceHull( trDat )

    local canStand = not result.Hit and not result.StartSolid

    --debugoverlay.SweptBox( pos, endPos, trDat.mins, trDat.maxs, Angle( 0,0,0 ), 0.1, canStand and Color( 0,255,0 ) or Color( 255,0,0 ), true )

    if not canStand and scale >= MDLSCALE_LARGE and IsValid( result.Entity ) then
        local entsObj = result.Entity:GetPhysicsObject()
        if IsValid( entsObj ) and entsObj:GetMass() <= myTbl.MyPhysicsMass / 6 then -- if large, dont crouch for stuff with less mass than us
            return true

        end
    end

    return canStand

end

-- For Term_Leaps bots, leaps ahead down the current path when it can, for getting somewhere fast.
-- data is the calling task's, it keeps the leap cooldown. Returns true if we leapt.
function ENT:TryLeapAlongPath( myTbl, data )
    if not myTbl.Term_Leaps then return end
    if ( data.NextLeapCheck or 0 ) > CurTime() then return end
    if not myTbl.loco:IsOnGround() then return end
    data.NextLeapCheck = CurTime() + 1

    local path = myTbl.GetPath( self, myTbl )
    local cursor = path:GetCursorPosition()
    local ahead = math.min( cursor + myTbl.JumpHeight * 1.5, path:GetLength() ) -- CanJumpToPos refuses past 2x
    -- landing spots come off the path, so they're always on the navmesh
    local landing = path:GetPositionOnPath( ahead )
    if ahead - cursor > 100 and myTbl.CanJumpToPos( self, myTbl, landing ) then
        myTbl.JumpToPos( self, landing )
        return true

    end
end


local fivePositiveZ = Vector( 0, 0, 5 )
local fiftyZOffset = Vector( 0, 0, 50 )
local vector25Z = Vector( 0, 0, 25 )

function ENT:BoundsAdjusted( hullSizeMul, assumeCrouch )
    hullSizeMul = hullSizeMul or 1
    local b1, b2 = self:GetSafeCollisionBounds()

    b1.x = b1.x * hullSizeMul
    b1.y = b1.y * hullSizeMul
    b2.x = b2.x * hullSizeMul
    b2.y = b2.y * hullSizeMul

    local zSquash = 0.35
    if assumeCrouch or self:IsCrouching() then
        zSquash = zSquash * 0.5

    end

    b1.z = b1.z * zSquash
    b2.z = b2.z * zSquash

    return b1, b2

end

local random1 = Vector( 0, 0, 0 )
local random2 = Vector( 0, 0, 0 )

-- a cached spot only answers a request close to the one that found it
-- loose on purpose, GotoPosSimple asks again every tick while chasing something that moves
local towardsCacheTargetReach = 50
local towardsCacheStartReach = 150

local function rememberTowards( self, found, startPos, aheadPos, expires )
    self.cachedBringUsTowards = found
    self.cachedBringUsTowardsStart = startPos
    self.cachedBringUsTowardsTarget = aheadPos
    self.nextBringUsTowardsCache = expires

end

local debugTowardsCvar = CreateConVar( "term_debug_ptwbutw", 0, FCVAR_NONE, "Draw every PosThatWillBringUsTowards search, the likely ways round, the random samples, and what it picked. Needs developer 1", 0, 1 )
local debugTowards = debugTowardsCvar:GetBool()
cvars.AddChangeCallback( "term_debug_ptwbutw", function( _, _, new )
    debugTowards = tobool( new )

end, "TerminatorDebugTowards" )

local debugTowardsTime = 5
local debugTowardsAsked = Color( 255, 255, 0 ) -- from start to where we want to go
local debugTowardsGood = Color( 0, 255, 0 )
local debugTowardsBad = Color( 255, 0, 0 )
local debugTowardsSample = Color( 255, 255, 255 ) -- a random sample that only ranked

-- the likely ways round, tried before the random search
-- each returns a spot we can get to that can see aheadPos, or nil

local stepAsideMin, stepAsideMax = 32, 48 -- how far to the side we try stepping
local feelerAngles = { 20, 40, 60, 90 } -- off the way we want to go, smallest first
local cornerPadding = 8 -- past our hull, around a prop's corner
local bothSides = { -1, 1 }

-- clear when nothing's hit, or what's hit can be broken
local function hullClear( self, trace, from, to )
    trace.start = from
    trace.endpos = to
    local result = util.TraceHull( trace )
    local clear = not result.StartSolid and ( not result.Hit or self:hitBreakable( trace, result ) and true or false )
    if debugTowards then debugoverlay.Line( from, result.HitPos, debugTowardsTime, clear and debugTowardsGood or debugTowardsBad, true ) end
    return clear, result

end

local function pause( yieldable )
    if yieldable then coroutine_yield() end

end

-- what we hit is a prop or a door, not the world. go round its nearest corners
local function aroundEntity( self, trace, startPos, seePos, ent, yieldable )
    if not IsValid( ent ) or ent:IsWorld() then return end

    local mins, maxs = ent:WorldSpaceAABB()
    local pad = entMeta.OBBMaxs( self ).x + cornerPadding -- our real width, the trace hull is shrunk
    local z = startPos.z
    local corners = {
        Vector( mins.x - pad, mins.y - pad, z ),
        Vector( maxs.x + pad, mins.y - pad, z ),
        Vector( maxs.x + pad, maxs.y + pad, z ),
        Vector( mins.x - pad, maxs.y + pad, z ),
    }
    -- shortest way round first
    table.sort( corners, function( a, b )
        return a:Distance( startPos ) + a:Distance( seePos ) < b:Distance( startPos ) + b:Distance( seePos )

    end )

    for i = 1, 2 do
        local corner = corners[i]
        pause( yieldable )
        if hullClear( self, trace, startPos, corner ) and self:ClearOrBreakable( corner, seePos ) then return corner end

    end
end

-- a step to the left or right, then on the way we were going
local function stepAside( self, trace, startPos, seePos, flatDir, yieldable )
    local reach = math.Clamp( ( startPos - seePos ):Length2D(), stepAsideMin, stepAsideMax )
    local right = flatDir:Cross( vector_up )

    for _, side in ipairs( bothSides ) do
        local aside = startPos + right * ( reach * side )
        pause( yieldable )
        if hullClear( self, trace, startPos, aside ) then
            local ahead = aside + flatDir * reach
            pause( yieldable )
            if hullClear( self, trace, aside, ahead ) then return ahead end

        end
    end
end

-- feel out at wider and wider angles, take the first that gets well clear and can see aheadPos
local function feelAround( self, trace, startPos, seePos, flatDir, reach, yieldable )
    for _, angle in ipairs( feelerAngles ) do
        for _, side in ipairs( bothSides ) do
            local feelDir = Vector( flatDir )
            feelDir:Rotate( Angle( 0, angle * side, 0 ) )
            pause( yieldable )
            local clear, result = hullClear( self, trace, startPos, startPos + feelDir * reach )
            local reached = clear and trace.endpos or ( result.Fraction > 0.5 and result.HitPos )
            if reached then
                pause( yieldable )
                if self:ClearOrBreakable( reached, seePos ) then return Vector( reached ) end

            end
        end
    end
end

local vaultHeights = { 0.4, 0.7, 1 } -- fractions of our max jump, lowest first
local vaultClearance = 16 -- past our hull, beyond what we hit

-- up and over what we hit, a barrier between us and a drop say
-- returns the spot above the far side, we jump to get there
local function vaultOver( self, trace, startPos, seePos, flatDir, hitPos, maxReach, yieldable )
    local maxJump = self.loco:GetMaxJumpHeight()
    local hitDist = ( hitPos - startPos ):Length2D()
    local reach = math.Clamp( hitDist + entMeta.OBBMaxs( self ).x * 2 + vaultClearance, 48, math.max( maxReach, 48 ) )

    for _, frac in ipairs( vaultHeights ) do
        local up = startPos + Vector( 0, 0, maxJump * frac )
        pause( yieldable )
        if not hullClear( self, trace, startPos, up ) then return end -- a ceiling, higher won't help

        local over = up + flatDir * reach
        pause( yieldable )
        if hullClear( self, trace, up, over ) then
            pause( yieldable )
            if self:ClearOrBreakable( over, seePos ) then return over end

        end
    end
end

-- find pos to path to, for geting around any kind of obstacle
--[[------------------------------------
    Name: ENT:PosThatWillBringUsTowards
    A spot that gets us around whatever's between startPos and aheadPos. Caches results.
    Tries the likely ways first, round a prop's corners, a step aside, feelers out to the sides, a jump over.
    Then a random hull trace search, for whatever shape the world is.

    Arg1: startPos    | Vector | Search origin
    Arg2: aheadPos    | Vector | Target to navigate toward
    Arg3: maxAttempts | number | Optional. Random samples, default 150. 0 skips the random search, it's cheap enough to ask every tick then

    Ret1: Vector | nil | Best position found, or nil if none usable
    Ret2: bool   | nil | true if result is a fallback (low confidence)
--]]------------------------------------
function ENT:PosThatWillBringUsTowards( startPos, aheadPos, maxAttempts )
    maxAttempts = maxAttempts or 150

    local fodder = self.IsFodder
    local yieldable = coroutine_running() ~= nil -- step aside checks ask from outside coroutines too

    local cur = CurTime()

    -- lots of traces ahead, use caching please!
    local nextCache = self.nextBringUsTowardsCache or 0
    if nextCache > cur and self.cachedBringUsTowards
        and self.cachedBringUsTowardsTarget:DistToSqr( aheadPos ) < towardsCacheTargetReach^2
        and self.cachedBringUsTowardsStart:DistToSqr( startPos ) < towardsCacheStartReach^2 then
        return self.cachedBringUsTowards

    end

    if fodder then pause( yieldable ) end

    local cacheTime = 0.8

    local b1, b2 = self:BoundsAdjusted( 0.75 )
    local mask = self:GetSolidMask()
    local cgroup = self:GetCollisionGroup()

    local aheadPosOffGround = aheadPos + vec_up15
    local dir = terminator_Extras.dirToPos( startPos, aheadPosOffGround )

    local trLength = math.Clamp( startPos:Distance( aheadPosOffGround ), 100, 400 )
    local defEndPos = startPos + ( dir * trLength )

    -- do a trace in the dir we goin, likely flattened direction to next segment
    -- starts even more traces if this trace hits something
    local dirConfig = {
        start = startPos,
        endpos = defEndPos,
        mins = b1,
        maxs = b2,
        filter = self,
        mask = mask,
        collisiongroup = cgroup,
    }

    local dirResult = util.TraceHull( dirConfig )
    if debugTowards then
        debugoverlay.Line( startPos, aheadPosOffGround, debugTowardsTime, debugTowardsAsked, true )
        debugoverlay.Cross( aheadPosOffGround, 5, debugTowardsTime, debugTowardsAsked, true )

    end

    if fodder then pause( yieldable ) end

    if not dirResult.Hit then -- it's completely clear!
        if fodder then
            cacheTime = cacheTime * 2

        end
        rememberTowards( self, dirResult.HitPos, startPos, aheadPos, cur + cacheTime )
        return dirResult.HitPos

    else -- not clear
        local flatDir = Vector( dir.x, dir.y, 0 )
        flatDir:Normalize()

        local likely = aroundEntity( self, dirConfig, startPos, aheadPosOffGround, dirResult.Entity, yieldable )
            or stepAside( self, dirConfig, startPos, aheadPosOffGround, flatDir, yieldable )
            or feelAround( self, dirConfig, startPos, aheadPosOffGround, flatDir, trLength, yieldable )
            or vaultOver( self, dirConfig, startPos, aheadPosOffGround, flatDir, dirResult.HitPos, trLength, yieldable )

        if likely then
            if debugTowards then debugoverlay.Cross( likely, 15, debugTowardsTime, debugTowardsGood, true ) end
            rememberTowards( self, likely, startPos, aheadPos, cur + cacheTime )
            return likely

        end

        -- the random search yields every sample, it can't run outside a coroutine
        if maxAttempts <= 0 or not yieldable then return nil, true end

        local bestScore = 0
        local wasAClearBestScore
        local bestPos, bestHitPos

        local attempts = 1
        local traceDist = 2
        local jumpHeight = self.loco:GetMaxJumpHeight()
        local stepHeight = self.loco:GetStepHeight()

        local startTime = SysTime()

        -- most of these will fail, allow lots!
        while attempts < maxAttempts do
            coroutine_yield()

            attempts = attempts + 0.25

            -- if we're just at the start, try to stay close in case we're in a hallway or something
            -- after a while just go all out, big traces
            local doBigTraces = attempts > 55
            local zMul = 0.55
            local randCompDivisor = 7
            if doBigTraces then
                -- allow bigger Z offsets, divide the random components less
                zMul = 0.9
                randCompDivisor = 4

            end

            if fodder then
                coroutine_yield()

            end

            traceDist = math.max( traceDist, 1 )
            local offsetScale = math.log( traceDist, 10 ) * 150

            random1:Random( -1, 1 )
            random2:Random( -1, 1 )

            local trueRandComp = random1 * offsetScale / randCompDivisor
            local offset = random2
            offset = dir:Cross( offset ) * offsetScale
            offset = offset + trueRandComp
            offset.z = offset.z * zMul
            local newStartPos = startPos + offset

            local diff = ( newStartPos.z - startPos.z )
            if diff > jumpHeight then
                newStartPos.z = newStartPos.z + ( jumpHeight - diff )

            end

            if fodder then
                coroutine_yield()

            end

            if not util_IsInWorld( newStartPos ) then
                if doBigTraces then
                    traceDist = traceDist + 2

                else
                    traceDist = traceDist + -0.5

                end
                continue

            end

            -- proper attempt, we're about to do a trace
            attempts = attempts + 1

            if doBigTraces then
                traceDist = traceDist + 0.5

            else
                traceDist = traceDist + 0.1

            end


            local newEndPos = defEndPos + offset
            local haveToJump = math.abs( newStartPos.z - startPos.z ) > stepHeight

            dirConfig.start = newStartPos
            dirConfig.endpos = newEndPos

            coroutine_yield()

            dirResult = util.TraceHull( dirConfig )

            if dirResult.StartSolid then continue end

            coroutine_yield()

            local dirResultClear = not dirResult.Hit

            -- clear, but not clear from our pos to newStartPos
            if dirResultClear and not self:ClearOrBreakable( startPos, newStartPos ) then
                if debugTowards then
                    debugoverlay.Line( startPos, newStartPos, debugTowardsTime, debugTowardsBad, true )
                    debugoverlay.Line( newStartPos, dirResult.HitPos, debugTowardsTime, debugTowardsSample, true )

                end
                if fodder then
                    coroutine_yield()

                end
                if doBigTraces then
                    traceDist = traceDist + 2

                else
                    traceDist = traceDist + -1

                end
                continue

            end

            coroutine_yield()

            local currScore

            -- perfect trace!
            local perfectTrace = dirResultClear and not haveToJump and self:ClearOrBreakable( dirResult.HitPos, aheadPosOffGround, false, 1.5 )
            if perfectTrace then
                if debugTowards then
                    debugoverlay.Line( startPos, newStartPos, debugTowardsTime, debugTowardsGood, true )
                    debugoverlay.Line( newStartPos, dirResult.HitPos, debugTowardsTime, debugTowardsGood, true )
                    debugoverlay.Line( dirResult.HitPos, aheadPosOffGround, debugTowardsTime, debugTowardsGood, true )
                    debugoverlay.Cross( newStartPos, 15, debugTowardsTime, debugTowardsGood, true )

                end
                rememberTowards( self, newStartPos, startPos, aheadPos, cur + cacheTime * 2 )
                return newStartPos

            end

            if debugTowards then
                debugoverlay.Line( startPos, newStartPos, debugTowardsTime, debugTowardsSample, true )
                debugoverlay.Line( newStartPos, dirResult.HitPos, debugTowardsTime, debugTowardsSample, true )

            end

            coroutine_yield()

            -- imperfect, rank it!
            currScore = dirResult.Fraction
            -- bonus score, it hit something passable!
            local hitPassable = self:hitBreakable( dirConfig, dirResult )
            if hitPassable then
                currScore = currScore + 1

            end

            -- only do the trace check if this is a contender for the best fraction
            if currScore > bestScore then
                coroutine_yield()

                -- if there's a doorway, start picking ones that only go through the doorway
                local isATrulyClearTrace = self:ClearOrBreakable( dirResult.HitPos, aheadPosOffGround )
                if isATrulyClearTrace or wasAClearBestScore then
                    currScore = math.Clamp( currScore, 0, math_Rand( 1.4, 1.5 ) )

                end
                if isATrulyClearTrace and not wasAClearBestScore then
                    wasAClearBestScore = true
                    bestScore = 0

                elseif wasAClearBestScore and not isATrulyClearTrace then
                    currScore = nil

                end
            elseif wasAClearBestScore then
                currScore = nil

            elseif not haveToJump then
                currScore = currScore * 2

            end

            -- is it better?
            if currScore and currScore > bestScore then
                bestScore = currScore
                bestPos = newStartPos
                bestHitPos = dirResult.HitPos

            end
        end
        if not bestHitPos then return nil, true end

        coroutine_yield()

        local clear = self:ClearOrBreakable( bestHitPos, aheadPosOffGround )
        -- best score doesn't get us there
        if not bestPos or ( bestScore < 0.35 ) or not clear then
            if debugTowards and bestPos then debugoverlay.Cross( bestPos, 15, debugTowardsTime, debugTowardsBad, true ) end
            return bestPos, true

        end

        local timeTaken = SysTime() - startTime
        cacheTime = cacheTime + timeTaken
        if fodder then
            cacheTime = cacheTime * 2

        end

        if debugTowards then debugoverlay.Cross( bestPos, 15, debugTowardsTime, debugTowardsGood, true ) end
        rememberTowards( self, bestPos, startPos, aheadPos, cur + cacheTime )
        return bestPos

    end
end

local scalar = 0.75

-- rewrite this because the old logic was not working
-- return 0 when no blocker
-- returns 1 when its blocked but it can jump over
-- returns 2 when there's an obstacle that can't be jumped over, bot should respond by stepping back
function ENT:GetJumpBlockState( myTbl, dir, goal )
    local yieldable = coroutine_running()
    local enemy = myTbl.GetEnemy( self )
    local b1, b2 = myTbl.BoundsAdjusted( self, scalar )
    local step = myTbl.loco:GetStepHeight() * scalar
    local pos = entMeta.GetPos( self ) + vec_up15
    local cgroup = entMeta.GetCollisionGroup( self )
    local mask = self:GetSolidMask()

    local distToTrace = vecMeta.Length2D( pos - goal )
    distToTrace = math.Clamp( distToTrace, 32, 64 )

    if myTbl.IsFodder and yieldable then
        coroutine_yield()

    end

    local defEndPos = pos + dir * distToTrace

    local filter = { enemy, self }

    -- do a trace in the dir we goin, likely flattened direction to next segment
    -- starts even more traces if this trace hits something
    local dirConfig = {
        start = pos,
        endpos = defEndPos,
        mins = b1,
        maxs = b2,
        filter = filter,
        mask = mask,
        collisiongroup = cgroup,
    }

    local dirResult = util.TraceHull( dirConfig )
    if yieldable then
        coroutine_yield()

    end

    local didSight
    local sightResult

    -- if there's nothing to jump up to then just rely on dirResult
    -- this was added to detect if we're underneath like a overhanging ledge or catwalk we have to jump onto
    if goal.z > pos.z + 50 then
        didSight = true
        local sightConfig = {
            start = pos + fiftyZOffset,
            endpos = goal + fiftyZOffset,
            mins = b1,
            maxs = b2,
            filter = filter,
            mask = mask,
            collisiongroup = cgroup,
        }

        sightResult = util.TraceHull( sightConfig )

        if yieldable then
            coroutine_yield()

        end
    end

    local checksThatHit = 0

    -- we got up to enemy, dont jump over them....
    if dirResult.Hit then
        local hitEnt = dirResult.Entity
        if IsValid( enemy ) and hitEnt == enemy then
            return 0

        elseif myTbl.DontJumpOverBuddies and hitEnt and hitEnt.isTerminatorHunterChummy == myTbl.isTerminatorHunterChummy then
            return 0

        end
    end

    -- ok something is blocking us, or we need to jump up to something
    if dirResult.Hit or ( didSight and sightResult.Hit ) then
        -- final trace to see if a jump at height will actually take us all the way to goal
        local finalCheckConfig = {
            mins = b1 * scalar,
            maxs = b2 * scalar,
            filter = filter,
            mask = mask,
            collisiongroup = cgroup,
        }
        local finalCheckResult

        -- do a trace from our pos to the jump offset's starting pos, finds ceilings, etc
        local vertConfig = {
            start = pos + fiftyZOffset,
            endpos = pos + fiftyZOffset,
            mins = b1 * 1.25,
            maxs = b2 * 1.25,
            filter = filter,
            mask = mask,
            collisiongroup = cgroup,
        }
        local vertResult

        local maxJump = myTbl.JumpHeight * 1.25

        local height = 0

        local offset = Vector( 0, 0, height )
        local goalWithOverriddenZ = Vector( goal.x, goal.y, 0 )

        if not yieldable then -- dont create lagspikes
            maxJump = maxJump / 4

        end

        while height <= maxJump do

            offset.z = height
            height = math.Round( height + step )

            if height >= maxJump then break end

            local newEndPos = defEndPos + offset
            local newStartPos = pos + offset

            vertConfig.endpos = newStartPos
            vertResult = util.TraceHull( vertConfig )
            -- vertConfig goes from the last start of the can step check, to the next start, so it checks if there's vertical space
            vertConfig.start = newStartPos

            if yieldable then
                coroutine_yield()

            end

            -- ceiling, we cant jump up here
            if vertResult.Hit and not myTbl.hitBreakable( self, vertConfig, vertResult, true ) then
                --local color = Color( 255, 255, 255, 25 )
                --if vertResult.Hit then color = Color( 255,0,0, 25 ) end
                --debugoverlay.Box( vertResult.HitPos, vertConfig.mins, vertConfig.maxs, 4, color )
                return 2 -- step back bot!

            end

            if yieldable then
                coroutine_yield()

            end

            dirConfig.start = newStartPos
            dirConfig.endpos = newEndPos

            dirResult = util.TraceHull( dirConfig )

            if yieldable then
                coroutine_yield()

            end

            local hitThingWeCanBreak = dirResult.Hit and myTbl.hitBreakable( self, dirConfig, dirResult, true )

            if yieldable then
                coroutine_yield()

            end

            -- final check!
            goalWithOverriddenZ.z = math.max( dirConfig.start.z, goal.z + 30 )
            finalCheckConfig.start = newStartPos
            finalCheckConfig.endpos = goalWithOverriddenZ

            finalCheckResult = util.TraceHull( finalCheckConfig )


            if yieldable then
                coroutine_yield()

            end

            -- if we are above the goal or, if we can see it
            -- stops bot from jumping in hallways
            local thisCheckCanCompleteJump = newStartPos.z >= goal.z

            --debugoverlay.Line( dirConfig.start, finalCheckResult.HitPos, 2 )

            -- if we hit a wall, checks hitnormal so it doesnt try to jump up slopes as often, or try to jump over walls that are diagonal to direction it's moving in
            local checkHit = dirResult.Hit and dirResult.HitNormal:Dot( dir ) < -0.5 and dirResult.HitNormal:Dot( vector_up ) < 0.5 and not hitThingWeCanBreak

            --local color = Color( 255, 255, 255, 25 )
            --if checkHit then color = Color( 255,0,0, 25 ) end
            --debugoverlay.Box( dirResult.HitPos, dirConfig.mins, dirConfig.maxs, 1, color )

            if checkHit then
                checksThatHit = checksThatHit + 1

            end
            if ( not checkHit and thisCheckCanCompleteJump ) or not finalCheckResult.Hit then
                -- obstacle to jump over!
                if checksThatHit >= 1 then
                    return 1, height, dirConfig.endpos

                -- never hit anything, proceed as normal
                else
                    return 0

                end
            end
        end

        return 2 -- step back bot!
    end

    --local color = Color( 255, 255, 255, 25 )
    --if dirResult.Hit then color = Color( 255,0,0, 25 ) end
    --debugoverlay.Box( dirResult.HitPos, dirConfig.mins, dirConfig.maxs, 4, color )

    return 0
end

local debugPathCvar = CreateConVar( "term_debug_movealongpath", 0, FCVAR_NONE, "Draw terminators' path following, gap checks, jumps, obstacle avoiding. Needs developer 1", 0, 1 )
local debugPath = debugPathCvar:GetBool()
cvars.AddChangeCallback( "term_debug_movealongpath", function( _, _, new )
    debugPath = tobool( new )

end, "TerminatorDebugMoveAlongPath" )

local debugFollowColor = Color( 255, 255, 255 )
local debugFollowGoodColor = Color( 0, 255, 0 )
local debugFollowJumpColor = Color( 0, 200, 255 )
local debugBlockedColor = Color( 255, 0, 0 )
local debugBlockedBoxColor = Color( 255, 255, 255, 25 )

function ENT:ChooseBasedOnVisible( check, potentiallyVisible )
    local b1, b2 = self:BoundsAdjusted()
    local mask = self:GetSolidMask()
    local enemy = self:GetEnemy()
    local collisiongroup = self:GetCollisionGroup()

    local minsBelow = b1 * 0.5
    local maxsBelow = b2 * 0.5
    local minsAbove = b1 * 1.25
    local maxsAbove = b2 * 1.25

    local theTrace = {
        filter = TrFilterNoSelf( self ),
        start = check,
        endpos = nil,
        mask = mask,
        collisiongroup = collisiongroup,

    }

    local swimming = self:IsSwimming( self:GetTable() )

    local validCount = 0

    for index = 1, table.maxn( potentiallyVisible ) do
        local potentialVisible = potentiallyVisible[index]
        if not potentialVisible then continue end

        validCount = validCount + 1

        if potentialVisible.z < check.z or swimming then
            theTrace.mins = minsBelow
            theTrace.maxs = maxsBelow

        -- be more strict with gaps when the goal is above us!
        -- stops spam jumping into walls, legacy issue
        else
            theTrace.mins = minsAbove
            theTrace.maxs = maxsAbove

        end

        theTrace.endpos = potentialVisible
        local result = util.TraceHull( theTrace )
        local hitBreakable = self:hitBreakable( theTrace, result )
        if not result.Hit or hitBreakable or result.Entity == enemy then
            if debugPath then
                debugoverlay.Line( check, potentialVisible, 0.1, debugFollowGoodColor, true )
                debugoverlay.Text( result.HitPos, tostring( index ), 0.25, false )

            end
            return potentialVisible, index, hitBreakable

        elseif debugPath then
            debugoverlay.Line( check, result.HitPos, 0.1, debugBlockedColor, true )
            debugoverlay.Box( result.HitPos, theTrace.mins, theTrace.maxs, 0.1, debugBlockedBoxColor )
            debugoverlay.Text( result.HitPos, tostring( index ), 0.25, false )

        end
    end

    return nil

end

function ENT:MoveOffGroundTowardsVisible( myTbl, toChoose, destinationArea )
    if IsValid( myTbl.terminatorStucker ) then return false end

    local myPos = self:GetPos()
    local nextPos, indexThatWasVisible, hitBreakable = self:ChooseBasedOnVisible( myPos, toChoose )

    local yieldable = coroutine_running()

    if nextPos then
        myTbl.term_LastApproachPos = nextPos

        local myVel = myTbl.loco:GetVelocity()
        local subtProduct = nextPos - myPos
        local subtFlattened = Vector( subtProduct )
        local swimming, level = myTbl.IsSwimming( self, myTbl )
        if swimming then
            local desiredSwimSpeed = nextPos.z - myPos.z
            desiredSwimSpeed = desiredSwimSpeed * level

            local maxSwimAccel = self.MoveSpeed
            myVel.z = math.Clamp( desiredSwimSpeed, -maxSwimAccel, maxSwimAccel )

        else
            subtFlattened.z = 0

        end

        local dir = subtProduct:GetNormalized()
        local moveDir = subtFlattened:GetNormalized() -- flat out of water, a goal far below us shouldn't slow us sideways
        local dist2d = subtFlattened:Length2D()
        local dist2dMaxed = math.Clamp( dist2d, 0, myTbl.RunSpeed )

        local desiredSpeed = myTbl.RunSpeed * 0.8 -- bit less than run speed
        local minSpeed = myTbl.WalkSpeed / 5 -- we have to get to the goal, never 0
        local maxSpeed = dist2dMaxed + 50 -- always have some extra speed here too, so we dont just stop short
        local desiredVel = moveDir * math.Clamp( desiredSpeed, minSpeed, maxSpeed )

        local accelSpeed = myTbl.loco:GetAcceleration() * 0.8


        myVel.x = math.Approach( myVel.x, desiredVel.x, accelSpeed )
        myVel.y = math.Approach( myVel.y, desiredVel.y, accelSpeed )
        -- only touch z of vel if goal is below us!
        if dir.z < -0.75 then
            myVel.z = math.Clamp( myVel.z, -math.huge, myVel.z * 0.9 )

        end

        if myTbl.IsReallyAngry( self ) then
            myTbl.overrideCrouch = CurTime() + 0.15

        else
            myTbl.overrideCrouch = CurTime() + 0.75

        end

        if yieldable and myTbl.IsFodder then coroutine_yield() end

        local beginSetposCrouchJump = IsValid( destinationArea ) and indexThatWasVisible <= 4 and destinationArea:HasAttributes( NAV_MESH_CROUCH ) and not hitBreakable
        local justSetposUsThere = IsValid( destinationArea ) and ( myTbl.WasSetposCrouchJump or beginSetposCrouchJump ) and myPos:DistToSqr( destinationArea:GetClosestPointOnArea( myPos ) ) < 40^2

        if debugPath and justSetposUsThere then debugoverlay.Text( myPos, "setpos crouch jump", 0.25, false ) end
        -- i HATE VENTS!
        if justSetposUsThere then
            local setPosDist = math.Clamp( dist2d, 5, 35 )
            myTbl.SetPosNoTeleport( self, myPos + moveDir * setPosDist )
            myTbl.loco:SetVelocity( moveDir * setPosDist )
            myTbl.WasSetposCrouchJump = true
            myTbl.overrideCrouch = CurTime() + 4

        else
            myTbl.loco:SetVelocity( myVel )

        end
        return true

    else
        return false

    end
end

local cheats = GetConVar( "sv_cheats" )

-- used in determining whether to look at and therefore beat up an inert entity
function ENT:EntIsInMyWay( ent, tolerance, aheadSegment )
    local myPos = self:GetPos()
    local segmentAheadOfMe = aheadSegment
    local _
    if not istable( segmentAheadOfMe ) then
        _, segmentAheadOfMe = self:GetNextPathArea( self:GetTrueCurrentNavArea() )

    end
    if not istable( segmentAheadOfMe ) then return end -- we tried

    local angleToAhead = terminator_Extras.dirToPos( myPos, segmentAheadOfMe.pos ):Angle()
    local entsNearestPosToMe = ent:NearestPoint( self:GetShootPos() )
    local bearingToEnt = terminator_Extras.BearingToPos( myPos, angleToAhead, entsNearestPosToMe, angleToAhead )
    bearingToEnt = math.abs( bearingToEnt )

    if bearingToEnt > tolerance then
        return true, bearingToEnt

    end
    return false, bearingToEnt

end

terminator_Extras.term_SpeedToConsiderSmallJumps = 30^2
terminator_Extras.term_DefaultSpeedToAimAtProps = 30^2
terminator_Extras.term_InterruptedSpeedToAimAtProps = 100^2


--[[ Steering around obstacles ]]

-- a spot off the path to get around something, set when we're blocked, or dropping down
-- returns true when it steered us this tick, false to follow the path
local function followObstacleAvoid( self, myTbl, aheadSegment )
    local obstacleAvoid = myTbl.m_PathObstacleAvoidPos
    if not obstacleAvoid then return false end

    local myPos = entMeta.GetPos( self )
    local cur = CurTime()
    local isFodder = myTbl.IsFodder

    local obstacleTarget = myTbl.m_PathObstacleAvoidTarget

    local obstacleGoal = myTbl.m_PathObstacleGoal
    if not obstacleGoal then
        obstacleGoal = aheadSegment.pos
        myTbl.m_PathObstacleGoal = obstacleGoal

    end

    -- it got us along the path
    local progressed = obstacleGoal and obstacleGoal ~= aheadSegment.pos
    if progressed then
        if myTbl.m_PathObstacleRebuild then
            self:InvalidatePath( "obstacle avoid 1 " .. myTbl.m_PathObstacleRebuild )
            return true

        end
        myTbl.m_PathObstacleGoal = nil
        myTbl.m_PathObstacleAvoidPos = nil
        myTbl.m_PathObstacleAvoidTarget = nil
        myTbl.m_PathObstacleAvoidTimeout = 0
        return true

    end

    local seeGoal = true

    if entMeta.IsSolid( self ) then
        -- failed
        local _, _, seePos = self:ClearOrBreakable( myPos + vec_up15, obstacleAvoid + vec_up15 )
        _, _, seeGoal = self:ClearOrBreakable( myPos + vec_up15, obstacleTarget + vec_up15 )

        if not ( seePos or seeGoal ) then
            if debugPath then
                debugoverlay.Line( myPos + vec_up15, obstacleAvoid + vec_up15, 5, debugFollowColor, true )
                debugoverlay.Line( myPos + vec_up15, obstacleTarget + vec_up15, 5, debugFollowGoodColor, true )
                debugoverlay.Text( myPos, "lost sight of obstacle avoid", 5, false )

            end
            self:InvalidatePath( "obstacle avoid 2" )
            return true

        end
    end

    if isFodder then coroutine_yield() end

    local goingTo = obstacleAvoid

    -- cut the corner if we can
    if seeGoal then
        local offsetDist = math.Clamp( myPos:Distance( obstacleAvoid ), 50, math.huge ) * 2
        local offset = terminator_Extras.dirToPos( obstacleAvoid, obstacleTarget ) * offsetDist
        local correctedPos = obstacleAvoid + offset
        goingTo = correctedPos

    end

    local distToPos = self:NearestPoint( goingTo ):DistToSqr( goingTo )
    local atAvoidPos = not seeGoal and distToPos < 1
    if seeGoal then -- see goal, obstacle avoid is working so we should stop sooner
        myTbl.m_PathObstacleAvoidTimeout = myTbl.m_PathObstacleAvoidTimeout + -0.2

    end

    local timeout = myTbl.m_PathObstacleAvoidTimeout < cur

    if timeout or atAvoidPos then -- got to avoid pos, new path since we're probably off the old one
        if myTbl.m_PathObstacleRebuild then
            self:InvalidatePath( "obstacle avoid 3 " .. myTbl.m_PathObstacleRebuild )
            return true

        end
        myTbl.m_PathObstacleGoal = nil
        myTbl.m_PathObstacleRebuild = nil
        myTbl.m_PathObstacleAvoidPos = nil
        myTbl.m_PathObstacleAvoidTarget = nil
        myTbl.m_PathObstacleAvoidTimeout = 0

    else
        if debugPath then
            debugoverlay.Line( myPos, goingTo, 0.5, debugFollowColor, true )
            debugoverlay.Line( myPos, obstacleAvoid, 0.5, debugFollowGoodColor, true )
            debugoverlay.Cross( obstacleAvoid, 15, 0.5, debugFollowColor, true )

        end

        if isFodder then coroutine_yield() end
        myTbl.GotoPosSimple( self, myTbl, goingTo, 0, true )
        return true

    end
    return false

end


--[[ Back around holes in the navmesh ]]

-- the engine moves our goal on when we're near it, without checking the navmesh between us and the next one
-- when that line crosses a hole, we head back to the goal we just passed, the line from there runs along the path
local detourReach = 150 -- the goal we passed has to be this close, or it's from some older path
local detourTimeout = 3 -- seconds to get back there before we give up, and repath

-- returns true when it steered us this tick
local function detourAroundHole( self, myTbl, segData, currSegment )
    local myPos = entMeta.GetPos( self )
    local cur = CurTime()
    local currType = currSegment.type
    local iAmOnGround = myTbl.loco:IsOnGround()

    -- once per goal, before term_LastPathGoal moves on to it
    if segData.cameFrom == nil then
        segData.cameFrom = false
        local lastGoal = myTbl.term_LastPathGoal
        if currType == 0 and iAmOnGround and lastGoal and myPos:DistToSqr( lastGoal ) < detourReach^2 then
            local _, edge = myTbl.CanWalkLineTo( self, myTbl, currSegment.pos )
            if edge then
                segData.cameFrom = lastGoal
                segData.cameFromGiveUp = cur + detourTimeout

            end
        end
    end

    local cameFrom = segData.cameFrom
    if cameFrom then
        if myPos:DistToSqr( cameFrom ) < myTbl.PathGoalTolerance^2 then
            segData.cameFrom = false

        elseif segData.cameFromGiveUp < cur then
            self:InvalidatePath( "couldn't get back around a hole in the navmesh" )
            return true

        else
            if debugPath then
                debugoverlay.Line( myPos, cameFrom, 0.1, debugFollowGoodColor, true )
                debugoverlay.Line( cameFrom, currSegment.pos, 0.1, debugFollowColor, true )
                debugoverlay.Text( myPos, "back around a hole", 0.1, false )

            end
            myTbl.GotoPosSimple( self, myTbl, cameFrom, 0, true )
            return true

        end
    end
    return false

end


--[[ What kind of gap is this, the path's segment types lie ]]

-- the walk and gap checks run once per segment, MoveAlongPath caches them in segData. the drop check runs every tick

-- the path says walk, but is there floor between these two segments?
-- returns whether there isn't, where we'd land, the far segment, and where we'd take off
local function isReallyJustAGap( self, myTbl, currSegment, aheadSegment )
    if myTbl.IsFodder then coroutine_yield() end

    local filterTbl = TrFilterNoSelf( self )
    local middle = ( aheadSegment.pos + currSegment.pos ) / 2
    local reallyJustAGap

    local floorTraceDat = {
        start = middle + vector_up * 50,
        endpos = middle + down * 125,
        filter = filterTbl,
        maxs = gapJumpHull,
        mins = -gapJumpHull,
    }

    local result = util.TraceHull( floorTraceDat )
    local lowestSegmentsZ = math.min( currSegment.pos.z, aheadSegment.pos.z )

    -- if hit but started solid?
    if result.StartSolid then
        reallyJustAGap = false

    elseif not result.Hit then
        reallyJustAGap = true

    elseif result.HitPos.z < lowestSegmentsZ + -myTbl.loco:GetStepHeight() * 2 then
        reallyJustAGap = true

    else
        reallyJustAGap = false

    end

    if debugPath then
        local color = reallyJustAGap and debugFollowJumpColor or debugFollowGoodColor
        debugoverlay.Line( floorTraceDat.start, result.HitPos, 10, color, true )
        debugoverlay.Text( middle, reallyJustAGap and "really just a gap" or "floor", 10, false )

    end
    return reallyJustAGap, aheadSegment.pos, currSegment.pos

end

-- the path says drop down, but is it a gap we jump, with the floor way below where we land?
-- returns whether it is, and the segment after the drop. nil when the path ends too soon to tell
local function dropIsReallyJustAGap( self, myTbl, myArea, currSegment )
    if myTbl.IsFodder then coroutine_yield() end

    local filterTbl = TrFilterNoSelf( self )
    local _, jumpBottomSeg = self:GetNextPathArea( myArea )
    local _, segAfterTheDrop = self:GetNextPathArea( myArea, 2 )
    if not ( jumpBottomSeg and segAfterTheDrop ) then return end

    local middleWeighted = ( currSegment.pos + ( jumpBottomSeg.pos * 0.5 ) ) / 1.5

    local floorTraceDat = {
        start = middleWeighted + vec_up25,
        endpos = middleWeighted + down * 3000,
        filter = filterTbl,
        maxs = gapJumpHull,
        mins = -gapJumpHull,
    }

    local result = util.TraceHull( floorTraceDat )
    local hitBelowDest = result.HitPos.z < ( segAfterTheDrop.pos.z + -65 )

    if debugPath then
        local color = hitBelowDest and debugFollowJumpColor or debugFollowGoodColor
        debugoverlay.Line( floorTraceDat.start, result.HitPos, 10, color, true )
        debugoverlay.Cross( segAfterTheDrop.pos, 10, 10, debugFollowColor, true )
        debugoverlay.Text( middleWeighted, hitBelowDest and "drop is really just a gap" or "real drop", 10, false )

    end

    return hitBelowDest and not result.StartSolid, segAfterTheDrop

end

-- the path says jump a gap, but is it one? should stop jumping up krangled stairs
-- returns whether it is, where we'd land, the gap segment's own pos, and where we'd take off
local function isRealGapJump( self, myTbl, currSegment, aheadSegment )
    if myTbl.IsFodder then coroutine_yield() end

    local myPos = entMeta.GetPos( self )
    local currType = currSegment.type
    local filterTbl = TrFilterNoSelf( self )
    local realGapJump

    -- the gap's own two ends. when its segment is current, it's the landing, and the takeoff is the segment before it
    -- curr to ahead would be landing to past the next gap, with this gap's landing in the middle
    local gapFrom, gapTo = currSegment.pos, aheadSegment.pos
    if currType == 3 then
        gapTo = currSegment.pos
        gapFrom = myPos
        local pathSegs = myTbl.getCachedPathSegments( self, myTbl )
        for index = 2, #pathSegs do
            if pathSegs[index].pos == gapTo then
                gapFrom = pathSegs[index - 1].pos
                break

            end
        end
    end
    local gapMiddle = ( gapFrom + gapTo ) / 2

    local middleOfGapHighestPoint = Vector( gapMiddle )
    middleOfGapHighestPoint.z = math.max( gapFrom.z, gapTo.z )

    -- from the takeoff, not from us. this runs once per segment, from wherever we happened to be, and from back there it hits the far ledge
    local noWallToJumpOverTrace = {
        start = gapFrom + vec_up25,
        endpos = middleOfGapHighestPoint,
        filter = filterTbl,
        maxs = gapJumpHull,
        mins = -gapJumpHull,
    }

    local noWallResult = util.TraceHull( noWallToJumpOverTrace )

    if noWallResult.Hit then
        realGapJump = noWallResult.HitPos:DistToSqr( noWallToJumpOverTrace.start ) < 40^2 -- well there's something to jump over!

    else
        local floorTraceDat = {
            start = middleOfGapHighestPoint,
            endpos = gapMiddle + down * 40,
            filter = filterTbl,
            maxs = gapJumpHull,
            mins = -gapJumpHull,
        }

        local result = util.TraceHull( floorTraceDat )
        if debugPath then debugoverlay.Line( floorTraceDat.start, result.HitPos, 10, debugFollowColor, true ) end

        if result.StartSolid then -- might happen idk
            realGapJump = false

        elseif not result.Hit then
            realGapJump = true

        elseif result.HitPos.z < gapTo.z + -myTbl.loco:GetStepHeight() then
            realGapJump = true

        else
            realGapJump = false

        end
    end

    if debugPath then
        local color = realGapJump and debugFollowJumpColor or debugFollowGoodColor
        debugoverlay.Line( noWallToJumpOverTrace.start, noWallResult.HitPos, 10, color, true )
        debugoverlay.Text( middleOfGapHighestPoint, realGapJump and "real gap jump" or "fake gap jump", 10, false )

    end
    return realGapJump, gapTo, gapFrom

end


--[[ In the air ]]

-- where we could steer towards mid jump, MoveOffGroundTowardsVisible takes the first one it can see
-- slots can be nil. 1 to 4 are close enough to setpos into a crouch area
local function airCandidates( myTbl, myPos, myArea, nextPathArea, aheadSegment )
    local jumpEnd = nil
    local desiredSegmentPos = aheadSegment.pos
    local nextAreaCenter = nil
    local closestPoint = nil
    local closestPointForgiving = nil
    local jumpingDestinationOffset = nil
    local destinationRelativeToBot = nil
    local validJumpableBotRelative = nil
    local validJumpablePathRelative = nil
    local validJumpableHeightOffset = myTbl.moveAlongPathJumpingHeight

    local gapJumpLanding = myTbl.term_GapJumpLanding
    if gapJumpLanding then
        jumpEnd = gapJumpLanding + vector25Z

    elseif myTbl.wasDoingJumpOverSmallObstacle then
        jumpEnd = myTbl.jumpBlockClearPos

    end

    if IsValid( nextPathArea ) then
        local alreadyInTheArea = myArea and nextPathArea == myArea and myArea:Contains( myPos )
        if not alreadyInTheArea then
            nextAreaCenter = nextPathArea:GetCenter() + ( fivePositiveZ * 2 )
            local big = math.max( nextPathArea:GetSizeX(), nextPathArea:GetSizeY() ) > 35

            if big then
                desiredSegmentPos = nil
                closestPoint = nextPathArea:GetClosestPointOnArea( myPos )
                closestPointForgiving = closestPoint + vector25Z
            end
            if big and ( nextAreaCenter.z - 20 ) < myPos.z then
                destinationRelativeToBot = Vector( nextAreaCenter.x, nextAreaCenter.y, myPos.z + 15 )

            end
        end
    end
    if validJumpableHeightOffset then
        local offset = Vector( 0, 0, validJumpableHeightOffset + simpleJumpMinHeight )
        validJumpableBotRelative = myPos + offset
        if desiredSegmentPos then
            validJumpablePathRelative = desiredSegmentPos + offset

        end
        if nextAreaCenter then
            jumpingDestinationOffset = nextAreaCenter + offset

        end
    end

    -- build choose table, smaller num ones are checked first
    -- each check here was added to fix bot traversing some kind of jump shape
    return {
        jumpEnd, -- 1
        desiredSegmentPos, -- 2
        nextAreaCenter, -- 3
        closestPoint, -- 4
        closestPointForgiving, -- 5
        jumpingDestinationOffset, -- 6
        destinationRelativeToBot, -- 7
        validJumpablePathRelative, -- 8
        validJumpableBotRelative, -- 9
    }

end


--[[ Following the path ]]

--[[------------------------------------
    Name: NEXTBOT:MoveAlongPath
    Desc: (INTERNAL) Process movement along path.
    Arg1: bool | lookatgoal | Should bot look at goal while moving.
    Ret1: bool | Path was completed right now
    overriden to fuck with the broken jumping, hopefully making it more reliable.
--]]------------------------------------
function ENT:MoveAlongPath( lookAtGoal, myTbl )
    myTbl = myTbl or entMeta.GetTable( self )

    local isFodder = myTbl.IsFodder
    if isFodder then coroutine_yield() end

    local path = myTbl.GetPath( self )

    if myTbl.m_JumpingToPos then return end

    if myTbl.DrawPath:GetBool() and cheats:GetBool() == true then
        path:Draw()

    end
    local myPos = entMeta.GetPos( self )
    local myArea = myTbl.GetTrueCurrentNavArea( self )
    if isFodder then coroutine_yield() end

    local currSegment = pathMeta.GetCurrentGoal( path ) -- maybe bottom of the jump, paths are stupid
    local nextPathArea, aheadSegment = myTbl.GetNextPathArea( self, myArea ) -- always top of the jump
    if isFodder then coroutine_yield() end

    local iAmOnGround = myTbl.loco:IsOnGround()
    local iAmSwimming = myTbl.IsSwimming( self, myTbl )
    if isFodder then coroutine_yield() end

    if not currSegment then return false end

    if not aheadSegment then
        aheadSegment = currSegment
        nextPathArea = aheadSegment.area

    end

    local segData = myTbl.term_CurrPathSegData
    if not segData or segData.segment ~= currSegment.pos then
        segData = {
            segment = currSegment.pos
        }
        myTbl.term_CurrPathSegData = segData

    end

    local cur = CurTime()
    if lookAtGoal then
        myTbl.term_LookAtPathGoal = cur + 0.15

    end

    local aheadType = aheadSegment.type
    local currType = currSegment.type

    -- the path can't be followed here: the navmesh changed, a ladder, a transient area
    if not IsValid( nextPathArea ) then
        self:Anger( 10 )
        self:InvalidatePath( "Navmesh was modified!" )
        return

    end

    local laddering = aheadType == 4 or currType == 4 or aheadType == 5 or currType == 5

    if laddering then
        if isFodder then coroutine_yield() end
        local result = self:TermHandleLadder( aheadSegment, currSegment )
        if result == false then
            return result

        end
        return
    end

    if myTbl.terminator_HandlingLadder then
        self:ExitLadder( aheadSegment.pos )
        myTbl.terminator_HandlingLadder = nil

    end

    -- respect transient areas!
    if nextPathArea:HasAttributes( NAV_MESH_TRANSIENT ) and not self:transientAreaPathable( nextPathArea, nextPathArea:GetID() ) then
        self:Anger( 10 )
        self:InvalidatePath( "was going into untraversable transient area" )
        return

    end

    -- steering that takes over from the path
    if followObstacleAvoid( self, myTbl, aheadSegment ) then return end
    if detourAroundHole( self, myTbl, segData, currSegment ) then return end

    -- what kind of terrain we're passing, the walk and gap checks once per segment
    local reallyJustAGap = segData.reallyJustAGap
    if currType == 0 and reallyJustAGap == nil then
        reallyJustAGap, segData.reallyJustAGapLanding, segData.reallyJustAGapTakeoff = isReallyJustAGap( self, myTbl, currSegment, aheadSegment )
        segData.reallyJustAGap = reallyJustAGap

    end

    -- check if dropping down is actually a gap
    local droppingType = aheadType == 1 or currType == 1
    local dropIsGap = nil
    if droppingType then
        local isGap, segAfterTheDrop = dropIsReallyJustAGap( self, myTbl, myArea, currSegment )
        if isGap then
            dropIsGap = true
            aheadSegment = segAfterTheDrop
            nextPathArea = aheadSegment.area
            myTbl.m_PathObstacleAvoidPos = nil
            myTbl.wasADropTypeInterpretedAsAGap = true

        elseif segAfterTheDrop and iAmOnGround and myPos.z < segAfterTheDrop.pos.z + 25 and myTbl.wasADropTypeInterpretedAsAGap then
            self:InvalidatePath( "did a fake dropdown gap jump" )
            return false

        end
    end

    -- check if jumping over a gap is ACTUALLY jumping over a gap
    local realGapJump = segData.realGapJump
    if ( aheadType == 3 or currType == 3 ) and realGapJump == nil then
        realGapJump, segData.realGapJumpLanding, segData.realGapJumpTakeoff = isRealGapJump( self, myTbl, currSegment, aheadSegment )
        segData.realGapJump = realGapJump

    end

    -- where the check that found the gap saw its two ends, cached with it
    -- not aheadSegment, that follows whichever area we're in, by the edge it can be a step away, or past the next gap
    local gapLanding, gapTakeoff = aheadSegment.pos, nil -- a drop that's really a gap already swapped aheadSegment for the segment after it
    if realGapJump then
        gapLanding, gapTakeoff = segData.realGapJumpLanding, segData.realGapJumpTakeoff

    elseif reallyJustAGap then
        gapLanding, gapTakeoff = segData.reallyJustAGapLanding, segData.reallyJustAGapTakeoff

    end

    -- across the gap, but it's still our goal, we stopped updating the path while we ran at it
    -- forget it was a gap, or we jump straight back. updating the path moves the goal on
    if gapTakeoff and iAmOnGround and ( myPos - gapLanding ):Length2DSqr() < ( myPos - gapTakeoff ):Length2DSqr() then
        realGapJump = false
        reallyJustAGap = false
        gapLanding = aheadSegment.pos

    end

    local checkTolerance = myTbl.PathGoalTolerance * 3
    local sqrDistToGoal = myPos:DistToSqr( currSegment.pos )
    local closeToGoal = sqrDistToGoal < ( checkTolerance ^ 2 )
    local validDroptypeInterpretedAsGap = dropIsGap and ( sqrDistToGoal < ( checkTolerance * 4 ) ^ 2 )
    local gapping = realGapJump or reallyJustAGap or validDroptypeInterpretedAsGap
    if gapping then
        checkTolerance = checkTolerance * 0.25

    end

    -- a gap's own segment sits on the far side, we'd never get close to it before jumping. judge from where we take off instead
    if gapping and currType == 3 and IsValid( myArea ) then
        local takeoff = myArea:GetClosestPointOnArea( gapLanding )
        closeToGoal = myPos:DistToSqr( takeoff ) < checkTolerance ^ 2

    end

    local myHeightToNext = aheadSegment.pos.z - myPos.z
    local jumpableHeight = myHeightToNext < myTbl.JumpHeight

    local doPathUpdate = nil
    local isHandlingJump = false
    local doingJump = nil

    local jumptype = aheadType == 2 or currType == 2 or realGapJump or reallyJustAGap or validDroptypeInterpretedAsGap
    local droptype = droppingType and not dropIsGap
    local potentialdropTypeToDealWith = droptype and closeToGoal and not validDroptypeInterpretedAsGap
    local dropTypeToDealWith
    local segAfterTheDrop
    if potentialdropTypeToDealWith then
        local _, segDropdownBottom = self:GetNextPathArea( nextPathArea, 1 )
        segAfterTheDrop = segDropdownBottom or aheadSegment
        dropTypeToDealWith = math.abs( segAfterTheDrop.pos.z - myPos.z ) > ( myTbl.StepHeight * 2 )

    end

    -- jumping from the ground
    local good = self:PathIsValid() and iAmOnGround
    local areaSimple = myTbl.GetCurrentNavArea( self, myTbl ) or myArea

    coroutine_yield()
    if IsValid( areaSimple ) and good then

        -- dont jump if we're trying to jump up stairs!
        local tryingToJumpUpStairs = areaSimple:HasAttributes( NAV_MESH_STAIRS )
        if tryingToJumpUpStairs and nextPathArea ~= areaSimple then
            tryingToJumpUpStairs = nextPathArea:IsFlat() or areaSimple:IsFlat() or nextPathArea:HasAttributes( NAV_MESH_STAIRS )

        end
        local blockJump = areaSimple:HasAttributes( NAV_MESH_NO_JUMP ) or tryingToJumpUpStairs

        coroutine_yield()
        if jumpableHeight and not blockJump and ( myTbl.nextPathJump or 0 ) < cur then
            local dir = aheadSegment.pos - myPos
            dir.z = 0
            dir:Normalize()

            local jumpstate, jumpingHeight, jumpBlockClearPos = self:GetJumpBlockState( myTbl, dir, aheadSegment.pos )

            myTbl.moveAlongPathJumpingHeight = jumpingHeight or myTbl.moveAlongPathJumpingHeight

            -- jump height that matches gap we're jumping over
            if gapping then
                jumpingHeight = ( myPos - gapLanding ):Length2D() * 0.8
                if jumpingHeight > 0 then
                    -- landing lower doesn't make the gap any shorter, only higher ones need more
                    jumpingHeight = jumpingHeight + math.max( myHeightToNext, 0 )

                end

            end
            -- jumping and GetJumpBlockState didnt give us a jump height
            if jumptype and not jumpingHeight then
                jumpingHeight = myHeightToNext

            end
            -- finally, got a height, clamp it to at LEAST the height diff to next area
            if jumpingHeight and myHeightToNext then
                jumpingHeight = math.Clamp( jumpingHeight, myHeightToNext, math.huge )

            end

            if isFodder then coroutine_yield() end

            local smallObstacle = jumpstate == 1 and jumpingHeight
            local smallObstacleBlocking = smallObstacle
            if smallObstacleBlocking then
                local canStepAside = self:PosThatWillBringUsTowards( myPos + vec_up15, aheadSegment.pos, 0 ) ~= nil
                local movingSlow = self:GetCurrentSpeedSqr() < terminator_Extras.term_SpeedToConsiderSmallJumps
                local jumpingOverSmallObstacle = myTbl.wasDoingJumpOverSmallObstacle
                smallObstacleBlocking = not canStepAside and ( movingSlow and not jumpingOverSmallObstacle )

            end

            local needsToFeelAround
            if jumpstate == 2 then
                local nextAreasClosestPoint = nextPathArea:GetClosestPointOnArea( myPos )
                local myAreasClosestPointToNext = areaSimple:GetClosestPointOnArea( nextAreasClosestPoint )
                needsToFeelAround = ( nextAreasClosestPoint.z - myAreasClosestPointToNext.z ) > myTbl.loco:GetStepHeight()

            end

            if debugPath then
                local lines = {
                    "jumpstate " .. jumpstate .. ", height to next " .. math.Round( myHeightToNext ),
                    "jumptype " .. tostring( jumptype ) .. ", gapping " .. tostring( gapping ) .. ", droptype " .. tostring( droptype ),
                    "close to goal " .. tostring( closeToGoal ) .. ", been close " .. tostring( myTbl.beenCloseToTheBottomOfTheJump ),
                    "small obstacle blocking " .. tostring( smallObstacleBlocking ) .. ", feel around " .. tostring( needsToFeelAround ),
                }
                for i, line in ipairs( lines ) do
                    debugoverlay.EntityTextAtPosition( myPos, i, line, 0.1 )

                end
            end
            if
                jumptype or                                                     -- jump segment
                dropTypeToDealWith or
                smallObstacleBlocking or
                areaSimple:HasAttributes( NAV_MESH_JUMP ) or                    -- jump area
                droptype and jumpstate == 1 or                                  -- dropping down and there's obstacle
                myTbl.m_PathJump and jumpstate == 1 or
                jumpstate == 2 or
                needsToFeelAround

            then
                if isFodder then coroutine_yield() end
                local beenCloseToTheBottomOfTheJump = closeToGoal or myTbl.beenCloseToTheBottomOfTheJump
                myTbl.beenCloseToTheBottomOfTheJump = beenCloseToTheBottomOfTheJump

                -- obstacle, we have to move around if we want to go past it
                if jumpstate == 2 then
                    if nextPathArea:HasAttributes( NAV_MESH_CROUCH ) then
                        self.overrideCrouch = CurTime() + 0.25

                    end
                    local _, bitFurtherAheadSegment = self:GetNextPathArea( myArea, 1 )
                    if not bitFurtherAheadSegment then
                        bitFurtherAheadSegment = aheadSegment

                    end

                    if debugPath then
                        debugoverlay.Cross( bitFurtherAheadSegment.pos, 10, 5, debugFollowColor, true )
                        debugoverlay.Text( bitFurtherAheadSegment.pos, "blocked, feeling around towards", 5, false )

                    end

                    local reverseOffs = -dir * 15

                    if isFodder then coroutine_yield() end
                    local goodPosToGoto, wasNothingGreat = self:PosThatWillBringUsTowards( myPos + reverseOffs + vec_up15, bitFurtherAheadSegment.pos )
                    if isFodder then coroutine_yield() end

                    myTbl.m_PathJump = true
                    myTbl.m_PathObstacleAvoidPos = goodPosToGoto
                    myTbl.m_PathObstacleAvoidTarget = bitFurtherAheadSegment.pos
                    myTbl.m_PathObstacleAvoidTimeout = cur + 4
                    if not goodPosToGoto or wasNothingGreat then
                        -- speed up the connection flagging unstucker, we cant get thru here
                        self:OnHardBlocked()
                        myTbl.m_PathObstacleRebuild = "not goodPosToGoto or wasNothingGreat"

                    end

                -- droptypes have a habit of being over-generated, find a path "downwards" even if it's not a direct path
                elseif dropTypeToDealWith then
                    myTbl.m_PathJump = true

                    if isFodder then coroutine_yield() end
                    local dropdownClearPos, wasNothingGreat = self:PosThatWillBringUsTowards( myPos + vec_up15, segAfterTheDrop.pos )
                    if isFodder then coroutine_yield() end

                    if not dropdownClearPos or wasNothingGreat then
                        -- speed up the connection flagging unstucker, we cant get thru here
                        self:OnHardBlocked()

                    else
                        myTbl.m_PathObstacleAvoidPos = dropdownClearPos
                        myTbl.m_PathObstacleAvoidTarget = segAfterTheDrop.pos
                        myTbl.m_PathObstacleAvoidTimeout = cur + 4

                        myTbl.m_PathObstacleRebuild = "dropTypeToDealWith and not ( not dropdownClearPos or wasNothingGreat )"

                    end

                -- nothing is stopping us from jumping!
                elseif jumpstate == 1 or ( ( gapping or jumptype ) and beenCloseToTheBottomOfTheJump ) or ( droptype and jumpstate == 1 ) then
                    -- Performing jump

                    myTbl.wasDoingJumpOverSmallObstacle = smallObstacle
                    myTbl.jumpBlockClearPos = jumpBlockClearPos
                    myTbl.term_GapJumpLanding = gapping and gapLanding or nil -- what we steer at in the air, the path's next area flips as we fly over it

                    if debugPath then
                        local speed = math.Round( myTbl.loco:GetVelocity():Length2D() )
                        debugoverlay.Line( myPos, aheadSegment.pos, 5, debugFollowJumpColor, true )
                        debugoverlay.Text( myPos, "jumped, height " .. math.Round( jumpingHeight or 0 ) .. ", speed " .. speed .. ", types " .. currType .. " to " .. aheadType .. ", gapping " .. tostring( gapping ), 5, false )
                        if gapping then debugoverlay.Line( myPos, gapLanding, 5, debugFollowColor, true ) end

                    end
                    self:Jump( jumpingHeight )
                    if nextPathArea:HasAttributes( NAV_MESH_CROUCH ) then
                        self.overrideCrouch = CurTime() + 0.25

                    end
                    doPathUpdate = true

                end

                isHandlingJump = true
                doingJump = closeToGoal

                if isFodder then coroutine_yield() end

            elseif iAmOnGround and jumpstate == 0 then
                -- was jumping
                if myTbl.m_PathJump then
                    myTbl.m_PathJump = false
                    myTbl.wasDoingJumpOverSmallObstacle = nil
                    myTbl.jumpBlockClearPos = nil

                end

                -- GetJumpBlockState is expensive! dont spam it!
                local time = 0.2
                if isFodder then
                    time = 0.75

                end
                myTbl.nextPathJump = cur + time

            elseif jumpstate ~= 0 then
                -- GetJumpBlockState is expensive! dont spam it!
                local time = 0.10
                if isFodder then
                    time = 0.5

                end
                myTbl.nextPathJump = cur + time

            end
        end
    end

    -- in the air, steering towards somewhere we can see. or on the ground, letting the path steer
    local inAirNoDestination = nil
    coroutine_yield()
    if not iAmOnGround then

        if myTbl.IsJumping( self, myTbl ) or iAmSwimming then
            local toChoose = airCandidates( myTbl, myPos, myArea, nextPathArea, aheadSegment )

            if isFodder then coroutine_yield() end

            local didMove = myTbl.MoveOffGroundTowardsVisible( self, myTbl, toChoose, nextPathArea )

            if didMove ~= true then
                inAirNoDestination = true

            end
        else
            inAirNoDestination = true

        end

        coroutine_yield()

    -- updating the path makes the engine jump the gap itself, a weak hop that also moves our goal past the gap
    -- so we run at it ourselves, until our own jump goes
    elseif iAmOnGround and gapping and not doPathUpdate then
        myTbl.loco:Approach( gapLanding, 10000 )
        if debugPath then debugoverlay.Line( myPos, gapLanding, 0.1, debugFollowJumpColor, true ) end

    elseif not isHandlingJump and iAmOnGround then
        myTbl.WasSetposCrouchJump = nil
        myTbl.wasADropTypeInterpretedAsAGap = nil
        doPathUpdate = true
        if debugPath then debugoverlay.Cross( aheadSegment.pos, 10, 0.1, debugFollowGoodColor, true ) end

    elseif isHandlingJump and not droptype and iAmOnGround then
        doPathUpdate = true

    end

    if inAirNoDestination == true then -- Just in the air, with no goal, no worries, probably falling to our death
        if closeToGoal then
            doingJump = true

        end

        -- dampen sideways vel when in air
        local myVel = myTbl.loco:GetVelocity()
        myVel.x = myVel.x * 0.9
        myVel.y = myVel.y * 0.9

        myTbl.loco:SetVelocity( myVel )

        coroutine_yield()

    end

    -- making progress, or done
    if doPathUpdate then
        if isFodder then coroutine_yield() end

        local distAhead = myPos:DistToSqr( currSegment.pos )

        -- blegh
        local catchupAfterAJump = aheadSegment.type ~= 0 and distAhead < myPos:DistToSqr( aheadSegment.pos ) and aheadSegment.length^2 < distAhead and terminator_Extras.PosCanSee( self:GetShootPos(), currSegment.pos )

        -- don't backtrack, we're already here!
        if catchupAfterAJump then
            self:InvalidatePath( "caught up to my path after a jump" )
            return false -- pls recalculate path!

        else
            myTbl.term_LastApproachPos = currSegment.pos
            myTbl.term_LastPathGoal = currSegment.pos -- only ever a goal of our path, unlike term_LastApproachPos

            myTbl.DemandPathUpdates( self, myTbl ) -- tell aicore to update our path

            -- detect when bot falls down and we need to repath
            local aheadSegPos = IsValid( nextPathArea ) and nextPathArea:GetClosestPointOnArea( myPos ) or aheadSegment.pos
            local maxHeightChange = math.max( math.abs( currSegment.pos.z - aheadSegPos.z ), myTbl.loco:GetMaxJumpHeight() * 1.5 )
            local changeToSegment = currSegment.pos.z - myPos.z

            if changeToSegment > maxHeightChange * 1.25 then
                if debugPath then debugoverlay.Text( myPos, "fell off my path, " .. math.Round( changeToSegment ) .. " below it", 5, false ) end
                myTbl.terminator_FellOffPath = true
                self:InvalidatePath( "i fell off my path" )

            end
        end
    end

    local oldPathSegment = myTbl.oldWasClosePathSegment
    if oldPathSegment ~= aheadSegment.pos then -- moved along path, reset this
        myTbl.oldWasClosePathSegment = aheadSegment.pos
        myTbl.beenCloseToTheBottomOfTheJump = nil

    end

    myTbl.isInTheMiddleOfJump = doingJump

    if isFodder then coroutine_yield() end

    local range = self:GetRangeTo( self:GetPathPos() )
    local valid = path:IsValid()

    if ( not valid and range <= path:GetMinLookAheadDistance() ) or range < path:GetGoalTolerance() then
        self:InvalidatePath( "i reached the end of my path!" )
        return true -- reached end

    elseif valid then
        coroutine_yield()
        return nil -- not at end, stuck detection is done elsewhere

    end

    return false
end

-- GPT4 func
local function SnapToLadderAxis( ladderBottom, ladderTop, point )
    -- Calculate the ladder's direction vector
    local ladderDirection = ( ladderTop - ladderBottom ):GetNormalized()

    -- Calculate the vector from the bottom of the ladder to the point
    local bottomToPoint = point - ladderBottom

    -- Project the bottomToPoint vector onto the ladderDirection vector
    local projectedVector = ladderDirection * bottomToPoint:Dot( ladderDirection )

    -- Calculate the snapped position by adding the projected vector to the bottom of the ladder
    local snappedPosition = ladderBottom + projectedVector

    return snappedPosition
end

local function Dist2d( pos1, pos2 )
    local subtProduct = pos1 - pos2
    return subtProduct:Length2D()

end

function ENT:TermHandleLadder( aheadSegment, currSegment )

    if not aheadSegment then
        local _
        _, aheadSegment = self:GetNextPathArea( self:GetTrueCurrentNavArea() ) -- top of the jump
    end
    if not currSegment then
        local path = self:GetPath()
        currSegment = path:GetCurrentGoal() -- maybe bottom of the jump, paths are stupid
    end

    if not aheadSegment then
        aheadSegment = currSegment
    end

    if not currSegment then return false end

    -- bot is not falling!
    local wasHandlingLadder = self.terminator_HandlingLadder

    local myPos = self:GetPos()
    local goingUp = aheadSegment.type == 4 or currSegment.type == 4
    local goingDown = aheadSegment.type == 5 or currSegment.type == 5

    local ladder = aheadSegment.ladder
    ladder = ladder or currSegment.ladder

    if not ladder then self:ExitLadder( myPos ) return end

    local top = ladder:GetTop()
    local bottom = ladder:GetBottom()
    local laddersNormalOffset = ladder:GetNormal() * 18 * self:GetModelScale()
    local closestToLadderPos = SnapToLadderAxis( bottom + laddersNormalOffset, top + laddersNormalOffset, myPos )

    local laddersUp = ( top - bottom ):GetNormalized()
    local dist2DToLadder = Dist2d( myPos, closestToLadderPos )

    local ladderClimbTarget
    if goingUp then
        ladderClimbTarget = closestToLadderPos + laddersUp * 150
        if dist2DToLadder < 30 then
            self.terminator_HandlingLadder = true
            self.loco:Jump() -- if we are on ground, jump
            if wasHandlingLadder and myPos.z > top.z + -25 then
                local ladderExit = self:GetNextPathArea()
                if not ladderExit or not IsValid( ladderExit ) then
                    ladderExit = ladder:GetTopForwardArea()

                end
                if not ladderExit or not IsValid( ladderExit ) then
                    ladderExit = self:GetPos()

                end
                self:ExitLadder( ladderExit )
                return false

            elseif not wasHandlingLadder then
                self:EnterLadder( ladder )

            end

        end
    elseif goingDown then
        ladderClimbTarget = closestToLadderPos + -laddersUp * 150
        if dist2DToLadder < 30 then
            self.terminator_HandlingLadder = true
            if self:IsOnGround() then
                self.loco:Jump() -- if we are on ground, jump

            end

            local recalculate = nil
            local madFastDrop = self.IsSeeEnemy and self:IsReallyAngry() and myPos.z < bottom.z + 2000
            if madFastDrop then
                recalculate = myPos:Distance( bottom ) / 200

            end

            if wasHandlingLadder and ( myPos.z < bottom.z + 25 or madFastDrop ) then
                self:ExitLadder( ladder:GetBottomArea(), recalculate )
                return false

            elseif not wasHandlingLadder then
                self:EnterLadder( ladder )

            end

        end
    else
        ladderClimbTarget = closestToLadderPos

    end

    local dir = ( ladderClimbTarget - myPos ):GetNormalized()
     -- in the ladder
    if wasHandlingLadder then
        self.jumpingPeak = self:GetPos()
        self.overrideCrouch = CurTime() + 1
        local vel = dir * self.WalkSpeed * 1.5

        self.loco:SetVelocity( vel )

    -- snap onto the ladder
    elseif dist2DToLadder < 50 and not wasHandlingLadder then
        self.jumpingPeak = self:GetPos()
        self:SetPosNoTeleport( closestToLadderPos )
        self.loco:SetVelocity( vecZero )

    -- walk to the ladder
    else
        self:GotoPosSimple( self:GetTable(), closestToLadderPos, 10 )

    end

    local nextLadderSound = self.nextLadderSound or 0

    if wasHandlingLadder and nextLadderSound < CurTime() then
        self.nextLadderSound = CurTime() + 0.5
        if not self:IsSilentStepping() then
            local bite = 25
            if self.ReallyHeavy then
                bite = 0

            end
            local lvl = 93 + -bite
            local pitch = math.random( 70, 80 ) + bite
            self:EmitSound( "player/footsteps/ladder" .. math.random( 1, 4 ) .. ".wav", lvl, pitch )
            util.ScreenShake( myPos, 0.5 / bite, 20, 0.1, 1000 )

        end
    end

    return true

end

function ENT:HandlePathRemovedWhileOnladder()
    if not self.terminator_HandlingLadder then return end
    if self:PathIsValid() then return end
    self:ExitLadder( self:GetPos() )

end

-- easy alias for approach
function ENT:GotoPosSimple( myTbl, pos, distance, noAdapt )
    if vecMeta.DistToSqr( entMeta.NearestPoint( self, pos ), pos ) < distance^2 then return end

    myTbl = myTbl or self:GetTable()

    if myTbl.m_JumpingToPos then return end
    local isFodder = myTbl.IsFodder

    local myPos = entMeta.GetPos( self )
    local dir = terminator_Extras.dirToPos( myPos, pos )
    dir.z = dir.z * 0.05
    vecMeta.Normalize( dir )

    local yieldable = coroutine_running()
    if not yieldable then
        noAdapt = true -- adapting is laggy, only do it in coroutines pls

    end

    if yieldable then
        coroutine_yield()

    end

    local zToPos = pos.z - myPos.z

    local overrideCrouch = myTbl.overrideCrouch or 0
    if overrideCrouch < CurTime() and entMeta.GetModelScale( self ) >= MDLSCALE_LARGE and not myTbl.CanStandAtPos( self, myTbl, myPos, myPos + dir * 5 ) then
        myTbl.overrideCrouch = CurTime() + 0.5

    end
    if yieldable then
        coroutine_yield()

    end

    local aboveUs
    local doJumpTowards
    local simpleClearPos
    local aboveUsJumpHeight

    local onGround = myTbl.loco:IsOnGround()
    local leaps = myTbl.Term_Leaps

    if onGround then
        local heightDiffNeededToJump = simpleJumpMinHeight + 20

        -- simple jump up to the pos if it's directly above us
        if zToPos > heightDiffNeededToJump and myTbl.IsAngry( self ) then
            if yieldable then
                coroutine_yield()

            end
            local dist2d = pos - myPos
            dist2d.z = 0
            dist2d = dist2d:Length()
            local scaledDiffNeededToJump = heightDiffNeededToJump * 2
            local distExp = dist2d^1.3
            local jumpUpDiffNeeded = distExp - scaledDiffNeededToJump

            if zToPos > jumpUpDiffNeeded then
                aboveUs = true
                aboveUsJumpHeight = zToPos
                pos = pos + dir * simpleJumpMinHeight
                simpleClearPos = pos

                -- if we're really angry, mess up the jump a bit in case it's getting stuck here
                if myTbl.IsReallyAngry( self ) then
                    aboveUsJumpHeight = aboveUsJumpHeight + self.loco:GetJumpHeight() * math.Rand( 0.1, 0.2 )
                    pos = pos + dir * 50

                end
            elseif leaps and zToPos > heightDiffNeededToJump and dist2d > zToPos and dist2d < myTbl.JumpHeight then
                doJumpTowards = "towards1"

            end
        elseif leaps and not doJumpTowards and not myTbl.CanGoStraightTo( self, myTbl, pos ) and myTbl.CanJumpToPos( self, myTbl, pos ) then
            doJumpTowards = "towards2"
            zToPos = zToPos + myTbl.JumpHeight

        end
        if yieldable then
            coroutine_yield()

        end

        if myTbl.CanSwim and entMeta.WaterLevel( self ) >= 3 then
            myTbl.StartSwimming( self )
            return

        end
        local jumpstate, jumpingHeight, jumpBlockClearPos = 0, nil, nil

        if not isFodder or math.random( 1, 100 ) > 75 then
            if yieldable then
                coroutine_yield()

            end
            jumpstate, jumpingHeight, jumpBlockClearPos = self:GetJumpBlockState( myTbl, dir, pos )

        end

        local goalBasedJump = jumpstate ~= 2 and aboveUs
        local readyToJump = not myTbl.nextPathJump or myTbl.nextPathJump < CurTime()
        --print( jumpstate, jumpingHeight )
        local adaptBlock = noAdapt
        if isFodder then
            local hasCached = myTbl.nextBringUsTowardsCache and myTbl.nextBringUsTowardsCache > CurTime()
            adaptBlock = not hasCached or ( isFodder and math.random( 1, 100 ) > 90 )

        end
        local jump = readyToJump and ( jumpstate == 1 or goalBasedJump or doJumpTowards )
        -- jump if the jumpblock says we should, or if the simple jump up says we should
        if jump then
            if yieldable then
                coroutine_yield()

            end
            local asidePos
            if not goalBasedJump and not doJumpTowards then
                asidePos = myTbl.PosThatWillBringUsTowards( self, myPos + vec_up15, pos, 0 )

            end
            if asidePos then
                pos = asidePos

            elseif doJumpTowards then
                myTbl.JumpToPos( self, pos, zToPos )
                return

            else
                jumpingHeight = jumpingHeight or aboveUsJumpHeight or simpleJumpMinHeight
                myTbl.Jump( self, jumpingHeight + 20 )
                myTbl.jumpBlockClearPos = simpleClearPos or jumpBlockClearPos
                myTbl.moveAlongPathJumpingHeight = jumpingHeight
                return

            end
        -- adapt if the jumpstate says we need to
        elseif jumpstate == 2 and not adaptBlock then
            if yieldable then
                coroutine_yield()

            end
            local goodPosToGoto = myTbl.PosThatWillBringUsTowards( self, myPos + vec_up15, pos, 50 )
            if not goodPosToGoto then return end
            myTbl.term_LastApproachPos = goodPosToGoto
            myTbl.loco:Approach( goodPosToGoto, 10000 )
            --debugoverlay.Cross( pos, 10, 1, Color( 255, 0, 0 ), true )
            return

        end
    elseif not onGround then
        if myTbl.IsJumping( self, myTbl ) then
            if yieldable then
                coroutine_yield()

            end
            local toChoose = {
                pos,
                pos + vec_up25,
                myTbl.jumpBlockClearPos,
                myPos + Vector( 0, 0, myTbl.moveAlongPathJumpingHeight ),

            }

            -- in air, try to move towards pos
            if myTbl.MoveOffGroundTowardsVisible( self, myTbl, toChoose ) == true then
                return

            end

        elseif myTbl.IsSwimming( self, myTbl ) then
            if yieldable then
                coroutine_yield()

            end
            local swimmingExitPos = Vector( myPos.x, myPos.y, pos.z ) + dir * 10
            local swimmingExitPosHigher = swimmingExitPos + vector_up * 50
            local swimmingExitPosHigherForward = swimmingExitPosHigher + dir * 100
            local toChoose = {
                pos,
                swimmingExitPosHigherForward,
                swimmingExitPosHigher,
                swimmingExitPos,

            }
            -- handle swimming!
            if myTbl.MoveOffGroundTowardsVisible( self, myTbl, toChoose ) == true then
                myTbl.term_LastApproachPos = pos
                return

            end

            if yieldable then
                coroutine_yield()

            end
        end
    end

    if yieldable then
        coroutine_yield()

    end
    myTbl.term_LastApproachPos = pos
    myTbl.loco:Approach( pos, 10000 )

    --debugoverlay.Cross( pos, 10, 1, color_white, true )

    if yieldable then
        coroutine_yield()

    end

    local currentSpeed = vecMeta.Length2DSqr( locoMeta.GetVelocity( myTbl.loco ) )
    if currentSpeed >= terminator_Extras.term_DefaultSpeedToAimAtProps then return end

    -- stuck, look at what's in the way so we can bash/shoot/open it
    -- 1s on it, 0.5s back on the enemy, so we don't turn our back on them
    if CurTime() % 1.5 > 1 then return end
    local towardsPos = myTbl.GetShootPos( self ) + dir * 50
    myTbl.justLookAt( self, towardsPos )
    myTbl.blockAimingAtEnemy = CurTime() + 0.1 -- the aim handler turns us back to the enemy otherwise

end

function ENT:EnterLadder()
    self:UpdateGravity()

    if self:IsSilentStepping() then return end

    local bite = 25
    if self.ReallyHeavy then
        bite = 0

    end
    local lvl = 98 + -bite
    local pitch = math.random( 60, 70 ) + bite
    self:EmitSound( "player/footsteps/ladder" .. math.random( 1, 4 ) .. ".wav", lvl, pitch )
    util.ScreenShake( self:GetPos(), 10 / bite, 20, 0.2, 1000 )

end

local printTasks
if GetConVar( "term_debugtasks" ) then
    printTasks = GetConVar( "term_debugtasks" ):GetBool()

end
hook.Add( "InitPostEntity", "getprinttasks_motionoverrides", function()
    printTasks = GetConVar( "term_debugtasks" ):GetBool()

end )
cvars.AddChangeCallback( "term_debugtasks", function( _, _, newValue )
    printTasks = tobool( newValue )

end, "TerminatorDebugTasks_Laddering" )

function ENT:ExitLadder( exit, recalculate )
    local pos
    if isvector( exit ) then
        pos = exit

    elseif IsValid( exit ) then
        pos = exit:GetClosestPointOnArea( self:GetPos() )

    end

    if not pos then return end

    self:InvalidatePath( "i exited a ladder" )
    self.terminator_HandlingLadder = nil

    if printTasks then
        self.lastLadderLeaveStack = debug.traceback()

    end

    --debugoverlay.Cross( pos, 100, 1, color_white, true )
    if recalculate then
        self.nextNewPath = CurTime() + recalculate

    end

    if not self.loco:IsOnGround() then
        -- wait to path until we're on the ground
        self.isHoppingOffLadder = true

    end
    self.needsPathRecalculate = true

    local myPos = self:GetPos()
    -- pos that is above the ladder or above the dest area
    local desiredPos = Vector( myPos.x, myPos.y, math.max( myPos.z + 15, pos.z + 35 ) )

    local b1, b2 = self:GetSafeCollisionBounds()

    local mask = self:GetSolidMask()
    local cgroup = self:GetCollisionGroup()

    local findHighestClearPos = {
        start = myPos + vec_up15,
        endpos = desiredPos,
        mins = b1,
        maxs = b2,
        filter = TrFilterNoSelf( self ),
        mask = mask,
        collisiongroup = cgroup,

    }

    -- if bot is set to a pos that makes it conflict with world, it bugs out
    local clearResult = util.TraceHull( findHighestClearPos )

    self:SetPosNoTeleport( clearResult.HitPos )
    self.loco:SetVelocity( vector_up ) -- dont fall

    -- finally, set our vel towards the ladder exit
    local ladderExitVel = ( pos - clearResult.HitPos ):GetNormalized()
    ladderExitVel = ladderExitVel * math.random( 300 + -40, 300 )
    ladderExitVel.z = 50

    timer.Simple( 0, function()
        if not IsValid( self ) then return end
        self:UpdateGravity()
        self.loco:SetVelocity( ladderExitVel )

    end )

    if self:IsSilentStepping() then return end
    local bite = 25
    if self.ReallyHeavy then
        bite = 0

    end
    local lvl = 98 + -bite
    local pitch = math.random( 60, 70 ) + bite
    self:EmitSound( "player/footsteps/ladder" .. math.random( 1, 4 ) .. ".wav", lvl, pitch )
    util.ScreenShake( self:GetPos(), 10 / bite, 20, 0.2, 1000 )

end

--[[------------------------------------
    Name: NEXTBOT:Jump
    Desc: Use this to make bot jump.
    Arg1: 
    Ret1: 
--]]------------------------------------
local jumpRoofOvershoot = 1.5 -- a jump can go this much higher than the space under a ceiling

function ENT:Jump( height, fakeJump )
    if not fakeJump and not self.loco:IsOnGround() then return end
    if IsValid( self.terminatorStucker ) then return end

    local heightInternal = 0

    if height then
        -- jump a bit higher than we need ta
        heightInternal = height + 20

    else
        ErrorNoHaltWithStack( "TERMINATOR JUMPED WITH NO HEIGHT" )

    end

    heightInternal = math.Clamp( heightInternal, 0, self.JumpHeight )

    local vel = self.loco:GetVelocity()
    local gravity = self.loco:GetGravity()
    vel.z = ( 2.5 * gravity * heightInternal ) ^ 0.4986

    local pos = self:GetPos()

    -- we overshoot on purpose, so touching a ceiling is fine
    -- but a jump way past one wedges us into it
    local apex = vel.z ^ 2 / ( 2 * gravity )
    local roofClear, roofTrace = self:ClearOrBreakable( pos, pos + Vector( 0, 0, apex ) )
    if not roofClear and not roofTrace.StartSolid then
        local maxApex = roofTrace.Fraction * apex * jumpRoofOvershoot
        if apex > maxApex then
            vel.z = ( 2 * gravity * maxApex ) ^ 0.5

        end
    end

    self.loco:Jump()
    self.loco:SetVelocity( vel )

    self:SetupActivity()

    self:SetupCollisionBounds()
    self:MakeFootstepSound( entMeta.GetTable( self ), 1, 1.05 )

    if self.MetallicMoveSounds and not self:IsSilentStepping() then
        self:EmitSound( "physics/metal/metal_canister_impact_soft2.wav", 80, 40, 0.6, CHAN_STATIC )
        self:EmitSound( "physics/flesh/flesh_impact_hard1.wav", 80, 50, 0.6, CHAN_STATIC )
        util.ScreenShake( pos, 1, 20, 0.1, 600 )

    end

    self.m_Jumping = true

    self:RunTask( "OnJump", height )
    self:UpdateGravity()

    local jumpStartAct, isAnim = self:TranslateActivity( ACT_MP_JUMP_START )
    if not isAnim then return end

    self:DoGesture( jumpStartAct )

end

-- simple sanity check for leaps
local function getLeapHeight( self, myTbl, pos, maxHeight, startFromMin )
    local myPos = entMeta.GetPos( self )
    local heightFinal = maxHeight
    local minHeight = heightFinal * 0.25
    local heightStepSize = -math.max( maxHeight * 0.1, 25 )
    if startFromMin then
        heightFinal = minHeight
        heightStepSize = -heightStepSize -- start from the bottom, go up

    end

    local trResult = {}
    local mins, maxs = myTbl.BoundsAdjusted( self, 1.1, true )

    local trData = {
        filter = TrFilterNoSelf( self ),
        output = trResult,
        mask = MASK_NPCSOLID,
        mins = mins,
        maxs = maxs

    }

    while heightFinal > minHeight do
        if heightFinal < minHeight or heightFinal > maxHeight then
            return -1 -- cant leap :(

        end
        local upOffset = vector_up * math.max( heightFinal / 2, 75 )
        local arcStart = myPos + upOffset
        local arcMiddle = ( ( pos + myPos ) / 2 ) + vector_up * heightFinal
        local arcEnd = pos + upOffset

        trData.start = arcStart
        trData.endpos = arcMiddle
        util.TraceHull( trData )
        --debugoverlay.SweptBox( trData.start, trResult.HitPos, trData.mins, trData.maxs, Angle( 0, 0, 0 ), 5, color_white, true )
        if trResult.Hit then
            heightFinal = heightFinal + heightStepSize
            continue -- hit something, try lower

        end

        trData.start = arcMiddle
        trData.endpos = arcEnd
        util.TraceHull( trData )
        --debugoverlay.SweptBox( trData.start, trResult.HitPos, trData.mins, trData.maxs, Angle( 0, 0, 0 ), 5, color_white, true )
        if trResult.Hit then
            heightFinal = heightFinal + heightStepSize
            continue -- hit something, try lower

        end

        break -- no hit, we can leap!

    end
    return heightFinal -- return the height we can leap to

end

--[[------------------------------------
    Name: NEXTBOT:CanJumpToPos
    Desc: Checks if bot can jump to given position.
    Arg1: table | myTbl | optimisation
    Arg2: Vector | pos | Position to jump to.
    Ret1: bool | Bot can jump to given position
--]]------------------------------------

function ENT:CanJumpToPos( myTbl, pos, maxHeight )
    myTbl = myTbl or self:GetTable()
    local nextPathJump = myTbl.nextPathJump or 0
    if nextPathJump > CurTime() then
        return

    end

    maxHeight = maxHeight or myTbl.loco:GetJumpHeight()

    local myPos = entMeta.GetPos( self )
    if myPos.z + maxHeight < pos.z then return end -- too high

    local distance = myPos:Distance2D( pos )
    if distance > myTbl.JumpHeight * 2 then return end -- too far

    local leapHeight = getLeapHeight( self, myTbl, pos, maxHeight, myTbl.Term_LeapMinimizesHeight )

    return leapHeight > 0, leapHeight

end

--[[------------------------------------
    Name: NEXTBOT:JumpToPos
    Desc: Makes bot jump to given position. Jump height depends on height difference of given position and current position.
    Arg1: Vector | pos | Position to jump to.
    Arg2: (optional) height | Jump height. Default is CLuaLocomotion:GetJumpHeight()
    Ret1: 
--]]------------------------------------
function ENT:JumpToPos( pos, height )
    local myTbl = entMeta.GetTable( self )
    if IsValid( myTbl.terminatorStucker ) then return end -- not false, we can make the jump once we're let go

    local nextPathJump = myTbl.nextPathJump or 0
    if nextPathJump > CurTime() then
        return

    end

    local _
    _, height = myTbl.CanJumpToPos( self, myTbl, pos, height )

    if not height then return false end -- cant jump

    local curpos = entMeta.GetPos( self )
    local dir = pos - curpos
    local dist = dir:Length()
    dir:Div( dist ) -- normalize

    local gravity = myTbl.loco:GetGravity()

    local maxh = math.max( pos.z, curpos.z ) + height
    local h1 = maxh - curpos.z
    local h2 = maxh - pos.z

    local t1 = ( 2 / gravity * h1 ) ^ 0.5
    local t2 = ( 2 / gravity * h2 ) ^ 0.5
    local t = t1 + t2

    myTbl.Jump( self, height )
    local vel = Vector( dir.x * dist / t, dir.y * dist / t, ( 2 * gravity * h1 ) ^ 0.5 ) -- calculate velocity to reach the position in time t
    myTbl.loco:SetVelocity( vel )

    myTbl.RunTask( self, "OnJumpToPos", pos, height )

    myTbl.m_JumpingToPos = true

    return true

end

function ENT:IsLeaping()
    return self.m_JumpingToPos

end

--[[------------------------------------
    Name: NEXTBOT:IsFalling
    Desc: Aaah, we're falling!
    Arg1: 
    Ret1: bool | Bot is faling
--]]------------------------------------
function ENT:IsFalling( myTbl )
    return myTbl.m_Falling or false

end

local airSoundPath = "ambient/wind/wind_rooftop1.wav"

local function StartFalling( falling )
    local timerName = "terminator_falling_manage_sound_" .. falling:GetCreationID()
    falling:StopSound( airSoundPath )
    timer.Remove( timerName )

    local filterAll = RecipientFilter()
    filterAll:AddAllPlayers()

    local airSound = CreateSound( falling, airSoundPath, filterAll )
    airSound:SetSoundLevel( 85 )
    airSound:PlayEx( 1, 150 )

    falling.terminator_playingFallingSound = true
    falling.m_Falling = true

    falling:CallOnRemove( "terminator_stopwhooshsound", function() falling:StopSound( airSoundPath ) end )

    local StopAirSound = function()
        timer.Remove( timerName )
        if not IsValid( falling ) then return end
        falling:StopSound( airSoundPath )
        falling.terminator_playingFallingSound = nil
        falling.m_Falling = false

    end

    timer.Create( timerName, 0, 0, function()
        if not IsValid( falling ) then StopAirSound() return end
        if not airSound:IsPlaying() then StopAirSound() return end
        if falling:IsSilentStepping() then StopAirSound() return end
        local vel = falling:FallHeight()
        local pitch = 30 + ( vel / 20 )
        local volume = vel / 1000
        if falling.loco:IsOnGround() then StopAirSound() return end
        airSound:ChangePitch( pitch )
        airSound:ChangeVolume( volume )

    end )
end

function ENT:DoJumpPeak( myPos )
    local jumpingPeak = self.jumpingPeak
    if not jumpingPeak then
        jumpingPeak = myPos
        self.jumpingPeak = myPos

    end
    if self:GetPos().z > jumpingPeak.z then
        self.jumpingPeak = myPos

    end
end

function ENT:FallHeight()
    if not self.jumpingPeak then return 0 end
    return math.abs( self.jumpingPeak.z - self:GetPos().z )

end

function ENT:OnLeaveGround( _ )
    self:DoJumpPeak( self:GetPos() )

end

local probablyInLeak = 32000
local lethalFallHeightReal = 2000
local noticeFall = lethalFallHeightReal * 0.25
local fearFall = lethalFallHeightReal + -( lethalFallHeightReal * 0.2 )

function ENT:HandleInAir( myTbl )
    local myPos = self:GetPos()
    if myTbl.term_SwimmingNeedsGravityUpdate and self:WaterLevel() <= 2 then
        myTbl.UpdateGravity( self, myTbl )
        myTbl.term_SwimmingNeedsGravityUpdate = nil

        local goal = myTbl.term_LastApproachPos or myTbl.EnemyLastPos
        local heightDiffToGoal = goal.z - myPos.z
        if heightDiffToGoal > 0 then
            local jumpstate, jumpingHeight = myTbl.GetJumpBlockState( self, myTbl, terminator_Extras.dirToPos( myPos, goal ), goal )
            if jumpstate == 1 then
                myTbl.Jump( self, jumpingHeight, true )
                myTbl.RunTask( self, "OnJumpOutOfWater", jumpingHeight )

            end
        end

        if not self:IsSilentStepping() then
            local sploosh = EffectData()
            sploosh:SetScale( 5 * self:GetModelScale() )
            sploosh:SetOrigin( myPos )
            util.Effect( "watersplash", sploosh )

        end
    end

    myTbl.DoJumpPeak( self, myPos )

    local fallHeight = myTbl.FallHeight( self )

    if fallHeight > 200 and myTbl.ReallyHeavy and not myTbl.IsSilentStepping( self ) and not myTbl.terminator_playingFallingSound then
        StartFalling( self )

    end

    if fallHeight > probablyInLeak then -- weird leak maps
        myTbl.FallIntoTheVoid( self )

    end

    if fallHeight > noticeFall then
        local isScardey = ( self:GetCreationID() % 8 == 1 )

        local lookAt
        if isScardey then
            lookAt = AngleRand()

        else
            -- look at places we wish we could land on
            local areaToLookAt = navmesh.GetNearestNavArea( myPos, true, 1500, true, false, -2 )
            if areaToLookAt then
                local myShootPos = self:GetShootPos()
                lookAt = terminator_Extras.dirToPos( myShootPos, areaToLookAt:GetClosestPointOnArea( myShootPos ) ):Angle()

            end
        end

        if fallHeight > fearFall then
            myTbl.WeaponPrimaryAttack( self )
            myTbl.lastShootingType = "fearFall"

        end
        if lookAt then
            myTbl.SetDesiredEyeAngles( self, lookAt )

        end
    elseif myTbl.m_JumpingToPos then
        -- if we are jumping to a pos, we dont need to look at anything
        myTbl.SetDesiredEyeAngles( self, self:GetVelocity():Angle() )

    end

    local waterLevel = self:WaterLevel()
    local oldLevel = myTbl.oldJumpingWaterLevel or 0
    if oldLevel ~= waterLevel then -- sploosh
        myTbl.oldJumpingWaterLevel = waterLevel
        if oldLevel == 0 and self:IsSolid() then
            local traceStruc = {
                start = myTbl.jumpingPeak,
                endpos = myPos,
                mask = MASK_WATER

            }

            local waterResult = util.TraceLine( traceStruc )
            local watersSurface = Vector( myPos.x, myPos.y, waterResult.HitPos.z )

            local scale = myTbl.FallHeight( self ) / 18
            if not myTbl.ReallyHeavy then
                scale = scale / 100

            end

            local sploosh = EffectData()
            sploosh:SetScale( math.Clamp( scale, 10, 20 ) )
            sploosh:SetOrigin( watersSurface )
            util.Effect( "watersplash", sploosh )

            local level = math.Clamp( 65 + ( scale / 1.5 ), 65, 100 )
            local pitch = math.Clamp( 120 + -( scale * 1.5 ), 60, 120 )

            sound.Play( "ambient/water/water_splash1.wav", watersSurface, level, pitch )

            if scale > 20 then
                util.ScreenShake( self:GetPos(), 4, 20, 0.1, 800 )
                sound.Play( "weapons/underwater_explode3.wav", watersSurface, level, pitch + -20, 0.5 )
                sound.Play( "physics/surfaces/underwater_impact_bullet1.wav", watersSurface, level, pitch + -20, 0.5 )

            end
        end
        self:RunTask( "NewWaterLevelWhileFalling", waterLevel, oldLevel )

    end
end

function ENT:StartSwimming()
    local level = self:WaterLevel()
    if level < 3 then return end -- not in water, cant swim

    local myPos = self:GetPos()
    self:Jump( self.loco:GetMaxJumpHeight(), true )
    self:SetPosNoTeleport( myPos + vector_up * 25 )
    self.overrideCrouch = CurTime() + 0.15
    self:UpdateGravity()

end

function ENT:IsSwimming( myTbl )
    if not myTbl.CanSwim then return end

    local level = self:WaterLevel()
    return not myTbl.loco.IsOnGround( myTbl.loco ) and level >= 3, level

end

function ENT:HandleSwimming( myTbl )
    local myPos = self:GetPos()
    myTbl.DoJumpPeak( self, myPos )
    myTbl.UpdateGravity( self, myTbl )

    myTbl.term_SwimmingNeedsGravityUpdate = true

end

function ENT:UpdateGravity( myTbl )
    myTbl = myTbl or self:GetTable()
    local gravity = myTbl.DefaultGravity
    if myTbl.m_Physguned then
        gravity = 0

    elseif myTbl.terminator_HandlingLadder then
        gravity = 0

    elseif self:IsSwimming( myTbl ) then
        gravity = 0

    end
    self.loco:SetGravity( gravity )

end

function ENT:AdditionalOnLandOnGround( _ent, _fallHeight ) -- stub!
end

local vecDown = Vector( 0, 0, -1 )

--[[------------------------------------
    NEXTBOT:OnLandOnGround
    Some functional with jumps
--]]------------------------------------
function ENT:OnLandOnGround( ent )
    if self.isHoppingOffLadder then
        self.isHoppingOffLadder = nil

    end

    local jumping = self.m_Jumping or self.m_JumpingToPos

    if jumping then
        self.m_Jumping = false
        self.m_JumpingToPos = false
        self.term_GapJumpLanding = nil
        self.nextPathJump = CurTime() + 0.15

        -- Restoring from jump

        if not self:IsPostureActive() then
            self:SetupActivity()
        end

        self:SetupCollisionBounds()

    end


    local myPos = self:GetPos()
    local fallHeight = self:FallHeight()

    local mins, maxs = self:BoundsAdjusted()
    local killScale = 5
    local killBoxScale = 0.5

    local fellOnSky = util.QuickTrace( myPos + vec_up25, down * 200, self ).HitSky

    -- wow we really fell far
    if fallHeight > lethalFallHeightReal then
        self:LethalFallDamage()
        killScale = 100
        killBoxScale = 8

    elseif fellOnSky and fallHeight > 500 then
        self:FallIntoTheVoid()

    elseif fallHeight >= 50 then
        self:DoGesture( self:TranslateActivity( ACT_LAND ) )

        if fallHeight >= 500 then
            self:MakeFootstepSound( entMeta.GetTable( self ), 1 )
            if not self:IsSilentStepping() and self.MetallicMoveSounds then
                util.ScreenShake( self:GetPos(), 16, 20, 0.4, 3000 )
                self:EmitSound( "physics/metal/metal_canister_impact_soft2.wav", 100, 60, 1, CHAN_STATIC )
                self:EmitSound( "physics/metal/metal_computer_impact_bullet2.wav", 100, 30, 1, CHAN_STATIC )

                for _ = 1, 3 do
                    self:EmitSound( table.Random( self.Whaps ), 75, math.random( 115, 120 ), 1, CHAN_STATIC )

                end
            end
            killScale = 50
            killBoxScale = 4

        elseif fallHeight >= 250 then
            self:MakeFootstepSound( entMeta.GetTable( self ), 1 )
            if not self:IsSilentStepping() and self.MetallicMoveSounds then
                util.ScreenShake( self:GetPos(), 4, 20, 0.1, 800 )
                self:EmitSound( "physics/metal/metal_canister_impact_soft2.wav", 84, 90, 1, CHAN_STATIC )
                self:EmitSound( "physics/metal/metal_computer_impact_bullet2.wav", 84, 40, 0.6, CHAN_STATIC )

            end
            killScale = 40
            killBoxScale = 1.5

        else
            self:MakeFootstepSound( entMeta.GetTable( self ), 1 )
            if not self:IsSilentStepping() and self.MetallicMoveSounds then
                util.ScreenShake( self:GetPos(), 0.5, 20, 0.1, 600 )
                self:EmitSound( "physics/flesh/flesh_impact_hard1.wav", 80, 40, 0.3, CHAN_STATIC )
                self:EmitSound( "physics/metal/metal_canister_impact_soft2.wav", 80, 40, 0.3, CHAN_STATIC )

            end
            killScale = 20
            killBoxScale = 0.8

        end

        local damage = 0
        local heightToStartTakingDamage = self.HeightToStartTakingDamage
        if self.TakesFallDamage and fallHeight > heightToStartTakingDamage then
            damage = math.abs( fallHeight - heightToStartTakingDamage )
            damage = damage * self.FallDamagePerHeight

        end
        local newDamage = hook.Run( "GetTermFallDamage", self, ent, fallHeight, damage )
        if newDamage then
            damage = newDamage

        end
        if damage > 0 then
            self:TakeDamage( damage )

        end
    end

    if self.ReallyHeavy then

        maxs = maxs * killBoxScale
        mins = mins * killBoxScale

        local damage = killScale * 5

        local dealt = {}
        local toKill = ents.FindAlongRay( myPos, myPos + vecDown * killScale, mins, maxs )
        for _, entToKill in ipairs( toKill ) do
            if entToKill == self then continue end

            if entToKill.huntersglee_breakablenails and damage < 250 then continue end

            local dmg = DamageInfo()
            dmg:SetAttacker( self )
            dmg:SetInflictor( self )
            dmg:SetDamageType( DMG_CLUB )
            dmg:SetDamage( damage )
            dmg:SetDamageForce( vecDown * killScale * 10 )
            dmg:SetDamagePosition( myPos )
            entToKill:TakeDamageInfo( dmg )

            table.insert( dealt, entToKill )

        end

        self:RunTask( "DealtGoombaDamage", damage, fallHeight, dealt )
        -- useful! keeping it!
        --debugoverlay.Box( myPos + vecDown * killScale, mins, maxs, 1, color_white )

    end

    self:AdditionalOnLandOnGround( ent, fallHeight )

    self.jumpingPeak = nil
    self:RunTask( "OnLandOnGround", ent, fallHeight )

end

function ENT:FallIntoTheVoid()
    if self.ReallyHeavy and not self:IsSilentStepping() then
        local snd = CreateSound( self, "ambient/levels/canals/windmill_wind_loop1.wav" )
        snd:SetSoundLevel( 75 )
        snd:PlayEx( 1, 100 )
        snd:ChangePitch( 0, 2 )
        snd:ChangeVolume( 1 )
        snd:ChangeVolume( 0.1, 2 )
        timer.Simple( 2, function()
            if not snd then return end
            snd:Stop()
        end )
    end

    self:TakeDamage( math.huge )

end


function ENT:LethalFallDamage()
    if self:IsSilentStepping() then return end
    if self.MetallicMoveSounds then
        self:EmitSound( "physics/metal/metal_canister_impact_soft2.wav", 150, 60, 1, CHAN_STATIC )
        self:EmitSound( "physics/metal/metal_computer_impact_bullet2.wav", 150, 30, 1, CHAN_STATIC )

    end
    if self.ReallyHeavy then
        util.ScreenShake( self:GetPos(), 16, 20, 0.4, 3000 )
        util.ScreenShake( self:GetPos(), 1, 20, 2, 8000 )

    end

    if self.TakesFallDamage then
        for _ = 1, 3 do
            self:EmitSound( table.Random( self.Chunks ), 100, math.random( 115, 120 ), 1, CHAN_STATIC )
            self:EmitSound( table.Random( self.Whaps ), 75, math.random( 115, 120 ), 1, CHAN_STATIC )

        end
        self:TakeDamage( math.huge )

    else
        self:MakeFootstepSound( entMeta.GetTable( self ), 1 )

    end
end


function ENT:Approach( pos )
    self.term_LastApproachPos = pos
    self.loco:Approach( pos, 1 )

end

--[[------------------------------------
    Name: NEXTBOT:SwitchCrouch
    Desc: (INTERNAL) Change crouch status.
    Arg1: bool | crouch | Should change from stand to crouch, otherwise change from crouch to stand
    Ret1: 
    Overriden to change step height between crouch/standing, prevents bot from sticking to ceiling.
--]]------------------------------------
function ENT:SwitchCrouch( crouch )

    self:SetCrouching( crouch )
    self:SetupCollisionBounds()

    if crouch then
        self.StepHeight = self.CrouchingStepHeight

    elseif not crouch then
        self.StepHeight = self.StandingStepHeight

    end

    self.loco:SetStepHeight( self.StepHeight )

end

hook.Add( "OnPhysgunPickup", "terminatorNextBotResetPhysgunned", function( ply,  ent )
    if not ent.TerminatorNextBot or not ent.isTerminatorHunterBased then return end
    if ply == ent:GetEnemy() then -- RAAAGH, HOW COULD YOU DO THIS!!!!
        ent:ReallyAnger( 60 )

    end
    ent.m_Physguned = true
    ent:UpdateGravity()
    ent.lastGroundLeavingPos = ent:GetPos()

end )

hook.Add( "PhysgunDrop", "terminatorNextBotResetPhysgunned", function( ply, ent )
    if not ent.TerminatorNextBot or not ent.isTerminatorHunterBased then return end
    if ply == ent:GetEnemy() then -- IM GONNA KILL YOU!!!!
        ent:ReallyAnger( 60 )

    end
    ent.m_Physguned = false
    ent:UpdateGravity()
    ent.lastGroundLeavingPos = ent:GetPos()

end )

function ENT:NotOnNavmesh()
    return not navmesh.GetNearestNavArea( self:GetPos(), false, 25, false, false, -2 ) and self:IsOnGround()

end


-- custom anim translation support
local baseIdleActivity = ACT_HL2MP_IDLE
local baseIdleActivityTranslations = {
    [ACT_MP_STAND_IDLE]                 = baseIdleActivity,
    [ACT_MP_WALK]                       = baseIdleActivity + 1,
    [ACT_MP_RUN]                        = baseIdleActivity + 2,
    [ACT_MP_CROUCH_IDLE]                = baseIdleActivity + 3,
    [ACT_MP_CROUCHWALK]                 = baseIdleActivity + 4,
    [ACT_MP_ATTACK_STAND_PRIMARYFIRE]   = baseIdleActivity + 5,
    [ACT_MP_ATTACK_CROUCH_PRIMARYFIRE]  = baseIdleActivity + 5,
    [ACT_MP_RELOAD_STAND]               = baseIdleActivity + 6,
    [ACT_MP_RELOAD_CROUCH]              = baseIdleActivity + 7,
    [ACT_MP_JUMP]                       = ACT_HL2MP_JUMP_SLAM, -- no normal jump anim
    [ACT_MP_SWIM]                       = baseIdleActivity + 9,
    [ACT_LAND]                          = ACT_LAND,
}

function ENT:TranslateActivity( act )
    local myTbl = self:GetTable()

    -- way #1, TranslateActivity task callback
    local translated
    local task = myTbl.RunTask( self, "TranslateActivity", act )
    if task then
        translated = task

    end

    -- get it from our ENT.IdleActivityTranslations table
    local wantsTranslation = not translated and myTbl.IdleActivityTranslations
    translated = wantsTranslation and myTbl.IdleActivityTranslations[act] or translated

    -- way #2, get it from our weapon
    if not translated and myTbl.HasWeapon( self, myTbl ) then
        myTbl.DontRegisterAsNpc( self ) -- ask for player animations by not registering as IsNPC()
        local luaWep = myTbl.GetActiveLuaWeapon( self, myTbl )
        ProtectedCall( function() -- ?????
            translated = luaWep:TranslateActivity( act )

        end )
        myTbl.ReRegisterAsNpc( self )

    end

    if not translated then
        translated = baseIdleActivityTranslations[act]

    end

    if isfunction( translated ) then -- yes, the translations can be functions!
        translated = translated( self )

    end

    -- found one!
    if translated then
        return translated

    -- didnt find one!
    else
        local activity = myTbl.IdleActivity
        if isfunction( activity ) then
            activity = activity( self )

        end
        return activity, false

    end
end

--[[------------------------------------
    Name: NEXTBOT:SetupMotionType()
    Desc: (INTERNAL) Called to setup motion type сonsidering motion speed and NEXTBOT:IsCrouching.
    Arg1: myTbl, optimisation
    Ret1: 
--]]------------------------------------
function ENT:SetupMotionType( myTbl ) -- override this to allow some npcs to more strictly play running anims
    local moving = myTbl.IsMoving( self )
    local moType = TERMINATOR_NEXTBOT_MOTIONTYPE_IDLE

    if myTbl.IsSwimming( self, myTbl ) then
        moType = TERMINATOR_NEXTBOT_MOTIONTYPE_SWIMMING

    elseif myTbl.IsJumping( self, myTbl ) then
        moType = TERMINATOR_NEXTBOT_MOTIONTYPE_JUMPING

    elseif myTbl.IsCrouching( self ) then
        moType = moving and TERMINATOR_NEXTBOT_MOTIONTYPE_CROUCHWALK or TERMINATOR_NEXTBOT_MOTIONTYPE_CROUCH

    elseif moving then
        local speed = myTbl.GetCurrentSpeed( self )
        local runCheck
        if myTbl.term_AnimsWithIdealSpeed then -- makes anims not use the current speed, but the goal/ideal speed
            local runSpeed = myTbl.RunSpeed
            local moveSpeed = myTbl.MoveSpeed
            runCheck = moveSpeed + ( runSpeed - moveSpeed )

        else
            runCheck = myTbl.MoveSpeed + 1

        end

        if speed > runCheck then
            moType = TERMINATOR_NEXTBOT_MOTIONTYPE_RUN

        elseif speed < myTbl.MoveSpeed / 2 + 1 then
            moType = TERMINATOR_NEXTBOT_MOTIONTYPE_WALK

        else
            moType = TERMINATOR_NEXTBOT_MOTIONTYPE_MOVE

        end
    end

    myTbl.SetMotionType( self, moType )

end

--[[------------------------------------
    Name: NEXTBOT:SetupSpeed
    Desc: (INTERNAL) Called to set locomotion desired motion speed сonsidering NEXTBOT:Should* and NEXTBOT:IsCrouching funcs.
    Arg1: 
    Ret1: 
--]]------------------------------------
local cliffCheckInterval = 0.1 -- seconds, SetupSpeed runs every think, for every bot
local fodderCliffCheckInterval = 0.4 -- fodder come in hordes

ENT.CliffLookAheadMul = 2 -- how many stopping distances ahead we look for cliffs, past 1 so we slow before we're already braking at the edge

-- are we heading off a cliff? looks CliffLookAheadMul stopping distances ahead, plus our own width
-- stopping distance is from the speed we want, not the speed we're going
-- or slowing down shrinks the look ahead, the cliff drops out of it, and we speed back up
local function cliffAhead( self, myTbl, desiredSpeed )
    local cur = CurTime()
    if ( myTbl.term_NextCliffCheck or 0 ) > cur then return myTbl.term_CliffAhead end
    myTbl.term_NextCliffCheck = cur + ( myTbl.IsFodder and fodderCliffCheckInterval or cliffCheckInterval )

    local velocity = myTbl.loco:GetVelocity()
    velocity.z = 0
    local speed = velocity:Length()

    local cliff = false
    if speed > 10 then
        local maxs = entMeta.OBBMaxs( self )
        local stoppingDistance = desiredSpeed * desiredSpeed / ( 2 * math.max( myTbl.DecelerationSpeed, 1 ) )
        local lookAhead = stoppingDistance * myTbl.CliffLookAheadMul + maxs.x * 2
        local ahead = entMeta.GetPos( self ) + velocity * ( lookAhead / speed )
        cliff = myTbl.IsAboutToRunOffCliff( self, myTbl, ahead )

    end
    myTbl.term_CliffAhead = cliff
    return cliff

end

function ENT:SetupSpeed( myTbl )
    local speed = 0

    if myTbl.IsCrouching( self ) then
        speed = myTbl.ShouldWalk( self, myTbl ) and math.min( myTbl.WalkSpeed, myTbl.CrouchSpeed ) or myTbl.CrouchSpeed
    else
        local running = myTbl.ShouldRun( self, myTbl )
        local walking = not running and myTbl.ShouldWalk( self, myTbl )

        if running then
            speed = myTbl.RunSpeed

        elseif walking then
            speed = myTbl.WalkSpeed

        else
            speed = myTbl.MoveSpeed

        end

        -- walk when we're about to run off a cliff, so we stop at the edge instead of sliding off it
        if not walking and ( not myTbl.IsFodder or myTbl.HasBrains ) and not myTbl.IsControlledByPlayer( self, myTbl ) and cliffAhead( self, myTbl, speed ) then
            speed = myTbl.WalkSpeed

        end
    end

    speed = myTbl.RunTask( self, "ModifyMovementSpeed", speed ) or speed

    -- held by a trap, every way of walking goes through this speed
    -- jumps and air steering set velocity themselves, so they check terminatorStucker too
    if IsValid( myTbl.terminatorStucker ) then
        speed = 0

    end

    local loco = myTbl.loco
    loco:SetDesiredSpeed( speed )
    myTbl.m_Speed = speed

    -- read live like the speeds above, so changing the fields mid life works
    local accel = myTbl.AccelerationSpeed
    if accel ~= myTbl.m_AppliedAccel then
        myTbl.m_AppliedAccel = accel
        loco:SetAcceleration( accel )

    end
    local decel = myTbl.DecelerationSpeed
    if decel ~= myTbl.m_AppliedDecel then
        myTbl.m_AppliedDecel = decel
        loco:SetDeceleration( decel )

    end
end

--[[------------------------------------
    Name: NEXTBOT:ShouldRun
    Desc: Decides should bot run or not.
    Arg1: 
    Ret1: bool | Should run or not
--]]------------------------------------
function ENT:ShouldRun( myTbl )
    if myTbl.IsControlledByPlayer( self, myTbl ) then
        if self:ControlPlayerKeyDown(IN_SPEED) then
            return true

        end

        return false
    else
        return myTbl.RunTask( self, "ShouldRun" ) or false

    end
end

--[[------------------------------------
    Name: NEXTBOT:ShouldWalk
    Desc: Decides should bot walk or not.
    Arg1: 
    Ret1: bool | Should walk or not
--]]------------------------------------
function ENT:ShouldWalk( myTbl )
    if myTbl.IsControlledByPlayer( self, myTbl ) then
        if self:ControlPlayerKeyDown(IN_WALK) then
            return true

        end

        return false
    else
        return myTbl.RunTask( self, "ShouldWalk" ) or false

    end
end

local defaultHeight = 72
local defaultViewOffsetNudge = 8
local defaultCrouchHeight = 43
local defaultCrouchViewOffsetNudge = 11
local defaultDriveViewOffset = Vector( -70, 10, 5 ) -- camera offset when driving bot

function ENT:InitializeCollisionBounds( mdlScale )
    mdlScale = mdlScale or self:GetModelScale()

    if mdlScale ~= 1 then
        local normalCollisions = self.CollisionBounds
        local mins = normalCollisions[1]
        local maxs = normalCollisions[2]
        self.CollisionBounds = { Vector( mins.x, mins.y, mins.z ) * mdlScale, Vector( maxs.x, maxs.y, maxs.z ) * mdlScale } -- i love vectors!

    end

    -- Bot's collision bounds when crouching, min max
    if not self.CrouchCollisionBounds then
        local normalCollisions = self.CollisionBounds
        local mins = normalCollisions[1]
        local maxs = normalCollisions[2]
        self.CrouchCollisionBounds = { Vector( mins.x, mins.y, mins.z ), Vector( maxs.x, maxs.y, maxs.z ) } -- i loveeee vectors!!!
        self.CrouchCollisionBounds[2].z = self.CrouchCollisionBounds[2].z * 0.59 -- dont make this too smal, it breaks headshots!

    elseif mdlScale ~= 1 then
        local normalCollisions = self.CrouchCollisionBounds
        local mins = normalCollisions[1]
        local maxs = normalCollisions[2]
        self.CrouchCollisionBounds = { Vector( mins.x, mins.y, mins.z ) * mdlScale, Vector( maxs.x, maxs.y, maxs.z ) * mdlScale } -- i LOVE VECTORS!!!!!

    end

    -- proper view offsets for GetShootPos
    -- CollisionBounds are already scaled above, scaling again is intentional, every scaled bot's bounds are tuned around it
    local maxsZ = self.CollisionBounds[2].z * mdlScale
    local viewOffsetFromMaxs = ( maxsZ / defaultHeight ) * ( defaultViewOffsetNudge / mdlScale )
    local viewOffset = math.Round( maxsZ + -viewOffsetFromMaxs )
    self:SetViewOffset( Vector( 0, 0, viewOffset ) )

    local maxsZCrouch = self.CrouchCollisionBounds[2].z * mdlScale
    local crouchViewOffsetFromMaxs = ( maxsZCrouch / defaultCrouchHeight ) * ( defaultCrouchViewOffsetNudge / mdlScale )
    local crouchViewOffset = math.Round( maxsZCrouch + -crouchViewOffsetFromMaxs )
    self:SetCrouchViewOffset( Vector( 0, 0, crouchViewOffset ) )

    local sizeScale = ( maxsZ + -self.CollisionBounds[1].z ) / defaultHeight
    self:SetControlCameraOffset( defaultDriveViewOffset * sizeScale )

    -- wont make paths thru an area if its thinner than this
    local minWidth = math.floor( self.MinPathingAreaWidth or self.CrouchCollisionBounds[2].x * mdlScale * 0.5 )
    self.MinPathingAreaWidth = minWidth

end

--[[------------------------------------
    Name: NEXTBOT:SetupCollisionBounds
    Desc: (INTERNAL) Sets collision bounds сonsidering crouch status. Also recreating physics object using new bounds
    Arg1: 
    Ret1: 
--]]------------------------------------

function ENT:SetupCollisionBounds( myTbl )
    myTbl = myTbl or entMeta.GetTable( self )
    local data = myTbl.GetCrouching( self ) and myTbl.CrouchCollisionBounds or myTbl.CollisionBounds

    entMeta.SetCollisionBounds( self, data[1], data[2] )

    local modelScale = entMeta.GetModelScale( self )

    local minModelBounds, maxModelBounds = entMeta.GetModelBounds( self )
    minModelBounds:SetUnpacked( minModelBounds.x * modelScale, minModelBounds.y * modelScale, minModelBounds.z * modelScale )
    maxModelBounds:SetUnpacked( maxModelBounds.x * modelScale, maxModelBounds.y * modelScale, maxModelBounds.z * modelScale )
    entMeta.SetSurroundingBounds( self, minModelBounds, maxModelBounds )

    if entMeta.PhysicsInitShadow( self, false, false ) then
        local mass = myTbl.MyPhysicsMass

        entMeta.GetPhysicsObject( self ):SetMass( mass )

    end
end
