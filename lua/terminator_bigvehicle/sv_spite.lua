terminator_Extras = terminator_Extras or {}

-- spite, and the rage it boils over into
-- banked spite, and who it's owed by, lets a big vehicle hit back at whoever's hurt it most, whoever it's fighting
-- every hit banks spite, only fighting back spends it, so a crowd that keeps shooting keeps it furious
--
-- each vehicle describes itself with a rage table, see spite.ManageRage
local spite = terminator_Extras.bigVehicleSpite or {}
terminator_Extras.bigVehicleSpite = spite

-- what every vehicle's spite config falls back to
local spiteDefaults = {
    rageBelowHealth = 0.5, -- under this fraction of its health, with rageAt banked, it rages
    rageUnseenWeight = 0.2, -- a grudge against someone it can't see counts this much
}

--[[---
    spite.Cfg
    @desc A vehicle's spite config, it only sets what differs from the defaults above.
    @param cfg table, rageAt, rageUntil and rageRerollEvery, required, its own fields, and any default it overrides
    @return table, cfg
---]]
function spite.Cfg( cfg )
    return setmetatable( cfg, { __index = spiteDefaults } )

end

--[[---
    spite.Setup
    @desc Its spite and grudges, on state, only adds what's missing, so it's safe to run again on autorefresh.
    @param state table
---]]
function spite.Setup( state )
    local fresh = {
        spite = 0,
        grudges = {}, -- [who] = damage they've dealt it, or tried to
        raging = false,
        nextRageReroll = 0,
    }
    for key, value in pairs( fresh ) do
        if state[key] == nil then state[key] = value end

    end
end

--[[---
    spite.Gain
    @desc A hit banks spite, taken or not, players always earn a grudge.
    @param state table
    @param rawDamage number
    @param attacker Entity or nil
    @param grudge bool or nil, true and an npc earns one too
---]]
function spite.Gain( state, rawDamage, attacker, grudge )
    state.spite = state.spite + rawDamage
    if not IsValid( attacker ) then return end
    if not grudge and not attacker:IsPlayer() then return end

    state.grudges[attacker] = ( state.grudges[attacker] or 0 ) + rawDamage

end

--[[---
    spite.Spend
    @desc Fighting back spends spite.
    @param state table
    @param amount number
---]]
function spite.Spend( state, amount )
    state.spite = math.max( state.spite - amount, 0 )

end

-- whether ent can rage at who
local function canRageAt( ent, who )
    if not IsValid( who ) or who:Health() <= 0 then return false end
    if not who:IsPlayer() then return true end
    if not who:Alive() then return false end
    return not ent:IgnoringPlayers()

end

-- weighted by grudge, someone it can see weighs far more
local function pickGrudge( ent, state, rage )
    local eyePos = rage.EyePos( ent )
    local candidates = {}
    local totalWeight = 0

    for who, grudge in pairs( state.grudges ) do
        if not IsValid( who ) then
            state.grudges[who] = nil -- they left
            continue

        end
        if not canRageAt( ent, who ) then continue end

        local weight = grudge
        if not terminator_Extras.PosCanSee( eyePos, who:WorldSpaceCenter(), MASK_SOLID_BRUSHONLY ) then
            weight = weight * rage.cfg.rageUnseenWeight

        end
        totalWeight = totalWeight + weight
        candidates[#candidates + 1] = {
            who = who,
            weight = weight,
        }

    end

    if totalWeight <= 0 then return end

    local roll = math.Rand( 0, totalWeight )
    for _, candidate in ipairs( candidates ) do
        roll = roll - candidate.weight
        if roll <= 0 then return candidate.who end

    end
    return candidates[#candidates].who

end

--[[---
    spite.ManageRage
    @desc Who it's raging at right now, nil while it's calm, or has nobody left to rage at.
        Hurt enough, with enough spite banked, it rages, until it's spent it down, or everyone it'd rage at is dead or gone.
    @param ent Entity
    @param state table, see spite.Setup
    @param rage table, the vehicle's
        cfg, table, from spite.Cfg
        EyePos, function( ent ), where it sees grudges from
        Committed, function( state ), a target it's committed to, nil if none, switching would call it off
    @return Entity or nil
---]]
function spite.ManageRage( ent, state, rage )
    local cfg = rage.cfg
    if state.raging then
        if state.spite < cfg.rageUntil then state.raging = false end

    elseif state.spite >= cfg.rageAt and ent:Health() < ent:GetMaxHealth() * cfg.rageBelowHealth then
        state.raging = true

    end

    if not state.raging then
        state.rageTarget = nil
        return

    end

    local committed = rage.Committed( state )
    if canRageAt( ent, committed ) then
        state.rageTarget = committed
        return committed

    end

    local cur = CurTime()
    if not canRageAt( ent, state.rageTarget ) or cur >= state.nextRageReroll then
        state.rageTarget = pickGrudge( ent, state, rage )
        state.nextRageReroll = cur + cfg.rageRerollEvery
        -- nobody left to spend it on, it keeps the spite, with rageAt still banked it rages again once one of them's back
        if not state.rageTarget then state.raging = false end

    end
    return state.rageTarget

end
