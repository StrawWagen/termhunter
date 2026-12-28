AddCSLuaFile()

-- a big vehicle on an engine flier, npc_combinegunship, npc_helicopter, steered by terminator_bigfliers/sv_navigator.lua
-- a class sets ENT.EngineClass, its tasks, and in BigVehicleSetup it attaches the navigator, see Engine bodies in terminator_bigvehicle_base.lua
-- brutal_combine_units' terminator_bcgunship.lua is one, terminator_bcgunship_easy.lua a variant of it
ENT.Base = "terminator_bigvehicle_base"
DEFINE_BASECLASS( "terminator_bigvehicle_base" )
ENT.Spawnable = false

if CLIENT then return end

local navigator = terminator_Extras.bigFliersNavigator
local heavyTargets = terminator_Extras.bigFliersHeavyTargets

-- no feuds with players, a player's is 1000, a flier's feuds stay under its heavy targets', see terminator_bigfliers/sv_heavytargets.lua
function ENT:FeudStarting( enemy )
    if enemy:IsPlayer() then return false end
    return BaseClass.FeudStarting( self, enemy )

end

-- a flier's brain steers in long strides, its tasks and the navigator's numbers were tuned at this
ENT.ThinkSeconds = 0.3

-- its speed measured every think, and while ai_disabled holds it, so the pause doesn't read as being stuck after
function ENT:BigVehicleThink()
    navigator.UpdateVelocity( self )

end

-- every flier's, whatever its brain, its class's own is beside it
ENT.MyClassTask = {
    BehaveUpdatePriority = function( self )
        heavyTargets.PrioritizeKnownHeavies( self )

    end,
}
