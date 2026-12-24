AddCSLuaFile()

-- what a big vehicle with a brain of tasks is built on, as terminator_nextbot_base is for the terminators, brutal_combine_units' strider is one
-- two ways to make one, nothing in between
--   a variant, ENT.Base its class, a PrintName, a MyClassTask, and overrides of the methods its brain asks, eg brutal_combine_units' terminator_bcstrider_calm.lua
--   a new brain, its own ENT.DefaultTasks, or DoCustomTasks keeping some of them by name, see the terminator's in terminator_nextbot/taskoverride.lua
-- the class gives it a body in BigVehicleSetup, and moves it in BigVehicleThink, every ThinkSeconds after its tasks
ENT.Type = "ai"
ENT.Base = "base_ai"
ENT.Spawnable = false

if CLIENT then return end

local Tasks = terminator_Extras.Tasks
local thinking = terminator_Extras.bigVehicleThinking

-- StartTask, RunTask and the rest, the terminator's task runner, see autorun/server/terminator_tasks.lua
Tasks.Attach( ENT )

ENT.ThinkSeconds = 0.1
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

-- a stub, the class moves its body here, every think, after its tasks
function ENT:BigVehicleThink()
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

local function bigVehicleThink( ent )
    -- what it wants, its tasks, then its body getting it there
    ProtectedCall( Tasks.Behave, ent )
    ProtectedCall( ent.BigVehicleThink, ent )

end

function ENT:Initialize()
    self:SetupTasks()
    self:SetNPCClass( self.Term_NPCCLASS )
    self:BigVehicleSetup()
    Tasks.Startup( self )
    thinking.Start( self, self.ThinkSeconds, bigVehicleThink )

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
