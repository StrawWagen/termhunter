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

local function pruneBoredom( boredom, now )
    if boredom.nextPrune > now then return end
    boredom.nextPrune = now + boredomPruneDelay

    for id, rec in pairs( boredom.heard ) do
        if decayedBoredom( rec, now ) < boredomForget then
            boredom.heard[id] = nil

        end
    end
end

--[[------------------------------------
    Name: ENT:NewSoundBoredom
    Desc: What it's getting tuned out, for ENT:ListenTo. Something that hears for its own reasons keeps its own.
        The strider's ball gun glances at every noise, sharing one would have it bored of a gun it never went to look for.
    Ret1: table | { heard = { [creation id] = { score, lastHeard } }, nextPrune }
--]]------------------------------------
function methods:NewSoundBoredom()
    return {
        heard = {},
        nextPrune = 0,
    }
end

--[[------------------------------------
    Name: ENT:ListenTo
    Desc: Counts a noise against whatever made it, then says if it's still worth hearing. Once for each noise.
        Its own team never is, nor are players while ai_ignoreplayers is on. Anything that's not alive gets tuned out if it makes noise too often.
    Arg1: Entity or nil | emitter | what made it, with nothing to blame it's always worth hearing
    Arg2: bool | valuable | barely habituates
    Arg3: table | boredom | from ENT:NewSoundBoredom, kept by whoever's asking
    Ret1: bool |
--]]------------------------------------
function methods:ListenTo( emitter, valuable, boredom )
    if not IsValid( emitter ) then return true end

    -- from someone on my team? ignore this sound, with no team nobody's its pal, players have none either
    if self.isTerminatorHunterChummy and SharedBrain.Pals( self, emitter ) then return false end

    local meta = getmetatable( emitter )
    if meta == plyMeta then return not self:IgnoringPlayers() end
    if meta == npcMeta or meta == nextbotMeta then return true end

    -- not from a player or npc? ignore this emitter if its spamming sounds
    local now = CurTime()
    local id = emitter:GetCreationID()
    local rec = boredom.heard[id]
    if rec then
        rec.score = decayedBoredom( rec, now )

    else
        rec = { score = 0 }
        boredom.heard[id] = rec

    end
    rec.score = rec.score + ( valuable and boredomValuableWeight or boredomWeight )
    rec.lastHeard = now

    pruneBoredom( boredom, now )

    local ignoreChance = ( rec.score - boredomIgnoreStart ) / ( boredomIgnoreAlways - boredomIgnoreStart )
    return ignoreChance <= 0 or math.random() >= ignoreChance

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
        Sounds it's tuned out are dropped here, see ENT:ListenTo.
    Arg1: Vector | source | where the sound came from
    Arg2: bool | valuable | worth caring about, never goes stale, and barely habituates
    Arg3: Entity or nil | emitter | what made the sound, no emitter means no habituation
    Arg4: number or nil | range | how far it carries, nil when whatever said so doesn't know
--]]------------------------------------
function methods:SaveSoundHint( source, valuable, emitter, range )
    if not valuable and self.OnlyHearsValuableSounds then return end
    local boredom = self.soundBoredom -- so we can ignore stuff that's distracted us alot
    if not boredom then
        boredom = self:NewSoundBoredom()
        self.soundBoredom = boredom

    end
    if not self:ListenTo( emitter, valuable, boredom ) then return end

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
        range = range,
        time = CurTime(),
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
