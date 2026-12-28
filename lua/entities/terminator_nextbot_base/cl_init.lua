include("shared.lua")

local entMeta = FindMetaTable("Entity")

--[[------------------------------------
	NEXTBOT:Initialize
	Initialize our bot
--]]------------------------------------
function ENT:Initialize()
	local myTbl = entMeta.GetTable( self )
	myTbl.SetupSpecialActions( self, myTbl )
end

--[[------------------------------------
	NEXTBOT:Draw
	Draw bot, more optimized than base nextbot DrawModel
--]]------------------------------------
function ENT:Draw()
	entMeta.DrawModel( self )
end

-- Handles Player Control methods
include("cl_playercontrol.lua")
include("drive.lua")
