# The Slop Hole

How to work in this codebase, for AI agents.
Read [README.md](README.md) and [CONTRIBUTING.md](CONTRIBUTING.md) first.
Building your own bot on the base, not changing it? "AI-written PRs", "Naming bots" and "Hot loops" still apply to you, the rest is mostly about PRs here.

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

---

## Tasks

- **The runner is `terminator_Extras.Tasks`, in [terminator_tasks.lua](lua/autorun/server/terminator_tasks.lua).** Shared with the big vehicles, a change there reaches every bot, and the strider. `taskoverride.lua` only builds the terminator's task list.
- **Switch tasks with `TaskCompleteInto`, or `TaskFailInto`,** handing it the running task's own data. Not a `TaskComplete` then `StartTask` pair, a pasted task name there ends the wrong task, or none.
- **What happens because of how a task ended belongs in its `OnComplete` and `OnFail`.** Many tasks still do it inline, a different follow up for each way they fail, at every call site. That's for a rewrite to move, don't copy the pattern.
- **Handlers define the state, movement tasks react to it.** A `_handler` like `enemy_handler` reads the world and leaves what it found on the bot. It never starts or kills a movement task.
  Each movement task checks the state it cares about, and switches itself. A handler that needs to tell other tasks something does it with `:RunTask`.
- **The terminator's tasks aren't a template.** They're years of fixes piled on each other. Don't copy their shape, and don't build a layer of your own on top of the runner either, plain task tables are enough.
  Newer brains worth reading first:
  - The infernal skeleton, Hunter's Glee's `lua/entities/terminator_nextbot_infernalskeleton.lua`. Small, the whole shape in one file.
  - The zambie, the zambies addon's `lua/entities/terminator_nextbot_zambie/shared.lua`. Its `MyClassTask` tells the other tasks things with `:RunTask`, `ZambOnGrumpy` and the like.
  - The combine soldier, `terminator_nextbot_csoldier`. The same shape, bent where squads needed it.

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
