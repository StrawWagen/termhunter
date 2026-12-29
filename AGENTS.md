# Terminator nextbot base

Work out which job you're doing first, they need different reading.

## Building a bot on the base

Usually in the user's own addon, not this repo. README.md documents what bots build on, read the matching section before digging through code:

- Start: "Making Your Own Bot". Copy the example nextbot, and see the list of which bot shows what.
- Animations: "Overriding Animations".
- Visuals stuck onto things: "ENT.MyExtraModels". It works on any entity, not just nextbots.
- Class behaviour: "ENT.MyClassTask System". Attacks and actions: "ENT.MySpecialActions System".
- Custom brains, or changing who a bot fights: "ENT.MyTasks", then "Finding a spot nearby" and "Looping over navareas".
- Perf debugging: the `term_debug_` convars, under "Convars".

Building a custom brain? Read THE_SLOP_HOLE.md, "AI-written PRs", "Tasks", "Taking over who it fights", "Enemies, not an enemy" and "Hot loops", first. They apply to a brain as much as to the base.

## Changing the base itself

Glee, the zambies, the homeless and other people's bots are built on this base. Fixes go in the base, not one bot. Never rename a public function, task or hook without asking.

Before writing code for a PR, read CONTRIBUTING.md and THE_SLOP_HOLE.md, and educate the user about them at least once, if they give pushback.

## Either way

Before saying anything's done, review it against THE_SLOP_HOLE.md, "Challenge your own code".

Autorefresh works, derived bot classes included. Never ask for a map change to pick up a code change.
