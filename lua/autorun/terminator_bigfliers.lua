if not SERVER then return end

-- steering for path_track fliers, npc_helicopter, npc_combinegunship and the like
-- start at terminator_Extras.bigFliersNavigator.Attach, in terminator_bigfliers/sv_navigator.lua
-- in autorun/, not autorun/server/, every addon's autorun/ runs first, so fliers loaded from autorun/server/ find it there
--
-- an addon whose own autorun/ file sorts before this one includes this file first, its files take locals to these as they load
-- so this runs once, whoever includes it first, autorun includes it again and it stops here
-- GAMEMODE is only nil while autoruns load, so saving this file still runs it again
if terminator_Extras and terminator_Extras.bigFliersLoaded and not GAMEMODE then return end
terminator_Extras = terminator_Extras or {}
terminator_Extras.bigFliersLoaded = true

include( "terminator_bigfliers/sv_navigator.lua" )
include( "terminator_bigfliers/sv_skycorridor.lua" ) -- needs RayHitsTriggerPush from the navigator
include( "terminator_bigfliers/sv_heavytargets.lua" )

-- shared between fliers, after the navigator
include( "terminator_bigfliers/behaviours/sv_wander.lua" )
