if not SERVER then return end

-- steering for path_track flyers, npc_helicopter, npc_combinegunship and the like
-- start at terminator_Extras.flightNavigator.Attach, in terminator_flight/sv_flightnavigator.lua
-- in autorun/, not autorun/server/, every addon's autorun/ runs first, so flyers loaded from autorun/server/ find it there

include( "terminator_flight/sv_flightnavigator.lua" )
include( "terminator_flight/sv_skycorridor.lua" ) -- needs RayHitsTriggerPush from the navigator
include( "terminator_flight/sv_flightheavies.lua" )

-- shared between flyers, after the navigator
include( "terminator_flight/behaviours/sv_wander.lua" )
