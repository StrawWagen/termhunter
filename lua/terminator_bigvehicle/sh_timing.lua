terminator_Extras = terminator_Extras or {}

-- what a big vehicle's hot spots really cost, a hook profiler charges its own overhead to every small call, and these are made of them
-- turn terminator_bigvehicle_debug_timing on, play, turn it off, the report prints to the server console
-- the client's own, what it draws and poses, terminator_bigvehicle_debug_timing_cl, per frame, to your console
-- names nest, a body's Think holds everything it calls, so don't add rows up
-- every call over spikeSeconds is listed under the table, in the order they happened, so a spike reads top to bottom, outermost last
-- the collector finishing a cycle is listed among them, a spike landing on one is likely the collector, not the row it's in
--
-- findFoothold = timing.Wrap( "findFoothold", findFoothold ) -- right under it, every caller below gets the timed one
-- hit = timing.Wrap( "hit", hit, function( ent, seg, thing ) return thing:GetClass() end ) -- what a spike was doing, worked out before the call
-- timing.Work( "findFoothold", priced ) -- inside it, what it got through, for the time per unit of work
-- timing.CountOut( "striders", function() return strider.OutCount end ) -- once, so the report says how many were out
local timing = terminator_Extras.bigVehicleTiming or {}
terminator_Extras.bigVehicleTiming = timing

local spikeSeconds = 0.005 -- a third of a 66 tick server's tick, and of a 60 fps frame
local mostSpikes = 200 -- listed, past this they're only counted

-- the server's counted in ticks, the client's in frames, what each one stutters by
local unit = SERVER and "tick" or "frame"
local unitCount = SERVER and engine.TickCount or FrameNumber

-- [name] = { calls, seconds, worst, work, spikes }
timing.Samples = timing.Samples or {}
-- { name, at, seconds, what } each, the calls over spikeSeconds
timing.Spikes = timing.Spikes or {}
-- [label] = function, how many are out, see CountOut, kept through autorefresh, the bodies registered them as they loaded
timing.Counts = timing.Counts or {}
-- { at, kb } each, when the collector finished a cycle, and the realm's Lua memory after it
timing.Cycles = timing.Cycles or {}
timing.On = false

local startedAt, startedTick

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
    local elapsed = SysTime() - startedAt
    local ticks = math.max( unitCount() - startedTick, 1 )
    print( string.format( "bigvehicle timing, %s, %d %ss over %.1fs, map %s, %s, jit %s",
        SERVER and "server" or "client", ticks, unit, elapsed, game.GetMap(), countsLine(), jit.status() and "on" or "off" ) )
    print( string.format( "%-16s %8s %10s %10s %9s %9s %7s %10s %9s", "name", "calls", "total ms", "ms/" .. unit, "avg us", "worst ms", "spikes", "work", "us/work" ) )

    local names = table.GetKeys( timing.Samples )
    table.sort( names, function( a, b ) return timing.Samples[a].seconds > timing.Samples[b].seconds end )
    for _, name in ipairs( names ) do
        local s = timing.Samples[name]
        print( string.format( "%-16s %8d %10.2f %10.3f %9.1f %9.2f %7d %10s %9s",
            name, s.calls, s.seconds * 1000, s.seconds * 1000 / ticks, s.seconds * 1e6 / math.max( s.calls, 1 ), s.worst * 1000, s.spikes,
            s.work > 0 and tostring( s.work ) or "-",
            s.work > 0 and string.format( "%.2f", s.seconds * 1e6 / s.work ) or "-" ) )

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
        print( string.format( "  %7.2fs %-16s %7.2fms %s", spike.at, spike.name, spike.seconds * 1000, spike.what or "" ) )

    end
    cyclesUpTo( math.huge )
end

local function sampleOf( name )
    local s = timing.Samples[name]
    if not s then
        s = { calls = 0, seconds = 0, worst = 0, work = 0, spikes = 0 }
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
        startedAt, startedTick = SysTime(), unitCount()

    else
        report()

    end
    timing.On = on

end

cvars.AddChangeCallback( convarName, function( _, _, new )
    toggled( tobool( new ) )

end, "terminator_bigvehicle_timing" )
toggled( timing.Debugging:GetBool() )

local function finish( name, started, what, ... )
    local seconds = SysTime() - started
    local s = sampleOf( name )
    s.calls = s.calls + 1
    s.seconds = s.seconds + seconds
    if seconds > s.worst then s.worst = seconds end
    if seconds > spikeSeconds then
        s.spikes = s.spikes + 1
        local spikes = timing.Spikes
        if #spikes < mostSpikes then spikes[#spikes + 1] = { name = name, at = started - startedAt, seconds = seconds, what = what } end

    end
    return ...

end

--[[---
    timing.Wrap
    @desc fn, timed under name while the convar's on, returns all it returns. Off, it costs a call and a check.
    @param name string
    @param fn function
    @param describe function or nil, given fn's arguments before it runs, a string for what it was doing, listed with its spikes
    @return function
---]]
function timing.Wrap( name, fn, describe )
    return function( ... )
        if not timing.On then return fn( ... ) end
        local what = describe and describe( ... )
        local started = SysTime()
        return finish( name, started, what, fn( ... ) )

    end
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
        cycles[#cycles + 1] = { at = SysTime() - startedAt, kb = collectgarbage( "count" ) }

    end
    markNextCycle()

end

if newproxy and not timing.CyclesMarked then
    timing.CyclesMarked = true
    markNextCycle()

end
