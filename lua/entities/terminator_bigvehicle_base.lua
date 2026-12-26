AddCSLuaFile()

-- what a big vehicle with a brain of tasks is built on, as terminator_nextbot_base is for the terminators, brutal_combine_units' strider is one
-- two ways to make one, nothing in between
--   a variant, ENT.Base its class, a PrintName, a MyClassTask, and overrides of the methods its brain asks, eg brutal_combine_units' terminator_bcstrider_calm.lua
--   a new brain, its own ENT.DefaultTasks, or DoCustomTasks keeping some of them by name, see the terminator's in terminator_nextbot/taskoverride.lua
-- the class gives it a body in BigVehicleSetup
-- it thinks in the terminator's coroutines, resumed every tick by AiCore.ThinkThreads, see autorun/server/terminator_aicore.lua
--   priorityCor runs its tasks' BehaveUpdatePriority and Think, motionCor their BehaveUpdateMotion, the terminator's two, made as its BehaveUpdate makes them
--   a class adds its own in ENT.BigVehicleThreads, each one job, each slow only at its own, nothing steers for a coroutine that's behind
ENT.Type = "ai"
ENT.Base = "base_ai"
ENT.Spawnable = false

if CLIENT then return end

local Tasks = terminator_Extras.Tasks
local thinking = terminator_Extras.bigVehicleThinking
local AiCore = terminator_Extras.AiCore
local DONE = terminator_Extras.BOT_COROUTINE_RESULTS.DONE
local entMeta = FindMetaTable( "Entity" )
local coroutine_yield = coroutine.yield

-- StartTask, RunTask and the rest, the terminator's task runner, see autorun/server/terminator_tasks.lua
Tasks.Attach( ENT )

-- how much processing time each thread gets a tick, see terminator_aicore.lua, a class sets its own, a multiple of baseCoroutineThresh, as the terminators do
ENT.CoroutineThresh = terminator_Extras.baseCoroutineThresh
-- how far it is from who it's after, nearer gets more of the pathing budget every bot shares, see AiCore.ThinkThreads, a class sets it as it hunts
ENT.DistToEnemy = math.huge
-- [key] = a method, coroutines of the class's own in BehaviourThreads, beside priorityCor and motionCor, nil for none
-- each loops forever, yielding DONE at the end of every loop, as BehaviourPriorityCoroutine does
-- inside a loop it yields through terminator_Extras.bigVehicleTiming.Yield, see sh_timing.lua
ENT.BigVehicleThreads = nil
-- who the engine's npcs side with, set as it spawns, the terminator's Term_NPCCLASS, a variant can set its own
ENT.Term_NPCCLASS = CLASS_NONE
-- [name] = task, the brain's tasks, its class sets them, a variant inherits them
ENT.DefaultTasks = nil
-- a variant's own task, it starts with the rest, every class in the tree gets its own, as <class>_handler, see Tasks.AddClassTasks
ENT.MyClassTask = nil
ENT.MyBlockedClassTasks = nil

--[[---
    ENT:DoCustomTasks
    @desc A stub, a new brain overrides it, editing taskList, a copy of DefaultTasks, keeping what it wants by name.
    @param taskList table
---]]
function ENT:DoCustomTasks( _taskList )
end

-- a stub, the class sets up its body here, after its tasks are ready, before any starts
function ENT:BigVehicleSetup()
end

-- its tasks' wants, the terminator's own, without what only a terminator does
function ENT:BehaviourPriorityCoroutine( myTbl )
    while true do
        myTbl.RunTask( self, "BehaveUpdatePriority" )
        myTbl.RunTask( self, "Think" )

        coroutine_yield( DONE )

    end
end

-- its tasks' moving, the terminator's own, without what only a terminator does
function ENT:BehaviourMotionCoroutine( myTbl )
    while true do
        myTbl.RunTask( self, "BehaveUpdateMotion" )

        coroutine_yield( DONE )

    end
end

--[[---
    ENT:SetupTasks
    @desc Its task list, DefaultTasks copied, DoCustomTasks, then every class's MyClassTask, the terminator's order.
        A copy each, so saving a brain's task file reaches only the ones spawned after.
---]]
function ENT:SetupTasks()
    local taskList = {}
    for name, task in pairs( self.DefaultTasks or {} ) do taskList[name] = task end
    self:DoCustomTasks( taskList )
    Tasks.AddClassTasks( taskList, terminator_Extras.GetAllBaseClasses( self, self:GetTable() ) )
    Tasks.Init( self, taskList )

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

function ENT:Initialize()
    self:SetupTasks()
    self:SetNPCClass( self.Term_NPCCLASS )
    self:BigVehicleSetup()
    Tasks.Startup( self )
    self.BehaviourThreads = {}
    thinking.Start( self, 0, bigVehicleThink )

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
