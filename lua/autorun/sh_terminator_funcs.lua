
AddCSLuaFile()

terminator_Extras = terminator_Extras or {}

terminator_Extras.healthDefault = 900 -- shared, for GLEE
terminator_Extras.MDLSCALE_LARGE = 1.2
terminator_Extras.baseCoroutineThresh = 0.01 -- base coroutine thresh, so you can make your bot's thresh 0.1x the default thresh or something
-- dont go under / 20, bots with less barely get to think
-- further than this off the navmesh, a player's on no area, see terminator_Extras.GetPlayerNavArea
-- shared, so the client can tell from a networked distance too
terminator_Extras.OffNavmeshDist = 150

local entMeta = FindMetaTable( "Entity" )
local areaMeta = FindMetaTable( "CNavArea" )
local vecMeta = FindMetaTable( "Vector" )

local IsValid = IsValid
local table_insert = table.insert
local bit_bor = bit.bor
local math_abs = math.abs

function permaPrint( ... ) -- literally only exists so i can ctrl-f " print" to find stray debug prints
    print( ... )

end

function permaPrintTable( ... ) -- ditto
    PrintTable( ... )

end

-- Somewhere on ent's body, for sparks, blood, arcs.
-- Falls back to the center when the model has no hitboxes.
terminator_Extras.GetRandomHitboxPoint = function( ent )
    local setCount = ent:GetHitboxSetCount()
    if not setCount or setCount <= 0 then return ent:WorldSpaceCenter() end

    local set = math.random( 0, setCount - 1 )
    local hitboxCount = ent:GetHitBoxCount( set )
    if not hitboxCount or hitboxCount <= 0 then return ent:WorldSpaceCenter() end

    local bone = ent:GetHitBoxBone( math.random( 0, hitboxCount - 1 ), set )
    return bone and ent:GetBonePosition( bone ) or ent:WorldSpaceCenter()

end

local vecUpOff = Vector( 0, 0, 25 )

-- not localizing trace funcs

local posCanSeeTrData = {}

terminator_Extras.PosCanSee = function( startPos, endPos, mask )
    if not startPos then return end
    if not endPos then return end

    mask = mask or terminator_Extras.LineOfSightMask

    posCanSeeTrData.start = startPos
    posCanSeeTrData.endpos = endPos
    posCanSeeTrData.mask = mask

    local trace = util.TraceLine( posCanSeeTrData )
    return not trace.Hit, trace

end

local posCanSeeHullTrData = {}

terminator_Extras.PosCanSeeHull = function( startPos, endPos, mask, hull )
    if not startPos then return end
    if not endPos then return end

    mask = mask or terminator_Extras.LineOfSightMask

    posCanSeeHullTrData.start = startPos
    posCanSeeHullTrData.endpos = endPos
    posCanSeeHullTrData.mask = mask
    posCanSeeHullTrData.mins = -hull
    posCanSeeHullTrData.maxs = hull

    local trace = util.TraceHull( posCanSeeHullTrData )
    return not trace.Hit, trace

end

local cachedFilters

terminator_Extras.PosCanSeeComplex = function( startPos, endPos, filter, mask )
    if not startPos then return end
    if not endPos then return end

    local filterTbl = filter
    local collisiongroup = nil

    if IsValid( filter ) then
        if not cachedFilters then
            cachedFilters = {}
            timer.Simple( 1, function()
                cachedFilters = nil -- don't stick around

            end )
        end

        filterTbl = cachedFilters[filter]

        if not filterTbl then
            filterTbl = { filter }
            for _, child in ipairs( entMeta.GetChildren( filter ) ) do
                table_insert( filterTbl, child )

            end
            cachedFilters[filter] = filterTbl

        end

        collisiongroup = entMeta.GetCollisionGroup( filter )

    end

    if not mask then
        mask = bit_bor( CONTENTS_SOLID, CONTENTS_HITBOX )

    end

    local traceData = {
        filter = filterTbl,
        start = startPos,
        endpos = endPos,
        mask = mask,
        collisiongroup = collisiongroup,
    }
    local trace = util.TraceLine( traceData )
    local hitSomething = trace.Hit or trace.StartSolid
    return not hitSomething, trace

end

local nookDirections = {
    Vector( 1, 0, 0 ),
    Vector( -1, 0, 0 ),
    Vector( 0, 1, 0 ),
    Vector( 0, -1, 0 ),
    Vector( 0, 0, 1 ),
    Vector( 0, 0, -1 ),

}

-- returns SMALL numbers in open areas
-- returns BIG numbers in NOOKS, enclosed spaces
-- arg1: pos to test
-- arg2: distance to trace, default 800
-- arg3: optional override directions table
-- ret1: nook score, 6 is fully enclosed(never happens in playable space), 0 is fully open(never happens, the floor counts too)
-- ret2: table of all the traces, key is fraction for easy sorting, so bigger ones went further, smaller ones hit closer
local GetNookScore = function( pos, distance, overrideDirections )
    local directions = overrideDirections or nookDirections
    distance = distance or 800

    local traceData = {
        mask = MASK_SOLID_BRUSHONLY,
        start = pos,
    }
    local facesBlocked = 0
    local hits = {}
    for _, direction in ipairs( directions ) do
        traceData.endpos = pos + direction * distance
        local trace = util.TraceLine( traceData )

        local fraction
        if not trace.Hit then
            fraction = 1

        elseif trace.HitSky then -- its not a nook if its NEXT TO THE SKYBOX!!!
            fraction = 1

        else
            fraction = trace.Fraction

        end

        hits[fraction] = trace -- lol if two of them are the same fraction

        local isNookScore = fraction - 1 -- so facesblocked is higher when this is in small spaces
        facesBlocked = facesBlocked + math_abs( isNookScore )

    end

    return facesBlocked, hits

end
terminator_Extras.GetNookScore = GetNookScore

local nearTargetSqr = 300^2
local atTargetSqr = 50^2

-- how good a spot is to perch at, to snipe from, bigger is better, the terminator's and the strider's
-- with a target, seeing it is most of the score, without one, a nook, somewhere enclosed, wins
-- higher than where you are is better, further is a little better, see distanceWeight
-- args.pos, the spot, where you'd see from
-- args.from, where you are now
-- args.target, optional, what it should see
-- args.filter, optional, what the sight trace ignores, the one perching
-- args.distanceWeight, optional, how much further counts, defaults to 1
-- args.nookDirections, optional, only without a target, see GetNookScore
-- returns the score, a number
terminator_Extras.PerchScore = function( args )
    local pos, target = args.pos, args.target
    local distance = pos:Distance( args.from ) * ( args.distanceWeight or 1 )
    local nookScore = 1
    local canSeeTargetMul = 1

    if target then
        local _, canSeeTr = terminator_Extras.PosCanSeeComplex( pos, target, args.filter )
        local missedBySqr = canSeeTr.HitPos:DistToSqr( target )
        if missedBySqr < atTargetSqr then -- probably hit it
            canSeeTargetMul = 200

        elseif missedBySqr < nearTargetSqr then -- hit nearby it
            canSeeTargetMul = 8

        else
            canSeeTargetMul = 0.01

        end
    else
        nookScore = GetNookScore( pos, 6000, args.nookDirections )

    end
    local zOffset = pos.z - args.from.z
    return ( ( distance * 0.01 ) + zOffset * 4 ) / nookScore * canSeeTargetMul

end


-- takes area
-- returns & caches nook score of it's center

local nookScoreCache = {}
terminator_Extras.GetAreasNookScore_nookScoreCache = nookScoreCache
terminator_Extras.GetAreasNookScore_managingCache = terminator_Extras.GetAreasNookScore_managingCache or nil

terminator_Extras.GetAreasNookScore = function( area )
    if not terminator_Extras.GetAreasNookScore_managingCache then
        terminator_Extras.GetAreasNookScore_managingCache = true
        timer.Simple( 60 * 5, function()
            nookScoreCache = {}
            terminator_Extras.GetAreasNookScore_nookScoreCache = nookScoreCache
            terminator_Extras.GetAreasNookScore_managingCache = nil

        end )
    end
    local cached = nookScoreCache[area]
    if cached then return cached end
    local score = GetNookScore( areaMeta.GetCenter( area ) + vecUpOff )

    nookScoreCache[area] = score
    return score

end


local fiftyPowerOfTwo = 50^2

-- takes pos
-- returns definitelyUnderDisplacement, maybeUnderDisplacement, firstTraceResult
-- ret1 is definitive, never fails
-- ret2 had to be added because of some edge case i cant remember, i think displacements on top of displacements
-- ret3 is if you want to do stuff with the first trace result
-- good to do like, underDisplacement = ret1 or ret2

do
    local upEndPos = Vector( 0, 0, 0 )
    local downEndPos = Vector( 0, 0, 0 )
    local upTraceDat = {
        endpos = upEndPos,
        mask = MASK_SOLID_BRUSHONLY,
    }
    local backDownTraceDat = {
        mask = MASK_SOLID_BRUSHONLY,
    }
    local downTraceDat = {
        endpos = downEndPos,
        mask = MASK_SOLID_BRUSHONLY,
    }

    terminator_Extras.posIsUnderDisplacement = function( pos, dir )
        local posX, posY, posZ = pos.x, pos.y, pos.z
        local dirX, dirY, dirZ
        if dir then
            dirX, dirY, dirZ = dir.x, dir.y, dir.z

        else
            dirX, dirY, dirZ = 0, 0, 1

        end

        -- get the sky
        vecMeta.SetUnpacked( upEndPos, posX + dirX * 6000, posY + dirY * 6000, posZ + dirZ * 6000 )
        upTraceDat.start = pos
        local firstTraceResult = util.TraceLine( upTraceDat )

        -- go back down
        backDownTraceDat.start = firstTraceResult.HitPos
        backDownTraceDat.endpos = pos
        local secondTraceResult = util.TraceLine( backDownTraceDat )
        if secondTraceResult.HitTexture ~= "**displacement**" then return nil, nil, firstTraceResult end

        -- final check to make sure
        vecMeta.SetUnpacked( downEndPos, posX - dirX * 1000, posY - dirY * 1000, posZ - dirZ * 1000 )
        downTraceDat.start = pos
        local thirdTraceResult = util.TraceLine( downTraceDat )

        local isANestedDisplacement = thirdTraceResult.HitTexture == "**displacement**" and vecMeta.DistToSqr( secondTraceResult.HitPos, thirdTraceResult.HitPos ) > fiftyPowerOfTwo
        if thirdTraceResult.Hit and thirdTraceResult.HitTexture ~= "TOOLS/TOOLSNODRAW" and not isANestedDisplacement then return nil, true, firstTraceResult end -- we are probably under a displacement

        -- we are DEFINITely under one
        return true, nil, firstTraceResult

    end
end

local bigPositiveZ = Vector( 0, 0, 3000 )
local function getSkyTr( pos )
    local traceDat = {
        mask = bit.bor( MASK_SOLID_BRUSHONLY, CONTENTS_MONSTERCLIP ),
        start = pos,
        endpos = pos + bigPositiveZ
    }

    local trace = util.TraceLine( traceDat )
    return trace

end
terminator_Extras.getSkyTr = getSkyTr

function terminator_Extras.copyMatsOver( from, to )
    for ind = 0, #from:GetMaterials() do
        local mat = from:GetSubMaterial( ind )
        if mat and mat ~= "" then
            to:SetSubMaterial( ind, mat )

        end
    end
    local myMat = from:GetMaterial()
    if myMat and myMat ~= "" then
        to:SetMaterial( myMat )

    end
end

local LocalToWorld = LocalToWorld

function terminator_Extras.DrawInHand( wep, posOffset, angOffset )
    local owner = wep:GetOwner()
    if IsValid( owner ) and owner:GetActiveWeapon() == wep then
        local attachId = owner:LookupAttachment( "anim_attachment_RH" )
        if attachId <= 0 then return end
        local attachTbl = owner:GetAttachment( attachId )
        local posOffsetW, angOffsetW = LocalToWorld( posOffset, angOffset, attachTbl.Pos, attachTbl.Ang )
        wep:SetPos( posOffsetW )
        wep:SetAngles( angOffsetW )

        wep:SetupBones()

    end
end

-- simple, fast table.Add without saftey checks, without using table.insert
-- everything is added to dest from source
-- does not unpack source
function terminator_Extras.tableAdd( dest, source )
    for _, thing in pairs( source ) do
        dest[#dest + 1] = thing

    end
end

-- for fields that can be a number or function( ent, entsTbl ), like term_SoundPitchShift
function terminator_Extras.asNumber( ent, entsTbl, var )
    if not var then return 0 end
    if isfunction( var ) then return var( ent, entsTbl ) end

    return var

end

-- simple, fast sequential table copier
function terminator_Extras.tableCopySimple( source )
    local new = {}
    for _, v in ipairs( source ) do
        new[#new + 1] = v

    end
    return new

end

--[[------------------------------------
    Name: terminator_Extras.GetAllBaseClasses
    Desc: Gets all baseclasses, for inheriting behaviour non-destructively.
        The terminators', and the big vehicles', see Tasks.AddClassTasks.
    Order of classes: current class, direct base, next base, ..., root base.
    Arg1: Entity | self | A scripted entity.
    Arg2: table | myTbl | Its table, the tree's cached on it for a tick.
    Ret1: table | Table of base classes, first element is direct base, last is root base.
--]]------------------------------------
function terminator_Extras.GetAllBaseClasses( self, myTbl )
    if myTbl.term_BaseClassTree then return myTbl.term_BaseClassTree end -- cached for a tick

    local fullTree = {}

    local reachedRoot = false
    local currClassName = myTbl.ClassName
    local currBaseSent = scripted_ents.GetStored( currClassName ).t
    local extent = 0
    while not reachedRoot do
        extent = extent + 1
        if extent > 100 then -- you never know
            error( "huh, i did know..." )
            break

        end
        if currBaseSent.Base == currClassName then
            reachedRoot = true
            break

        end

        fullTree[#fullTree + 1] = currBaseSent

        currClassName = currBaseSent.Base
        currBaseSent = scripted_ents.GetStored( currClassName ).t -- the next base class

    end

    myTbl.term_BaseClassTree = fullTree
    timer.Simple( 0, function() -- cache this for a tick, it's used in bot setup and that's a big table
        if not IsValid( self ) then return end
        myTbl.term_BaseClassTree = nil

    end )

    return fullTree

end
