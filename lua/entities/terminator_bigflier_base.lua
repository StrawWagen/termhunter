AddCSLuaFile()

-- a big vehicle on an engine flier, npc_combinegunship, npc_helicopter, steered by terminator_bigfliers/sv_navigator.lua
-- a class sets ENT.EngineClass, its tasks, and in BigVehicleSetup it attaches the navigator, see Engine bodies in terminator_bigvehicle_base.lua
-- brutal_combine_units' terminator_bcgunship.lua is one, terminator_bcgunship_easy.lua a variant of it
--
-- what every flier does is here, once, so the gunship, the dropship and Hunter's Glee's rescue heli can't drift apart
--   self:FlyTo( pos ) -- steers there, every flier's movement tasks end in this
--   local pos, lead = self:NextLead() -- nobody to go for, somewhere to look
--   self:TaskCompleteInto( data, "movement_leave", nil, "all done" ) -- out through the sky, see Leaving
--   self:WorthABigShot( enemy ) -- a missile, a belly cannon, whatever it can't fire often
ENT.Base = "terminator_bigvehicle_base"
DEFINE_BASECLASS( "terminator_bigvehicle_base" )
ENT.Spawnable = false

if CLIENT then return end

local navigator = terminator_Extras.bigFliersNavigator
local heavyTargets = terminator_Extras.bigFliersHeavyTargets

-- no feuds with players, a player's is 1000, a flier's feuds stay under its heavy targets', see terminator_bigfliers/sv_heavytargets.lua
function ENT:FeudStarting( enemy )
    if enemy:IsPlayer() then return false end
    return BaseClass.FeudStarting( self, enemy )

end

-- a flier's brain steers in long strides, its tasks and the navigator's numbers were tuned at this
ENT.ThinkSeconds = 0.3

-- its speed measured every think, and while ai_disabled holds it, so the pause doesn't read as being stuck after
function ENT:BigVehicleThink()
    navigator.UpdateVelocity( self )

end

-- every flier's, whatever its brain, its class's own is beside it
ENT.MyClassTask = {
    BehaveUpdatePriority = function( self )
        heavyTargets.PrioritizeKnownHeavies( self )

    end,
    -- a fight beats wherever it was sent, it doesn't fly back there after
    EnemyFound = function( self )
        self.m_SentTo = nil

    end,
}

--[[------------------------------------
    How dangerous they are
--------------------------------------]]

local heavyThreat = 3

-- a heavy is always a lot, its health against a flier's own says it's ordinary
function ENT:ThreatOf( enemy )
    local threat = BaseClass.ThreatOf( self, enemy )
    if threat <= 0 or not heavyTargets.IsHeavy( enemy ) then return threat end
    return math.max( threat, heavyThreat )

end

-- two people within half the radius of each other, or one heavy
local bigShotRadius = 2500
local bigShotThreat = 1.5

--[[------------------------------------
    Name: ENT:WorthABigShot
    Desc: Whether there's enough threat round target, them included, for the shot it doesn't get often. Only the danger, it doesn't know who else it'd hit.
    Arg1: Entity | target |
    Ret1: bool |
--]]------------------------------------
function ENT:WorthABigShot( target )
    return self:ThreatNear( target:GetPos(), bigShotRadius ) >= bigShotThreat

end

--[[------------------------------------
    Flying
--------------------------------------]]

-- steering is ~60 traces a go, so it runs slower than the brain
ENT.SteerSeconds = 0.9
ENT.m_NextSteerAt = 0 -- 0 steers it again straight away

--[[------------------------------------
    Name: ENT:FlyTo
    Desc: Steers it to pos, around whatever's in the way. Call it every think, it steers on its own clock.
    Arg1: Vector | pos |
    Arg2: table or nil | how | loveSkybox, bool, flying into the sky is the goal. steerSeconds, number, a tighter hand on the stick than its SteerSeconds.
    Ret1: bool or nil | true when it's given up getting there.
--]]------------------------------------
function ENT:FlyTo( pos, how )
    local cur = CurTime()
    if cur < self.m_NextSteerAt then return end
    self.m_NextSteerAt = cur + ( how and how.steerSeconds or self.SteerSeconds )
    return navigator.Steer( self, pos, how and how.loveSkybox )

end

-- what it's up to, drawn on it with its debug convar on, the navigator cfg's debugConVar
function ENT:DebugDoing( doing )
    local debugConVar = self.term_BigFliersNav.cfg.debugConVar
    if not debugConVar or not debugConVar:GetBool() then return end
    debugoverlay.Text( self:GetPos(), doing, self.ThinkSeconds )

end

--[[------------------------------------
    Looking for someone
    where it was sent, then where an ally said they are, then a valuable sound, then wherever players hang out

    local pos, lead = self:NextLead()
    self:LeadChecked( pos, lead, self:FlyTo( pos ) )
--------------------------------------]]

-- a spot on the floor it looks at before anything else, set by a class that's spawned to go somewhere, eg off the spawn menu
ENT.m_SentTo = nil

--[[------------------------------------
    Name: ENT:NextLead
    Desc: Where to look next.
    Ret1: Vector | On the floor for where it was sent, one it was told about, or heard, fly above those. Up in the air when it's wandering.
    Ret2: string | lead, "sentTo", "intercept", "soundHint", or "wander"
--]]------------------------------------
function ENT:NextLead()
    if self.m_SentTo then return self.m_SentTo, "sentTo" end
    -- see ENT:ReceiveInform in terminator_bigvehicle_base.lua
    local toldAt = self:InterceptPos()
    if toldAt then return toldAt, "intercept" end
    -- see terminator_sharedbrain/sv_hearing.lua
    if self:validSoundHint() then return self.lastHeardSoundHint.source, "soundHint" end
    return navigator.WanderPos( self ), "wander"

end

--[[------------------------------------
    Name: ENT:HasLookedAt
    Desc: Whether it's near enough to pos to know nobody's there, half as near when it can't see it.
    Arg1: Vector | pos |
    Arg2: number or nil | within | Across only, 1500 by default.
    Ret1: bool |
--]]------------------------------------
function ENT:HasLookedAt( pos, within )
    within = within or 1500
    local dist = self:GetPos():Distance2D( pos )
    return dist < within / 2 or ( dist < within and self:VisibleVec( pos ) )

end

--[[------------------------------------
    Name: ENT:LeadChecked
    Desc: Forgets a lead once it's looked there, or given up getting there, so NextLead moves on. Every think, after flying at it.
    Arg1: Vector | pos | NextLead's
    Arg2: string | lead | NextLead's
    Arg3: bool or nil | gaveUp | What FlyTo returned.
--]]------------------------------------
function ENT:LeadChecked( pos, lead, gaveUp )
    if lead == "wander" then
        if gaveUp then navigator.RestartWander( self ) end
        return

    end
    if not gaveUp and not self:HasLookedAt( pos ) then return end

    if lead == "sentTo" then
        self.m_SentTo = nil

    elseif lead == "intercept" then
        self.lastInterceptPos = nil

    else
        self.lastHeardSoundHint = nil

    end
end

--[[------------------------------------
    Leaving
    movement_leave, out by the nearest clear way to the sky, or the invisible wall in front of it, back toward where it came in till it's found one
    it never stops looking, somewhere nearer always turns up on the way
    a class that leaves says how in ENT:WayOut
--------------------------------------]]

local leftWithin = 700 -- this close to where it's leaving by, it's gone
-- no closer for this long, it gives up on that way out, and takes the nearest other one
local leaveGiveUpSeconds = 3
local closerBy = 100 -- wedged fliers jitter, less than this isn't getting closer
local givenUpWithin = 1000 -- a way out this near one it gave up on is the same one
local waysOutPerThink = 4 -- tries at finding one
-- and this long, it's stuck, it's gone, the navigator's hard unstuck would put it back over players at ~15
ENT.LeaveStuckSeconds = 8

--[[------------------------------------
    Name: ENT:WayOut
    Desc: A stub, how it looks for its way out.
    Ret1: table | Its sky corridor cfg, see navigator.NewSkyCorridorSearch.
    Ret2: Vector | Where it came in, it heads back there till it's found a way.
    Ret3: Entity or table | What the search's traces ignore, itself, and anything it carries.
--]]------------------------------------
function ENT:WayOut()
end

-- it's out, a class with riders does something with them first
function ENT:LeftTheMap()
    self:Remove()

end

local function gaveUpOn( data, exitPos )
    for _, givenUp in ipairs( data.givenUp ) do
        if givenUp:Distance( exitPos ) < givenUpWithin then return true end

    end
    return false

end

-- keeps data.exitPos the nearest it's found
local function lookForWaysOut( self, data, myPos, goneWithin )
    local search = data.search
    local nearest = data.exitPos and myPos:Distance( data.exitPos ) or math.huge
    local ourVel = self.term_BigFliersNav.measuredVel

    for try = 1, waysOutPerThink do
        -- every miss has it look further up, and the nearest sky is nearly always straight up
        -- so it only gets to when it's going nowhere, or fliers vanish over the middle of the map
        if data.noCloserFor < leaveGiveUpSeconds then search:Reset() end

        -- the way it's already going first
        local towardDir = try == 1 and ourVel:Length2D() > 50 and ourVel or nil
        local exitPos = search:Step( myPos, true, towardDir )
        if not exitPos then continue end

        local dist = myPos:Distance( exitPos )
        -- any closer and it'd vanish where it is
        if dist <= goneWithin or dist >= nearest then continue end
        if gaveUpOn( data, exitPos ) then continue end

        nearest = dist
        data.exitPos = exitPos
        data.foundExitAt = CurTime()

    end
end

ENT.MyTasks = {
    ["movement_leave"] = {
        OnStart = function( self, data )
            local corridorCfg, cameInFrom, filter = self:WayOut()
            data.search = navigator.NewSkyCorridorSearch( corridorCfg, filter )
            data.cameInFrom = cameInFrom
            data.givenUp = {}
            data.leavingTo = nil
            data.closest = math.huge
            data.noCloserFor = 0

        end,
        BehaveUpdateMotion = function( self, data )
            local myPos = self:GetPos()
            -- fast enough and it'd be through the sky between two thinks
            local speed = self.term_BigFliersNav.measuredVel:Length()
            local goneWithin = math.max( leftWithin, speed / 1.5 - 100 )

            local stuck = data.noCloserFor >= leaveGiveUpSeconds
            -- a new one gets its own few seconds
            if stuck and data.exitPos and CurTime() - data.foundExitAt >= leaveGiveUpSeconds then
                table.insert( data.givenUp, data.exitPos )
                data.exitPos = nil

            end
            lookForWaysOut( self, data, myPos, goneWithin )

            local leavingTo = data.exitPos or data.cameInFrom
            self:DebugDoing( "leave" )
            self:FlyTo( leavingTo, { loveSkybox = true } )

            local dist = myPos:Distance( leavingTo )
            if leavingTo ~= data.leavingTo then
                data.leavingTo = leavingTo
                -- noCloserFor keeps counting, or finding ways out while stuck would keep it here forever
                data.closest = dist

            end

            if dist < data.closest - closerBy then
                data.closest = dist
                data.noCloserFor = 0

            else
                data.noCloserFor = data.noCloserFor + self.ThinkSeconds

            end
            if dist < goneWithin or data.noCloserFor >= self.LeaveStuckSeconds then self:LeftTheMap() end

        end,
    },
}
