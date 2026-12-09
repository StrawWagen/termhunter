if not SERVER then return end

-- the base for big vehicles, striders, gunships, helis, whatever drives
-- footholds, where a body could stand or hold on, start at terminator_bigvehicle/sv_footholds.lua
-- routes over them, each body its own, start at terminator_Extras.bigVehicleRoutes.Register, in terminator_bigvehicle/sv_routes.lua
--
-- an addon whose own autorun/ file sorts before this one includes this file first, its files take locals to these as they load
-- so this runs once, whoever includes it first, autorun includes it again and it stops here
-- GAMEMODE is only nil while autoruns load, so saving this file still runs it again
if terminator_Extras and terminator_Extras.bigVehicleLoaded and not GAMEMODE then return end
terminator_Extras = terminator_Extras or {}
terminator_Extras.bigVehicleLoaded = true

include( "terminator_bigvehicle/sv_bigvehiclecfg.lua" )
include( "terminator_bigvehicle/sv_footholds.lua" ) -- needs its cfg
include( "terminator_bigvehicle/sv_routes.lua" ) -- needs the footholds and its cfg
