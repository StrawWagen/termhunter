terminator_Extras = terminator_Extras or {}

-- the timer every big vehicle's brain thinks on, the strider, the gunship, the rescue heli
-- their brains run on timers of their own, so nothing the engine does for its npcs stops them, see thinking.Start
-- the ai convars they ask are every bot's, ENT:DisabledThinking and ENT:IgnoringPlayers, see terminator_sharedbrain/sv_thinking.lua
local thinking = terminator_Extras.bigVehicleThinking or {}
terminator_Extras.bigVehicleThinking = thinking

local vecZero = Vector( 0, 0, 0 )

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
        think( ent )

    end )
end
