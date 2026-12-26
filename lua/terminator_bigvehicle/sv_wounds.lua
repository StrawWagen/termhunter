terminator_Extras = terminator_Extras or {}

-- how a big vehicle takes damage
-- a cap on each hit, or a fixed amount a blast, a short cooldown after one lands, and a floor its health can't go under for a while
-- so a team with heavy explosives can't burst one down, it always lives a few minutes once the fight starts
-- each vehicle passes its own damage config, built on wounds.Cfg
--
-- start at wounds.DamageToTake, the rest is what it's built from
local wounds = terminator_Extras.bigVehicleWounds or {}
terminator_Extras.bigVehicleWounds = wounds

--[[---
    wounds.HealthSegment
    @desc Which third of its health it's in, most of the guns' tuning is indexed by this.
    @param ent Entity
    @return number, 1 nearly dead, 3 at full health
---]]
function wounds.HealthSegment( ent )
    return math.Clamp( math.ceil( ent:Health() / ent:GetMaxHealth() * 3 ), 1, 3 )

end

--[[---
    wounds.SegmentDropped
    @desc Whether it's dropped into a lower third of its health since it last noted one, see wounds.NoteSegment.
    @param ent Entity
    @param state table, reads lastSegment
    @return bool
---]]
function wounds.SegmentDropped( ent, state )
    return wounds.HealthSegment( ent ) < state.lastSegment

end

--[[---
    wounds.NoteSegment
    @desc It's acted on the third of its health it's in now, SegmentDropped is false until it loses another.
    @param ent Entity
    @param state table, writes lastSegment
---]]
function wounds.NoteSegment( ent, state )
    state.lastSegment = wounds.HealthSegment( ent )

end

-- what every vehicle's damage config falls back to
local damageDefaults = {
    -- every blast that hurts it takes exactly this, whatever its damage, nil takes its damage under maxPerHit
    -- a rocket's damage falls off with distance, so a fixed amount keeps how many it takes what you set
    perBlast = nil,
    -- from its first hit, a floor its health can't go under, sliding from this fraction of max health to nothing over minLife
    -- so it always lives at least minLife seconds once the fight starts
    startFloor = 0.5,
    minLife = 60 * 3,
    -- this far above the floor, as a fraction of the floor, damage starts tapering off, so it slows down before it hits it
    taperOfFloor = 0.4,
}

--[[---
    wounds.Cfg
    @desc A vehicle's damage config, it only sets what differs from the defaults above.
    @param cfg table, maxPerHit and hitCooldown, required, and any default it overrides, 0 turns off the floor and the cooldown
    @return table, cfg
---]]
function wounds.Cfg( cfg )
    return setmetatable( cfg, { __index = damageDefaults } )

end

-- before its first hit, the floor's where it starts
local function healthFloor( ent, state, damageCfg )
    local sinceFirstHit = state.firstHurtTime and CurTime() - state.firstHurtTime or 0
    local fraction = damageCfg.startFloor * math.max( 1 - sinceFirstHit / damageCfg.minLife, 0 )
    return ent:GetMaxHealth() * fraction

end

--[[---
    wounds.FloorTapered
    @desc How much of damage it takes, past the health floor, it tapers off as it nears it, and never goes under.
    @param ent Entity
    @param state table, reads firstHurtTime, see wounds.NoteHurt
    @param damage number
    @param damageCfg table, startFloor, minLife, taperOfFloor
    @return number
---]]
function wounds.FloorTapered( ent, state, damage, damageCfg )
    local floor = healthFloor( ent, state, damageCfg )
    if floor <= 0 then return damage end

    -- the taper shrinks with the floor, so there's none left once minLife's up
    local aboveFloor = ent:Health() - floor
    local taperMul = math.Clamp( aboveFloor / ( floor * damageCfg.taperOfFloor ), 0, 1 )
    return math.max( math.min( damage * taperMul, aboveFloor ), 0 )

end

--[[---
    wounds.DamageToTake
    @desc How much of a hit it really takes, 0 inside the cooldown after the last one, capped, or perBlast's, and past the floor.
    @param ent Entity
    @param state table, reads nextHurtable and firstHurtTime, see wounds.NoteHurt
    @param rawDamage number
    @param damageCfg table, maxPerHit and perBlast, plus wounds.FloorTapered's
    @param blast bool or nil, a blast that hurts it, perBlast's if it has one
    @return number
---]]
function wounds.DamageToTake( ent, state, rawDamage, damageCfg, blast )
    if CurTime() < state.nextHurtable then return 0 end
    local damage = blast and damageCfg.perBlast or math.min( rawDamage, damageCfg.maxPerHit )
    return wounds.FloorTapered( ent, state, damage, damageCfg )

end

--[[---
    wounds.HardestHit
    @desc The most one hit can take, before the floor, perBlast or maxPerHit, whichever's more.
    @param damageCfg table
    @return number
---]]
function wounds.HardestHit( damageCfg )
    return math.max( damageCfg.perBlast or 0, damageCfg.maxPerHit )

end

--[[---
    wounds.NoteHurt
    @desc A hit landed, starts the floor sliding on its first, and the cooldown before the next.
    @param state table, writes firstHurtTime and nextHurtable
    @param damageCfg table, hitCooldown
---]]
function wounds.NoteHurt( state, damageCfg )
    local cur = CurTime()
    state.firstHurtTime = state.firstHurtTime or cur
    state.nextHurtable = cur + damageCfg.hitCooldown

end
