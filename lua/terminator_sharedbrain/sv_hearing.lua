-- the hearing hemisphere, what a bot remembers hearing, the alerter tells it, see autorun/server/terminator_alerter.lua
--
-- terminator_Extras.SharedBrain.Include( ENT, "hearing" )
-- ENT.CanHearStuff = true -- InitializeListening registers it with the alerter, false and it hears nothing
-- ENT.OnlyHearsValuableSounds = true -- only sounds that give someone away, gunshots and the like
-- if self:validSoundHint() then go( self.lastHeardSoundHint.source ) end
local SharedBrain = terminator_Extras.SharedBrain
local methods = SharedBrain.Hemisphere( "hearing" )

local CurTime = CurTime
local IsValid = IsValid
local getmetatable = getmetatable
local npcMeta = FindMetaTable( "NPC" )
local nextbotMeta = FindMetaTable( "NextBot" )
local plyMeta = FindMetaTable( "Player" )

-- the alerter's, made by whichever loads first, this loads before autorun/server/
local debugging = CreateConVar( "term_debughearing", 0, FCVAR_NONE, "Enable debug prints and visualizers for terminator hearing system?", 0, 1 ):GetBool()
cvars.AddChangeCallback( "term_debughearing", function( _name, _old, new )
    debugging = tobool( new )

end, "terminator_sharedbrain_hearing" )

local function hearingDebugPrint( ... )
    if not debugging then return end
    permaPrint( "debughearing: " .. ... )

end

-- bots tune out things that make noise constantly
-- scores decay, so they measure how often something makes noise
-- a one off noise scores 1, so it always gets investigated
local boredomHalfLife = 30
local boredomIgnoreStart = 3 -- quieter than this, always investigate
local boredomIgnoreAlways = 8 -- noisier than this, never investigate
local boredomWeight = 1 -- a normal, boring noise
local boredomValuableWeight = 0.25 -- gunshots and the like, barely habituate
local boredomForget = 0.1 -- drop records that decayed below this
local boredomPruneDelay = 60

local function decayedBoredom( rec, now )
    return rec.score * 0.5 ^ ( ( now - rec.lastHeard ) / boredomHalfLife )

end

local function pruneBoredom( self, heardCounts, now )
    if ( self.nextBoredomPrune or 0 ) > now then return end
    self.nextBoredomPrune = now + boredomPruneDelay

    for id, rec in pairs( heardCounts ) do
        if decayedBoredom( rec, now ) < boredomForget then
            heardCounts[id] = nil

        end
    end
end

--[[------------------------------------
    Name: ENT:InitializeListening
    Desc: As it spawns, registers it with the alerter, so it hears things, see ENT.CanHearStuff.
    Arg1: table | myTbl |
--]]------------------------------------
function methods:InitializeListening( myTbl )
    if not myTbl.CanHearStuff then return end
    terminator_Extras.RegisterListener( self )

end

--[[------------------------------------
    Name: ENT:SaveSoundHint
    Desc: Remembers a sound for the bot to go investigate, replacing the last one, self.lastHeardSoundHint.
        Emitters that make noise too often get tuned out, their sounds are dropped here.
        Players, npcs and nextbots are always worth hearing, they never get tuned out, unless ai_ignoreplayers says players aren't.
    Arg1: Vector | source | where the sound came from
    Arg2: bool | valuable | worth caring about, never goes stale, and barely habituates
    Arg3: Entity or nil | emitter | what made the sound, no emitter means no habituation
--]]------------------------------------
function methods:SaveSoundHint( source, valuable, emitter )
    if not valuable and self.OnlyHearsValuableSounds then return end
    local now = CurTime()

    if IsValid( emitter ) then
        local meta = getmetatable( emitter )
        -- from someone on my team? ignore this sound, with no team nobody's its pal, players have none either
        if self.isTerminatorHunterChummy and SharedBrain.Pals( self, emitter ) then
            return

        elseif meta == plyMeta then
            if self:IgnoringPlayers() then return end

        -- not from a player or npc? ignore this emitter if its spamming sounds
        elseif meta ~= npcMeta and meta ~= nextbotMeta then
            local heardCounts = self.heardThingCounts
            if not heardCounts then
                heardCounts = {} -- so we can ignore stuff that's distracted us alot
                self.heardThingCounts = heardCounts

            end
            local id = emitter:GetCreationID()

            local rec = heardCounts[id]
            if rec then
                rec.score = decayedBoredom( rec, now )

            else
                rec = { score = 0 }
                heardCounts[id] = rec

            end
            rec.score = rec.score + ( valuable and boredomValuableWeight or boredomWeight )
            rec.lastHeard = now

            pruneBoredom( self, heardCounts, now )

            local ignoreChance = ( rec.score - boredomIgnoreStart ) / ( boredomIgnoreAlways - boredomIgnoreStart )
            if ignoreChance > 0 and math.random() < ignoreChance then return end

        end
    end

    if debugging then -- only do string assembly if debugging
        hearingDebugPrint( tostring( self ) .. " heard " .. tostring( emitter ) )
        local color = Color( 200, 200, 200, 50 )
        if valuable then
            color:SetUnpacked( 0, 255, 0, 100 )

        end
        debugoverlay.Line( self:GetPos(), source, 5, color, true )

    end

    self.lastHeardSoundHint = {
        emitter = emitter,
        source = source,
        valuable = valuable,
        time = now,
    }
end

--[[------------------------------------
    Name: ENT:validSoundHint
    Desc: Is the last heard sound hint still worth chasing? Sounds from emitters it's tuned out never get stored, see SaveSoundHint.
    Ret1: bool | false if there's no hint, or one that isn't valuable went stale
--]]------------------------------------
function methods:validSoundHint()
    local hint = self.lastHeardSoundHint
    if not hint then return false end

    if not hint.valuable and ( CurTime() - hint.time ) > 10 then return false end

    return true

end

SharedBrain.Reattach( "hearing" )
