if not SERVER then return end

-- steering for path_track fliers, npc_helicopter, npc_combinegunship and the like
-- start at terminator_Extras.bigFliersNavigator.Attach, in terminator_bigfliers/sv_navigator.lua
-- the ! sorts it before every other addon's autorun/, the fliers built on it take locals to these as they load
terminator_Extras = terminator_Extras or {}

include( "terminator_bigfliers/sv_navigator.lua" )
include( "terminator_bigfliers/sv_skycorridor.lua" ) -- needs RayHitsTriggerPush from the navigator
include( "terminator_bigfliers/sv_heavytargets.lua" )

-- shared between fliers, after the navigator
include( "terminator_bigfliers/behaviours/sv_wander.lua" )
include( "terminator_bigfliers/sv_enemyhandler.lua" ) -- tasks a flier's brain takes by name, needs the heavy targets
