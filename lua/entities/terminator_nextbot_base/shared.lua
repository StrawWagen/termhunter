ENT.Base = "base_nextbot"

ENT.PrintName = "SB Advanced NextBot Base"
ENT.Author = "Shadow Bonnie (RUS)" -- from SB advanced nextbots, https://steamcommunity.com/sharedfiles/filedetails/?id=2148063174
ENT.Purpose = "Create your own advanced nextbots using this base"

ENT.RenderGroup = RENDERGROUP_OPAQUE
ENT.AutomaticFrameAdvance = true
ENT.Spawnable = false

local entMeta = FindMetaTable("Entity")

ENT.TerminatorNextBot = true


-- Bot's view punch duration
ENT.ViewPunchLength = 0.5

--[[------------------------------------
    Name: AddNetworkVar
    Desc: (LOCAL) Add Get* and Set* functions. This uses directly SetDT* and GetDT*, this will be faster than ENT:NetworkVar
    Arg1: string | type | Type of var.
    Arg2: number | slot | Slot number in DataTable.
    Arg3: string | name | Name of var. Used as name of Set`name` and Get`name` functions.
    Ret1: 
--]]------------------------------------
local _DTGet = {
    Entity = entMeta.GetDTEntity,
    Bool   = entMeta.GetDTBool,
    Int    = entMeta.GetDTInt,
    Float  = entMeta.GetDTFloat,
    Angle  = entMeta.GetDTAngle,
    Vector = entMeta.GetDTVector,
}
local _DTSet = {
    Entity = entMeta.SetDTEntity,
    Bool   = entMeta.SetDTBool,
    Int    = entMeta.SetDTInt,
    Float  = entMeta.SetDTFloat,
    Angle  = entMeta.SetDTAngle,
    Vector = entMeta.SetDTVector,
}
local AddNetworkVar = function(type,slot,name)
    local getter = _DTGet[type]
    local setter = _DTSet[type]
    ENT["Set"..name] = function(self,value) setter(self,slot,value) end
    ENT["Get"..name] = function(self) return getter(self,slot) end
end

-- Current bot weapon
AddNetworkVar("Entity",0,"ActiveWeapon")

-- Player can control bot
AddNetworkVar("Entity",1,"ControlPlayer")

-- Crouch need network for player control
AddNetworkVar("Bool",0,"Crouching")

-- Weapon clips (used to display ammo to player who controls bot, default WEAPON:Clip1 and other methods network only if owner is player)
AddNetworkVar("Int",0,"WeaponClip1")
AddNetworkVar("Int",1,"WeaponClip2")
AddNetworkVar("Int",2,"WeaponMaxClip1")
AddNetworkVar("Int",3,"WeaponMaxClip2")

AddNetworkVar("Float",0,"AimPitch")

-- View punch data
AddNetworkVar("Float",1,"ViewPunchTime")
AddNetworkVar("Angle",0,"ViewPunchAngle")

AddNetworkVar("Vector",0,"ViewOffset") -- shootpos offset from bot's origin
AddNetworkVar("Vector",1,"CrouchViewOffset")
AddNetworkVar("Vector",2,"ControlCameraOffset") -- offset of camera when player controls bot

if CLIENT then
    --[[------------------------------------
        Name: NEXTBOT:GetEyeAngles
        Desc: Returns where bot looks.
            The server's is the enemies hemisphere's, see terminator_sharedbrain/sv_enemies.lua
        Arg1: 
        Ret1: Angle | Eye angles.
    --]]------------------------------------
    function ENT:GetEyeAngles()
        local pitch = self:GetAimPitch()
        local oldPitch = self.m_OldPitch or pitch
        pitch = Lerp( 0.1, oldPitch, pitch ) -- lerp ugly jerky crosshair when driving bot
        self.m_OldPitch = pitch

        local ang = self:GetAngles()
        ang.p = pitch

        return ang
    end
end

--[[------------------------------------
    Name: NEXTBOT:GetViewPunchAngles
    Desc: Returns simple calculated view punch angles.
    Arg1: 
    Ret1: Angle | View punch angles.
--]]------------------------------------
function ENT:GetViewPunchAngles()
    local vptime = self:GetViewPunchTime()+self.ViewPunchLength-CurTime()
    if vptime<0 or vptime>self.ViewPunchLength then return Angle() end
    
    local vptime = vptime/self.ViewPunchLength
    
    local vang = self:GetViewPunchAngle()
    local afr
    
    if vptime>=0.6 then
        local fr = (1-vptime)/0.4
        afr = 1-(1-fr)^2
    else
        local fr = vptime/0.6
        afr = 1-(1-fr)^1.5
    end
    
    return vang*afr
end

--[[------------------------------------
    Name: NEXTBOT:HasWeapon
    Desc: Returns has bot any weapon or not.
    Arg1: 
    Ret1: bool | Has weapon or not
--]]------------------------------------
function ENT:HasWeapon()
    return IsValid( self:GetActiveWeapon() ) and (CLIENT or IsValid( self:GetActiveLuaWeapon() ))
end

--[[------------------------------------
    Name: NEXTBOT:GetShootPos
    Desc: Returns bot's eye position.
    Arg1: 
    Ret1: Vector | Eye position.
--]]------------------------------------
function ENT:GetShootPos()
    return entMeta.LocalToWorld(self, self:IsCrouching() and self:GetCrouchViewOffset() or self:GetViewOffset())
end
function ENT:GetCrouchingShootPos()
    return self:LocalToWorld( self:GetCrouchViewOffset() )
end

--[[------------------------------------
    Name: NEXTBOT:IsCrouching
    Desc: Returns bot is crouching or standing.
    Arg1: 
    Ret1: bool | Bot is crouching or not
--]]------------------------------------
function ENT:IsCrouching()
    return self:GetCrouching()
end
ENT.Crouching = ENT.IsCrouching

--[[------------------------------------
    Name: NEXTBOT:GetAllBaseClasses
    Desc: Gets all baseclasses, for inheriting behaviour non-destructively, see terminator_Extras.GetAllBaseClasses.
    Arg1: table | myTbl | Optimisation table.
    Ret1: table | Table of base classes, first element is direct base, last is root base.
--]]------------------------------------
function ENT:GetAllBaseClasses( myTbl )
    return terminator_Extras.GetAllBaseClasses( self, myTbl )

end