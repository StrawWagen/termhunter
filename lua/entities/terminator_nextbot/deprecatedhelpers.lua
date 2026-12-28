-- old helpers, kept so other people's bots built on the base don't break
-- nothing in this addon calls these, use what each one points to instead

local ErrorNoHaltWithStack = ErrorNoHaltWithStack

local debugging = CreateConVar( "term_debug_deprecated", 0, FCVAR_NONE, "Throw a non-halting error, with its stack, every time a bot uses something deprecated?", 0, 1 )

local function deprecated( ent, what, instead )
    if not debugging:GetBool() then return end
    ErrorNoHaltWithStack( ent:GetClass() .. " uses " .. what .. ", it's deprecated, use " .. instead )

end

-- PosThatWillBringUsTowards with 0 attempts does this, and goes round props too
function ENT:CanStepAside( _dir, goal )
    deprecated( self, "ENT:CanStepAside", "ENT:PosThatWillBringUsTowards" )
    local pos = self:PosThatWillBringUsTowards( self:GetPos() + Vector( 0, 0, 15 ), goal, 0 )
    return pos ~= nil, pos

end

--[[------------------------------------
    DoCustomTasks
    ENT.MyTasks does this now, see ENT:SetupTasks
    a bot that has it still gets its base's tasks handed to it, to edit, or to pick from into a self.TaskList of its own
--------------------------------------]]

local function noCustomTasks()
end
-- here for bots that call BaseClass.DoCustomTasks
ENT.DoCustomTasks = noCustomTasks

--[[------------------------------------
    Name: ENT:TasksWithDoCustomTasks
    Desc: (INTERNAL) taskList, as sentTbl's DoCustomTasks leaves it. Only the most derived class's is run, it calls its BaseClass's itself.
        Run at its own class, so a class built on it can still add its MyTasks after.
    Arg1: table | myTbl |
    Arg2: table | sentTbl | The class being inherited from right now, its stored table.
    Arg3: table | taskList | [name] = task, so far.
    Ret1: table | [name] = task
--]]------------------------------------
function ENT:TasksWithDoCustomTasks( myTbl, sentTbl, taskList )
    local doCustomTasks = sentTbl.DoCustomTasks
    if not doCustomTasks or doCustomTasks == noCustomTasks or doCustomTasks ~= myTbl.DoCustomTasks then return taskList end
    deprecated( self, "ENT:DoCustomTasks", "ENT.MyTasks" )

    -- every bot shares the real ones, and these bots were promised their own
    local handedOver = {}
    for name, task in pairs( taskList ) do handedOver[name] = table.Copy( task ) end

    myTbl.TaskList = handedOver
    doCustomTasks( self, handedOver )
    return myTbl.TaskList

end
