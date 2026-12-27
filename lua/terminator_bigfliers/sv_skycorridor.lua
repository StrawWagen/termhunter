local navigator = terminator_Extras.bigFliersNavigator
local rayHitsTriggerPush = navigator.RayHitsTriggerPush

-- finds a hull-sized corridor from a point out to the skybox, somewhere a flier can enter the map from
-- one random attempt per Step, each failure loosens the search, so call it every think until it finds one
local SkyCorridorSearch = {}
SkyCorridorSearch.__index = SkyCorridorSearch

local startingTooCloseDist = 2000
local minTooCloseDist = 400 -- step down to this if we dont find any good corridors
local startingDirMaxZ = 0.15
local maxDirMaxZ = 1

-- what stops an engine flier, playerclip doesn't, npc clip does
local flierMask = MASK_NPCSOLID_BRUSHONLY

-- some maps have npc clip all along under the sky, the near side of it's as far out as a flier can enter
-- whether a trace that stopped at hitPos, short of the sky, would reach it through npc clip, the same hull
-- any smaller and it slips past the building that stopped the trace, and a flier enters mid city
local function clipUnderSky( hitPos, endPos, mins, maxs )
    return util.TraceHull( {
        start = hitPos,
        endpos = endPos,
        mask = MASK_SOLID_BRUSHONLY,
        mins = mins,
        maxs = maxs,

    } ).HitSky

end

-- if EVERY direction is trigger pushed, just go ahead and ignore them
local triggerPushHitsBeforeIgnoring = 25

-- searching toward a way, degrees either side of it, wider every attempt, till it searches all round
local startingTowardSpread = 30
local towardSpreadGrowth = 15

-- cfg:
--   corridorHull  half-width of the widest corridor we look for
--   minHull       half-width of the narrowest, also the corridor's half-height
--   debugConVar   optional, draws the traces
--   liftHeight    how high a flier spawned on the ground rises before it searches, for navigator.SkyEntry
function navigator.NewSkyCorridorSearch( cfg )
    local search = setmetatable( { cfg = cfg }, SkyCorridorSearch )
    search:Reset()

    return search

end

-- forgets how loose the search got, keeps FallbackPos
function SkyCorridorSearch:Reset()
    self.tooCloseDist = startingTooCloseDist
    self.dirMaxZ = startingDirMaxZ
    self.startingOffset = 0 -- from fromPos to the start of the trace, in the trace's dir
    self.triggerPushHits = 0
    self.towardSpread = startingTowardSpread

end

-- the furthest in-world spot any attempt got to the sky, or to npc clip under it, even ones rejected as too close
function SkyCorridorSearch:GetFallbackPos()
    return self.fallbackPos

end

-- returns the spot to enter the map at, and the spot the corridor starts from, or nil if this attempt failed
-- ignoreTooClose, take short corridors too, for when fromPos is known to be in a tight space
-- towardDir, optional, it searches that way first, wider each attempt, see startingTowardSpread
function SkyCorridorSearch:Step( fromPos, ignoreTooClose, towardDir )
    local cfg = self.cfg
    local corridorHull = cfg.corridorHull
    local minHull = cfg.minHull
    local debugging = cfg.debugConVar and cfg.debugConVar:GetBool()

    local startPos = fromPos

    local nearestWallResult
    local nearestWallDir
    -- check 4 cardinal directions for nearest wall
    for i = 1, 4 do
        local dir = Vector( 0, 0, 0 )
        if i == 1 then
            dir.y = 1

        elseif i == 2 then
            dir.y = -1

        elseif i == 3 then
            dir.x = 1

        else
            dir.x = -1

        end
        local traceData = {
            start = fromPos,
            endpos = fromPos + dir * corridorHull,
            mask = flierMask,

        }
        local traceResult = util.TraceLine( traceData )
        -- if there's a wall here, and we haven't found a wall yet, or this wall is closer
        if traceResult.Hit and ( not nearestWallResult or traceResult.Fraction < nearestWallResult.Fraction ) then
            nearestWallResult = traceResult
            nearestWallDir = dir

        end
    end

    -- if hit, move start position away from the wall
    if nearestWallResult then
        local offsetDist = corridorHull * ( 1 - nearestWallResult.Fraction )
        offsetDist = offsetDist * math.Rand( 1, 1.25 )
        local offset = ( -nearestWallDir ) * offsetDist
        startPos = fromPos + offset

    end

    local randDir
    if nearestWallDir then
        local awayYaw = ( -nearestWallDir ):Angle().y
        local randYaw = awayYaw + math.Rand( -90, 90 )
        randDir = Angle( 0, randYaw, 0 ):Forward()

    else
        randDir = VectorRand()
        randDir.z = 0
        randDir:Normalize()

    end
    if towardDir then
        local spread = self.towardSpread
        self.towardSpread = math.min( spread + towardSpreadGrowth, 180 )
        randDir = Angle( 0, towardDir:Angle().y + math.Rand( -spread, spread ), 0 ):Forward()

    end
    randDir.z = math.Rand( -0.05, self.dirMaxZ ) -- nearly level at first, looking further up each time it fails
    randDir:Normalize()

    local offset = randDir * 40000

    local doHitPushCheck = self.triggerPushHits < triggerPushHitsBeforeIgnoring
    if doHitPushCheck and rayHitsTriggerPush( startPos, offset ) then
        self.triggerPushHits = self.triggerPushHits + 1
        if debugging then
            permaPrint( "skycorridor hittriggerpush" )

        end
        return

    end

    local currMins = math.random( -corridorHull, -minHull )
    local currMaxs = math.random( minHull, corridorHull )

    local offsetSize = self.startingOffset + math.random( 25, corridorHull )
    local randOffset = randDir * offsetSize
    local startPosOffsetted = startPos + randOffset
    local spawnPosMins = Vector( currMins, currMins, -minHull / 2 )
    local spawnPosMaxs = Vector( currMaxs, currMaxs, minHull / 2 )

    local corridorData = {
        start = startPosOffsetted,
        endpos = startPos + offset,
        mask = flierMask,
        mins = spawnPosMins,
        maxs = spawnPosMaxs,

    }
    local corridorResult = util.TraceHull( corridorData )
    local hitPos = corridorResult.HitPos
    local hitSky = corridorResult.HitSky

    local underClip = not hitSky and not corridorResult.StartSolid and clipUnderSky( hitPos, corridorData.endpos, spawnPosMins, spawnPosMaxs )

    if debugging then
        local boxColor = Color( 255, 0, 0, 255 )
        if hitSky then
            boxColor = Color( 0, 255, 0, 255 )

        elseif underClip then
            boxColor = Color( 255, 255, 0, 255 )

        end
        debugoverlay.SweptBox( corridorResult.StartPos, hitPos, spawnPosMins, spawnPosMaxs, Angle( 0, 0, 0 ), 10, boxColor )

    end

    if ( hitSky or underClip ) and util.IsInWorld( hitPos ) then
        local oldHitPos = self.fallbackPos
        -- no hit sky fallback yet?
        if not oldHitPos then
            self.fallbackPos = hitPos

        -- there's already a fallback, use the new one if its further
        elseif startPos:DistToSqr( hitPos ) > startPos:DistToSqr( oldHitPos ) then
            self.fallbackPos = hitPos

        end
    end

    local tooClose = hitPos:Distance( startPos ) < self.tooCloseDist
    tooClose = tooClose and not ignoreTooClose

    if corridorResult.StartSolid then
        self.startingOffset = self.startingOffset + math.random( 0, 100 )

    end

    if corridorResult.StartSolid or tooClose then
        self.tooCloseDist = math.max( self.tooCloseDist - 250, minTooCloseDist )
        self.dirMaxZ = math.Clamp( self.dirMaxZ + 0.05, 0, maxDirMaxZ )
        return

    end

    if not hitSky then
        self.dirMaxZ = math.Clamp( self.dirMaxZ + 0.05, 0, maxDirMaxZ )
        return

    end

    return hitPos, startPos

end

--[[------------------------------------
    Sky entries
    where a flier spawned on the ground enters the map from instead, out by the skybox
--------------------------------------]]

-- what a sky corridor cfg falls back to for these, liftHeight has none
local entryDefaults = {
    liftHullHalfWidth = 150, -- the hull it rises off the ground in
    liftHullHalfHeight = 60,
    entryTries = 25, -- the spawner waits on every try, so not too many
    entryJitter = 1000, -- each try searches from somewhere this close to where it lifted to
}

local function entryCfg( cfg, key )
    local value = cfg[key]
    if value == nil then return entryDefaults[key] end
    return value

end

local liftTrData = {
    mask = MASK_NPCSOLID_BRUSHONLY,
}

--[[---
    navigator.LiftedPos
    @desc Rises from a spot on the ground, up to cfg.liftHeight or the ceiling.
    @param groundPos Vector
    @param cfg table, the sky corridor cfg, liftHeight, and optionally liftHullHalfWidth and liftHullHalfHeight
    @return Vector, where it got to
    @return number, how far it rose, 0 if the ground's too cramped to start
---]]
function navigator.LiftedPos( groundPos, cfg )
    local halfWidth = entryCfg( cfg, "liftHullHalfWidth" )
    local halfHeight = entryCfg( cfg, "liftHullHalfHeight" )
    local start = groundPos + Vector( 0, 0, halfHeight + 20 )

    liftTrData.start = start
    liftTrData.endpos = groundPos + Vector( 0, 0, cfg.liftHeight )
    liftTrData.mins = Vector( -halfWidth, -halfWidth, -halfHeight )
    liftTrData.maxs = Vector( halfWidth, halfWidth, halfHeight )

    local result = util.TraceHull( liftTrData )
    if result.StartSolid then return start, 0 end

    return result.HitPos, result.HitPos.z - groundPos.z

end

local jitterTrData = {
    mask = MASK_NPCSOLID_BRUSHONLY,
}

-- somewhere near pos, without going through a wall to get there
local function jitteredPos( pos, cfg )
    local offset = VectorRand()
    offset.z = 0
    offset:Normalize()
    offset:Mul( math.Rand( 0, entryCfg( cfg, "entryJitter" ) ) )

    local hull = cfg.minHull
    jitterTrData.start = pos
    jitterTrData.endpos = pos + offset
    jitterTrData.mins = Vector( -hull, -hull, -hull / 2 )
    jitterTrData.maxs = Vector( hull, hull, hull / 2 )

    return util.TraceHull( jitterTrData ).HitPos

end

--[[---
    navigator.SkyEntry
    @desc Where a flier enters the map from, out by the skybox, and the spot that way in leads to.
        No way in found, it's the sky straight over groundPos, or under a roof, just risen off it, with no spot to head to.
    @param groundPos Vector
    @param cfg table, the sky corridor cfg, see navigator.NewSkyCorridorSearch and navigator.LiftedPos
        entryTries and entryJitter, optional
    @param towardDir Vector or nil, the way from groundPos it'd rather enter from, it looks there first
    @return Vector, where it enters
    @return Vector or nil, where it heads first
---]]
function navigator.SkyEntry( groundPos, cfg, towardDir )
    local liftedPos = navigator.LiftedPos( groundPos, cfg )
    local search = navigator.NewSkyCorridorSearch( cfg )

    for _ = 1, entryCfg( cfg, "entryTries" ) do
        local entryPos, goalPos = search:Step( jitteredPos( liftedPos, cfg ), nil, towardDir )
        if entryPos then return entryPos, goalPos end

    end

    local fallbackPos = search:GetFallbackPos()
    if fallbackPos then return fallbackPos, liftedPos end

    -- boxed in by tall buildings, straight down from the sky then
    local hull = cfg.minHull
    local overheadData = {
        start = liftedPos,
        endpos = liftedPos + Vector( 0, 0, 40000 ),
        mask = flierMask,
        mins = Vector( -hull, -hull, -hull / 2 ),
        maxs = Vector( hull, hull, hull / 2 ),

    }
    local overheadResult = util.TraceHull( overheadData )
    if overheadResult.HitSky then return overheadResult.HitPos end
    if not overheadResult.StartSolid and clipUnderSky( overheadResult.HitPos, overheadData.endpos, overheadData.mins, overheadData.maxs ) then return overheadResult.HitPos end

    return liftedPos

end

--[[---
    navigator.PlaceAtSkyEntry
    @desc Moves ent to its sky entry, see navigator.SkyEntry, facing the spot it heads to first. Call after Spawn.
        The engine's flier keeps steering for, and facing, wherever it was when it spawned, until its first track lands.
        With an enemy it hasn't seen, it keeps a facing nothing set, and turned to yaw 0 for its first second. This sets both.
    @param ent Entity, an engine flier, npc_combinegunship, npc_combinedropship
    @param groundPos Vector
    @param cfg table, the sky corridor cfg
    @param towardDir Vector or nil, the way from groundPos it'd rather come in from, eg where the spawning player's looking
    @return Vector, where it enters
    @return Vector or nil, where it heads first
---]]
function navigator.PlaceAtSkyEntry( ent, groundPos, cfg, towardDir )
    local entryPos, goalPos = navigator.SkyEntry( groundPos, cfg, towardDir )
    ent:SetPos( entryPos )
    if not goalPos then return entryPos end

    local facing = goalPos - entryPos
    facing.z = 0
    facing:Normalize()
    ent:SetAngles( facing:Angle() )
    ent:SetSaveValue( "m_vecDesiredPosition", goalPos )
    ent:SetSaveValue( "m_vecDesiredFaceDir", facing )
    return entryPos, goalPos

end
