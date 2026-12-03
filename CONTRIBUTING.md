# Contributing to the terminator base

Thanks for wanting to help!

Building a bot? The [README](README.md) documents everything a bot can hook into.
Using an AI agent? Point it at [THE_SLOP_HOLE.md](THE_SLOP_HOLE.md) too.
AI-written PRs get held to a higher bar, because every line could be a hallucination, so don't get attached to them.
What an agent writes is low effort by default, it's on you to question every draft until it isn't.
THE_SLOP_HOLE.md, "AI-written PRs", says what that takes.

---

## Open a draft PR early

A draft PR with a rough idea and a few lines of code is a great place to start.
Conflicts and structure questions are easy to sort out early,
and much harder after hours of work are built on top of them.

---

## Code style

The [CFC GLua style guidelines](https://github.com/CFC-Servers/cfc_glua_style_guidelines) are a good reference.
When in doubt, match the code around you.
Run [glualint](https://github.com/FPtje/GLuaFixer) with `glualint lint <files>` on what you touched.
It picks up the settings in [.glualint.json](.glualint.json) automatically.

---

## Before you mark it ready

- [ ] Tested in game, with bots actually chasing you
- [ ] Changed something hot, like pathing? Measured before and after with the `term_debug_` convars in the README
- [ ] `glualint lint` is relatively clean on the files you touched
- [ ] README updated if you changed something other bots build on
