AddCSLuaFile()

-- what a big vehicle with a brain of tasks is built on, as terminator_nextbot_base is for the terminators, brutal_combine_units' strider is one
-- two ways to make one, nothing in between
--   a variant, ENT.Base its class, a PrintName, a MyClassTask, and overrides of the methods its brain asks, eg brutal_combine_units' terminator_bcstrider_calm.lua
--   a new brain, its own movement_ tasks in ENT.MyTasks, this base's handlers are already in it, see ENT:SetupTasks in terminator_sharedbrain/sv_tasks.lua
-- the class gives it a body in BigVehicleSetup, its own scripted one, or an engine npc's, see Engine bodies at the bottom
-- it thinks in the terminator's coroutines, resumed every tick by AiCore.ThinkThreads, see autorun/server/terminator_aicore.lua
--   priorityCor runs its tasks' BehaveUpdatePriority and Think, motionCor their BehaveUpdateMotion, the terminator's two, made as its BehaveUpdate makes them
--   a class adds its own in ENT.BigVehicleThreads, each one job, each slow only at its own, nothing steers for a coroutine that's behind
ENT.Type = "ai"
ENT.Base = "base_ai"
ENT.Spawnable = false

if CLIENT then return end

local SharedBrain = terminator_Extras.SharedBrain
local Tasks = terminator_Extras.Tasks
local thinking = terminator_Extras.bigVehicleThinking
local AiCore = terminator_Extras.AiCore
local DONE = terminator_Extras.BOT_COROUTINE_RESULTS.DONE
local entMeta = FindMetaTable( "Entity" )
local coroutine_yield = coroutine.yield

-- StartTask, RunTask, SetupTasks and the rest, the terminator's task runner, see terminator_sharedbrain/sv_tasks.lua
SharedBrain.Include( ENT, "tasks" )
-- [name] = task, on top of its base's, what every big vehicle has, a class adds its brain's, a variant inherits them, see ENT:SetupTasks
ENT.MyTasks = {
    -- finds and manages its enemy, see Who it fights below
    ["enemy_handler"] = SharedBrain.EnemyHandler,
    -- tells allies where its enemy is, and hears it from them, see terminator_sharedbrain/sv_inform.lua
    ["inform_handler"] = SharedBrain.InformHandler,
}
-- a variant's own task, it starts with the rest, every class in the tree gets its own, as <class>_handler, see Tasks.AddClassTasks
ENT.MyClassTask = nil
ENT.MyBlockedClassTasks = nil

-- DisabledThinking and IgnoringPlayers, the engine's ai convars, see terminator_sharedbrain/sv_thinking.lua
SharedBrain.Include( ENT, "thinking" )

-- SaveSoundHint, validSoundHint and InitializeListening, what it remembers hearing, see terminator_sharedbrain/sv_hearing.lua
SharedBrain.Include( ENT, "hearing" )
ENT.CanHearStuff = true -- false and the alerter never tells it anything
ENT.OnlyHearsValuableSounds = true -- a gunshot gives someone away, a door banging is no lead for something this big

-- GetNearbyAllies, bots on its team nearby, see terminator_sharedbrain/sv_allies.lua
SharedBrain.Include( ENT, "allies" )
ENT.InformRadius = 20000 -- the terminator's

-- inform_handler, telling allies where the enemy is, see terminator_sharedbrain/sv_inform.lua
SharedBrain.Include( ENT, "inform" )
ENT.InterceptSeconds = 15 -- what an ally saw this long ago is no lead

-- told where someone is, somewhere to go once it's fighting nobody, in the terminator's fields, what its brain does with it is the brain's
-- only about someone it'd fight, the calm strider's left alone by players, it isn't told where they are
function ENT:ReceiveInform( informData )
    local enemy = informData.enemy
    if not IsValid( enemy ) or self:Disposition( enemy ) ~= D_HT then return end
    self.lastInterceptPos = informData.pos
    self.lastInterceptTime = CurTime()

end

-- where it was last told someone is, nil once that's older than InterceptSeconds
function ENT:InterceptPos()
    local at = self.lastInterceptPos
    if not at or CurTime() - self.lastInterceptTime > self.InterceptSeconds then return end
    return at

end

-- SetupSpecialActions, CanTakeAction, TakeAction, every class's MySpecialActions merged up its tree, see terminator_sharedbrain/sh_actions.lua
SharedBrain.Include( ENT, "actions" )
ENT.MySpecialActions = nil

-- ClearOrBreakable, what it could go through, or shoot through, see terminator_sharedbrain/sv_breaking.lua
SharedBrain.Include( ENT, "breaking" )
ENT.BreaksThroughMass = 100 -- the terminator's, something that rams wants far more

-- the hull it checks with, its own box, a terminator's is squashed down for ducking under things
function ENT:BoundsAdjusted( hullMul )
    local mins, maxs = self:GetSafeCollisionBounds()
    hullMul = hullMul or 1
    mins:Mul( hullMul )
    maxs:Mul( hullMul )
    return mins, maxs

end

--[[------------------------------------
    Who it fights
    finding them, cloaks, fog, remembering them, picking one, all of it's in terminator_sharedbrain/sv_enemies.lua, every bot's
    this is a big vehicle's fit for it, the numbers first, a class sets its own
--------------------------------------]]

SharedBrain.Include( ENT, "enemies" )
ENT.MaxSeeEnemyDistance = 8000 -- it never picks a fight further off, players too, one it's already in can go further
ENT.ForgetEnemyTime = 37 -- seconds since it last saw them
ENT.GivesUpOnEnemies = true
ENT.CloseEnemyDistance = 0 -- someone close is no better than someone it'd rather fight
ENT.DuelEnemyDist = 0
ENT.Term_FOV = 180 -- it notices all around it

-- how it feels about ent, the terminator's TERM_GetRelationship, the engine's relationships, feuds write those too
-- a bot on another team is an enemy, whatever the engine thinks
function ENT:TERM_GetRelationship( _myTbl, ent )
    local disposition, priority = self:Disposition( ent )
    priority = priority or 0
    if ent.isTerminatorHunterChummy and self.isTerminatorHunterChummy then return SharedBrain.Pals( self, ent ) and D_LI or D_HT, priority end
    return disposition, priority

end

-- someone new to it hates it back, how much it hates them stays as it was, a hit that did nothing makes a feud it barely cares about
function ENT:MakeFeud( enemy )
    terminator_Extras.MakeFeud( self, enemy, false )

end

-- every npc and nextbot, so looking around never sifts through every prop within 8000
-- kept across autorefresh, and filled from what's already out when this file loads
SharedBrain.npcsOut = SharedBrain.npcsOut or {}
local npcsOut = SharedBrain.npcsOut
local npcMeta = FindMetaTable( "NPC" )
local nextbotMeta = FindMetaTable( "NextBot" )

-- by metatable, the engine's IsNPC says false for a strider that's still spawning
local function noteNpc( thing )
    local meta = getmetatable( thing )
    if meta == npcMeta or meta == nextbotMeta then npcsOut[thing] = true end

end

for _, thing in ents.Iterator() do noteNpc( thing ) end
hook.Add( "OnEntityCreated", "terminator_bigvehicle_npcsout", noteNpc )

hook.Add( "EntityRemoved", "terminator_bigvehicle_npcsout", function( thing )
    npcsOut[thing] = nil

end )

--[[------------------------------------
    Name: ENT:EveryoneWithin
    Desc: Every player, npc and nextbot within radius of center, by where they stand, whoever's side they're on, itself left out.
    Arg1: Vector | center |
    Arg2: number | radius |
    Ret1: table | sequential, players first
--]]------------------------------------
function ENT:EveryoneWithin( center, radius )
    local within = {}
    local radiusSqr = radius ^ 2
    for _, ply in player.Iterator() do
        if ply:GetPos():DistToSqr( center ) <= radiusSqr then within[#within + 1] = ply end

    end
    for thing in pairs( npcsOut ) do
        if thing ~= self and IsValid( thing ) and thing:GetPos():DistToSqr( center ) <= radiusSqr then within[#within + 1] = thing end

    end
    return within

end
ENT.EveryoneWithin = terminator_Extras.bigVehicleTiming.Wrap( "enemies EveryoneWithin", ENT.EveryoneWithin )

function ENT:EnemyCandidates( myTbl )
    return myTbl.EveryoneWithin( self, self:GetPos(), myTbl.MaxSeeEnemyDistance )

end

-- where it looks from, a class with a head has its own
function ENT:GetShootPos()
    return self:WorldSpaceCenter()

end

-- where it aims at ent, the terminator's EntShootPos, a big vehicle aims at the middle of them
function ENT:EntShootPos( ent )
    return ent:WorldSpaceCenter()

end

-- who its brain's fighting, kept apart from the engine's enemy
-- an engine npc's engine picks its own, a gunship's watches the rockets coming at it there, so it's only ever told about someone new, never cleared
-- told, its own guns go for them
function ENT:GetBrainEnemy()
    return entMeta.GetTable( self ).m_BrainEnemy or NULL

end

function ENT:SetBrainEnemy( enemy )
    local myTbl = entMeta.GetTable( self )
    local isNew = enemy ~= myTbl.m_BrainEnemy
    myTbl.m_BrainEnemy = enemy
    if isNew and IsValid( enemy ) then self:SetEnemy( enemy ) end

end

--[[------------------------------------
    Name: ENT:LastSawEnemy
    Desc: Where and when it last saw target, or was sure they were, if it's seen someone else since, or never saw them, someone cloaked, or whoever hurt it.
        nil if it's got no idea, or they're dead, a respawn isn't shelled where they died.
    Arg1: Entity or nil | target |
    Ret1: Vector or nil | The middle of them.
    Ret2: number or nil | CurTime
--]]------------------------------------
function ENT:LastSawEnemy( target )
    if not IsValid( target ) or target:Health() <= 0 then return end
    local myTbl = entMeta.GetTable( self )
    if myTbl.SpottedEnemy == target then return myTbl.LastEnemyShootPos, myTbl.LastEnemySpotTime end

    local pos, knownAt = myTbl.GetLastEnemyPosition( self, target )
    if not pos then return end
    return pos + ( target:WorldSpaceCenter() - target:GetPos() ), knownAt

end

-- how much processing time each thread gets a tick, see terminator_aicore.lua, a class sets its own, a multiple of baseCoroutineThresh, as the terminators do
ENT.CoroutineThresh = terminator_Extras.baseCoroutineThresh
-- how far it is from who it's after, nearer gets more of the pathing budget every bot shares, see AiCore.ThinkThreads, a class sets it as it hunts
ENT.DistToEnemy = math.huge
-- its tasks think every this many seconds, nil every tick, a brain tuned for a rate keeps it
-- a motion think always follows a priority think, so what moves it reads who it's fighting from the same think
ENT.ThinkSeconds = nil
-- [key] = a method, coroutines of the class's own in BehaviourThreads, beside priorityCor and motionCor, nil for none
-- each loops forever, yielding DONE at the end of every loop, as BehaviourPriorityCoroutine does
-- inside a loop it yields through terminator_Extras.bigVehicleTiming.Yield, see sh_timing.lua
ENT.BigVehicleThreads = nil
-- who the engine's npcs side with, set as it spawns, the terminator's Term_NPCCLASS, a variant can set its own
ENT.Term_NPCCLASS = CLASS_NONE

-- its health, set as it spawns, by who's online then, nil and it keeps its engine npc's
ENT.SpawnHealth = nil
ENT.HealthPerPlayer = 0

-- a stub, the class sets up its body here, after its tasks are ready, before any starts
-- args, what Engine bodies' Become was handed, nil for a scripted body
function ENT:BigVehicleSetup( _args )
end

--[[---
    ENT:FeudStarting
    @desc Before a feud with enemy is set, see terminator_Extras.MakeFeud in autorun/server/terminator_feuds.lua.
        Only a player, an npc or a nextbot, never its own team, or anything it likes, an ally's stray rocket isn't a fight.
    @param enemy Entity
    @return bool, false, no feud
---]]
function ENT:FeudStarting( enemy )
    if not enemy:IsPlayer() and not enemy:IsNPC() and not enemy:IsNextBot() then return false end
    local team = enemy.isTerminatorHunterChummy
    if team and team == self.isTerminatorHunterChummy then return false end
    if self:Disposition( enemy ) == D_LI then return false end

end

-- a base's own, every think before its tasks, and every tick while ai_disabled holds it, the terminator's TermThink
-- a class overriding it calls its BaseClass's, a variant's stub is AdditionalThink
function ENT:BigVehicleThink( _myTbl )
end

-- its tasks' wants, the terminator's own, without what only a terminator does
function ENT:BehaviourPriorityCoroutine( myTbl )
    while true do
        local every = myTbl.ThinkSeconds
        if every then
            while CurTime() < myTbl.m_NextThinkAt do coroutine_yield( DONE ) end
            -- on its schedule, a late think doesn't push every one after it later
            local nextAt = myTbl.m_NextThinkAt + every
            if nextAt <= CurTime() then nextAt = CurTime() + every end
            myTbl.m_NextThinkAt = nextAt

        end
        myTbl.BigVehicleThink( self, myTbl )
        myTbl.RunTask( self, "BehaveUpdatePriority" )
        myTbl.RunTask( self, "Think" )
        myTbl.m_ThinkCount = myTbl.m_ThinkCount + 1

        coroutine_yield( DONE )

    end
end

-- its tasks' moving, the terminator's own, without what only a terminator does
function ENT:BehaviourMotionCoroutine( myTbl )
    while true do
        -- once a think, after its priority think, see ThinkSeconds
        if myTbl.ThinkSeconds then
            while myTbl.m_MovedOnThink == myTbl.m_ThinkCount do coroutine_yield( DONE ) end
            myTbl.m_MovedOnThink = myTbl.m_ThinkCount

        end
        myTbl.RunTask( self, "BehaveUpdateMotion" )

        coroutine_yield( DONE )

    end
end

local noThreads = {}

-- every tick, any coroutine missing made again, the first tick, or one an error dropped, the terminator's BehaveUpdate, then ThinkThreads resumes them
-- a loop never returns, saving a file reaches it through what it calls, the terminator's way
local function bigVehicleThink( ent )
    local myTbl = entMeta.GetTable( ent )
    local threads = myTbl.BehaviourThreads
    if not threads.priorityCor then
        threads.priorityCor = {
            cor = coroutine.create( function( self, botTbl ) botTbl.BehaviourPriorityCoroutine( self, botTbl ) end ),
        }
    end
    if not threads.motionCor then
        threads.motionCor = {
            cor = coroutine.create( function( self, botTbl ) botTbl.BehaviourMotionCoroutine( self, botTbl ) end ),
            -- an error dropping it mid build left the build's plan set, see PathBuild in terminator_paths.lua
            onDrop = function( _, botTbl ) botTbl.m_PathBuilding = nil end,
        }
    end
    for key, method in pairs( myTbl.BigVehicleThreads or noThreads ) do
        if not threads[key] then
            threads[key] = {
                cor = coroutine.create( function( self, botTbl ) botTbl[method]( self, botTbl ) end ),
            }
        end
    end
    AiCore.ThinkThreads( ent, myTbl, CurTime(), myTbl.CoroutineThresh, myTbl.DistToEnemy, false )

end

local function frozenThink( ent )
    local myTbl = entMeta.GetTable( ent )
    myTbl.BigVehicleThink( ent, myTbl )

end

--[[---
    ENT:StartBrain
    @desc Its tasks, its side, its body, then its thinking, once. A scripted body's Initialize, an engine body's Become.
    @param args table or nil, handed to BigVehicleSetup
---]]
function ENT:StartBrain( args )
    Tasks.Init( self )
    local myTbl = entMeta.GetTable( self )
    self:InitializeEnemies( myTbl )
    myTbl.awarenessMemory = {} -- see the breaking hemisphere, nothing teaches it about props yet
    self:SetupTasks( myTbl )
    self:InitializeListening( myTbl )
    self:SetupSpecialActions( myTbl )
    self:SetNPCClass( self.Term_NPCCLASS )
    if myTbl.SpawnHealth then
        local maxHealth = myTbl.SpawnHealth + myTbl.HealthPerPlayer * player.GetCount()
        self:SetMaxHealth( maxHealth )
        self:SetHealth( maxHealth )

    end
    self:BigVehicleSetup( args )
    Tasks.Startup( self )
    self.m_NextThinkAt = 0
    self.m_ThinkCount = 0
    self.m_MovedOnThink = 0
    self.BehaviourThreads = {}
    thinking.Start( self, 0, bigVehicleThink, frozenThink )

end

function ENT:Initialize()
    -- the class itself made, not the engine npc it lives on
    if self.EngineClass then
        ErrorNoHaltWithStack( self:GetClass() .. " lives on an " .. self.EngineClass .. ", spawn it with terminator_Extras.bigVehicleBodies.Spawn\n" )
        SafeRemoveEntityDelayed( self, 0 )
        return

    end
    self:StartBrain()

end

-- base_ai's wanders
function ENT:SelectSchedule()
end

-- its task history, with term_debugtasks 1, as a terminator's
function ENT:Use( user )
    if not Tasks.Debugging() or not user:IsPlayer() then return end

    if ( self.nextCheatUse or 0 ) > CurTime() then return end
    self.nextCheatUse = CurTime() + 1

    permaPrint( "-" .. string.upper( self:GetClass() ) .. " WAS USED WITH term_debugtasks 1-" )
    Tasks.PrintHistory( self )

end

--[[------------------------------------
    Engine bodies
    a class whose body is an engine npc, the gunship's npc_combinegunship, sets ENT.EngineClass, and ENT.EngineSpawnFlags and ENT.EngineKeyValues if it needs any
    the class is never spawned itself, the engine npc is, then made the class, its table copied in like any SENT's, see Become
    the spawn menu's lists the engine npc under the class's name, see terminator_Extras.RegisterNPC, sandbox spawns it, undo and all
    saving the class's file reaches every one out, as GMod's own refresh does for SENTs, see Refreshing

    local npc = terminator_Extras.bigVehicleBodies.Spawn( "terminator_bcgunship", pos ) -- from code
    something else making the engine npc, a spawnset, PreSpawn before its Spawn, Become after

    an engine npc never calls an ENT's hooks, Think, OnTakeDamage, Use, only the brain's tasks and stubs run
    its ENT's tables are copied onto each one, a tuning table shared with module code stays in the module
--------------------------------------]]

local bodies = terminator_Extras.bigVehicleBodies or {}
terminator_Extras.bigVehicleBodies = bodies

-- [npc] = its class, every engine body out, until it's removed
bodies.live = bodies.live or {}

--[[---
    bodies.PreSpawn
    @desc Before an engine npc's Spawn, the class's spawnflags and keyvalues, the engine only reads them then.
    @param npc Entity
    @param class string
---]]
function bodies.PreSpawn( npc, class )
    local flags = scripted_ents.GetMember( class, "EngineSpawnFlags" )
    if flags then npc:SetKeyValue( "spawnflags", flags ) end
    for key, value in pairs( scripted_ents.GetMember( class, "EngineKeyValues" ) or {} ) do npc:SetKeyValue( key, value ) end

end

--[[---
    bodies.Become
    @desc After an engine npc's Spawn, makes it class, its ENT table copied in, then its brain started.
    @param npc Entity, the class's EngineClass, spawned
    @param class string
    @param args table or nil, handed to the class's BigVehicleSetup, eg towardDir, where it'd rather come in from
    @return Entity, npc
---]]
function bodies.Become( npc, class, args )
    local myTbl = entMeta.GetTable( npc )
    table.Merge( myTbl, scripted_ents.Get( class ) )
    bodies.live[npc] = class
    npc:CallOnRemove( "terminator_bigvehicle_enginebody", function( ent ) bodies.live[ent] = nil end )
    myTbl.StartBrain( npc, args )
    return npc

end

--[[---
    bodies.Spawn
    @desc Spawns class's engine npc at pos, and makes it class.
    @param class string
    @param pos Vector
    @param args table or nil, see Become
    @return Entity or nil
---]]
function bodies.Spawn( class, pos, args )
    local npc = ents.Create( scripted_ents.GetMember( class, "EngineClass" ) )
    if not IsValid( npc ) then return end

    npc:SetPos( pos )
    bodies.PreSpawn( npc, class )
    npc:Spawn()
    npc:Activate()
    return bodies.Become( npc, class, args )

end

-- the spawn menu's, and a dupe's, sandbox leaves the class's name as NPCName, see sandbox's InternalSpawnNPC
-- it comes in from where the player's looking, toward them
hook.Add( "PlayerSpawnedNPC", "terminator_bigvehicle_enginebodies", function( ply, npc )
    local class = npc.NPCName
    if not class or not scripted_ents.GetMember( class, "EngineClass" ) then return end
    bodies.Become( npc, class, {
        towardDir = ply:GetAimVector(),
        sentTo = npc:GetPos(), -- a flier's moved up to the sky, this is where it was wanted
    } )

end )

--[[------------------------------------
    Refreshing
    GMod refreshes every SENT of a class whose file was saved, by GetClass, an engine body's is its engine npc's, so it's skipped
    this does the same for them, the class's table merged over, then OnReloaded, see scripted_ents.Register
    PreRegisterSENT is before the class is stored, so the merge waits a tick
--------------------------------------]]

-- [class] = true, registered since the last refresh
local saved = {}

local function refreshSaved()
    for npc, class in pairs( bodies.live ) do
        for savedClass in pairs( saved ) do
            if class == savedClass or scripted_ents.IsBasedOn( class, savedClass ) then
                local myTbl = entMeta.GetTable( npc )
                table.Merge( myTbl, scripted_ents.Get( class ) )
                if myTbl.OnReloaded then myTbl.OnReloaded( npc ) end
                break

            end
        end
    end
    table.Empty( saved )

end

hook.Add( "PreRegisterSENT", "terminator_bigvehicle_enginebodies", function( _, class )
    if not next( bodies.live ) then return end
    if not next( saved ) then timer.Simple( 0, refreshSaved ) end
    saved[class] = true

end )
