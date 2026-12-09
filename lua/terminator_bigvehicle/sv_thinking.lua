terminator_Extras = terminator_Extras or {}

-- the engine's ai convars, as every big vehicle's brain asks them, the strider, the gunship, the rescue heli
-- their brains run on timers of their own, so nothing the engine does for its npcs stops them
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
