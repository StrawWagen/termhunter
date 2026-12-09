-- the task runner, the terminator's, for anything with a brain made of tasks, terminators and big vehicles alike
--
-- terminator_Extras.Tasks.Attach( ENT ) -- as its file loads, StartTask, RunTask, TaskComplete and the rest become its methods
-- terminator_Extras.Tasks.Init( self, taskList ) -- in its Initialize, a body that builds its own task list, the terminator has SetupTasks
-- terminator_Extras.Tasks.Behave( self ) -- every think, a body that isn't a nextbot, the terminator runs its tasks from its coroutines
--
-- a task is a table of callbacks, OnStart, OnEnd, OnComplete, OnFail, BehaveUpdateMotion, any event RunTask is asked to run
-- each gets the entity and the task's own data, see StartTask, and whatever RunTask was handed
-- term_debugtasks prints every start, and keeps a history of movement tasks, +use dumps it
-- entities attach as they load, after every autorun, saving this file gives every attached class the new functions
terminator_Extras = terminator_Extras or {}

local Tasks = terminator_Extras.Tasks or {}
terminator_Extras.Tasks = Tasks

local entMeta = FindMetaTable( "Entity" )
local SysTime = SysTime
local isstring = isstring
local string_find = string.find
local coroutine_isyieldable = coroutine.isyieldable
local coroutine_yield = coroutine.yield

local taskYieldThresh = terminator_Extras.baseCoroutineThresh * 0.01 -- most callbacks are way under this, yielding after every one cost more than the callbacks did

local printTasksCvar = CreateConVar( "term_debugtasks", 0, FCVAR_NONE, "Debug terminator tasks? Also enables a task history dump on bot +use." )
local printTasks = printTasksCvar:GetBool()
cvars.AddChangeCallback( "term_debugtasks", function( _, _, newValue )
    printTasks = tobool( newValue )
    if not printTasks then
        permaPrint( "Term task debugging disabled." )

    elseif printTasks then
        permaPrint( "Term task debugging enabled.\nNOTE: this enables some laggy debug trackers." )

    end
end, "TerminatorDebugTasks" )

--[[------------------------------------
    The runner
    every function here becomes a method of whatever Attach is handed, ENT.RunTask and so on
    they call each other through the entity, so a class that overrides one still gets its own
--------------------------------------]]

local methods = {}

--[[------------------------------------
    Name: NEXTBOT:RunTask
    Desc: Runs active tasks callbacks with given event.
    Arg1: string | event | Event of hook.
    Arg*: vararg | Arguments to callback.
        NOTE: In callback, first argument is always bot entity, second argument is always task data, passed arguments from NEXTBOT:RunTask starts at third argument.
    Ret*: vararg | Callback return.
--]]------------------------------------
function methods:RunTask( event, ... )
    local myTbl = entMeta.GetTable( self )
    local m_ActiveTasksNum = myTbl.m_ActiveTasksNum
    if not m_ActiveTasksNum then return end

    local hollowEvents = myTbl.m_HollowEventCache
    if hollowEvents and hollowEvents[event] then return end -- cached as hollow, no callbacks in here, cache is reset after some time, or when a new task is started below

    local m_TaskList = myTbl.m_TaskList
    local passedTasks = {}
    local yieldable
    if not isfunction( coroutine_isyieldable ) or not myTbl.IsFodder then
        yieldable = false

    end

    local before

    local wasCallback
    local k = 1
    while true do
        local currTask = m_ActiveTasksNum[k]
        if not currTask then break end -- no more tasks

        local task = currTask[1]

        if passedTasks[task] then -- already passed this task
            k = k + 1

            continue
        end
        passedTasks[task] = true

        local taskReal = m_TaskList[task]
        if not taskReal then continue end

        local callback = taskReal[event]

        if callback then
            wasCallback = true

            if yieldable == nil then
                yieldable = coroutine_isyieldable() or false

            end

            local data = currTask[2] -- task data
            local beforeCalledCount = #m_ActiveTasksNum
            if yieldable and not before then
                before = SysTime()

            end
            local args = { callback( self, data, ... ) }
            if yieldable and ( SysTime() - before ) > taskYieldThresh then
                coroutine_yield()
                before = SysTime()

                -- the other coroutine can end or start tasks while we're yielded, dont run a dead task's callback
                if m_ActiveTasksNum[k] ~= currTask then continue end

            end

            if args[1] ~= nil then -- something was returned
                if args[2] == nil then -- only one argument returned
                    return args[1]

                else
                    return unpack( args )

                end
            end

            if #m_ActiveTasksNum == beforeCalledCount then continue end -- no tasks were added/removed, dont need to retrace
            while k > 0 do -- tasks were added/removed, retrace to find the current task
                local cv = m_ActiveTasksNum[k]
                if cv == currTask then break end

                k = k - 1

            end
        end

        k = k + 1

    end

    if not wasCallback then
        if not hollowEvents then
            hollowEvents = {}
            myTbl.m_HollowEventCache = hollowEvents
            local cacheTime = 2.5
            if myTbl.IsFodder then
                cacheTime = 10 -- fodder bots are not important, so we can cache them longer

            end
            timer.Simple( cacheTime, function()
                myTbl.m_HollowEventCache = nil -- reset cache eventually

            end )
        end
        if not hollowEvents[event] then
            hollowEvents[event] = true

        end
    end
end

-- If a task callback returned a value ( non-nil first return ), pass it back up.
-- Shared by RunCurrentTask, mirrors the same logic in RunTask.
local function unpackTaskReturn( args )
    if args[1] == nil then return end
    if args[2] == nil then return args[1] end
    return unpack( args )

end

--[[------------------------------------
    Name: NEXTBOT:RunCurrentTask
    Desc: Runs one given task callback with given event.
    Arg1: any | task | Task name.
    Arg2: string | event | Event of hook.
    Arg*: vararg | Arguments to callback. NOTE: In callback, first argument is always bot entity, second argument is always task data, passed arguments from NEXTBOT:RunTask starts at third argument.
    Ret*: vararg | Callback return.
--]]------------------------------------
function methods:RunCurrentTask( task, event, ... )
    if not self:IsTaskActive( task ) then return end

    local data = self.m_ActiveTasks[task]

    local dt = self.m_TaskList[task]
    if not dt or not dt[event] then return end

    return unpackTaskReturn( { dt[event]( self, data, ... ) } )

end

--[[------------------------------------
    Name: NEXTBOT:IsTaskActive
    Desc: Returns whenever given task exists or not.
    Arg1: any | task | Task name.
    Ret1: bool | Returns true if task exists, false otherwise.
--]]------------------------------------
function methods:IsTaskActive( task )
    return self.m_ActiveTasks[task] and true or false

end

--[[------------------------------------
    Name: NEXTBOT:HasTask
    Desc: Checks if a bot posesses a given task.
        For checking if a task is running use IsTaskActive.
    Arg1: string | taskName | Task name.
    Ret1: bool | Does the task exist?
--]]------------------------------------
function methods:HasTask( taskName )
    return self.m_TaskList[taskName] ~= nil

end

--[[------------------------------------
    Name: NEXTBOT:StartTask
    Desc: Starts a task with given name and data.
    Arg1: string | task | Task name.
    Arg2: table | data | Task data.
    Arg3: string | reason | Reason for starting task, used for debugging, can also be passed as Arg2 if no data is needed.
--]]------------------------------------
function methods:StartTask( task, data, reason )
    if isstring( data ) then -- if data is a string, it is the reason for starting the task
        reason = data
        data = nil

    end

    local myTbl = entMeta.GetTable( self )
    if myTbl.IsTaskActive( self, task ) then
        if printTasks then
            permaPrint( "-------------------------------------------------" )
            self.taskHistory = self.taskHistory or {}
            permaPrint( "taskhistory" )
            for _, record in ipairs( myTbl.taskHistory ) do
                permaPrint( "    ", record.time, record.taskReason )

            end
            ErrorNoHaltWithStack( self, " tried to start already active task: ", task, " with reason: ", reason )
            permaPrint( "-------------------------------------------------" )

            local fragment = { time = SysTime(), isAlready = true, taskReason = "!!!! TRIED TO START ALREADY" .. task .. " " .. reason }

            -- put it in there too
            table.insert( myTbl.taskHistory, fragment )

        end
        return

    end

    if not reason then -- This is an essential debugging tool, Use it.
        ErrorNoHaltWithStack( "NEXTBOT:StartTask with NO reason!" .. task )

    end

    data = data or {}
    data.taskStartTime = CurTime()
    data.myTaskName = task

    -- this might have been a mistake, really clutters the data table
    -- data.myTbl = myTbl -- store myTbl in data, so we can access it in task callbacks

    myTbl.m_ActiveTasks[task] = data

    local m_ActiveTasksNum = myTbl.m_ActiveTasksNum
    if not m_ActiveTasksNum then
        m_ActiveTasksNum = {}
        myTbl.m_ActiveTasksNum = m_ActiveTasksNum
    end
    m_ActiveTasksNum[#m_ActiveTasksNum + 1] = { task, data }

    myTbl.m_HollowEventCache = nil -- reset hollow event cache

    if printTasks then
        permaPrint( self:EntIndex(), task, self:GetEnemy(), reason ) -- print before calling OnStart, so they're in chronological order

    end

    myTbl.RunCurrentTask( self, task, "OnStart" )

    if not printTasks then return end
    if not string.find( task, "movement_" ) then return end -- only store history of movement tasks

    -- yes, memory leak, never activates under normal circumstances tho, only if term_debugtasks is 1
    myTbl.taskHistory = myTbl.taskHistory or {}

    local fragment = { time = SysTime(), taskReason = task .. " " .. reason }

    table.insert( myTbl.taskHistory, fragment )

end

-- Removes a task from both the lookup table and the ordered list.
local function removeActiveTask( self, task )
    self.m_ActiveTasks[task] = nil

    local m_ActiveTasksNum = self.m_ActiveTasksNum
    for i = 1, #m_ActiveTasksNum do
        if m_ActiveTasksNum[i][1] == task then
            table.remove( m_ActiveTasksNum, i )
            break

        end
    end
end

-- Shared body of TaskComplete/TaskFail: run the end event ( OnComplete or OnFail ),
-- then OnEnd, then delete the task. Callbacks run while the task is still active.
local function endTask( self, task, endEvent )
    if not self:IsTaskActive( task ) then return end

    self:RunCurrentTask( task, endEvent )
    self:RunCurrentTask( task, "OnEnd" )

    removeActiveTask( self, task )

end

--[[------------------------------------
    Name: NEXTBOT:TaskComplete
    Desc: Calls 'OnComplete' and 'OnEnd' task callbacks and deletes task. Does nothing if given task not started.
    Arg1: any | task | Task name.
    Ret1:
--]]------------------------------------
function methods:TaskComplete( task )
    endTask( self, task, "OnComplete" )

end

--[[------------------------------------
    Name: NEXTBOT:TaskFail
    Desc: Calls 'OnFail' and 'OnEnd' task callbacks and deletes task. Does nothing if given task is not started.
    Arg1: any | task | Task name.
    Ret1:
--]]------------------------------------
function methods:TaskFail( task )
    endTask( self, task, "OnFail" )

end

-- ends the task whose data this is with endFn, TaskComplete or TaskFail, then starts task in its place
local function endInto( self, endFn, data, task, newData, reason )
    local from = data and data.myTaskName
    if not from then
        ErrorNoHaltWithStack( "NEXTBOT:TaskCompleteInto and TaskFailInto need the running task's own data, it reads the task's name from it. Starting " .. tostring( task ) )
        return

    end
    endFn( self, from )
    self:StartTask( task, newData, reason )

end

--[[------------------------------------
    Name: NEXTBOT:TaskCompleteInto
    Desc: Completes the running task, and starts another in its place. The one call to switch tasks with.
        The task ended is the one data belongs to, so it can never be the wrong one.
        self:TaskCompleteInto( data, "movement_search", { searchWant = 60 }, "i got there but nobody's here" )
    Arg1: table | data | The running task's own data, the second argument of its callbacks.
    Arg2: string | task | Task to start.
    Arg3: table | newData | Its data, or the reason, as StartTask takes it.
    Arg4: string | reason | Reason for starting it.
--]]------------------------------------
function methods:TaskCompleteInto( data, task, newData, reason )
    endInto( self, self.TaskComplete, data, task, newData, reason )

end

--[[------------------------------------
    Name: NEXTBOT:TaskFailInto
    Desc: TaskCompleteInto, but the running task fails, its OnFail runs instead of its OnComplete.
    Arg1: table | data | The running task's own data, the second argument of its callbacks.
    Arg2: string | task | Task to start.
    Arg3: table | newData | Its data, or the reason, as StartTask takes it.
    Arg4: string | reason | Reason for starting it.
--]]------------------------------------
function methods:TaskFailInto( data, task, newData, reason )
    endInto( self, self.TaskFail, data, task, newData, reason )

end

--[[------------------------------------
    Name: NEXTBOT:KillAllTasksWith
    Desc: Kills all tasks with given string in their name.
    Arg1: string | withStr | String to search in task names.
    Ret1:
--]]------------------------------------
function methods:KillAllTasksWith( withStr )
    local m_ActiveTasksNum = self.m_ActiveTasksNum
    if not m_ActiveTasksNum then return end

    -- TaskFail removes from m_ActiveTasksNum, and OnEnd callbacks can start new tasks, so pick them out first
    local toKill = {}
    for _, activeTaskDat in ipairs( m_ActiveTasksNum ) do
        local taskName = activeTaskDat[1]
        if string_find( taskName, withStr ) then
            toKill[#toKill + 1] = taskName

        end
    end

    local count = #toKill
    for _, taskName in ipairs( toKill ) do
        self:TaskFail( taskName, "KillAllTasksWith" )

    end

    if not printTasks then return end

    permaPrint( self:EntIndex(), "KILLED " .. tostring( count ) .. " TASKS CONTAINING: " .. withStr )

end

--[[------------------------------------
    Attaching
--------------------------------------]]

-- every class table Attach copied onto, so saving this file reaches them, weak, a class's old table goes when it's refreshed
Tasks.attached = Tasks.attached or setmetatable( {}, { __mode = "k" } )
-- every function Attach has ever copied, so a class's own override is never overwritten by a refresh
Tasks.ours = Tasks.ours or setmetatable( {}, { __mode = "k" } )
for _, fn in pairs( methods ) do Tasks.ours[fn] = true end

--[[---
    Tasks.Attach
    @desc Makes the runner ENT's, StartTask, RunTask, TaskComplete and the rest, as it loads.
        Copied, not wrapped, they cost what they always have. A method ENT defines itself is left alone.
    @param ENT table, the class's
---]]
function Tasks.Attach( ENT )
    Tasks.attached[ENT] = true
    for name, fn in pairs( methods ) do
        local own = rawget( ENT, name )
        if own == nil or Tasks.ours[own] then ENT[name] = fn end

    end
end

for ENT in pairs( Tasks.attached ) do Tasks.Attach( ENT ) end

--[[------------------------------------
    Bodies
    for anything with tasks that isn't a terminator, the terminator builds its own list, see its SetupTasks
--------------------------------------]]

--[[---
    Tasks.Init
    @desc Readies ent's tasks, and starts every one marked StartsOnInitialize. Once, in its Initialize.
    @param ent Entity, its class Attached
    @param taskList table, [name] = task. It's read by name every call, a list shared by every one of a kind, and refilled in place when its file's saved, reaches tasks already running.
---]]
function Tasks.Init( ent, taskList )
    local myTbl = entMeta.GetTable( ent )
    myTbl.m_TaskList = taskList
    myTbl.m_ActiveTasks = {}
    myTbl.m_ActiveTasksNum = {}
    for name, task in SortedPairs( taskList ) do
        if task.StartsOnInitialize then myTbl.StartTask( ent, name, nil, "StartsOnInitialize" ) end

    end
end

--[[---
    Tasks.Behave
    @desc One think of ent's tasks, BehaveUpdatePriority, Think, then BehaveUpdateMotion, the events the terminator's coroutines run.
        Straight through, nothing here yields, a task that wants to has to wait.
        The terminator's coroutine driver is meant to move in here, a body calling this won't have to change.
    @param ent Entity
---]]
function Tasks.Behave( ent )
    local myTbl = entMeta.GetTable( ent )
    myTbl.RunTask( ent, "BehaveUpdatePriority" )
    myTbl.RunTask( ent, "Think" )
    myTbl.RunTask( ent, "BehaveUpdateMotion" )

end

--[[---
    Tasks.PrintHistory
    @desc Prints ent's movement task history and the tasks it's running, for a +use dump. Only kept while term_debugtasks is on.
    @param ent Entity
---]]
function Tasks.PrintHistory( ent )
    permaPrint( "taskhistory" )
    for _, record in ipairs( ent.taskHistory or {} ) do
        permaPrint( "    ", record.time, record.taskReason )

    end
    permaPrint( "activetasks", ent )
    for taskName in pairs( ent.m_ActiveTasks or {} ) do
        permaPrint( "    " .. taskName )

    end
end

--[[---
    Tasks.Debugging
    @desc Whether term_debugtasks is on.
    @return bool
---]]
function Tasks.Debugging()
    return printTasks

end
