terminator_Extras = terminator_Extras or {}

-- bump-roomba steering for path_track fliers, npc_helicopter, npc_combinegunship, npc_combinedropship
-- every think, fan out hull traces around where we want to go, score where they land, point the track at the best
-- start at navigator.Attach, once, then each think UpdateVelocity, then Steer, they're at the bottom

-- kept across autorefresh, the sky corridor and the wander add their functions to this
local navigator = terminator_Extras.bigFliersNavigator or {}
terminator_Extras.bigFliersNavigator = navigator

local function isDebugging( navData )
    local debugConVar = navData.cfg.debugConVar
    return debugConVar and debugConVar:GetBool()

end

--[[------------------------------------
    Trigger pushes
    a flier that crosses one gets flung, the steering and the sky corridors keep clear of them
--------------------------------------]]

local cachedTriggerPushes = {}
local triggerPushCacheTime = 0

function navigator.RayHitsTriggerPush( origin, offset )
    local cur = CurTime()
    if triggerPushCacheTime < cur then
        cachedTriggerPushes = ents.FindByClass( "trigger_push" )
        triggerPushCacheTime = cur + 25

    end
    if #cachedTriggerPushes == 0 then return false end

    for _, push in ipairs( cachedTriggerPushes ) do
        if not IsValid( push ) then
            triggerPushCacheTime = 0
            continue

        end
        if util.IntersectRayWithOBB( origin, offset, push:GetPos(), push:GetAngles(), push:OBBMins(), push:OBBMaxs() ) then
            return true

        end
    end

    return false

end

local rayHitsTriggerPush = navigator.RayHitsTriggerPush

--[[------------------------------------
    Invisible walls and ceilings
--------------------------------------]]

-- what stops an engine flier, playerclip doesn't, npc clip does
local flierMask = MASK_NPCSOLID_BRUSHONLY
navigator.FlierMask = flierMask

-- no grate or npc clip, toolsinvisible is grate, gm_bridge_conflict's walled in with it
local seenSolidMask = bit.bor( CONTENTS_SOLID, CONTENTS_MOVEABLE, CONTENTS_WINDOW )

-- some maps are walled in with invisible brushes, short of the sky, the near side's as far out as a flier can enter
-- whether a trace that stopped at hitPos would reach the sky, if not for a wall like that, stoppedData's what it was traced with
-- it keeps the same hull, any smaller and it slips past the building that stopped the trace, and a flier enters mid city
local vecZero = Vector( 0, 0, 0 )
local function skyPastInvisibleWall( stoppedData, hitPos )
    return util.TraceHull( {
        start = hitPos,
        endpos = stoppedData.endpos,
        mask = seenSolidMask,
        mins = stoppedData.mins or vecZero,
        maxs = stoppedData.maxs or vecZero,
        filter = stoppedData.filter,

    } ).HitSky

end
navigator.SkyPastInvisibleWall = skyPastInvisibleWall

local skyHigh = Vector( 0, 0, 40000 )

--[[---
    navigator.CeilingOver
    @desc How high a flier can get over pos, the sky, or an invisible ceiling under it.
    @param pos Vector
    @return number or nil, its z, nil under a real roof, a flier comes in over that
---]]
function navigator.CeilingOver( pos )
    local upData = {
        start = pos,
        endpos = pos + skyHigh,
        mask = flierMask,

    }
    local result = util.TraceLine( upData )
    if result.StartSolid or not result.Hit then return end
    if result.HitSky or skyPastInvisibleWall( upData, result.HitPos ) then return result.HitPos.z end

end

-- a flier's steering hull is up to 260 up and down, any nearer the ceiling and it reads as stuck
local ceilingGap = 300
navigator.CeilingGap = ceilingGap

local aHairUp = Vector( 0, 0, 1 )

--[[---
    navigator.WaterOver
    @desc How high the water over some ground is. The floor traces go straight through water, they find the bottom.
    @param groundPos Vector
    @return number or nil, its z, nil when it's dry
---]]
function navigator.WaterOver( groundPos )
    if bit.band( util.PointContents( groundPos + aHairUp ), MASK_WATER ) == 0 then return end

    -- from the first roof over it, or a river over a tunnel would count
    local roofTr = util.TraceLine( {
        start = groundPos + aHairUp,
        endpos = groundPos + skyHigh,
        mask = MASK_SOLID_BRUSHONLY,

    } )
    local waterTr = util.TraceLine( {
        start = roofTr.HitPos,
        endpos = groundPos,
        mask = MASK_WATER,

    } )
    if waterTr.StartSolid or not waterTr.Hit then return end
    return waterTr.HitPos.z

end

--[[---
    navigator.AboveTheFloor
    @desc height above the floor or water under pos, where a flier cruises or wanders, lower if the sky or an invisible ceiling's in the way.
        No floor in reach, off the map or over a pit, and it keeps pos's own height.
    @param pos Vector
    @param height number
    @return Vector, a new one
---]]
function navigator.AboveTheFloor( pos, height )
    local floorTr = terminator_Extras.getFloorTr( pos )
    if not floorTr.Hit or floorTr.StartSolid then return Vector( pos ) end

    local floorZ = navigator.WaterOver( floorTr.HitPos ) or floorTr.HitPos.z
    local z = floorZ + height
    local ceilingZ = navigator.CeilingOver( floorTr.HitPos + floorTr.HitNormal )
    -- too low for the gap, halfway up's the most room there is
    if ceilingZ then z = math.min( z, math.max( ceilingZ - ceilingGap, ( floorZ + ceilingZ ) / 2 ) ) end
    return Vector( pos.x, pos.y, z )

end

--[[------------------------------------
    The track
    the engine flies at a path_track, moving it is how it steers
--------------------------------------]]

-- each track gets its own name, SetTrack takes the first entity with it, FindEntityByName from the head of the list
-- sharing one, that's the old track, still there till it's removed, the flier followed it and was left with nothing
local function pointTrackAt( ent, navData, pos )
    SafeRemoveEntityDelayed( navData.track, 0.1 )

    navData.trackCount = navData.trackCount + 1
    local name = navData.trackPrefix .. navData.trackCount
    local newTrack = ents.Create( "path_track" )
    newTrack:SetPos( pos )
    newTrack:SetKeyValue( "targetname", name )
    navData.track = newTrack
    navData.trackName = name

    ent:Fire( "SetTrack", name )

end

local function teleportTo( ent, navData, pos )
    ent:SetPos( pos )
    navData.lastPos = pos

end

--[[------------------------------------
    Getting unstuck
    teleports, for when steering has failed, the hard unstuck is the last resort
--------------------------------------]]

local hardUnstuckMinAreaSize = 250
local hardUnstuckHeight = Vector( 0, 0, 250 )
-- the sky trace starts this far off the floor
local skyCheckOffset = Vector( 0, 0, 25 )

local function isUnderSky( center )
    return terminator_Extras.getSkyTr( center + skyCheckOffset ).HitSky

end

local function isBig( area )
    return math.min( area:GetSizeX(), area:GetSizeY() ) >= hardUnstuckMinAreaSize

end

-- nowhere players have been will do, so the nearest big area under the sky, then the nearest big area, then the nearest area
-- every area on the map, a lagspike, it's the last resort
local function nearestOnTheMap( myPos )
    local nearest
    local nearestDist = math.huge
    local nearestBig
    local nearestBigDist = math.huge
    local nearestBigUnderSky
    local nearestBigUnderSkyDist = math.huge

    for _, area in ipairs( navmesh.GetAllNavAreas() ) do
        local center = area:GetCenter()
        local distSqr = myPos:DistToSqr( center )
        if distSqr < nearestDist then
            nearest = area
            nearestDist = distSqr

        end

        if not isBig( area ) then continue end
        if distSqr < nearestBigDist then
            nearestBig = area
            nearestBigDist = distSqr

        end

        if distSqr >= nearestBigUnderSkyDist then continue end
        if not isUnderSky( center ) then continue end
        nearestBigUnderSky = area
        nearestBigUnderSkyDist = distSqr

    end
    return nearestBigUnderSky or nearestBig or nearest

end

-- the last resort, it always finds somewhere if the map has a navmesh, whatever it costs, people are waiting on this flier
-- above the nearest big area under the sky that players have been on, one we can see if there's one
-- players walked there, so it's somewhere in the map, not a cut off island
-- skipLos, for when nothing's visible from myPos, like from the void
local function findHardUnstuckPos( myPos, skipLos )
    local nearestUnderSky
    local seenArea = terminator_Extras.PopularAreas.FindNearest( myPos, math.huge, function( area, center, smallestSide )
        if smallestSide < hardUnstuckMinAreaSize then return false end
        if not isUnderSky( center ) then return false end

        nearestUnderSky = nearestUnderSky or area
        if skipLos then return true end
        return terminator_Extras.PosCanSee( myPos, center + hardUnstuckHeight )

    end )

    local area = seenArea or nearestUnderSky or nearestOnTheMap( myPos )
    if not IsValid( area ) then return end -- no navmesh
    return area:GetCenter() + hardUnstuckHeight

end

-- in the void, something's gone wrong, hard unstuck right away
-- returns true if it teleported us
local function escapeTheVoid( ent, navData )
    if util.IsInWorld( ent:WorldSpaceCenter() ) then return false end

    local escapePos = findHardUnstuckPos( ent:WorldSpaceCenter(), true )
    if not escapePos then return false end

    teleportTo( ent, navData, escapePos )
    navData.lastBestPos = nil
    navData.lastBestPenalty = nil

    if isDebugging( navData ) then
        permaPrint( "bigfliers escaped the void" )

    end
    return true

end

--[[------------------------------------
    Speed
    fast where the way ahead is clear, slow near walls, slowing down well before the goal
--------------------------------------]]

-- top speed for how far it's got left, cfg.brakeRate a unit, so it brakes from speedLimit / brakeRate out
local function brakedSpeed( cfg, dist, leastSpeed )
    return math.Clamp( dist * cfg.brakeRate, leastSpeed, cfg.speedLimit )

end

local function manageSpeedLimit( ent, navData, idealMovePos, loveSkybox )
    local speedOverride = navData.speedOverride
    if speedOverride then
        ent:SetSaveValue( "m_flPathMaxSpeed", speedOverride )
        return

    end

    local cfg = navData.cfg
    local obstacleHull = cfg.obstacleHull

    local myPos = ent:GetPos()
    local distToGoal = myPos:Distance( idealMovePos )

    local newSpeed = brakedSpeed( cfg, distToGoal, cfg.closeToObstacleSpeedLimit )
    local engineVel = ent:GetVelocity()
    local moveDir = engineVel:GetNormalized()
    local curSpeed = engineVel:Length()

    if curSpeed <= 150 then
        moveDir = ent:GetForward()

    end

    local range = math.min( distToGoal + 500, curSpeed * 4 )

    local blockedTrData = {
        start = myPos,
        endpos = myPos + moveDir * range,
        mask = MASK_SOLID_BRUSHONLY,
        mins = Vector( -obstacleHull, -obstacleHull, -obstacleHull / 4 ),
        maxs = Vector( obstacleHull, obstacleHull, obstacleHull / 4 ),

    }
    local blockedTrResult = util.TraceHull( blockedTrData )

    if loveSkybox and blockedTrResult.HitSky then
        newSpeed = cfg.speedLimit

    elseif blockedTrResult.Hit then
        newSpeed = cfg.closeToObstacleSpeedLimit

    end

    if isDebugging( navData ) then
        debugoverlay.SweptBox(
            blockedTrData.start,
            blockedTrResult.HitPos,
            blockedTrData.mins,
            blockedTrData.maxs,
            Angle( 0, 0, 0 ),
            1,
            Color( 255, 0, 0 )
        )

    end

    ent:SetSaveValue( "m_flPathMaxSpeed", newSpeed )

end

-- MoveTopSpeed is for huge maps with a ton of ground to cover
-- anything smaller, like a courtyard, and it blitzes in way faster than it can stop
local launchMinRoom = 4000

-- far from the goal, with nothing but air between us and it
local function hasRoomToLaunch( ent, navData, goalPos )
    local myPos = ent:GetPos()
    if myPos:Distance( goalPos ) < launchMinRoom then return false end

    local obstacleHull = navData.cfg.obstacleHull
    local launchTrData = {
        start = myPos,
        endpos = goalPos,
        mask = MASK_SOLID_BRUSHONLY,
        mins = Vector( -obstacleHull, -obstacleHull, -obstacleHull / 4 ),
        maxs = Vector( obstacleHull, obstacleHull, obstacleHull / 4 ),

    }
    local launchTrResult = util.TraceHull( launchTrData )

    if isDebugging( navData ) then
        debugoverlay.SweptBox( launchTrData.start, launchTrResult.HitPos, launchTrData.mins, launchTrData.maxs, Angle( 0, 0, 0 ), 5, Color( 255, 150, 0 ) )

    end

    return not launchTrResult.Hit

end

--[[------------------------------------
    Attaching
    what a flier calls, and reads back
--------------------------------------]]

-- cfg:
--   speedLimit                 top speed, when the way ahead is clear
--   brakeRate                  top speed per unit left to the goal, low brakes from further out, so it doesn't overshoot
--   closeToObstacleSpeedLimit  speed near walls, also when the smaller slow hull kicks in
--   tooFarFromGround           above this, steer back down
--   tooCloseToGround           below this, steer back up
--   obstacleHull               half-width of the "is the way ahead blocked" trace
--   wayfindingHull             half-size of the sampling traces
--   slowMovingHull             half-size of the sampling traces when slow, to squeeze through gaps
--   startAtTopSpeed            optional, starts at full speed if there's a ton of open air to the first goal, for fliers arriving from the skybox
--   wanderHeight               above the floor, for WanderPos, see behaviours/sv_wander
--   debugConVar                optional, draws the traces
-- call after Spawn, ent has to take the SetTrack input
function navigator.Attach( ent, cfg, firstGoalPos )
    local navData = {
        cfg = cfg,
        trackPrefix = "terminator_bigfliers_track_" .. ent:GetCreationID() .. "_",
        trackCount = 0,
        measuredVel = Vector( 0, 0, 0 ),
        unstuckDist = 0,
        awayFromIdealTime = 0,
    }
    ent.term_BigFliersNav = navData

    -- hard unstuck and the wander head where players have been
    terminator_Extras.PopularAreas.Want( ent )

    ent:CallOnRemove( "terminator_bigfliers_removetrack", function()
        SafeRemoveEntity( navData.track )

    end )

    pointTrackAt( ent, navData, firstGoalPos )
    manageSpeedLimit( ent, navData, firstGoalPos )

    if cfg.startAtTopSpeed and hasRoomToLaunch( ent, navData, firstGoalPos ) then
        ent:Fire( "MoveTopSpeed", 1, 0.1 )

    end
end

-- call once per think, before Steer
-- measured from position, not GetVelocity
function navigator.UpdateVelocity( ent )
    local navData = ent.term_BigFliersNav
    local myPos = ent:GetPos()
    local now = CurTime()

    local sinceLastUpdate = math.max( now - ( navData.lastUpdate or now ), engine.TickInterval() )
    -- the first measure has nothing to measure from, its 0 isn't standing still, see Steer's unstick
    navData.velocityMeasured = navData.lastPos ~= nil
    local oldPos = navData.lastPos or myPos

    navData.measuredVel = ( myPos - oldPos ) / sinceLastUpdate
    navData.lastUpdate = now
    navData.lastPos = myPos

    return navData.measuredVel

end

--[[---
    navigator.PointTrackAt
    @desc Points its track straight at pos, no steering round anything, for a flier the engine's holding over a spot, eg the dropship's Hover.
    @param ent Entity
    @param pos Vector
    @return string, the track's name, for inputs that want one, eg the dropship's FlyToPathTrack
---]]
function navigator.PointTrackAt( ent, pos )
    local navData = ent.term_BigFliersNav
    pointTrackAt( ent, navData, pos )
    return navData.trackName

end

--[[---
    navigator.FlyStraightAt
    @desc Flies straight at pos, braking to arrive, for a way the flier's already checked is clear, eg the dropship's swoop.
        No steering round anything, and the track's only moved when pos does.
    @param ent Entity
    @param pos Vector
    @param leastSpeed number, it never brakes slower than this
---]]
function navigator.FlyStraightAt( ent, pos, leastSpeed )
    local navData = ent.term_BigFliersNav
    local track = navData.track
    if not IsValid( track ) or track:GetPos() ~= pos then pointTrackAt( ent, navData, pos ) end
    ent:SetSaveValue( "m_flPathMaxSpeed", brakedSpeed( navData.cfg, ent:GetPos():Distance( pos ), leastSpeed ) )

end

-- flat out at this speed, walls or not, nil goes back to the cfg's limits
function navigator.SetSpeedOverride( ent, speed )
    ent.term_BigFliersNav.speedOverride = speed

end

-- grows while we're stuck, shrinks back to 0 once we're moving
function navigator.GetUnstuckDist( ent )
    return ent.term_BigFliersNav.unstuckDist

end

--[[------------------------------------
    Steering
    fan traces out, score where they land, point the track at the best
--------------------------------------]]

-- heading away from the ideal pos for this many seconds ( net ) means we're not getting there
local awayFromIdealGiveUpTime = 10
-- a flier steers slower than it thinks, so the stuck clocks run on time between steers
-- longer than this and it was off doing something else, not stuck
local mostBetweenSteers = 1.5

-- can't find anywhere to go, or not moving at all
-- somewhere next to it if there's room, then by how stuck it is, a nudge, damage from the wall it's grinding, or smashing what's in the way
-- the longer it's stuck, the further the nudge, until it's a hard unstuck
-- returns where to head, nil if nowhere
local function unstick( ent, navData, loveSkybox )
    local myPos = ent:GetPos()
    local curSpeed = navData.measuredVel:Length()
    local debugging = isDebugging( navData )
    local bestPos

    -- is there somewhere next to us we can go to?
    for _ = 1, 25 do
        local dir = VectorRand()
        local offfsettedPos1 = myPos + dir * 200
        if not util.IsInWorld( offfsettedPos1 ) then continue end
        local offfsettedPos2 = myPos + dir * 400
        if not util.IsInWorld( offfsettedPos2 ) then continue end

        bestPos = offfsettedPos2

        navData.lastBestPos = nil
        navData.lastBestPenalty = nil
        break

    end

    -- are we smashing into a wall?
    local collideTrStruc = {
        start = myPos,
        endpos = myPos + VectorRand() * 10,
        mask = MASK_SOLID_BRUSHONLY,
        mins = ent:OBBMins() * 1.1,
        maxs = ent:OBBMaxs() * 1.1,

    }
    local collisionCheckTrace = util.TraceHull( collideTrStruc )
    -- dont explode if we're crashing into what we want to hit
    local goodHit = collisionCheckTrace.HitSky and loveSkybox

    local colliding = collisionCheckTrace.Hit and not goodHit
    local unstuckEscapePos
    local seeSoft
    if bestPos then
        -- 1.15x per second stuck
        local tpDist = navData.unstuckDist
        tpDist = math.max( 25, tpDist * 1.15 ^ navData.sinceLastSteer )
        navData.unstuckDist = tpDist
        -- a nudge, further the longer it's stuck, then the hard unstuck, a nudge again only without a navmesh
        if tpDist >= 200 then
            unstuckEscapePos = findHardUnstuckPos( myPos )

        end
        if not unstuckEscapePos then
            local softUnstuckOffset = terminator_Extras.dirToPos( myPos, bestPos ) * tpDist
            unstuckEscapePos = myPos + softUnstuckOffset

        end

        seeSoft = terminator_Extras.PosCanSee( myPos, unstuckEscapePos )

    end

    -- we're smashing into a wall!!!
    -- 1,
    -- not a wall here, just bumping something
    -- ideally a nudge out, but stuck long enough, it's the hard unstuck, anywhere beats people waiting on a flier that never comes
    if colliding and curSpeed < 250 and seeSoft then
        teleportTo( ent, navData, unstuckEscapePos )
        if debugging then
            permaPrint( "bigfliers unstuck 1" )
            debugoverlay.SweptBox(
                collideTrStruc.start,
                collideTrStruc.endpos,
                collideTrStruc.mins,
                collideTrStruc.maxs,
                Angle( 0, 0, 0 ),
                10,
                Color( 0, 255, 0 )

            )
        end
    -- 2,
    -- too fast or too stuck? taking damage time
    elseif colliding then
        local damageInfo = DamageInfo()
        damageInfo:SetDamage( 100 )
        damageInfo:SetDamageType( DMG_BLAST )
        damageInfo:SetAttacker( ent )
        damageInfo:SetInflictor( ent )
        damageInfo:SetDamagePosition( collisionCheckTrace.HitPos )
        ent:TakeDamageInfo( damageInfo )
        if debugging then
            permaPrint( "bigfliers unstuck 2" )
            debugoverlay.SweptBox(
                collideTrStruc.start,
                collideTrStruc.endpos,
                collideTrStruc.mins,
                collideTrStruc.maxs,
                Angle( 0, 0, 0 ),
                10,
                Color( 255, 0, 0 )

            )
        end

    -- 3,
    -- stuck on something but not colliding, probably a npc or small prop
    elseif not colliding and curSpeed <= 5 then

        if debugging then
            permaPrint( "bigfliers unstuck 3 ", navData.unstuckDist )
            debugoverlay.SweptBox(
                collideTrStruc.start,
                collideTrStruc.endpos,
                collideTrStruc.mins,
                collideTrStruc.maxs,
                Angle( 0, 0, 0 ),
                10,
                Color( 255, 255, 0 )

            )
        end

        local excluded = { [ent] = true }
        for _, child in ipairs( ent:GetChildren() ) do
            excluded[child] = true

        end
        local nearbyEnts = ents.FindAlongRay( collideTrStruc.start, collideTrStruc.endpos, ent:OBBMins() * 1.1, ent:OBBMaxs() * 1.1 )
        local smashEntity
        for _, nearbyEnt in ipairs( nearbyEnts ) do
            if excluded[nearbyEnt] then continue end
            if nearbyEnt:IsPlayer() then continue end
            smashEntity = nearbyEnt
            break

        end
        if IsValid( smashEntity ) then
            local damageInfo = DamageInfo()
            damageInfo:SetDamage( 5 )
            damageInfo:SetDamageType( DMG_CRUSH )
            damageInfo:SetAttacker( ent )
            damageInfo:SetInflictor( ent )
            damageInfo:SetDamagePosition( smashEntity:GetPos() )
            smashEntity:TakeDamageInfo( damageInfo )

        end

        if seeSoft then
            teleportTo( ent, navData, unstuckEscapePos )

        end
    end

    return bestPos

end

-- moves us towards idealMovePos, around whatever's in the way
-- loveSkybox, flying into the skybox is the goal, not an obstacle
-- returns true when we've spent too long heading away from idealMovePos, it's probably unreachable
function navigator.Steer( ent, idealMovePos, loveSkybox )
    local navData = ent.term_BigFliersNav
    local cfg = navData.cfg
    local debugging = isDebugging( navData )

    if escapeTheVoid( ent, navData ) then return false end

    local now = CurTime()
    navData.sinceLastSteer = math.min( now - ( navData.lastSteer or now ), mostBetweenSteers )
    navData.lastSteer = now

    local myPos = ent:GetPos()
    local ourVel = navData.measuredVel

    if debugging then
        debugoverlay.Sphere( idealMovePos, 25, 1, Color( 0, 255, 255 ), true )
        debugoverlay.Line( myPos, idealMovePos, 1, Color( 0, 255, 255 ), true )

    end

    local curSpeed = ourVel:Length()
    local distToIdeal = myPos:Distance( idealMovePos )
    local distance = math.min( curSpeed * 8, cfg.speedLimit * 2, distToIdeal * 1.5 )
    local moveDir = ourVel:GetNormalized()
    local dirToIdeal = ( idealMovePos - myPos ):GetNormalized()
    local trCheckDir = ( moveDir * 0.5 ) + ( dirToIdeal * 0.5 )

    local hull = cfg.wayfindingHull
    if curSpeed <= cfg.closeToObstacleSpeedLimit then
        hull = cfg.slowMovingHull

    end

    local traceDataMove = {
        start = myPos,
        endpos = nil,
        mask = MASK_NPCSOLID_BRUSHONLY,
        mins = Vector( -hull, -hull, -hull ),
        maxs = Vector( hull, hull, hull ),

    }
    local function getPenaltyForPos( pos, traceResult, rayCheck )
        local penalty = pos:Distance( idealMovePos )

        local floorTr = terminator_Extras.getFloorTr( pos )
        local floorDist = floorTr.HitPos:Distance( pos )
        if rayHitsTriggerPush( myPos, rayCheck ) then
            penalty = penalty * 10

        end

        if floorDist > cfg.tooFarFromGround then
            penalty = penalty + floorDist * 0.25 -- the higher this is? the worse the penalty

        elseif floorDist < cfg.tooCloseToGround then
            penalty = penalty * 1.5

        end
        if loveSkybox and traceResult.HitSky then
            penalty = penalty * 0.9

        elseif traceResult.Hit then
            penalty = penalty * 4

        end
        -- if bitflag contains water, avoid at all costs
        if bit.band( util.PointContents( pos ), CONTENTS_WATER ) ~= 0 then
            penalty = penalty * 1000

        end
        return penalty

    end

    local count = 30
    -- the best of the fan, lowest penalty
    local fanBestPos
    local fanBestPenalty = math.huge
    local function consider( penalty, pos )
        if penalty >= fanBestPenalty then return end
        fanBestPenalty = penalty
        fanBestPos = pos

    end

    local lastBest = navData.lastBestPos
    if lastBest then
        traceDataMove.endpos = lastBest
        local lastBestResult = util.TraceHull( traceDataMove )
        if not lastBestResult.StartSolid then
            local penalty = getPenaltyForPos( lastBestResult.HitPos, lastBestResult, lastBest - myPos )
            if navData.lastBestPenalty then
                penalty = math.max( penalty, navData.lastBestPenalty )

            end
            consider( penalty * 1.15, lastBestResult.HitPos )

        end
    end
    local oneWasClear

    -- straight at the goal, the fan's short and scattered until we're up to speed, so it'd never line up with it on its own
    traceDataMove.endpos = idealMovePos
    local goalResult = util.TraceHull( traceDataMove )
    if not goalResult.StartSolid then
        oneWasClear = true
        local penalty = getPenaltyForPos( goalResult.HitPos, goalResult, idealMovePos - myPos )
        consider( penalty, goalResult.HitPos )

        if debugging then
            debugoverlay.Line( myPos, goalResult.HitPos, 0.5, Color( 255, 0, 255 ), true )

        end
    end

    for i = 1, count do
        local currDist = distance
        if i > 2 then
            currDist = currDist * math.Rand( 0.75, 1.25 )

        else
            currDist = currDist * 1.25

        end

        -- bigger angle checks the further into the loop we are
        local integral = i / count

        -- if we're going slow, way less velocity bias
        if i > 2 and curSpeed < 500 then
            integral = 2

        end
        local offset = VectorRand()
        offset:Mul( integral )

        local offsetedDir = trCheckDir + offset
        offsetedDir:Normalize()

        traceDataMove.endpos = myPos + offsetedDir * currDist
        local traceResult = util.TraceHull( traceDataMove )

        -- dont add this if it's starting in a wall
        if traceResult.StartSolid then continue end
        oneWasClear = true

        local penalty = getPenaltyForPos( traceResult.HitPos, traceResult, offsetedDir * currDist )

        if debugging then
            debugoverlay.Line( myPos, traceResult.HitPos, 0.5, Color( 255, 0, 0 ), true )

        end

        consider( penalty, traceResult.HitPos )

    end

    local bestPos = nil

    if not oneWasClear and ent:VisibleVec( idealMovePos ) and distToIdeal < 500 then
        bestPos = idealMovePos
        navData.lastBestPos = nil
        navData.lastBestPenalty = nil

    -- cant find somewhere to goto or we are literally not moving
    -- not yet measured, it read as stuck the moment it spawned, and its first track went somewhere random, 400 from where it spawned
    -- the engine took that up ~2 seconds later, and the flier turned round to fly back to it
    elseif not oneWasClear or curSpeed <= 1 and navData.velocityMeasured then
        bestPos = unstick( ent, navData, loveSkybox )

    -- not stuck, find best result
    else
        bestPos = fanBestPos
        navData.lastBestPos = fanBestPos
        navData.lastBestPenalty = fanBestPenalty

        if curSpeed > 50 then
            navData.unstuckDist = 0

        end
    end

    local lostProgress = false

    -- bestPos is sometimes nil
    if bestPos then
        pointTrackAt( ent, navData, bestPos )

        if debugging then
            debugoverlay.Line( myPos, bestPos, 1, Color( 0, 255, 0 ), true )

        end

        local dirToBestPos = terminator_Extras.dirToPos( myPos, bestPos )

        -- TODO: heading away from the goal is all it checks, dead corners still trap it, steering round them takes air A*
        if dirToBestPos:Dot( dirToIdeal ) < 0 then
            navData.awayFromIdealTime = navData.awayFromIdealTime + navData.sinceLastSteer

        else
            navData.awayFromIdealTime = math.max( 0, navData.awayFromIdealTime - navData.sinceLastSteer )

        end

        if navData.awayFromIdealTime >= awayFromIdealGiveUpTime then
            navData.awayFromIdealTime = 0
            lostProgress = true

        end
    end

    manageSpeedLimit( ent, navData, idealMovePos, loveSkybox )

    return lostProgress

end
