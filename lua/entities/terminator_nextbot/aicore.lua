
local entMeta = FindMetaTable( "Entity" )
local locoMeta = FindMetaTable( "CLuaLocomotion" )
local pathMeta = FindMetaTable( "PathFollower" )

local coroutine_yield = coroutine.yield
local IsValid = IsValid
local math = math
local CurTime = CurTime
local SysTime = SysTime
local vecZero = Vector( 0, 0, 0 )

-- DisabledThinking and IgnoringPlayers, the engine's ai convars, see terminator_sharedbrain/sv_thinking.lua
terminator_Extras.SharedBrain.Include( ENT, "thinking" )

-- see autorun/server/terminator_aicore.lua
local BOT_COROUTINE_RESULTS = terminator_Extras.BOT_COROUTINE_RESULTS
local AiCore = terminator_Extras.AiCore
local bigVehicleThinking = terminator_Extras.bigVehicleThinking

-- demand path updates for 2 movement coroutine completions
-- otherwise bot would just mosey along with :Approaches, not actually checking if it should jump, or update the current path segment
function ENT:DemandPathUpdates( myTbl )
    myTbl.m_PathUpdatesDemanded = 2

end

-- used in StopMoving stuff
-- prevents bot from doing queued cheap updates
function ENT:RejectPathUpdates( myTbl )
    myTbl.m_PathUpdatesDemanded = 0

end

-- a path search thrown away mid yield never clears what it set up, see SetupFlankingPath and SetupPath
-- the motion thread's onDrop, so AiCore.DropThread runs it
local function clearSearchState( myTbl )
    myTbl.hunterIsFlanking = nil
    myTbl.flankingIsReallyAngry = nil
    myTbl.flankingDest = nil
    myTbl.pathAreasAdditionalCost = nil
    myTbl.term_PathShouldBeValid = nil

end

-- kill the motion coroutine
-- useful when teleporting bots a far distance, cause they could be in the middle of calculating some shorter setpos
function ENT:RestartMotionCoroutine( myTbl )
    myTbl = myTbl or entMeta.GetTable( self )

    local threads = myTbl.BehaviourThreads
    if not threads then return end

    local motionCor = threads.motionCor
    if not motionCor then return end

    threads.motionCor.cor = coroutine.create( function()
        coroutine_yield( BOT_COROUTINE_RESULTS.DONE_CLEANUP )

    end, self:GetClass() )

    -- the old work's gone, it's dropped as far as what it set is concerned
    motionCor.onDrop( self, myTbl )

    -- just in case
    myTbl.debug_MotionCoroutineResets = ( myTbl.debug_MotionCoroutineResets or 0 ) + 1
    myTbl.debug_LastMotionCoroutineResetTime = CurTime()

end

local pathUpdateIntervalFodder = 0.1
local pathUpdateInterval = 0.025

function ENT:BehaveUpdate( interval )
    local myTbl = entMeta.GetTable( self )
    myTbl.BehaveInterval = interval

    if myTbl.m_Physguned then
        myTbl.loco:SetVelocity( vecZero )

    end

    local disable = myTbl.DisableBehaviour( self, myTbl )

    if not disable then
        local crouch = myTbl.ShouldCrouch( self, myTbl )
        if crouch ~= myTbl.IsCrouching( self ) and ( not crouch or myTbl.CanStandUp( self, myTbl ) ) then
            myTbl.SwitchCrouch( self, crouch )

        end
    end

    myTbl.SetupSpeed( self, myTbl )
    myTbl.SetupMotionType( self, myTbl )
    myTbl.ChargeCrushThink( self, myTbl )
    myTbl.m_FallSpeed = -myTbl.loco:GetVelocity().z

    myTbl.SetupGesturePosture( self )

    local threads = myTbl.BehaviourThreads
    if not threads then
        threads = {}
        myTbl.BehaviourThreads = threads

    end

    if disable then -- make sure we call the Think task callback even if we're disabled
        if not threads.disabledCor then
            AiCore.DropThread( self, myTbl, "priorityCor" )
            AiCore.DropThread( self, myTbl, "motionCor" )
            AiCore.DropThread( self, myTbl, "playerControlCor" )
            threads.disabledCor = {
                cor = coroutine.create( function( self, myTbl ) myTbl.DisabledBehaviourCoroutine( self, myTbl ) end ),

            }
        end
        return

    end

    myTbl.ProcessFootsteps( self, myTbl )
    myTbl.SetupEyeAngles( self, myTbl )
    myTbl.HandlePathRemovedWhileOnladder( self )

    local ply = myTbl.GetControlPlayer( self )
    if IsValid( ply ) then -- being controlled, not _index optimizing this
        -- Sending current weapon clips data

        if self:HasWeapon() then
            local wep = self:GetWeapon()

            self:SetWeaponClip1( wep:Clip1() )
            self:SetWeaponClip2( wep:Clip2() )
            self:SetWeaponMaxClip1( wep:GetMaxClip1() )
            self:SetWeaponMaxClip2( wep:GetMaxClip2() )

        end

        -- Calling behavior think for player control
        self:BehaviourPlayerControlThink( ply )

        if not threads.playerControlCor then
            AiCore.DropThread( self, myTbl, "priorityCor" )
            AiCore.DropThread( self, myTbl, "motionCor" )
            AiCore.DropThread( self, myTbl, "disabledCor" )
            threads.playerControlCor = {
                cor = coroutine.create( function( self, myTbl ) myTbl.BehaviourPlayerControlCoroutine( self, myTbl ) end ),

            }
        end
        myTbl.m_ControlPlayerOldButtons = myTbl.m_ControlPlayerButtons

    else
        local updated
        if not threads.priorityCor then
            updated = true
            threads.priorityCor = {
                cor = coroutine.create( function( self, myTbl ) myTbl.BehaviourPriorityCoroutine( self, myTbl ) end ),

            }
        end
        if not threads.motionCor then
            updated = true
            threads.motionCor = {
                cor = coroutine.create( function( self, myTbl ) myTbl.BehaviourMotionCoroutine( self, myTbl ) end ),
                -- an error dropping it mid search left the search's fields set
                onDrop = function( _, botTbl ) clearSearchState( botTbl ) end,
                onDone = function( self, myTbl )
                    local demanded = myTbl.m_PathUpdatesDemanded
                    if demanded <= 0 then return end

                    myTbl.m_PathUpdatesDemanded = demanded - 1

                end,
                whenBusy = function( self, myTbl, lastOne ) -- horrible, terrible hacks to fix equally horrible terrible visual stuttering when low CoroutineThresh bots are pathing
                    local demanded = myTbl.m_PathUpdatesDemanded
                    if demanded <= 0 then return end

                    local nextUpdate = myTbl.m_NextPathUpdate or 0
                    local cur = CurTime()
                    if nextUpdate > cur then return end

                    if myTbl.IsFodder then
                        myTbl.m_NextPathUpdate = cur + pathUpdateIntervalFodder

                    else
                        myTbl.m_NextPathUpdate = cur + pathUpdateInterval

                    end

                    local path = myTbl.GetPath( self, myTbl )
                    if not path or not pathMeta.IsValid( path ) then return end

                    local currSegment = pathMeta.GetCurrentGoal( path )
                    local currType = currSegment.type
                    local laddering = currType == 4 or currType == 5
                    if laddering then
                        myTbl.TermHandleLadder( self )
                        return

                    end

                    local loco = myTbl.loco

                    -- was setting bot's angle to their angle before the path:Update, but that was breaking prediction/velocity somehow
                    -- this as it turns out, is the correct way to stop it from turning towards the path
                    local oldYawRate = locoMeta.GetMaxYawRate( loco )
                    locoMeta.SetMaxYawRate( loco, 0 )

                    pathMeta.Update( path, self )

                    locoMeta.SetMaxYawRate( loco, oldYawRate )

                end
            }
        end
        if updated then
            AiCore.DropThread( self, myTbl, "disabledCor" )
            AiCore.DropThread( self, myTbl, "playerControlCor" )

        end
    end
end


-- process the threads every tick if we can
function ENT:Think()

    local cur = CurTime()

    -- why go through so much effort properly waterfall down this table?
    -- BECAUSE ~10X PERF GAINS!
    -- always pass this beautiful table, else reckon the fps-draining scourge of the _index call....
    local myTbl = entMeta.GetTable( self )

    local threads = myTbl.BehaviourThreads
    if not threads then
        myTbl.UpdatePhysicsObject( self, myTbl )
        entMeta.NextThink( self, cur + 0.02 )
        return true

    end

    local dueling
    local distToEnem = myTbl.DistToEnemy

    local enem = myTbl.GetEnemy( self )
    local thresh = myTbl.CoroutineThresh
    if myTbl.IsFodder and not IsValid( enem ) then -- fodders without enemies think slower
        thresh = thresh / 2

    elseif myTbl.ThreshMulIfDueling then -- think fast when next to an enemy, even faster when next to player enemy
        local distFullBoost = math.max( myTbl.DuelEnemyDist, 500 )
        local distHalfBoost = math.max( myTbl.DuelEnemyDist * 3, 1500 )
        if distToEnem <= distFullBoost and myTbl.IsPlyNoIndex( self, enem ) then
            thresh = thresh * myTbl.ThreshMulIfDueling
            dueling = true

        elseif distToEnem <= distHalfBoost then
            thresh = thresh * myTbl.ThreshMulIfClose

        end
    end

    local startedAt = SysTime()
    local doneSomething = AiCore.ThinkThreads( self, myTbl, cur, thresh, distToEnem, dueling )
    bigVehicleThinking.Spent( SysTime() - startedAt ) -- the regions are built in what's left of the tick

    -- after the threads, path:Update in motionCor's whenBusy re-rotates the physobj
    myTbl.UpdatePhysicsObject( self, myTbl )

    if doneSomething then
        entMeta.NextThink( self, CurTime() ) -- think fast if we have threads to process
        return true

    end
end

-- do enemy handling ( looking around, finding enemies, shooting ) asynced to the movement coroutine
function ENT:BehaviourPriorityCoroutine( myTbl )
    while true do
        -- update drowning, speaking, etc
        myTbl.TermThink( self, myTbl )

        -- stub, for your convenience!
        myTbl.AdditionalThink( self, myTbl )

        local nextBlockerCheck = myTbl.m_NextShootBlockerCheck or 0
        if nextBlockerCheck < CurTime() then
            if myTbl.IsFodder then
                myTbl.m_NextShootBlockerCheck = CurTime() + 0.5

            else
                myTbl.m_NextShootBlockerCheck = CurTime() + 0.1

            end
            -- do shootblocker checks
            myTbl.ShootblockerThink( self, myTbl )

        end

        coroutine_yield()

        -- Calling task callbacks
        myTbl.RunTask( self, "BehaveUpdatePriority" )
        myTbl.RunTask( self, "Think" )

        coroutine_yield( BOT_COROUTINE_RESULTS.DONE )

    end
end

-- do motion, anything super computationally expensive on this coroutine
function ENT:BehaviourMotionCoroutine( myTbl )
    while true do
        myTbl.term_cancelPathGen = nil -- InvalidatePath sets it to stop a search. none runs between loops

        myTbl.StuckCheck( self, myTbl ) -- check if we are intersecting stuff
        myTbl.WalkArea( self, myTbl ) -- mark nearby areas as walked, used for searching new unwalked areas

        coroutine_yield()

        -- Calling task callbacks
        myTbl.RunTask( self, "BehaveUpdateMotion" )

        coroutine_yield( BOT_COROUTINE_RESULTS.DONE )

    end
end

-- call stuff while controlled by players
function ENT:BehaviourPlayerControlCoroutine( myTbl )
    while true do
        -- update drowning, speaking, etc
        myTbl.TermThink( self, myTbl )
        myTbl.AdditionalThink( self, myTbl )
        myTbl.StuckCheck( self, myTbl ) -- check if we are intersecting stuff

        -- Calling task callbacks
        myTbl.RunTask( self, "PlayerControlUpdate", myTbl.GetControlPlayer( self ) )
        myTbl.RunTask( self, "Think" )

        coroutine_yield( BOT_COROUTINE_RESULTS.DONE )

    end
end

-- make sure Think callback is always called
function ENT:DisabledBehaviourCoroutine( myTbl )
    while true do
        myTbl.RunTask( self, "Think" )
        myTbl.AdditionalThink( self, myTbl )

        coroutine_yield( BOT_COROUTINE_RESULTS.DONE )

    end
end
