terminator_Extras = terminator_Extras or {}

-- the timer every big vehicle's brain thinks on, the strider, the gunship, the rescue heli
-- their brains run on timers of their own, so nothing the engine does for its npcs stops them, see thinking.Start
-- the ai convars they ask are every bot's, ENT:DisabledThinking and ENT:IgnoringPlayers, see terminator_sharedbrain/sv_thinking.lua
local thinking = terminator_Extras.bigVehicleThinking or {}
terminator_Extras.bigVehicleThinking = thinking

local vecZero = Vector( 0, 0, 0 )

--[[------------------------------------
    Room for the builds
    a tick that takes longer than it lasts piles up, 6 striders and the builds together were 18ms of a 15ms tick, 2 fps
    the bodies have to think, the surface points and routes can wait, so they build slower the more the bodies are using
--------------------------------------]]

local averageOver = 10 -- ticks, bodies don't all think on the same one

local spentTick = 0
local spentSeconds = 0 -- by every body, so far on spentTick
local averageSeconds = 0 -- a tick

local function nextTick()
    local tick = engine.TickCount()
    local passed = tick - spentTick
    if passed == 0 then return end

    -- nobody asked for a while, or the map changed, whatever they were using then says nothing about now
    if passed < 0 or passed > averageOver then
        averageSeconds = 0

    else
        averageSeconds = averageSeconds + ( spentSeconds - averageSeconds ) / averageOver

    end
    spentTick = tick
    spentSeconds = 0

end

--[[------------------------------------
    Name: terminator_Extras.bigVehicleThinking.Spent
    Desc: Something thought for this long, the builds make room for it. Every big vehicle's think, and every terminator's.
    Arg1: number | seconds |
--]]------------------------------------
function thinking.Spent( seconds )
    nextTick()
    spentSeconds = spentSeconds + seconds

end

--[[---
    thinking.BuildShare
    @desc How much of its time a tick a build can take, less the more the bodies' and the bots' thinking is using, see busyShare in sv_bigvehiclecfg.lua.
    @return number, leastBuildShare to 1
---]]
function thinking.BuildShare()
    nextTick()
    -- looked up here, they load after this file
    local costCfg = terminator_Extras.bigVehicleCfg.Cost
    local left = engine.TickInterval() * costCfg.busyShare - averageSeconds
    local buildsWant = costCfg.buildSecondsPerTick + terminator_Extras.regions.Cfg.buildSecondsPerTick
    return math.Clamp( left / buildsWant, costCfg.leastBuildShare, 1 )

end

local function timerName( ent )
    return "terminator_bigvehiclethink_" .. ent:GetCreationID()

end

--[[---
    thinking.Start
    @desc A brain's think, every seconds, 0 every tick, until ent's gone. Not while it's dead.
        ai_disabled, it hangs where it is like every npc, noclip and the fliers' tracks would carry it on at its last velocity.
    @param ent Entity
    @param seconds number
    @param think function( ent ), wrap what's in it in ProtectedCall, an error shouldn't stop it thinking
    @param frozen function( ent ) or nil, instead, while ai_disabled holds it, eg the fliers keep measuring their speed
---]]
function thinking.Start( ent, seconds, think, frozen )
    local name = timerName( ent )
    timer.Create( name, seconds, 0, function()
        if not IsValid( ent ) then
            timer.Remove( name )
            return

        end
        if ent:Health() <= 0 then return end
        if ent:DisabledThinking() then
            ent:SetLocalVelocity( vecZero )
            if frozen then frozen( ent ) end
            return

        end
        local startedAt = SysTime()
        think( ent )
        thinking.Spent( SysTime() - startedAt )

    end )
end
