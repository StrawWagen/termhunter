
local MEMORY_WEAPONIZEDNPC = 32

local coroutine = coroutine

local IsValid = IsValid
local LocalToWorld = LocalToWorld
local entMeta = FindMetaTable( "Entity" )

local IsFlagSet = entMeta.IsFlagSet

local blockRandomInfighting = CreateConVar( "terminator_block_random_infighting", 0, FCVAR_ARCHIVE, "Block random infighting?" )
local blockAllInfighting = CreateConVar( "terminator_block_infighting", 0, FCVAR_ARCHIVE, "Disable ALL infighting, even non-random infighting?" )


-- [ent] = true, props and the like, nobody's enemy, see terminator_sharedbrain/sv_enemies.lua
local notEnemyCache = terminator_Extras.enemyoverrides_notEnemyCache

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

    isPlayer = function( ent )
        return getmetatable( ent ) == plyMeta

    end
end

local pals = terminator_Extras.SharedBrain.Pals

--[[------------------------------------
    Who it fights
    finding them, noticing them, cloaks, fog, remembering them, and the enemy_handler that runs it, are the enemies hemisphere's
    see terminator_sharedbrain/sv_enemies.lua, what's under here is the terminator's fit for it
    how it feels about them is TERM_GetRelationship, below, where it aims at them EntShootPos
--------------------------------------]]

terminator_Extras.SharedBrain.Include( ENT, "enemies" )
ENT.SeesFarPlayers = true

function ENT:EnemyCandidates( myTbl )
    local myFov = myTbl.Term_FOV
    if myFov >= 180 then return ents.FindInSphere( entMeta.GetPos( self ), myTbl.MaxSeeEnemyDistance ) end
    return ents.FindInCone( myTbl.GetShootPos( self ), myTbl.GetAimVector( self, myTbl ), myTbl.MaxSeeEnemyDistance, math.cos( math.rad( myFov ) ) )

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
            An entity with Term_AimAtMyShootPos set is aimed at its GetShootPos instead,
            for ones whose server bones aren't where they're drawn.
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

        if entsTbl.Term_AimAtMyShootPos then
            return cacheEntShootPos( ent, entsTbl, ent:GetShootPos() )

        end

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

--[[------------------------------------
    Name: ENT:FeudStarting
    Desc: Before a feud with enemy is set, see terminator_Extras.MakeFeud. Its infighting, not a pure check, it can change sides.
        A teammate driven by a player is fought, it's told to come back to its side. Any other teammate only by a maniac, a maniac goes its own way.
    Arg1: Entity | enemy |
    Ret1: bool | false, no feud.
--]]------------------------------------
function ENT:FeudStarting( enemy )
    if not pals( self, enemy ) then return end
    if enemy.IsControlledByPlayer and enemy:IsControlledByPlayer() then
        enemy:AddTaskLazy( "enemyoverrides_returntonormalchummy", returnToMyChummyTask )
        return

    end
    if blockAllInfighting:GetBool() then return false end
    local myTbl = entMeta.GetTable( self )
    local imManiac = myTbl.IsManiacTerm and myTbl.IsManiacTerm( self )
    local maniacFight = imManiac or ( enemy.IsManiacTerm and enemy:IsManiacTerm() )
    if not maniacFight then return false end
    if imManiac then
        myTbl.isTerminatorHunterChummy = myTbl.isTerminatorHunterChummy .. "_manaic_" .. tostring( entMeta.GetCreationID( self ) )

    end
end

-- hates enemy, and remembers an npc as armed, the feud itself is every big vehicle's too, see autorun/server/terminator_feuds.lua
function ENT:MakeFeud( enemy )
    local priority = terminator_Extras.MakeFeud( self, enemy )
    if not priority or isPlayer( enemy ) then return end

    local myTbl = entMeta.GetTable( self )
    if enemy.GetActiveWeapon and IsValid( enemy:GetActiveWeapon() ) then
        myTbl.memorizeEntAs( self, enemy, MEMORY_WEAPONIZEDNPC )

    elseif enemy:GetPos():DistToSqr( self:GetPos() ) > 200^2 then
        myTbl.memorizeEntAs( self, enemy, MEMORY_WEAPONIZEDNPC )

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

--[[------------------------------------
    Name: ENT:CanMoveRightUpToEnemy
    Desc: Can we walk straight at the enemy, over the navmesh, without falling into a pit?
        Made for deciding whether to start GotoPosSimple (ing) towards an enemy.
        Leaping bots will simply jump over the gap.
        See ENT:CanGoStraightTo, in simplepaths.lua.
    Arg1: Entity | enemy | Enemy to check. Defaults to the current enemy.
    Ret1: bool | true if we can, or the enemy's invalid. false if there's a pit, or a wall, in the way.
--]]------------------------------------
function ENT:CanMoveRightUpToEnemy( enemy )
    local myTbl = entMeta.GetTable( self )
    if myTbl.Term_Leaps then return true end

    enemy = enemy or self:GetEnemy()
    if not IsValid( enemy ) then return true end

    return myTbl.CanGoStraightTo( self, myTbl, entMeta.GetPos( enemy ) )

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
            if not IsValid( hunter ) or not hunter.isTerminatorHunterBased then continue end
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
        if not IsValid( hunter ) or not hunter.isTerminatorHunterBased then continue end
        if not hunter:PathIsValid() then continue end
        if hunter:GetPath():GetLength() < 750 then continue end

        return hunter:GetPathHalfwayPoint()

    end
    -- no other long paths! just avoid the other guys if we can
    for _, hunter in RandomPairs( otherHunters ) do
        -- a gunship's an ally too, where it hovers is nobody's way in
        if not IsValid( hunter ) or not hunter.isTerminatorHunterBased then continue end
        if hunter.IsSeeEnemy and IsValid( hunter:GetEnemy() ) then
            -- between hunter and enemy
            return ( hunter:GetPos() + hunter:GetEnemy():GetPos() ) / 2

        else
            return hunter:GetPos()

        end
    end
end

-- SaveSoundHint, validSoundHint and InitializeListening, what it remembers hearing, see terminator_sharedbrain/sv_hearing.lua
terminator_Extras.SharedBrain.Include( ENT, "hearing" )
ENT.CanHearStuff = true -- false and the alerter never tells it anything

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

-- GetNearbyAllies, bots on its team nearby, see terminator_sharedbrain/sv_allies.lua
terminator_Extras.SharedBrain.Include( ENT, "allies" )
ENT.InformRadius = 20000 -- how far away can we share info with "allies"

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

    -- never someone on our side, a strider's health goes over 10000 with enough players on
    local onOurSide = enemy.isTerminatorHunterChummy and terminator_Extras.SharedBrain.Pals( self, enemy )
    if unkillable and not onOurSide and not increasedPriorities[enemy] then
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
    if self:EnemyIsNearVehicleDanger( enemy ) then return true end

end

--[[------------------------------------
    Vehicle danger
    ground near a strider, a gunship's target, a dropship's landing, see VehicleDangerHeat in terminator_bigvehicle_base.lua
    under ENT.TooMuchVehicleDanger it's just worth walking around, over it nobody goes in there, over 2.5 whoever's in there gets out
    a bot that's never scared needs nothing for this, its EnemyIsLethalInMelee already says so
--------------------------------------]]

local noVehicleDanger = {}
local VEHICLE_DANGER_KEEP_BACK = 2500 -- further than this from them, it's still on its way over

--[[------------------------------------
    Name: ENT:CaresAboutVehicleDanger
    Desc: Whether it's smart enough to keep away from any of this, false and it doesn't even path around it.
        Something smart that's just never scared overrides EnemyIsLethalInMelee instead.
    Arg1: table | myTbl | Optional, its GetTable().
    Ret1: bool |
--]]------------------------------------
function ENT:CaresAboutVehicleDanger( myTbl )
    myTbl = myTbl or entMeta.GetTable( self )
    return myTbl.HasBrains and not myTbl.IsStupid or false

end

--[[------------------------------------
    Name: ENT:GetVehicleDanger
    Desc: How dangerous vehicles make every area, for its side.
    Arg1: table | myTbl | Optional, its GetTable().
    Ret1: table | area id -> heat, live, don't write to it. Empty when there's none, or it doesn't care.
--]]------------------------------------
function ENT:GetVehicleDanger( myTbl )
    myTbl = myTbl or entMeta.GetTable( self )
    if not myTbl.CaresAboutVehicleDanger( self, myTbl ) then return noVehicleDanger end
    return terminator_Extras.term_Heat.GetHeatTable( "vehicle_danger", myTbl.isTerminatorHunterChummy ) or noVehicleDanger

end

--[[------------------------------------
    Name: ENT:VehicleDangerAt
    Desc: How dangerous vehicles make it at pos, 0 when it's fine.
    Arg1: Vector | pos |
    Ret1: number |
--]]------------------------------------
function ENT:VehicleDangerAt( pos )
    local vehicleDanger = self:GetVehicleDanger()
    if not next( vehicleDanger ) then return 0 end
    local area = terminator_Extras.getNearestNav( pos )
    if not IsValid( area ) then return 0 end
    return vehicleDanger[area:GetID()] or 0

end

--[[------------------------------------
    Name: ENT:EnemyIsNearVehicleDanger
    Desc: Whether enemy's a dangerous vehicle, or stood somewhere one's about to blow up.
    Arg1: Entity | enemy |
    Ret1: bool | false for bots that don't care.
--]]------------------------------------
function ENT:EnemyIsNearVehicleDanger( enemy )
    local myTbl = entMeta.GetTable( self )
    if enemy.VehicleDangerHeat then return myTbl.CaresAboutVehicleDanger( self, myTbl ) end

    -- tasks ask this many times a tick
    local cur = CurTime()
    if myTbl.term_VehicleDangerCheckedEnemy == enemy and myTbl.term_NextVehicleDangerCheck > cur then return myTbl.term_EnemyNearVehicleDanger end
    myTbl.term_VehicleDangerCheckedEnemy = enemy
    myTbl.term_NextVehicleDangerCheck = cur + 0.5
    myTbl.term_EnemyNearVehicleDanger = self:VehicleDangerAt( entMeta.GetPos( enemy ) ) >= myTbl.TooMuchVehicleDanger
    return myTbl.term_EnemyNearVehicleDanger

end

--[[------------------------------------
    Name: ENT:TooMuchVehicleDangerToApproach
    Desc: Whether it should stop closing in on enemy, and fight from further out.
        With no gun, and none to go get, sneaking up from behind is all it's got left, so that's allowed.
    Arg1: Entity | enemy |
    Ret1: bool |
--]]------------------------------------
function ENT:TooMuchVehicleDangerToApproach( enemy )
    if not IsValid( enemy ) then return false end
    if self.DistToEnemy > VEHICLE_DANGER_KEEP_BACK then return false end
    if not self:EnemyIsNearVehicleDanger( enemy ) or not self:EnemyIsLethalInMelee( enemy ) then return false end

    local wep = self:GetWeapon()
    if IsValid( wep ) and not self:IsMeleeWeapon( wep ) then return true end
    if self:canGetWeapon() then return true end
    return self:enemyBearingToMeAbs( enemy ) < 90

end

--[[------------------------------------
    Name: ENT:TooMuchThreatNear
    Desc: Whether enemy and whoever's round them are more than ENT.TooMuchThreat, within ENT.TooMuchThreatRadius. Really angry, it doesn't care how many there are.
    Arg1: Entity | enemy |
    Ret1: bool |
--]]------------------------------------
function ENT:TooMuchThreatNear( enemy )
    if self:IsReallyAngry() then return false end
    local myTbl = entMeta.GetTable( self )
    return self:ThreatNear( entMeta.GetPos( enemy ), myTbl.TooMuchThreatRadius ) > myTbl.TooMuchThreat

end

--[[------------------------------------
    Name: ENT:TooDangerousToApproach
    Desc: Whether walking up to enemy is a bad idea, they're lethal up close, or they and whoever's round them are more than ENT.TooMuchThreat.
        Really angry, or too dumb, it doesn't care how many there are.
    Arg1: Entity | enemy |
    Ret1: bool |
--]]------------------------------------
function ENT:TooDangerousToApproach( enemy )
    if not IsValid( enemy ) then return false end
    if self:EnemyIsLethalInMelee( enemy ) then return true end

    local myTbl = entMeta.GetTable( self )
    if not myTbl.HasBrains or myTbl.IsStupid or myTbl.IsEldritch then return false end
    return self:TooMuchThreatNear( enemy )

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