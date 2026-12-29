# Interrupts plan

One table per class says what can pull a bot off what it's doing, in order, and what it does instead.
Each task says what it lets in.

```lua
ENT.MyInterrupts = {
    {
        name = "sound",
        kind = "distraction",
        task = "movement_followsound",
        reason = "i heard something",
        ShouldInterrupt = function( self ) return self:validSoundHint() end,
    },
}

-- on a task
InterruptedBy = { distraction = true, door = false }
```

That's a whole new system. Every task that lets distractions in reacts to it, no task gets edited.

Every brain here built its own way of doing this. The terminator copied it into 19 tasks.
Bashing doors, beating up cars, reacting to sounds, it's almost the same in every single one.

What it has to do:
- Adding a new system doesn't mean editing 19 tasks.
- You can read how it'll play out in one place, and direct it from there.
- It survives inheritance.
- **It fits everything.** The odd cases are what it's for, not caveats to work around. A plan that leaves one out isn't finished.

Nothing here is built. Everything's from reading the code, or comparing it on paper, nothing's been seen in game.
Line numbers are from 29 Dec 2026, the csoldiers' from a working copy with changes in it.

Before proposing a different shape, read [Dead ends](#dead-ends) at the bottom. Some were turned down, the rest were killed by something in the code.


## What's there now

### A switch, step by step

1. A task's `BehaveUpdateMotion` runs, once per loop of the motion coroutine. It walks its path, then goes down a long `elseif`.
2. Something in there's true. It calls a helper, or writes the switch out itself, `TaskComplete` then `StartTask`.
3. The old task ends, `OnComplete` or `OnFail`, then `OnEnd`, then its path plan's released, `endTask` in [sv_tasks.lua](lua/terminator_sharedbrain/sv_tasks.lua).
4. The new one starts, `OnStart`. It's last in the list, so it gets its first go inside the same `RunTask`.
5. Some tasks tidy up after their `elseif`, not in `OnEnd`, see Lessons.

From outside the motion coroutine it's different, and by hand each time:
`KillAllTasksWith( "movement" )`, `StartTask`, then `RestartMotionCoroutine`, [aicore.lua:46](lua/entities/terminator_nextbot/aicore.lua#L46).
The restart's because the old task could be halfway through a path search. Without it, that search finishes, and carries on inside a task that's over.

### What's repeated

In [the terminator's shared.lua](lua/entities/terminator_nextbot/shared.lua), 26 movement tasks, about 180 `StartTask`s.

| Check | Tasks | What it calls |
|---|---|---|
| Weapon | 19 | `canGetWeapon`, `getTheWeapon`, [weapons.lua:1202](lua/entities/terminator_nextbot/weapons.lua#L1202) |
| Enemy | 14 | `EnemyAcquired`, [shared.lua:1651](lua/entities/terminator_nextbot/shared.lua#L1651) |
| Intercept | 13 | `interceptIfWeCan`, [shared.lua:1555](lua/entities/terminator_nextbot/shared.lua#L1555) |
| Locked door | 12 | `CanBashLockedDoor`, `BashLockedDoor`, [shared.lua:1621](lua/entities/terminator_nextbot/shared.lua#L1621) |
| Hated vehicle | 10 | `beatupVehicleIfWeCan`, [shared.lua:1580](lua/entities/terminator_nextbot/shared.lua#L1580) |
| Getting hurt | 10 | `getLostHealth`, `inSeriousDanger`, a different answer in nearly every one |
| Sound | 8 | `validSoundHint`, then `movement_followsound`, written out each time |
| Curious | 5 | `awarenessUnknown[1]`, then `movement_understandobject`, written out each time |
| Placeable | 4 | `WeaponIsPlacable`, then `movement_placeweapon`, written out each time |

What differs is what a task allows, and when. Doors go from 350 units to 4000, search only wants valuable sounds, stalking only intercepts while it's hidden.

### Everyone doing this job

| Who | How | Moves? |
|---|---|---|
| Terminator | copied into each task, `EnemyAcquired` gathers some | yes |
| Csoldiers | tasks notice, `TermSoldier_Decide` picks by a `why`, [csoldier shared.lua:1264](lua/entities/terminator_nextbot_csoldier/shared.lua#L1264). Orders and grenades by hand | what's the same in every task moves, `Decide` stays for tasks that are done |
| Zambies | tasks switch themselves, `EnemyFound` and priority thinks restart by hand | yes |
| Spirit, spiritelite, boomerelite | by hand, some of it on their allies | yes |
| Homeless beast | priority thinks in most tasks, on how angry it's got since the task started | yes |
| Jerminators, realistic | a strike starts `movement_followenemy` on every striker, no restart | orders |
| Strider | `pickTask` and `switched`, [sv_stridermovement.lua:70](../brutal_combine_units/lua/brutalcombine/strider/sv_stridermovement.lua#L70), a stand in till this exists | yes, first |
| Gunship | `boiledOver`, the first line of 5 tasks | yes, second |
| Dropship | nothing interrupts it. Its crate orders other bots about | orders |
| Rescue heli | `timeToGo` in 2 tasks | can stay |
| Supercop, infernal skeleton, homeless, you, yourself | a few tasks each, they only end themselves | can stay |


## Interrupt, or the task's own business

**Same answer whichever task it's in, it's an interrupt.** A locked door, a sound, a grenade, an order.
**The answer depends on the task, it's the task's.** Arriving, no path, how flanking reacts to getting hurt.

A task's own endings stay where they are, `TaskCompleteInto` and `TaskFailInto`.


## The shape of it

### How it runs

1. The runner's about to run a movement task's `BehaveUpdateMotion`. The task has `InterruptedBy`, so it goes down the table first, top to bottom.
2. Does the running task let this one in? By name first, then by kind. No is a table lookup, nothing gets asked.
3. `ShouldInterrupt`. It only reads.
4. If the task put a function in `InterruptedBy`, that gets the last word.
5. The first that gets through picks its task. The old one hears `OnInterrupted`, then `OnEnd`, and the new one starts.
6. Nothing gets through, the task runs like normal.

It's in `RunTask`, so nothing has to call it. Terminators, big vehicles, and bodies with no coroutines all go through there.
It runs before a new task's first go too, so a task that shouldn't have started never gets to do anything.
`RunTask` runs each task name once a call, so interrupts can't chase each other forever in one go.

No `InterruptedBy`, and none of this happens. That's how bots move over one task at a time.

### An entry

| Field | What it's for |
|---|---|
| `name` | what tasks, children and the debug dump call it |
| `kind` | `"fight"`, `"errand"`, `"distraction"`, whatever a brain needs. How a new one reaches tasks that have never heard of it |
| `ShouldInterrupt( self, data )` | is it happening? `data` is the running task's. A second return, the door, the gun, gets handed to everything after |
| `task`, `reason` | what it starts. Skipped if the bot hasn't got that task, or is already in it |
| `TaskData( self, data, what )` | optional, the new task's data |
| `PickTask( self, data, what )` | in place of `task`, for one that chooses. Returns task, data, reason. Returns nothing, it's dealt with, and the table carries on down |
| `holds` | while it's true nothing under it gets in, even if the running task won't let it in |
| `urgent` | asked from the priority coroutine too, and whatever the motion one was halfway through is thrown away |
| `comesBack` | the running task is started again afterwards, if it has `ComesBack` |
| `cooldown` | seconds till it can interrupt again |
| `everyTask` | gets in unless the task says `false` |

### On a task

| Field | What it's for |
|---|---|
| `InterruptedBy` | `[name or kind]` = `true`, `false`, or a function handed `self, data, what` |
| `OnInterrupted( self, data, name, what )` | what pulled it off, for tasks that care |
| `ComesBack` | `true`, or a function that returns the data to come back with |

### The terminator's table

Top to bottom, this is the whole order.

| Name | Kind | Does |
|---|---|---|
| order | | `everyTask`, `urgent`, whatever it was told to do |
| weapon | errand | swaps to one it's holstered and carries on, or goes and gets one, `comesBack` |
| door | errand | bashes it |
| committed | | sees an enemy, but it's on a ladder or an expensive path. `holds`, does nothing else |
| enemy | fight | `PickFight`, today's `EnemyAcquired` |
| intercept | fight | `movement_intercept` |
| vehicle | errand | bashes it |
| placeable | errand | `movement_placeweapon` |
| sound | distraction | `movement_followsound` |
| curious | distraction | `movement_understandobject` |

Biginertia's seven checks become this:

```lua
["movement_biginertia"] = {
    InterruptedBy = {
        weapon = true,
        door = false,
        placeable = false,
        fight = true,
        vehicle = true,
        distraction = true,
        curious = function( self, data ) return not data.blockUnderstanding end,
    },
    ComesBack = true,
    OnInterrupted = function( self, data, name, what )
        local forget = name == "enemy" or name == "intercept" or ( name == "sound" and what.valuable )
        if forget then return end
        self.bigInertiaPreserveBeenAreas = data.beenAreas

    end,
    -- BehaveUpdateMotion, only the wandering's left
}
```

### Inheritance

Read off each class's stored table, root first, like `MyTasks`.
- Same `name`, replaces it where it stands.
- New name, needs `above = "sound"`. A base that hasn't got a `sound` is an error, it says so.
- `drop = true` takes one out.
- `MyTasksReplaceBase` starts it empty, those tasks went too.
- A child that replaces a task writes that task's `InterruptedBy` with it. The order's in the table, so that can't break.

`Tasks.Refresh` rebuilds it, so a save reaches every bot already out.

### Orders

```lua
bot:OrderTask( "movement_backthehellup_frompos", { BackupFromPos = pos }, "a crate's coming down" )
```

It leaves a note, and the `order` entry answers it on the bot's next priority pass.
Good for a second, then it's forgotten. A task that says `order = false` can't be ordered about.
Where `order` sits in a brain's table is what beats it.

`reallystuck_handler`, `trancebreaking_handler`, `StopMoving` and player control keep doing it by hand.
They're for when a task's broken, or something bigger than the brain is asking, nothing should be able to refuse.

### The csoldiers

What moves out of `Decide` is what's the same in every task: spotted enemy, a buddy's lead, heard something, hurt while holding, danger sounds, and the squad.

- **falling back.** The squad is, and it's not Fearless. A task it was already in, back up then regroup. One started since, straight to regroup.
- **not our turn to rush.** It's rushing, and it started with no push on. It votes, and holds, or closes in.
- **squad push.** There's a push on, and it can.

`thinkPush` and `thinkFallback` only set the squad's times then, nobody kills anybody's task.
Getting hurt is written down, and answered once.


## The odd cases, and where each goes

| Case | Where it goes |
|---|---|
| Holstered weapons, swaps and carries on | `PickTask` swaps it and returns nothing. Backing up lets in `weapon`, only if it's one it's holstered |
| Coming back after, with some of its data | `comesBack` on the entry, `ComesBack` on the task, filled into today's `AfterwardsTask` |
| Ladders, expensive paths | `committed`, it holds everything under it |
| The csoldiers' own expensive path check, [csoldier shared.lua:1624](lua/entities/terminator_nextbot_csoldier/shared.lua#L1624) | in what approachenemy lets in |
| `EnemyAcquired` is the whole choice of how to fight, and tasks that are done call it too | `PickFight` returns task, data, reason. The entry uses it, and so does a task that's done, `self:TaskCompleteInto( data, self:PickFight() )` |
| Doing it changes things, `BashLockedDoor` counts an attempt | `ShouldInterrupt` asks, `TaskData` and `PickTask` do |
| Who ended it matters, `movement_biginertia` | `OnInterrupted` |
| `movement_camp` asks about intercepts, and only gets bored faster | not an interrupt, it asks `interceptIfWeCan` itself, like now |
| `movement_search` circling a near sound | the answer depends on the task, it's search's. It only lets in valuable sounds |
| Two tasks trading places | `holds`, `cooldown`, and the dump shows it happening |
| Squad push, falling back | the squad's state is already the reason, entries read it |
| A rush that isn't allowed, started by anything | an entry, asked before its first go. The grenade's afterwards can't skip it anymore |
| Crates, `ZAMB_GetOutOfTheWay`, spirit orders, jerma strikes | `OrderTask` |
| Reacting mid think | `urgent` |
| Noticed in `OnDamaged` or a timer, answered later | the event writes it down, an `urgent` entry reads it |
| Measured from when the task started, the beast's anger, health lost | `ShouldInterrupt` gets the task's data |
| "Only while building a path", "only with no path" | the function in `InterruptedBy` |
| A redirect as a task starts, the beast's duel into a stalk | asked before its first go |
| The spirit leaping before it hides | `PickTask` leaps, the old think's thrown away before it can move again |
| Tasks that must finish, tearing someone out, the belly cannon | no `InterruptedBy`, or only what's let in |
| Finishing what it started, the strider's dig | it lets in what's above it by name, `holds` keeps the rest off |
| Looks like one and isn't, stalk picking a new spot, the gunship turning on a rocket | stays inside the task |
| A brain that's one task, or has no handler | nothing here needs a handler |


## Checked on paper

Ran today's picks against the table's, over every mix of the conditions.
- **Strider,** 180,224 mixes, none different.
- **Terminator,** 18 sets of checks, 6912 mixes each. 14 come out the same with one order. The other 4:

| Task | What changes |
|---|---|
| search | with both at once, a gun or a door comes before an intercept, a car, a trap to place, or something curious. A valuable sound comes before something curious |
| searchlastdir, stalkenemy | with both at once, a door comes before an intercept or a car |
| handler | with both at once, a door or a car comes before placing a trap |

The rest of the bots were read, not compared.

**That's only the shared checks.** Today some tasks ask something of their own first. Interrupts go before all of that, so these need guarding in `InterruptedBy`, or they change:

| Task | Its own check used to come before |
|---|---|
| stalkenemy | doors. It backs off from something deadly first |
| flankenemy | doors, intercepts, cars |
| followenemy | doors |
| getweapon | doors. An enemy up close first |
| bashobject | sounds, enemies, intercepts. Getting hurt, or it's broken |
| understandobject | sounds |
| placeweapon | enemies, intercepts, sounds. Getting hurt |
| approachlastseen, approachforcedcheckposition | enemies, it can't get there. The second, everything, it's got nowhere to check |
| intercept | enemies, placing a trap |
| search, inertia, searchlastdir | giving up because there's nowhere to go |
| handler | following a target, waiting |


## Lessons learned

### Why one order works at all

- **Most of them can't be true together.** Enemy needs to see them. Intercept and cars need not to, [shared.lua:1563](lua/entities/terminator_nextbot/shared.lua#L1563), [1581](lua/entities/terminator_nextbot/shared.lua#L1581). Which goes first between those never mattered.
- **The order looks different in every task, and mostly isn't.** Reading said "nearly the same". Only running every mix said which 4, and how. Do that for each task as it moves, don't eyeball it.

### What a task does on its way out

- **Tasks tidy up in the wrong place.** Followsound, stalk and flank clear `PreventShooting` and `WasHidden` at the bottom of their think, after the `elseif` that switched, [shared.lua:4243](lua/entities/terminator_nextbot/shared.lua#L4243), [5772](lua/entities/terminator_nextbot/shared.lua#L5772), [6005](lua/entities/terminator_nextbot/shared.lua#L6005).
  An interrupt from the runner never gets to those lines, and the bot goes on holding its fire. **They move to `OnEnd` before the task gets an `InterruptedBy`.**
- Watch and stalk set `PreventShooting` for whatever comes next, on purpose. That's an ending of theirs, it stays.
- `EnemyAcquired` clears it too, most of the time. `PickFight` keeps that.

### Asking isn't always asking

- `canGetWeapon` rolls dice and refreshes the search, [weapons.lua:1244](lua/entities/terminator_nextbot/weapons.lua#L1244). Ask it twice as often and it picks up twice the spares.
- The rescue heli's `timeToGo` announces it's leaving. The realistic jerminator's `EnemyIsLethalInMelee` can start a strike.
- A name says nothing. Read it before it goes in a `ShouldInterrupt`.

### Trading places

Each one's reason starts the other. A fixed order only stops the lower one stealing.
What stops them today is never in one place:

| Pair | What stops it now |
|---|---|
| shootfromcover and rush | 3s before it can, 4s once it has. Only covers one of the whys |
| wander and rotsmell | a 20s cooldown |
| frenzy and wander | 4 to 12s of grace |
| walk slow and approach | a comment, and a why made for it |
| intercept and patrol | the spot's forgotten before it decides |
| the strider's intercept and wander | swapped every second for up to 14, remembering where it had been fixed it |
| backing up from a grenade, and from an enemy | nothing. Seeing them swaps it, the next danger sound swaps it back |

- **Forget the reason, or remember it's been answered.** That's what works most. `cooldown` is for when you can't.
- **Something shared makes it worse.** Hunting to a spot that's never marked as done is a loop on its own.

### Restarting by hand

- It's three calls and people forget the third. The jerma strike, `returnToMyChummyTask` and `StopMoving` don't restart, so the old think can carry on.
- One event can start two tasks. `RunTask` runs tasks started halfway through it, so the hit that ends squadhold reaches shootfromcover too.
- Dropping a search has to clean up after it. `clearSearchState` misses `m_PathBuilding`, and nothing builds a path again, it's in the path plan's Found while planning.
- Big vehicles have no `RestartMotionCoroutine`. `AiCore.DropThread` works on both.

### GMod

- It merges tables on `ENT` into a child's, key by key. Always read the class's stored table, never the bot's own.
- A child that replaces a task replaces all of it. Anything the order depends on can't live on a task.

### From the ones before us

- **The Source SDK does conditions, and lists on each schedule.** Then it throws away why it was interrupted and picks from scratch, `IsScheduleValid`, `ai_basenpc_schedule.cpp:287`. Fixed lists weren't enough either, the combine edits its own as it runs, `npc_combine.cpp:1275`.
  That's where `InterruptedBy` taking a function comes from.
- **The csoldiers' `why` is good for endings.** One place to read what comes after what. It fell short as interrupts because each task still has to notice, by itself.
- **The strider's `pickTask` is readable top to bottom.** That's worth keeping, it's what the table is.

### Planning it

- A plan with a list of what doesn't fit yet isn't a plan. The list was the job.
- The squad's orders looked like the hardest case. They're only there because nothing else could see the squad's state.
- Check a rule against a bot it wasn't made for. "Hold at whatever started this" was perfect for the strider, and broke the terminator walking to a gun.


## What it costs

- Every motion pass, a walk down 10 entries, mostly table lookups. Inferred, not measured.
- The checks themselves are the ones tasks run now, at the same rate or less. A task that doesn't let one in never asks.
- `urgent` ones run every priority pass, keep them cheap.
- An `urgent` one's `PickTask` can't yield. `chooseGeneral` does, [csoldier shared.lua:1159](lua/entities/terminator_nextbot_csoldier/shared.lua#L1159), it isn't for those.


## Getting there

Each step ships alone.

1. **The runner's half.** `MyInterrupts`, the check in `RunTask`, `OrderTask`, and the +use dump, the table, what's true, what the task lets in. Nothing uses it yet.
2. **Strider, then gunship.** `pickTask`, `switched` and `boiledOver` go. Neither needs the path rewrite.
3. **[The path rewrite](PATH_REWRITE_PLAN.md)'s step 4,** a half built path is let go when its task ends. `urgent` on anything that walks a navmesh waits for this.
4. **Csoldiers.**
5. **Terminator,** one check at a time, across all its tasks. Tidying up goes to `OnEnd` first. Then doors, then the rest, `PickFight` last.
6. **Zambies, spirits, beast, crates, jerminators.**

Every task that moves gets compared over every mix, old against new, its own checks included.


## Risks

- **Tidying up that never runs,** see Lessons. The likeliest thing to break, and it looks like a bot that won't shoot.
- **A new `kind` reaching a task that shouldn't hear it.** It's the point, and it cuts both ways. The dump says who let it in.
- **An order on a slow fodder bot.** Whether its priority pass can take longer than a second can't be told from reading.
- **Other people's bots.** `EnemyAcquired`, `getTheWeapon` and the rest keep working, a bot that never says `InterruptedBy` never notices.


## Open questions

- Are the 4 tasks that change order okay? Suggested yes. Copying them exactly means entries asking about each other.
- Copy the gaps, or fill them? Wandering bots ignore locked doors, it looks like nobody added it. Suggested, copy first, then each one's a word.
- Strider and gunship before the path rewrite? Suggested yes, it gets tested on small brains.
- Names. `MyInterrupts`, `InterruptedBy`, `ShouldInterrupt`, `PickTask`, `OnInterrupted`, `ComesBack`, `OrderTask`, `PickFight`.


## Dead ends

Each of these sounded right, and got turned down, or the code says no. Don't bring them back without new evidence.

### Whole shapes

| Idea | What killed it |
|---|---|
| A wrapper that makes the tasks and runs the checks | Two ways to register a task, and it hides the real callback. [THE_SLOP_HOLE.md](THE_SLOP_HOLE.md), plain task tables are enough. |
| One function that picks, and a line at the top of every task that calls it | A local function in a trenchcoat, same as the csoldiers now. Nothing's shared, and a task that forgets the line can never be interrupted. |
| `Urgency` and `ShouldInterrupt` on each task | Every task owns a piece of the order, nobody can predict it. A child that overrides a task replaces the whole table, its urgency goes too. |
| Tasks signing themselves up to the picker | Same thing. What's in the table should be read off the table. |
| Every task listing its own order | 26 orders, that's today. 14 of 18 turned out to be the same one. |
| Numbers for the order | A child has to look up its base's numbers, and they stop meaning anything when the base changes. `above = "sound"` says what it means. |
| The SDK's, as is | It forgets why it was interrupted, and its fixed lists got edited while running, see Lessons. |
| Scoring every task | Hardest of all to predict, and directing it is the point. |
| A behaviour tree | It replaces the task runner. |
| Events through `RunTask` | No order between who hears it. |
| A plan that lists what doesn't fit yet | Those are what it's for. |

### Where it runs

| Idea | What killed it |
|---|---|
| A line at the top of the motion coroutine | A task that ends itself starts the next inside the same `RunTask`, that one gets a go before anything's asked. Bodies with no coroutine would need the line too. |
| Only between motion passes | A path search can take seconds. A grenade can't wait for it. |
| Everything `urgent` | Every sound would throw away a half built path. |
| Checking inside `StartTask`, and starting something else instead | You ask for one task and get another. Asking before its first go does the same, and the dump shows both. |
| The rush gate staying in `Decide` | A grenade's afterwards starts a rush without going through it. |

### The rules

| Idea | What killed it |
|---|---|
| Always holding at whatever started the running task | Walking to a gun, the gun's still true, so it'd never bash the door in its way. A car it's bashing would block sounds, today it doesn't. `holds` is said per entry. |
| The first true entry is always the task it should be in | Right for the strider, it matched all 180,224. A terminator that loses sight of someone it's stalking would drop the stalk. |
| Letting things in by kind only | Biginertia wants a gun and not a door, both are errands. A name beats a kind. |
| Letting things in by name only | A new entry reaches nobody until every task's edited. That's what we're getting rid of. |
| Getting hurt as an entry for every terminator task | 10 tasks check it, with a different answer in nearly every one. |
| Camp getting bored inside its `InterruptedBy` function | Asking would change things, and the dump asks. |
| A rush only allowed while the push is on | One halfway there would stop when the push runs out. What matters is whether it started with one. |
| Holstered and lying about as two entries | `canGetWeapon` gets asked twice, and it rolls dice. |
| Copying search's order exactly | Its gun entry would have to ask whether there's an intercept, a car, a trap and something curious. |

### The table

| Idea | What killed it |
|---|---|
| `MyInterrupts` keyed by name, like `MyTasks` | No order, and the order's the point. |
| Reading it off the bot | GMod's merged its base's into it by then, key by key, entry 3 half one thing and half another. |
| A replaced task keeping its base's `InterruptedBy` | `MyTasks` replaces whole, on purpose. What a task lets in goes with what it does. |

### Ending and ordering

| Idea | What killed it |
|---|---|
| Ending an interrupted task with `OnComplete` | Follow ups live in `OnComplete`, it'd start two tasks. |
| Orders that switch on the spot | They come from another bot's coroutine, or the middle of your own. That's what restarting by hand is patching over. |
| An order that waits till it's let in | It'd clear off from a crate that landed ten seconds ago. |
| Squad push and fallback as orders | Somebody has to keep sending them, and a task that starts after misses it. The squad's state is right there to read. |
| `reallystuck_handler` going through `OrderTask` | A task could refuse the thing that's there for when the task's broken. |


## Found while planning

Raise, don't fix in this.

- [shared.lua:3221](lua/entities/terminator_nextbot/shared.lua#L3221), `movement_waitforenemy` starts its next task and never ends itself. Two movement tasks at once from then on.
  Fix it before the terminator moves over, both would get interrupted.
- [shared.lua:4655](lua/entities/terminator_nextbot/shared.lua#L4655), search gets handed `Time`, and reads `data.time`. Its waits never happen. Flank and stalk get handed `Time` too, nothing reads it.
- [shared.lua:4633](lua/entities/terminator_nextbot/shared.lua#L4633), `data.finishUp()`, nothing makes one. An error if it ever gets there.
- [shared.lua:3889](lua/entities/terminator_nextbot/shared.lua#L3889), `understandAttempts` is read and never counted up. Everything that waits for enough tries never happens.
- [shared.lua:7368](lua/entities/terminator_nextbot/shared.lua#L7368), `PrevenetShooting`.
- [csoldier shared.lua:1611](lua/entities/terminator_nextbot_csoldier/shared.lua#L1611), it swaps to a holstered gun a few lines up, and `canWep` is still true. It can end the task to go fetch the gun it's holding.
- [csoldier shared.lua:3101](lua/entities/terminator_nextbot_csoldier/shared.lua#L3101), fanout clears the `FanDistance` it was just handed.
- [zambie shared.lua:1354](../nextbot_zambies/lua/entities/terminator_nextbot_zambie/shared.lua#L1354), `if badAdd then`, 0 is true in Lua. Should be `badAdd > 0`.


## Testing it

- Strider, `term_debugtasks 1`, +use it while it's digging, sieging and wandering. The dump should name the entry that put it there.
- A squad mid rush that falls back, everyone leaves within a second or so. Throw a grenade at a holding squad, nobody rushes alone after.
- Terminator wandering, no enemy. Lock a door on its way, fire a gun out of sight, leave a crate about. Each on its own, then two at once.
- Make a sound while one's flanking or stalking you, then walk out in front of it. It should shoot, if it doesn't, something didn't get tidied up.
- Get it on a ladder with you in sight, it finishes the climb.
- Drop a crate on a terminator halfway through a long path. It moves off, and doesn't walk back along the old one.
- Change a class's order and save it with a bot out, it takes.
