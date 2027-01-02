-- the terminator's coroutines, resumed every tick inside a budget, the terminators and big vehicles alike
-- the hottest code in the terminator, every bot, every tick
--
-- local doneSomething = terminator_Extras.AiCore.ThinkThreads( self, myTbl, CurTime(), thresh, distToEnem, dueling ) -- from a body's Think, every tick
-- positional, every bot every tick, a table of args would be writes and reads the loop doesn't need
--
-- each thread is { cor, onDone, whenBusy, onDrop, threshMul } in myTbl.BehaviourThreads, keyed by name, the body makes them, see the terminator's aicore.lua
-- a thread thrown away mid work goes through AiCore.DropThread, so its onDrop always runs, one that ends itself, DONE_CLEANUP, doesn't need it
-- a thread yields a BOT_COROUTINE_RESULTS, or nothing to keep going this tick while there's budget
-- the yield trackers watch every resume, see terminator_aicore_profilers.lua, the tasks the threads run are terminator_sharedbrain/sv_tasks.lua's
terminator_Extras = terminator_Extras or {}

local AiCore = terminator_Extras.AiCore or {}
terminator_Extras.AiCore = AiCore

local SysTime = SysTime
local CurTime = CurTime
local pairs = pairs
local isstring = isstring

local printTasks
if GetConVar( "term_debugtasks" ) then
    printTasks = GetConVar( "term_debugtasks" ):GetBool()

end
hook.Add( "InitPostEntity", "getprinttasks_aicore", function()
    printTasks = GetConVar( "term_debugtasks" ):GetBool()

end )
cvars.AddChangeCallback( "term_debugtasks", function( _, _, newValue )
    printTasks = tobool( newValue )

end, "TerminatorDebugTasks_LastYield" )

local coroutine_resume = coroutine.resume

hook.Add( "Terminator_CoroutineCounterStarted", "relocalize_resume", function()
    coroutine_resume = coroutine.resume

end )

-- masks
local BOT_COROUTINE_RESULTS = {
    DONE = 1, -- this thread is done for now
    WAIT = 2, -- wait until next think
    PATHING = 4, -- let us get put in the pathing budget queue
    PATHING_DONTWAIT = 8, -- still a pathing yield, but dont count towards the budget, added for debugging pathing yields
    DONE_CLEANUP = 16, -- end and teardown this thread

}
terminator_Extras.BOT_COROUTINE_RESULTS = BOT_COROUTINE_RESULTS

-- the table's made here, terminator_aicore_profilers.lua fills it in, it loads right after this
local profilers = terminator_Extras.term_Profilers or {}
terminator_Extras.term_Profilers = profilers
local profiling = profilers.profiling -- local copies for the hot loop, terminator_aicore_profilers.lua owns the real ones
local profilingMem = profilers.profilingMem
local resumeStartedAt = 0 -- when the resume running right now began, so a path step can charge itself mid resume

hook.Add( "terminator_ProfilingFlagsChanged", "relocalize_profiling", function()
    profiling = profilers.profiling
    profilingMem = profilers.profilingMem

end )

function profilers.GetResumeStartedAt()
    return resumeStartedAt

end

local costThisTick = 0 -- total path yields used this tick
local pathSecondsThisTick = 0 -- and how long the work before them took
-- shared path yield budget every bot gets. mitigates freezes from multiple bots pathing at once.
-- both have to run out. most of A*'s yields are ~3us of work, at 60 a tick a bot stood still 340 ticks for 12ms of thinking
-- but a region walk, or a strider, does a lot more between yields, going by time alone they'd get less
local probablyLagging = 60
local probablyLaggingSeconds = 0.001
local budgetEveryoneGets = 2 -- but we let every bot get at least this many patch yields per think, otherwise they stand still forever.
local budgetAddIfNear = 2 -- if bot near enemy, gets this many more path yields 
local budgetAddIfNextTo = 5 -- next to, this many more
local budgetAddIfDueling = 10 -- fighting a player up close, this many on top of that, never unlimited, a whole horde can be dueling
local lastTick = CurTime()
local nearDist = 3000
local nextToDist = 650
if game.IsDedicated() then
    budgetEveryoneGets = 3

end

--[[------------------------------------
    Name: AiCore.DropThread
    Desc: Throws away one of ent's threads, mid work or not, and runs its onDrop, what it set across a yield goes with it.
        Every drop goes through here, so no drop site has to remember what to clean up.
    Arg1: Entity | ent |
    Arg2: table | myTbl |
    Arg3: string | name | Its key in myTbl.BehaviourThreads.
--]]------------------------------------
function AiCore.DropThread( ent, myTbl, name )
    local threads = myTbl.BehaviourThreads
    local threadDat = threads and threads[name]
    if not threadDat then return end
    threads[name] = nil
    if threadDat.onDrop then threadDat.onDrop( ent, myTbl ) end

end

--[[------------------------------------
    Name: AiCore.ThinkThreads
    Desc: One tick of ent's threads, each resumed until it's done for the tick, out of time, or out of pathing budget.
        Out of time, it carries on where it was next tick.
    Arg1: Entity | ent |
    Arg2: table | myTbl |
    Arg3: number | cur | CurTime(), the body's Think already has it.
    Arg4: number | thresh | Seconds of work this tick, each thread gets this much, times its threshMul if it has one.
    Arg5: number | distToEnem | Nearer its enemy, more PATHING yields once every bot's together have used up the shared budget.
    Arg6: bool | dueling | It's fighting a player up close, even more PATHING yields.
    Ret1: bool | Whether any thread ran.
--]]------------------------------------
function AiCore.ThinkThreads( ent, myTbl, cur, thresh, distToEnem, dueling )
    if lastTick ~= cur then
        costThisTick = 0
        pathSecondsThisTick = 0
        lastTick = cur

    end

    local threads = myTbl.BehaviourThreads
    local doneSomething
    for index, threadDat in pairs( threads ) do
        local thread = threadDat.cor
        local onDone = threadDat.onDone
        local whenBusy = threadDat.whenBusy
        local threadThresh = thresh * ( threadDat.threshMul or 1 )
        local oldTime = SysTime()
        local myPathingCostThisTick = 0
        local wasBusy
        local oldLuaMemDebug
        local profilerOverhead = 0

        local done
        local stoppedFor -- why we got cut off this tick, if we did, for the path step tracker

        while thread and not done do
            -- the budget is deliberately cumulative for the whole tick. profilerOverhead
            -- comes back off it so a bot runs the same code whether or not youre watching
            if ( SysTime() - oldTime ) - profilerOverhead > threadThresh then
                stoppedFor = "outOfTime"
                break

            end

            if printTasks and index ~= "disabledCor" then
                myTbl.lastYieldLocation = debug.traceback( thread )

            end
            doneSomething = true
            wasBusy = true -- did we have at least 1 normal yield?

            if profilingMem then
                collectgarbage( "stop" )
                oldLuaMemDebug = collectgarbage( "count" )

            end

            -- timed tight around the resume, so the profiler never charges itself
            local segmentStart = SysTime()
            resumeStartedAt = segmentStart
            local noErrors, result = coroutine_resume( thread, ent, myTbl )
            local segmentCost = SysTime() - segmentStart

            if profiling then
                local overheadStart = SysTime()

                local luaMemUsed
                if profilingMem then
                    luaMemUsed = collectgarbage( "count" ) - oldLuaMemDebug
                    collectgarbage( "restart" )

                end

                -- overheadStart was taken right after the resume, so this is the tick total
                -- as of this segment ending, for free. profilerOverhead is still last
                -- iteration's, which is what we want, this segment hasnt added to it yet
                local overshoot = ( overheadStart - oldTime ) - profilerOverhead - threadThresh

                profilers.RecordSegment( {
                    myTbl = myTbl,
                    thread = thread,
                    result = result,
                    segmentStart = segmentStart,
                    segmentCost = segmentCost,
                    overshoot = overshoot,
                    luaMemUsed = luaMemUsed,
                } )

                profilerOverhead = profilerOverhead + ( SysTime() - overheadStart )

            end

            if noErrors == false then -- something errored in there
                local stackAfter = debug.traceback( thread )
                AiCore.DropThread( ent, myTbl, index )
                result = result or "unknown error"
                ErrorNoHalt( "TERM ERROR: " .. tostring( ent ) .. " in " .. index .. "\n" .. result .. "\n" .. stackAfter .. "\n" )
                wasBusy = false
                break

            elseif result == BOT_COROUTINE_RESULTS.WAIT then -- all done this tick
                wasBusy = false
                break

            elseif result == BOT_COROUTINE_RESULTS.PATHING then -- pathing yield, count towards global budget
                pathSecondsThisTick = pathSecondsThisTick + segmentCost
                local budgetIGet = budgetEveryoneGets
                if distToEnem < nextToDist then
                    budgetIGet = budgetIGet + budgetAddIfNextTo

                elseif distToEnem < nearDist then
                    budgetIGet = budgetIGet + budgetAddIfNear

                end
                if dueling then budgetIGet = budgetIGet + budgetAddIfDueling end
                local budgetIsGone = costThisTick > probablyLagging and pathSecondsThisTick > probablyLaggingSeconds
                if myPathingCostThisTick >= budgetIGet and budgetIsGone then -- hack to stop groups of bots from nuking session perf
                    stoppedFor = "outOfBudget"
                    break

                end
                myPathingCostThisTick = myPathingCostThisTick + 1
                costThisTick = costThisTick + 1
                wasBusy = false

            elseif result == BOT_COROUTINE_RESULTS.DONE then -- this thread is finished
                if whenBusy then -- final whenBusy call
                    whenBusy( ent, myTbl, true )

                end
                if onDone then -- tell the thread we're done
                    onDone( ent, myTbl )

                end
                wasBusy = false -- dont call whenBusy after onDone
                done = true
                break

            elseif result == BOT_COROUTINE_RESULTS.DONE_CLEANUP then -- this thread is finished, and we need to cleanup
                threads[index] = nil

                if whenBusy then -- final whenBusy call
                    whenBusy( ent, myTbl, true )

                end
                if onDone then -- tell the thread we're done
                    onDone( ent, myTbl )

                end
                wasBusy = false -- dont call whenBusy after onDone
                done = true
                break

            elseif isstring( result ) then -- invalid yield, needs to be BOT_COROUTINE_RESULTS
                local stackAfter = debug.traceback( thread )
                ErrorNoHalt( "TERM ERROR: " .. tostring( ent ) .. " for " .. index .. "\nUnknown yield result: " .. tostring( result ) .. "\n" .. stackAfter .. "\n" )

            end
        end
        if profiling and stoppedFor then
            profilers.NoteStop( myTbl, thread, stoppedFor )

        end
        if whenBusy and wasBusy then -- move us forward along our path and stuff
            whenBusy( ent, myTbl )

        end
    end
    return doneSomething

end
