-- feuds, something hates what hurt it, and it hates it back, every terminator's and every big vehicle's
--
-- terminator_Extras.MakeFeud( ent, attacker, hurt ) -- from what hurt ent, or what it spotted
-- function ENT:FeudStarting( enemy ) return false end -- a class's say, false and there's no feud, see MakeFeud
--
-- what's here is the terminator's MakeFeud's shared half, its infighting and its memory stay in its enemyoverrides.lua
-- priority's the engine's, the higher hated enemy's the one it goes for, a tie the nearer, see CAI_BaseNPC::BestEnemy
-- an entity's relationship replaces its class's, it doesn't take the higher, so setting one can lower it, see MakeFeud
terminator_Extras = terminator_Extras or {}

local entMeta = FindMetaTable( "Entity" )
local IsValid = IsValid
local getmetatable = getmetatable

-- the terminator's checks, faster than IsNPC and the like
local npcMeta = FindMetaTable( "NPC" )
local nextbotMeta = FindMetaTable( "NextBot" )
local plyMeta = FindMetaTable( "Player" )

-- a player over anything, the terminator's
local playerPriority = 1000
local creaturePriority = 100
local otherPriority = 1
-- a hit that couldn't hurt it, bullets on a strider, ties with the engine's class relationships, which are 0
-- an enemy from then on, but one it only goes for when nothing it hates more is around
local harmlessPriority = 0

-- a terminator keeps its own relationships, everything else is the engine's
local function setHate( ent, entsTbl, target, priority )
    if entsTbl.TerminatorNextBot then
        entsTbl.Term_SetEntityRelationship( ent, target, D_HT, priority )

    elseif ent.AddEntityRelationship then
        ent:AddEntityRelationship( target, D_HT, priority )

    end
end

--[[---
    terminator_Extras.MakeFeud
    @desc ent hates enemy from now on, and enemy hates it back, unless it hates it already.
        Not something dead, itself, a rocket or a flare. ent's FeudStarting can stop it, returning false.
        It never lowers a priority, an entity's relationship replaces its class's, see the top.
    @param ent Entity, a terminator, or anything with AddEntityRelationship
    @param enemy Entity
    @param hurt bool or nil, false when the hit couldn't hurt it, a feud then, but barely, nil or true by what enemy is
    @return number or nil, the priority it hates enemy at, nil for no feud
---]]
function terminator_Extras.MakeFeud( ent, enemy, hurt )
    if not IsValid( enemy ) then return end
    if enemy == ent then return end
    if entMeta.Health( enemy ) <= 0 then return end -- they already dead, not gonna worry about it
    local class = entMeta.GetClass( enemy )
    if class == "rpg_missile" then return end -- crazy fuckin bug
    if class == "env_flare" then return end -- just as crazy

    local myTbl = entMeta.GetTable( ent )
    if not myTbl then return end
    local starting = myTbl.FeudStarting
    if starting and starting( ent, enemy ) == false then return end

    local meta = getmetatable( enemy )
    local priority
    if hurt == false then
        priority = harmlessPriority

    elseif meta == plyMeta then
        priority = playerPriority

    elseif meta == npcMeta or meta == nextbotMeta then
        priority = creaturePriority

    else
        priority = otherPriority

    end

    local disp, current = ent:Disposition( enemy )
    if disp ~= D_HT or ( current or 0 ) < priority then setHate( ent, myTbl, enemy, priority ) end

    -- it hates it back, at the same priority, unless it already does
    if enemy.Disposition and enemy:Disposition( ent ) ~= D_HT then setHate( enemy, entMeta.GetTable( enemy ), ent, priority ) end
    return priority

end
