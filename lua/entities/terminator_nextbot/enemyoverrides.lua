
local MEMORY_WEAPONIZEDNPC = 32

local coroutine = coroutine

local IsValid = IsValid
local LocalToWorld = LocalToWorld
local entMeta = FindMetaTable( "Entity" )

local IsFlagSet = entMeta.IsFlagSet

local blockRandomInfighting = CreateConVar( "terminator_block_random_infighting", 0, FCVAR_ARCHIVE, "Block random infighting?" )
local blockAllInfighting = CreateConVar( "terminator_block_infighting", 0, FCVAR_ARCHIVE, "Disable ALL infighting, even non-random infighting?" )


-- i love overoptimisation
-- this cache is used to skip alot of _index calls, perf, on checking if props, static things are enemies
terminator_Extras.enemyoverrides_notEnemyCache = {}
local notEnemyCache = terminator_Extras.enemyoverrides_notEnemyCache

hook.Add( "terminator_nextbot_oneterm_exists", "setup_shouldbeenemy_notenemycache", function()
    timer.Create( "term_cache_isnotenemy", 5, 0, function()
        terminator_Extras.enemyoverrides_notEnemyCache = {}
        notEnemyCache = terminator_Extras.enemyoverrides_notEnemyCache

    end )
end )
hook.Add( "terminator_nextbot_noterms_exist", "teardown_shouldbeenemy_notenemycache", function()
    timer.Remove( "term_cache_isnotenemy" )
    terminator_Extras.enemyoverrides_notEnemyCache = {}
    notEnemyCache = terminator_Extras.enemyoverrides_notEnemyCache

end )

local isNpcEnt
local isNextbotEnt
local isNextbotOrNpcEnt
local isPlayer

do
    local npcMeta = FindMetaTable( "NPC" )
    local nextbotMeta = FindMetaTable( "NextBot" )
    local plyMeta = FindMetaTable( "Player" )
    local getmetatable = getmetatable

    isNpcEnt = function( ent ) -- 2x as fast as :IsNPC(), which isnt really much faster but hey. credit to zaurzo for the method
        return getmetatable( ent ) == npcMeta

    end
    isNextbotEnt = function( ent ) -- ditto
        return getmetatable( ent ) == nextbotMeta

    end

    isNextbotOrNpcEnt = function( ent )
        return isNpcEnt( ent ) or isNextbotEnt( ent )

    end
    function ENT:IsNextbotOrNpcEnt( ent )
        return isNextbotOrNpcEnt( ent )

    end

    isPlayer = function( ent )
        return getmetatable( ent ) == plyMeta

    end
    function ENT:IsPlyNoIndex( ent )
        return isPlayer( ent )

    end
end

local fogRange
-- from CFC's LFS fork, code by reeedox
local function setFogRange()
    local fogController = ents.FindByClass( "env_fog_controller" )[1]
    if not IsValid( fogController ) then return end

    local fogRangeInt = fogController:GetKeyValues().farz
    if not fogRangeInt then return end
    if fogRangeInt <= 0 then return end
    fogRange = fogRangeInt -- bit of leeway

end

hook.Add( "terminator_nextbot_oneterm_exists", "setup_fograngecheck", function()
    setFogRange()
    timer.Create( "term_cache_fogrange", 5, 0, function()
        setFogRange()

    end )
end )
hook.Add( "terminator_nextbot_noterms_exist", "teardown_fograngecheck", function()
    timer.Remove( "term_cache_fogrange" )
    fogRange = nil

end )

local function isBeyondFog( _, dist )
    if not fogRange then return end
    return dist > fogRange

end

ENT.IsBeyondFog = isBeyondFog

local function pals( ent1, ent2 )
    return ent1.isTerminatorHunterChummy == ent2.isTerminatorHunterChummy

end

--[[------------------------------------
    Name: ENT:enemyBearingToMeAbs
    Desc: Returns the absolute bearing of the enemy to me.
    Arg1: enemy - ( optional )
    Ret1: number - Absolute bearing of the enemy to me.
--]]------------------------------------
function ENT:enemyBearingToMeAbs( enemy )
    enemy = enemy or self:GetEnemy()
    if not IsValid( enemy ) then return 0 end

    local myPos = self:GetPos()
    local enemyPos = enemy:GetPos()
    local enemyAngle = enemy:EyeAngles()

    return math.abs( terminator_Extras.BearingToPos( myPos, enemyAngle, enemyPos, enemyAngle ) )

end

--[[------------------------------------
    Name: ENT:enemyPitchToMeAbs
    Desc: Returns the absolute pitch of the enemy to me.
    Arg1: enemy - ( optional )
    Ret1: number - Absolute pitch of the enemy to me.
--]]------------------------------------
function ENT:enemyPitchToMeAbs( enemy )
    enemy = enemy or self:GetEnemy()
    if not IsValid( enemy ) then return 0 end

    local myPos = self:GetPos()
    local enemyPos = enemy:GetPos()
    local enemyAngle = enemy:EyeAngles()

    return math.abs( terminator_Extras.PitchToPos( myPos, enemyAngle, enemyPos, enemyAngle ) )

end

do
    local matrixMeta = FindMetaTable( "VMatrix" )

    local function cacheEntShootPos( ent, entsTbl, pos )
        entsTbl.term_cachedEntShootPos = pos
        timer.Simple( 0.01, function() -- cache this for barely more than a tick, HUGE perf save if there's lots and lots and lots of bots
            if not IsValid( ent ) then return end
            entsTbl.term_cachedEntShootPos = nil

        end )
        return pos

    end

    --[[------------------------------------
        Name: ENT:EntShootPos
        Desc: Gets another npc/player/nextbot's shoot position.
            For finding the best hitbox to shoot at, or the center of the entity.
        Arg1: ent - Entity to get shoot position for.
        Arg2: random - If true, will return a random hitbox position instead.
        Arg3: entsTbl - Optimisation.
        Ret1: Vector - Position where the entity should shoot from.
    --]]------------------------------------
    function ENT:EntShootPos( ent, random, entsTbl )
        if not entsTbl and not IsValid( ent ) then return end -- entstbl is supplied if the ent is already valid, so we dont need to check
        entsTbl = entsTbl or entMeta.GetTable( ent )

        local cachedShootPos = entsTbl.term_cachedEntShootPos
        if cachedShootPos then return cachedShootPos end

        local isCrouchingPlayer
        local isPly = isPlayer( ent )
        if isPly then
            local isPlayerInVehicle = ent:InVehicle()

            if isPlayerInVehicle then
                local pos = self:getBestPos( ent:GetVehicle() )
                return cacheEntShootPos( ent, entsTbl, pos )

            end

            local isGradRagdoll = entsTbl.fake
            if isGradRagdoll then
                local ragdoll = ent:GetNWEntity( "DeathRagdoll" )
                if IsValid( ragdoll ) then
                    return ragdoll:GetPos()

                end
            end

            isCrouchingPlayer = ent:Crouching()

        end

        if not isCrouchingPlayer then
            local sets = entMeta.GetHitboxSetCount( ent )
            if sets then
                local hitboxes = {}
                local data = entsTbl.term_cachedHitboxData or nil

                if not data then
                    for num1 = 0, sets - 1 do
                        for num2 = 0, entMeta.GetHitBoxCount( ent, num1 ) - 1 do
                            local group = entMeta.GetHitBoxHitGroup( ent, num2, num1 )

                            hitboxes[group] = hitboxes[group] or {}
                            hitboxes[group][#hitboxes[group] + 1] = { entMeta.GetHitBoxBone( ent, num2, num1 ), entMeta.GetHitBoxBounds( ent, num2, num1 ) }

                        end
                    end

                    if hitboxes[HITGROUP_HEAD] then
                        data = hitboxes[HITGROUP_HEAD][ random and math.random( #hitboxes[HITGROUP_HEAD] ) or 1 ]

                    elseif hitboxes[HITGROUP_CHEST] then
                        data = hitboxes[HITGROUP_CHEST][ random and math.random( #hitboxes[HITGROUP_CHEST] ) or 1 ]

                    elseif hitboxes[HITGROUP_GENERIC] then
                        data = hitboxes[HITGROUP_GENERIC][ random and math.random( #hitboxes[HITGROUP_GENERIC] ) or 1 ]

                    end
                    entsTbl.term_cachedHitboxData = data
                    -- just in case their model changes
                    timer.Simple( math.Rand( 5, 10 ), function()
                        if not IsValid( self ) then return end
                        if not IsValid( ent ) then return end
                        entsTbl.term_cachedHitboxData = nil

                    end )
                end

                if data then
                    local bonem = entMeta.GetBoneMatrix( ent, data[1] )
                    if bonem then
                        local theCenter = data[2] + ( data[3] - data[2] ) / 2

                        local pos = LocalToWorld( theCenter, angle_zero, matrixMeta.GetTranslation( bonem ), matrixMeta.GetAngles( bonem ) )
                        return cacheEntShootPos( ent, entsTbl, pos )

                    end
                end
            end
        end

        --debugoverlay.Cross( ent:WorldSpaceCenter(), 5, 10, Color( 255,255,255 ), true )
        local pos = entMeta.WorldSpaceCenter( ent )
        return cacheEntShootPos( ent, entsTbl, pos )

    end
end

do
    local bearingToPos = terminator_Extras.BearingToPos
    local math_abs = math.abs

    --[[------------------------------------
        Name: ENT:PosIsInFov
        Desc: Is this position inside our view cone?
            Only the left/right bearing counts, how far above or below us it sits doesn't.
        Arg1: Angle | myAng | Angles to look from. nil for self:GetEyeAngles()
        Arg2: Vector | myPos | Position to look from. nil for self:GetPos()
        Arg3: Vector | checkPos | Position to test.
        Arg4: number | fov | Degrees to either side of our aim, NOT the whole cone. nil for self.Term_FOV, which defaults to 95. 180 or more sees everything.
        Ret1: bool | Is checkPos inside the cone?
    --]]------------------------------------
    local function PosIsInFov( self, myAng, myPos, checkPos, fov )
        fov = fov or self.Term_FOV
        if not fov or fov >= 180 then return true end

        myAng = myAng or self:GetEyeAngles()
        myPos = myPos or self:GetPos()
        -- this is dumb
        local fovInverse = bearingToPos( myPos, myAng, checkPos, myAng )
        return ( math_abs( fovInverse ) - 180 ) > -fov

    end
    ENT.PosIsInFov = PosIsInFov


    --[[------------------------------------
        Name: ENT:IsInMyFov
        Desc: Is this entity's origin inside our view cone? Looks from our eyes, at their feet.
        Arg1: Entity | ent | Entity to test.
        Arg2: number | fov | Degrees to either side of our aim, NOT the whole cone. nil for self.Term_FOV.
        Ret1: bool | Is the entity inside the cone?
    --]]------------------------------------
    local function IsInMyFov( self, ent, fov )
        fov = fov or self.Term_FOV
        if not fov or fov >= 180 then return true end

        return PosIsInFov( self, nil, self:GetPos(), ent:GetPos(), fov )

    end
    ENT.IsInMyFov = IsInMyFov


    -- massive savings with lots of enemies ( like, 40+ enemies )
    -- shared between all bots on purpose, one bot's answer is close enough for the rest
    local cacheLifetime = 0.02
    local function cacheShouldNotSee( enemy, notSeen )
        enemy.term_CachedShouldNotSee = notSeen
        enemy.term_CachedShouldNotSeeExpiry = CurTime() + cacheLifetime
        return notSeen

    end

    local function getCachedShouldNotSee( enemy )
        local expiry = enemy.term_CachedShouldNotSeeExpiry
        if not expiry or expiry < CurTime() then return end

        return enemy.term_CachedShouldNotSee

    end


    -- if alpha is below this, start the seeing calcs
    local maxSeen = 150

    local holdingWeaponGiveaway = 80
    local flashlightGiveaway = 65
    local carryingGiveaway = 90
    local hearingSpotScale = 0.25 -- hearing mostly feeds hints, only nudges actually spotting them

    local hearingMemory = 0.75 -- seconds a sound still counts as just heard
    local heardBumpBase = 20
    local heardBumpRangeDivisor = 150 -- footstep ( 650 range ) +24, ar2 ( 12000 ) +100
    local hintRadiusMax = 500 -- also used when we didn't hear them
    local hintRadiusMin = 100
    local hintRadiusRangeDivisor = 20 -- footstep -> 467, pistol ( 7000 ) -> 150

    -- handles transparent enemy seeing ( and not seeing )
    local function shouldNotSeeEnemy( me, enemy )
        local cached = getCachedShouldNotSee( enemy )
        if cached ~= nil then return cached end

        if not enemy.GetColor then return false end

        local a = enemy:GetColor().a
        if not a then return cacheShouldNotSee( enemy, false ) end
        if a >= maxSeen then return cacheShouldNotSee( enemy, false ) end -- dont waste any more performance
        if enemy:IsOnFire() then return cacheShouldNotSee( enemy, false ) end -- they are visible!
        if isPlayer( enemy ) then
            if enemy:InVehicle() then return cacheShouldNotSee( enemy, false ) end -- that car is moving by itself!
            if IsValid( enemy:GetEntityInUse() ) then return cacheShouldNotSee( enemy, false ) end -- damn hows that thing floating???

        end

        -- alpha 125 -> 25, alpha 50 -> 100
        local stealth = maxSeen - a
        local trulyInvisible = a < 15
        local enemDistSqr = me:GetPos():DistToSqr( enemy:GetPos() )

        local giveaway = 0
        local weap = enemy.GetActiveWeapon and enemy:GetActiveWeapon()
        if weap and weap.GetHoldType and weap:GetHoldType() ~= "normal" then
            giveaway = giveaway + holdingWeaponGiveaway

        end
        if enemy:FlashlightIsOn() or enemy.glee_Thirdperson_Flashlight then
            giveaway = giveaway + flashlightGiveaway

        end
        if enemy.glee_IsCarrying then
            giveaway = giveaway + carryingGiveaway

        end

        local spotRoll = math.random( 0, maxSeen ) + giveaway

        -- i see enemy, make the chance of losing them really small
        local alreadySeeingThem = me:GetEnemy() == enemy and me.IsSeeEnemy
        if alreadySeeingThem and spotRoll > stealth * 0.01 then return cacheShouldNotSee( enemy, false ) end

        local heardBump = 0
        local investigateRadius = hintRadiusMax

        local lastEmit = enemy.term_LastSoundEmit
        local heardThem = me.CanHearStuff and lastEmit and lastEmit.time > CurTime() - hearingMemory and lastEmit.range^2 > enemDistSqr
        if heardThem then
            local sndRange = lastEmit.range
            heardBump = heardBumpBase + sndRange / heardBumpRangeDivisor
            investigateRadius = math.Clamp( hintRadiusMax - sndRange / hintRadiusRangeDivisor, hintRadiusMin, hintRadiusMax ) -- the louder, the closer the hint gets to target

        end

        local hintRoll = math.random( 0, maxSeen ) + heardBump
        local shouldHint = enemDistSqr < 3000^2 and hintRoll > stealth * 0.9

        if shouldHint then
            local randNoZ = VectorRand()
            randNoZ.z = 0

            local potentialPos = enemy:GetPos() + ( randNoZ * investigateRadius )

            if terminator_Extras.PosCanSee( enemy:GetShootPos(), potentialPos ) then
                me:UpdateEnemyMemory( enemy, potentialPos )
                me.EnemyLastPos = potentialPos
                me.EnemyLastHint = potentialPos

            end
        end

        local reallyClose = enemDistSqr < 100^2
        if reallyClose then return cacheShouldNotSee( enemy, false ) end

        if trulyInvisible then return cacheShouldNotSee( enemy, true ) end

        local spotted = spotRoll + heardBump * hearingSpotScale >= stealth
        return cacheShouldNotSee( enemy, not spotted )

    end

    local FL_NOTARGET = FL_NOTARGET
    local FL_OBJECT = FL_OBJECT

    --[[------------------------------------
        Name: ENT:ShouldBeEnemy
        Desc: Is this entity worth fighting? Most ents never make it past the first few checks.
            Addons can veto any target with the terminator_blocktarget hook.
        Arg1: Entity | ent | Entity to judge.
        Arg2: number | fov | Our Term_FOV. Ents outside it are ignored, unless they're within 200 units.
            false skips the fov check, for enemies we already know about.
        Arg3: table | myTbl | Optimisation, entMeta.GetTable( self )
        Arg4: table | entsTbl | Optimisation, entMeta.GetTable( ent )
        Ret1: bool | Should we treat this entity as an enemy?
    --]]------------------------------------
    function ENT:ShouldBeEnemy( ent, fov, myTbl, entsTbl )
        if notEnemyCache[ent] then return false end

        if IsFlagSet( ent, FL_NOTARGET ) then
            return false

        end
        local isObject = IsFlagSet( ent, FL_OBJECT )
        local isPly = isPlayer( ent )

        local killer
        local krangledKiller
        local class

        if not ent.isTerminatorHunterKiller then
            -- the normal logic

            local interesting = isPly or isNextbotEnt( ent ) or isNpcEnt( ent )
            if not isObject and not interesting then
                notEnemyCache[ent] = true
                return false

            end
        else
            -- the rare logic

            -- if an ent has killed terminators
            -- we do more thorough checks on it!
            -- made to allow targeting nextbots/npcs that arent setup correctly, if they killed terminators!
            class = entMeta.GetClass( ent )
            if not ( isPly or isNextbotEnt( ent ) or isNpcEnt( ent ) or string.find( class, "npc" ) or string.find( class, "nextbot" ) ) or pals( self, ent ) then
                return false

            end
            krangledKiller = true

        end
        -- most ents never get past this point!

        entsTbl = entsTbl or entMeta.GetTable( ent )
        myTbl = myTbl or entMeta.GetTable( self )

        if isPly and myTbl.IgnoringPlayers( self ) then
            return false

        end

        if not class then
            class = entMeta.GetClass( ent )

        end

        if class == "rpg_missile" then return false end
        if class == "env_flare" then return false end

        local isDeadNPC = isNpcEnt( ent, class ) and ( ent:GetNPCState() == NPC_STATE_DEAD or class == "npc_barnacle" and entMeta.GetInternalVariable( ent, "m_takedamage" ) == 0 )

        if not entsTbl.TerminatorNextBot and isDeadNPC then return false end
        if ( entsTbl.TerminatorNextBot or not isNpcEnt( ent, class ) ) and entMeta.Health( ent ) <= 0 then return false end

        local killerNotChummy = killer and entsTbl.isTerminatorHunterChummy ~= myTbl.isTerminatorHunterChummy
        local memory, _ = myTbl.getMemoryOfObject( self, myTbl, ent )
        local knowsItsAnEnemy = memory == MEMORY_WEAPONIZEDNPC or myTbl.TERM_GetRelationship( self, myTbl, ent ) == D_HT or krangledKiller or killerNotChummy
        if not knowsItsAnEnemy then return false end

        -- this should not be an enemy
        if hook.Run( "terminator_blocktarget", self, ent ) == true then return false end

        local rangeTo = self:GetRangeTo( ent )

        local maxSeeingDist = myTbl.MaxSeeEnemyDistance

        -- ignore fov if really close
        if fov ~= false and rangeTo > 200 and not IsInMyFov( self, ent, fov or myTbl.Term_FOV ) then return false end

        if isPly then -- ignore maxSeeingDist for plys
            if isBeyondFog( nil, rangeTo ) then -- but dont ignore fog 
                return false

            end
        elseif rangeTo > maxSeeingDist then
            return false

        end

        -- if player then, if they are transparent, randomly don't see them, unless we already saw them.
        if isPly and shouldNotSeeEnemy( self, ent ) then return false end

        -- if we're attacking this enemy but they aren't attacking back, or taking any damage
        -- probably some kind of unkillable thing we shouldn't be attacking
        local noHealthChangeCount = entsTbl.term_NoHealthChangeCount
        if myTbl.JudgesEnemies and noHealthChangeCount then
            local weirdUnkillable = noHealthChangeCount > 50 and noHealthChangeCount >= ( 100 + ( entMeta.GetCreationID( self ) % 100 ) )
            if weirdUnkillable then return false end

        end

        return true

    end
end

--[[------------------------------------
    Name: ENT:ClearEnemyMemory
    Desc: Forgets everything the bot knows about an entity.
        If it was the bot's current enemy, drops it and runs the terminator_engagedenemywasbad hook.
    Arg1: Entity | enemy | Entity to forget. Defaults to the current enemy.
    Ret1:
--]]------------------------------------
function ENT:ClearEnemyMemory( enemy )
    enemy = enemy or self:GetEnemy()
    self.m_EnemiesMemory[enemy] = nil

    if self:GetEnemy() == enemy then
        self:SetEnemy( NULL )
        hook.Run( "terminator_engagedenemywasbad", self, enemy )

    end
end

do
    local isentity = isentity

    --[[------------------------------------
        Name: ENT:CanSeePosition
        Desc: Checks if the bot can see the position.
        Arg1: check - Vector or Entity to check.
        Arg2: myTbl - Optimisation, entMeta.GetTable( self )
        Arg3: checksTbl - Optimisation, entMeta.GetTable( check )
        Ret1: bool - true if can see, false otherwise
    --]]------------------------------------
    function ENT:CanSeePosition( check, myTbl, checksTbl )
        myTbl = myTbl or entMeta.GetTable( self )
        local pos = check
        if isentity( check ) then
            pos = myTbl.EntShootPos( self, check, checksTbl )

        end

        local tr = util.TraceLine( {
            start = myTbl.GetShootPos( self ),
            endpos = pos,
            mask = self.LineOfSightMask,
            filter = self
        } )

        local seeBasic = not tr.Hit or ( isentity( check ) and tr.Entity == check )
        return seeBasic

    end
end

do
    local coroutine_yield = coroutine.yield

    local function processFindingEnt( self, myTbl, ent, fodder, myFov, ShouldBeEnemy, CanSeePosition, UpdateEnemyMemory, EntShootPos )
        if notEnemyCache[ent] then return end

        if ent == self then return end

        coroutine_yield()
        local entsTbl = entMeta.GetTable( ent )
        if not entsTbl then return end

        if not ShouldBeEnemy( self, ent, myFov, myTbl, entsTbl ) then return end
        if fodder then
            coroutine_yield()
            if not IsValid( ent ) then return end

        end
        if not CanSeePosition( self, ent, myTbl, entsTbl ) then return end
        if fodder then
            coroutine_yield()
            if not IsValid( ent ) then return end

        end

        UpdateEnemyMemory( self, ent, EntShootPos( self, ent, entsTbl ), true )

    end

    function ENT:FindEnemies( myTbl )
        myTbl = myTbl or entMeta.GetTable( self )
        local fodder = myTbl.IsFodder
        local ShouldBeEnemy = myTbl.ShouldBeEnemy
        local CanSeePosition = myTbl.CanSeePosition
        local UpdateEnemyMemory = myTbl.UpdateEnemyMemory
        local EntShootPos = myTbl.EntShootPos
        local myFov = myTbl.Term_FOV

        if fodder then coroutine_yield() end

        local found
        if myFov >= 180 then
            found = ents.FindInSphere( entMeta.GetPos( self ), myTbl.MaxSeeEnemyDistance )

        else
            found = ents.FindInCone( myTbl.GetShootPos( self ), myTbl.GetAimVector( self, myTbl ), myTbl.MaxSeeEnemyDistance, math.cos( math.rad( myFov ) ) )

        end

        coroutine_yield() -- very expensive yield for cheap enemies :( 

        for i, ent in ipairs( found ) do
            if fodder and ( i % 30 == 15 ) then
                coroutine_yield()

            end
            processFindingEnt( self, myTbl, ent, fodder, myFov, ShouldBeEnemy, CanSeePosition, UpdateEnemyMemory, EntShootPos )

        end
    end

    --[[------------------------------------
        Name: ENT:ForgetOldEnemies
        Desc: (INTERNAL) Clears bot memory from enemies that not valid, not updating very long time or not should be enemy.
        Arg1: 
        Ret1: 
    --]]------------------------------------
    function ENT:ForgetOldEnemies( myTbl )
        local cur = CurTime()
        local forgetEnemyTime = myTbl.ForgetEnemyTime
        local clearEnemyMemory = myTbl.ClearEnemyMemory
        local shouldBeEnemy = myTbl.ShouldBeEnemy

        -- all this bs below to stop undefined behaviour when forgetting current enemy
        -- ShouldBeEnemy/ClearEnemyMemory run 3rd party code that can reach UpdateEnemyMemory,
        -- adding NEW keys to m_EnemiesMemory. adding keys mid pairs() is undefined in lua,
        -- so snapshot the keys, then do the callback-y stuff outside the traversal
        local memories = myTbl.m_EnemiesMemory

        local plsCheck = {}
        for ent in pairs( memories ) do
            plsCheck[#plsCheck + 1] = ent

        end

        for _, ent in ipairs( plsCheck ) do
            local memory = memories[ent]
            if not memory then continue end

            coroutine_yield()

            if ( not IsValid( ent ) ) or ( ( cur - memory.lastupdate ) >= forgetEnemyTime ) or ( not shouldBeEnemy( self, ent, false, myTbl, entMeta.GetTable( ent ) ) ) then
                clearEnemyMemory( self, ent )

            end
        end
    end
end

do
    --[[------------------------------------
        Name: ENT:FindPriorityEnemy
        Desc: Picks the best enemy out of everything the bot remembers.
            If any visible enemy is within CloseEnemyDistance, the nearest one wins and priority stops mattering.
            Otherwise highest relationship priority wins, ties broken by nearest.
            If it can't see any of them, falls back to the nearest last-known position.
        Arg1: table | myTbl | Optimisation, self:GetTable()
        Ret1: Entity | Best enemy, or NULL if there are none.
    --]]------------------------------------
    function ENT:FindPriorityEnemy( myTbl )
        myTbl = myTbl or self:GetTable()
        local notsee = {}
        local closeEnemDistSqr = myTbl.CloseEnemyDistance^2

        local nearest, nearestRange
        local bestPr, bestPrPriority, bestPrRange
        local anyClose = false

        -- ShouldBeEnemy runs 3rd party code that can reach UpdateEnemyMemory,
        -- adding NEW keys to m_EnemiesMemory. adding keys mid pairs() is undefined
        -- https://www.lua.org/manual/5.1/manual.html#pdf-next
        -- so snapshot the keys, then do the callback-y stuff outside the traversal
        local memories = myTbl.m_EnemiesMemory
        local plsCheck = {}
        for ent in pairs( memories ) do
            plsCheck[#plsCheck + 1] = ent

        end

        for _, curr in ipairs( plsCheck ) do
            if not memories[curr] then continue end -- a hook forgot it while we worked
            if not IsValid( curr ) then continue end
            local entsTbl = entMeta.GetTable( curr )
            if not myTbl.ShouldBeEnemy( self, curr, false, myTbl, entsTbl ) then continue end

            if not myTbl.CanSeePosition( self, curr, myTbl, entsTbl ) then
                notsee[#notsee + 1] = curr
                continue
            end

            local rang = self:GetRangeSquaredTo( curr )
            local _, pr = myTbl.TERM_GetRelationship( self, myTbl, curr )

            if rang <= closeEnemDistSqr then
                anyClose = true

            end

            if not nearest or rang < nearestRange then
                nearest, nearestRange = curr, rang

            end
            if not bestPr or pr > bestPrPriority or ( pr == bestPrPriority and rang < bestPrRange ) then
                bestPr, bestPrPriority, bestPrRange = curr, pr, rang

            end
        end

        -- one enemy close enough and we stop caring about priority, for all of them
        local enemy
        if anyClose then
            enemy = nearest

        else
            enemy = bestPr

        end

        if not enemy then
            -- we dont see any enemy, but we know last position
            local bestRange

            for _, curr in ipairs( notsee ) do
                local lastPos = self:GetLastEnemyPosition( curr )
                if not lastPos then continue end -- ???
                local rang = self:GetRangeSquaredTo( lastPos )

                if not enemy or rang < bestRange then
                    enemy, bestRange = curr, rang
                end
            end
        end

        return enemy or NULL

    end

    local INT_MIN = -2147483648
    local DEF_RELATIONSHIP_PRIORITY = INT_MIN

    --[[------------------------------------
        Name: ENT:TERM_GetRelationship
        Desc: Returns how bot feels about this entity, optimized.
        Arg1: _index optimisation table
        Arg2: Entity | ent | Entity to get disposition from.
        Ret1: number | Priority disposition. See D_* Enums.
        Ret2: number | Priority of disposition.
    --]]------------------------------------
    function ENT:TERM_GetRelationship( myTbl, ent )
        local d, priority

        local entr = myTbl.m_EntityRelationships[ent]
        if entr then
            d, priority = entr[1], entr[2]
        end

        local classr = myTbl.m_ClassRelationships[ entMeta.GetClass( ent )]
        if classr and ( not priority or classr[2] > priority ) then
            d, priority = classr[1], classr[2]

        end

        -- killers are higher priority
        local killerStatus = ent.isTerminatorHunterKiller
        if priority and killerStatus then
            local mul = 1 + ( killerStatus * 0.1 )
            priority = priority * mul

        end

        priority = priority or DEF_RELATIONSHIP_PRIORITY
        d = d or D_NU

        return d, priority

    end

    -- for non-term code that won't supply myTbl
    function ENT:GetRelationship( ent )
        local myTbl = entMeta.GetTable( self )
        return myTbl.TERM_GetRelationship( self, myTbl, ent )

    end

    function ENT:Disposition( ent )
        local myTbl = entMeta.GetTable( self )
        return myTbl.TERM_GetRelationship( self, myTbl, ent )

    end
end


hook.Add( "terminator_nextbot_oneterm_exists", "setup_postentitycreated_hook", function()
    hook.Add( "OnEntityCreated", "terminator_postentitycreated", function( ent )
        if not ( isPlayer( ent ) or isNextbotOrNpcEnt( ent ) ) then return end -- super fast funcs

        timer.Simple( 0, function()
            if not IsValid( ent ) then return end

            local entsTbl = entMeta.GetTable( ent )
            hook.Run( "terminator_postentitycreated", ent, entsTbl )

            local ourClass = entMeta.GetClass( ent )
            if ourClass == "npc_bullseye" then -- someone could be using this to fake relationships with an ent
                local ourParent = entMeta.GetParent( ent )
                if IsValid( ourParent ) and entMeta.IsFlagSet( ourParent, FL_OBJECT ) and ourParent:GetPos():DistToSqr( ent:GetPos() ) < 150^2 then
                    local parentsTbl = entMeta.GetTable( ourParent )
                    hook.Run( "terminator_postentitycreated", ourParent, parentsTbl )

                end
            end
        end )
    end )
end )

hook.Add( "terminator_nextbot_noterms_exist", "teardown_postentitycreated_hook", function()
    hook.Remove( "OnEntityCreated", "terminator_postentitycreated" )

end )

-- sets up our relationships with every other npc on the map
-- also sets up our hook that manages our relationship with stuff that spawns after us
function ENT:SetupRelationships( myTbl )
    local SetupEntityRelationship = myTbl.SetupEntityRelationship
    for _, ent in ents.Iterator() do
        if notEnemyCache[ent] then continue end

        local entsTbl = entMeta.GetTable( ent )
        if not ( isPlayer( ent ) or isNextbotOrNpcEnt( ent ) or IsFlagSet( ent, FL_OBJECT ) or entsTbl.isTerminatorHunterKiller ) then continue end

        SetupEntityRelationship( self, myTbl, ent, entsTbl )

    end

    local hookName = tostring( self ) .. "_" .. tostring( self:GetCreationID() ) .. "_relationshipsetuphook"
    hook.Add( "terminator_postentitycreated", hookName, function( ent, entsTbl )
        if not IsValid( self ) then return end
        SetupEntityRelationship( self, myTbl, ent, entsTbl )

    end )

    self:CallOnRemove( "teardown_relationshipsetuphook", function()
        hook.Remove( "terminator_postentitycreated", hookName )

    end )
end

--[[------------------------------------
    Name: ENT:SetupEntityRelationship
    Desc: Sets our disposition toward ent right now, then next tick sets the reciprocal,
        how ent feels about us, giving ent a tick to finish spawning first.
    Arg1: table | myTbl | Optimisation, entMeta.GetTable( self )
    Arg2: Entity | ent | Entity to set up a relationship with.
    Arg3: table | entsTbl | Optimisation, entMeta.GetTable( ent )
    Ret1:
--]]------------------------------------
function ENT:SetupEntityRelationship( myTbl, ent, entsTbl )
    -- liking ourselves would scale our own damage by FriendlyFireMul
    if ent == self then return end
    if notEnemyCache[ent] then return end
    local disp, priority, theirDisp = myTbl.GetDesiredEnemyRelationship( self, myTbl, ent, entsTbl )
    myTbl.Term_SetEntityRelationship( self, ent, disp, priority )
    timer.Simple( 0, function()
        if not IsValid( ent ) then return end
        if not IsValid( self ) then return end
        --print( ent, "has relation with", self, theirDisp )

        if entsTbl.TerminatorNextBot then -- they definitely setup with us already
            return

        end
        if ent.AddEntityRelationship then
            ent:AddEntityRelationship( self, theirDisp, 0 )

        end
    end )
end

--[[------------------------------------
    Name: ENT:GetDesiredEnemyRelationship
    Desc: Works out how we should feel about an entity, and how it should feel about us.
        term_HardCodedRelations wins outright.
            An entry can be a function( self, ent ), for classes split by spawnflags etc.
            It returns the entry to use, or nil to judge ent like any other.
        Then: isTerminatorHunterChummy teammates like each other.
        other chummy factions hate us.
        players are hated at high priority.
        npcs/non-term nextbots are treated as D_NU until they harm us.
        everything else is hated.
    Arg1: table | myTbl | Optimisation, entMeta.GetTable( self )
    Arg2: Entity | ent | Entity to judge.
    Arg3: table | entsTbl | Optimisation, entMeta.GetTable( ent )
    Ret1: number | Our disposition toward ent. D_* enum.
    Ret2: number | Priority of that disposition.
    Ret3: number | The disposition ent should have toward us. D_* enum.
--]]------------------------------------
function ENT:GetDesiredEnemyRelationship( myTbl, ent, entsTbl )
    local disp
    local theirDisp
    local priority = 1

    local hardCodedRelation = myTbl.term_HardCodedRelations[entMeta.GetClass( ent )]
    if isfunction( hardCodedRelation ) then
        hardCodedRelation = hardCodedRelation( self, ent )

    end
    if hardCodedRelation then
        disp = hardCodedRelation[1] or disp
        theirDisp = hardCodedRelation[2] or theirDisp
        priority = hardCodedRelation[3] or priority
        return disp, priority, theirDisp

    end

    if entsTbl.isTerminatorHunterChummy then
        if pals( self, ent ) then
            disp = D_LI
            theirDisp = D_LI

        else
            disp = D_HT
            theirDisp = D_HT

        end

    elseif isPlayer( ent ) then
        disp = D_HT
        theirDisp = D_HT

        priority = 1000

        local newDisp = myTbl.OnFirstRelationWithPlayer( self, ent, disp, priority, theirDisp )
        if newDisp then
            disp = newDisp

        end

    elseif isNextbotOrNpcEnt( ent ) then
        disp = D_HT
        theirDisp = D_HT

        local memories = {}
        if myTbl.awarenessMemory then
            memories = myTbl.awarenessMemory

        end
        local key = myTbl.getAwarenessKey( self, ent )
        local memory = memories[key]
        if memory == MEMORY_WEAPONIZEDNPC then
            priority = priority + 200

        elseif not myTbl.IsStupid then
            -- what usually happens, npc is flagged as boring
            -- we will then hate them via MakeFeud if they manage to damage us
            -- makes bot ignore npc_seagull but hate eg, zombies, without a big hardcoded table
            disp = D_NU
            --print("boringent" )
            priority = priority + 100

        end
        if ent:Health() then -- seagulls
            local theirHp = entMeta.Health( ent )
            local ourHp = entMeta.Health( self )
            if theirHp < ourHp / 100 then
                theirDisp = D_FR

            end
        end
    else
        disp = D_HT
        theirDisp = D_HT

    end
    return disp, priority, theirDisp

end


function ENT:IsManiacTerm() -- (very) rare infighting
    if self.neverManiac then return end
    if self.term_BecameManiac then return true end

    local maniacHunter = self.alwaysManiac
     -- script infighting
    if isfunction( maniacHunter ) then
        maniacHunter = maniacHunter( self )

    end

    -- this was much more common before, made astronomically rare now
    if not maniacHunter and not blockRandomInfighting:GetBool() and ( not terminator_Extras.nextManiacNPC or terminator_Extras.nextManiacNPC < CurTime() ) then
        terminator_Extras.nextManiacNPC = CurTime() + math.Rand( 60, 60 * 4 ) -- check between every 1-4 minutes
        maniacHunter = ( self:GetCreationID() % 40 ) == 1 -- and a 1/40 chance chance per-bot

    end

    if maniacHunter then
        self.term_BecameManiac = maniacHunter -- condition was met, save result!

    end
    return maniacHunter

end

local returnToMyChummyTask = {
    StartsOnInitialize = true,
    StopControlByPlayer = function( self, data )
        timer.Simple( 0.5, function()
            if not IsValid( self ) then return end
            if not self.IsSeeEnemy then return end

            local enemy = self:GetEnemy()
            if not IsValid( enemy ) then return end
            if not pals( self, enemy ) then return end

            if not self:HasTask( "movement_backthehellup" ) then return end

            self:KillAllTasksWith( "movement" )
            local quitDist = self.DistToEnemy + ( self:GetRealDuelEnemyDist() * 2 )
            self:StartTask( "movement_backthehellup", { DistToQuit = quitDist }, "AAAH IM SORRY THAT WASNT ME!" )

        end )
    end,
}

function ENT:MakeFeud( enemy )
    if not IsValid( enemy ) then return end
    if enemy == self then return end
    if entMeta.Health( enemy ) <= 0 then return end -- they already dead, not gonna worry about it
    local class = entMeta.GetClass( enemy )
    if class == "rpg_missile" then return false end -- crazy fuckin bug
    if class == "env_flare" then return false end -- just as crazy

    local myTbl = entMeta.GetTable( self )
    if not myTbl then return end

    if pals( self, enemy ) then -- infighting logic 
        if enemy.IsControlledByPlayer and enemy:IsControlledByPlayer() then
            -- don't return in this path, get to the disp setting below
            enemy:AddTaskLazy( "enemyoverrides_returntonormalchummy", returnToMyChummyTask )

        else
            if blockAllInfighting:GetBool() then return end
            local imManiac = myTbl.IsManiacTerm and myTbl.IsManiacTerm( self )
            local maniacFight = imManiac or ( enemy.IsManiacTerm and enemy:IsManiacTerm() )
            if not maniacFight then return end
            if imManiac then
                myTbl.isTerminatorHunterChummy = myTbl.isTerminatorHunterChummy .. "_manaic_" .. tostring( entMeta.GetCreationID( self ) )

            end
        end
    end

    local isPly = isPlayer( enemy )
    local priority

    if isPly then
        priority = 1000
        myTbl.Term_SetEntityRelationship( self, enemy, D_HT, priority ) -- hate players more than anything else

    elseif isNpcEnt( enemy, class ) or isNextbotEnt( enemy, class ) then
        priority = 100
        myTbl.Term_SetEntityRelationship( self, enemy, D_HT, priority )

    else
        priority = 1
        myTbl.Term_SetEntityRelationship( self, enemy, D_HT, priority )

    end

    if isPly then return end
    if enemy.GetActiveWeapon and IsValid( enemy:GetActiveWeapon() ) then
        myTbl.memorizeEntAs( self, enemy, MEMORY_WEAPONIZEDNPC )

    elseif enemy:GetPos():DistToSqr( self:GetPos() ) > 200^2 then
        myTbl.memorizeEntAs( self, enemy, MEMORY_WEAPONIZEDNPC )

    end

    if not enemy.Disposition then return end
    local disp = enemy:Disposition( self )

    if disp == D_HT then return end
    if enemy.TerminatorNextBot then
        enemy:Term_SetEntityRelationship( self, D_HT, priority )

    elseif enemy.AddEntityRelationship then
        enemy:AddEntityRelationship( self, D_HT, priority )

    end
end

do
    local standingOffset = Vector( 0, 0, 64 )
    local crouchingOffset = Vector( 0, 0, 20 )

    -- used in shouldcrouch in motionoverrides
    function ENT:HasToCrouchToSeeEnemy()
        local enemy = self:GetEnemy()
        local myPos = self:GetPos()
        local decreaseRate = -1

        if self.tryCrouchingToSeeEnemy and IsValid( enemy ) then
            local enemysPos = enemy:GetPos()
            local nextSeeCheck = self.nextCrouchWouldSeeEnemyCheck or 0

            if nextSeeCheck < CurTime() then
                self.nextCrouchWouldSeeEnemyCheck = CurTime() + 0.2

                local enemysScale = enemy:GetModelScale() or 1 -- this was nil somehow

                local enemyCheckPos = enemysPos + crouchingOffset * enemysScale
                local standingShootPos = myPos + standingOffset * self:GetModelScale()

                local standingSeeTraceConfig = {
                    start = standingShootPos,
                    endpos = enemyCheckPos,
                    filter = self,
                    mask = self.LineOfSightMask,
                }

                local standingSeeTraceResult = util.TraceLine( standingSeeTraceConfig )
                local hitTheEnem = IsValid( standingSeeTraceResult.Entity ) and standingSeeTraceResult.Entity == enemy
                local standingWouldSee = hitTheEnem or not standingSeeTraceResult.Hit

                -- standing would see the enemy
                if standingWouldSee then
                    self.shouldCrouchToSeeWeight = math.Clamp( self.shouldCrouchToSeeWeight + decreaseRate, 0, math.huge )

                    -- dont stop crouching instantly!
                    if self.shouldCrouchToSeeWeight >= 1 then
                        return true

                    else
                        self.shouldCrouchToSeeWeight = nil
                        self.tryCrouchingToSeeEnemy = nil
                        return false

                    end
                end

                local crouchingShootPos = myPos + crouchingOffset * self:GetModelScale()

                local crouchSeeTraceConfig = {
                    start = crouchingShootPos,
                    endpos = enemyCheckPos,
                    filter = self,
                    mask = self.LineOfSightMask,
                }

                local crouchSeeTraceResult = util.TraceLine( crouchSeeTraceConfig )
                local crouchHitTheEnem = IsValid( crouchSeeTraceResult.Entity ) and crouchSeeTraceResult.Entity == enemy
                local crouchWouldSee = crouchHitTheEnem or not crouchSeeTraceResult.Hit

                if crouchWouldSee ~= true then
                    self.shouldCrouchToSeeWeight = math.Clamp( self.shouldCrouchToSeeWeight + decreaseRate, 0, math.huge )
                    return self.shouldCrouchToSeeWeight >= 1

                end

                self.shouldCrouchToSeeWeight = 5

                return true

            else
                return self.shouldCrouchToSeeWeight >= 1

            end
        end

        if IsValid( enemy ) and not self.IsSeeEnemy then
            self.tryCrouchingToSeeEnemy = true
            self.shouldCrouchToSeeWeight = 0

        end
    end
end

--[[------------------------------------
    Name: ENT:EnemyIsReachable
    Desc: Have we already tried, and failed, to path to the enemy's nav area?
        Optimistic, only checks the unreachableAreas memory, never builds a path.
    Arg1: Entity | enemy | Entity to check. Defaults to the current enemy.
    Ret1: bool | true if we haven't given up on pathing there. false if the enemy is invalid, nil if we already failed to path there.
--]]------------------------------------
function ENT:EnemyIsReachable( enemy )
    enemy = enemy or self:GetEnemy()
    if not IsValid( enemy ) then return false end

    local enemyPos = entMeta.GetPos( enemy )
    local enemyNavArea = terminator_Extras.getNearestNav( enemyPos ) or NULL
    return self:areaIsReachable( enemyNavArea )

end

do
    local betweenPosVec = Vector( 0, 0, 0 )
    local bottomPosVec = Vector( 0, 0, 0 )
    local aheadPosOffsetMul = 2 -- 2x runspeed 
    local resultTbl = {}

    local posIsDisplacement = terminator_Extras.posIsDisplacement
    local posIsUnderDisplacement = terminator_Extras.posIsUnderDisplacement

    --[[------------------------------------
        Name: ENT:GetIsFlatGroundToEnemy
        Desc: Is there ground under the point halfway to the enemy, or a drop we'd fall into?
            Enemy pos is clamped to RunSpeed * aheadPosOffsetMul away first, so far-off pits we won't reach soon don't count.
            Traces down 2x StepHeight from that single midpoint, so it only samples that one spot, not the whole path.
            Cached per caller for 0.5s.
            Cache persists if enemy changes, very lazy check.
            NOTE: use CanMoveRightUpToEnemy instead for bots that might have children classes that can .Term_Leaps
        Arg1: table | myTbl | Optimisation, entMeta.GetTable( self )
        Arg2: Entity | enemy | Enemy to check. Defaults to the current enemy. Only read on a cache miss.
        Ret1: bool | true if there's ground there, false if it's a drop. nil if the enemy is invalid.
    --]]------------------------------------
    function ENT:GetIsFlatGroundToEnemy( myTbl, enemy )
        local nextCache = myTbl.term_NextWasFlatToEnemyCache

        if nextCache and nextCache > CurTime() then
            local cachedWasFlat = myTbl.term_CachedWasFlatGroundToEnemy
            if cachedWasFlat ~= nil then return cachedWasFlat end

        end

        myTbl.term_NextWasFlatToEnemyCache = CurTime() + 0.5

        enemy = enemy or self:GetEnemy()
        if not IsValid( enemy ) then
            myTbl.term_CachedWasFlatGroundToEnemy = true
            return true

        end

        local enemyPos = entMeta.GetPos( enemy )
        local myPos = entMeta.GetPos( self )
        local offsX = enemyPos.x - myPos.x
        local offsY = enemyPos.y - myPos.y
        local offsZ = enemyPos.z - myPos.z

        local dist = math.sqrt( offsX * offsX + offsY * offsY + offsZ * offsZ )
        local maxDist = myTbl.RunSpeed * aheadPosOffsetMul
        local halfScale = 0.5
        if dist > maxDist then
            halfScale = halfScale * ( maxDist / dist )

        end

        betweenPosVec.x = myPos.x + offsX * halfScale
        betweenPosVec.y = myPos.y + offsY * halfScale
        betweenPosVec.z = myPos.z + offsZ * halfScale

        bottomPosVec.x = betweenPosVec.x
        bottomPosVec.y = betweenPosVec.y
        bottomPosVec.z = betweenPosVec.z + -( myTbl.StepHeight * 2 )

        local traceDat = {
            mask = bit.bor( MASK_SOLID_BRUSHONLY, CONTENTS_MONSTERCLIP ),
            start = betweenPosVec,
            endpos = bottomPosVec,
            output = resultTbl,
        }

        util.TraceLine( traceDat )

        local flatTo = resultTbl.Hit or resultTbl.StartSolid
        if not flatTo and posIsDisplacement( myPos ) then
            -- expensive!
            myTbl.term_NextWasFlatToEnemyCache = CurTime() + 1
            local underDisplacement = posIsUnderDisplacement( resultTbl.HitPos )
            if underDisplacement then
                flatTo = true

            end
        end
        myTbl.term_CachedWasFlatGroundToEnemy = flatTo
        return flatTo

    end

    --[[------------------------------------
        Name: ENT:CanMoveRightUpToEnemy
        Desc: Can we walk straight at the enemy without falling into a drop?
            Made for deciding whether to start GotoPosSimple (ing) towards an enemy
            Leaping enemies will simply jump over the gap
        Arg1: Entity | enemy | Enemy to check. Defaults to the current enemy.
        Ret1: bool | true if we can, false if there's a drop in the way.
    --]]------------------------------------
    function ENT:CanMoveRightUpToEnemy( enemy )
        local myTbl = entMeta.GetTable( self )
        if myTbl.Term_Leaps then return true end

        return myTbl.GetIsFlatGroundToEnemy( self, myTbl, enemy )

    end

    hook.Add( "terminator_nextbot_noterms_exist", "term_cleanup_flatground_resulttbl", function()
        table.Empty( resultTbl )

    end )
end

do
    local dirToPos = terminator_Extras.dirToPos
    local PosCanSeeComplex = terminator_Extras.PosCanSeeComplex
    local vecUp25 = Vector( 0, 0, 25 )

    --[[------------------------------------
        Name: ENT:AnotherHunterIsHeadingToEnemy
        Desc: Is one of our teammates sneaking up on our enemy from a different angle?
            Made for deciding to hang back and bait, while the ally lands the surprise.
            Only counts allies who can't see the enemy yet (still sneaky), are pathing near them,
            are coming in from a different direction than us, and whose path end can actually see them.
        Ret1: bool | true if someone's flanking our enemy. nil if not, or we have no enemy.
    --]]------------------------------------
    function ENT:AnotherHunterIsHeadingToEnemy()
        local myEnemy = self:GetEnemy()
        if not IsValid( myEnemy ) then return end

        local enemysPos = myEnemy:GetPos()
        local enemysShootPos = self:EntShootPos( myEnemy )
        local myDirToEnemy = dirToPos( self:GetPos(), enemysPos )

        local otherHunters = self:GetNearbyAllies()

        for _, hunter in RandomPairs( otherHunters ) do
            if not IsValid( hunter ) then continue end
            -- its not heading anywhere!
            if not hunter:PathIsValid() then continue end

            -- its not being sneaky!
            if hunter.IsSeeEnemy then continue end

            local path = hunter:GetPath()
            local pathEnd = path:GetEnd()
            local moveSpeed = hunter.MoveSpeed
            local distNeeded = moveSpeed * 6

            local pathEndDistToEnemy = pathEnd:DistToSqr( enemysPos )
            -- way too far to be going to enemy
            if pathEndDistToEnemy > distNeeded^2 then continue end

            -- is it coming in from another direction, or is it just going straight to enemy
            -- both dirs are unit vectors, so a difference under 0.25 is roughly 14 degrees apart
            local dirDifference = ( myDirToEnemy - dirToPos( pathEnd, enemysPos ) ):Length()
            if dirDifference < 0.25 and pathEndDistToEnemy > moveSpeed^2 then continue end

            -- finally
            if not PosCanSeeComplex( pathEnd + vecUp25, enemysShootPos, { myEnemy } ) then continue end

            return true

        end
    end
end

--[[------------------------------------
    Name: ENT:GetOtherHuntersProbableEntrance
    Desc: A spot a teammate is probably coming from, so we can pick a different route and not clump up.
        Prefers the halfway point of an ally's long path. Failing that, a point between an ally and their enemy, or just an ally's position.
        Picks a random ally each call, so the answer jumps around between calls.
    Ret1: Vector | A teammate's probable approach spot. nil if we have no teammates.
--]]------------------------------------
function ENT:GetOtherHuntersProbableEntrance()
    local otherHunters = self:GetNearbyAllies()

    -- find a long path
    for _, hunter in RandomPairs( otherHunters ) do
        if not IsValid( hunter ) then continue end
        if not hunter:PathIsValid() then continue end
        if hunter:GetPath():GetLength() < 750 then continue end

        return hunter:GetPathHalfwayPoint()

    end
    -- no other long paths! just avoid the other guys if we can
    for _, hunter in RandomPairs( otherHunters ) do
        if not IsValid( hunter ) then continue end
        if hunter.IsSeeEnemy and IsValid( hunter:GetEnemy() ) then
            -- between hunter and enemy
            return ( hunter:GetPos() + hunter:GetEnemy():GetPos() ) / 2

        else
            return hunter:GetPos()

        end
    end
end

do
    local debugging = GetConVar( "term_debughearing" ):GetBool()
    cvars.AddChangeCallback( "term_debughearing", function( _name, _old, new )
        debugging = tobool( new )

    end )

    local function hearingDebugPrint( ... )
        if not debugging then return end
        permaPrint( "debughearing: " .. ... )

    end

    -- bots tune out things that make noise constantly
    -- scores decay, so they measure how often something makes noise
    -- a one off noise scores 1, so it always gets investigated
    local boredomHalfLife = 30
    local boredomIgnoreStart = 3 -- quieter than this, always investigate
    local boredomIgnoreAlways = 8 -- noisier than this, never investigate
    local boredomWeight = 1 -- a normal, boring noise
    local boredomValuableWeight = 0.25 -- gunshots and the like, barely habituate
    local boredomForget = 0.1 -- drop records that decayed below this
    local boredomPruneDelay = 60

    local function decayedBoredom( rec, now )
        return rec.score * 0.5 ^ ( ( now - rec.lastHeard ) / boredomHalfLife )

    end

    local function pruneBoredom( self, heardCounts, now )
        if ( self.nextBoredomPrune or 0 ) > now then return end
        self.nextBoredomPrune = now + boredomPruneDelay

        for id, rec in pairs( heardCounts ) do
            if decayedBoredom( rec, now ) < boredomForget then
                heardCounts[id] = nil

            end
        end
    end

    --[[------------------------------------
        Name: ENT:SaveSoundHint
        Desc: Remembers a sound for the bot to go investigate, replacing the last one.
            Emitters that make noise too often get tuned out, their sounds are dropped here.
            Players/npcs/nextbots are always worth hearing, they never get tuned out.
        Arg1: Vector | source | Where the sound came from.
        Arg2: bool | valuable | Worth caring about? Never goes stale, and barely habituates.
        Arg3: Entity | emitter | What made the sound. Optional, no emitter means no habituation.
        Ret1:
    --]]------------------------------------
    function ENT:SaveSoundHint( source, valuable, emitter )
        local now = CurTime()

        if IsValid( emitter ) then
            -- from someone on my team? ignore this sound
            if pals( self, emitter ) then
                return

            -- not from a player or npc? ignore this emitter if its spamming sounds
            elseif not ( isPlayer( emitter ) or isNextbotOrNpcEnt( emitter ) ) then
                local heardCounts = self.heardThingCounts
                local id = emitter:GetCreationID()

                local rec = heardCounts[id]
                if rec then
                    rec.score = decayedBoredom( rec, now )

                else
                    rec = { score = 0 }
                    heardCounts[id] = rec

                end
                rec.score = rec.score + ( valuable and boredomValuableWeight or boredomWeight )
                rec.lastHeard = now

                pruneBoredom( self, heardCounts, now )

                local ignoreChance = ( rec.score - boredomIgnoreStart ) / ( boredomIgnoreAlways - boredomIgnoreStart )
                if ignoreChance > 0 and math.random() < ignoreChance then return end

            end
        end

        if debugging then -- only do string assembly if debugging
            hearingDebugPrint( tostring( self ) .. " heard " .. tostring( emitter ) )
            local color = Color( 200, 200, 200, 50 )
            if valuable then
                color:SetUnpacked( 0, 255, 0, 100 )

            end
            debugoverlay.Line( self:GetPos(), source, 5, color, true )

        end

        local soundHint = {}
        soundHint.emitter = emitter
        soundHint.source = source
        soundHint.valuable = valuable
        soundHint.time = now

        self.lastHeardSoundHint = soundHint

    end

    --[[------------------------------------
        Name: ENT:validSoundHint
        Desc: Is the last heard sound hint still worth chasing?
            Sounds from emitters we've tuned out never get stored, see SaveSoundHint.
        Arg1:
        Ret1: bool | true if the hint is worth following. false if there's no hint, or a non-valuable one went stale.
    --]]------------------------------------
    function ENT:validSoundHint()
        local hint = self.lastHeardSoundHint
        if not hint then return false end

        if not hint.valuable and ( CurTime() - hint.time ) > 10 then return false end

        return true

    end
end

--[[------------------------------------
    Name: ENT:RegisterForcedEnemyCheckPos
    Desc: Remembers where an enemy was, keyed by their creation id, so movement_approachforcedcheckposition can go sweep those spots later.
        returns early if bot doesn't have the movement_approachforcedcheckposition task
        Fodder never bother.
    Arg1: Entity | enemy | Enemy whose position to stash.
    Ret1:
--]]------------------------------------
function ENT:RegisterForcedEnemyCheckPos( enemy )
    local myTbl = entMeta.GetTable( self )

    if myTbl.IsFodder then return end

    local checkPositions = myTbl.forcedCheckPositions
    if checkPositions == false then return end

    if not IsValid( enemy ) then return end

    if not checkPositions then
        if not self:HasTask( "movement_approachforcedcheckposition" ) then
            myTbl.forcedCheckPositions = false
            return

        else
            checkPositions = {}
            myTbl.forcedCheckPositions = checkPositions

        end
    end

    checkPositions[enemy:GetCreationID()] = enemy:GetPos()

end

function ENT:HandleFakeCrouching( data, enemy )
    -- disgusied terms crouch and jump at the same time as their disguise
    local copying = self:GetNWEntity( "disguisedterminatorsmimictarget", nil )
    if not IsValid( copying ) then
        copying = enemy

    end
    if not IsValid( enemy ) then return end
    if enemy.terminator_CantConvinceImFriendly then return end
    if not ( data.baitcrouching or enemy.terminator_crouchingbaited == self ) then return end

    if not data.distToEnemyOld then
        data.distToEnemyOld = self.DistToEnemy

    elseif self.DistToEnemy > data.distToEnemyOld then
        self.forcedShouldWalk = 0
        data.distToEnemyOld = math.Clamp( self.DistToEnemy, data.distToEnemyOld, data.distToEnemyOld + 5 )
        return

    elseif self.DistToEnemy < data.distToEnemyOld then
        data.distToEnemyOld = self.DistToEnemy
        self.forcedShouldWalk = CurTime() + 1

    end

    data.baitcrouching = data.baitcrouching or CurTime()
    data.crouchbaitcount = data.crouchbaitcount or 0
    data.unpromptedcrouches = data.unpromptedcrouches or 0
    data.foolingjumpcount = data.foolingjumpcount or 0
    data.nextfoolingjump = data.nextfoolingjump or 0
    data.dofoolingjump = data.dofoolingjump or math.huge
    local crouch = 0

    local timeSinceStart = CurTime() - data.baitcrouching

    if copying:IsOnGround() then
        data.wasOnGround = true

    end
    if timeSinceStart > 0.5 and not copying:IsOnGround() and data.wasOnGround and data.nextfoolingjump < CurTime() then
        data.dofoolingjump = CurTime() + 0.25
        data.foolingjumpcount = data.foolingjumpcount + 1
        data.nextfoolingjump = CurTime() + 1 + data.foolingjumpcount * 5

    elseif data.dofoolingjump < CurTime() then
        data.dofoolingjump = math.huge
        self:Jump( 40 )

    elseif timeSinceStart > 0.5 and copying:IsOnGround() and copying.Crouching and copying:Crouching() then
        data.unpromptedcrouches = 0
        if data.didanunpromptedcrouchtimeout and data.slinkAway then
            data.slinkAway = data.slinkAway + -10

        elseif data.slinkAway then
            data.slinkAway = data.slinkAway + 0.75
            data.foolingjumpcount = data.foolingjumpcount + -1

        end
        crouch = 0.25

    elseif timeSinceStart > data.crouchbaitcount + -data.unpromptedcrouches * 0.55 and data.unpromptedcrouches < 4 then
        data.foolingjumpcount = data.foolingjumpcount + -0.5
        data.unpromptedcrouches = data.unpromptedcrouches + 1
        data.resetunpromptedcrouches = CurTime() + 3
        if data.slinkAway then
            data.slinkAway = data.slinkAway + 0.75
        end
        crouch = 0.3

    elseif data.resetunpromptedcrouches and data.resetunpromptedcrouches < CurTime() then
        data.didanunpromptedcrouchtimeout = true
        data.unpromptedcrouches = 0
        data.foolingjumpcount = 0

    end
    if crouch > 0 then
        data.crouchbaitcount = data.crouchbaitcount + 1
        self.overrideCrouch = CurTime() + crouch

    end
end

local coroutine_isyieldable = coroutine.isyieldable
local coroutine_yield = coroutine.yield

--[[------------------------------------
    Name: ENT:GetNearbyAllies
    Desc: Living bots on our team within InformRadius, excluding ourselves.
        Returns a table cached for 2 seconds, don't mutate it, copy it first.
        The bots in it are not revalidated, an ally can die within those 2 seconds, so IsValid them.
    Ret1: table | Sequential list of ally entities. Empty if InformRadius is 0.
--]]------------------------------------
function ENT:GetNearbyAllies()
    local cache = self.term_NearbyAlliesCache
    if cache then return cache end

    -- more optimized on x64
    local yieldable = coroutine_isyieldable and coroutine_isyieldable() or false

    if yieldable then
        coroutine_yield()

    end

    local myTbl = entMeta.GetTable( self )

    local allies = {}
    local informRad = myTbl.InformRadius

    if informRad > 0 then
        local myPos = self:GetPos()
        -- first chunk of the class, terminator_nextbot_slower becomes terminator
        -- for stuff based off this with stuff that doesnt start with terminator_
        -- pals() does the real filtering, this only narrows the ents scan
        local classNameStart = string.match( self:GetClass(), "^(.-)_" )
        for i, ent in ipairs( ents.FindByClass( classNameStart .. "*" ) ) do
            if yieldable and i % 20 == 19 then
                coroutine_yield()

            end
            if ent == self or not pals( self, ent ) or myPos:DistToSqr( ent:GetPos() ) > informRad^2 then continue end
            table.insert( allies, ent )

        end
    end

    myTbl.term_NearbyAlliesCache = allies
    local invalidateDelay = 2
    if self.IsFodder then
        invalidateDelay = 4

    end
    timer.Simple( invalidateDelay, function()
        if not IsValid( self ) then return end
        myTbl.term_NearbyAlliesCache = nil

    end )
    return allies

end

-- ignore enemies that aren't taking damage!
-- this is reset in damageandhealth when bots are damaged
-- and when players respawn
-- any damage snaps the count down to -1000, and every hit after that takes off another 100,
-- there's no floor. it only climbs back 1 per judge, so the longer a fight goes,
-- the longer a bot has to watch an enemy shrug off damage before it writes them off
function ENT:JudgeEnemy( enemy )
    if not self.JudgesEnemies then return end
    local judgeableWeapon = self:IsFists()
    if not judgeableWeapon then
        local myWeapon = self:GetActiveWeapon()
        if IsValid( myWeapon ) then
            judgeableWeapon = self:Term_GetTrackedDamage( entMeta.GetTable( self ), myWeapon ) > 10

        end
    end

    if not judgeableWeapon then return end

    local currHealth = enemy:Health()
    local noChangeCount = enemy.term_NoHealthChangeCount or 0

    if currHealth <= 0 then
        enemy.term_NoHealthChangeCount = math.min( -1000, noChangeCount + -100 )
        return

    end

    local oldHealth = enemy.term_OldHealth or 0

    if oldHealth == currHealth then
        noChangeCount = noChangeCount + 1
        enemy.term_NoHealthChangeCount = noChangeCount

    else
        enemy.term_NoHealthChangeCount = math.min( -1000, noChangeCount + -100 )

    end

    enemy.term_OldHealth = currHealth

end

hook.Add( "terminator_nextbot_oneterm_exists", "setup_nohealthchange_reset", function()
    hook.Add( "PlayerSpawn", "terminator_reset_nohealthchangecount", function( ply )
        local noChangeCount = ply.term_NoHealthChangeCount or 0
        ply.term_NoHealthChangeCount = math.min( 0, noChangeCount + -100 )
        ply.term_OldHealth = nil

    end )
end )
hook.Add( "terminator_nextbot_noterms_exist", "setup_nohealthchange_reset", function()
    hook.Remove( "PlayerSpawn", "terminator_reset_nohealthchangecount" )
    for _, ply in player.Iterator() do
        --ply.term_NoHealthChangeCount = nil -- dont clean this up, too lame for bots to restart the whole process again
        ply.term_OldHealth = nil

    end
end )

local vec_up25 = Vector( 0, 0, 25 )
local coroutine_yield = coroutine.yield

function ENT:Term_LookAround( myTbl )
    local pathIsValid = myTbl.PathIsValid( self )
    if not pathIsValid then return end

    local cur = CurTime()
    local myPos = entMeta.GetPos( self )

    local myArea = myTbl.GetCurrentNavArea( self, myTbl )
    local _, aheadSegment = myTbl.GetNextPathArea( self, myArea ) -- top of the jump
    if not aheadSegment then
        aheadSegment = myTbl.GetPath( self, myTbl ):GetCurrentGoal()

    end

    local laddering = myTbl.terminator_HandlingLadder

    local lookAtGoalTime = myTbl.term_LookAtPathGoal or 0
    local lookAtGoal = lookAtGoalTime > cur and pathIsValid

    local disrespecting = myTbl.GetCachedDisrespector( self )
    local speedToStopLookingFarAhead = terminator_Extras.term_DefaultSpeedToAimAtProps
    if IsValid( disrespecting ) then
        local myNearestPointToIt = self:NearestPoint( disrespecting:WorldSpaceCenter() )
        local itsNearestPointToMyNearestPoint = disrespecting:NearestPoint( myNearestPointToIt )
        if myNearestPointToIt:DistToSqr( itsNearestPointToMyNearestPoint ) < 8^2 then
            myTbl.PhysicallyPushEnt( self, disrespecting, 250 )

        end
        if not myTbl.LookAheadOnlyWhenBlocked and myTbl.EntIsInMyWay( self, disrespecting, 140, aheadSegment ) then
            speedToStopLookingFarAhead = terminator_Extras.term_InterruptedSpeedToAimAtProps

        end
    else
        disrespecting = nil

    end

    local lookAtPos
    local looksForwardWhenRunning = myTbl.LooksForwardWhenRunning
    local myVelLengSqr = myTbl.loco:GetVelocity():LengthSqr()
    local movingSlow = myVelLengSqr < speedToStopLookingFarAhead
    local sndHint = myTbl.lastHeardSoundHint
    local genericHint = myTbl.term_GenericLookAtPos
    local sndCuriosity = 0.5

    local freshnessFocus = myTbl.Term_SecondsAttentionOnLostEnemy
    if myTbl.IsReallyAngry( self ) then
        freshnessFocus = freshnessFocus * 6

    elseif myTbl.IsAngry( self ) then
        freshnessFocus = freshnessFocus * 3

    end

    coroutine_yield()

    local enemyStillFresh = ( myTbl.LastEnemySpotTime - cur ) > freshnessFocus

    local lookAtEnemyLastPos = myTbl.LookAtEnemyLastPos or 0
    local shouldLookTime = lookAtEnemyLastPos > cur

    if sndHint and sndHint.valuable then
        sndCuriosity = 2

    end

    local seeEnem = myTbl.IsSeeEnemy
    --local lookAtType

    -- look at what just damaged us
    if myTbl.TookDamagePos and ( not seeEnem or ( myTbl.TookDamagePos:Distance( myPos ) < ( myTbl.DistToEnemy * 0.75 ) and not myTbl.IsReallyAngry( self ) ) ) then
        lookAtPos = myTbl.TookDamagePos
        --lookAtType = "tookdamage"

    -- we look forward when running, look at last approach pos!
    elseif looksForwardWhenRunning and not movingSlow and myTbl.loco:GetDesiredSpeed() >= myTbl.RunSpeed then
        lookAtPos = term_LastApproachPos + vec_up25

    -- look at last intercept pos
    elseif not seeEnem and myTbl.interceptPeekTowardsEnemy and myTbl.lastInterceptTime + 2 > cur then
        lookAtPos = myTbl.lastInterceptPos
        --lookAtType = "intercept"

    -- look at sound hint
    elseif not seeEnem and sndHint and sndHint.time + sndCuriosity > cur then
        lookAtPos = sndHint.source
        --lookAtType = "soundhint"

    -- look at generic hint
    elseif not seeEnem and genericHint and genericHint.time + sndCuriosity > cur then
        lookAtPos = genericHint.source
        --lookAtType = "generichint"

    -- look at enemy last pos
    elseif lookAtGoal and pathIsValid and not seeEnem and not disrespecting and ( enemyStillFresh or shouldLookTime or ( math.random( 1, 100 ) < 2 and self:CanSeePosition( myTbl.EnemyLastPos, myTbl ) ) ) then
        if not shouldLookTime then
            myTbl.LookAtEnemyLastPos = cur + sndCuriosity

        end
        lookAtPos = myTbl.EnemyLastPos
        --lookAtType = "enemylastpos"

    -- look up the ladder
    elseif lookAtGoal and pathIsValid and not seeEnem and laddering then
        lookAtPos = myPos + self:GetVelocity() * 100
        --lookAtType = "laddering"

    -- look along the path
    elseif lookAtGoal and ( movingSlow or pathIsValid ) then
        coroutine_yield()

        -- by default, look one segment ahead
        if myTbl.IsCrouching( self ) then
            lookAtPos = aheadSegment.pos + vec_up25

        else
            lookAtPos = aheadSegment.pos + myTbl.GetViewOffset( self )

        end
        --lookAtType = "lookatpath1"

        coroutine_yield()

        -- if we're moving slow, look at what's blocking us, or down at where we're going
        if not self:IsOnGround() or movingSlow then
            if disrespecting then
                lookAtPos = myTbl.getBestPos( self, disrespecting )
                --lookAtType = "lookatpath_disrespector"

            else
                lookAtPos = aheadSegment.pos + vec_up25
                --lookAtType = "lookatpath2"

            end
            coroutine_yield()

        -- look a bit ahead
        elseif lookAtPos:DistToSqr( myPos ) < 400^2 and IsValid( myArea ) then
            -- attempt to look farther ahead
            local _, segmentAheadOfUs = myTbl.GetNextPathArea( self, myArea, 3, true )
            if segmentAheadOfUs then
                lookAtPos = segmentAheadOfUs.pos + vec_up25
                --lookAtType = "lookatpath3"

            end
            coroutine_yield()

        end
    end

    if lookAtPos then
        coroutine_yield()

        local myShoot = self:GetShootPos()
        if lookAtPos.z > myPos.z - 25 and lookAtPos.z < myPos.z + 25 then
            lookAtPos.z = myShoot.z

        end
        local ang = ( lookAtPos - myShoot ):Angle()
        local notADramaticHeightChange = ( lookAtPos.z > myPos.z + -100 ) or ( lookAtPos.z < myPos.z + 100 )
        if notADramaticHeightChange and not laddering and not IsValid( disrespecting ) then
            ang.p = 0

        end

        --print( "lookatpos", lookAtType, pathIsValid )

        self:SetDesiredEyeAngles( ang )

        return true

    end
end


do
    local dynamicallyLagCompensating = {}

    function ENT:InitializeLagCompensation( myTbl )
        if game.SinglePlayer() then return end
        if myTbl.IsFodder then -- fodder enemies only get lag compensation while they have a valid enemy
            dynamicallyLagCompensating[self] = false -- register them for the system
            entMeta.CallOnRemove( self, "term_cleanupdynamic_lagcomp", function()
                dynamicallyLagCompensating[self] = nil

            end )
        else -- always lag compensated
            entMeta.SetLagCompensated( self, true )

        end
    end

    local function compensate( ent )
        if dynamicallyLagCompensating[ent] == true then return end
        dynamicallyLagCompensating[ent] = true
        ent:LagCompensation( true )

    end
    local function unCompensate( ent )
        if dynamicallyLagCompensating[ent] == false then return end
        dynamicallyLagCompensating[ent] = false
        ent:LagCompensation( false )

    end

    hook.Add( "terminator_nextbot_oneterm_exists", "setup_dynamic_lagcomp", function()
        hook.Add( "terminator_spotenemy", "term_dynamic_lagcomp", function( term, newEnemy )
            if dynamicallyLagCompensating[term] == nil then return end
            if not isPlayer( newEnemy ) then return end

            compensate( term )

        end )
        hook.Add( "terminator_enemychanged", "term_dynamic_lagcomp", function( term, newEnemy, prevEnemy )
            if dynamicallyLagCompensating[term] == nil then return end
            if isPlayer( newEnemy ) then
                compensate( term )

            elseif isPlayer( prevEnemy ) then
                unCompensate( term )

            end
        end )
        hook.Add( "terminator_loseenemy", "term_dynamic_lagcomp", function( term )
            if dynamicallyLagCompensating[term] == nil then return end
            unCompensate( term )

        end )
    end )
    hook.Add( "terminator_nextbot_noterms_exist", "teardown_dynamic_lagcomp", function()
        hook.Remove( "terminator_spotenemy", "term_dynamic_lagcomp" )
        hook.Remove( "terminator_enemychanged", "term_dynamic_lagcomp" )
        hook.Remove( "terminator_loseenemy", "term_dynamic_lagcomp" )

    end )
end


function ENT:InitializeListening( myTbl )
    if not myTbl.CanHearStuff then return end
    terminator_Extras.RegisterListener( self )

end

--[[-------------------------------------
    Name: ENT:TimeSinceEnemySpotted
    Desc: Returns how long ago the enemy was spotted.
    Arg1: myTbl | table | Table of the entity.
    Ret1: number | Seconds since enemy was spotted. inf if never spotted.
--]]-------------------------------------
function ENT:TimeSinceEnemySpotted( myTbl )
    myTbl = myTbl or entMeta.GetTable( self )

    local lastSeen = myTbl.LastEnemySpotTime
    if not lastSeen then return math.huge end

    return CurTime() - lastSeen

end

--[[-------------------------------------
    Name: ENT:GetRealDuelEnemyDist
    Desc: Returns our 'dueling' distance, taking into account weapon range.
    Arg1: myTbl | table | Table of the entity.
    Ret1: number | Distance to the enemy.
--]]-------------------------------------
function ENT:GetRealDuelEnemyDist( myTbl )
    myTbl = myTbl or entMeta.GetTable( self )

    if myTbl.IsFists( self, myTbl ) then
        return myTbl.DuelEnemyDist

    end

    local wepRange = math.huge
    local wep = self:GetActiveWeapon()
    if IsValid( wep ) then
        wepRange = myTbl.GetWeaponRange( self, myTbl, wep )

    end

    local duelDist = myTbl.DuelEnemyDist
    duelDist = math.min( duelDist, wepRange )

    return duelDist

end



local function resetBoxedIn( self )
    timer.Simple( 0.25, function()
        if not IsValid( self ) then return end
        self.term_CachedIsBoxedIn = nil

    end )
end

function ENT:EnemyIsBoxedIn()
    local enemy = self:GetEnemy()
    if not IsValid( enemy ) then return end

    local cachedBoxedIn = self.term_CachedIsBoxedIn
    if cachedBoxedIn ~= nil then return cachedBoxedIn end

    local enemysNavArea = terminator_Extras.getNearestPosOnNav( enemy:GetPos() ).area
    if not IsValid( enemysNavArea ) then
        resetBoxedIn( self )
        self.term_CachedIsBoxedIn = false
        return false

    end
    local stepH = self.loco:GetStepHeight()

    local dangerAreas = {}
    local allies = { self }
    terminator_Extras.tableAdd( allies, self:GetNearbyAllies() )

    for _, ally in ipairs( allies ) do
        if not IsValid( ally ) then continue end
        terminator_Extras.tableAdd( dangerAreas, navmesh.Find( ally:GetPos(), 350, stepH, stepH ) )

    end

    local areasThatAreEntrance = {}
    for _, entranceArea in ipairs( dangerAreas ) do
        areasThatAreEntrance[entranceArea] = true

    end
    -- not boxed in, we're just close
    if areasThatAreEntrance[enemysNavArea] then
        resetBoxedIn( self )
        return false

    end

    local scoreData = {}
    scoreData.hasEscape = nil
    scoreData.decreasingScores = {}
    scoreData.hasEscape = nil

    local scoreFunction = function( scoreData, area1, area2 )
        if area2:IsBlocked() then return 0 end
        if #area2:GetLadders() >= 1 then scoreData.hasEscape = true return math.huge end

        local area1Id = area1:GetID()
        local area2Id = area2:GetID()
        local score = scoreData.decreasingScores[area1Id] or 10000

        if areasThatAreEntrance[ area2 ] then
            return 0

        end
        scoreData.decreasingScores[area2Id] = score + -1

        --debugoverlay.Text( area2:GetCenter() + Vector( 0,0,10 ), tostring( score ), 8 )

        return score

    end

    local checkRadius = 1350
    local _, _, escaped = self:findValidNavResult( scoreData, enemy:GetPos(), checkRadius, scoreFunction, 10 )

    local boxedIn = not escaped and not scoreData.hasEscape

    self.term_CachedIsBoxedIn = boxedIn
    resetBoxedIn( self )
    return boxedIn

end



function ENT:inSeriousDanger()
    if self:getLostHealth() > 100 then return true end
    if sound.GetLoudestSoundHint( SOUND_DANGER, self:GetPos() ) then return true end
    if self.DistToEnemy < 800 and self:EnemyIsLethalInMelee() then return true end

end

function ENT:EnemyIsUnkillable( enemy )
    if not enemy then
        enemy = self:GetEnemy()

    end
    if not IsValid( enemy ) then return end

    local unkillable = ( entMeta.Health( enemy ) > 10000 ) or ( enemy.HasGodMode and enemy:HasGodMode() )

    local increasedPriorities = self.terminator_IncreasedPriorities or {}

    if unkillable and not increasedPriorities[enemy] then
        self.terminator_IncreasedPriorities = increasedPriorities
        self:Term_SetEntityRelationship( enemy, D_HT, 2000 )

    end
    return unkillable

end

function ENT:EnemyIsLethalInMelee( enemy )
    enemy = enemy or self:GetEnemy()
    if not IsValid( enemy ) then return end

    if self.IsEldritch then return end -- im the lethal one

    if enemy.IsEldritch then return true end

    local isLethalInMelee = enemy.terminator_IsLethalInMelee
    local isLethal = ( isLethalInMelee and isLethalInMelee >= 2 ) or self:EnemyIsUnkillable( enemy )

    if isLethal then return true end

end

function ENT:DistAddedByKillerEnemy( enemy )
    if not enemy or not IsValid( enemy ) then return 0 end
    if not enemy.isTerminatorHunterKiller then return 0 end

    local add = enemy.isTerminatorHunterKiller -- this num is how much health of terms this enemy has killed

    local min = 0
    if self:EnemyIsUnkillable( enemy ) then
        min = 500

    end

    local dist = math.Clamp( add / 4, min, 1500 )
    return dist

end

hook.Add( "OnNPCKilled", "terminator_markkillers", function( npc, attacker, inflictor )
    if not npc.isTerminatorHunterBased then return end
    if not attacker then return end
    if not inflictor then return end

    if attacker.isTerminatorHunterChummy == npc.isTerminatorHunterChummy then return end

    if npc:IgnoringPlayers() and attacker:IsPlayer() then return end

    local maxHp = npc:GetMaxHealth()
    local value = math.Clamp( maxHp / 500, 0, 1 )

    -- if someone has killed terminators, make them react
    local old = attacker.isTerminatorHunterKiller or 0
    if old <= 0 and value < 0.5 then return end

    attacker.isTerminatorHunterKiller = old + value

    if maxHp < 500 then return end

    if inflictor:IsWeapon() then
        local weapsWeightToTerm = npc:GetWeightOfWeapon( inflictor )
        terminator_Extras.OverrideWeaponWeight( inflictor:GetClass(), weapsWeightToTerm + 15 )

    end

    if attacker:GetPos():DistToSqr( npc:GetPos() ) < 350^2 then
        local isLethalInMelee = attacker.terminator_IsLethalInMelee or 0
        attacker.terminator_IsLethalInMelee = isLethalInMelee + 1

    end

    local timerId = "terminator_undokillerstatus_" .. attacker:GetCreationID()

    local timeToForget = 60 * 15 -- 15 mins!!!
    timer.Remove( timerId )
    timer.Create( timerId, timeToForget, 1, function()
        if not IsValid( attacker ) then return end
        attacker.isTerminatorHunterKiller = nil

    end )
end )

hook.Add( "PlayerDeath", "terminator_unmark_killers", function( plyDied, _, attacker )
    if not attacker.isTerminatorHunterChummy then return end
    if not attacker.isTerminatorHunterBased then return end

    local isLethalInMelee = plyDied.terminator_IsLethalInMelee or 0
    plyDied.terminator_IsLethalInMelee = math.Clamp( isLethalInMelee + -1, 0, math.huge )

    local oldKillerWeight = plyDied.isTerminatorHunterKiller
    if oldKillerWeight then
        plyDied.isTerminatorHunterKiller = math.Clamp( oldKillerWeight + -0.25, 0, math.huge )

        if plyDied.isTerminatorHunterKiller <= 0 then
            plyDied.isTerminatorHunterKiller = nil

        end
    end
end )

local function resetPlysKillerStatus( ply )
    ply.terminator_CantConvinceImFriendly = nil
    ply.terminator_IsLethalInMelee = nil
    ply.terminator_endFirstWatch = nil

    ply.isTerminatorHunterKiller = nil
    timer.Remove( "terminator_undokillerstatus_" .. ply:GetCreationID() )

end


hook.Add( "PostCleanupMap", "terminator_clear_playerstatuses", function()
    for _, ply in ipairs( player.GetAll() ) do
        resetPlysKillerStatus( ply )

    end
end )
hook.Add( "terminator_nextbot_noterms_exist", "terminator_clear_playerstatuses", function()
    for _, ply in player.Iterator() do
        resetPlysKillerStatus( ply )

    end
end )