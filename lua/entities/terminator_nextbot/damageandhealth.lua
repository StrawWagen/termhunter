
local ARNOLD_MODEL = "models/terminator/player/arnold/arnold.mdl"
local SKELETON_MODEL = "models/terminator/player/skeleton/t800nw.mdl"

local isnumber = isnumber
local CurTime = CurTime

local entMeta = FindMetaTable( "Entity" )

-- where our side got hurt and died, see terminator_heatmap.lua
-- 1 heat is about one bot's worth of health lost there
local term_Heat = terminator_Extras.term_Heat
term_Heat.RegisterLayer( "term_hurt", { perFaction = true } )
term_Heat.RegisterLayer( "term_deaths", { perFaction = true } )

local DAMAGE_PER_DEATH = 75 -- a frag's, a strider's cannon is about 8 deaths, a gunship's missile 3

-- our side blew up somewhere we've been dying, whatever was killing us in there might be dead
-- so the deaths there count for less
hook.Add( "Term_Explosion", "terminator_coolkillzones", function( attacker, pos, radius, damage )
    if not IsValid( attacker ) then return end
    local faction = attacker.isTerminatorHunterChummy
    if not faction then return end

    local reached = term_Heat.CoolAround( "term_deaths", faction, pos, radius, damage / DAMAGE_PER_DEATH )
    if not reached then return end
    for _, bot in ipairs( terminator_Extras.listeners ) do
        if IsValid( bot ) and bot.isTerminatorHunterChummy == faction then bot:RunTask( "OnKillzoneCooled", reached ) end

    end
end )

function ENT:IsImmuneToDmg( _dmg ) -- stub, for ents based off this!
end

local function ImmuneCheck( self, dmg )
    if self:IsImmuneToDmg( dmg ) then return true end

    local immuneMask = self.term_DMG_ImmunityMask
    if immuneMask and bit.band( dmg:GetDamageType(), immuneMask ) ~= 0 then dmg:ScaleDamage( 0 ) return true end

end

-- fire damage, needs to support vfire...
local function isFireDamage( dmg )
    if dmg:IsDamageType( DMG_BURN ) then return true end
    if dmg:IsDamageType( DMG_SLOWBURN ) then return true end
    if dmg:IsDamageType( DMG_DIRECT ) then
        local attacker = dmg:GetAttacker()
        if IsValid( attacker ) and string.find( attacker:GetClass(), "fire" ) then return true end

    end
    return false

end

--[[------------------------------------
    THIS MANAGES THE BODYGROUP DAMAGE
    it's very hardcoded, some of the oldest code in the repo
--]]------------------------------------
ENT.BGrpHealth = {}
ENT.OldBGrpSteps = {}
ENT.MedCal = 4
ENT.HighCal = 80
-- ENT.FleshCasingHealth
ENT.FleshCasingMaxHealth = 200 --100

ENT.BGrpMaxHealth = {
    [0] = 10,
    [1] = 150,
    [2] = 300,
    [3] = 100,
    [4] = 100,
    [5] = 120,
    [6] = 120,
}
ENT.BodyGroups = {
    ["Glasses"] = 0,
    ["Head"] = 1,
    ["Torso"] = 2,
    ["RArm"] = 3,
    ["LArm"] = 4,
    ["RLeg"] = 5,
    ["LLeg"] = 6,
}
ENT.HitTranslate = {
    [1] = { 0, 1 },
    [2] = { 2 },
    [3] = { 2 },
    [4] = { 4 },
    [5] = { 3 },
    [6] = { 6 },
    [7] = { 5 },
}
ENT.GroupSteps = {
    [0] = { [4] = 1, [3] = 2, [3] = 2, [2] = 2, [1] = 3 },
    [1] = { [3] = 0, [2] = 1, [1] = 2 },
    [2] = { [3] = 0, [2] = 0, [1] = 1 },
    [3] = { [3] = 0, [2] = 0, [1] = 1 },
    [4] = { [3] = 0, [2] = 0, [1] = 1 },
    [5] = { [3] = 0, [2] = 0, [1] = 1 },
    [6] = { [3] = 0, [2] = 0, [1] = 1 },
    --[1] = { 0, 1, 2 },
}

ENT.Rics = {
    "weapons/fx/rics/ric3.wav",
    "weapons/fx/rics/ric5.wav",
}
ENT.Chunks = {
    "physics/body/body_medium_break2.wav",
    "physics/body/body_medium_break3.wav",
    "physics/body/body_medium_break4.wav",
}
ENT.Whaps = {
    "physics/body/body_medium_impact_hard1.wav",
    "physics/body/body_medium_impact_hard2.wav",
    "physics/body/body_medium_impact_hard3.wav",
}
ENT.Hits = {
    "physics/metal/metal_sheet_impact_hard8.wav",
    "physics/metal/metal_sheet_impact_hard7.wav",
    "physics/metal/metal_sheet_impact_hard6.wav",
    "physics/metal/metal_sheet_impact_hard2.wav",
}
ENT.Creaks = {
    "physics/metal/metal_box_strain1.wav",
    "physics/metal/metal_box_strain2.wav",
    "physics/metal/metal_box_strain3.wav",
    "physics/metal/metal_box_strain4.wav",
}

local function BodyGroupDamageThink( self, Group, Damage, Pos, Silent ) -- on 1 bodygroup!
    if not isnumber( Group ) then return end
    if self:GetModel() ~= ARNOLD_MODEL then return end -- only this model has the correct bodygroups

    local CurrHSteps = self.GroupSteps[Group]
    if not istable( CurrHSteps ) then return end

    if not isnumber( self.BGrpHealth[Group] ) then -- first damage!
        self.BGrpHealth[Group] = self.BGrpMaxHealth[Group] -- set to max hp
        self.OldBGrpSteps[Group] = 10

    end

    local newHealth = math.Clamp( self.BGrpHealth[Group] + -Damage, 1, math.huge )
    self.BGrpHealth[Group] = newHealth

    local Steps = table.Count( self.GroupSteps[Group] )
    local CurrStep = math.ceil( ( self.BGrpHealth[Group] / self.BGrpMaxHealth[Group] ) * Steps )
    local OldStep = self.OldBGrpSteps[Group]

    if OldStep <= CurrStep then return end
    self.OldBGrpSteps[Group] = CurrStep
    if Group ~= 0 then -- state decreased, DAMAGE EFFECTS!
        if not Silent then
            self:EmitSound( table.Random( self.Whaps ), 75, math.random( 85, 90 ) )
            self:EmitSound( table.Random( self.Chunks ), 75, math.random( 115, 120 ) )

        end
        local Data = EffectData()
        Data:SetOrigin( Pos )
        Data:SetColor( 0 )
        Data:SetScale( 1 )
        Data:SetRadius( 1 )
        Data:SetMagnitude( 1 )
        util.Effect( "BloodImpact", Data )

    end
    if not isnumber( CurrHSteps[CurrStep] ) then return end
    self:SetBodygroup( Group, self.GroupSteps[Group][CurrStep] )

end

local bloodBurnOffTask = {
    StartsOnInitialize = true,
    OnIgnite = function( self, data )
        if not self.term_isBloodyEndoskeleton then return end
        self.term_isBloodyEndoskeleton = nil
        timer.Simple( math.Rand( 0.75, 1.75 ), function()
            if not IsValid( self ) then return end
            self:RemoveAllDecals()
            self:EmitSound( "ambient/levels/canals/toxic_slime_sizzle3.wav", 78, math.random( 60, 70 ), 0.5, CHAN_STATIC )
            for i, _ in ipairs( self:GetMaterials() ) do
                self:SetSubMaterial( i - 1, "" )

            end
        end )
    end,
}

local function BodyGroupDamage( self, ToBGs, BgDamage, Damage, Silent ) -- on multiple bodygroups!
    local var = 0
    local Count = table.Count( ToBGs )
    while var < Count do
        var = var + 1
        local BGroup = ToBGs[var]
        BodyGroupDamageThink( self, BGroup, BgDamage, Damage:GetDamagePosition(), Silent )

    end

    local fireDamage = isFireDamage( Damage )
    local isFleshRemovalDamage = fireDamage or Damage:IsDamageType( DMG_DISSOLVE ) or Damage:IsDamageType( DMG_ACID ) or Damage:IsDamageType( DMG_POISON ) or Damage:IsDamageType( DMG_BLAST )
    if not isFleshRemovalDamage then return end

    -- t posing ragdoll if we do switchover in the killing blow
    local isKillingBlow = Damage:GetDamage() >= self:Health()
    if isKillingBlow then return end

    local damagedAllOver = table.Count( self.BGrpHealth ) > table.Count( self.BGrpMaxHealth ) * 0.75
    local damageScale = damagedAllOver and 1 or 0.25

    local fleshHp = self.FleshCasingHealth or self.FleshCasingMaxHealth
    local newFleshHP = fleshHp - ( BgDamage * damageScale )
    self.FleshCasingHealth = newFleshHP

    if newFleshHP > 0 then return end

    if not Silent then
        self:EmitSound( table.Random( self.Whaps ), 75, math.random( 85, 90 ) )
        self:EmitSound( table.Random( self.Chunks ), 75, math.random( 115, 120 ) )

    end

    terminator_Extras.becomeEndoskeleton( self )

    if fireDamage then -- all the blood burned away...
        self:Extinguish()
        return -- don't bleed

    else
        self.term_isBloodyEndoskeleton = true
        for i, matName in ipairs( self:GetMaterials() ) do
            self:SetSubMaterial( i - 1, matName .. "_bloody" )

        end
        self:AddTaskLazy( "terminator_bloodyexoskeleton_loseblood", bloodBurnOffTask )

    end

    local startBleedingTime = CurTime()
    local bleedDuration = 10
    local bleedInterval = 0.1
    local bleedDecay = 2 -- higher front-loads more of the bleeding into the first few seconds
    local bleedFloor = math.exp( -bleedDecay * bleedDuration )
    local timerName = "glee_postskinloss_bleed_" .. self:GetCreationID()
    local firstTick = true

    timer.Create( timerName, 0, 0, function()
        if not IsValid( self ) or self:Health() <= 0 then timer.Remove( timerName ) return end

        local elapsed = CurTime() - startBleedingTime
        if elapsed >= bleedDuration then timer.Remove( timerName ) return end

        if firstTick then
            firstTick = false
            timer.Adjust( timerName, bleedInterval )
            self.overrideCrouch = math.max( CurTime() + 0.5, self.overrideCrouch or 0 )

        end

        local hitboxSetCount = self:GetHitboxSetCount()
        if not hitboxSetCount then return end

        -- exp decay rescaled so it's exactly 1 at the start and 0 at bleedDuration
        local bleedChance = ( math.exp( -bleedDecay * elapsed ) - bleedFloor ) / ( 1 - bleedFloor )

        for set = 0, hitboxSetCount - 1 do
            for hitbox = 0, self:GetHitBoxCount( set ) - 1 do
                if math.random() > bleedChance then continue end

                local bone = self:GetHitBoxBone( hitbox, set )
                local pos = self:GetBonePosition( bone ) or self:WorldSpaceCenter()

                local Data = EffectData()
                Data:SetOrigin( pos )
                Data:SetColor( 0 )
                Data:SetScale( 1 )
                Data:SetRadius( 1 )
                Data:SetMagnitude( 1 )
                util.Effect( "BloodImpact", Data )

                for _ = 1, 2 do
                    util.Decal( "Blood", pos + VectorRand() * 25, pos + VectorRand() * 150 )

                end
            end
        end
    end )
end

local function MedCalRics( self ) -- medium caliber ricochet sound
    self:EmitSound( table.Random( self.Rics ), 75, math.random( 92, 100 ), 1, CHAN_AUTO )

end

local function MedDamage( self, Damage ) -- medium damage sound
    self:EmitSound( table.Random( self.Hits ), 85, math.random( 105, 110 ), 1, CHAN_AUTO )

    if Damage:IsBulletDamage() then
        self:EmitSound( table.Random( self.Rics ), 85, math.random( 75, 80 ), 1, CHAN_AUTO )

    end
end

function ENT:CatDamage() -- cataSTROPIC DAMAGE sound
    self:EmitSound( table.Random( self.Creaks ), 85, 150, 1, CHAN_AUTO )
    self:EmitSound( table.Random( self.Hits ), 85, 80, 1, CHAN_AUTO )

end

--[[------------------------------------
    END hardcoded bodygroup damage
    Below hooks into it, but it handles damage for everything
--]]------------------------------------

-- dmg with bodygroup data ( bullets )
local function OnDamaged( damaged, Hitgroup, Damage )
    -- we only handle bullet damage here, other damage is handled in OnTakeDamage
    if not Damage:IsBulletDamage() then return end

    -- only handle terminator damage
    if not damaged.isTerminatorHunterBased then return end

    -- simple support for enemies that are immune to damagetypes
    if ImmuneCheck( damaged, Damage ) then return true end

    -- main damage hook, can return true inside to block damage
    if damaged:PostTookDamage( Damage ) then return true end

    -- damage hook with hitgroup data
    if damaged:PostTookBulletDamage( Damage, Hitgroup ) then return true end

    -- ouch
    damaged:HandleFlinching( Damage, Hitgroup )

    -- metal skeleton damage resist and sounds
    if damaged.DoMetallicDamage then
        local ToBGs
        local BgDamage
        local DamageDealt = Damage:GetDamage()

        if Damage:IsDamageType( DMG_SNIPER ) then
            BgDamage = Damage:GetDamage()
            damaged:CatDamage()
            MedCalRics( damaged )

        elseif DamageDealt >= damaged.HighCal then -- strong weapon!
            BgDamage = Damage:GetDamage() * 1.5
            Damage:SetDamage( DamageDealt * 0.4 )
            MedDamage( damaged, Damage )
            MedCalRics( damaged )

        elseif DamageDealt > damaged.MedCal then -- weapon is crap
            BgDamage = Damage:GetDamage() / 2
            Damage:SetDamage( 1 )

            MedCalRics( damaged )

        else -- weapon is too weak to even do damage, or pierce the skin
            BgDamage = Damage:GetDamage() / 15
            Damage:SetDamage( 0 )

        end

        if BgDamage then
            -- do mdl check here, non-term model npcs still have an exoskeleton!
            -- if you really dont want stuff to make ricochet stuff, set DoMetallicDamage to nil
            if damaged:GetModel() ~= ARNOLD_MODEL then return end

            ToBGs = damaged.HitTranslate[Hitgroup] -- translate from hitgroup to bodygroups on that hitgroup
            if not ToBGs then return end

            BodyGroupDamage( damaged, ToBGs, BgDamage, Damage )

        end
    end

end

hook.Add( "ScaleNPCDamage", "term_straw_terminator_damage", function( ... ) OnDamaged( ... ) end )


-- dmg w/o bodygroup data
function ENT:OnTakeDamage( Damage )
    self.lastDamagedTime = CurTime()

    -- bullet damage is handled above since that hook has bodygroup data
    if Damage:IsBulletDamage() then return end

    -- simple support for enemies that are immune to damagetypes
    if ImmuneCheck( self, Damage ) then return true end

    -- main damage hook, can return true inside to block damage
    if self:PostTookDamage( Damage ) then return true end

    -- horrible evil immortal zombie torso bug
    if Damage:GetDamage() >= 1 and self:Health() <= 0 and ( not self.Term_DyingUntil or self.Term_DyingUntil < CurTime() ) then -- HACK!
        timer.Simple( 1, function()
            if not IsValid( self ) then return end
            if self.Term_DyingUntil and self.Term_DyingUntil > CurTime() then return end

            SafeRemoveEntity( self )

        end )
    end

    -- metal skeleton damage resist and sounds
    if self.DoMetallicDamage then
        local attacker = Damage:GetAttacker()
        local BgDamage
        local ToBGs
        local SilentBgDmg

        if IsValid( attacker ) then
            local class = attacker:GetClass()

            -- instakilling doors!
            -- kill their damage and try to get the hell out of their way
            if class == "func_door_rotating" or class == "func_door" then
                local newDmg = math.Clamp( Damage:GetDamage(), 0, 25 )
                Damage:SetDamage( newDmg )
                self:ReallyAnger( 10 )
                self.overrideMiniStuck = true

            end
        end

        if Damage:IsDamageType( DMG_BLAST ) then
            local DamageDamage = Damage:GetDamage()
            if DamageDamage > 60 then -- ignore minor explosions
                DamageDamage = DamageDamage * 0.9 -- minor resist
                if math.random( 0, 100 ) < 20 then -- chance to clamp explosive damage
                    Damage:SetDamage( math.Clamp( DamageDamage, 0, terminator_Extras.healthDefault / 1.9 ) )

                end

                BgDamage = 40 + DamageDamage * 0.5
                ToBGs = { 0, 1, 2, 3, 4, 5, 6 }
                table.remove( ToBGs, math.random( 0, table.Count( ToBGs ) ) )

                self:CatDamage()

            end
        elseif Damage:IsDamageType( DMG_ACID ) or Damage:IsDamageType( DMG_POISON ) then -- that has no effect on my skeleton!
            Damage:ScaleDamage( 0 )

            BgDamage = 40 -- but ow ouch my skin!
            ToBGs = { 0, 1, 2, 3, 4, 5, 6 }

        elseif Damage:IsDamageType( DMG_SHOCK ) then
            if self.ShockDamageImmune then -- glee!
                Damage:ScaleDamage( 0.01 )

            else
                Damage:ScaleDamage( 0.5 )

            end

            BgDamage = 140
            ToBGs = { 0, 1, 2, 3, 4, 5, 6 }

        elseif Damage:IsDamageType( DMG_DISSOLVE ) and Damage:GetDamage() >= 455 then --combine ball!
            Damage:SetDamage( terminator_Extras.healthDefault * 0.55 ) -- two shot kill

            BgDamage = 140 -- very effective!
            ToBGs = { 0, 1, 2, 3, 4, 5, 6 }

            table.remove( ToBGs, math.random( 0, table.Count( ToBGs ) ) )

            local potentialBall = Damage:GetInflictor()

            if string.find( potentialBall:GetClass(), "ball" ) then
                potentialBall:Fire( "Explode" )

            end

            self:CatDamage()
            self:EmitSound( "weapons/physcannon/energy_disintegrate4.wav", 90, math.random( 90, 100 ), 1, CHAN_AUTO )

        elseif isFireDamage( Damage ) then
            Damage:ScaleDamage( 0.05 ) -- dont ignore instakill damage, eg, lava

            BgDamage = 4
            ToBGs = { 0, 1, 2, 3, 4, 5, 6 }

            table.remove( ToBGs, math.random( 0, 6 ) )

        elseif Damage:IsDamageType( DMG_CLUB ) then -- likely another terminator punching us!
            local DamageDamage = Damage:GetDamage()
            Damage:ScaleDamage( 0.5 )

            BgDamage = DamageDamage / 2
            SilentBgDmg = DamageDamage < 40
            ToBGs = { 0, 1, 2, 3, 4, 5, 6 }

            table.remove( ToBGs, math.random( 0, 6 ) )
            table.remove( ToBGs, math.random( 0, 6 ) )

        -- sharp melee
        elseif Damage:IsDamageType( DMG_SLASH ) then
            local DamageDamage = Damage:GetDamage()

            BgDamage = DamageDamage / 1.5 -- takes chunks out of us
            SilentBgDmg = DamageDamage < 40
            Damage:ScaleDamage( 0.15 ) -- but our skeleton is tough!

            ToBGs = { 0, 1, 2, 3, 4, 5, 6 }
            table.remove( ToBGs, math.random( 0, 6 ) )
            table.remove( ToBGs, math.random( 0, 6 ) )

        elseif Damage:IsDamageType( DMG_CRUSH ) then
            ToBGs = { 0, 1, 2, 3, 4, 5, 6 }

            if Damage:GetDamage() < 100 then -- try harder!
                Damage:ScaleDamage( 0.15 )

                table.remove( ToBGs, math.random( 0, 6 ) )
                table.remove( ToBGs, math.random( 0, 6 ) )
                table.remove( ToBGs, math.random( 0, 6 ) )

            else -- tried too hard!
                Damage:ScaleDamage( 1.5 )

            end

            local DamageDamage = Damage:GetDamage()
            BgDamage = DamageDamage
            SilentBgDmg = DamageDamage < 40

        end
        if ToBGs and BgDamage and self:GetModel() == ARNOLD_MODEL then -- only this model has the correct bodygroups
            BodyGroupDamage( self, ToBGs, BgDamage, Damage, SilentBgDmg )

        end
    -- combine balls on non-metallic skeletons
    elseif Damage:IsDamageType( DMG_DISSOLVE ) then
        local potentialBall = Damage:GetInflictor()
        if string.find( potentialBall:GetClass(), "ball" ) then -- this is definitely a ball!
            -- remove balls if they deal than 1000 damage
            local ballHealth = potentialBall.term_Ballhealth or 1000
            local healthTaken = self:Health()
            ballHealth = ballHealth - healthTaken
            if ballHealth <= 1 then
                potentialBall:Fire( "Explode" )

            else
                util.ScreenShake( self:GetPos(), healthTaken * 0.25, 20, 0.25, 500 + healthTaken )
                potentialBall.term_Ballhealth = ballHealth

            end

            self:ReallyAnger( 60 )

            self:EmitSound( "weapons/physcannon/energy_disintegrate4.wav", 90, math.random( 90, 100 ), 1, CHAN_AUTO )

        end
    end

    -- ouch
    self:HandleFlinching( Damage, 0 )

end

--[[------------------------------------
    Name: NEXTBOT:PostTookBulletDamage
    Desc: Called after taking bullet damage, provides hitgroup data.
    Arg1: DamageInfo | _dmg | Damage info.
    Arg2: number | _hitGroup | Hitgroup of the damage.
    Ret1: any | blockDamage | If this isn't nil, damage is blocked.
--]]------------------------------------
function ENT:PostTookBulletDamage( _dmg, _hitGroup )
end

--[[------------------------------------
    Name: NEXTBOT:PostTookDamage
    Desc: Called after taking ANY damage, provides damage info.
    Arg1: DamageInfo | _dmg | Damage info.
    Ret1: any | blockDamage | If this isn't nil, damage is blocked.
--]]------------------------------------
local MEMORY_VOLATILE = 8
local MEMORY_DAMAGING = 64
function ENT:PostTookDamage( dmg )
    local myTbl = entMeta.GetTable( self )

    local attacker = dmg:GetAttacker()
    local validAttacker = IsValid( attacker )
    if validAttacker then
        -- they attacked us so they're an enemy we should engage!
        attacker.term_NoHealthChangeCount = -1000

    end

    -- muls damage RECIEVED from friendly ents
    -- not charge crushes, a big ally trampling us is the point
    -- nor attackers flagged term_BypassFriendlyFire, eg a bomb going off in the horde
    local friendlyFireMul = myTbl.FriendlyFireMul
    local bypass = myTbl.term_TakingChargeCrush or ( validAttacker and attacker.term_BypassFriendlyFire )
    if friendlyFireMul and friendlyFireMul ~= 1 and not bypass then
        local attackerDisp = myTbl.TERM_GetRelationship( self, myTbl, attacker )
        if attackerDisp == D_LI then -- buddies with attacker, scale the damage down
            dmg:ScaleDamage( friendlyFireMul )

        end
        if dmg:GetDamage() <= 0 then
            return true -- no damage, no need to do anything else

        end
    end

    local blockDamage
    ProtectedCall( function()
        blockDamage = myTbl.RunTask( self, "OnDamaged", dmg )

    end )
    if blockDamage then return true end

    local avoidance = myTbl.HeatAvoidance
    local maxHealth = entMeta.GetMaxHealth( self )
    if avoidance and ( avoidance.term_hurt or 0 ) > 0 and maxHealth > 0 then -- only remember it if our side cares
        term_Heat.AddToArea( "term_hurt", myTbl.isTerminatorHunterChummy, myTbl.GetCurrentNavArea( self, myTbl ), dmg:GetDamage() / maxHealth )

    end

    local cur = CurTime()
    local nextNoticeDamage = myTbl.term_NextNoticeDamage or 0
    if nextNoticeDamage > cur then return end

    local damage = dmg:GetDamage()

    local add = math.Clamp( damage, 0, 250 ) / 250
    myTbl.term_NextNoticeDamage = cur + add

    local parent = validAttacker and attacker:GetParent() or nil

     -- on fire damage is from fire parented to us, ignore that for feuding and looking at damage
    if validAttacker and attacker ~= self and not ( IsValid( parent ) and parent == self ) then
        myTbl.MakeFeud( self, attacker )

        local dmgSourcePos = myTbl.getBestPos( self, attacker )

        local toAttackerDisp, toAttackerPri = myTbl.TERM_GetRelationship( self, myTbl, attacker )
        if toAttackerDisp == D_LI then return end -- dont look at friends

        local currEnemy = myTbl.GetEnemy( self )
        local currEnemyPri = 0
        if IsValid( currEnemy ) then
            local _
            _, currEnemyPri = myTbl.TERM_GetRelationship( self, myTbl, currEnemy )

        end
        -- look at attacker if they are more important than current enemy
        local updateEnemy = self:GetRangeTo( attacker ) < myTbl.CloseEnemyDistance
        updateEnemy = updateEnemy or ( dmg:IsBulletDamage() and toAttackerPri > currEnemyPri + 1 and terminator_Extras.PosCanSee( myTbl.GetShootPos( self ), dmgSourcePos ) and dmgSourcePos:Distance( attacker:GetPos() ) < 350 )
        if updateEnemy then
            myTbl.UpdateEnemyMemory( self, attacker, attacker:GetPos() )

        end

        local time = math.Clamp( damage / 50, math.Rand( 0.5, 1.5 ), 3 )
        if myTbl.IsAngry( self ) then -- blinded by rage
            time = time * 0.5

        end
        if myTbl.AimSpeed < 200 then -- look longer if we aim slow
            time = time + ( 200 - myTbl.AimSpeed ) / 100

        end

        if attacker ~= currEnemy then -- look at it
            myTbl.TookDamagePos = dmgSourcePos
            timer.Simple( time, function()
                if not IsValid( self ) then return end
                if myTbl.TookDamagePos ~= dmgSourcePos then return end
                myTbl.TookDamagePos = nil

            end )
        end
    end


    if dmg:GetDamage() <= 75 then return end

    local cheap = self.IsStupid or self.IsFodder -- durr

    -- make groups of bots react to 1 getting damaged
    local nextGroupAnger = self.term_NextDamagedGroupAnger or 0
    if validAttacker and attacker == self:GetEnemy() and nextGroupAnger < cur then
        self.term_NextDamagedGroupAnger = cur + 5

        self:Anger( math.random( 5, 10 ) )

        for _, ally in ipairs( self:GetNearbyAllies() ) do
            if not IsValid( ally ) then continue end -- GetNearbyAllies is cached
            if ally:GetEnemy() ~= attacker then continue end

            local delay = math.Rand( 0.5, 1.5 )
            if cheap then
                delay = delay * math.Rand( 1, 3 )

            end

            timer.Simple( delay, function()
                if not IsValid( ally ) then return end
                if not ally.Anger then return end
                ally.term_NextDamagedGroupAnger = CurTime() + delay
                ally:Anger( math.random( 5, 10 ) )

            end )
        end
    end

    local inflictor = dmg:GetInflictor()
    local trueDamager = IsValid( inflictor ) and not IsValid( inflictor:GetOwner() ) and not inflictor:IsPlayer() and not inflictor:IsNPC() and IsValid( inflictor:GetPhysicsObject() )
    if trueDamager then
        if dmg:IsExplosionDamage() then
            self:memorizeEntAs( inflictor, MEMORY_VOLATILE )

        else
            self:memorizeEntAs( inflictor, MEMORY_DAMAGING )

        end
    end

    self:MarkHazardousAreas( dmg:GetDamage() )

end

-- dont walk around here ever again!
function ENT:MarkHazardousAreas( radius )
    if self.IsStupid or self.IsFodder then return end -- durr

    radius = math.min( radius, 250 ) -- no huge radius pls

    local areas = navmesh.Find( self:GetPos(), radius, self.JumpHeight, self.JumpHeight )
    local hazardousAreas = self.hazardousAreas
    for _, area in ipairs( areas ) do
        hazardousAreas[area] = ( hazardousAreas[area] or 0 ) + 1

    end
end

-- flinching
local flinchesForGroups = {
    [HITGROUP_GENERIC] = ACT_FLINCH_PHYSICS,
    [HITGROUP_HEAD] = ACT_FLINCH_HEAD,
    [HITGROUP_CHEST] = ACT_FLINCH_CHEST,
    [HITGROUP_STOMACH] = ACT_FLINCH_STOMACH,
    [HITGROUP_LEFTARM] = ACT_FLINCH_LEFTARM,
    [HITGROUP_RIGHTARM] = ACT_FLINCH_RIGHTARM,
    [HITGROUP_LEFTLEG] = ACT_MP_GESTURE_FLINCH_LEFTLEG,
    [HITGROUP_RIGHTLEG] = ACT_MP_GESTURE_FLINCH_RIGHTLEG,
}

local invalidFlinches = {}

hook.Add( "terminator_nextbot_noterms_exist", "reset_invalid_flinches", function()
    invalidFlinches = {}

end )

-- it's very subtle, but yes this works ( on most models... )
function ENT:HandleFlinching( dmg, hitGroup )
    local nextFlinch = self.term_NexFlinch or 0
    if nextFlinch > CurTime() then return end

    local gesture = nil

    local ourModel = self:GetModel()

    if hitGroup then
        local ourInvalids = invalidFlinches[ourModel]
        if ourInvalids and ourInvalids[hitGroup] then
            if hitGroup == HITGROUP_GENERIC then return end -- :(
            hitGroup = HITGROUP_GENERIC

        end
        gesture = flinchesForGroups[hitGroup]

    end

    if not gesture then return end
    if istable( gesture ) then
        gesture = gesture[math.random( 1, #gesture )]

    end

    local damageDealt = dmg:GetDamage()
    local maxDamageWeight = math.min( self:GetMaxHealth() * .25, 50 ) -- weight of anim
    local weight = damageDealt / maxDamageWeight

    if weight < 0.05 then return end
    weight = math.Clamp( weight, 0, 0.95 )

    local playRate = 2 - ( weight * 1.15 )

    if weight > 0.75 and self:GetCurrentSpeed() > ( self.RunSpeed * 0.75 ) then
        local old = self.overrideCrouch or 0
        local added = math.max( old + weight * 0.25, CurTime() + weight * 0.5 )
        if self:IsReallyAngry() then
            added = added - 1

        end
        self.overrideCrouch = added

    end

    local layer = self:AddGesture( gesture )

    if layer == -1 then -- invalid :(
        local ourInvalids = invalidFlinches[ourModel]
        if not ourInvalids then
            ourInvalids = {}
            invalidFlinches[ourModel] = ourInvalids

        end
        ourInvalids[hitGroup] = true
        return

    end

    self:SetLayerPlaybackRate( layer, playRate )
    self:SetLayerWeight( layer, weight )

    self.term_NexFlinch = CurTime() + weight / 2

end

function ENT:HandleWeaponOnDeath( wep, dissolving ) -- drop our weapons!
    if dissolving then
        self:DissolveEntity( wep )
        timer.Simple( 0, function()
            if not IsValid( self ) then return end
            if not IsValid( wep ) then return end
            wep = self:DropWeapon( true, wep )

        end )
    else
        if self:CanDropWeaponOnDie( wep ) then
            timer.Simple( 0, function()
                if not IsValid( self ) then return end
                if not IsValid( wep ) then return end
                self:DropWeapon( true, wep )
                hook.Run( "TerminatorDropWeaponOnDeath", self, wep )

            end )

        else
            wep:Remove()

        end
    end
end

function ENT:AdditionalOnKilled( _dmg ) -- stub! for your convenience
end

function ENT:HandleDeathAnim( _dmg ) -- stub!
end


--[[------------------------------------
	NEXTBOT:OnKilled
	Initialize death ragdoll and call hooks
--]]------------------------------------
function ENT:OnKilled( dmg )
    if self.term_Dead then ErrorNoHaltWithStack( "tried to die twice" ) return end
    self.term_Dead = true

    local avoidance = self.HeatAvoidance
    if avoidance and ( avoidance.term_deaths or 0 ) > 0 then
        term_Heat.AddAround( "term_deaths", self.isTerminatorHunterChummy, self:GetPos(), 100, 1 )

    end

    local attacker = dmg:GetAttacker()
    local inflictor = dmg:GetInflictor()
    local damage = dmg:GetDamage()
    local damageType = dmg:GetDamageType()
    local damagePos = dmg:GetDamagePosition()
    local damageForce = dmg:GetDamageForce()

    self:AdditionalOnKilled( dmg )
    local deathAniming

    local extraDeathAnim = self:RunTask( "GetDeathAnim", dmg )

    if self.Term_DeathAnim or extraDeathAnim then
        local deathAnimDat = self.Term_DeathAnim or extraDeathAnim
        local deathAct = deathAnimDat.act
        if deathAct and not ( isnumber( deathAct ) and deathAct <= 0 ) then
            deathAniming = true
            damageForce = Vector( 1, 1, 1 ) -- don't make ragdoll go crazy, the force happened a while ago

            -- an act can map to several sequences of different lengths, pick one so the timer and the anim agree
            if isnumber( deathAct ) then
                local seq = self:SelectWeightedSequence( deathAct )
                if seq >= 0 then
                    deathAct = self:GetSequenceName( seq )

                end
            end

            local rate = deathAnimDat.rate or 1
            local duration = self:GetGestureDuration( deathAct, rate )
            duration = duration * 0.9 -- kill the bot a bit before the sequence ends, blending always gets them otherwise
            self.Term_DyingUntil = CurTime() + duration -- before OnStartDying, so it can see how long it's got

            local startFunc = deathAnimDat.startFunc
            if startFunc then
                startFunc( self )

            end

            self:RunTask( "OnStartDying", dmg )

            self:StopMoving()
            -- no blend out by default, a fading death anim shows the bot's normal anims before it ragdolls
            local blendData = {
                blendIn = deathAnimDat.blendIn or 0.2,
                blendOut = deathAnimDat.blendOut or 0,
            }
            self:DoGesture( deathAct, rate, true, blendData )
            timer.Simple( duration, function()
                if not IsValid( self ) then return end

                local finishFunc = deathAnimDat.finishFunc
                if finishFunc then
                    finishFunc( self )

                end

                -- doesn't pass dmg object because there's just 1 global damage object, it'll be some other damage event by the time we call this
                self:FinishDying( attacker, inflictor, nil, damage, damageType, damagePos, damageForce )

            end )
        end
    end

    if deathAniming then return end

    self:FinishDying( attacker, inflictor, dmg, damage, damageType, damagePos, damageForce )

end

function ENT:FinishDying( attacker, inflictor, dmg, damage, damageType, damagePos, damageForce )

    if not IsValid( attacker ) then
        attacker = game.GetWorld()

    end
    if not IsValid( inflictor ) then
        inflictor = game.GetWorld()

    end

    local dissolving = bit.band( damageType, DMG_DISSOLVE ) ~= 0

    timer.Simple( 10, function() -- HACK
        if not IsValid( self ) then return end
        if not self.term_Dead then return end

        if self:Health() > 0 then return end
        SafeRemoveEntity( self )

    end )

    local wep = self:GetActiveWeapon()
    local weps = { wep }

    local _, holsteredWeaps = self:GetHolsteredWeapons()
    terminator_Extras.tableAdd( weps, holsteredWeaps )
    for _, currWep in pairs( weps ) do
        if not IsValid( currWep ) then continue end
        self:HandleWeaponOnDeath( currWep, dissolving )

    end

    if self.term_IdleLoopingSound then
        self.term_IdleLoopingSound:Stop()
        self.term_IdleLoopingSound = nil

    end

    local ragdoll

    if dmg then
        local preventRagdoll, blockRemove = self:RunTask( "PreventBecomeRagdollOnKilled", dmg )

        if not preventRagdoll then
            if dissolving then
                self:DissolveEntity()
                self:EmitSound( "weapons/physcannon/energy_disintegrate4.wav", 90, math.random( 90, 100 ), 1, CHAN_AUTO )
                hook.Run( "OnTerminatorKilledDissolve", self, dmg )

            else
                hook.Run( "OnTerminatorKilledRagdoll", self, dmg )

            end

            ragdoll = self:BecomeRagdoll( dmg )

        elseif not blockRemove then
            SafeRemoveEntityDelayed( self, 5 )

        end
    else
        inflictor = IsValid( inflictor ) and inflictor or attacker

        dmg = DamageInfo() -- scripted death, the dmg object is definitely a new damageevent by now
        dmg:SetAttacker( attacker )
        dmg:SetInflictor( inflictor )
        dmg:SetDamage( damage )
        dmg:SetDamageType( damageType )
        dmg:SetDamagePosition( damagePos )
        dmg:SetDamageForce( damageForce )

        local preventRagdoll, blockRemove = self:RunTask( "PreventBecomeRagdollOnKilled", dmg )
        if not preventRagdoll then
            ragdoll = self:BecomeRagdoll( dmg )

        elseif not blockRemove then
            SafeRemoveEntityDelayed( self, 5 )

        end

        hook.Run( "OnTerminatorKilledScripted", self, dmg )

    end

    if IsValid( ragdoll ) and self.AdditionalRagdollDeathEffects then
        self:AdditionalRagdollDeathEffects( ragdoll )

    end

    for _, child in ipairs( self:GetChildren() ) do
        if not IsValid( child ) then continue end

        local parent = child:GetParent()
        if not IsValid( parent ) or parent ~= self then continue end
        if child:IsWeapon() then continue end

        -- annoying bug
        child:SetNoDraw( true )

    end
    self:SetNoDraw( true )

    -- do these last just in case something below here errors
    hook.Run( "OnNPCKilled", self, attacker, inflictor )
    self:RunTask( "OnKilled", attacker, inflictor, ragdoll )
    self:RunTask( "OnKilledDmg", dmg )

end


function ENT:InitializeHealthRegen()
    if not isnumber( self.HealthRegen ) then return end -- what is this? a non-number in my number machine???
    local currRegenInterval = isnumber( self.HealthRegenInterval ) and self.HealthRegenInterval or 1 -- default to 1s interval
    self.HealthRegenInterval = currRegenInterval

    local timerName = "term_healthregen_" .. self:GetCreationID()
    timer.Create( timerName, currRegenInterval, 0, function()
        if not IsValid( self ) then timer.Remove( timerName ) return end

        local myTbl = entMeta.GetTable( self )

        local regenAmnt = myTbl.HealthRegen
        if regenAmnt and regenAmnt == 0 then return end

        local regenInterval = myTbl.HealthRegenInterval
        if regenInterval and regenInterval ~= currRegenInterval then
            timer.Adjust( timerName, regenInterval )
            currRegenInterval = regenInterval

        end

        local oldHealth = self:Health()
        if oldHealth <= 0 then return end -- dont cause resurrect issues

        if self:RunTask( "BlockHealthRegen", regenAmnt ) then return end

        if regenAmnt < 0 then -- negative, waste away
            self:TakeDamage( -regenAmnt, self, self )

        else -- positive, heal
            local newHealth = math.Clamp( oldHealth + regenAmnt, 0, self:GetMaxHealth() )
            self:SetHealth( newHealth )

        end
    end )
end


function ENT:OnFirstRelationWithPlayer( ply ) -- for boss npcs, etc
    local extraHpPerPly = self.ExtraSpawnHealthPerPlayer
    if not extraHpPerPly then return end
    if ply:IsFlagSet( FL_NOTARGET ) then return end -- small bug here, since this is only ever ran inside GetDesiredEnemyRelationship, can miss players

    local plysDone = self.ExtraSpawnHealthPlayersDone or 0
    self.ExtraSpawnHealthPlayersDone = plysDone + 1
    if plysDone <= 0 then return end -- ignore first ply

    local oldMaxHealth = self:GetMaxHealth()
    local wasMaxHealth = self:Health() == oldMaxHealth

    self.SpawnHealth = self.SpawnHealth + extraHpPerPly

    self:SetMaxHealth( self.SpawnHealth )
    if wasMaxHealth then
        self:SetHealth( self.SpawnHealth )

    end
end


local lungSize = 15

function ENT:InitializeDrowning( myTbl )
    local breathesAir = myTbl.BreathesAir
    local breathesWater = myTbl.BreathesWater

    if not ( breathesAir or breathesWater ) then return end
    if breathesAir and breathesWater then return end -- can breath in both air and water, won't drown

    myTbl.term_BreathCount = lungSize
    myTbl.term_NextDrownThink = CurTime() + 1

    function self:DrowningThink( myTbl2 )
        if myTbl2.term_NextDrownThink > CurTime() then return end
        myTbl2.term_NextDrownThink = CurTime() + 1

        local underwater = self:WaterLevel() >= 3
        local breathing
        if breathesAir then
            breathing = not underwater

        elseif breathesWater then
            breathing = underwater

        end
        local old = myTbl2.term_BreathCount
        if breathing then
            myTbl2.term_BreathCount = math.min( old + 10, lungSize )

        elseif old < 0 then
            local world = game.GetWorld()
            local dmg = DamageInfo()
            dmg:SetDamage( math.min( self:GetMaxHealth() * 0.15, 100 ) )
            dmg:SetAttacker( world )
            dmg:SetInflictor( world )
            dmg:SetDamagePosition( self:GetPos() )
            dmg:SetDamageType( DMG_DROWN )
            self:TakeDamageInfo( dmg )

            self:Term_SpeakSoundNow( "player/pl_drown" .. math.random( 2, 3 ) .. ".wav" )

            self.NextRegenHeal = CurTime() + 5
            self:RunTask( "OnDrown" )
            self:ReallyAnger( 30 )
            self:StartSwimming()

        else
            myTbl2.term_BreathCount = old + -1

        end
    end
end


function ENT:resetLostHealth()
    self.VisibilityStartingHealth = nil

end

function ENT:getLostHealth()
    if not self.VisibilityStartingHealth then return 0 end
    return math.abs( self:Health() - self.VisibilityStartingHealth )

end


--[[
-- stub, make sure you add this shared, this is called for client ragdolls too
function ENT:AdditionalRagdollDeathEffects( ragdoll )
end
--]]