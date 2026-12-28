terminator_Extras = terminator_Extras or {}

-- the tasks every flier's brain can take by name, as a terminator's DoCustomTasks takes defaultTasks["enemy_handler"]
-- the gunship's and the dropship's task lists name them, see brutal_combine_units' gunship/sv_gunshipbrain.lua
--
-- ent:StartTask( "enemy_handler", { state = state, memory = 37 }, "..." ) once its tasks are set up, eg in its BigVehicleSetup
--   state, the brain's own, this fills it in, memory, seconds it chases someone it's lost
local tasks = terminator_Extras.bigFliersTasks or {}
terminator_Extras.bigFliersTasks = tasks

local heavyTargets = terminator_Extras.bigFliersHeavyTargets

-- whoever it's fighting, or chasing from memory
local function updateMemory( state, target, rocket, memory )
    if IsValid( target ) then
        state.rememberedTarget = target
        state.forgetTargetTime = CurTime() + memory

    elseif rocket and not IsValid( state.rememberedTarget ) then
        -- shooting rockets at it gets attention
        local shooter = rocket:GetOwner()
        if IsValid( shooter ) then
            state.rememberedTarget = shooter
            state.forgetTargetTime = CurTime() + memory

        end
    end

    local rememberedTarget = state.rememberedTarget
    if not IsValid( rememberedTarget ) or rememberedTarget:Health() <= 0 or CurTime() > state.forgetTargetTime then
        state.rememberedTarget = nil
        return

    end
    return rememberedTarget

end

-- fills in on data.state, every think
--   target, who the engine has it fighting, rocket, a rocket it's watching instead
--   quarry, who it's after, remembered, or whoever a ChooseQuarry answer picks
--   canSeeTarget, and on the bot, who it's fighting and where it last saw them, see ENT:NoteEnemy in entities/terminator_bigvehicle_base.lua
-- events, for the brain's own tasks
--   ChooseQuarry( state ), return someone to go after them instead, the gunship's rage
--   EnemiesRead( state ), all of the above is filled in
tasks.enemy_handler = {
    BehaveUpdatePriority = function( self, data )
        local state = data.state
        local myPos = self:GetPos()

        heavyTargets.PrioritizeKnownHeavies( self )

        -- its enemy's either a rocket coming at it, or someone to fight
        local currEnemy = self:GetEnemy()
        local validEnemy = IsValid( currEnemy )
        local rocket = validEnemy and currEnemy:GetClass() == "rpg_missile" and currEnemy or nil
        local target = validEnemy and not rocket and currEnemy or nil
        local quarry = updateMemory( state, target, rocket, data.memory )
        -- the gunship's rage, it picks who to fight itself, the engine never has to acquire them
        local chosen = self:RunTask( "ChooseQuarry", state )
        if chosen then quarry = chosen end

        -- a rocket as its enemy doesn't blind it to whoever fired it
        local fighting = chosen or target or quarry
        local canSeeTarget = fighting and terminator_Extras.PosCanSee( myPos, fighting:WorldSpaceCenter(), MASK_SOLID_BRUSHONLY ) or false
        self:NoteEnemy( fighting, canSeeTarget )

        state.target = target
        state.rocket = rocket
        state.quarry = quarry
        state.canSeeTarget = canSeeTarget
        self:RunTask( "EnemiesRead", state )

    end,
}
