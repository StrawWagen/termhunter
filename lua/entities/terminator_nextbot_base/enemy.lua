local INT_MIN = -2147483648
local DEF_RELATIONSHIP_PRIORITY = INT_MIN

--[[------------------------------------
	Name: NEXTBOT:SetEnemy
	Desc: Sets active enemy of bot.
	Arg1: Entity | enemy | Enemy to set.
	Ret1: 
--]]------------------------------------
function ENT:SetEnemy(enemy)
	self.m_Enemy = enemy
end

--[[------------------------------------
	Name: NEXTBOT:GetEnemy
	Desc: Returns active enemy of bot.
	Arg1: 
	Ret1: Entity | Enemy
--]]------------------------------------
function ENT:GetEnemy()
	return self.m_Enemy or NULL
end

--[[------------------------------------
	Name: NEXTBOT:SetClassRelationship
	Desc: Sets how bot feels towards entities with that class.
	Arg1: string | class | Entities classname
	Arg2: number | d | Disposition. See D_* Enums
	Arg3: (optional) number | priority | How strong relationship is.
	Ret1: 
--]]------------------------------------
function ENT:SetClassRelationship(class,d,priority)
	self.m_ClassRelationships[class] = {d,priority or DEF_RELATIONSHIP_PRIORITY}
end

--[[------------------------------------
	Name: NEXTBOT:Term_SetEntityRelationship
	Desc: Sets how bot feels towards entity.
	Arg1: Entity | ent | Entity to apply relationship
	Arg2: number | d | Disposition. See D_* Enums
	Arg3: (optional) number | priority | How strong relationship is.
	Ret1: 
--]]------------------------------------
function ENT:Term_SetEntityRelationship(ent,d,priority)
	if not self.m_EntityRelationships then return end
	self.m_EntityRelationships[ent] = {d,priority or DEF_RELATIONSHIP_PRIORITY}
end

--[[------------------------------------
	Name: NEXTBOT:GetRelationship
	Desc: Returns how bot feels about this entity.
	Arg1: Entity | ent | Entity to get disposition from.
	Ret1: number | Priority disposition. See D_* Enums.
	Ret2: number | Priority of disposition.
--]]------------------------------------
function ENT:GetRelationship(ent)
	local d,priority
	
	local entr = self.m_EntityRelationships[ent]
	if entr and (!priority or entr[2]>priority) then
		d,priority = entr[1],entr[2]
	end
	
	local classr = self.m_ClassRelationships[ent:GetClass()]
	if classr and (!priority or classr[2]>priority) then
		d,priority = classr[1],classr[2]
	end
	
	return d or D_NU,priority or DEF_RELATIONSHIP_PRIORITY
end

-- its memory, and what it makes of it, is the enemies hemisphere's, see terminator_sharedbrain/sv_enemies.lua
