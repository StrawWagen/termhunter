
local hasInitialized = terminator_Extras.hasInitPostEntitied
local registerQueue = terminator_Extras.registerNPCQueue or {}

-- false counts, a variant's AdminOnly = false beats its base's true
local function thatOrMember( toGet, class, that )
    local value = that[toGet]
    if value ~= nil then return value end
    return scripted_ents.GetMember( class, toGet )

end

local function actuallyRegister( class, rawENTTbl, overrides )
    -- a big vehicle on an engine npc, sandbox spawns the engine npc, the base makes it this class, see Engine bodies in terminator_bigvehicle_base.lua
    local engineClass = thatOrMember( "EngineClass", class, rawENTTbl )
    local listMember = {
        Name = thatOrMember( "PrintName", class, rawENTTbl ),
        Class = engineClass or class,
        TotalSpawnFlags = engineClass and thatOrMember( "EngineSpawnFlags", class, rawENTTbl ) or nil,
        KeyValues = engineClass and thatOrMember( "EngineKeyValues", class, rawENTTbl ) or nil,
        ScriptedEntityType = thatOrMember( "ScriptedEntityType", class, rawENTTbl ), -- the icon's content type, nil for a plain npc's
        Category = thatOrMember( "Category", class, rawENTTbl ),
        SubCategory = thatOrMember( "SubCategory", class, rawENTTbl ),
        AdminOnly = thatOrMember( "AdminOnly", class, rawENTTbl ),
    }
    if overrides then
        table.Merge( listMember, overrides, true )

    end
    if listMember.Spawnable ~= false then -- nil is spawnable
        list.Set( "NPC", class, listMember )

    end

    if CLIENT then
        language.Add( class, listMember.Name )

    end
end

-- register delayed so the .Category and .SubCategory can be inherited from .Base class tree
-- register off InitPostEntity cause that is totally gonna get errored by some broke addon 
timer.Simple( 0, function()
    hasInitialized = true
    terminator_Extras.hasInitPostEntitied = hasInitialized
    while #registerQueue > 0 do
        local member = table.remove( registerQueue, 1 )
        actuallyRegister( member.class, member.rawENTTbl, member.overrides )

    end
end )


--[[------------------------------------
    Name: terminator_Extras.RegisterNPC
    Desc: Puts your entity in the spawnmenu's NPC tab.
        Call on load, see usage of it in this repo for examples
        Exists so that .SubCategory, etc, can propogate down the BaseClass tree
        Means you just have to change .Category, .SubCategory, .AdminOnly, in one npc and all it's children will follow
    Arg1: string | class | Your entity's class.
    Arg2: table | rawENTTbl | Your ENT table. Its PrintName/Category/SubCategory/AdminOnly ( or its .Base's ) fill the spawn icon.
    Arg3: table | overrides | Override the rawENTTbl values, or add other things that the "NPC" list accepts, like .Weapons
    Ret1:

    EG;
    terminator_nextbot_yourbaseclass
    ENT.Category = "Evil Guys"
    ENT.SubCategory = "Guys"
    terminator_Extras.RegisterNPC( "terminator_nextbot_yourbaseclass", ENT )

    terminator_nextbot_yourbaseclass_evilbossguy
    ENT.Base = "terminator_nextbot_yourbaseclass"
    -- don't need to define category, inherited from base
    ENT.SubCategory = "Bosses"
    terminator_Extras.RegisterNPC( "terminator_nextbot_yourbaseclass_evilbossguy", ENT )

--]]------------------------------------
terminator_Extras.RegisterNPC = function( class, rawENTTbl, overrides )
    if istable( class ) then
        ErrorNoHaltWithStack( "terminator_Extras.RegisterNPC INVALID ARGS, should be ( class, ENT, overrides )" )
        return

    end
    if hasInitialized then -- auto re fresh, make sure to call spawnmenu_reload!
        actuallyRegister( class, rawENTTbl, overrides )
        return

    end
    table.insert( registerQueue, { class = class, rawENTTbl = rawENTTbl, overrides = overrides } )

end