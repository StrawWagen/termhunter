local entMeta = FindMetaTable( "Entity" )

local vec_zero = Vector( 0, 0, 0 )

function ENT:getBestPos( ent )
    if not IsValid( ent ) then return nil end
    local shootPos = self:GetShootPos()
    local obj = ent:GetPhysicsObject()
    local pos = ent:GetPos()
    if IsValid( obj ) and not obj:IsMotionEnabled() then
        pos = ent:NearestPoint( shootPos )
        -- put the nearest point a bit inside the entity
        pos = ent:WorldToLocal( pos )
        pos = pos * 0.6
        pos = ent:LocalToWorld( pos )

    elseif IsValid( obj ) then
        local center = obj:GetMassCenter()
        if center ~= vec_zero then
            pos = ent:LocalToWorld( center )

        end
    end


    --debugoverlay.Cross( pos, 5, 5 )

    if pos and ent:GetClass() ~= "func_breakable_surf" and terminator_Extras.PosCanSee( shootPos, pos ) then
        return pos

    end

    return pos

end

-- this is a stupid hack
-- fixes bot firing guns slow in multiplayer, without making bot think faster.
-- eg fixes m9k minigun firing at one tenth its actual fire rate
function ENT:CreateShootingTimer( myTbl )
    if myTbl.IsFodder then return end -- fodder npcs dont get this expensive timer
    local timerName = "terminator_fastshootingthink_" .. self:GetCreationID()
    timer.Create( timerName, 0.05, 0, function()
        if not IsValid( self ) then timer.Remove( timerName ) return end
        if myTbl.terminator_FiringIsAllowed ~= true then return end

        myTbl.WeaponPrimaryAttack( self )

        if math.abs( myTbl.terminator_LastFiringIsAllowed - CurTime() ) > 0.25 then -- stops firing
            myTbl.terminator_FiringIsAllowed = nil

        end
    end )
end

local rangeLeeway = 1.25 -- attack things this many times further than our weapon's range

-- shared by shootAt and shootAtEnemy
-- faces the spot, true as the second return when we're aimed close enough to attack it
local function aimAt( self, myTbl, spot, blockShoot, angTolerance )
    -- DONT touch terminator_FiringIsAllowed and terminator_LastFiringIsAllowed
    -- use shootAt or shootAtEnemy to set them, anything else is a super hack
    -- (player control's automatic fire is the one other place that sets them)
    myTbl.terminator_FiringIsAllowed = nil

    local wep = self:GetActiveWeapon()
    local dmgTracker = myTbl.Term_GetDamageTrackerOf( self, myTbl, wep )

    local dir = spot - myTbl.GetShootPos( self )
    dir:Normalize()

    myTbl.SetDesiredEyeAngles( self, dir:Angle() )

    angTolerance = angTolerance or 11.25
    if myTbl.IsMeleeWeapon( self ) then
        angTolerance = 60

    elseif dmgTracker and dmgTracker.isBurst then
        angTolerance = 4

    end

    local dot = math.Clamp( myTbl.GetAimVector( self, myTbl ):Dot( dir ), 0, 1 )
    local ang = math.deg( math.acos( dot ) )
    local onTarget = ang < 1 or nil

    if blockShoot then return onTarget end

    local lastFiringAllowed = myTbl.terminator_LastFiringIsAllowed or 0
    if lastFiringAllowed < CurTime() then
        myTbl.RunTask( self, "OnMightStartAttacking" )

    end

    if ang > angTolerance then return onTarget end

    if dmgTracker then
        myTbl.TryAndUseWeaponRight( self, myTbl, wep, dmgTracker )

    end
    return onTarget, true

end

local function pullTrigger( self, myTbl )
    if myTbl.IsFodder then -- no shooting timer for fodder npcs
        myTbl.WeaponPrimaryAttack( self )

    else
        myTbl.terminator_LastFiringIsAllowed = CurTime()
        myTbl.terminator_FiringIsAllowed = true -- tell the ShootingTimer that it's shooting time

    end
end

--[[------------------------------------
    Name: NEXTBOT:shootAt
    Desc: Turns to face a spot, and attacks once we're aimed close enough to it.
        Call it every think you want to keep shooting, the trigger's let go 0.25s after the last call.
        Holds fire when the spot's well out of our weapon's range.
        For props, barrels, traps, anything that isn't our enemy. Shooting at them? Use shootAtEnemy.
    Arg1: Vector | endPos | Where to aim. Does nothing if nil.
    Arg2: bool | blockShoot | Just look, don't attack.
    Arg3: number | angTolerance | How many degrees off we can be and still attack, default 11.25. Melee always uses 60, burst weapons 4.
    Ret1: bool | True when we're aimed within 1 degree of it, otherwise nil.
    Ret2: bool | True when we're attacking, otherwise nil. The weapon can still be reloading, or on cooldown.
--]]------------------------------------
function ENT:shootAt( endPos, blockShoot, angTolerance )
    if not endPos then return end
    local myTbl = self:GetTable()

    local onTarget, canAttack = aimAt( self, myTbl, endPos, blockShoot, angTolerance )
    if not canAttack then return onTarget end

    local maxDist = myTbl.GetWeaponRange( self, myTbl ) * rangeLeeway
    if myTbl.GetShootPos( self ):DistToSqr( endPos ) >= maxDist^2 then return onTarget end

    pullTrigger( self, myTbl )
    return onTarget, true

end

--[[------------------------------------
    Name: NEXTBOT:shootAtEnemy
    Desc: shootAt, for our current enemy.
        Leads the shot, goes by how far they are, not the spot, and judges how well our weapon's doing.
    Arg1: Vector | endPos | Where to aim, before leading. Does nothing if nil.
    Arg2: bool | blockShoot | Just look, don't attack.
    Arg3: number | angTolerance | Same as shootAt's.
    Ret1: bool | Same as shootAt's, but for the led spot.
    Ret2: bool | Same as shootAt's.
--]]------------------------------------
function ENT:shootAtEnemy( endPos, blockShoot, angTolerance )
    if not endPos then return end
    local myTbl = self:GetTable()

    local enemy = myTbl.GetEnemy( self )
    local validEnemy = IsValid( enemy )
    local wep = self:GetActiveWeapon()

    if validEnemy then
        local dmgTracker = myTbl.Term_GetDamageTrackerOf( self, myTbl, wep )
        if dmgTracker and not dmgTracker.noLeading then
            endPos = endPos + ( enemy:GetVelocity() - self:GetVelocity() ) * 0.08

        end
    end

    local onTarget, canAttack = aimAt( self, myTbl, endPos, blockShoot, angTolerance )
    if not canAttack then return onTarget end

    local inRange = myTbl.DistToEnemy < myTbl.GetWeaponRange( self, myTbl ) * rangeLeeway

    -- witness me hack for glee
    if validEnemy and enemy.AttackConfirmed then
        if enemy:Health() > 0 and inRange then
            enemy.AttackConfirmed( enemy, self )

        end
        if enemy.attackConfirmedBlock then return onTarget end

    elseif not inRange then
        return onTarget

    -- wep judging, drops weapons that don't do enough damage/aren't compatible with this npc
    -- think is spammed a bit in singleplayer, don't over-judge
    elseif validEnemy and ( myTbl.term_NextJudge or 0 ) < CurTime() then
        myTbl.term_NextJudge = CurTime() + 0.08
        myTbl.JudgeWeapon( self, myTbl, wep )
        myTbl.JudgeEnemy( self, enemy )

    end

    pullTrigger( self, myTbl )
    return onTarget, true

end

--[[------------------------------------
    Name: NEXTBOT:isLookingAt
    Desc: Are we aimed at this spot? Only checks our aim, not if we can see it.
        Guns count their spread, so it can flicker near the edge.
    Arg1: Vector | endpos | Spot to check.
    Arg2: number | angTolerance | How many degrees off still counts, default 11.25.
    Ret1: bool | True if we are, otherwise nil.
--]]------------------------------------
function ENT:isLookingAt( endpos, angTolerance )
    angTolerance = angTolerance or 11.25
    local myTbl = entMeta.GetTable( self )
    local myShoot = myTbl.GetShootPos( self )
    local dir = endpos - myShoot

    dir:Normalize()

    local dot = math.Clamp( myTbl.GetAimVector( self, myTbl ):Dot( dir ), 0, 1 )
    local ang = math.deg( math.acos( dot ) )

    if ang <= angTolerance then
        return true

    end
end

--[[------------------------------------
    Name: NEXTBOT:justLookAt
    Desc: Turns to face a spot, and lets go of the trigger.
        Call it every think, for as long as you want to look.
        If we have an enemy, shooting_handler turns us back to them.
        Set self.blockAimingAtEnemy = CurTime() + 0.15 alongside it to keep looking.
    Arg1: Vector | endpos | Where to look. Does nothing if nil.
--]]------------------------------------
function ENT:justLookAt( endpos )
    self:shootAt( endpos, true )

end

-- called by the shooting_handler while a trap's holding us in place, terminatorStucker
-- true when it's going for the trap, so nothing else should aim
function ENT:BreakOutOfTrap( myTbl, wep )
    local trap = myTbl.terminatorStucker
    if not IsValid( trap ) then return end

    -- fight them instead, if we can hit them from here
    if not myTbl.PreventShooting and myTbl.canHitEnt( self, myTbl, myTbl.GetEnemy( self ) ) then return end

    if wep:Clip1() <= 0 and wep:GetMaxClip1() > 0 then return end -- the shooting_handler reloads it

    if not myTbl.IsMeleeWeapon( self, wep ) then
        -- bullets only, a trap's usually right on us, no rockets
        local ammoData = game.GetAmmoData( wep:GetPrimaryAmmoType() )
        if not ammoData or bit.band( ammoData.dmgtype, DMG_BULLET ) == 0 then
            if not myTbl.TERM_FISTS then return end
            myTbl.DoFists( self )

        end
    end

    local _, _, nearAndCanHit = myTbl.beatUpEnt( self, myTbl, trap, true )
    return nearAndCanHit

end
