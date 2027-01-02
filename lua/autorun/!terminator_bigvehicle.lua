-- the base for big vehicles, striders, gunships, helis, whatever drives
-- each is a class on entities/terminator_bigvehicle_base.lua, the fliers on terminator_bigflier_base.lua, its body scripted or an engine npc's
-- surface points, where a body could stand or hold on, start at terminator_bigvehicle/sv_surfacepoints.lua
-- the map in chunks, built in the background and searched, for whatever finds its way around, start at terminator_regions/sv_regions.lua
-- routes over them, each body its own, start at terminator_Extras.bigVehicleRoutes.Register, in terminator_bigvehicle/sv_routes.lua
-- walking one, the routes as a pathfinder for the path follower, start at terminator_Extras.bigVehicleRoutePathfinder.New, in terminator_bigvehicle/sv_routepathfinder.lua
-- working out where someone went inside, start at terminator_Extras.bigVehicleInterior.New, in terminator_bigvehicle/sv_interior.lua
-- how one's hurt, a cap, a cooldown and a health floor, start at terminator_Extras.bigVehicleWounds.DamageToTake, in terminator_bigvehicle/sv_wounds.lua
-- terminator_bigvehicle_debug_timing for where a body's server time goes, _cl for the client's, see terminator_bigvehicle/sh_timing.lua
--
-- the ! sorts it before every other addon's autorun/, the bodies built on it take locals to these as they load
terminator_Extras = terminator_Extras or {}

-- the timing's both sides', the client times what it draws and poses, everything else here is the server's
AddCSLuaFile( "terminator_bigvehicle/sh_timing.lua" )
include( "terminator_bigvehicle/sh_timing.lua" ) -- before anything it times
if not SERVER then return end

include( "terminator_bigvehicle/sv_thinking.lua" )
include( "terminator_bigvehicle/sv_bigvehiclecfg.lua" )
include( "terminator_regions/sv_regions.lua" ) -- needs the timing and the thinking
include( "terminator_regions/sv_navregions.lua" ) -- the navmesh cut up with it, for the bots
include( "terminator_bigvehicle/sv_surfacepoints.lua" ) -- needs its cfg, and the regions to sort its queues
include( "terminator_bigvehicle/sv_routes.lua" ) -- needs the surface points, the regions and its cfg
include( "terminator_bigvehicle/sv_routepathfinder.lua" ) -- needs the routes
-- how it fights, how it's hurt, who it holds a grudge against, and how it circles them, who it fights is every bot's, see terminator_sharedbrain/sv_enemies.lua
include( "terminator_bigvehicle/sv_wounds.lua" )
include( "terminator_bigvehicle/sv_spite.lua" )
include( "terminator_bigvehicle/sv_orbit.lua" )
include( "terminator_bigvehicle/sv_interior.lua" ) -- where someone it lost could be, needs the surface points and its cfg
