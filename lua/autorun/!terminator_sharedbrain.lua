-- the shared brain, every bot behaviour the terminators and the big vehicles both have, one hemisphere a file, in terminator_sharedbrain/
-- a base includes each hemisphere it uses, and everything it does to fit it sits directly under that include, see THE_SLOP_HOLE.md
--
-- terminator_Extras.SharedBrain.Include( ENT, "allies" ) -- as a class's file loads, that hemisphere's methods become the class's
--
-- a hemisphere file fills SharedBrain.Hemisphere( name ) with methods, then ends with SharedBrain.Reattach( name )
-- methods are copied, not looked up through anything, they cost what any method of the class costs
-- a method the class defines itself is never overwritten, its own override wins
-- a world system, state every bot shares or hooks on the world, isn't a hemisphere, it stays a library of its own, eg the alerter, the heat map
--
-- the ! sorts it before every other addon's autorun/, brutal_combine_units' task files take locals to its tasks as they load
-- so nothing here reads another autorun file as it loads, eg the tasks hemisphere reads baseCoroutineThresh on first use
terminator_Extras = terminator_Extras or {}

local SharedBrain = terminator_Extras.SharedBrain or {}
terminator_Extras.SharedBrain = SharedBrain

local entMeta = FindMetaTable( "Entity" )
local npcMeta = FindMetaTable( "NPC" )

-- [name] = { [methodName] = function }, refilled in place when its file's saved
SharedBrain.hemispheres = SharedBrain.hemispheres or {}
-- [name] = { [table] = true }, every class table, and engine npc's own table, that included it
SharedBrain.includedBy = SharedBrain.includedBy or {}
-- every function a hemisphere has handed out, so a refresh replaces its own old copies, never a class's override
SharedBrain.ours = SharedBrain.ours or setmetatable( {}, { __mode = "k" } )
-- [methodName] = true, names the engine's metatables also have, wrapped so the hemisphere's wins on an npc, see Npc bodies in sv_tasks.lua
SharedBrain.wrapped = SharedBrain.wrapped or {}

--[[------------------------------------
    Name: SharedBrain.Hemisphere
    Desc: A hemisphere's methods table, emptied, for its file to fill. Methods take the bot as self, as any ENT method.
    Arg1: string | name |
    Ret1: table |
--]]------------------------------------
function SharedBrain.Hemisphere( name )
    local methods = SharedBrain.hemispheres[name] or {}
    table.Empty( methods )
    SharedBrain.hemispheres[name] = methods
    return methods

end

local function copyOnto( tbl, methods )
    for methodName, fn in pairs( methods ) do
        local own = rawget( tbl, methodName )
        if own == nil or SharedBrain.ours[own] then tbl[methodName] = fn end

    end
end

--[[------------------------------------
    Name: SharedBrain.Include
    Desc: Makes a hemisphere's methods a class's, hand it ENT as the class's file loads, every bot of the class and the classes based on it gets them.
        Or an engine npc's own GetTable(), for one with no class, see Tasks.Init.
    Arg1: table | tbl |
    Arg2: string | name |
--]]------------------------------------
function SharedBrain.Include( tbl, name )
    local methods = SharedBrain.hemispheres[name]
    if not methods then
        ErrorNoHaltWithStack( "SharedBrain.Include: no hemisphere named " .. tostring( name ) .. "\n" )
        return

    end
    local includers = SharedBrain.includedBy[name]
    if not includers then
        includers = setmetatable( {}, { __mode = "k" } ) -- a class's old table goes when it's refreshed, an npc's when it's removed
        SharedBrain.includedBy[name] = includers

    end
    includers[tbl] = true
    copyOnto( tbl, methods )

end

-- whether ent's class, or one it's based on, included the hemisphere, an engine body's class is its brain's, not its engine npc's
local function classIncluded( ent, includers )
    local bodies = terminator_Extras.bigVehicleBodies
    local class = bodies and bodies.live[ent] or ent:GetClass()
    for tbl in pairs( includers ) do
        local included = tbl.ClassName
        if included and ( class == included or scripted_ents.IsBasedOn( class, included ) ) then return true end

    end
    return false

end

--[[------------------------------------
    Name: SharedBrain.Reattach
    Desc: The last line of a hemisphere's file. Hands its methods to every table that included it, and every bot already out, saving the file reaches them all.
        Each bot holds its own copy of its class's table, see scripted_ents.Register, so they're walked too. Only on a save, never per think.
    Arg1: string | name |
--]]------------------------------------
function SharedBrain.Reattach( name )
    local methods = SharedBrain.hemispheres[name]
    for methodName, fn in pairs( methods ) do
        SharedBrain.ours[fn] = true
        -- on an npc the engine's metatable is looked in before the entity's table, the engine's would win
        if not SharedBrain.wrapped[methodName] and ( npcMeta[methodName] ~= nil or entMeta[methodName] ~= nil ) then
            ErrorNoHalt( "SharedBrain: the " .. name .. " hemisphere's " .. methodName .. " shares its name with an engine metatable function, on an npc the engine's wins\n" )

        end
    end

    local includers = SharedBrain.includedBy[name]
    if not includers then return end
    for tbl in pairs( includers ) do copyOnto( tbl, methods ) end
    for _, ent in ents.Iterator() do
        if classIncluded( ent, includers ) then copyOnto( entMeta.GetTable( ent ), methods ) end

    end
end

--[[------------------------------------
    Name: SharedBrain.Pals
    Desc: Whether two things are on the same team, their isTerminatorHunterChummy. Two with none are pals, the terminators' way.
    Arg1: Entity or table | ent1 |
    Arg2: Entity or table | ent2 |
    Ret1: bool |
--]]------------------------------------
function SharedBrain.Pals( ent1, ent2 )
    return ent1.isTerminatorHunterChummy == ent2.isTerminatorHunterChummy

end

AddCSLuaFile( "terminator_sharedbrain/sh_actions.lua" )
include( "terminator_sharedbrain/sh_actions.lua" ) -- both realms, a driver's client draws the hints

if not SERVER then return end

include( "terminator_sharedbrain/sv_tasks.lua" )
include( "terminator_sharedbrain/sv_thinking.lua" )
include( "terminator_sharedbrain/sv_hearing.lua" )
include( "terminator_sharedbrain/sv_allies.lua" )
include( "terminator_sharedbrain/sv_breaking.lua" )
include( "terminator_sharedbrain/sv_enemies.lua" ) -- needs hearing and breaking
include( "terminator_sharedbrain/sv_inform.lua" ) -- needs allies and enemies
