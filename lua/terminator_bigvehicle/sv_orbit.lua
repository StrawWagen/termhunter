terminator_Extras = terminator_Extras or {}

-- circling someone, flown or walked
-- it never aims at the circle, it aims a carrot ahead of itself, at an angle off the line to the center
-- 90 is tangent, under 90 spirals in, so the ring holds by alternating spiral in and tangent drift out
-- losing sight of the center that way, it turns back the way it came, the radius pulls in where it keeps losing them
--
-- each vehicle describes itself with an orbit table, see orbit.NextHeading
-- a fresh heading every so often, orbit.Angle, then orbit.NextHeading, then orbit.AdaptRadius
local orbit = terminator_Extras.bigVehicleOrbit or {}
terminator_Extras.bigVehicleOrbit = orbit

--[[---
    orbit.FlatDirTo
    @desc The flat direction from one spot to another, normalized.
    @param from Vector
    @param to Vector
    @return Vector, a new one
---]]
function orbit.FlatDirTo( from, to )
    local dir = to - from
    dir.z = 0
    dir:Normalize()
    return dir

end

--[[---
    orbit.Angle
    @desc Degrees off the line to the center, steers it back toward the radius.
    @param distToCenter number
    @param radius number
    @param cfg table, baseAngle, angleCorrection and sweetBand
    @return number
---]]
function orbit.Angle( distToCenter, radius, cfg )
    if math.abs( distToCenter - radius ) <= cfg.sweetBand then return cfg.baseAngle end
    if distToCenter > radius then return cfg.baseAngle - cfg.angleCorrection end
    return cfg.baseAngle + cfg.angleCorrection

end

local function rotatedOffCenter( toCenterFlat, angle, orbitDir )
    local rotated = Vector( toCenterFlat )
    rotated:Rotate( Angle( 0, angle * orbitDir, 0 ) )
    return rotated

end

local function blendMomentum( dir, momentum, cfg )
    local blended = momentum * cfg.momentum + dir * ( 1 - cfg.momentum )
    blended:Normalize()
    return blended

end

--[[---
    orbit.NextHeading
    @desc The next heading, angle degrees off the line to the center.
        Flips the way round when the heading isn't clear, or would lose sight of the center.
    @param body table, the vehicle's
        cfg, table, momentum, carrotDist and sightCheckDist
        MomentumDir, function( ent ), where it's already going, normalized
        Clear, function( ent, myPos, carrot ), whether it could go that way
        debugging, ConVar, draws the heading
        debugSeconds, number, how long it's drawn for
    @param ent Entity
    @param state table, reads and flips orbitDir, 1 or -1
    @param center Vector
    @param angle number, see orbit.Angle
    @param canSeeCenter bool, losing sight of it only matters while it has it
    @return Vector, the heading
    @return string, "clear", "obscured" or "blocked", see orbit.AdaptRadius
---]]
function orbit.NextHeading( body, ent, state, center, angle, canSeeCenter )
    local cfg = body.cfg
    local myPos = ent:GetPos()
    local toCenterFlat = orbit.FlatDirTo( myPos, center )
    local momentum = body.MomentumDir( ent )

    local rotated = rotatedOffCenter( toCenterFlat, angle, state.orbitDir )
    local heading = blendMomentum( rotated, momentum, cfg )

    local clear = body.Clear( ent, myPos, myPos + heading * cfg.carrotDist )
    local unObscured = terminator_Extras.PosCanSee( center, myPos + heading * cfg.sightCheckDist, MASK_SOLID_BRUSHONLY )

    local outcome
    if clear and ( unObscured or not canSeeCenter ) then
        outcome = "clear"

    elseif clear then
        -- back the way it came, to where it could see
        state.orbitDir = -state.orbitDir
        heading = blendMomentum( -rotated, momentum, cfg )
        outcome = "obscured"

    else
        -- round the other way
        state.orbitDir = -state.orbitDir
        heading = blendMomentum( rotatedOffCenter( toCenterFlat, angle, state.orbitDir ), momentum, cfg )
        outcome = "blocked"

    end

    if body.debugging:GetBool() then
        local carrot = myPos + heading * cfg.carrotDist
        debugoverlay.Line( myPos, carrot, body.debugSeconds, Color( 255, 150, 0 ), true )
        debugoverlay.Text( carrot, outcome, body.debugSeconds )

    end

    return heading, outcome

end

--[[---
    orbit.AdaptRadius
    @desc The radius pulls in where it keeps losing sight or being blocked, and grows back out in the open.
        Only call it while it's fighting, searching never sees them, so it'd shrink to nothing.
    @param state table, reads and writes radiusMul, start it at 1
    @param outcome string, from orbit.NextHeading
    @param canSeeCenter bool
    @param cfg table, radiusShrinkObscured, radiusShrinkBlocked, radiusRecover and radiusMinMul
---]]
function orbit.AdaptRadius( state, outcome, canSeeCenter, cfg )
    local mul = state.radiusMul
    if outcome == "obscured" then
        mul = mul * cfg.radiusShrinkObscured

    elseif outcome == "blocked" then
        mul = mul * cfg.radiusShrinkBlocked

    elseif canSeeCenter then
        mul = mul * cfg.radiusRecover

    end
    state.radiusMul = math.Clamp( mul, cfg.radiusMinMul, 1 )

end
