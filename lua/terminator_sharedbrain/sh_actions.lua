-- the actions hemisphere, special actions, things a bot does that a player driving it can do too, a melee, a call, a cannon shot
-- both realms, a driver's client draws their hints, see terminator_nextbot_base/cl_playercontrol.lua
--
-- terminator_Extras.SharedBrain.Include( ENT, "actions" )
-- ENT.MySpecialActions = { ["Wave"] = { name = "Wave", svAction = function( drive, driver, bot ) end } } -- merged up the class tree, see the README
-- self:SetupSpecialActions( myTbl ) -- as it spawns, both realms
-- if self:CanTakeAction( "Wave" ) then self:TakeAction( "Wave" ) end -- from its tasks
local SharedBrain = terminator_Extras.SharedBrain
local methods = SharedBrain.Hemisphere( "actions" )

local specialActionsRequiredTypes = {
    ["inBind"] = { TYPE_NUMBER, TYPE_NIL },
    ["commandName"] = { TYPE_STRING, TYPE_NIL },
    ["name"] = { TYPE_STRING },
    ["desc"] = { TYPE_STRING },
    ["svAction"] = { TYPE_FUNCTION, TYPE_NIL },
    ["clAction"] = { TYPE_FUNCTION, TYPE_NIL },
    ["svCanAct"] = { TYPE_FUNCTION, TYPE_NIL },
    ["ratelimit"] = { TYPE_NUMBER },
    ["uses"] = { TYPE_NUMBER },
    ["drawHint"] = { TYPE_BOOL, TYPE_FUNCTION },

}

local requiredActionKeys = {
    "name",
}

local function validateActions( sentTbl, mySpecialActions )
    for actionName, actionDat in pairs( mySpecialActions ) do
        for _, reqKey in ipairs( requiredActionKeys ) do
            if actionDat[reqKey] == nil then
                local str = {
                    "Missing required key '", reqKey,
                    "' for special action '", actionName,
                    "' in class '", sentTbl.ClassName,
                    "'"
                }
                ErrorNoHaltWithStack( table.concat( str ) .. "\n" )
                return false

            end
        end
        for key, val in pairs( actionDat ) do
            local needed = specialActionsRequiredTypes[key]
            if not needed then continue end

            local valType = TypeID( val )
            local validType = false
            for _, neededType in ipairs( needed ) do
                if valType ~= neededType then continue end
                validType = true
                break

            end
            if not validType then
                local str = {
                    "Invalid type for special action '", actionName,
                    "' key '", key,
                    "' in class '", sentTbl.ClassName,
                    "'. Expected types: ", table.concat( needed, ", " ),
                    ", got: ", valType
                }
                ErrorNoHaltWithStack( table.concat( str ) .. "\n" )
                return false

            end
        end
    end
    return true

end

--[[------------------------------------
    Name: ENT:SetupSpecialActions
    Desc: Builds myTbl.SpecialActions from every class's MySpecialActions up its class tree, the more derived class's win, the class tasks' way.
    Arg1: table | myTbl |
--]]------------------------------------
function methods:SetupSpecialActions( myTbl )
    local sentsToDo = table.Reverse( terminator_Extras.GetAllBaseClasses( self, myTbl ) ) -- let higher up classes override lower ones

    local specialActions = myTbl.SpecialActions
    if not specialActions then
        specialActions = {}
        myTbl.SpecialActions = specialActions

    end

    for _, sentTbl in ipairs( sentsToDo ) do
        local mySpecialActions = sentTbl.MySpecialActions
        if not mySpecialActions then continue end
        if table.Count( mySpecialActions ) == 0 then continue end

        local valid = validateActions( sentTbl, mySpecialActions )
        if not valid then continue end

        for actionName, actionData in pairs( mySpecialActions ) do
            specialActions[actionName] = actionData

        end
    end
end

--[[------------------------------------
    Name: ENT:GetLastActionTime
    Desc: When it last took an action, for "hasn't done X in a while" checks.
    Arg1: string | actionName |
    Ret1: number | CurTime of the last use, 0 if never
--]]------------------------------------
function methods:GetLastActionTime( actionName )
    local lastTimes = self.m_LastActionTimes
    if not lastTimes then return 0 end

    return lastTimes[actionName] or 0

end

--[[------------------------------------
    Name: ENT:CanTakeAction
    Desc: Whether it can take the action right now, its ratelimit, its uses, and on the server its svCanAct( bot, driver ).
    Arg1: string | actionName |
    Arg2: Player or nil | driver | a player driving it, handed to svCanAct
    Ret1: bool or nil | nil before its actions are set up
--]]------------------------------------
function methods:CanTakeAction( actionName, driver )
    local specialActions = self.SpecialActions
    if not specialActions then return end -- too early, called inside Initialize

    local actionData = specialActions[actionName]
    if not actionData then return end
    if not ( actionData.svAction or actionData.clAction ) then return end

    local ratelimt = actionData.ratelimit
    if ratelimt and CurTime() - self:GetLastActionTime( actionName ) < ratelimt then return end

    local uses = actionData.uses
    if uses then
        self.m_ActionUsesRemaining = self.m_ActionUsesRemaining or {}
        local usesLeft = self.m_ActionUsesRemaining[actionName] or uses
        if usesLeft <= 0 then return end

    end

    -- server only, client never has the state these check
    local svCanAct = actionData.svCanAct
    if SERVER and svCanAct and not svCanAct( self, driver ) then return end

    return true

end

--[[------------------------------------
    Name: ENT:TakeAction
    Desc: Takes an action, from a player driving it or from its own tasks, if CanTakeAction says it can.
    Arg1: string | actionName | in self.SpecialActions
    Arg2: table or nil | driveController | the controller driving it, an optimisation
--]]------------------------------------
function methods:TakeAction( actionName, driveController )
    local specialActions = self.SpecialActions
    if not specialActions then ErrorNoHaltWithStack( "BOT:TakeAction called before bot finished setting up..." ) return end -- called inside Initialize...

    driveController = driveController or self.Term_PlayerDriveController
    local driver
    if driveController then
        driver = driveController.Player

    end

    if not self:CanTakeAction( actionName, driver ) then return end
    local actionData = specialActions[actionName]

    self.m_LastActionTimes = self.m_LastActionTimes or {}
    self.m_LastActionTimes[actionName] = CurTime()

    local uses = actionData.uses
    if uses then
        local usesLeft = self.m_ActionUsesRemaining[actionName] or uses
        self.m_ActionUsesRemaining[actionName] = usesLeft - 1

        if IsValid( driver ) then
            terminator_Extras.SyncDriveActions( self, driver )

        end
    end

    if SERVER and actionData.svAction then
        actionData.svAction( driveController, driver, self )

    elseif CLIENT and actionData.clAction then
        actionData.clAction( driveController, driver, self )

    end
end

SharedBrain.Reattach( "actions" )
