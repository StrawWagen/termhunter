terminator_Extras = terminator_Extras or {}

-- what a big vehicle's hot spots really cost, a hook profiler charges its own overhead to every small call, and these are made of them
-- turn terminator_bigvehicle_debug_timing on, play, turn it off, the report prints to the server console
-- the client's own, what it draws and poses, terminator_bigvehicle_debug_timing_cl, per frame, to your console
-- names nest, a body's Think holds everything it calls, so don't add rows up
-- every call over spikeSeconds is listed under the table, in the order they happened, so a spike reads top to bottom, outermost last
-- each with what its timed children spent in that one call, so a slow call with no slow child shows what piled up
-- the collector finishing a cycle is listed among them, a spike landing on one is likely the collector, not the row it's in
--
-- findFoothold = timing.Wrap( "findFoothold", findFoothold ) -- right under it, every caller below gets the timed one
-- hit = timing.Wrap( "hit", hit, function( ent, seg, thing ) return thing:GetClass() end ) -- what a spike was doing, worked out before the call
-- timing.Work( "findFoothold", priced ) -- inside it, what it got through, for the time per unit of work
-- timing.CountOut( "striders", function() return strider.OutCount end ) -- once, so the report says how many were out
-- timing.Yield() -- in a body's coroutines, in place of coroutine.yield, so a timed call open across the yield only counts its own coroutine's time
local timing = terminator_Extras.bigVehicleTiming or {}
terminator_Extras.bigVehicleTiming = timing

local spikeSeconds = 0.005 -- a third of a 66 tick server's tick, and of a 60 fps frame
local mostSpikes = 200 -- listed, past this they're only counted

-- the server's counted in ticks, the client's in frames, what each one stutters by
local unit = SERVER and "tick" or "frame"
local unitCount = SERVER and engine.TickCount or FrameNumber

-- [name] = { calls, seconds, worst, work, spikes }
timing.Samples = timing.Samples or {}
-- { name, at, seconds, what, children } each, the calls over spikeSeconds
timing.Spikes = timing.Spikes or {}
-- [label] = function, how many are out, see CountOut, kept through autorefresh, the bodies registered them as they loaded
timing.Counts = timing.Counts or {}
-- { at, kb } each, when the collector finished a cycle, and the realm's Lua memory after it
timing.Cycles = timing.Cycles or {}
timing.On = false
-- when this run started, on the table, a wrapper made by an older load of this file still reads the run's clock
timing.StartedAt = timing.StartedAt or SysTime()
timing.StartedTick = timing.StartedTick or unitCount()

-- the timed calls open now, one stack per coroutine, a body's coroutines interleave, see timing.Yield
-- childrenAt[depth] = { [child name] = seconds it spent in this call }, innermost deepest
-- each depth's table is reused, a fresh one a call was garbage charged to the code being timed
-- paused, pausedKb, what this thread's spent yielded so far, a call open across a yield takes off what passed meanwhile
-- an error inside a timed call leaves it open, turning timing on again closes them all
local mainThread = {} -- coroutine.running() is nil outside any thread
local stacks = setmetatable( {}, { __mode = "k" } )
local coroutine_running = coroutine.running
local coroutine_yield = coroutine.yield

local function stackOf( thread )
    local key = thread or mainThread
    local stack = stacks[key]
    if not stack then
        stack = { depth = 0, childrenAt = {}, paused = 0, pausedKb = 0 }
        stacks[key] = stack

    end
    return stack

end

-- "2 striders out, 1 gunships out"
local function countsLine()
    local labels = table.GetKeys( timing.Counts )
    table.sort( labels )
    local parts = {}
    for _, label in ipairs( labels ) do
        parts[#parts + 1] = string.format( "%d %s out", timing.Counts[label]() or 0, label )

    end
    return #parts > 0 and table.concat( parts, ", " ) or "nothing counted"

end

local function report()
    local elapsed = SysTime() - timing.StartedAt
    local ticks = math.max( unitCount() - timing.StartedTick, 1 )
    print( string.format( "bigvehicle timing, %s, %d %ss over %.1fs, map %s, %s, jit %s",
        SERVER and "server" or "client", ticks, unit, elapsed, game.GetMap(), countsLine(), jit.status() and "on" or "off" ) )
    print( string.format( "%-16s %8s %10s %10s %9s %9s %7s %10s %9s %9s %9s", "name", "calls", "total ms", "ms/" .. unit, "avg us", "worst ms", "spikes", "work", "us/work", "alloc mb", "b/call" ) )

    local names = table.GetKeys( timing.Samples )
    table.sort( names, function( a, b ) return timing.Samples[a].seconds > timing.Samples[b].seconds end )
    for _, name in ipairs( names ) do
        local s = timing.Samples[name]
        print( string.format( "%-16s %8d %10.2f %10.3f %9.1f %9.2f %7d %10s %9s %9.1f %9.0f",
            name, s.calls, s.seconds * 1000, s.seconds * 1000 / ticks, s.seconds * 1e6 / math.max( s.calls, 1 ), s.worst * 1000, s.spikes,
            s.work > 0 and tostring( s.work ) or "-",
            s.work > 0 and string.format( "%.2f", s.seconds * 1e6 / s.work ) or "-",
            s.alloc / 1024, s.alloc * 1024 / math.max( s.allocCalls, 1 ) ) )

    end

    if #timing.Spikes == 0 and #timing.Cycles == 0 then return end
    print( string.format( "calls over %.1fms, and the collector's cycles, as they happened", spikeSeconds * 1000 ) )
    local cycles, nextCycle = timing.Cycles, 1
    local function cyclesUpTo( at )
        while cycles[nextCycle] and cycles[nextCycle].at <= at do
            print( string.format( "  %7.2fs gc cycle, %d kb after", cycles[nextCycle].at, cycles[nextCycle].kb ) )
            nextCycle = nextCycle + 1

        end
    end
    for _, spike in ipairs( timing.Spikes ) do
        cyclesUpTo( spike.at + spike.seconds )
        print( string.format( "  %7.2fs %-16s %7.2fms %s%s", spike.at, spike.name, spike.seconds * 1000, spike.what or "", spike.children or "" ) )

    end
    cyclesUpTo( math.huge )
end

local function sampleOf( name )
    local s = timing.Samples[name]
    if not s then
        s = { calls = 0, seconds = 0, worst = 0, work = 0, spikes = 0, alloc = 0, allocCalls = 0 }
        timing.Samples[name] = s

    end
    return s

end

-- its own name on the client, one name on both would be ambiguous on a listen server's host
local convarName = SERVER and "terminator_bigvehicle_debug_timing" or "terminator_bigvehicle_debug_timing_cl"
timing.Debugging = CreateConVar( convarName, "0", { FCVAR_NONE }, "Time big vehicles' hot spots on this side, and print the report when turned off?" )

local function toggled( on )
    if on == timing.On then return end
    if on then
        timing.Samples = {}
        timing.Spikes = {}
        timing.Cycles = {}
        timing.StartedAt, timing.StartedTick = SysTime(), unitCount()
        for key in pairs( stacks ) do stacks[key] = nil end

    else
        report()

    end
    timing.On = on

end

cvars.AddChangeCallback( convarName, function( _, _, new )
    toggled( tobool( new ) )

end, "terminator_bigvehicle_timing" )
toggled( timing.Debugging:GetBool() )

-- " in it, pickNextNode 5.12, body.Turn 0.41", the children that spent most, only for a spike, it builds strings
local mostChildrenListed = 6
local function childrenLine( children )
    local names = table.GetKeys( children )
    if #names == 0 then return nil end
    table.sort( names, function( a, b ) return children[a] > children[b] end )
    local parts = {}
    for i = 1, math.min( #names, mostChildrenListed ) do
        parts[i] = string.format( "%s %.2f", names[i], children[names[i]] * 1000 )

    end
    return " in it, " .. table.concat( parts, ", " )

end

local function finish( stack, name, started, kbBefore, pausedBefore, pausedKbBefore, what, ... )
    local seconds = SysTime() - started - ( stack.paused - pausedBefore )
    local grown = collectgarbage( "count" ) - kbBefore - ( stack.pausedKb - pausedKbBefore )
    local childrenAt = stack.childrenAt
    local depth = stack.depth
    local children = childrenAt[depth]
    depth = math.max( depth - 1, 0 )
    stack.depth = depth
    local parent = childrenAt[depth]
    if depth > 0 and parent then parent[name] = ( parent[name] or 0 ) + seconds end

    local s = sampleOf( name )
    s.calls = s.calls + 1
    s.seconds = s.seconds + seconds
    -- what it allocated, the memory it grew by, a call the collector freed memory during reads short or below zero
    -- below zero's left out, alloc mb is a little low, b/call is over the calls that weren't
    if grown >= 0 then
        s.alloc = s.alloc + grown
        s.allocCalls = s.allocCalls + 1

    end
    if seconds > s.worst then s.worst = seconds end
    if seconds > spikeSeconds then
        s.spikes = s.spikes + 1
        local spikes = timing.Spikes
        if #spikes < mostSpikes then
            spikes[#spikes + 1] = {
                name = name,
                at = started - timing.StartedAt,
                seconds = seconds,
                what = what,
                children = children and childrenLine( children ),
            }
        end

    end
    return ...

end

--[[---
    timing.Wrap
    @desc fn, timed under name while the convar's on, returns all it returns. Off, it costs a call and a check.
        fn can yield, through timing.Yield, only the time its own coroutine spent in it counts.
    @param name string
    @param fn function
    @param describe function or nil, given fn's arguments before it runs, a string for what it was doing, listed with its spikes
    @return function
---]]
function timing.Wrap( name, fn, describe )
    return function( ... )
        if not timing.On then return fn( ... ) end
        local what = describe and describe( ... )
        local stack = stackOf( coroutine_running() )
        local depth = stack.depth + 1
        stack.depth = depth
        local childrenAt = stack.childrenAt
        local children = childrenAt[depth]
        if children then
            for child in pairs( children ) do children[child] = nil end

        else
            childrenAt[depth] = {}

        end
        local kb = collectgarbage( "count" )
        local started = SysTime()
        return finish( stack, name, started, kb, stack.paused, stack.pausedKb, what, fn( ... ) )

    end
end

--[[---
    timing.Yield
    @desc coroutine.yield, for every yield a big vehicle's coroutines make, so a timed call open across it doesn't count what ran meanwhile.
        What it's resumed with is dropped, nothing that yields through it reads that.
    @param result number or nil, a terminator_Extras.BOT_COROUTINE_RESULTS, nil to carry on this tick while there's time
---]]
function timing.Yield( result )
    if not timing.On then
        coroutine_yield( result )
        return

    end
    local stack = stackOf( coroutine_running() )
    local from, kb = SysTime(), collectgarbage( "count" )
    coroutine_yield( result )
    stack.paused = stack.paused + ( SysTime() - from )
    stack.pausedKb = stack.pausedKb + ( collectgarbage( "count" ) - kb )

end

--[[---
    timing.Work
    @desc Adds to what name got through, footholds priced and the like, check timing.On first, it isn't free.
    @param name string
    @param amount number
---]]
function timing.Work( name, amount )
    local s = sampleOf( name )
    s.work = s.work + amount

end

--[[---
    timing.CountOut
    @desc Has the report's first line say how many of something were out when it was turned off, so the totals read per body.
    @param label string, plural, "striders"
    @param count function, returns how many are out now
---]]
function timing.CountOut( label, count )
    timing.Counts[label] = count

end

timing.CountOut( "lua kb", function() return math.floor( collectgarbage( "count" ) ) end )

--[[------------------------------------
    The collector's cycles
    a userdata's finalizer runs as the cycle that collects it ends, each one makes the next
    the chain lives through autorefresh, it calls whatever timing.CycleEnded is now
--------------------------------------]]

local function markNextCycle()
    local sentinel = newproxy( true )
    getmetatable( sentinel ).__gc = function() timing.CycleEnded() end

end

function timing.CycleEnded()
    if timing.On then
        local cycles = timing.Cycles
        cycles[#cycles + 1] = { at = SysTime() - timing.StartedAt, kb = collectgarbage( "count" ) }

    end
    markNextCycle()

end

if newproxy and not timing.CyclesMarked then
    timing.CyclesMarked = true
    markNextCycle()

end

--[[------------------------------------
    The collector's longest step
    the collector works a little at a time, but one step of each cycle can't be split, and its length grows with what's alive
    this runs one whole cycle in its smallest steps, the worst of them is the stall that cycle puts on whatever's running
    run it, forget a cache, run it again, the difference is that cache's share of the stall
--------------------------------------]]

if SERVER then
    concommand.Add( "terminator_bigvehicle_debug_gc", function( ply )
        if IsValid( ply ) and not ply:IsAdmin() then return end
        collectgarbage( "collect" ) -- from a finished cycle, so the steps below are exactly one
        local kb = collectgarbage( "count" )

        local steps, worst, total = 0, 0, 0
        local finished = false
        while not finished and steps < 1000000 do
            local started = SysTime()
            finished = collectgarbage( "step", 0 )
            local seconds = SysTime() - started
            steps = steps + 1
            total = total + seconds
            if seconds > worst then worst = seconds end

        end
        print( string.format( "bigvehicle gc, one cycle in %d steps, worst step %.2fms, all %.2fms, %d kb alive, %s",
            steps, worst * 1000, total * 1000, kb, countsLine() ) )

    end )
end
