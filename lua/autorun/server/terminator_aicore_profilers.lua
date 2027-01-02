
-- debug trackers for the bot's coroutines, all switched on and off with term_debug_ convars
-- AiCore.ThinkThreads in terminator_aicore.lua feeds every resume in through RecordSegment, start there
-- the yield trackers rank yield sites, the path tracker times each step of building a path

local entMeta = FindMetaTable( "Entity" )

local SysTime = SysTime
local pairs = pairs
local ipairs = ipairs

local profilers = terminator_Extras.term_Profilers or {} -- kept across autorefresh, terminator_aicore.lua makes it, it and pathoverrides hold onto it
terminator_Extras.term_Profilers = profilers

local pathProfiler = profilers.Path or {}
profilers.Path = pathProfiler

-- the one place these get set. ThinkThreads mirrors them into locals for its hot loop, see terminator_ProfilingFlagsChanged
-- an autorefresh wipes the trackers' state below, so they start off again too
profilers.profiling = false -- any tracker on
profilers.profilingMem = false -- the only tracker allowed to touch the collector
hook.Run( "terminator_ProfilingFlagsChanged" )

local trackerOn = {} -- convar name -> bool, several can watch at once
local isYieldTracker = {} -- convar name -> true, for the trackers that read yieldStats
local yieldStats -- every yield tracker feeds this one table, keyed by yield site

local function refreshProfilingFlags()
    local profiling = false
    local yieldTracking = false
    for convar, on in pairs( trackerOn ) do
        if on then
            profiling = true
            yieldTracking = yieldTracking or isYieldTracker[convar]

        end
    end

    profilers.profiling = profiling
    profilers.profilingMem = trackerOn["term_debug_luamem"] or false

    -- nil unless a yield tracker is on, finding the yield site per resume would skew the path tracker's numbers
    if yieldTracking then
        yieldStats = yieldStats or {} -- shared, so turning one tracker off doesnt wipe another

    else
        yieldStats = nil

    end

    hook.Run( "terminator_ProfilingFlagsChanged" )

end

local function ms( seconds )
    return string.format( "%.3f ms", seconds * 1000 )

end


-- yield site trackers

local function yieldStatFor( thread )
    local here = debug.getinfo( thread, 1, "Sl" ) -- on a paused thread, 0 is the C coroutine.yield, 1 is the lua that called it
    if not here then return end -- thread finished, no stack left to read

    local key = here.short_src .. ":" .. here.currentline
    local from = debug.getinfo( thread, 2, "Sl" )
    if from then -- keyed by caller too, so a shared helper doesnt collapse into one row
        key = key .. "  <- " .. from.short_src .. ":" .. from.currentline

    end

    local stat = yieldStats[key]
    if not stat then
        stat = {
            total = 0,
            worst = 0,
            count = 0,
            overTotal = 0, -- ms past thresh this site is responsible for, not time spent
            overCount = 0,
            overWorst = 0,
            pathTotal = 0,
            pathCount = 0,
            mem = 0,
            stack = debug.traceback( thread ), -- printed only, so once per site instead of once per resume

        }
        yieldStats[key] = stat

    end
    return stat

end

local reportMax = 20

local function printYieldReport( heading, valueOf, describe )
    if not yieldStats then permaPrint( "ERR: File was autorefreshed." ) return end

    local rows = {}
    for _, stat in pairs( yieldStats ) do
        if valueOf( stat ) > 0 then
            rows[#rows + 1] = stat

        end
    end

    if #rows <= 0 then permaPrint( "No results found." ) return end

    table.sort( rows, function( a, b ) return valueOf( a ) > valueOf( b ) end )

    local shown = math.min( #rows, reportMax )
    permaPrint( "Found " .. #rows .. " yield sites. Showing the top " .. shown .. "." )
    permaPrint( heading )

    for i = 1, shown do
        local stat = rows[i]
        permaPrint( "-------------------------" )
        permaPrint( describe( stat ) .. "\n", stat.stack )

    end
    permaPrint( "-------------------------" )

    if #rows > reportMax then
        permaPrint( ( #rows - reportMax ) .. " results excluded..." )
        permaPrint( "-------------------------" )

    end
end

local function addTracker( convar, blurb, onStart, onStop )
    CreateConVar( convar, "0", FCVAR_NONE, blurb )
    cvars.AddChangeCallback( convar, function( _, _, newVal )
        local on = tobool( newVal )
        trackerOn[convar] = on

        if on then
            if onStart then onStart() end
            refreshProfilingFlags()
            permaPrint( "Starting " .. convar .. ".\nRun " .. convar .. " 0 to see results" )

        else
            onStop()
            refreshProfilingFlags() -- drops yieldStats once the last tracker is off

        end
    end, "maindebugthinker_" .. convar )

end

local function addYieldTracker( convar, blurb, heading, valueOf, describe )
    isYieldTracker[convar] = true
    addTracker( convar, blurb, nil, function()
        printYieldReport( heading, valueOf, describe )

    end )
end

addYieldTracker(
    "term_debug_overbudgetyields",
    "Prints the yields whose work took a bot over its tick budget",
    "Ranked by how far past CoroutineThresh each site pushed a bot. ADD MORE YIELDS inside the work BEFORE these lines.",
    function( stat ) return stat.overTotal end,
    function( stat )
        return string.format( "overshoot %10s   times %7d   avg %10s   worst %10s   segment avg %10s", ms( stat.overTotal ), stat.overCount, ms( stat.overTotal / stat.overCount ), ms( stat.overWorst ), ms( stat.total / stat.count ) )

    end
)

addYieldTracker(
    "term_debug_uselessyields",
    "Prints the yields firing constantly for almost no work",
    "Ranked by how often they fire. A huge count next to a tiny avg is a yield earning nothing, DELETE it or hoist it out of its loop.",
    function( stat ) return stat.count end,
    function( stat )
        return string.format( "count %7d   avg %10s   total %10s   worst %10s", stat.count, ms( stat.total / stat.count ), ms( stat.total ), ms( stat.worst ) )

    end
)

addYieldTracker(
    "term_debug_worstyieldcosts",
    "Prints the yields spiking performance, causing tiny freezes",
    "Ranked by the single worst segment. These are the stutters.",
    function( stat ) return stat.worst end,
    function( stat )
        return string.format( "worst %10s   total %10s   count %7d", ms( stat.worst ), ms( stat.total ), stat.count )

    end
)

addYieldTracker(
    "term_debug_pathbudget",
    "Prints the total costs of every pathing yield",
    "Ranked by time spent under pathing yields.",
    function( stat ) return stat.pathTotal end,
    function( stat )
        return string.format( "pathing %10s   yields %7d   avg %10s", ms( stat.pathTotal ), stat.pathCount, ms( stat.pathTotal / stat.pathCount ) )

    end
)

addYieldTracker(
    "term_debug_luamem",
    "Prints the yields taking up the most lua memory",
    "Ranked by lua garbage created.",
    function( stat ) return stat.mem end,
    function( stat )
        return string.format( "garbage %9.1f KB   count %7d   avg %8.3f KB", stat.mem, stat.count, stat.mem / stat.count )

    end
)


-- path step tracker, for finding what keeps a bot standing still while it builds a path
-- SetupPathShell opens a record, Step marks where the build has got to,
-- and every resume, and every tick the bot got cut off, is charged to whichever step was running

pathProfiler.history = pathProfiler.history or {} -- finished records, oldest first. luapad can dig through this
local historyMax = 500

local function openStep( record, name )
    local step = {
        name = name,
        startTick = engine.TickCount(),
        cpu = 0, -- seconds spent inside resumes while this step was running
        resumes = 0,
        outOfTime = 0, -- ticks the bot hit CoroutineThresh mid step
        outOfBudget = 0, -- ticks the shared pathing budget cut it off mid step

    }
    record.steps[#record.steps + 1] = step
    record.current = step
    record.stepMark = SysTime()

end

local function closeStep( record )
    -- always called mid resume, so the part of this resume since the step began is ours to charge
    local now = SysTime()
    local step = record.current
    local from = math.max( record.stepMark, profilers.GetResumeStartedAt() )
    step.cpu = step.cpu + ( now - from )
    step.endTick = engine.TickCount()

end

local function finishRecord( record, outcome, endTick )
    record.outcome = outcome
    record.endTick = endTick
    record.thread = nil -- dont keep dead coroutines alive in the history

    local history = pathProfiler.history
    history[#history + 1] = record
    if #history > historyMax then
        table.remove( history, 1 )

    end
end

-- what wanted the path, and where the enemy is, so a goal nobody expected can be told from one that's at someone
local function whyPath( me, myTbl, goal )
    local tasks = {}
    for task in pairs( myTbl.m_ActiveTasks or {} ) do
        if string.StartsWith( task, "movement_" ) then tasks[#tasks + 1] = task end

    end
    local why = "for " .. ( #tasks > 0 and table.concat( tasks, ", " ) or "no movement task" )

    local enemy = myTbl.GetEnemy and myTbl.GetEnemy( me )
    if not IsValid( enemy ) then return why .. ", no enemy" end
    local pos = enemy:GetPos()
    return string.format( "%s, enemy %s at ( %.0f %.0f %.0f ), %d from the goal", why, enemy:GetClass(), pos.x, pos.y, pos.z, isvector( goal ) and pos:Distance( goal ) or -1 )

end

-- starts a record for the path build this bot is beginning, does nothing unless a tracker is on
function pathProfiler.Open( me, myTbl, goal )
    if not profilers.profiling then return end

    -- the last build never closed, its coroutine got restarted or errored
    -- it ends on the last tick it ran, not now, or the gap since would read as waiting
    local unfinished = myTbl.term_PathRecord
    if unfinished then
        unfinished.current.endTick = unfinished.lastTick
        finishRecord( unfinished, "abandoned", unfinished.lastTick )

    end

    local now = engine.TickCount()
    local record = {
        class = entMeta.GetClass( me ),
        goal = isvector( goal ) and Vector( goal ) or nil,
        why = whyPath( me, myTbl, goal ),
        thread = coroutine.running(), -- only resumes of this thread get charged, the priority thread doesnt path
        startTick = now,
        lastTick = now,
        steps = {},
        jitAtStart = jit.status(), -- other addons can flip the jit, so check it per build

    }
    myTbl.term_PathRecord = record
    openStep( record, "starting" )

end

function pathProfiler.Step( myTbl, name )
    local record = myTbl.term_PathRecord
    if not record then return end

    closeStep( record )
    openStep( record, name )

end

-- stores something about the build to print with it, like the A* status
function pathProfiler.Note( myTbl, key, value )
    local record = myTbl.term_PathRecord
    if not record then return end

    record[key] = value

end

-- counters for A* to fill in, nil when this build isnt being recorded
function pathProfiler.NewSearch( myTbl )
    local record = myTbl.term_PathRecord
    if not record then return end

    local search = {
        expansions = 0,
        edges = 0,
        rejected = 0,
        listsMade = 0, -- neighbour lists nobody had kept, the slow part of opening an area, see navsearch.lua

    }
    record.search = search
    return search

end

function pathProfiler.Close( me, myTbl, outcome )
    local record = myTbl.term_PathRecord
    if not record then return end

    record.pathValid = myTbl.PathIsValid( me )
    record.jitAtEnd = jit.status()
    closeStep( record )
    finishRecord( record, outcome, engine.TickCount() )
    myTbl.term_PathRecord = nil

end

local function chargePathResume( myTbl, thread, segmentStart, segmentEnd )
    local record = myTbl.term_PathRecord
    if not record or record.thread ~= thread then return end

    -- the step may have started partway through this resume, earlier parts went to the step before it
    local step = record.current
    local from = math.max( record.stepMark, segmentStart )
    step.cpu = step.cpu + ( segmentEnd - from )
    step.resumes = step.resumes + 1
    record.lastTick = engine.TickCount()

end

local function percentile( sorted, fraction )
    if #sorted <= 0 then return 0 end
    return sorted[math.max( 1, math.ceil( #sorted * fraction ) )]

end

-- abandoned builds never closed, so they only know how it started
local function jitStateOf( record )
    local atEnd = record.jitAtEnd
    if atEnd == nil or atEnd == record.jitAtStart then
        return record.jitAtStart and "on" or "off"

    end
    return "changed"

end

local function printPathReport()
    local history = pathProfiler.history
    if #history <= 0 then permaPrint( "No path builds recorded." ) return end

    local tickMs = engine.TickInterval() * 1000

    -- how long bots waited, start to finish
    local waits = {}
    local byOutcome = {}
    local byAstar = {} -- did it get there, and did the regions help, succeed1 got there, succeed2 ran out of MaxPathingIterations
    local byJitState = { on = 0, off = 0, changed = 0 }
    local areasOpened = 0
    local listsMade = 0
    for _, record in ipairs( history ) do
        if record.search then
            areasOpened = areasOpened + record.search.expansions
            listsMade = listsMade + record.search.listsMade

        end
        waits[#waits + 1] = record.endTick - record.startTick
        byOutcome[record.outcome] = ( byOutcome[record.outcome] or 0 ) + 1
        if record.astarStatus then
            local result = string.format( "%-10s regions %s", record.astarStatus, tostring( record.regionsStatus ) )
            byAstar[result] = ( byAstar[result] or 0 ) + 1

        end
        local jitState = jitStateOf( record )
        byJitState[jitState] = byJitState[jitState] + 1

    end
    table.sort( waits )

    permaPrint( "-------------------------" )
    permaPrint( #history .. " path builds. Ticks waited, start to finish ( 1 tick = " .. string.format( "%.1f", tickMs ) .. " ms ):" )
    permaPrint( string.format( "median %d   95th %d   worst %d", percentile( waits, 0.5 ), percentile( waits, 0.95 ), waits[#waits] ) )
    permaPrint( string.format( "jit during builds: on %d   off %d   changed mid build %d   ( on right now: %s )",
        byJitState.on, byJitState.off, byJitState.changed, tostring( jit.status() )
    ) )

    permaPrint( "-------------------------" )
    permaPrint( "Outcomes:" )
    for outcome, count in SortedPairsByValue( byOutcome, true ) do
        permaPrint( string.format( "%7d   %s", count, tostring( outcome ) ) )

    end

    permaPrint( "-------------------------" )
    permaPrint( "A*, succeed1 got there, succeed2 only got close:" )
    for result, count in SortedPairsByValue( byAstar, true ) do
        permaPrint( string.format( "%7d   %s", count, result ) )

    end
    permaPrint( string.format( "%d areas opened, %d of their neighbour lists had to be made", areasOpened, listsMade ) )

    -- every step, summed over every build. the top rows are where the waiting happens
    local stepTotals = {}
    for _, record in ipairs( history ) do
        for _, step in ipairs( record.steps ) do
            local total = stepTotals[step.name]
            if not total then
                total = { name = step.name, count = 0, ticks = 0, worstTicks = 0, cpu = 0, outOfTime = 0, outOfBudget = 0 }
                stepTotals[step.name] = total

            end
            local ticks = step.endTick - step.startTick
            total.count = total.count + 1
            total.ticks = total.ticks + ticks
            total.worstTicks = math.max( total.worstTicks, ticks )
            total.cpu = total.cpu + step.cpu
            total.outOfTime = total.outOfTime + step.outOfTime
            total.outOfBudget = total.outOfBudget + step.outOfBudget

        end
    end

    local stepRows = {}
    for _, total in pairs( stepTotals ) do
        stepRows[#stepRows + 1] = total

    end
    table.sort( stepRows, function( a, b ) return a.ticks > b.ticks end )

    permaPrint( "-------------------------" )
    permaPrint( "Steps, ranked by total ticks bots spent waiting in them." )
    permaPrint( "out of time/budget is how many of those ticks the bot got cut off, the rest it ran out of work or yielded WAIT." )
    permaPrint( string.format( "%-22s %7s %9s %9s %9s %11s %11s %11s", "step", "count", "ticks", "avg", "worst", "cpu avg", "outoftime", "outofbudget" ) )
    for _, total in ipairs( stepRows ) do
        permaPrint( string.format( "%-22s %7d %9d %9.1f %9d %8.3f ms %11d %11d",
            total.name, total.count, total.ticks, total.ticks / total.count, total.worstTicks,
            total.cpu / total.count * 1000, total.outOfTime, total.outOfBudget
        ) )
    end

    -- the slowest builds in full, with enough to go and reproduce them
    local slowest = {}
    for _, record in ipairs( history ) do
        slowest[#slowest + 1] = record

    end
    table.sort( slowest, function( a, b ) return ( a.endTick - a.startTick ) > ( b.endTick - b.startTick ) end )

    permaPrint( "-------------------------" )
    permaPrint( "Regions found no way, the last few:" )
    local noWays = 0
    for i = #history, 1, -1 do
        local record = history[i]
        if record.regionsStatus ~= "no way through" and record.regionsStatus ~= "still building" or not record.regionsWalk then continue end
        permaPrint( "  " .. record.regionsStatus .. ", " .. record.regionsWalk .. ", " .. record.why )
        noWays = noWays + 1
        if noWays >= 8 then break end

    end

    permaPrint( "-------------------------" )
    permaPrint( "Slowest builds:" )
    for i = 1, math.min( 5, #slowest ) do
        local record = slowest[i]
        local goal = record.goal and string.format( "%.0f %.0f %.0f", record.goal.x, record.goal.y, record.goal.z ) or "?"
        permaPrint( "" )
        permaPrint( string.format( "%s   %d ticks   goal ( %s )   path valid %s   outcome %s   jit %s",
            record.class, record.endTick - record.startTick, goal, tostring( record.pathValid ), tostring( record.outcome ), jitStateOf( record )
        ) )

        permaPrint( "  " .. record.why )
        local search = record.search
        if search then
            permaPrint( string.format( "  A* %s   expansions %d   lists made %d   edges %d   rejected %d   corridor %s   regions %s",
                tostring( record.astarStatus ), search.expansions, search.listsMade, search.edges, search.rejected, tostring( record.corridorLength ), tostring( record.regionsStatus )
            ) )
        end
        if record.regionsWalk then permaPrint( "  regions " .. record.regionsWalk ) end

        for _, step in ipairs( record.steps ) do
            permaPrint( string.format( "  +%-5d %-22s %5d ticks %9.3f ms cpu %6d resumes   outoftime %d   outofbudget %d",
                step.startTick - record.startTick, step.name, step.endTick - step.startTick, step.cpu * 1000, step.resumes, step.outOfTime, step.outOfBudget
            ) )
        end
    end
    permaPrint( "-------------------------" )

end

addTracker(
    "term_debug_pathsteps",
    "Prints how long each step of building a path took, and what kept bots waiting",
    function() pathProfiler.history = {} end,
    printPathReport
)


-- what ThinkThreads calls

-- terminator_aicore.lua replaces this with one that reads its local, so dont clobber that on autorefresh
profilers.GetResumeStartedAt = profilers.GetResumeStartedAt or function()
    return 0

end

-- one finished resume, only called while profiling. segment's fields:
-- myTbl, the bot's entity table
-- thread, the coroutine that just ran
-- result, what it yielded
-- segmentStart, SysTime the resume began
-- segmentCost, seconds the resume took
-- overshoot, seconds past CoroutineThresh the bot's tick was once this resume ended, negative if under
-- luaMemUsed, KB of garbage the resume made, nil unless term_debug_luamem is on
function profilers.RecordSegment( segment )
    local segmentCost = segment.segmentCost
    local luaMemUsed = segment.luaMemUsed
    local result = segment.result
    local results = terminator_Extras.BOT_COROUTINE_RESULTS

    chargePathResume( segment.myTbl, segment.thread, segment.segmentStart, segment.segmentStart + segmentCost )

    if not yieldStats then return end -- only the path tracker is on

    -- charged to the site it yielded AT, so a row reads as "the work ending here"
    local stat = yieldStatFor( segment.thread )
    if not stat then return end

    stat.total = stat.total + segmentCost
    stat.count = stat.count + 1
    if segmentCost > stat.worst then
        stat.worst = segmentCost

    end

    local overshoot = segment.overshoot
    if overshoot > 0 then
        -- how far past thresh this segment pushed us, not how long it was.
        -- a cheap segment that merely happened to cross the line scores
        -- near zero, which is what keeps landing spots off the report
        if overshoot > segmentCost then -- cant be blamed for more than its own length
            overshoot = segmentCost

        end
        stat.overTotal = stat.overTotal + overshoot
        stat.overCount = stat.overCount + 1
        if overshoot > stat.overWorst then
            stat.overWorst = overshoot

        end
    end
    if luaMemUsed then
        stat.mem = stat.mem + luaMemUsed

    end
    if result == results.PATHING or result == results.PATHING_DONTWAIT then
        stat.pathTotal = stat.pathTotal + segmentCost
        stat.pathCount = stat.pathCount + 1

    end
end

-- the bot got cut off this tick, stoppedFor is "outOfTime" or "outOfBudget"
function profilers.NoteStop( myTbl, thread, stoppedFor )
    local record = myTbl.term_PathRecord
    if not record or record.thread ~= thread then return end

    local step = record.current
    step[stoppedFor] = step[stoppedFor] + 1

end
