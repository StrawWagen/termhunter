-- the thinking hemisphere, the engine's ai convars, as every bot's brain asks them
--
-- terminator_Extras.SharedBrain.Include( ENT, "thinking" )
-- if self:DisabledThinking() then return end
local methods = terminator_Extras.SharedBrain.Hemisphere( "thinking" )

local aiDisabled = GetConVar( "ai_disabled" )
local ignorePlayers = GetConVar( "ai_ignoreplayers" )

--[[------------------------------------
    Name: ENT:DisabledThinking
    Desc: ai_disabled, every npc stands frozen, a brain skips its think and holds still too. A bot can override it, to keep thinking regardless.
    Ret1: bool |
--]]------------------------------------
function methods:DisabledThinking()
    return aiDisabled:GetBool()

end

--[[------------------------------------
    Name: ENT:IgnoringPlayers
    Desc: ai_ignoreplayers, as every npc respects it, it doesn't fight, rage at, or listen for players.
    Ret1: bool |
--]]------------------------------------
function methods:IgnoringPlayers()
    return ignorePlayers:GetBool()

end

terminator_Extras.SharedBrain.Reattach( "thinking" )
