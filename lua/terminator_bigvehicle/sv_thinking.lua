terminator_Extras = terminator_Extras or {}

-- the engine's ai convars, as every big vehicle's brain asks them, the strider, the gunship, the rescue heli
-- their brains run on timers of their own, so nothing the engine does for its npcs stops them, see thinking.Start
local thinking = terminator_Extras.bigVehicleThinking or {}
terminator_Extras.bigVehicleThinking = thinking

local aiDisabled = GetConVar( "ai_disabled" )
local ignorePlayers = GetConVar( "ai_ignoreplayers" )

--[[---
    thinking.AiDisabled
    @desc Whether ai_disabled is on, every npc stands frozen, a brain should skip its think and hold still too.
    @return bool
---]]
function thinking.AiDisabled()
    return aiDisabled:GetBool()

end

--[[---
    thinking.IgnoringPlayers
    @desc ai_ignoreplayers, as every npc respects it, it doesn't fight, rage at or listen for players.
    @return bool
---]]
function thinking.IgnoringPlayers()
    return ignorePlayers:GetBool()

end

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
        if thinking.AiDisabled() then
            ent:SetLocalVelocity( vecZero )
            if frozen then frozen( ent ) end
            return

        end
        think( ent )

    end )
end
