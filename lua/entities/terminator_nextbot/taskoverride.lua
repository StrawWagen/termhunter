local entMeta = FindMetaTable( "Entity" )

local Tasks = terminator_Extras.Tasks

-- the runner, StartTask, RunTask, SetupTasks and the rest, shared with anything that has tasks, see terminator_sharedbrain/sv_tasks.lua
-- everything below is the terminator's own fit for it, its default tasks are DoDefaultTasks in shared.lua
terminator_Extras.SharedBrain.Include( ENT, "tasks" )

-- dump task info on +use
-- only dump task history when the task debugger is true
function ENT:Use( user )
    if not Tasks.Debugging() then return end
    if not user:IsPlayer() then return end

    if ( self.nextCheatUse or 0 ) > CurTime() then return end
    self.nextCheatUse = CurTime() + 1

    permaPrint( "-BOT WAS USED WITH term_debugtasks 1-" )
    Tasks.PrintHistory( self )
    permaPrint( "lastShootType", self.lastShootingType )
    permaPrint( "lastPathKillReason", self.lastPathInvalidateReason )
    permaPrint( "lastLadderLeaveReason", self.lastLadderLeaveStack )
    permaPrint( "lastYield", self.lastYieldLocation )
    permaPrint( "-------------------------------------" )

end

function ENT:StartTask2( ... ) -- TODO: remove, last addon that still uses this is supercop
    --ErrorNoHaltWithStack()
    self:StartTask( ... )

end


--[[------------------------------------
    Name: NEXTBOT:DoCustomTasks
    Desc: stub for entities based on this.
        Passes terminator tasks, so you can add new functionality/ai and just copy over the base reallystuck handler, enemy handler, etc
    Arg1: table | defaultTasks | Base terminator tasks
    Ret1: table | defaultTasks | 
--]]------------------------------------
function ENT:DoCustomTasks( _defaultTasks )
end

--[[
--DoCustomTasks example!
--keep all the default tasks, and add a custom movement task
function ENT:DoCustomTasks( defaultTasks )
    self.TaskList = {
        -- the important ones
        -- keep enemy handler, manages current enemy, finds new enemies, etc
        ["enemy_handler"] = defaultTasks["enemy_handler"],
        -- keep shooting handler, aiming
        ["shooting_handler"] = defaultTasks["shooting_handler"],
        -- keep awareness handler, keeps track of props nearby to the bot
        ["awareness_handler"] = defaultTasks["awareness_handler"],
        -- keep really stuck handler, fixes bots in task loops by restarting all movement tasks, and forcing bot to walk to a nearby navarea
        ["reallystuck_handler"] = defaultTasks["reallystuck_handler"],

        -- these ones are less important
        -- keep inform handler, used for informing other bots about current enemy
        ["inform_handler"] = defaultTasks["inform_handler"],
        -- handles player controlling
        ["playercontrol_handler"] = defaultTasks["playercontrol_handler"],
        -- generic movement task, makes bot wait a second then starts movement_handler
        ["movement_wait"] = defaultTasks["movement_wait"],

        -- custom movement starter
        ["movement_handler"] = {
            StartsOnInitialize = true, -- makes this task start on spawn
            OnStart = function( self, data )
                -- when this tasks starts
                -- maybe start movement_mycustomtask?
            end,
        },

        -- the actual CUSTOM TASK!
        ["movement_mycustomtask"] = {
            OnStart = function( self, data )
                -- when this tasks starts
            end,
            BehaveUpdateMotion = function( self, data )
                -- do something in the motion coroutine
            end,
            OnEnd = function( self, data )
                -- when this task ends
                -- maybe go back to movement_handler?
            end,
        },
    }
end
--]]

--[[------------------------------------
    ENT.MyClassTask
    Desc: Simple way to add class-specific behaviour to a bot.
    Fully compatible with baseclassing. ( the class tasks, of base classes, will also be added )
    NOT FOR ADDING MOVEMENT TASKS, USE DoCustomTasks INSTEAD. ( they're much more complex to get right )
--]]------------------------------------
ENT.MyClassTask = nil

-- see readme for a nearly full list of possible callbacks

ENT.MyBlockedClassTasks = nil

--[[------------------------------------
    Name: NEXTBOT:AddTask
    Desc: Add a task to the bot's task list, after setup.
    Arg1: string | taskName | Task name.
    Arg2: table  | taskDat | Task data.
    Ret1:
--]]------------------------------------
function ENT:AddTask( taskName, task )
    local myTbl = entMeta.GetTable( self )
    myTbl.TaskList[taskName] = task

    local taskListStatic = myTbl.m_TaskList
    taskListStatic[taskName] = task

    if task.StartsOnInitialize then
        self:StartTask( taskName, nil, "AddTask-StartsOnInitialize" )

    end
end

--[[------------------------------------
    Name: NEXTBOT:AddTaskLazy
    Desc: AddTask, but does nothing if this bot was ever given a task with this name. Safe to call repeatedly.
        A task stopped with TaskComplete/TaskFail still counts as given, restart it with StartTask instead.
    Arg1: string | taskName | Task name.
    Arg2: table  | task | Task callbacks, same shape as a MyClassTask.
    Ret1:
--]]------------------------------------
function ENT:AddTaskLazy( taskName, task )
    if self:HasTask( taskName ) then return end

    self:AddTask( taskName, task )

end
