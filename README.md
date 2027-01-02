# termhunter
Experimental Nextbot + Base.  
Allows for very complicated custom behaviour.  
For basing NPCs off this, it doesn't support custom animations that well, it expects player animations by default, but there is limited support for custom animations (see below for more info).

Best for creating code-driven AI agents that relentlessly pursue their enemies, crouching, jumping, climbing ladders, attacking obstacles.  
Supports optimized custom weights on pathfinding, good if you want a bot to avoid a dangerous area, avoid an obvious entrance to a room, etc.  
Includes a live navmesh generator that activates when bots are getting stuck, or their enemies are escaping into spots the default navmesh generator missed! (this can be disabled if say, you have authored navmeshes, see convars section!)  
Limited but functional support for custom, non-player shaped enemies, would not recommend working with this base if you've just finished a custom non-player model and want it to attack you.  


See [Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=2944078031) page for more info.
Check [Nextbot Zambies](https://github.com/StrawWagen/nextbot_zambies)
    (NPCs with a fully custom brain)
And [Jerma985 Nextbot](https://github.com/StrawWagen/the_jerminator)
    (Flat reskins with no real custom behaviour)

This project is a highly modified, optimized version of [this nextbot base](https://github.com/ShadowBonnieRUS/GMOD-SB_Advanced_Nextbots_Base)  
The terminator model shipped with this, comes from [this fantastic addon!](https://steamcommunity.com/workshop/filedetails/?id=488823530)
(I only compressed some of the textures!)

## Convars
```

Behaviour
termhunter_health -1/99999999 "Override the terminator's health, -1 for default"
termhunter_fovoverride -1/180 "Override the terminator's FOV, -1 for default"
termhunter_modeloverride <any string> "Override the terminator nextbot's spawned-in model. Model needs to be rigged for player movement"
termhunter_doextremeunstucking 0/1 "Teleport terminators medium distances if they get really stuck?"
termhunter_dropuselessweapons 0/1 "Detect and drop useless weapons? Does not stop bot from dropping erroring weapons"

Bot debugging
term_debugpath 0/1 "Debug terminator paths? Requires sv_cheats to be 1"
term_debugtasks 0/1 "Debug terminator tasks? Also enables a task history dump on bot +use."
term_debug_deprecated 0/1 "Throw a non-halting error, with its stack, every time a bot uses something deprecated?"
term_debug_movealongpath 0/1 "Draw terminators' path following, gap checks, jumps, obstacle avoiding. Needs developer 1"
term_debug_ptwbutw 0/1 "Draw every PosThatWillBringUsTowards search, the likely ways round, the random samples, and what it picked. Needs developer 1"
term_debug_navregions 0/1 "Draw the navmesh regions near you, and the ways out of the ones you're looking at, and print how building them's going? Drawing needs developer 1"
term_rebuildnavregions "Forget everything that's been worked out from the navmesh, the regions, and what's next to what. It's worked out again as bots need it"

Perf debugging, finds laggy code running before the found yields. Each prints its report when turned off.
term_debug_overbudgetyields 0/1 "Prints the yields whose work took a bot over its tick budget"
term_debug_uselessyields 0/1 "Prints the yields firing constantly for almost no work"
term_debug_worstyieldcosts 0/1 "Prints the yields spiking performance, causing tiny freezes"
term_debug_pathbudget 0/1 "Prints the total costs of every pathing yield"
term_debug_luamem 0/1 "Prints the yields taking up the most lua memory"
term_debug_pathsteps 0/1 "Prints how long each step of building a path took, and what kept bots waiting"

Infighting
terminator_block_random_infighting 0/1 "Block random infighting?"
terminator_block_infighting 0/1 "Disable ALL infighting, even non-random infighting?"

Weapon dropping
terminator_playerdropweapons 0/1 "Should players drop all their weapons when killed by terminators?"
terminator_playerdropweapons_droppedcount -1/inf "How many weapons to drop when terminators kill players, -1 for default (6)"
terminator_cleanupdroppedweps 0/1 "Cleanup weapons dropped by term bots after some time?"

Event system
terminator_event_enabled 0/1 "Enable/disable all dynamic terminator events?"
terminator_event_globalchanceboost -100/100 "Adds to the chance of ALL events happening. (If you set globalchanceboost to 7 a event that had a 0.5% chance would become a 7.5% chance)."
terminator_event_debug 0/1 "Debug the terminator event system"
cl_termevent_resetallprogress "Requests the cvars for every event, then resets them all to 0"
cl_termevent_getallprogress "Requests the cvars for every event"

Following patcher, Only creates connections between navareas.
This should always be enabled, no navmesh is perfect.
terminator_followpatcher_enable 0/1 "Patches the navmesh as players wander the map, Leads to terminators feeling smarter, following you through windows. Only runs with at least 1 bot spawned."
terminator_followpatcher_maxplayers -1/inf "Max amount of plys to process at a time, the system always prioritizes players being actively chased. -1 for default"
terminator_followpatcher_debug 0/1 "Debug the following patcher."

Areapatcher, Creates navareas.
Disable this if you have manually curated navmeshes, it's slightly experimental.
terminator_areapatching_enable 0/1 "Creates new areas if players, bots, end up off the navmesh. Only runs with at least 1 bot spawned."
terminator_areapatching_rate -1/1 "Max fraction of a second the area patcher can run at, -1 for default"
terminator_areapatching_debugging 0/1 "Enable areapatcher debug-prints/visualizers."

Workshop content
terminator_myworkshopcontentids_ondemand 0/1 "Should clients download terminator nextbots' ENT.MyWorkshopContentIds when they first see one, instead of at join? For dedicated servers that don't want everyone downloading everything. Needs a map change."
terminator_workshopcontent_download 0/1 "Clientside. Download and mount workshop content the server or bots need? Without it some models and materials may be missing."

Big vehicles, surface points and routes for striders and the like. Drawing needs developer 1.
terminator_bigvehicle_debug_surfacepoints 0/1 "Draw the built surface points near each player?"
terminator_bigvehicle_debug_timing 0/1 "Time big vehicles' hot spots on the server, and print the report when turned off?"
terminator_bigvehicle_debug_routes 0/2 "Draw every body's routes near each player? 1 its chunks, portals and edges, 2 the spots of the chunk you're looking at too"
terminator_debug_paths 0/1 "Draw every path follower's plan, needs developer 1"
terminator_bigvehicle_route <body name> "Admin. A route from where you stand to where you're looking, redrawn while it bakes"
terminator_bigvehicle_rebuildroutes "Admin. Builds every body's routes over, keeps the surface points"
terminator_bigvehicle_rebuildsurfacepoints "Admin. Forgets every surface point, and the routes with them"
```


## Making Your Own Bot

Start by copying [the example nextbot](lua/entities/terminator_nextbot_examplenextbot.lua), it's a plain human bot with every variable you're likely to change, explained.

Register your bot with `terminator_Extras.RegisterNPC( class, ENT, overrides )` instead of `list.Set( "NPC", ... )`.  
Same idea, but it lets `.Category` and `.SubCategory` be inherited, so they just have to be changed in one place.

Which bot shows what:
- [The example nextbot](lua/entities/terminator_nextbot_examplenextbot.lua) - every variable, a MyClassTask, MySpecialActions, custom animations.
- [The soldier](lua/entities/terminator_nextbot_csoldier/shared.lua) - a whole custom brain, with `ENT.MyTasks`.
- Brutal Combine Units' Combine soldiers, `terminator_nextbot_bc*` - variants of the soldier, most in under 50 lines. How little a variant needs.
- [wraithcloaking.lua](lua/entities/terminator_nextbot/wraithcloaking.lua) - a special action, and `AddTaskLazy`, added to one bot mid-life.
- [Nextbot Zambies](https://github.com/StrawWagen/nextbot_zambies) - a full custom brain with custom animations, in its own addon.


## Overriding Animations

The terminator base expects player animations by default. To use custom animations (like zombie animations), override `ENT.IdleActivityTranslations`.

This table maps the bot's internal activities to custom [ACT enums](https://wiki.facepunch.com/gmod/Enums/ACT). The bot will automatically use these translations when playing animations for movement, attacks, reloading, etc.

```lua
local IdleActivity = ACT_HL2MP_IDLE_ZOMBIE
ENT.IdleActivity = IdleActivity
ENT.IdleActivityTranslations = {
    [ACT_MP_STAND_IDLE]                 = IdleActivity,
    [ACT_MP_WALK]                       = IdleActivity + 1,
    [ACT_MP_RUN]                        = IdleActivity + 2,
    [ACT_MP_CROUCH_IDLE]                = ACT_HL2MP_IDLE_CROUCH,
    [ACT_MP_CROUCHWALK]                 = ACT_HL2MP_WALK_CROUCH,
    [ACT_MP_ATTACK_STAND_PRIMARYFIRE]   = IdleActivity + 5,
    [ACT_MP_ATTACK_CROUCH_PRIMARYFIRE]  = IdleActivity + 5,
    [ACT_MP_RELOAD_STAND]               = IdleActivity + 6,
    [ACT_MP_RELOAD_CROUCH]              = IdleActivity + 7,
    [ACT_MP_JUMP]                       = ACT_HL2MP_JUMP_FIST,
    [ACT_MP_SWIM]                       = ACT_HL2MP_SWIM,
    [ACT_LAND]                          = ACT_LAND,
}
```

`ENT.IdleActivity`, and every entry in the table, can also be a function, eg 
```lua
ENT.IdleActivity = function( self ) 
    return ACT_HL2MP_IDLE_ZOMBIE
    
end
```

The above example gives the bot zombie animations. See [Nextbot Zambies](https://github.com/StrawWagen/nextbot_zambies) for a complete implementation.

**Playing animations with DoGesture:**  
You can also play animation layers (gestures) over the bot's current animation using,

`bot:DoGesture( act, speed, wait )`:
- `act` - Activity enum (ACT_*) or sequence name string
- `speed` - Playback rate (default 1.0, lower = slower)
- `wait` - If true, blocks bot behavior/movement until gesture finishes

You'll see expanded examples of this in the MySpecialActions section below.

### Melee with custom animations

Bots punch with `weapon_terminatorfists_term` by default, player punches and all.  
Give your bot its own swing animation, and the fists play that instead.

```lua
ENT.TERM_FISTS = "weapon_terminatorfists_term"
ENT.FistAttackAnim = ACT_GMOD_GESTURE_RANGE_ZOMBIE -- or a sequence name, eg "attackA"
ENT.FistAttackSpeedMul = 1.5 -- swings, and lands hits, faster
ENT.FistAttackAdditionalDelay = 0.2 -- seconds of rest between swings, negative is faster
ENT.FistHitFrameMul = 1 -- when in the swing the damage lands, lower is earlier
```

The swing lasts as long as the animation, so a longer animation swings less often.  
`FistAttackSpeedMul` speeds up the whole swing, the hit included. Tune it by eye in game, then tweak `FistAttackAdditionalDelay` to get the pace right.  
Nothing checks sequence names, so if the swing looks wrong, check the spelling first.

See the [example nextbot](lua/entities/terminator_nextbot_examplenextbot.lua) for the rest of the `Fist` variables.


## ENT.MyExtraModels

Clientside models stuck onto the bot. Harpoons, helmets, backpacks, glowy bits.  
They're made and moved entirely on the client, so they cost the server nothing.

### Example: Harpooned Terminator

```lua
ENT.MyExtraModels = {
    {
        model = "models/props_junk/harpoon002a.mdl",
        bone = "ValveBiped.Bip01_Spine2", -- in the chest, moves with it
        pos = Vector( 4, 0, 0 ),
        ang = Angle( 0, 90, 10 ), -- straight through, front to back, a bit crooked
        fallOffOnDeath = true, -- clatters to the floor when the bot dies
    },
}
```

`pos` and `ang` are local to the bone, so expect to tweak them in game.  
Autorefresh works, save the file and the harpoon moves.

### Entry Fields

**Required:**
- `.model` (string) - Model path

**Placement:**
- `.bone` (string) - Bone to stick it to, eg `"ValveBiped.Bip01_Head1"`
- `.attachment` (string) - OR an attachment, eg `"eyes"`. Neither puts it on the bot's origin
- `.pos` (Vector) - Offset, local to the bone/attachment/origin
- `.ang` (Angle) - Angle, same
- `.scale` (number) - Times the bot's model scale

**Looks:**
- `.material` (string) - Overrides every material on the model
- `.color` (Color) - Alpha under 255 makes it see-through

**Callbacks:**  
`realBot` is only different from `bot` for extras drawn with `terminator_Extras.DrawMyExtraModels`. (more info below)
- `.initialize` (function) - `function( bot, prop, realBot )` once, when the model is made. Skins, bodygroups, etc
- `.think` (function) - `function( bot, prop, realBot )` on a timer, eg pose params
- `.thinkInterval` (number) - Seconds between thinks
- `.draw` (function) - `function( bot, prop, realBot, flags )` replaces the default draw, skip `prop:DrawModel( flags )` to hide it

**Death:**
- `.hideWhenDead` (bool) - Keep it off the death ragdoll
- `.fallOffOnDeath` (bool) - Drop it off as a physics prop when the bot ragdolls

### Example: Callbacks

A combine mine strapped to the bot's back, pulsing red, with a dodgy connection.

```lua
ENT.MyExtraModels = {
    {
        model = "models/props_combine/combine_mine01.mdl",
        bone = "ValveBiped.Bip01_Spine2",
        pos = Vector( 0, -8, 0 ),
        ang = Angle( 0, 0, 90 ),
        scale = 0.6,
        initialize = function( bot, prop )
            prop:SetSkin( 1 )

        end,
        think = function( bot, prop )
            local pulse = 155 + math.sin( CurTime() * 6 ) * 100
            prop:SetColor( Color( 255, pulse, pulse ) )

        end,
        thinkInterval = 0.05,
        draw = function( bot, prop, realBot, flags )
            if math.random() < 0.05 then return end -- flicker
            prop:DrawModel( flags )

        end,
    },
}
```

`pos` and `ang` get reapplied every draw, so to move an extra around, do it in `draw`, not `think`.

### Death

By default, extras carry over onto the bot's death ragdoll.  
They're made fresh for the ragdoll, so `initialize` runs again, and the callbacks get the ragdoll as `bot`.  
If a callback calls bot-only functions, like `bot:GetActiveWeapon()`, give it `hideWhenDead`.

`fallOffOnDeath` extras drop off as physics props instead, and get cleaned up after about 30 seconds.

<details>
<summary><b>Advanced</b> · <i>death animations, hiding, extras from elsewhere, drawing by hand</i></summary>

**Dropping them during a death animation:**  
`terminator_Extras.DropMyExtraModels( ent, lifetime )` knocks every extra off right away, as physics props.  
It's client only, and the client doesn't know when a death animation starts, so the server has to tell it.

```lua
if SERVER then
    util.AddNetworkString( "mybot_dropextras" )

end

ENT.Term_DeathAnim = {
    act = ACT_GMOD_GESTURE_TAUNT_ZOMBIE,
    rate = 0.75,
    startFunc = function( self )
        net.Start( "mybot_dropextras" )
        net.WriteEntity( self )
        net.Broadcast()

    end,
}

if CLIENT then
    net.Receive( "mybot_dropextras", function()
        local bot = net.ReadEntity()
        if not IsValid( bot ) then return end -- not in the player's PVS

        terminator_Extras.DropMyExtraModels( bot, 20 ) -- props vanish after about 20 seconds

    end )
end
```

After dropping, the bot has no extras, so nothing carries onto its ragdoll.

### Hiding them

Extras hide with the bot when it's NoDraw.  
Hiding the bot any other way, eg cloaking? Hide its extras too, or a floating harpoon gives it away.

```lua
hook.Add( "ShouldDrawMyExtraModels", "mybot_cloaking", function( bot )
    if bot:GetNWBool( "mybot_cloaked" ) then return false end

end )
```

They also hide on whoever the camera's inside, eg the local player in first person, so a helmet doesn't block the view.

### Adding extras from elsewhere

Got extras to put on an ent that aren't its own, eg a hat from a powerup? Attach them under your own key.

```lua
local hat = { model = "models/props_junk/MetalBucket01a.mdl", bone = "ValveBiped.Bip01_Head1", pos = Vector( 6, 0, 0 ) }

terminator_Extras.AttachMyExtraModels( ply, { hat }, "mypowerup_hat" )

-- later, takes off just the hat
terminator_Extras.RemoveMyExtraModels( ply, "mypowerup_hat" )
```

Each key's list is separate, so it won't touch the ent's `ENT.MyExtraModels`, or anyone else's.  
Works on any ent with a model, players included. Client only.

### Drawing a bot by hand

Eg a NoDraw copy in a viewmodel? Call `terminator_Extras.DrawMyExtraModels( ent, entries, flags, realEnt )` every frame after drawing it.  
See [terminator_cl_extramodels.lua](lua/autorun/client/terminator_cl_extramodels.lua).

</details>

**Notes:**
1. A derived bot's `ENT.MyExtraModels` replaces its base class's list, it doesn't add to it.  
   Want the base's extras too? Copy them into your list.
2. Missing models and bones are usually missing content on the player's end, so they only warn loudly with `developer 1`.


## Weapons in a bot's hands

Bots hold real SWEPs, so most weapons just work.

<details>
<summary><b>Advanced</b> · <i>recolouring a weapon</i></summary>

### Recolouring a weapon

Swapping a SWEP's world model materials? Use sub materials, not a render override.

```lua
function SWEP:DrawWorldModel( flags )
    self:SetSubMaterial( 0, "myweapon/glowing_sheet" )
    self:DrawModel( flags )

end
```

A held weapon can be drawn before its bot.  
When it is, the bot gets drawn inside the weapon's `DrawModel`, and that clears `render.MaterialOverrideByIndex`.  
So an override can look fine in a player's hands, and quietly do nothing in a bot's.  
Sub materials belong to the weapon, so nothing clears them.

`render.MaterialOverride` does survive, but it paints the bot too.  
Calling `SetupBones` on the bot first doesn't stop it, it's drawn mid `DrawModel` anyway.

</details>


## ENT.MyWorkshopContentIds

**Use this instead of resource.AddWorkshop**

Why? It's dynamic.

Server owners can toggle `terminator_myworkshopcontentids_ondemand`.
To make the content only get shipped on-demand, first time a bot is networked.

```lua
ENT.MyWorkshopContentIds = {
    "3330585475", -- this shipped addon sounds
    "2691974423", -- playermodel
}

-- or just one
ENT.MyWorkshopContentIds = "2691974423"
```

This just wraps resource.AddWorkshop when `_ondemand` is 0.
if ondemand content is enabled, clients auto-download .MyWorkshopContentIds when a bot with that is first networked

<details>
<summary><b>Advanced</b> · <i>dynamic content for any addon or gamemode</i></summary>

### Dynamic content for any addon or gamemode

The base system is always on, ready for you to use.
An advanced `steamworks.DownloadUGC`, it handles late joiners, the download queue, and fixing materials that were missing before the content mounted.

On one ent, eg a prop with a workshop model. Serverside.

```lua
terminator_Extras.SetOnDemandWorkshop( prop, "174117071" ) -- or a table of them
```

Only clients the ent gets sent to download it.

Content every client needs, wherever they are, eg for a whole gamemode round:

```lua
terminator_Extras.AddOnDemandWorkshop( "174117071" )

-- later, stops sending it to players who join after. Clients can't unmount
terminator_Extras.RemoveOnDemandWorkshop( "174117071" )
```

**Notes:**
1. Don't also `resource.AddWorkshop` an id you get on demand, it'd download at join anyway.  
   Both get reported, with where they came from. Loudly with `developer 1`.
2. A derived bot's `ENT.MyWorkshopContentIds` replaces its base class's list, same as `ENT.MyExtraModels`.
3. Players can opt out with `terminator_workshopcontent_download 0`, then they'll see missing models and materials.  
   See [terminator_cl_workshopcontent.lua](lua/autorun/client/terminator_cl_workshopcontent.lua).

</details>


## ENT.MyClassTask System

### What's a task?

A task is a named table of callbacks. Bots run lots of them at once, `enemy_handler` finds enemies, `shooting_handler` aims and shoots, and a `movement_` task decides where to go.  
Tasks are started and stopped as the bot's situation changes, and only active tasks get their callbacks called.  
Callbacks only run on the server.

A MyClassTask is a task that's started when your bot spawns.

### MyClassTask

Simple way to add entity-class behaviour to your custom nextbot based on termhunter.  
Interacts uniquely with baseclassing, every single class in the baseclass hierarchy gets their MyClassTask and callbacks created.

**Important:** This is NOT for adding advanced movement tasks.
Use `ENT.MyTasks` instead for complex movement behavior. (more info below)

### Usage Example

```lua
ENT.MyClassTask = {
    -- every bot gets a name
    OnCreated = function( self, data )
        data.name = table.Random( { "Donnelly", "Fat Larry", "Sheckley", "Jimmy Gibbs", "Lazlo" } )

    end,

    -- introduce yourself to new enemies
    EnemyFound = function( self, data, newEnemy )
        PrintMessage( HUD_PRINTTALK, data.name .. ": Hi! I'm " .. data.name .. "!" )
        self:EmitSound( "vo/npc/male01/hi01.wav" )
        self:DoGesture( ACT_GMOD_GESTURE_WAVE )

    end,

    -- and cheer when they're dead
    OnKillEnemy = function( self, data, victim )
        self:DoGesture( ACT_GMOD_TAUNT_CHEER )

    end,
}
```

**Notes:** 
1. All callbacks receive `data` as the second parameter - this is the task's data table where you can store state between calls.  
   Like storing variables on self, but for the task only.
2. Every class in the heirarchy has their classtask & callbacks created.
   
   Say you make your npc play... A laughing sound in OnDamaged, all npcs based off it will laugh.
   
   Even if those npcs have their own .MyClassTask, with their own OnDamaged callback playing a SCREAMING sound, they will still laugh! (and scream...)

<details>
<summary><b>Advanced</b> · <i>blocking a base class's task, ENT.MyBlockedClassTasks</i></summary>

Say you base a grumpy bot off the friendly one above. It'd still say hi to every enemy it finds!  
`ENT.MyBlockedClassTasks` is keyed by the base class's name. Set it to `true` to block that class's whole MyClassTask, or to a list of callback names, like `{ "EnemyFound" }`, to block just those. (no more hi, still cheers)  
Only the grumpy bot, and bots based on it, are affected. The friendly one keeps saying hi.

</details>

### Callbacks

(almost) Every callback a task can have. The uncommented ones are the ones you'll probably use most.

```lua
ENT.MyClassTask = {
    -- CREATION/INITIALIZATION --
    -- OnPreCreated = function( self, data )
        -- Called before model is set, before basic initialization
    -- end,
    
    OnCreated = function( self, data )
        -- Called after basic initialization, after model set, before weapons
        -- Good for setting color, bodygroups, or initial state
    end,
    
    -- OnPostCreated = function( self, data )
        -- Called 1 tick after creation, after weapons are given, before relationships are set up
        -- Good for logic that needs everything else ready
    -- end,
    
    -- OnRemoved = function( self, data )
        -- Called when bot is removed
    -- end,
    
    
    -- ENEMY CALLBACKS --
    EnemyFound = function( self, data, newEnemy, secondsSinceLastEnemy )
        -- Called when bot first acquires an enemy
        -- newEnemy: The new enemy entity
        -- secondsSinceLastEnemy: Time since last enemy was lost
    end,
    
    -- EnemyChanged = function( self, data, newEnemy, oldEnemy )
        -- Called when bot switches to a different enemy
        -- newEnemy: The new enemy entity
        -- oldEnemy: The previous enemy entity
    -- end,
    
    EnemyLost = function( self, data, oldEnemy )
        -- Called when bot loses current enemy
        -- oldEnemy: The enemy that was lost
    end,
    
    
    -- THINK/BEHAVIOR CALLBACKS --
    Think = function( self, data )
        -- ALWAYS runs in a coroutine, whether AI or player controlled
        -- Good for constant checks and updates
    end,
    
    BehaveUpdateMotion = function( self, data )
        -- Runs inside the motion coroutine
        -- Best for performance-heavy operations like pathfinding
    end,
    
    BehaveUpdatePriority = function( self, data )
        -- Runs in the priority coroutine with enemy finding
        -- Good for things that MUST run at all times and aren't too expensive
    end,

    -- PlayerControlUpdate = function( self, data, ply )
        -- Runs in a coroutine while the bot is controlled by a player
    -- end,
    
    
    -- DAMAGE CALLBACKS --
    -- OnDamaged = function( self, data, dmg )
        -- Called when bot takes damage
        -- Return true to completely block the damage
    -- end,
    
    -- OnInjured = function( self, data, dmg )
        -- Called when bot is injured (from base nextbot)
    -- end,
    
    -- OnDrown = function( self, data )
        -- Called when bot is actively drowning
    -- end,
    
    -- OnIgnite = function( self, data )
        -- Called when bot is set on fire
    -- end,
    
    -- BlockHealthRegen = function( self, data, regenAmnt )
        -- Called every ENT.HealthRegenInterval, right before regen is applied
        -- Return true to skip this tick's regen
        -- regenAmnt: ENT.HealthRegen, negative means the bot is wasting away, blocking stops that too
        -- Never called unless ENT.HealthRegen was a number at spawn, or while it's 0, or while the bot is dead
    -- end,
    
    -- PreventBecomeRagdollOnKilled = function( self, data, dmg )
        -- Return true to prevent ragdoll creation on death
        -- Return second value true to prevent bot removal
    -- end,

    
    -- DEATH CALLBACKS --
    OnKilled = function( self, data, attacker, inflictor, ragdoll )
        -- Called when bot dies
        -- attacker: Who killed the bot
        -- inflictor: Weapon/entity that killed the bot
        -- ragdoll: The ragdoll entity created (if any)
    end,
    
    -- OnKilledDmg = function( self, data, dmg )
        -- Called when bot dies, passes the actual CTakeDamageInfo
    -- end,
    
    -- GetDeathAnim = function( self, data, dmg )
        -- Return death animation data table
        -- Example table;
        -- return {
            -- act = ACT_GMOD_GESTURE_TAUNT_ZOMBIE,
            -- rate = 0.75,
            -- startFunc = function( self ) end -- optional
            -- finishFunc = function( self ) end -- optional
            -- blendIn = 0.2, -- optional, fraction of the anim spent fading in
            -- blendOut = 0, -- optional, fraction of the anim spent fading out
        --}
    -- end,
    
    -- OnStartDying = function( self, data, dmg )
        -- Called when death animation starts, if death animation is used
    -- end,
    
    
    -- WEAPON/ATTACKING CALLBACKS --
    -- OnWeaponEquip = function( self, data, wep )
        -- Called when bot equips any weapon.
    -- end,
    
    -- OnWeaponDrop = function( self, data, wep )
        -- Called when bot drops a weapon.
    -- end,
    
    -- GetWeapon = function( self, data )
        -- Called right before bot picks a weapon off the ground via default movement_getweapon task
        -- Never called if bot doesn't use the default movement_getweapon task
    -- end,
    
    -- OnAttack = function( self, data )
        -- Called when bot attacks/shoots
    -- end,

    -- OnMightStartAttacking = function( self, data )
        -- Repeatedly called when bot is in a state where it might soon attack
        -- Great if you want a bot to raise its weapon before it attacks, etc
    -- end
    
    -- OnKillEnemy = function( self, data, victim )
        -- Called when bot kills an enemy
    -- end,
    
    -- These two callbacks are exclusive, the bot either kills the enemy, or instant kills them

    -- OnInstantKillEnemy = function( self, data, victim )
        -- Called when bot one-shots an enemy
    -- end,
    
    
    -- PLAYER CONTROL CALLBACKS --
    -- StartControlByPlayer = function( self, data, ply )
        -- Called when a player starts controlling the bot
    -- end,
    
    -- StopControlByPlayer = function( self, data, ply )
        -- Called when a player stops controlling the bot  
    -- end,
    
    
    -- MOVEMENT/MOTION CALLBACKS --
    -- TranslateActivity = function( self, data, act )
        -- Return translated activity/animation to override default
        -- Good if you want the bot to say, use a different walking animation when not angry
    -- end,

    -- ShouldCrouch = function( self, data )
        -- Return true to make bot crouch
    -- end,
    
    -- ShouldRun = function( self, data )
        -- Return true to make bot run
    -- end,
    
    -- ShouldWalk = function( self, data )
        -- Return true to make bot walk
    -- end,

    -- AdditionalFootstep = function( self, data, footPos, foot, stepSound, volume, filter )
        -- return true to override default footstep logic
        -- NOTE: The footstep system is very well documented and dynamic
        -- fully consider and understand footsteps.lua before resorting to this
    -- end,

    -- OnJump = function( self, data, height )
        -- Called when bot jumps
    -- end,
    
    -- OnJumpToPos = function( self, data, pos, height )
        -- Called when bot jumps to a specific position via self:JumpToPos
    -- end,
    
    -- OnJumpOutOfWater = function( self, data, height )
        -- Called when bot attempts to jump out of the water
    -- end,
    
    -- OnLandOnGround = function( self, data, groundEnt, fallHeight )
        -- Called when bot lands after falling/jumping
    -- end,

    -- NewWaterLevelWhileFalling = function( self, data, newWaterLevel, oldWaterLevel )
        -- Called when bot's WaterLevel changes, while it's in the air/falling
    -- end,
    
    -- DealtGoombaDamage = function( self, data, damage, fallHeight, dealt )
        -- Called when self.ReallyHeavy bots fall far,
        -- and dealt 'goomba' damage to stuff they landed on, or landed next to. 
    -- end,
    
    -- OnStuck = function( self, data )
        -- Called when bot is stuck intersecting another entity.
    -- end,
    
    -- OnUnStuck = function( self, data )
        -- Called when bot gets itself unstuck, no longer intersecting another entity.
    -- end,
    
    -- OnAnger = function( self, data )
        -- Called when bot becomes angry via self:Anger, or self:IsAngry checks
    -- end,
    
    -- OnReallyAnger = function( self, data )
        -- Called when bot becomes angry via self:ReallyAnger, or self:IsReallyAngry checks
        -- Bots will be really angry when low health, recently damaged
    -- end,
    
    -- OnPathFail = function( self, data, pathEndPos, failString )
        -- Called after a pathfinding attempt fails
        -- pathEndPos: The position the path was trying to reach
        -- failString: Description of why the path failed
    -- end,
    
    -- ModifyMovementSpeed = function( self, data, speed )
        -- Return modified desired movement speed 
    -- end,
    
    -- DisableBehaviour = function( self, data )
        -- Return true to disable bot behavior, same logic as ai_disabled
    -- end,

    -- OnFinishBuildingPath = function( self, data, path, endPos, wasGood )
        -- Called right after bots finish building their path
    -- end
    
    
    -- STANDING STILL --
    -- Not a callback, your task says this one, every loop, on the line where it stands still on purpose
    -- Otherwise the reallystuck_handler decides the bot is stuck after about 80 seconds, and moves it
    -- self:RunTask( "NotReallyStuck" ) -- good for 5 minutes in one spot
    -- self:RunTask( "NotReallyStuck", true ) -- good forever


    -- ALLY/TEAM CALLBACKS --
    -- OnBlockingAlly = function( self, data, ally, sinceStarted )
        -- Called when this bot is blocking an ally's path.
        -- This isn't exhaustive, expect false positives, false negatives
    -- end,
    
    -- OnBlockedByAlly = function( self, data, blocker, sinceStarted )
        -- Called when this bot is blocked by an ally
        -- Same as above, not exhaustive
    -- end,


    -- TASK CALLBACKS --
    -- These are best used in custom movement tasks, etc.
    -- Very useful when coding custom npc brains, not so useful for ClassTasks
    
    -- OnStart = function( self, data )
        -- Called when the task starts
        -- Unlike OnCreated, Which is called when the bot itself is :Initialized
    -- end,

    -- OnFail = function( self, data )
        -- Called when self:TaskFail( taskName ) is ran
    -- end,
    
    -- OnComplete = function( self, data )
        -- Called when self:TaskComplete( taskName ) is ran
    -- end,
    
    -- OnEnd = function( self, data )
        -- Called when either TaskComplete or TaskFail is ran
    -- end, 
}
```

### Adding tasks mid-life, ENT:AddTaskLazy( taskName, task )

Think of it as `hook.Add`, for one bot.  
MyClassTask is like defining `ENT:` functions, every bot of the class gets them, from spawn, forever.  
`self:AddTaskLazy` hooks a set of callbacks onto a single bot, from anywhere, at any time.

Like `hook.Add`, the name is the identifier. Unlike `hook.Add`, adding the same name again does nothing, so it's safe to call every time your state change happens.  
`self:TaskComplete( taskName )` is your `hook.Remove`. Bring it back with `self:StartTask( taskName, reason )`, not another add.

**Use it for...**
- State changes. Eg, a terminator that loses its skin no longer stays on fire. Only that bot, only from then on.
- Running logic in the Think callback. See wraithcloaking.lua

**Use something else when...**
- Every bot of the class should have it from spawn. That's just a MyClassTask.
- It's a movement task. Same as MyClassTask, use `ENT.MyTasks` instead. (more info below)

The task table takes all the same callbacks as a MyClassTask.

```lua
-- Laugh off being set on fire!
local laughOffFireTask = {
    StartsOnInitialize = true, -- start the moment it's added
    OnIgnite = function( self, data )
        PrintMessage( HUD_PRINTTALK, "That tickles!" )
        self:DoGesture( ACT_GMOD_TAUNT_LAUGH )

    end,
}

-- only this bot laughs, the rest of its class still burns like normal
bot:AddTaskLazy( "mybot_laughofffire", laughOffFireTask )
```

**Notes:**
1. Without `StartsOnInitialize`, the task just sits there until you call `self:StartTask( taskName, reason )`
2. The task table is shared by every bot you add it to, so keep per-bot state in `data`, not in the table.
3. Callbacks only hear about events from *after* the task was added.  
   Add the task above to a bot that's already burning, and it never laughs at that fire. Check `self:IsOnFire()` yourself when you add it.

<details>
<summary><b>Advanced</b> · <i>self:AddTask</i></summary>

`self:AddTask` is for more advanced behaviour, like swapping a task's callbacks out for new ones.  
It doesn't check if the task's already running, re-adding a running task errors with `term_debugtasks 1`.

</details>


## ENT.MySpecialActions System

The MySpecialActions system exists to be a standardized way for bots to define custom attacks. (& more!)

Say you want to script a ranged attack for your NPC, this was made as ***the*** spot for that to be built.

If you make it a Special Action, that means the playercontrol system *and* the AI controller can both seamlessly use the attack. 

### Example: Dance Action

```lua
ENT.MySpecialActions = {
    ["Dance"] = {
        inBind = IN_USE, -- IN_ Input for players driving this bot to trigger this action
        drawHint = true, -- Show hint to player when driving bot, lots of default, silent actions exist, like switching weapons, etc
        name = "Dance", -- Display name shown to player
        desc = "Makes the bot dance", -- unused for now
        ratelimit = 2, -- Minimum 2 seconds between uses
        
        svAction = function( driveController, driver, bot )
            bot:EmitSound( "vo/npc/male01/yeah02.wav" )

            -- Do the dance gesture, with a slower rate, and block movement while it happens
            bot:DoGesture( ACT_GMOD_TAUNT_DANCE, 0.75, true )
 
        end,
    },
}

```
### Triggering actions through code

```lua
self:TakeAction( "Dance" )
```

You can also check if an action can be taken (it might be on ratelimit, or its `svCanAct` said no):
```lua
if self:CanTakeAction( "Dance" ) then
    self:TakeAction( "Dance" )
end
```

Or check when it was last taken, for "hasn't danced in a while" logic.
It's 0 if never taken:
```lua
if CurTime() - self:GetLastActionTime( "Dance" ) > 60 then
    self:TakeAction( "Dance" )
end
```

### Special Action Properties

**Required:**
- `.name` (string) - Display name of the action

**Optional:**
- `.desc` (string) - Description of the action (currently unused)
- `.inBind` (number) - `IN_*` bitflag for detecting player input (e.g., `IN_ZOOM`, `IN_USE`)
- `.commandName` (string) - Console command string (e.g., "+reload", "impulse 100")
  - If both `inBind` and `commandName` are defined, both must be pressed for the action to trigger
- `.drawHint` (bool or function) - Whether to show hint while driving
  - Can be a function that returns bool: `function( bot ) return bot.SomeCondition end`
- `.ratelimit` (number) - Minimum seconds between action uses
- `.uses` (number) - Maximum number of times action can be used (<=0 means unlimited)
- `.svAction` (function) - Server-side action logic: `function( driveController, driver, bot )`
- `.clAction` (function) - Client-side action logic: `function( driveController, driver, bot )`
- `.svCanAct` (function) - Return false for "can't do this right now": `function( bot, driver )`
  - Checked by `CanTakeAction`, so a false doesn't eat the ratelimit or spend a use
  - Server only. `driver` is nil when the AI is the one acting

### Action Override System

Actions in derived classes override base class actions with the same name:

```lua
-- In base class
ENT.MySpecialActions = {
    ["Dance"] = {
        name = "Dance",
        svAction = function( drive, driver, bot )
            -- Base implementation
        end,
    },
}

-- In derived class - this completely replaces the base "Dance" action
ENT.MySpecialActions = {
    ["Dance"] = {
        name = "Breakdance",
        ratelimit = 0.5,
        svAction = function( drive, driver, bot )
            -- New implementation
        end,
    },
}
```

## Mixing ENT.MySpecialActions and ENT.MyClassTask

Let's say you want your bot to walk up to people and dance?
How would you do that?

Well MyClassTask and MySpecialActions are basically designed to work together.

Here's an example!

```lua
-- Only dance if the bot is this close to the enemy!
ENT.DanceDistance = 500

-- Setup the Dance action!
ENT.MySpecialActions = {
    ["Dance"] = {
        inBind = IN_USE,
        drawHint = true,
        name = "Dance",
        desc = "Makes the bot dance",
        ratelimit = 2,
        
        svAction = function( driveController, driver, bot )
            bot:EmitSound( "vo/npc/male01/yeah02.wav" )
            bot:DoGesture( ACT_GMOD_TAUNT_DANCE, 0.75, true )
 
        end,
    },
}

-- Tell the AI how and when to call the Dance action!
ENT.MyClassTask = {
    -- Put this in the BehaveUpdatePriority callback
    -- Don't wanna put it in BehaveUpdateMotion.
    -- Would lead to the bot not dancing, if it's stuck thinking about a path and the enemy walks up to it! 
    BehaveUpdatePriority = function( self, data )
        local enemy = self:GetEnemy()
        if not IsValid( enemy ) then return end -- first, wait until there's a valid enemy

        -- self.IsSeeEnemy is a helper variable managed by the default enemy_handler
        -- it's false if theres any map geometry, static props between us and our enemy
        -- it's updated on a semi-regular basis, so can be out of date.
        -- but it's good enough for this and it would be a shame to start dancing with an enemy who can't see us yet!
        if not self.IsSeeEnemy then return end

        -- self.DistToEnemy is like self.IsSeeEnemy, except it's always the last distance to an enemy.
        if self.DistToEnemy > self.DanceDistance then return end

        -- check if the action is on cooldown!
        -- TakeAction also checks this, but it's just good practice to check before calling it
        if not self:CanTakeAction( "Dance" ) then return end

        self:TakeAction( "Dance" )

    end,
}
```

---

## Overridable Functions

(.MyClassTask does not exist on client!) 

**`ENT:AdditionalClientInitialize()`** — *client* — end of client realm :Initialize. Good for visual setup.
```lua
local mySpecialColor = Color( 255, 0, 0 )

function ENT:AdditionalClientInitialize()
    self:SetColor( mySpecialColor )

end
```

**`ENT:Draw()`** — *client* — override to customise rendering. Default just draws the model.
```lua
local entMeta = FindMetaTable( "Entity" )

function ENT:Draw()
    entMeta.DrawModel( self ) -- saves an _index call vs self:DrawModel()

end
```

**`ENT:Think()`** — *client* — not defined by the base, freely override for per-frame effects. For server logic, use the MyClassTask `Think` callback.
```lua
function ENT:Think()
    -- particles, looping sounds, etc.

end
```

<details>
<summary><b>Deprecated</b> · <i>mostly, use MyClassTask callbacks instead</i></summary>

- `ENT:AdditionalInitialize( myTbl )` → `OnCreated` (runs just before `OnCreated`, after the model is set, before weapons and relationships)
- `ENT:AdditionalThink( myTbl )` → `Think`
- `ENT:AdditionalOnLandOnGround( ent, fallHeight )` → `OnLandOnGround`
- `ENT:DoCustomTasks( defaultTasks )` → `ENT.MyTasks` (more info below)
- `ENT:AdditionalFootstep( ... )` → check the `ENT.` variables in `footsteps.lua` first, use the `AdditionalFootstep` callback if your usecase is too complex

</details>

---


### Now you might be thinking..

"That's great, but i want to add a custom brain to my npc!"

Adding custom behaviour is extremely tough, fraught with pitfalls and lag.  
Read [THE_SLOP_HOLE.md](THE_SLOP_HOLE.md), "AI-written PRs" and "Hot loops", before you start.  
They're written for changes to this base, but every lesson in them applies to a brain too.

If you go down this path,
you'll need to make great use of...
## ENT.MyTasks

Every task your bot has, by name.  
Your bot starts with everything its base has, and your list goes on top.

```lua
ENT.Base = "terminator_nextbot"
ENT.MyTasks = {
    ["movement_camp"] = false, -- too brave to camp

    ["movement_handler"] = { -- replaces the terminator's, all of it
        StartsOnInitialize = true,
        BehaveUpdateMotion = function( self, data )
            -- decide where to go
        end,
    },
}
```

- `name = { ... }` adds a task, or replaces your base's.
- `name = false` drops your base's.
- Saving your file reaches the bots already out, a running task keeps its `data`.
- Every bot of the class shares the one table, keep what a bot remembers in `data`.

### A brain of your own

`ENT.MyTasksReplaceBase = true` and your list starts empty.  
Nothing the terminator gains later ends up in your bot, only what you name.  
`name = true` keeps one of your base's tasks. The ones documented below are set up to be kept like that.

Bots built on yours get your list.

Your base might have replaced or dropped a task you want. Name the class to take it from, any class yours is based on.

```lua
ENT.Base = "terminator_nextbot_zambie"
ENT.MyTasks = {
    ["movement_gotoarea"] = "terminator_nextbot", -- zambies dropped it
}
```

### "enemy_handler"
Manages acquiring, finding, losing enemies.

Owns these variables
- `self.IsSeeEnemy` true if there is no map geometry between bot and it's enemy.
- `self.NothingOrBreakableBetweenEnemy` true if the bot sees a breakable prop in the direction of the enemy, also true if there's nothing at all between the bot and it's enemy
- `self.DistToEnemy` Distance to current enemy, or distance to last enemy if no valid enemy.
- `self.EnemiesVehicle` Current enemy's vehicle if they are a player and inside a valid vehicle.
- `self.LastEnemySpotTime` Last CurTime() we had a valid line of sight to an enemy.
- `self.LastEnemyShootPos` The GetShootPos of the last enemy we saw.
- `self.SpottedEnemy` Who that was, it can be fighting someone it hasn't seen yet.
- `self.EnemyLastMoveDir` The direction of movement of the last enemy we saw.
- `self.EnemyLastPos` The last position we saw any enemy at.
- `self.EnemyLastPosOffsetted` Above, but offsetted 150u in the direction of EnemyLastMoveDir

#### Changing who your bot fights

Your bot can have its own ideas about who to fight, and still use everything here, cloaks, fog, hearing, remembering people.

```lua
-- veto someone
function ENT:ShouldBeEnemy( ent, ... )
    if ent == self.myBestFriend then return false end
    return BaseClass.ShouldBeEnemy( self, ent, ... )

end

-- have a favorite, out of everyone it sees, the highest wins
function ENT:ScoreEnemy( ent, priority )
    return priority + ( self.grudges[ent] or 0 )

end

ENT.MyTasks = {
    ["mybot_stalking_handler"] = {
        StartsOnInitialize = true,
        -- take over completely, seen or not. enemy is who it was going to fight, nil if nobody
        -- return nil to leave it be, or false to fight nobody
        PickEnemy = function( self, data, enemy )
            return self.myMark

        end,
    },
    -- your own tasks do the attacking? it'll still know its enemy, and leave the fighting to you
    ["shooting_handler"] = false,
}
```

- `self:GetLastEnemyPosition( ent )` where it last knew they were, and when.
- `self:GetKnownEnemies()` everyone it remembers, and would fight.
- `self:ThreatNear( pos, radius )` how dangerous everyone it's seen lately near there is, a crowd's high, and so is one big enemy.
- `self:ThreatOf( ent )` just one of them, 1 is anyone ordinary. Override it if your bot knows better.
- `ENT.TooMuchThreat` more than this round its enemy, and it won't walk up to them. `math.huge` for a bot that doesn't care.
- `ENT.TooMuchThreatRadius` how far round its enemy that counts, the further out they are the less they add.
- `self:validSoundHint()` and `self.lastHeardSoundHint` the last thing it heard.

Don't return false from every `ENT:ShouldBeEnemy` to keep the base out of your way.  
You'll end up rebuilding all of the above.

### "shooting_handler"
Manages...
- Aiming. 
- Shooting at current enemy. 
- Dropping crappy weapons. (weapons that don't seem to do damage)
- Reloading weapons.
- looking around while pathing.

### "awareness_handler"
Manages an essential local cache of nearby objects.

#### NPCs use this cache to...
##### Find objects blocking their path (to beat them up)
1. To find SLAMs, harmful traps to path around.
2. To find explosive barrels nearby their enemy, to shoot!
3. To find nearby weapons...

##### The cache tables
- `self.AwarenessCheckRange` radius of the cache (do not make this too big, will slow down bots A LOT)
- `self.awarenessSubstantialStuff` all 'substantial' entities within this radius, ENT:caresAbout gates this table

##### Caches for non-self.IsFodder bots with self.HasBrains
- `self.awarenessDamaging` ents that match any class+model combos that have damaged the bot before
- `self.awarenessVolatiles` explosive ents, can be any class+model combos that have done explosive damage to the bot
    (explosive barrels included by default)

##### If the bot has self.TERM_FISTS set to any weapon classname
- `self.awarenessBash` very breakable entities, locked doors aswell
- `self.awarenessLockedDoors` locked doors, these generate NAV_MESH_BLOCKED_PROPDOOR flags,
    caused many pathfinding issues, so bots hate them with a passion

### "reallystuck_handler"
Background stuck checker.
#### Always checking to see if the bot...
- Hasn't moved location for some time, about 80 seconds, 20 when it's off the navmesh.
- Somehow ended up under a displacement.
- Has self.overrideVeryStuck set to true.

If any of these conditions are met, this sequence of events is started...
1. A nearby navarea is selected
2. All active bot tasks that begin with "movement_" are STOPPED
3. The bot is then forced to move itself towards the nearby area
4. movement_handler is then restarted
If this fails, and the bot somehow didn't get to the area, it's then teleported.

If your task stands still on purpose, camping, watching, waiting, say so every loop.
```lua
self:RunTask( "NotReallyStuck" )
```
It stops counting after 5 minutes in one spot, `self:RunTask( "NotReallyStuck", true )` never does.
It doesn't cover being under a displacement, `self.overrideVeryStuck`, or being far off the navmesh.

Bots with `ENT.ReallyStuckDisable`, or no `MoveSpeed` or `AccelerationSpeed`, are never checked. You can change those at any time.

### "vehicledanger_handler"
Gets the bot out of wherever a strider, a gunship or a landing dropship is making dangerous.
- Bots that aren't scared stay put, it asks `ENT:EnemyIsLethalInMelee( vehicle )`.
- `self.TooMuchVehicleDanger` is how dangerous somewhere has to be before the bot won't walk in there.
- Zombies and the like ignore all of it, see `ENT:CaresAboutVehicleDanger()`.

### "inform_handler"
Manages sharing enemy position and relation with allies.
- `self.InformRadius` defines the enemy information sharing distance

### "trancebreaking_handler"
Hacky fix to old terminator nextbot tasks often overthinking paths.
If a bot is damaged, and has been thinking about a path for more than 4 seconds...
1. All their movement tasks are stopped.
2. if they have the generic task, "movement_backthehellup", it's started, otherwise "movement_handler" is started.

### "movement_handler"
***OVERRIDE THIS!!!***
This is the "okay what do i do next" state of your bot, all other tasks should loop back to here

### "movement_wait"
Very simple task that waits for data.time, or 0.1-0.2 seconds

### "movement_waitforenemy"
Simple task that waits until the bot has a valid enemy, then starts movement_handler

### "movement_followtarget"
Simple task that follows `self.Target`, if it's valid.

### "movement_backthehellup"
An extremely useful task, makes the bot run away from it's current enemy.

### Moving without A*
backthehellup doesn't path, it picks an area two steps out, `GotoPosSimple`s there, then picks again.
Your own tasks can do the same.
```lua
local area, pos = myTbl.PickSimpleGoal( self, myTbl, myNav, function( area )
    return -area:GetCenter():DistToSqr( goalPos ), area:GetCenter() -- highest score wins, return nothing to skip
end )
```
`ENT.GetSimpleGoalAreas( myNav )` gives you the areas themselves, if you want to choose differently.

### Running around pits, ENT:SimplePathTo
`GotoPosSimple` runs in a straight line, even when there's a pit in the way.
`SimplePathTo` takes the same arguments, but runs around it.
```lua
ENT.SimplePathSettings = {
    range = 1600, -- only start routing when the goal's this close
}

-- every think, while chasing
myTbl.SimplePathTo( self, myTbl, enemyPos, 35, true )
```
It finds a short A* route on foot, pulls a string through it, and runs at each corner.
It's cheap enough to rebuild every half second, so it keeps up with a moving enemy.
When the navmesh says it can run straight there, it does, and doesn't search at all.
Until there's a route, or when there's no way there on foot, it runs straight too, same as `GotoPosSimple`.

When a new search fails, it keeps running the old route, as long as that still ends near the goal.

`myTbl.IsOnSimplePath( self, myTbl )` is true while it's running a route, not straight at the goal.
`myTbl.SimplePathDistanceLeft( self, myTbl )` is how far it has left to run, around corners. Measure progress with it, a route can lead away before it leads there.
Every setting, and its default, is at the top of [simplepaths.lua](lua/entities/terminator_nextbot/simplepaths.lua).

`myTbl.CanGoStraightTo( self, myTbl, pos )` is the check it runs, a raycast over the navmesh, through its connections. Its second return is where the line fell off the edge of the navmesh, if it did.
`myTbl.CanWalkLineTo( self, myTbl, pos )` is only its middle line, right up to pos, uncached. Paths use it when their goal moves on, to catch the way to the next one cutting across a hole.
`myTbl.IsAboutToRunOffCliff( self, myTbl, pos )` probes past that edge with a few hull traces. A wall isn't a cliff, nor is floor within `JumpHeight`, they could jump back up.
Non-fodder bots, and fodder with `HasBrains`, use it while moving, they slow to a walk when a cliff is closer than they can stop.
`ENT.CliffLookAheadMul` (2) is how many stopping distances ahead they look, stopping from the speed they want, not the speed they are going.

`terminator_simplepath_debug 1` draws the routes, with `developer 1`.
- Green is the string. Dark green is an old route it kept, because the latest search failed.
- Cyan is running straight, because it can. Yellow is still searching, red is no route, running straight anyway.
- Above the bot's head, how the last search went, and how many connections it checked.

`terminator_straightline_debug` draws `CanGoStraightTo` checks, with `developer 1`. Any bot's, not just ones running `SimplePathTo`.
- `1` is for watching a horde, one line per check, from the bot to where it asked about. Green when it can go straight, red when it can't.
- `2` is for debugging the check itself, every line it tries: the middle one, one either side our half width out, and the short sideways walks finding where those start. It tries them all, even after one says no.
  - Green along the floor as far as a line got, with a small cross at every area crossing. Steps show as short vertical lines.
  - Red from where it fell off to where it was going, with a big cross where it fell off.
  - "other floor" at the goal means the line got under them, but they're up on an overpass, or down under one.
  - Cliff probes, down from past the edge. Green hit floor, orange is a wall, red found nothing, a cliff.


## Finding a spot nearby, ENT:findValidNavResult

A*, but hunting for the best spot nearby, instead of a path to a spot you already know.  
Wandering, finding cover, getting away from an enemy.

```lua
-- run from the enemy, but stay out of the water
local function scoreFunc( data, fromArea, toArea )
    if toArea:IsUnderwater() then return 0 end -- 0 or less, and the search won't go through it
    return toArea:GetCenter():Distance( data.enemyPos ) -- further from the enemy scores higher

end

local data = { enemyPos = self.EnemyLastPos, blockRadiusEnd = true }
local pos, area = self:findValidNavResult( data, self:GetPos(), 2000, scoreFunc )
if pos then
    self:SetupPathShell( pos )

end
```

It spreads out from the start, highest scores first, and returns the best scoring area's center, and the area.  
`scoreFunc( data, fromArea, toArea )` scores each area as it's reached. `data` is handed to it as is.

- **Return `math.huge`** to stop right there, and take that area.
- **Without `data.blockRadiusEnd`** it takes the first area it reaches past the radius, and the third return is `true`. Good for "get away from here".
- **Ladders** are walked through, they just copy the score of the area before them. Only with `ENT.CanUseLadders`.
- **It gives up** after 600 areas, and returns the best so far.

<details>
<summary><b>Advanced</b> · <i>outside a bot, terminator_Extras.FindValidNavResult</i></summary>

The bot method is a wrapper. Gamemodes and other addons can call the real thing.

```lua
local pos, area, escaped, closedIds = terminator_Extras.FindValidNavResult( {
    data = data,
    start = startPos, -- a Vector or an area
    radius = 2000,
    scoreFunc = scoreFunc,
} )
```

Optional fields, with their defaults:
- `maxOperations = 600` - areas checked before settling for the best so far
- `noMoreOptionsMin = 8` - areas checked before it can stop for running out of options
- `canUseLadders = false`
- `yieldPerAdjacent = false` - yield for every neighbour too, for bots with tiny coroutine budgets
- `startArea` - when `start` is a Vector, begin here instead of the nearest area to it

It yields when called from a coroutine, so call it from a bot's coroutine, or your own.

</details>


## Looping over navareas

```lua
local areasFoundAt = SysTime() -- before you fetch the areas
local areas = navmesh.Find( pos, 2000, 50, 50 )

for _, area in ipairs( areas ) do
    coroutine.yield()
    if not terminator_Extras.fastAreaIsValid( area, areasFoundAt ) then continue end
    -- area is safe to use
end
```

On big maps, `IsValid` on a navarea is slow, about 20µs on a 72k area navmesh.  
A loop over a few thousand areas spends most of its time just checking them.

`fastAreaIsValid` skips the check when no navarea was created or removed since `areasFoundAt`.  
Something changed, or no `areasFoundAt`? It does a real `IsValid`.

**Notes:**
1. Take `areasFoundAt` *before* you fetch the areas. Taken after, an area removed in between gets through.
2. Keeping the areas for later? Keep `areasFoundAt` with them.
3. Areas made by `navmesh.CreateNavArea`, removed by `:Remove()`, and so on, are seen from any addon.  
   Editing with `nav_edit 1` turns the fast path off.  
   The one thing it misses is `nav_generate` or `nav_load` typed into console with `nav_edit 0`. Run `term_rebuildnavregions` after those.
4. `terminator_Extras.NavAreasChangedSince( time )` and `NavConnectionsChangedSince( time )` are there for caches of your own.  
   See [terminator_navchanges.lua](lua/autorun/server/terminator_navchanges.lua).
5. `hook.Add( "terminator_navmesh_changed", "me", function( pos, areaId ) end )` says where it changed, and the area. Both are `nil` when it's the whole navmesh.  
   It runs for every edit, and patchers make hundreds at once, so only note the spot down in there.
6. Looping over an area's neighbours a lot? `terminator_Extras.SharedAdjacentDatas( area )` keeps them, asking the engine costs about 64µs on that navmesh.  
   Every bot shares the list, so don't change it. See [navsearch.lua](lua/entities/terminator_nextbot/navsearch.lua).


## Implimenting a custom brain

Small snippet from the `terminator_nextbot_csoldier` NPC

```lua
ENT.MyTasksReplaceBase = true
ENT.MyTasks = {
    -- the terminator's, true keeps them
    ["enemy_handler"] = true,
    ["shooting_handler"] = true,
    ["awareness_handler"] = true,
    ["reallystuck_handler"] = true,

    ["inform_handler"] = true,
    ["movement_wait"] = true,
    ["movement_getweapon"] = true,
    ["movement_followtarget"] = true,
    ["movement_backthehellup"] = true,

    ["soldier_meleeattack_handler"] = { -- simple task that triggers the bot's TermSoldier_Melee special action
    --- brain continues below
```
The list starts empty, all the desired tasks are kept, and the new brain continues below.


## Examples and final custom brain thoughts

These other projects make great use of all terminator systems aswell.
See the [Nextbot Zambies](https://github.com/StrawWagen/nextbot_zambies) repo
The [Hunter's Glee](https://github.com/StrawWagen/hunters_glee) repo
And the `terminator_nextbot_csoldier` NPCs inside this base

When you're reverse engineering the above examples
#### Make sure you take special note of how...
1. They manage paths, (or avoid managing, with self:GotoPosSimple)
2. They return the brain back to the generic "movement_handler" task for simpler logic flow
    (I didn't do this enough for the terminator brain, big mistake!)
3. They all fully utilize `ENT:StartTask( taskName, taskData or nil, taskStartReason )`
    (start reasons exist for easy debugging of logic flow with `term_debugtasks 1`, thanks [l4d2 ai design doc](https://steamcdn-a.akamaihd.net/apps/valve/2009/ai_systems_of_l4d_mike_booth.pdf))
4. All the movement tasks start with `movement_`, because ai logic in the code expects moving tasks to start with it.
5. They sometimes use `BehaveUpdatePriority` callbacks to bail path calculations and not just stand there when someones shooting them!
6. They use the fickle `ENT:findValidNavResult` function to find navareas, to path to, in wandering routines, and more! (more info above)
7. They call `coroutine.yield()`... seemingly everywhere, but not too much?
    (The placement of coroutine_yields is usually honed with the `term_debug_worstyieldcosts` and `term_debug_overbudgetyields` commands)
8. They put all big actions inside MySpecialActions, so players driving the bots can trigger them too.
9. They loop over navareas with `terminator_Extras.fastAreaIsValid`, not `IsValid`. (more info above)

*But most importantly...*
### have fun!
