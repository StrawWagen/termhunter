-- the inform hemisphere, telling allies where the enemy is, and hearing it from them, the terminator's inform_handler, every bot's
--
-- terminator_Extras.SharedBrain.Include( ENT, "inform" ) -- needs allies and enemies
-- ENT.MyTasks = { inform_handler = terminator_Extras.SharedBrain.InformHandler }
-- function ENT:ReceiveInform( informData ) end -- what this bot does when it's told, its base's own, informData's fields below
--
-- informData = { enemy, pos, shootPos, senderPos, sender }, pos and shootPos where the sender sees them, senderPos where it stood
-- it tells while it sees them, every 2 to 5 seconds, 5 to 10 for fodder, someone new at once, and once more as it dies
local SharedBrain = terminator_Extras.SharedBrain
local methods = SharedBrain.Hemisphere( "inform" )

local entMeta = FindMetaTable( "Entity" )
local IsValid = IsValid
local CurTime = CurTime
local coroutine_yield = coroutine.yield

--[[------------------------------------
    Name: ENT:InformAllies
    Desc: Tells every ally that runs tasks, its InformReceive event, see GetNearbyAllies. Yields between allies, in a coroutine.
    Arg1: table | informData |
--]]------------------------------------
function methods:InformAllies( informData )
    local yields = coroutine.isyieldable()
    for _, ally in ipairs( self:GetNearbyAllies() ) do
        if yields then coroutine_yield() end
        if not IsValid( ally ) or not ally.RunTask then continue end
        ally:RunTask( "InformReceive", informData )

    end
end

-- the task, refilled in place, so saving this file reaches the bots already running it
local informHandler = SharedBrain.InformHandler or {}
table.Empty( informHandler )
SharedBrain.InformHandler = informHandler

informHandler.StartsOnInitialize = true

informHandler.OnStart = function( self, data )
    data.MaxGarboInforms = 25
    data.GarboInformCount = 0
    data.NeedsToDoInform = nil
    data.Inform = function( enemy, pos, senderPos )
        local myTbl = entMeta.GetTable( self )
        data.NeedsToDoInform = { -- make sure the actual informing happens inside coroutine
            enemy = enemy,
            pos = pos,
            shootPos = myTbl.EntShootPos( self, enemy ),
            senderPos = senderPos,
            sender = self
        }
    end
end

informHandler.EnemyFound = function( self, data, newEnemy, sinceLastFound )
    if data.GarboInformCount >= data.MaxGarboInforms then return end
    if sinceLastFound < 5 then return end

    local myTbl = entMeta.GetTable( self )
    data.Inform( newEnemy, myTbl.EntShootPos( self, newEnemy ), self:GetPos() )
    data.EnemyPosInform = CurTime() + math.Rand( 5, 10 )

end

informHandler.OnKilled = function( self, data, attacker, inflictor )
    -- always inform when we die
    local myTbl = entMeta.GetTable( self )
    local enemy = self:GetBrainEnemy()
    if not ( attacker == enemy or inflictor == enemy ) then -- stealth kill, don't tell enemy, just play a sound
        sound.EmitHint( SOUND_COMBAT, self:GetPos(), 120, 1, self )

    elseif IsValid( enemy ) then
        -- BehaveUpdatePriority usually sends these, but we're dead, we'll never tick again
        data.Inform( enemy, myTbl.EntShootPos( self, enemy ), self:GetPos() )
        local informData = data.NeedsToDoInform
        data.NeedsToDoInform = nil
        myTbl.InformAllies( self, informData )

    end
end

informHandler.BehaveUpdatePriority = function( self, data )
    if data.GarboInformCount >= data.MaxGarboInforms then return end
    if data.EnemyPosInform and data.EnemyPosInform > CurTime() then return end

    local myTbl = entMeta.GetTable( self )
    if not myTbl.IsSeeEnemy then return end

    local enemy = self:GetBrainEnemy()
    if not IsValid( enemy ) then return end

    coroutine_yield()

    if data.NeedsToDoInform then -- do this within the coroutine
        if not IsValid( data.NeedsToDoInform.enemy ) then return end -- outdated

        myTbl.InformAllies( self, data.NeedsToDoInform )
        data.NeedsToDoInform = nil
        return

    end

    local add
    if myTbl.IsFodder then
        add = math.Rand( 5, 10 )

    else
        add = math.Rand( 2, 5 )

    end

    data.EnemyPosInform = CurTime() + add
    data.Inform( enemy, myTbl.EntShootPos( self, enemy ), self:GetPos() )

end

-- what it does when it's told is its base's
informHandler.InformReceive = function( self, _data, informData )
    entMeta.GetTable( self ).ReceiveInform( self, informData )

end

-- an ally that can't use what it's told says so, past MaxGarboInforms it stops telling
informHandler.GaveGarboInform = function( _self, data, _whoWeInformed )
    data.GarboInformCount = data.GarboInformCount + 1

end

terminator_Extras.Tasks.Refresh() -- bots with an old DoCustomTasks hold copies of the task
SharedBrain.Reattach( "inform" )
