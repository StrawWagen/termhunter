# The Slop Hole

How to work in this codebase, for AI agents.
Read [README.md](README.md) and [CONTRIBUTING.md](CONTRIBUTING.md) first.
Building your own bot on the base, not changing it? "AI-written PRs", "Challenge your own code", "Naming bots", "Tuning and variants", "Extra models", "Tasks", "Taking over who it fights", "Enemies, not an enemy" and "Hot loops" still apply to you, the rest is mostly about PRs here.

Most slop isn't bad code.
It's confident code built on a guess, and changes nobody asked for.

---

## AI-written PRs

What an agent writes is low effort by default.
It has never played the game, so it can't know what the change is like to experience.
Its first draft will happily build a complicated system, with no thought for how it fits with everything else, here or in other projects.

A good AI-written PR has been tested to death, in game, by a person who doesn't trust the agent's output.
Every draft gets challenged, the first, the second, the third, the fourth.
These are the questions to challenge it with, learned cleaning up Glee's night vision goggles:
- What does this copy, and why was the original built that way?
- Would a shared base be worth it, is there a next one coming?
- Is the faithful version worth what it costs? What would play just as well, cheaper?
- Has anyone designed how this looks and feels, or did it just come out that way?
- What else does this touch, here and in other projects?
- Does this elegantly solve an odd shape of logic in the project?

Keep the PR small, and about one thing.
Your contributor owns the PR, and should understand every line in it.
Most questions are theirs to answer.
Questions only the maintainer can answer, like whether an idea fits, are what a draft PR is for.

---

## Challenge your own code

Before you say it's done, go back over it as if someone else wrote it, and you don't trust them.
Open the files and read what's there, not what you meant to write.

Everything in here was learned the hard way, so it's what to test your code against.
Read each section that applies again, now there's code to hold it up to, and look for where yours breaks it.

Every time:
- [AI-written PRs](#ai-written-prs), the questions
- [Investigate before you build](#investigate-before-you-build)
- [Stay in scope](#stay-in-scope)
- [Verify](#verify)

When it touches them:
- Anything that fights: [Enemies, not an enemy](#enemies-not-an-enemy), [Taking over who it fights](#taking-over-who-it-fights)
- Tasks: [Tasks](#tasks), [Reasons](#reasons)
- Anything two kinds of bot could use: [The shared brain](#the-shared-brain)
- Anything that runs often: [Hot loops](#hot-loops)
- A new bot, or a variant: [Naming bots](#naming-bots), [Tuning and variants](#tuning-and-variants), [Extra models](#extra-models)

How to go about it:
- **Answer with a file and line.** "Looks fine" means you didn't look.
- **Fixed something? Go again,** until a pass finds nothing.
- **Tell your contributor what you couldn't check,** and what to try in game.
- **Found a lesson that isn't in here? Raise it.** It goes in the section it belongs to. A new section gets a line here too.

---

## Investigate before you build

- **Check whether it already exists.** `terminator_Extras` is big, and the helper you're about to write is often already on it.
  Grep for it before designing anything.
- **Never fully trust a name or a comment.** Read the function, and what it calls.
- **Find every call site before changing a signature.**
- **Other people's bots and addons build on this base.** Glee, the zambies, the homeless and other people's bots.
  Renaming an `ENT:` function, a `terminator_Extras` function, a task or a hook breaks them, and grep can't find those callers.
- **Fixes go in the base, not one bot.** A fix in the zambie brain only helps zambies, and every future bot has to know to copy it.
- **`terminator_nextbot_base` isn't used on its own.** Only `terminator_nextbot` builds on it, and it's to be folded into `terminator_nextbot` eventually.
  Put new code in `terminator_nextbot`, never build on `_base`.

---

## Naming bots

- **Start every bot class built on the base with `terminator_nextbot_`.** Even one that lives in another addon, like `terminator_nextbot_bcsoldier`.
- **`PrintName` is what players see, in the killfeed too.** It's not a label for telling variants apart in the code, the class name does that.
  `RegisterNPC` puts it in the NPC list, and that's where GMod gets the name for the killfeed and the undo message.
  A variant players shouldn't tell apart gets no `PrintName`, it inherits its base's.
  Glee's rescue heli got a variant that doesn't rescue, and the killfeed said "The Rescue Heli, No Rescues".

---

## Tuning and variants

- **A tuning table other files hold is made with `terminator_Extras.TuningTable`.** Built fresh, saving its file makes a new table, and every file holding the old one keeps reading it. Changing the dropship's hang height did nothing until it was.
- **What a variant tweaks is an `ENT.` variable on the base class, read off the entity, no fallback.** `ENT.RunSpeed = 650` on the base, `ent.RunSpeed` where it's used, the variant sets its own. See What a variant tweaks in Brutal Combine's `terminator_bcstrider.lua`.
  Not `ent.RunSpeed or cfg.runSpeed`, two homes for one number. Everything else stays in the body's tuning tables, every one of the class's.
- **A table on `ENT` is copied onto every bot, and merged into child classes, key by key, all the way down.** Neither the bot nor the child has the table you wrote. A child that replaced a task would get its parent's callbacks back.
  To share one table, keep it off `ENT`, or read it from the class's stored table with `terminator_Extras.GetAllBaseClasses`, like `MyTasks`, `MyClassTask` and `MySpecialActions` are.
- **An `ENT.` variable is the class's, never written on one bot.** Saving the class's file merges `ENT` over every bot already out. Hunter's Glee's infernal skeleton rolls its speeds in `Initialize`, and an autorefresh resets them. What changes on one bot lives in its own state table.

---

## Extra models

- **`MyExtraModels` is the config table.** Each model, `pos`, `ang` and `scale` is written in its entry, not in locals beside the list.
  The list is where someone goes to see what's stuck on the bot, an entry that's `draw = drawSpeaker( where )`, built in a loop from a table of spots, has them reading three places to learn there's two speakers.
- **A `draw` that places the prop itself reads the entry back off the prop.** `prop:GetLocalPos()` and `prop:GetLocalAngles()` are the entry's, set right before `draw` runs.
- **A named function, a loop, or a local holding a number, has to earn it.** Shared by entries that would otherwise copy it, needed outside the list, or too long to read inline, like a head that sings, dances and fires lasers.

Learned on Brutal Combine's skibidi strider, a G-Man head and a toilet over a strider's hidden hull:
- **Only nextbots attach `ENT.MyExtraModels` themselves.** Anything else, a big vehicle, a prop, attaches it in its client `Initialize`, and again in `OnReloaded`, see Hunter's Glee's `glee_heavyturret`.
- **Never stick an extra to a bone that's been scaled down to hide it.** Its offset scales with the bone, and lands on the bone's pivot. Place it off something unscaled in `draw` instead.
- **A `draw` reading its parent's bones calls `SetupBones` on the parent first.** Extras can draw before what they're on, and get last frame's bones, a strider at a run left its toilet behind.
- **A pulse on top of the entry's `scale` goes in a render matrix, `prop:EnableMatrix( "RenderMultiply", m )`.** The system only sets the model scale when the entry's changes, a `SetModelScale` of your own is never undone, and the entry's scale is lost under it.
- **An extra is lit, culled and LODed from its own origin and its model's own size.** A head drawn far from its model's origin, or a bone scaled up, sat in shadow, vanished at the screen's edges, and lost its face flexes at a distance, no lipsync.
  Sample the light where it's drawn, Brutal Combine's `ENT.LightModelsAt`, `render.SetLightingOrigin` didn't move it. Give it `SetRenderBounds` big enough, and `SetLOD( 0 )`.

---

## Tasks

- **The runner is the shared brain's tasks hemisphere, [sv_tasks.lua](lua/terminator_sharedbrain/sv_tasks.lua).** Shared with the big vehicles, a change there reaches every bot, and the strider. `taskoverride.lua` is only the terminator's fit for it.
- **Switch tasks with `TaskCompleteInto`, or `TaskFailInto`,** handing it the running task's own data. Not a `TaskComplete` then `StartTask` pair, a pasted task name there ends the wrong task, or none.
- **What happens because of how a task ended belongs in its `OnComplete` and `OnFail`.** Many tasks still do it inline, a different follow up for each way they fail, at every call site. That's for a rewrite to move, don't copy the pattern.
- **On an npc, `self:TaskComplete` and `self:TaskFail` were the engine's.** The NPC metatable has schedule functions by those names, and Entity's `__index` looks there before the entity's table. The strider's and the gunship's switches never ended the task they left, both ran. The runner wraps the two while any npc runs tasks, the IsNPC hack's way, see Npc bodies in `sv_tasks.lua`. Any other name a hemisphere shares with an engine metatable errors at load, see The shared brain.
  Which entities get the wrap is decided by their metatable being NPC's, not by `IsNPC`. The engine's `IsNPC` said false for the strider during its `Initialize`, it never registered, and the wrap never went in.
  A switch that leaves the task it ended still running errors, naming the function that ran, see `endInto`.
- **Handlers define the state, movement tasks react to it.** A `_handler` like `enemy_handler` reads the world and leaves what it found on the bot. It never starts or kills a movement task.
  Each movement task checks the state it cares about, and switches itself. A handler that needs to tell other tasks something does it with `:RunTask`.
- **Handlers start on spawn and never stop,** `StartsOnInitialize`. One that can't act right now asks, it isn't switched off.
  A plan for the strider kept a list of handlers to end while a dropship carried it, so it wouldn't shoot folded up. Every new handler had to be added, a variant's wasn't in it, and playing dead got missed.
  It only needed one function saying whether it can fight right now, read off state it already had. Not a flag tasks set and clear either, one way out forgets to clear it, and it never shoots again.
- **The terminator's tasks aren't a template.** They're years of fixes piled on each other. Don't copy their shape, and don't build a layer of your own on top of the runner either, plain task tables are enough.
  Newer brains worth reading first:
  - The infernal skeleton, Hunter's Glee's `lua/entities/terminator_nextbot_infernalskeleton.lua`. Small, the whole shape in one file.
  - The zambie, the zambies addon's `lua/entities/terminator_nextbot_zambie/shared.lua`. Its `MyClassTask` tells the other tasks things with `:RunTask`, `ZambOnGrumpy` and the like.
  - The combine soldier, `terminator_nextbot_csoldier`. The same shape, bent where squads needed it.
- **A bot's tasks are `ENT.MyTasks`, by name,** on top of its base's, see the README. You can read what a bot runs, keep it that way.
  A hemisphere's task goes in by name too, `["inform_handler"] = terminator_Extras.SharedBrain.InformHandler`, it doesn't slip in from the include. "Added unless the brain has its own" hides what a bot runs.
- **A brain of its own sets `MyTasksReplaceBase`,** and names what it keeps. Otherwise every task the terminator gains later has to be turned off in it.
- **Want a task your base replaced or dropped? Name the class that has it,** `["enemy_handler"] = "terminator_nextbot"`.
  Don't have the base keep a task it never runs, or split the base in two to get past it.
  The homeless has an `enemy_handler` of its own, its beast wants the terminator's. The plan was a new base class and 1000 moved lines, for want of one string.
- **`MyClassTask` isn't for movement.** It's for adding to what a class does without `BaseClass.Method` chains.
- **`DoCustomTasks` is deprecated.** It still runs, for other people's bots, see `deprecatedhelpers.lua`. Every task built inside one function shares Lua's limit of 60 outside locals, a third party bot had to move code around to fit.
- **Anything that yields can come back to a different world.** The enemy's someone else, or gone, or the task that was running has ended. Check again after every yield, before using what you read before it.
  Set what a slow answer is for before the yield, and the old answer sits there looking like the new one's. The strider noted the new spot, yielded working out how to get in, and would have gone by the last building's way in till it was done.
- **Only start tasks the bot has.** Starting one it doesn't errors, it'd go active with nothing behind it, and a movement task that never runs never hands over to the next.

### Reasons

The reason you hand a task switch is what `term_debugtasks 1` prints, and what `+use` on the bot dumps as its history.
It's how a person works out what a bot was thinking, from the log alone. A vague one wastes a whole test.

- **Say why it switched, not what it's doing now.** The task's name already says that.
  "it's looking round" on a search says nothing. "got to where i last saw them, they weren't there" does.
- **It has to be true every time it prints.** Before writing one, list every way the code gets to that line.
  The strider's search said "they're not where it last saw them" when it had only got stuck on the way there.
- **One reason for several causes hides the one you're after.** Give each cause its own.
  A strider quit hunting with "nobody about". It could have timed out, looked everywhere, or thought they were dead, and the log couldn't say which.
- **Write the reason where the decision's made.** Whatever flips the flag knows why it flipped it.
  A picker further on, reading `if self.tooDangerous`, can only guess which of three things set it.
- **Falling to the bottom of a list isn't a reason.** The task it left stopped applying, say why that did.
- **A task that's done knows best.** Handing over to `movement_handler`, its reason prints first, then the handler's picks something and prints another.
  When the second's generic, the real one is the line above it.
- **`TaskCompleteInto` prints its reason twice,** once ending the old task, once starting the new one. It has to make sense for both.
- **Starting a task with no reason errors, ending one doesn't.** `TaskComplete` and `TaskFail` print `nil`, so give them one anyway.
- **Complete or fail is the outcome.** `OnComplete` or `OnFail` runs, then `OnEnd` either way. Cleanup that always has to happen goes in `OnEnd`.
- **Numbers help when a threshold decided it.** "not seen for 90s" beats "gave up".

---

## Taking over who it fights

- **Weigh it with `ENT:ScoreEnemy`, or take it over with a task's `PickEnemy`.** Your own tasks do the attacking? `["shooting_handler"] = false`. The README has all three.
- **Never a `ShouldBeEnemy` that's always false, with a memory of your own beside it.** The imposter nextbot did that to keep the base from fighting its tasks.
  It rebuilt sight, sightings, target picking, `ai_ignoreplayers` and hearing footsteps, and got none of what the base has learned, it sees through cloaks.
- **The alerter hears for every bot,** footsteps too. Read `validSoundHint` and `lastHeardSoundHint`, don't poll for sounds.
- **Everything shared asks `GetBrainEnemy`, not `GetEnemy`.** On an engine npc, `GetEnemy` is who its engine picked, a gunship's can be a rocket.
- **What it knows about its enemy is already on its table, read that, not the enemy.** `enemy_handler` leaves it there every think:
  `IsSeeEnemy`, `DistToEnemy`, `EnemyLastPos`, `LastEnemyShootPos`, `LastEnemySpotTime`, `EnemyLastMoveDir`, `NothingOrBreakableBetweenEnemy`. `GetLastEnemyPosition( ent )` for anyone else it remembers.
  `enemy:GetPos()` is only for when nothing else will do, like something it can see right now that has to hit.
  It's a cheat, the bot knows where someone went behind a wall. And it errors, an enemy can be removed between the think that read them and the task that moves.
  Brutal Combine's gunship flew at its target's own `GetPos`, and broke the moment they were removed.
- **`ShouldBeEnemy` is the gate.** Bots override it to veto someone, so finding or keeping an enemy always goes through it. `CouldBeEnemy` skips whether it's noticed them, it's only for what doesn't care, like a strider's feet.

---

## Enemies, not an enemy

The best bots fight whoever's there, not one person at a time.
Two people peeking out of one house are one problem, and a bot that starts over for each of them never gets anywhere with either.

- **What a bot works out is enemy agnostic, unless it's learning how one specific enemy behaves.** How dangerous it is over there, whether it fits in that building, which windows it's looked in, that digging there didn't work. None of that is about who.
  Learning that this player always runs left, or has been the one hurting it, is about who, so that's kept per enemy.
- **Keep it by place, or by time, never by who.** It goes stale when they're somewhere else, or it's old. Someone new in the same spot is the same spot.
- **A new enemy isn't a reset.** `if target ~= data.target then` with a list of things to clear under it is the smell. Ask of each one, is it wrong now, or only about somebody else?
- **One enemy dying, or being forgotten, doesn't end it either.** Not while someone else is still in there.
- **Try it with two people.** Have them take turns peeking, and have one leave while the other stays. One person testing it never shows this.

Learned on Brutal Combine's strider. It worked out a house, its windows, and the sides it had been round, all for one player.
A second one peeking wiped the lot, every time, so it never got past the first side.

---

## The shared brain

```lua
-- terminator_bigvehicle_base.lua
SharedBrain.Include( ENT, "allies" )
ENT.InformRadius = 20000
```

- **Every bot behaviour the terminators and the big vehicles both have is a hemisphere of `terminator_Extras.SharedBrain`,** one file each in [terminator_sharedbrain/](lua/terminator_sharedbrain/). Tasks, the ai convars, hearing, allies, informing, what it can break through, enemies, special actions.
- **A base includes each hemisphere it uses, and everything it does to fit that hemisphere sits directly under that include.** Its numbers, its overrides, its tasks. Reading a base top to bottom says which hemispheres it has, and how each one's wired in.
- **A new shared behaviour is a new hemisphere, not a new autorun file.** A world system stays a library of its own, state every bot shares, or hooks on the world, eg the alerter, the heat map, surface points, routes, paths.
- **A class's own method wins.** Include copies the hemisphere's methods onto the class, but never over one the class defines itself. Moving a method into a hemisphere means deleting the class's copy, or the old one keeps running.

---

## Documenting functions

```lua
--[[------------------------------------
    Name: ENT:TaskCompleteInto
    Desc: Completes the running task, and starts another in its place.
        The task ended is the one data belongs to, so it can never be the wrong one.
    Arg1: table | data | The running task's own data, the second argument of its callbacks.
    Arg2: string | task | Task to start.
--]]------------------------------------
```

- **The terminator's format, for every function, new code too.** Not the short `--[[---` with `@desc` and `@param`, older work has it, it moves over as each function's documented.
- **Write each one by reading the function,** what it calls and who calls it, a few at a time. That's the review, a doc that's hard to write honestly is a bug. Never convert docs in a batch.
- **The name says where it lives.** `ENT:` for what anything running tasks has, the strider and the gunship included, `NEXTBOT:` only for what only the nextbots have, `terminator_Extras.X` for the rest.
- `ArgN: type | name | what it's for`, `RetN: type | what it is`, eg `Ret1: bool | Whether it's running.`, nothing after the last bar when the name says it all.
- **A section header is the same bar,** with a title instead of `Name:`, and a line or two on what the block's for.

---

## Stay in scope

- **Touch only what your change needs.** Plenty of older code predates these rules.
- **Clean up what your own change made redundant.**
- **Raise bugs you find, rather than fixing them on the side.** With a file and line.

---

## Verify

- **Lint with `glualint`, not editor diagnostics.**
- **Autorefresh works, bots and their subclasses included.** Save, and the running bots pick it up.
  Numbers that don't move after a change usually mean the refresh failed. Check the file saved, and look for a Lua error on reload.
- **Never use `vector_origin`.** It's one shared Vector, and anything anywhere can mutate it. Make a local `Vector( 0, 0, 0 )`.

---

## Hot loops

Lua is fast. Engine calls often aren't.
Bots spend their time in a few hot loops: A*, area searches, scans of nearby entities.
In practice, the big speedups come from caching engine work, not from cleverer logic.

### Measure first

- **The `term_debug_` convars in the README are the tools.** Each prints its report when turned off.
  `term_debug_pathsteps` breaks down path building, the yield trackers find which yields hold the cost.
- **Divide time by work.** A few Lua table operations cost well under 1µs.
  If a loop body costs 10x more than its Lua explains, an engine call in it is expensive.
  If the cost grows with map size, the engine call is scanning.
- **Time each engine call in the loop on its own, on the real map.** It's usually where the answer is.

### Engine calls that have bitten

On a 72k area navmesh:
- `IsValid` on a navarea, about 22µs.
- `CNavArea:GetAdjacentAreas`, about 400µs. Same for `GetAdjacentAreaDistances`.
- The Lua around them, about 1µs.

Caching neighbour lists made A* about 15x faster per step.

### Cache engine results in Lua

- **Navarea validity:** `terminator_Extras.fastAreaIsValid( area, areasFoundAt )`, see the README.
- **Anything else about the navmesh:** stamp your cache with `SysTime()`, and rebuild it when
  `terminator_Extras.NavAreasChangedSince( stamp )` or `NavConnectionsChangedSince( stamp )` says so.
  They're fed by wrapping the navmesh functions themselves, in [terminator_navchanges.lua](lua/autorun/server/terminator_navchanges.lua), so every addon's edits count.
- **Shared caches hand out copies.** `terminator_Extras.tableCopySimple`, and treat the entries inside as read only.
  Like `adjacentAreasSkippingLadders` in [pathoverrides.lua](lua/entities/terminator_nextbot/pathoverrides.lua).
- **Give caches a lifetime**, so memory stays bounded.

### Then the logic

- **Path cost penalties are the design.** Bots avoiding heat, drops and cramped areas is what makes them feel smart.
  Don't cap or skip them to make A* cheaper.
- **Limits counted in iterations or yields go stale** once each one gets cheaper. Re-tune them, or count time instead.
- **One change at a time**, re-measured against the same setup.
