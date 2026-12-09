if not SERVER then return end

-- the base for big vehicles, striders, gunships, helis, whatever drives
-- footholds, where a body could stand or hold on, start at terminator_bigvehicle/sv_footholds.lua
-- routes over them, each body its own, start at terminator_Extras.bigVehicleRoutes.Register, in terminator_bigvehicle/sv_routes.lua
-- how one's hurt, a cap, a cooldown and a health floor, start at terminator_Extras.bigVehicleWounds.DamageToTake, in terminator_bigvehicle/sv_wounds.lua
-- terminator_bigvehicle_debug_timing for where a body's server time goes, see terminator_bigvehicle/sv_timing.lua
--
-- an addon whose own autorun/ file sorts before this one includes this file first, its files take locals to these as they load
-- so this runs once, whoever includes it first, autorun includes it again and it stops here
-- GAMEMODE is only nil while autoruns load, so saving this file still runs it again
if terminator_Extras and terminator_Extras.bigVehicleLoaded and not GAMEMODE then return end
terminator_Extras = terminator_Extras or {}
terminator_Extras.bigVehicleLoaded = true

include( "terminator_bigvehicle/sv_timing.lua" ) -- before anything it times
include( "terminator_bigvehicle/sv_thinking.lua" )
include( "terminator_bigvehicle/sv_bigvehiclecfg.lua" )
include( "terminator_bigvehicle/sv_footholds.lua" ) -- needs its cfg
include( "terminator_bigvehicle/sv_routes.lua" ) -- needs the footholds and its cfg
-- how it fights, who it saw last, how it's hurt, who it holds a grudge against, and how it circles them
include( "terminator_bigvehicle/sv_sightings.lua" )
include( "terminator_bigvehicle/sv_wounds.lua" )
include( "terminator_bigvehicle/sv_spite.lua" ) -- needs thinking
include( "terminator_bigvehicle/sv_orbit.lua" )
