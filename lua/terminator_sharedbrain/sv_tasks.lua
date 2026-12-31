-- the tasks hemisphere, the task runner, the terminator's, for anything with a brain made of tasks, terminators and big vehicles alike
--
-- terminator_Extras.SharedBrain.Include( ENT, "tasks" ) -- as a class's file loads, StartTask, RunTask, SetupTasks and the rest become its methods
-- terminator_Extras.Tasks.Init( ent ) -- first thing when it spawns, readies the runner's tables, no callbacks run
-- ENT.MyTasks = { movement_handler = myTask } -- a class's own tasks, by name, it inherits its base's, see ENT:SetupTasks
-- ent:SetupTasks() -- fills them, every class's MyTasks, then every class's MyClassTask
-- terminator_Extras.Tasks.Startup( ent ) -- once it's ready for its tasks' OnStarts, starts every one marked StartsOnInitialize
-- terminator_Extras.Tasks.Behave( ent ) -- every think, a body with no coroutines, its tasks straight through
--
-- a task is a table of callbacks, OnStart, OnEnd, OnComplete, OnFail, BehaveUpdateMotion, any event RunTask is asked to run
-- each gets the entity and the task's own data, see StartTask, and whatever RunTask was handed
-- saving a class's file reaches the tasks of every bot already out, a file of tasks that isn't a class's ends with Tasks.Refresh()
-- term_debugtasks prints every start, and keeps a history of movement tasks, +use dumps it
terminator_Extras = terminator_Extras or {}

local SharedBrain = terminator_Extras.SharedBrain
local Tasks = terminator_Extras.Tasks or {}
terminator_Extras.Tasks = Tasks

local entMeta = FindMetaTable( "Entity" )
local SysTime = SysTime
local isstring = isstring
local string_find = string.find
local coroutine_isyieldable = coroutine.isyieldable
local coroutine_yield = coroutine.yield

-- most callbacks are way under this, yielding after every one cost more than the callbacks did
-- set on first use, this loads before sh_terminator_funcs.lua sets baseCoroutineThresh, see the shared brain's loader
local taskYieldThresh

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
    every function here becomes a method of whatever includes the hemisphere, ENT.RunTask and so on
    they call each other through the entity, so a class that overrides one still gets its own
    on an npc, two of them have to win over the engine's, see Npc bodies
--------------------------------------]]

local methods = SharedBrain.Hemisphere( "tasks" )

--[[------------------------------------
    Name: ENT:RunTask
    Desc: Runs active tasks callbacks with given event.
    Arg1: string | event | Event of hook.
    Arg*: vararg | Arguments to callback.
        NOTE: In callback, first argument is always the entity, second argument is always task data, passed arguments from ENT:RunTask starts at third argument.
    Ret*: vararg | Callback return.
--]]------------------------------------
function methods:RunTask( event, ... )
    local myTbl = entMeta.GetTable( self )
    local m_ActiveTasksNum = myTbl.m_ActiveTasksNum
    if not m_ActiveTasksNum then return end -- not spawned yet, homeless_nextbot gives him his waker before Spawn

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
                taskYieldThresh = taskYieldThresh or terminator_Extras.baseCoroutineThresh * 0.01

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
    Name: ENT:RunCurrentTask
    Desc: Runs one given task callback with given event.
    Arg1: any | task | Task name.
    Arg2: string | event | Event of hook.
    Arg*: vararg | Arguments to callback. NOTE: In callback, first argument is always the entity, second argument is always task data, passed arguments from ENT:RunTask starts at third argument.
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
    Name: ENT:IsTaskActive
    Desc: Returns whenever given task exists or not.
    Arg1: any | task | Task name.
    Ret1: bool | Returns true if task exists, false otherwise.
--]]------------------------------------
function methods:IsTaskActive( task )
    return self.m_ActiveTasks[task] and true or false

end

--[[------------------------------------
    Name: ENT:HasTask
    Desc: Checks if a bot posesses a given task.
        For checking if a task is running use IsTaskActive.
    Arg1: string | taskName | Task name.
    Ret1: bool | Does the task exist?
--]]------------------------------------
function methods:HasTask( taskName )
    return self.m_TaskList[taskName] ~= nil

end

--[[------------------------------------
    Name: ENT:StartTask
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

    if not myTbl.m_TaskList[task] then -- it goes active with nothing behind it, a movement task that never runs never hands over to the next
        ErrorNoHaltWithStack( tostring( self ) .. " started a task it doesn't have, " .. tostring( task ) .. ", see ENT.MyTasks" )

    end

    if not reason then -- This is an essential debugging tool, Use it. Errors, but still starts, a missing reason shouldn't break a bot
        ErrorNoHaltWithStack( "ENT:StartTask with NO reason! " .. task )

    end

    data = data or {}
    data.taskStartTime = CurTime()
    data.myTaskName = task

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
    -- the plan it asked for goes with it, see terminator_paths.lua
    terminator_Extras.Paths.Release( self, task )

end

--[[------------------------------------
    Name: ENT:TaskComplete
    Desc: Calls 'OnComplete' and 'OnEnd' task callbacks and deletes task. Does nothing if given task not started.
    Arg1: any | task | Task name.
    Arg2: string | reason | Optional, why it's ending, term_debugtasks prints it.
    Ret1:
--]]------------------------------------
function methods:TaskComplete( task, reason )
    endTask( self, task, "OnComplete", reason )

end

--[[------------------------------------
    Name: ENT:TaskFail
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
        ErrorNoHaltWithStack( "ENT:TaskCompleteInto and TaskFailInto need the running task's own data, it reads the task's name from it. Starting " .. tostring( task ) )
        return

    end
    endFn( self, from, reason )
    -- the task it ended is still running, the same one, not restarted by its own OnEnd, endFn wasn't the runner's, see Npc bodies
    if entMeta.GetTable( self ).m_ActiveTasks[from] == data then
        local src = debug.getinfo( endFn, "S" )
        local npcMeta = FindMetaTable( "NPC" )
        ErrorNoHaltWithStack( string.format( "SharedBrain tasks: %s didn't end %s, starting %s. Ran %s:%s, the runner's %s, npc body %s, NPC meta's wrapped %s\n",
            tostring( self ), from, tostring( task ), src.short_src, src.linedefined,
            tostring( endFn == methods.TaskComplete or endFn == methods.TaskFail ), tostring( Tasks.npcBodies[self] ),
            tostring( npcMeta.TaskComplete ~= npcMeta.term_Old_TaskComplete ) ) )

    end
    self:StartTask( task, newData, reason )

end

--[[------------------------------------
    Name: ENT:TaskCompleteInto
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
    Name: ENT:TaskFailInto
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
    Name: ENT:KillAllTasksWith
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

local noTasks = {}

local taskFrom

-- the task called name that tree[i] ends up with, its own or its base's
-- tree is most derived first, so i + 1 is its base
local function taskOf( tree, i, name )
    local sentTbl = tree[i]
    if not sentTbl then return end

    local task = ( sentTbl.MyTasks or noTasks )[name]
    if istable( task ) then return task end
    if isstring( task ) then return taskFrom( tree, i, name, task ) end
    if task == false then return end
    if task == nil and sentTbl.MyTasksReplaceBase then return end
    return taskOf( tree, i + 1, name )

end

-- className's version of it, only looks above tree[i], so two classes can't send each other in circles
taskFrom = function( tree, i, name, className )
    for above = i + 1, #tree do
        if tree[above].ClassName == className then return taskOf( tree, above, name ) end

    end
end

-- taskList, what tree[i]'s base handed down, with tree[i]'s own MyTasks on top
local function inheritTasks( tree, i, taskList )
    local sentTbl = tree[i]
    local inherited = taskList
    if sentTbl.MyTasksReplaceBase then taskList = {} end

    for name, task in pairs( sentTbl.MyTasks or noTasks ) do
        if task == true then
            if not inherited[name] then
                ErrorNoHalt( tostring( sentTbl.ClassName ) .. "'s MyTasks keeps its base's " .. name .. ", its base doesn't have it, if a class further up does, put that class's name instead of true\n" )

            end
            taskList[name] = inherited[name]

        elseif isstring( task ) then
            local found = taskFrom( tree, i, name, task )
            if not found then
                ErrorNoHalt( tostring( sentTbl.ClassName ) .. "'s MyTasks takes " .. name .. " from " .. task .. ", that's not a class it's based on, or it has no " .. name .. " in its MyTasks\n" )

            end
            taskList[name] = found

        else
            taskList[name] = task or nil -- false drops it

        end
    end
    return taskList

end

-- the classes' stored tables, never the bot's own MyTasks
-- GMod copies every table on ENT onto each bot, and merges a base's into its children's, a replaced task would get its base's callbacks back
local function buildTaskList( self, myTbl )
    local tree = terminator_Extras.GetAllBaseClasses( self, myTbl )
    local withDoCustomTasks = myTbl.TasksWithDoCustomTasks -- only the terminators, see their deprecatedhelpers.lua

    local taskList = {}
    for i = #tree, 1, -1 do
        taskList = inheritTasks( tree, i, taskList )
        if withDoCustomTasks then taskList = withDoCustomTasks( self, myTbl, tree[i], taskList ) end

    end
    Tasks.AddClassTasks( taskList, tree )
    return taskList

end

--[[------------------------------------
    Name: ENT:SetupTasks
    Desc: Fills its task list, after Tasks.Init, before Tasks.Startup.
        Every class's MyTasks up its tree, root first, a more derived class's wins by name, then every class's MyClassTask.
        name = task adds it, or replaces its base's, all of it. name = false drops its base's.
        ENT.MyTasksReplaceBase = true and the class's list starts empty, a new brain, name = true keeps one of its base's.
        name = "class" takes that class's, any class it's based on, even one its base replaced or dropped.
    Arg1: table | myTbl | Optional, its GetTable().
--]]------------------------------------
function methods:SetupTasks( myTbl )
    myTbl = myTbl or entMeta.GetTable( self )
    local taskList = buildTaskList( self, myTbl )
    myTbl.TaskList = taskList

    local taskListStatic = myTbl.m_TaskList
    for name, task in pairs( taskList ) do
        taskListStatic[name] = task

    end

    if not printTasks then return end
    for name, task in pairs( taskList ) do
        if task.StopsWhenPlayerControlled and string.StartsWith( name, "movement_" ) then
            ErrorNoHaltWithStack( "movement task, " .. name .. " initialized with unnecessary taskDat.StopsWhenPlayerControlled" )

        end
    end
end

--[[------------------------------------
    Refreshing
    every bot out holds the tasks it was set up with, so a save builds its list again, and swaps the new ones in under the running ones
    a running task keeps its data, one that needs a field its new OnStart sets won't have it until it's started again
--------------------------------------]]

local function refreshTasks( ent, myTbl )
    myTbl.term_BaseClassTree = nil -- cached this tick, maybe from before the save
    local old = myTbl.TaskList
    local new = buildTaskList( ent, myTbl )
    -- what AddTask gave it isn't any class's, and one that's been dropped could still be running
    for name, task in pairs( old ) do
        if not new[name] then new[name] = task end

    end
    myTbl.TaskList = new
    myTbl.m_HollowEventCache = nil

    local taskListStatic = myTbl.m_TaskList
    for name, task in pairs( new ) do
        local isNew = not taskListStatic[name]
        taskListStatic[name] = task
        if isNew and task.StartsOnInitialize then myTbl.StartTask( ent, name, nil, "it's new, StartsOnInitialize" ) end

    end
end

local refreshing

--[[------------------------------------
    Name: Tasks.Refresh
    Desc: Next tick, gives every bot out its tasks as they are now. Saving a class's file does this on its own.
        A file that fills a table of tasks for a class to use ends with this.
--]]------------------------------------
function Tasks.Refresh()
    if refreshing then return end
    refreshing = true
    timer.Simple( 0, function()
        refreshing = nil
        for _, ent in ents.Iterator() do
            local myTbl = entMeta.GetTable( ent )
            if myTbl and myTbl.m_TaskList and myTbl.TaskList then refreshTasks( ent, myTbl ) end

        end
    end )
end

-- before the class is stored, so Refresh waiting a tick is what makes this work
hook.Add( "PreRegisterSENT", "terminator_tasks_refresh", function() Tasks.Refresh() end )

--[[------------------------------------
    Npc bodies
    the NPC metatable has functions by some of our names, and Entity's __index looks in it before the entity's table
    so on an npc running tasks, the strider, the gunship, self:TaskComplete was the engine's, it did nothing, and a task switched from never ended
    while any npc runs tasks, those are wrapped, an npc running tasks gets its own, if it has one, every other npc the engine's
    the terminators' IsNPC hack's way, see terminator_nextbot_base/init.lua, the originals kept once, a set lookup, only while one's out
--------------------------------------]]

-- any other name a hemisphere shares with the engine's metatables would lose to it, unwrapped, see SharedBrain.Reattach
for _, name in ipairs( {
    "TaskComplete",
    "TaskFail",
    "UpdateEnemyMemory",
    "ClearEnemyMemory",
    "GetKnownEnemies",
    "GetShootPos", -- a class's own, the engine's is where its body stands
} ) do
    SharedBrain.wrapped[name] = true

end

-- [npc] = true, every npc running tasks
Tasks.npcBodies = Tasks.npcBodies or {}
local npcBodies = Tasks.npcBodies

local npcMeta = FindMetaTable( "NPC" )
local engines = {} -- [name] = the engine's
local ours = {} -- [name] = its own if it has one, the engine's if not
for name in pairs( SharedBrain.wrapped ) do
    local oldName = "term_Old_" .. name
    npcMeta[oldName] = npcMeta[oldName] or npcMeta[name]
    local engineFunc = npcMeta[oldName]
    engines[name] = engineFunc
    ours[name] = function( npc, ... )
        local own = npcBodies[npc] and entMeta.GetTable( npc )[name]
        if own then return own( npc, ... ) end
        return engineFunc( npc, ... )

    end
end

-- always sets them, never skips because it thinks they're already set
-- an npc from before this file was saved runs the old copy of this when it's removed, and that one's unwrapped them behind our back
local function onNpcBodiesUpdate()
    local any = next( npcBodies ) ~= nil
    for name, func in pairs( any and ours or engines ) do npcMeta[name] = func end

end

-- its methods come from the NPC metatable, what shadows the runner's, a nextbot's don't
-- not IsNPC, the engine's said false for the strider while it ran Initialize, and it never registered
local function hasNpcMeta( ent )
    return getmetatable( ent ) == npcMeta

end

local function registerNpcBody( ent )
    if npcBodies[ent] or not hasNpcMeta( ent ) then return end
    npcBodies[ent] = true
    onNpcBodiesUpdate()

    ent:CallOnRemove( "term_tasks_npcbody", function( removed )
        npcBodies[removed] = nil
        -- it's still valid this tick
        timer.Simple( 0, onNpcBodiesUpdate )

    end )
end

-- saving this file, the npcs already running tasks keep theirs
for ent in pairs( npcBodies ) do
    if not IsValid( ent ) then npcBodies[ent] = nil end

end
onNpcBodiesUpdate()

--[[------------------------------------
    Bodies
    how anything runs its tasks, Init when it spawns, Startup once it's ready, Behave every think if it isn't a nextbot
--------------------------------------]]

--[[------------------------------------
    Name: Tasks.Init
    Desc: Readies ent's runner, the only place its tables are made. No callbacks run, Startup starts its tasks.
        First thing when it spawns, so anything running or adding its tasks early finds them empty, not missing.
        Its class didn't include the hemisphere, it gets its own copy of the runner's methods, how an engine npc with no class gets them.
    Arg1: Entity | ent |
    Arg2: table | taskList | Optional, [name] = task. Kept, not copied, it's read by name every call, so refilling it in place reaches tasks already running.
        Without one it starts empty, SetupTasks fills it.
--]]------------------------------------
function Tasks.Init( ent, taskList )
    local myTbl = entMeta.GetTable( ent )
    if not ent.StartTask then SharedBrain.Include( myTbl, "tasks" ) end
    registerNpcBody( ent )
    myTbl.m_TaskList = taskList or {}
    myTbl.m_ActiveTasks = {} -- [name] = data
    myTbl.m_ActiveTasksNum = {} -- the same data tables, in the order they started, the order RunTask runs them in

end

--[[------------------------------------
    Name: Tasks.AddClassTasks
    Desc: Every class's MyClassTask, into taskList as <class>_handler, they start with the rest. Then MyBlockedClassTasks takes out what's blocked.
        Before Startup, see ENT:SetupTasks.
    Arg1: table | taskList | [name] = task.
    Arg2: table | sentsToDo | The class tree's stored tables, most derived first, see terminator_Extras.GetAllBaseClasses.
--]]------------------------------------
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

--[[------------------------------------
    Name: Tasks.Startup
    Desc: Starts every task marked StartsOnInitialize, their OnStarts run here. Once, after Init, when ent's ready for them.
    Arg1: Entity | ent |
--]]------------------------------------
function Tasks.Startup( ent )
    local myTbl = entMeta.GetTable( ent )
    -- in no particular order, no task relies on starting before another
    for name, task in pairs( myTbl.m_TaskList ) do
        if task.StartsOnInitialize then myTbl.StartTask( ent, name, nil, "StartsOnInitialize" ) end

    end
end

--[[------------------------------------
    Name: Tasks.Behave
    Desc: One think of ent's tasks, BehaveUpdatePriority, Think, then BehaveUpdateMotion, the events the terminator's coroutines run.
        Straight through, nothing here yields, a task that wants to has to wait. A body with coroutines runs them in terminator_aicore.lua's ThinkThreads instead.
    Arg1: Entity | ent |
--]]------------------------------------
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

--[[------------------------------------
    Name: Tasks.PrintHistory
    Desc: Prints ent's movement task history, the tasks it's running, and every task it has, for a +use dump. The history's only kept while term_debugtasks is on.
    Arg1: Entity | ent |
--]]------------------------------------
function Tasks.PrintHistory( ent )
    permaPrint( "taskhistory" )
    for _, record in ipairs( ent.taskHistory or {} ) do
        permaPrint( "    ", record.time, record.taskReason )

    end
    permaPrint( "activetasks", ent )
    for taskName in pairs( ent.m_ActiveTasks ) do
        permaPrint( "    " .. taskName )

    end
    permaPrint( "alltasks", ent )
    for taskName in SortedPairs( ent.m_TaskList ) do
        permaPrint( "    " .. taskName )

    end
end

--[[------------------------------------
    Name: Tasks.Debugging
    Desc: Whether term_debugtasks is on.
    Ret1: bool |
--]]------------------------------------
function Tasks.Debugging()
    return printTasks

end

SharedBrain.Reattach( "tasks" )
