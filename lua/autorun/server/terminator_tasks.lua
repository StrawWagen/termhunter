-- the task runner, the terminator's, for anything with a brain made of tasks, terminators and big vehicles alike
--
-- terminator_Extras.Tasks.Init( ent, taskList ) -- first thing when it spawns, readies the runner's tables, no callbacks run
-- terminator_Extras.Tasks.Startup( ent ) -- once it's ready for its tasks' OnStarts, starts every one marked StartsOnInitialize, the terminator's is in SetupTasks
-- terminator_Extras.Tasks.Attach( ENT ) -- optional, as a class's file loads, every one of it gets the runner's methods without a copy each
-- terminator_Extras.Tasks.Behave( ent ) -- every think, a body that isn't a nextbot, the terminator runs its tasks from its coroutines
--
-- a task is a table of callbacks, OnStart, OnEnd, OnComplete, OnFail, BehaveUpdateMotion, any event RunTask is asked to run
-- each gets the entity and the task's own data, see StartTask, and whatever RunTask was handed
-- term_debugtasks prints every start, and keeps a history of movement tasks, +use dumps it
-- classes attach as they load, after every autorun, saving this file gives everything attached the new functions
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

    -- cached as hollow, no callbacks in here, cache is reset after some time, or when a new task is started
    local hollowEvents = myTbl.m_HollowEventCache
    if hollowEvents then
        if CurTime() >= myTbl.m_HollowEventCacheExpires then
            hollowEvents = nil
            myTbl.m_HollowEventCache = nil

        elseif hollowEvents[event] then
            return

        end
    end

    local m_TaskList = myTbl.m_TaskList
    local passedTasks = {}
    local yieldable
    -- TODO: remove the isfunction check when gmod updates to make coroutine_isyieldable reliably exist
    if not isfunction( coroutine_isyieldable ) or not myTbl.IsFodder then
        yieldable = false

    end

    local before

    local wasCallback
    local k = 1
    while true do
        local data = m_ActiveTasksNum[k]
        if not data then break end -- no more tasks

        local task = data.myTaskName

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

            local beforeCalledCount = #m_ActiveTasksNum
            if yieldable and not before then
                before = SysTime()

            end
            local args = { callback( self, data, ... ) }
            if yieldable and ( SysTime() - before ) > taskYieldThresh then
                coroutine_yield()
                before = SysTime()

                -- the other coroutine can end or start tasks while we're yielded, dont run a dead task's callback
                if m_ActiveTasksNum[k] ~= data then continue end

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
                if cv == data then break end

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
            myTbl.m_HollowEventCacheExpires = CurTime() + cacheTime

        end
        hollowEvents[event] = true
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
    Arg2: table | data | Task data. The task keeps this table while it runs, hand each start a fresh one.
    Arg3: string | reason | Why it's starting, for term_debugtasks. Required, starting one without a reason errors. Can be passed as Arg2 if no data is needed.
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

            local fragment = { time = SysTime(), isAlready = true, taskReason = "!!!! TRIED TO START ALREADY" .. task .. " " .. tostring( reason ) }

            -- put it in there too
            table.insert( myTbl.taskHistory, fragment )

        end
        return

    end

    if not reason then -- This is an essential debugging tool, Use it. Errors, but still starts, a missing reason shouldn't break a bot
        ErrorNoHaltWithStack( "NEXTBOT:StartTask with NO reason! " .. task )

    end

    data = data or {}
    data.taskStartTime = CurTime()
    data.myTaskName = task

    -- this might have been a mistake, really clutters the data table
    -- data.myTbl = myTbl -- store myTbl in data, so we can access it in task callbacks

    myTbl.m_ActiveTasks[task] = data

    local m_ActiveTasksNum = myTbl.m_ActiveTasksNum
    m_ActiveTasksNum[#m_ActiveTasksNum + 1] = data

    myTbl.m_HollowEventCache = nil -- reset hollow event cache

    if printTasks then
        permaPrint( self:EntIndex(), task, self:GetEnemy(), reason ) -- print before calling OnStart, so they're in chronological order

    end

    myTbl.RunCurrentTask( self, task, "OnStart" )

    if not printTasks then return end
    if not string.find( task, "movement_" ) then return end -- only store history of movement tasks

    -- yes, memory leak, never activates under normal circumstances tho, only if term_debugtasks is 1
    myTbl.taskHistory = myTbl.taskHistory or {}

    local fragment = { time = SysTime(), taskReason = task .. " " .. tostring( reason ) }

    table.insert( myTbl.taskHistory, fragment )

end

-- Removes a task from both the lookup table and the ordered list.
local function removeActiveTask( self, task )
    local m_ActiveTasks = self.m_ActiveTasks
    local data = m_ActiveTasks[task]
    m_ActiveTasks[task] = nil

    local m_ActiveTasksNum = self.m_ActiveTasksNum
    for i = 1, #m_ActiveTasksNum do
        if m_ActiveTasksNum[i] == data then
            table.remove( m_ActiveTasksNum, i )
            break

        end
    end
end

-- Shared body of TaskComplete/TaskFail: run the end event ( OnComplete or OnFail ),
-- then OnEnd, then delete the task. Callbacks run while the task is still active.
local function endTask( self, task, endEvent, reason )
    if not self:IsTaskActive( task ) then return end

    if printTasks then
        permaPrint( self:EntIndex(), endEvent, task, tostring( reason ) )

    end

    self:RunCurrentTask( task, endEvent )
    self:RunCurrentTask( task, "OnEnd" )

    removeActiveTask( self, task )

end

--[[------------------------------------
    Name: NEXTBOT:TaskComplete
    Desc: Calls 'OnComplete' and 'OnEnd' task callbacks and deletes task. Does nothing if given task not started.
    Arg1: any | task | Task name.
    Arg2: string | reason | Optional, why it's ending, term_debugtasks prints it.
    Ret1:
--]]------------------------------------
function methods:TaskComplete( task, reason )
    endTask( self, task, "OnComplete", reason )

end

--[[------------------------------------
    Name: NEXTBOT:TaskFail
    Desc: Calls 'OnFail' and 'OnEnd' task callbacks and deletes task. Does nothing if given task is not started.
    Arg1: any | task | Task name.
    Arg2: string | reason | Optional, why it's ending, term_debugtasks prints it.
    Ret1:
--]]------------------------------------
function methods:TaskFail( task, reason )
    endTask( self, task, "OnFail", reason )

end

-- ends the task whose data this is with endFn, TaskComplete or TaskFail, then starts task in its place
local function endInto( self, endFn, data, task, newData, reason )
    local from = data and data.myTaskName
    if not from then
        ErrorNoHaltWithStack( "NEXTBOT:TaskCompleteInto and TaskFailInto need the running task's own data, it reads the task's name from it. Starting " .. tostring( task ) )
        return

    end
    endFn( self, from, reason )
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

    -- TaskFail removes from m_ActiveTasksNum, and OnEnd callbacks can start new tasks, so pick them out first
    local toKill = {}
    for _, activeTaskDat in ipairs( m_ActiveTasksNum ) do
        local taskName = activeTaskDat.myTaskName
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

-- every table Attach copied onto, classes and engine npcs, so saving this file reaches them
-- weak, a class's old table goes when it's refreshed, an npc's when it's removed
Tasks.attached = Tasks.attached or setmetatable( {}, { __mode = "k" } )
-- every function Attach has ever copied, so a table's own override is never overwritten by a refresh
Tasks.ours = Tasks.ours or setmetatable( {}, { __mode = "k" } )
for _, fn in pairs( methods ) do Tasks.ours[fn] = true end

--[[---
    Tasks.Attach
    @desc Makes the runner a table's methods, StartTask, RunTask, TaskComplete and the rest.
        Hand it a class's ENT as its file loads, every one of that class gets them.
        Or one entity's GetTable(), for an engine npc with no class, Init does this for you.
        Copied, not wrapped, they cost what they always have. A method the table defines itself is left alone.
    @param tbl table, a class's ENT, or an entity's GetTable()
---]]
function Tasks.Attach( tbl )
    Tasks.attached[tbl] = true
    for name, fn in pairs( methods ) do
        local own = rawget( tbl, name )
        if own == nil or Tasks.ours[own] then tbl[name] = fn end

    end
end

for tbl in pairs( Tasks.attached ) do Tasks.Attach( tbl ) end

--[[------------------------------------
    Bodies
    how anything runs its tasks, Init when it spawns, Startup once it's ready, Behave every think if it isn't a nextbot
--------------------------------------]]

--[[---
    Tasks.Init
    @desc Readies ent's runner, the only place its tables are made. No callbacks run, Startup starts its tasks.
        First thing when it spawns, so anything running or adding its tasks early finds them empty, not missing.
        Its class didn't Attach, it gets its own copy of the runner's methods, how an engine npc gets them.
    @param ent Entity
    @param taskList table, optional, [name] = task. Kept, not copied, it's read by name every call, so refilling it in place reaches tasks already running.
        Without one it starts empty, to fill before Startup, the terminator copies its TaskList in.
---]]
function Tasks.Init( ent, taskList )
    local myTbl = entMeta.GetTable( ent )
    if not ent.StartTask then Tasks.Attach( myTbl ) end
    myTbl.m_TaskList = taskList or {}
    myTbl.m_ActiveTasks = {} -- [name] = data
    myTbl.m_ActiveTasksNum = {} -- the same data tables, in the order they started, the order RunTask runs them in

end

--[[---
    Tasks.AddClassTasks
    @desc Every class's MyClassTask, into taskList as <class>_handler, they start with the rest. Then MyBlockedClassTasks takes out what's blocked.
        Before Init, or before Startup if Init was handed taskList. The terminator's ENT:DoClassTasks, the big vehicle base's too.
    @param taskList table, [name] = task
    @param sentsToDo table, the class tree's stored tables, most derived first, see the terminator's ENT:GetAllBaseClasses
---]]
function Tasks.AddClassTasks( taskList, sentsToDo )
    local allBlocked = {}

    for _, sentTbl in ipairs( sentsToDo ) do
        local classTask = sentTbl.MyClassTask
        if sentTbl.MyClassTasks then
            ErrorNoHaltWithStack( sentTbl.ClassName, " has .MyClassTasks as non-nil, Correct is .MyClassTask, each class can only have one task!" )

        end

        if classTask then
            if table.Count( classTask ) == 0 then continue end

            -- class tasks always start on initialize
            classTask.StartsOnInitialize = true

            local className = sentTbl.ClassName .. "_handler"
            taskList[className] = classTask

        end

        local blocked = sentTbl.MyBlockedClassTasks
        if blocked then
            for toBlockClass, blocker in pairs( blocked ) do
                if allBlocked[toBlockClass] == nil then -- most derived class gets the final say
                    allBlocked[toBlockClass] = blocker

                end
            end
        end
    end

    -- do this after, or base classes would just re-add what we blocked
    for toBlockClass, blocker in pairs( allBlocked ) do
        local className = toBlockClass .. "_handler"
        local blockingClassTask = taskList[className]
        if not blockingClassTask then continue end

        -- if blocker is true, block that entire class's task
        if blocker == true then
            taskList[className] = nil

        -- it's a table of callbacks to block!
        elseif istable( blocker ) then
            -- don't edit the base's task directly, every bot of that class shares it!
            local filtered = setmetatable( {}, { __index = blockingClassTask } )
            for _, callback in ipairs( blocker ) do
                filtered[callback] = false -- nil would fall through to the base's callback

            end
            taskList[className] = filtered

        end
    end
end

--[[---
    Tasks.Startup
    @desc Starts every task marked StartsOnInitialize, their OnStarts run here. Once, after Init, when ent's ready for them.
    @param ent Entity
---]]
function Tasks.Startup( ent )
    local myTbl = entMeta.GetTable( ent )
    -- in no particular order, no task relies on starting before another
    for name, task in pairs( myTbl.m_TaskList ) do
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

--[[------------------------------------
    Debugging
    term_debugtasks, and the +use dump
--------------------------------------]]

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
    for taskName in pairs( ent.m_ActiveTasks ) do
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
