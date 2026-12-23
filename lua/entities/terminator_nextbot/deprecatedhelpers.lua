-- old helpers, kept so other people's bots built on the base don't break
-- nothing in this addon calls these, use what each one points to instead

-- PosThatWillBringUsTowards with 0 attempts does this, and goes round props too
function ENT:CanStepAside( _dir, goal )
    local pos = self:PosThatWillBringUsTowards( self:GetPos() + Vector( 0, 0, 15 ), goal, 0 )
    return pos ~= nil, pos

end
