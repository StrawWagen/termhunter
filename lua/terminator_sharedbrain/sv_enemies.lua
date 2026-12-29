-- the enemies hemisphere, who a bot fights, how it notices them, what it remembers of them, and which one it goes for
-- the terminator's, years of fixes, cloaks, fog, dead npcs, addons' vetoes, every bot gets all of them
--
-- terminator_Extras.SharedBrain.Include( ENT, "enemies" ) -- needs hearing's CanHearStuff, breaking, and thinking
-- ENT.MyTasks = { enemy_handler = terminator_Extras.SharedBrain.EnemyHandler } -- the task that runs it all, start reading there, at the bottom
-- myTbl.InitializeEnemies( self, myTbl ) -- as it spawns, before anything else asks
--
-- a base says how it does each of these, under its include
--   ENT:EnemyCandidates( myTbl ), everyone worth looking at, ENT:TERM_GetRelationship( myTbl, ent ), how it feels about them
--   ENT:GetShootPos(), where it looks from, ENT:GetEyeAngles(), which way, where its body faces unless it says, ENT:EntShootPos( ent ), where it aims at ent
--   ENT.MaxSeeEnemyDistance, ForgetEnemyTime, CloseEnemyDistance, Term_FOV
--   ENT.SeesFarPlayers = true -- with nobody to fight it looks for players past MaxSeeEnemyDistance too
--   ENT.GivesUpOnEnemies = true -- unseen for ForgetEnemyTime, it stops fighting them, a terminator never does
--
-- a bot that picks its fights its own way, use these, never a ShouldBeEnemy that's always false and a memory of its own
--   function ENT:ShouldBeEnemy( ent, fov, myTbl, entsTbl ) end -- veto someone, call the BaseClass's for everyone else
--   function ENT:ScoreEnemy( ent, priority ) end -- who it'd rather fight, of those it sees
--   PickEnemy = function( self, data, enemy ) end -- in a task, take the choice over, see EnemyHandler
--   ["shooting_handler"] = false -- in a terminator's MyTasks, it still knows its enemy, only its own tasks attack
--   self:GetLastEnemyPosition( ent ), self:GetKnownEnemies() -- what it remembers
--   self:ThreatNear( pos, radius ), self:ThreatOf( ent ) -- how dangerous they are, together, and each
local SharedBrain = terminator_Extras.SharedBrain
local methods = SharedBrain.Hemisphere( "enemies" )

local entMeta = FindMetaTable( "Entity" )
local vecMeta = FindMetaTable( "Vector" )
local npcMeta = FindMetaTable( "NPC" )
local nextbotMeta = FindMetaTable( "NextBot" )
local plyMeta = FindMetaTable( "Player" )

local IsFlagSet = entMeta.IsFlagSet
local IsValid = IsValid
local CurTime = CurTime
local isentity = isentity
local getmetatable = getmetatable
local math_abs = math.abs
local coroutine_yield = coroutine.yield

local MEMORY_WEAPONIZEDNPC = 32
local pals = SharedBrain.Pals

local function isPlayer( ent )
    return getmetatable( ent ) == plyMeta

end

local function isNpcEnt( ent )
    return getmetatable( ent ) == npcMeta

end

local function isNextbotEnt( ent )
    return getmetatable( ent ) == nextbotMeta

end

-- a nextbot's GetRangeTo is from the nearest point on it, an npc has none
local function getRangeTo( self, ent )
    if isNextbotEnt( self ) then return self:GetRangeTo( ent ) end
    return vecMeta.Distance( entMeta.GetPos( self ), entMeta.GetPos( ent ) )

end

--[[------------------------------------
    Who its brain's fighting
    a nextbot's GetEnemy, an engine npc's engine has an enemy of its own, a big vehicle keeps its brain's apart, see terminator_bigvehicle_base.lua
    everything shared asks these, not GetEnemy
--------------------------------------]]

function methods:GetBrainEnemy()
    return entMeta.GetTable( self ).GetEnemy( self )

end

function methods:SetBrainEnemy( enemy )
    entMeta.GetTable( self ).SetEnemy( self, enemy )

end

--[[------------------------------------
    What it remembers of them
--------------------------------------]]

--[[------------------------------------
    Name: ENT:InitializeEnemies
    Desc: Its memory, empty, and where its enemy was last, where it is, so they're never nil.
    Arg1: table | myTbl |
--]]------------------------------------
function methods:InitializeEnemies( myTbl )
    local myPos = entMeta.GetPos( self )
    myTbl.m_EnemiesMemory = {} -- [ent] = { lastupdate, pos }
    myTbl.EnemyLastPos = myPos
    myTbl.LastEnemyShootPos = myPos
    myTbl.EnemyLastPosOffsetted = myPos

end

--[[------------------------------------
    Name: ENT:UpdateEnemyMemory
    Desc: It knows where enemy is, as of now.
    Arg1: Entity | enemy |
    Arg2: Vector | pos | Where they're standing, not where it'd aim.
--]]------------------------------------
function methods:UpdateEnemyMemory( enemy, pos )
    local memories = entMeta.GetTable( self ).m_EnemiesMemory
    local memory = memories[enemy]
    if not memory then
        memory = {}
        memories[enemy] = memory

    end
    memory.lastupdate = CurTime()
    memory.pos = pos

end

--[[------------------------------------
    Name: ENT:ClearEnemyMemory
    Desc: Forgets everything the bot knows about an entity.
        If it was the bot's current enemy, drops it and runs the terminator_engagedenemywasbad hook.
    Arg1: Entity | enemy | Entity to forget. Defaults to the current enemy.
    Ret1:
--]]------------------------------------
function methods:ClearEnemyMemory( enemy )
    enemy = enemy or self:GetBrainEnemy()
    self.m_EnemiesMemory[enemy] = nil

    if self:GetBrainEnemy() == enemy then
        self:SetBrainEnemy( NULL )
        hook.Run( "terminator_engagedenemywasbad", self, enemy )

    end
end

--[[------------------------------------
    Name: ENT:GetKnownEnemies
    Desc: Everyone in its memory it'd still fight.
    Ret1: table | sequential
--]]------------------------------------
function methods:GetKnownEnemies()
    local known = {}
    for ent in pairs( entMeta.GetTable( self ).m_EnemiesMemory ) do known[#known + 1] = ent end
    -- checked after, ShouldBeEnemy can add to its memory
    for i = #known, 1, -1 do
        if not IsValid( known[i] ) or not self:ShouldBeEnemy( known[i] ) then table.remove( known, i ) end

    end
    return known

end

--[[------------------------------------
    Name: ENT:GetLastEnemyPosition
    Desc: Where it last knew enemy was.
    Arg1: Entity | enemy |
    Ret1: Vector or nil | nil when it doesn't remember them.
    Ret2: number or nil | When, CurTime.
--]]------------------------------------
function methods:GetLastEnemyPosition( enemy )
    local memory = entMeta.GetTable( self ).m_EnemiesMemory[enemy]
    if not memory then return end
    return memory.pos, memory.lastupdate

end

--[[------------------------------------
    Name: ENT:HaveEnemy
    Desc: Whether it's fighting someone, and still should be.
    Ret1: bool |
--]]------------------------------------
function methods:HaveEnemy()
    local enemy = self:GetBrainEnemy()
    return IsValid( enemy ) and self:ShouldBeEnemy( enemy )

end

--[[------------------------------------
    Seeing them
--------------------------------------]]

local fogRange
local nextFogCheck = 0

-- from CFC's LFS fork, code by reeedox
local function findFogRange()
    local fogController = ents.FindByClass( "env_fog_controller" )[1]
    if not IsValid( fogController ) then return end

    local farZ = fogController:GetKeyValues().farz
    if not farZ or farZ <= 0 then return end
    return farZ

end

--[[------------------------------------
    Name: ENT:IsBeyondFog
    Desc: Whether something dist away is lost in the map's fog.
    Arg1: number | dist |
    Ret1: bool or nil | nil when there's no fog
--]]------------------------------------
function methods:IsBeyondFog( dist )
    if nextFogCheck < CurTime() then
        nextFogCheck = CurTime() + 5
        fogRange = findFogRange()

    end
    if not fogRange then return end
    return dist > fogRange

end

--[[------------------------------------
    Name: ENT:GetEyeAngles
    Desc: Which way it's looking, its body's angles, with its aim's pitch if it aims apart from its body, as a terminator does.
        The client's is in terminator_nextbot_base's shared.lua, smoothed for whoever's driving it.
    Ret1: Angle |
--]]------------------------------------
function methods:GetEyeAngles()
    local ang = entMeta.GetAngles( self )
    local getAimPitch = entMeta.GetTable( self ).GetAimPitch
    if getAimPitch then ang.p = getAimPitch( self ) end
    return ang

end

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
    local fovInverse = terminator_Extras.BearingToPos( myPos, myAng, checkPos, myAng )
    return ( math_abs( fovInverse ) - 180 ) > -fov

end
methods.PosIsInFov = PosIsInFov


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
methods.IsInMyFov = IsInMyFov

--[[------------------------------------
    Name: ENT:CanSeePosition
    Desc: Checks if the bot can see the position.
    Arg1: check - Vector or Entity to check.
    Arg2: myTbl - Optimisation, entMeta.GetTable( self )
    Arg3: checksTbl - Optimisation, entMeta.GetTable( check )
    Ret1: bool - true if can see, false otherwise
--]]------------------------------------
function methods:CanSeePosition( check, myTbl, checksTbl )
    myTbl = myTbl or entMeta.GetTable( self )
    local pos = check
    if isentity( check ) then
        pos = myTbl.EntShootPos( self, check, checksTbl )

    end

    local tr = util.TraceLine( {
        start = myTbl.GetShootPos( self ),
        endpos = pos,
        mask = myTbl.LineOfSightMask or MASK_BLOCKLOS,
        filter = self
    } )

    local seeBasic = not tr.Hit or ( isentity( check ) and tr.Entity == check )
    return seeBasic

end

--[[------------------------------------
    Cloaks
--------------------------------------]]

-- massive savings with lots of enemies ( like, 40+ enemies )
-- shared between all bots on purpose, one bot's answer is close enough for the rest
-- never what's only true of one bot, that it's already watching them, or right next to them, they'd be seen by everyone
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
    local myTbl = entMeta.GetTable( me )
    -- i see enemy, make the chance of losing them really small
    local alreadySeeingThem = myTbl.IsSeeEnemy and myTbl.GetBrainEnemy( me ) == enemy
    if not alreadySeeingThem then
        local cached = getCachedShouldNotSee( enemy )
        if cached ~= nil then return cached end

    end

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

    if alreadySeeingThem and spotRoll > stealth * 0.01 then return false end

    local heardBump = 0
    local investigateRadius = hintRadiusMax

    local lastEmit = enemy.term_LastSoundEmit
    local heardThem = myTbl.CanHearStuff and lastEmit and lastEmit.time > CurTime() - hearingMemory and lastEmit.range^2 > enemDistSqr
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
            myTbl.UpdateEnemyMemory( me, enemy, potentialPos )
            myTbl.EnemyLastPos = potentialPos

        end
    end

    local reallyClose = enemDistSqr < 100^2
    if reallyClose then return false end

    if trulyInvisible then return cacheShouldNotSee( enemy, true ) end

    local spotted = spotRoll + heardBump * hearingSpotScale >= stealth
    return cacheShouldNotSee( enemy, not spotted )

end

--[[------------------------------------
    Who it fights
--------------------------------------]]

-- i love overoptimisation
-- [ent] = true, this cache is used to skip alot of _index calls, perf, on checking if props, static things are enemies
-- emptied, never replaced, so the hot loops can keep it in a local
local notEnemyCache = terminator_Extras.enemyoverrides_notEnemyCache or {}
terminator_Extras.enemyoverrides_notEnemyCache = notEnemyCache
timer.Create( "term_cache_isnotenemy", 5, 0, function() table.Empty( notEnemyCache ) end )

local FL_NOTARGET = FL_NOTARGET
local FL_OBJECT = FL_OBJECT

--[[------------------------------------
    Name: ENT:CouldBeEnemy
    Desc: Would it fight this entity at all, whether it's noticed them or not? Most ents never make it past the first few checks.
        For what doesn't care if they're seen, the strider's feet go for anyone it'd fight. Finding someone to fight is ShouldBeEnemy's.
        Addons can veto any target with the terminator_blocktarget hook.
    Arg1: Entity | ent | Entity to judge.
    Arg2: table | myTbl | Optimisation, entMeta.GetTable( self )
    Arg3: table | entsTbl | Optimisation, entMeta.GetTable( ent )
    Ret1: bool |
--]]------------------------------------
function methods:CouldBeEnemy( ent, myTbl, entsTbl )
    if notEnemyCache[ent] then return false end

    if IsFlagSet( ent, FL_NOTARGET ) then
        return false

    end
    local isObject = IsFlagSet( ent, FL_OBJECT )
    local isPly = isPlayer( ent )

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

    local memory, _ = myTbl.getMemoryOfObject( self, myTbl, ent )
    local knowsItsAnEnemy = memory == MEMORY_WEAPONIZEDNPC or myTbl.TERM_GetRelationship( self, myTbl, ent ) == D_HT or krangledKiller
    if not knowsItsAnEnemy then return false end

    -- this should not be an enemy
    if hook.Run( "terminator_blocktarget", self, ent ) == true then return false end

    return true

end

--[[------------------------------------
    Name: ENT:ShouldBeEnemy
    Desc: Is this entity worth fighting, right now? It'd fight them, see CouldBeEnemy, and it'd notice them, in its fov, near enough, not lost in fog, or cloaked.
        Everything that finds an enemy, or keeps one, asks this. A bot can override it to veto someone.
    Arg1: Entity | ent | Entity to judge.
    Arg2: number | fov | Our Term_FOV. Ents outside it are ignored, unless they're within 200 units.
        false skips the fov check, for enemies we already know about.
    Arg3: table | myTbl | Optimisation, entMeta.GetTable( self )
    Arg4: table | entsTbl | Optimisation, entMeta.GetTable( ent )
    Ret1: bool | Should we treat this entity as an enemy?
--]]------------------------------------
function methods:ShouldBeEnemy( ent, fov, myTbl, entsTbl )
    myTbl = myTbl or entMeta.GetTable( self )
    if not myTbl.CouldBeEnemy( self, ent, myTbl, entsTbl ) then return false end

    local isPly = isPlayer( ent )
    local rangeTo = getRangeTo( self, ent )

    local maxSeeingDist = myTbl.MaxSeeEnemyDistance

    -- ignore fov if really close
    if fov ~= false and rangeTo > 200 and not IsInMyFov( self, ent, fov or myTbl.Term_FOV ) then return false end

    if isPly then -- ignore maxSeeingDist for plys
        if myTbl.IsBeyondFog( self, rangeTo ) then -- but dont ignore fog 
            return false

        end
    elseif rangeTo > maxSeeingDist then
        return false

    end

    -- if player then, if they are transparent, randomly don't see them, unless we already saw them.
    if isPly and shouldNotSeeEnemy( self, ent ) then return false end

    -- if we're attacking this enemy but they aren't attacking back, or taking any damage
    -- probably some kind of unkillable thing we shouldn't be attacking
    local noHealthChangeCount = entMeta.GetTable( ent ).term_NoHealthChangeCount
    if myTbl.JudgesEnemies and noHealthChangeCount then
        local weirdUnkillable = noHealthChangeCount > 50 and noHealthChangeCount >= ( 100 + ( entMeta.GetCreationID( self ) % 100 ) )
        if weirdUnkillable then return false end

    end

    return true

end

--[[------------------------------------
    Finding them
--------------------------------------]]

local function processFindingEnt( self, myTbl, ent, fodder, myFov, ShouldBeEnemy, CanSeePosition, UpdateEnemyMemory )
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

    UpdateEnemyMemory( self, ent, entMeta.GetPos( ent ) )
    return true

end

-- a search takes a few ticks, someone it saw at the start can be dead by the end
local function stillJustSeen( justSeen, ent )
    return justSeen and justSeen[ent] and entMeta.Health( ent ) > 0

end

--[[------------------------------------
    Name: ENT:FindEnemies
    Desc: Looks for enemies, everyone it sees goes in its memory.
        Hand what it returns to ForgetOldEnemies and FindPriorityEnemy, and they won't check those enemies all over again.
    Arg1: table | myTbl | Optimisation, entMeta.GetTable( self )
    Ret1: table or nil | [ent] = true, who it just saw, only for fodder. Never players, their cloaks have to beat every check, not one.
--]]------------------------------------
function methods:FindEnemies( myTbl )
    myTbl = myTbl or entMeta.GetTable( self )
    local fodder = myTbl.IsFodder
    local ShouldBeEnemy = myTbl.ShouldBeEnemy
    local CanSeePosition = myTbl.CanSeePosition
    local UpdateEnemyMemory = myTbl.UpdateEnemyMemory
    local myFov = myTbl.Term_FOV

    if fodder then coroutine_yield() end

    local found = myTbl.EnemyCandidates( self, myTbl )

    coroutine_yield() -- very expensive yield for cheap enemies :( 

    local justSeen = fodder and {} or nil
    for i, ent in ipairs( found ) do
        if fodder and ( i % 30 == 15 ) then
            coroutine_yield()

        end
        local seen = processFindingEnt( self, myTbl, ent, fodder, myFov, ShouldBeEnemy, CanSeePosition, UpdateEnemyMemory )
        if seen and justSeen and not isPlayer( ent ) then justSeen[ent] = true end

    end
    return justSeen

end

--[[------------------------------------
    Name: ENT:ForgetOldEnemies
    Desc: (INTERNAL) Clears bot memory from enemies that not valid, not updating very long time or not should be enemy.
    Arg1: table | myTbl |
    Arg2: table or nil | justSeen | What FindEnemies returned, they're kept without another check.
--]]------------------------------------
function methods:ForgetOldEnemies( myTbl, justSeen )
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
        if IsValid( ent ) and stillJustSeen( justSeen, ent ) then continue end

        coroutine_yield()

        if ( not IsValid( ent ) ) or ( ( cur - memory.lastupdate ) >= forgetEnemyTime ) or ( not shouldBeEnemy( self, ent, false, myTbl, entMeta.GetTable( ent ) ) ) then
            clearEnemyMemory( self, ent )

        end
    end
end

--[[------------------------------------
    Name: ENT:ScoreEnemy
    Desc: How much it wants to fight ent, of everyone it sees, the highest wins, a tie the nearest, see FindPriorityEnemy.
        A stub, for a bot that has favorites, eg the strider, anyone who could hurt it comes first.
    Arg1: Entity | _ent |
    Arg2: number | priority | Its relationship's priority, a player's 1000 to a terminator, more the more of them they've killed.
    Ret1: number |
--]]------------------------------------
function methods:ScoreEnemy( _ent, priority )
    return priority

end

--[[------------------------------------
    How dangerous they are
    one number, so nothing counts a crowd or sizes up someone big its own way
    a lot of enemies packed together is high, one big one is high
    only ever the danger, how many friends it has, or how brave it is, is for whoever asks to weigh after
--------------------------------------]]

local ordinaryHealthRatio = 3 -- someone with up to this many times its health is ordinary, past it, each one more is another 1
local mostThreat = 10
local seenWithinSeconds = 5 -- old positions are a lie, GetNearbyThreats's

--[[------------------------------------
    Name: ENT:ThreatOf
    Desc: How dangerous one enemy is to it. 1 is anyone ordinary, over 3 is someone with more than 5 times its health, 10 at most.
        A class can have its own, eg the strider, someone unarmed is next to nothing.
    Arg1: Entity | enemy |
    Ret1: number | 0 when they're dead.
--]]------------------------------------
function methods:ThreatOf( enemy )
    local enemysHealth = entMeta.Health( enemy )
    if enemysHealth <= 0 then return 0 end
    local ratio = enemysHealth / math.max( entMeta.Health( self ), 1 )
    return math.Clamp( ratio - ( ordinaryHealthRatio - 1 ), 1, mostThreat )

end

--[[------------------------------------
    Name: ENT:ThreatNear
    Desc: How dangerous everyone it knows of near pos is, together, each one's ENT:ThreatOf, less the further out they are, none at radius.
        Three stood together is nearly 3, three spread out isn't.
        Only who it's seen lately, someone it hasn't can still surprise it.
    Arg1: Vector | pos |
    Arg2: number | radius |
    Arg3: Entity or nil | ignore | Leave them out, eg its enemy, for only who's round them.
    Arg4: number or nil | seenWithin | Seen this many seconds ago or less, 5 by default. Something that keeps its distance wants longer, a squad behind a wall's still there.
    Ret1: number | 0 with nobody there.
--]]------------------------------------
function methods:ThreatNear( pos, radius, ignore, seenWithin )
    seenWithin = seenWithin or seenWithinSeconds
    local myTbl = entMeta.GetTable( self )
    local cur = CurTime()
    local threat = 0
    for ent, memory in pairs( myTbl.m_EnemiesMemory ) do
        if ent == ignore or not IsValid( ent ) then continue end
        if cur - memory.lastupdate > seenWithin then continue end

        local dist = vecMeta.Distance( memory.pos, pos )
        if dist >= radius then continue end
        threat = threat + myTbl.ThreatOf( self, ent ) * ( 1 - dist / radius )

    end
    return threat

end

--[[------------------------------------
    Name: ENT:FindPriorityEnemy
    Desc: Picks the best enemy out of everything the bot remembers.
        If any visible enemy is within CloseEnemyDistance, the nearest one wins and priority stops mattering.
        Otherwise the highest ENT:ScoreEnemy wins, its relationship priority unless the bot says otherwise, ties broken by nearest.
        If it can't see any of them, falls back to the nearest last-known position.
    Arg1: table | myTbl | Optimisation, self:GetTable()
    Arg2: table or nil | justSeen | What FindEnemies returned, they count as seen without another check.
    Ret1: Entity | Best enemy, or NULL if there are none.
--]]------------------------------------
function methods:FindPriorityEnemy( myTbl, justSeen )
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
        if not stillJustSeen( justSeen, curr ) then
            local entsTbl = entMeta.GetTable( curr )
            if not myTbl.ShouldBeEnemy( self, curr, false, myTbl, entsTbl ) then continue end

            if not myTbl.CanSeePosition( self, curr, myTbl, entsTbl ) then
                notsee[#notsee + 1] = curr
                continue

            end
        end

        local rang = getRangeTo( self, curr ) ^ 2
        local _, relationshipPr = myTbl.TERM_GetRelationship( self, myTbl, curr )
        local pr = myTbl.ScoreEnemy( self, curr, relationshipPr )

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
            local rang = entMeta.GetPos( self ):DistToSqr( lastPos )

            if not enemy or rang < bestRange then
                enemy, bestRange = curr, rang
            end
        end
    end

    return enemy or NULL

end

--[[------------------------------------
    The task
    finds, loses, and manages its enemy, on the bot, where everything reads it
      IsSeeEnemy, DistToEnemy, LastEnemySpotTime, LastEnemyShootPos and who those two are about, SpottedEnemy
      EnemyLastPos, EnemyLastMoveDir, EnemiesVehicle, NothingOrBreakableBetweenEnemy
    events, for its other tasks
      PickEnemy( enemy ), before it settles on enemy, nil for nobody, return someone else to fight them instead, seen or not, false to fight nobody
      EnemyFound( enemy, secondsSinceLastEnemy ), EnemyChanged( enemy, prevEnemy ), EnemyLost( prevEnemy )
      EnemiesRead(), all of the above is up to date
    refilled in place, so saving this file reaches the bots already running it
--------------------------------------]]

local enemyHandler = SharedBrain.EnemyHandler or {}
table.Empty( enemyHandler )
SharedBrain.EnemyHandler = enemyHandler

enemyHandler.StartsOnInitialize = true
enemyHandler.StopsWhenPlayerControlled = true
enemyHandler.OnKillEnemy = function( self, data ) -- do an enemy search NOW if we're not fodder!
    if self.IsFodder then return end
    data.UpdateEnemies = CurTime()

end

enemyHandler.OnInstantKillEnemy = function( self, data ) -- ditto
    if self.IsFodder then return end
    data.UpdateEnemies = CurTime()

end

enemyHandler.OnStart = function( self, data )
    data.UpdateEnemies = CurTime()
    data.HasEnemy = false
    data.playerCheckIndex = 0
    data.blockSwitchingEnemies = 0
    data.nextCheck = 0
    data.EnemyPosCheatsLeft = 0
    data.WasSeeEnemy = false

    local myTbl  = entMeta.GetTable( self )
    myTbl.IsSeeEnemy = false
    myTbl.NothingOrBreakableBetweenEnemy = false
    myTbl.DistToEnemy = 0
    myTbl.LastEnemySpotTime = 0
    myTbl.EnemyLastMoveDir = Vector( 0, 0, 0 )
    myTbl.SetBrainEnemy( self, NULL )
    function data.ResetVisVariables()
        myTbl.IsSeeEnemy = false -- assume false
        myTbl.NothingOrBreakableBetweenEnemy = false
        myTbl.EnemiesVehicle = false

    end
end

enemyHandler.BehaveUpdatePriority = function( self, data )
    local cur = CurTime()
    if data.nextCheck > cur then return end
    coroutine_yield()

    local myTbl  = entMeta.GetTable( self )
    local fodder = myTbl.IsFodder

    local checkAdd
    if fodder then
        checkAdd = 0.25

    else
        checkAdd = 0.1

    end
    data.nextCheck = cur + checkAdd

    local prevEnemy = myTbl.GetBrainEnemy( self )
    local newEnemy
    local myShoot = myTbl.GetShootPos( self )
    local myPos = entMeta.GetPos( self )

    if ( not data.UpdateEnemies ) or ( cur > data.UpdateEnemies ) or ( not fodder and data.HasEnemy and not IsValid( prevEnemy ) ) then
        local updateAdd = 0.5
        if fodder then
            updateAdd = math.Rand( 1.5, 3 )

        end
        data.UpdateEnemies = cur + updateAdd

        coroutine_yield()

        local justSeen = myTbl.FindEnemies( self, myTbl )

        coroutine_yield()

        myTbl.ForgetOldEnemies( self, myTbl, justSeen )

        coroutine_yield()

        local potentialNewEnemy = myTbl.FindPriorityEnemy( self, myTbl, justSeen )
        local validPotentialNew = IsValid( potentialNewEnemy )
        local toPotentialNew

        local pickedPlayer

        if validPotentialNew then
            toPotentialNew = vecMeta.Distance( myPos, entMeta.GetPos( potentialNewEnemy ) )

        elseif myTbl.SeesFarPlayers and not fodder and not myTbl.IgnoringPlayers( self ) then -- cheap infinite view distance
            -- only run this code if no enemies, go thru player table one-by-one and check los to see if they can be enemy
            local allPlayers = player.GetAll()
            -- check only one ply per run
            pickedPlayer = allPlayers[data.playerCheckIndex]

            local new = data.playerCheckIndex + 1
            if new > #allPlayers then
                data.playerCheckIndex = 1

            else
                data.playerCheckIndex = new

            end

            coroutine_yield()
            local alive = pickedPlayer and entMeta.Health( pickedPlayer ) > 0

            if alive and myTbl.ShouldBeEnemy( self, pickedPlayer ) and myTbl.IsInMyFov( self, pickedPlayer ) then
                local theirShoot = myTbl.EntShootPos( self, pickedPlayer )
                local canSee = terminator_Extras.PosCanSee( myShoot, theirShoot )
                local clearOrBreakable = canSee and myTbl.ClearOrBreakable( self, myShoot, theirShoot )
                local isLinkedPlayer = pickedPlayer == myTbl.linkedPlayer -- GLEE
                if clearOrBreakable then -- perfect visibility
                    myTbl.UpdateEnemyMemory( self, pickedPlayer, entMeta.GetPos( pickedPlayer ) )

                elseif canSee then -- they are obscured by a prop
                    myTbl.RegisterForcedEnemyCheckPos( self, pickedPlayer )

                elseif isLinkedPlayer and alive then -- GLEE HACK
                    myTbl.SaveSoundHint( self, entMeta.GetPos( pickedPlayer ), true )

                end
            end
        end

        local decentOldEnemy = IsValid( potentialNewEnemy ) and IsValid( prevEnemy ) and potentialNewEnemy ~= prevEnemy and entMeta.Health( prevEnemy ) > 0
        local friction

        -- conditional friction for switching enemies.
        -- fixes bot jumping between two enemies that get obscured as it paths, and doing a little dance

        if decentOldEnemy and myTbl.PrefersVehicleEnemies then -- .PrefersVehicleEnemies, always stick to enemies in vehicles, good for big boss npcs
            local oldInVehicle = myTbl.EnemiesVehicle
            local newEnemyInVehicle = entMeta.GetClass( potentialNewEnemy ) == "player" and IsValid( potentialNewEnemy:GetVehicle() )
            if oldInVehicle and not newEnemyInVehicle and myTbl.DistToEnemy < ( toPotentialNew + -3000 ) then -- block switching away from vehicle enemy until they get really far away from the new enemy
                friction = true
                data.blockSwitchingEnemies = 80 -- REALLY STICK ON THIS ENEMY!

            end
        end
        if decentOldEnemy and not friction then
            if not myTbl.IsSeeEnemy then -- cant see old enemy, switch now!
                friction = false

            else -- stick to the old enemy for a second, unless they're more obscured than the old one!
                local stillGoodFrictionCount = data.blockSwitchingEnemies > 0
                local moreObscured = ( myTbl.NothingOrBreakableBetweenEnemy and not myTbl.ClearOrBreakable( self, myShoot, myTbl.EntShootPos( self, potentialNewEnemy ) ) )
                friction = stillGoodFrictionCount and not moreObscured

            end
        end

        if friction and toPotentialNew < myTbl.CloseEnemyDistance then -- new enemy is too far, dont switch
            friction = true

        end

        if friction then
            local removed = 1
            if not myTbl.NothingOrBreakableBetweenEnemy then -- our current enemy is crap
                removed = removed + 4

            end
            if vecMeta.Distance( myPos, entMeta.GetPos( potentialNewEnemy ) ) < myTbl.DuelEnemyDist then -- new enemy is too close
                removed = removed * 4

            end
            data.blockSwitchingEnemies = math.max( data.blockSwitchingEnemies - removed, 0 )
            potentialNewEnemy = prevEnemy

        elseif IsValid( potentialNewEnemy ) then -- no friction blocking us, new enemy!
            newEnemy = potentialNewEnemy

        elseif myTbl.forcedCheckPositions and table.Count( myTbl.forcedCheckPositions ) >= 1 then -- nuke these
            for positionKey, position in pairs( myTbl.forcedCheckPositions ) do
                if vecMeta.DistToSqr( position, myPos ) < 200^2 then
                    myTbl.forcedCheckPositions[ positionKey ] = nil
                    break

                end
            end
        end
    end

    coroutine_yield()

    if not IsValid( newEnemy ) and IsValid( prevEnemy ) then
        local gaveUp = myTbl.GivesUpOnEnemies and not myTbl.m_EnemiesMemory[prevEnemy]
        if not gaveUp and myTbl.ShouldBeEnemy( self, prevEnemy, false, myTbl, entMeta.GetTable( prevEnemy ) ) then newEnemy = prevEnemy end

    end

    -- a task can pick instead, someone it can't see, or can't have noticed, or nobody
    local picked = myTbl.RunTask( self, "PickEnemy", newEnemy )
    if picked == false then
        newEnemy = nil

    elseif IsValid( picked ) then
        newEnemy = picked
        if not myTbl.m_EnemiesMemory[picked] then myTbl.UpdateEnemyMemory( self, picked, entMeta.GetPos( picked ) ) end

    end

    if IsValid( newEnemy ) then
        local newEnemysTbl = entMeta.GetTable( newEnemy )
        local newEnemsHealth = entMeta.Health( newEnemy )
        local enemyPos = entMeta.GetPos( newEnemy )
        local enemIsPlayer = entMeta.GetClass( newEnemy ) == "player"
        local theirCar = enemIsPlayer and newEnemy:GetVehicle()
        if IsValid( theirCar ) then
            local carsParent = entMeta.GetParent( theirCar )
            if IsValid( carsParent ) and carsParent:IsVehicle() then -- sim fphys ( or glide... )....
                theirCar = carsParent

            end
        end

        coroutine_yield()
        if not IsValid( newEnemy ) then return end

        data.ResetVisVariables() -- reset right before we figure this out

        local newEnemsShoot = myTbl.EntShootPos( self, newEnemy, newEnemysTbl )
        local isSeeEnemy = myTbl.CanSeePosition( self, newEnemy, myTbl )

        myTbl.DistToEnemy = vecMeta.Distance( myPos, enemyPos )
        myTbl.IsSeeEnemy = isSeeEnemy
        myTbl.EnemiesVehicle = IsValid( theirCar ) and theirCar

        coroutine_yield()

        if isSeeEnemy then
            local nothinOrBreakable, _, hitNothing = myTbl.ClearOrBreakable( self, myShoot, newEnemsShoot, true )
            if not hitNothing and myTbl.DontShootThroughProps then
                local shotTr = util.TraceLine( {
                    start = myShoot,
                    endpos = newEnemsShoot,
                    filter = { self, newEnemy },
                    mask = MASK_SHOT,
                } )
                nothinOrBreakable = nothinOrBreakable or not shotTr.Hit

            end
            myTbl.NothingOrBreakableBetweenEnemy = nothinOrBreakable

        end

        coroutine_yield()

        if isSeeEnemy and not data.WasSeeEnemy then
            local added = math.Rand( 0.4, 0.7 )
            if myTbl.DistToEnemy > 2500 then
                added = math.Rand( 0.9, 1.5 )

            end
            myTbl.terminator_BlockAttacksUntil = math.max( cur + added, myTbl.terminator_BlockAttacksUntil or 0 )

        end

        data.WasSeeEnemy = isSeeEnemy

        if myTbl.EnemiesVehicle and isSeeEnemy then
            myTbl.term_VehicleIHateAlot = myTbl.EnemiesVehicle

        end

        -- we cheatily store the enemy's stuff for a second to make bot feel smarter
        -- people can intuit where someone ran off to after 1 second, so bot can too
        local posCheatsLeft = data.EnemyPosCheatsLeft or 0
        local secondsSinceLastEnemy = cur - myTbl.LastEnemySpotTime -- before this sighting
        if isSeeEnemy then
            myTbl.LastEnemySpotTime = cur
            posCheatsLeft = 5
            myTbl.LastEnemyShootPos = newEnemsShoot -- EnemyLastShootPos
            myTbl.SpottedEnemy = newEnemy -- who those two are about, it can switch to someone it hasn't seen yet

        elseif myTbl.DistToEnemy < 500 and posCheatsLeft >= 1 then -- doesn't time out if we are too close to them
            --debugoverlay.Line( enemyPos, self:GetPos(), 0.3, Color( 255,255,255 ), true )
            posCheatsLeft = math.max( 1, posCheatsLeft )

        end

        if ( isSeeEnemy or posCheatsLeft > 0 ) and newEnemsHealth > 0 then -- health check fixed some silly problems
            if fodder then
                coroutine_yield()

            end
            local enemyLastMoveDir = terminator_Extras.dirToPos( myTbl.EnemyLastPos, enemyPos )
            myTbl.EnemyLastMoveDir = enemyLastMoveDir -- enemy's last move direction
            myTbl.EnemyLastPosOffsetted = enemyPos + enemyLastMoveDir * 150
            myTbl.EnemyLastPos = enemyPos

            -- the terminators' alone, if we have task movement_approachforcedcheckposition, add a forced check pos
            if myTbl.RegisterForcedEnemyCheckPos then myTbl.RegisterForcedEnemyCheckPos( self, newEnemy ) end
            myTbl.UpdateEnemyMemory( self, newEnemy, enemyPos )

            --debugoverlay.Line( enemyPos, enemyPos + ( myTbl.EnemyLastDir * 100 ), 5, Color( 255, 255, 255 ), true )

        end

        myTbl.SetBrainEnemy( self, newEnemy )

        if newEnemy and newEnemy.Alive and newEnemsHealth > 0 then
            data.EnemyPosCheatsLeft = posCheatsLeft + -1

        else -- they died, cheating stops here
            data.EnemyPosCheatsLeft = nil

        end

        if not data.HasEnemy then
            -- override enemy's relations to me
            myTbl.MakeFeud( self, newEnemy )
            myTbl.RunTask( self, "EnemyFound", newEnemy, secondsSinceLastEnemy )
            hook.Run( "terminator_spotenemy", self, newEnemy )

        elseif prevEnemy ~= newEnemy then
            -- anger clouds bot's judgement, stops it from switching enemies as fast
            local blockSwitch = math.random( 2, 4 )
            if myTbl.IsReallyAngry and myTbl.IsReallyAngry( self ) then
                blockSwitch = blockSwitch + math.random( 5, 8 )

            elseif myTbl.IsAngry and myTbl.IsAngry( self ) then
                blockSwitch = blockSwitch + 3

            end
            data.blockSwitchingEnemies = blockSwitch
            -- override enemy's relations to me
            myTbl.MakeFeud( self, newEnemy )
            myTbl.RunTask( self, "EnemyChanged", newEnemy, prevEnemy )
            hook.Run( "terminator_enemychanged", self, newEnemy, prevEnemy )

        elseif prevEnemy == newEnemy then
            hook.Run( "terminator_enemythink", self, newEnemy )

        end

        data.HasEnemy = true

    else
        data.ResetVisVariables()

        myTbl.SetBrainEnemy( self, NULL )

        coroutine_yield()
        if data.HasEnemy then
            local memory, _ = myTbl.getMemoryOfObject( self, myTbl, prevEnemy )

            if prevEnemy:IsPlayer() --[[ leaving this index, its rare ]] or memory == MEMORY_WEAPONIZEDNPC then
                -- reset searching progress!
                myTbl.SearchCheckedNavs = myTbl.SearchBadNavAreas
                myTbl.SearchCheckedNavsCount = 0

            end
            myTbl.RunTask( self, "EnemyLost", prevEnemy )
            hook.Run( "terminator_loseenemy", self, prevEnemy )

        end

        data.HasEnemy = false

    end
    local decayTime = myTbl.VisibilityStartingHealthDecay or 0

    coroutine_yield()

    -- manager for self:getLostHealth
    if myTbl.IsSeeEnemy then
        -- save old health
        local myHealth = entMeta.Health( self )
        local oldHealth = myTbl.VisibilityStartingHealth
        local ratio = myHealth / entMeta.GetMaxHealth( self )

        myTbl.VisibilityStartingHealthDecay = cur + ratio * 5

        if not isnumber( oldHealth ) then
            myTbl.VisibilityStartingHealth = myHealth

        end

    elseif myTbl.VisibilityStartingHealth ~= nil and decayTime and decayTime < CurTime() then
        --print( myTbl.VisibilityStartingHealth, "a" )
        myTbl.VisibilityStartingHealth = nil

    end
    coroutine_yield()
    myTbl.RunTask( self, "EnemiesRead" )

end

enemyHandler.StartControlByPlayer = function( self, data )
    local myTbl  = entMeta.GetTable( self )
    myTbl.IsSeeEnemy = true -- for stuff that relies on this being true, eg weapons
    myTbl.NothingOrBreakableBetweenEnemy = true -- try disabling this, and using the hl2 rpg override, it checks it!

end

terminator_Extras.Tasks.Refresh() -- bots with an old DoCustomTasks hold copies of the task
SharedBrain.Reattach( "enemies" )
