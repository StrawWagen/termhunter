terminator_Extras = terminator_Extras or {}

-- what a big vehicle remembers of who it's fighting
-- each keeps one sighting, { target, pos, time, ... }, on its state, the last time it saw whoever it was fighting
local sightings = terminator_Extras.bigVehicleSightings or {}
terminator_Extras.bigVehicleSightings = sightings

--[[---
    sightings.Last
    @desc The last time it saw target, state.sighting.
        nil if it never has, or it's seen someone else since, so nothing shoots at the wrong person's spot.
    @param state table
    @param target Entity
    @return table or nil
---]]
function sightings.Last( state, target )
    local sighting = state.sighting
    if not sighting or sighting.target ~= target then return end
    return sighting

end
