if not SERVER then return end

-- steering for path_track flyers, npc_helicopter, npc_combinegunship and the like
-- start at terminator_Extras.bigFliersNavigator.Attach, in terminator_bigfliers/sv_navigator.lua
-- in autorun/, not autorun/server/, every addon's autorun/ runs first, so flyers loaded from autorun/server/ find it there

include( "terminator_bigfliers/sv_navigator.lua" )
include( "terminator_bigfliers/sv_skycorridor.lua" ) -- needs RayHitsTriggerPush from the navigator
include( "terminator_bigfliers/sv_heavies.lua" )

-- shared between flyers, after the navigator
include( "terminator_bigfliers/behaviours/sv_wander.lua" )
