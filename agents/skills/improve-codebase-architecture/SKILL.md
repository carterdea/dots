---
name: improve-codebase-architecture
description: Find where a codebase's structure fights change, then propose refactors to pick from or untangle the whole thing in one pass. Use when the user wants to improve architecture, find refactoring opportunities, consolidate tightly-coupled modules, untangle a codebase, or make it more testable and AI-navigable.
argument-hint: "[untangle] [area or concern to focus on]"
---

# Improve Codebase Architecture

Find the places where the structure fights change, and fix them with **deepening**: refactors that turn shallow modules into deep ones. The aim is a codebase where a typical change lands in one place, tests cross real interfaces, and agents read less to do more.

## Two modes

- **Propose** (default): explore, present candidates, and design the chosen one with the user. Change no code until they pick. Follow [Process](#process).
- **Untangle**: refactor everything on the list in one pass, to the end. Only when the user explicitly asks to untangle or refactor the whole codebase or a named area. Read [What to look for](#what-to-look-for), then follow [UNTANGLE.md](UNTANGLE.md).

## Glossary

Use these terms exactly in every suggestion. Consistent language is the point — don't drift into "component," "service," "API," or "boundary." Full definitions in [LANGUAGE.md](LANGUAGE.md).

- **Module** — anything with an interface and an implementation (function, class, package, slice).
- **Interface** — everything a caller must know to use the module: types, invariants, error modes, ordering, config. Not just the type signature.
- **Implementation** — the code inside.
- **Depth** — leverage at the interface: a lot of behaviour behind a small interface. **Deep** = high leverage. **Shallow** = interface nearly as complex as the implementation.
- **Seam** — where an interface lives; a place behaviour can be altered without editing in place. (Use this, not "boundary.")
- **Adapter** — a concrete thing satisfying an interface at a seam.
- **Leverage** — what callers get from depth.
- **Locality** — what maintainers get from depth: change, bugs, knowledge concentrated in one place.

Key principles (see [LANGUAGE.md](LANGUAGE.md) for the full list):

- **Deletion test**: imagine deleting the module. If complexity vanishes, it was a pass-through. If complexity reappears across N callers, it was earning its keep.
- **The interface is the test surface.**
- **One adapter = hypothetical seam. Two adapters = real seam.**

This skill is _informed_ by the project's domain model — `CONTEXT.md` and any `docs/adr/`. The domain language gives names to good seams; ADRs record decisions the skill should not re-litigate. See [CONTEXT-FORMAT.md](CONTEXT-FORMAT.md) and [ADR-FORMAT.md](ADR-FORMAT.md).

## What to look for

Ask one thing of every pair of pieces: **should these change together?** There are three ways the code gets it wrong.

**Hidden links:** pieces that must change together, where the code doesn't show it.

- Copies of logic or values that have to stay in step, with nothing saying so.
- A module that reads a global or file another module sets.
- One feature split across folders by layer, or one concept spread over many small modules.
- A call order or convention callers just have to know.
- Pure functions extracted for testability, while the real bugs hide in how they're called (no **locality**).

**Needless links:** pieces tied together that change for different reasons.

- Callers that depend on internals, leaking across the **seam**.
- Stable code that imports something more volatile.
- A general function with a parameter only one workflow understands.
- A **shallow** module, whose interface changes whenever its internals do.

**Surplus:** pieces with no reason of their own to change.

- Wrappers that fail the **deletion test**.
- Extension points and config for things that never vary.
- Dead code.

Note every **special case** too: an `if` for one value, a parameter for one caller, a swallowed exception, a retry or sleep, a disabled test. Each is a requirement the design never accounted for, so together they show what the system needs to be.

Git history is the evidence: how often pieces change, and which ones change together.

## Process

### 1. Explore

Read existing documentation first:

- `CONTEXT.md` (or `CONTEXT-MAP.md` + each `CONTEXT.md` in a multi-context repo)
- Relevant ADRs in `docs/adr/` (and any context-scoped `docs/adr/` directories)

If any of these files don't exist, proceed silently — don't flag their absence or suggest creating them upfront.

Then walk the codebase with [What to look for](#what-to-look-for) in mind. Explore organically, starting where leverage is highest, and note where you feel friction, including parts that are untested or hard to test through their current interface.

### 2. Present candidates

Look for the one fix behind several problems; it often looks nothing like them. Present a numbered list of deepening opportunities, each with the problems it solves. For each candidate:

- **Files** — which files/modules are involved
- **Problem** — why the current architecture is causing friction
- **Solution** — plain English description of what would change
- **Benefits** — explained in terms of locality and leverage, and also in how tests would improve

**Use CONTEXT.md vocabulary for the domain, and [LANGUAGE.md](LANGUAGE.md) vocabulary for the architecture.** If `CONTEXT.md` defines "Order," talk about "the Order intake module" — not "the FooBarHandler," and not "the Order service."

**ADR conflicts**: if a candidate contradicts an existing ADR, only surface it when the friction is real enough to warrant revisiting the ADR. Mark it clearly (e.g. _"contradicts ADR-0007 — but worth reopening because…"_). Don't list every theoretical refactor an ADR forbids.

Do NOT propose interfaces yet. Ask the user: "Which of these would you like to explore?"

### 3. Grilling loop

Once the user picks a candidate, drop into a grilling conversation. Walk the design tree with them — constraints, dependencies, the shape of the deepened module, what sits behind the seam, what tests survive.

Side effects happen inline as decisions crystallize:

- **Naming a deepened module after a concept not in `CONTEXT.md`?** Add the term to `CONTEXT.md` (see [CONTEXT-FORMAT.md](CONTEXT-FORMAT.md)). Create the file lazily if it doesn't exist.
- **Sharpening a fuzzy term during the conversation?** Update `CONTEXT.md` right there.
- **User rejects the candidate with a load-bearing reason?** Offer an ADR, framed as: _"Want me to record this as an ADR so future architecture reviews don't re-suggest it?"_ Only offer when the reason would actually be needed by a future explorer to avoid re-suggesting the same thing — skip ephemeral reasons ("not worth it right now") and self-evident ones. See [ADR-FORMAT.md](ADR-FORMAT.md).
- **Want to explore alternative interfaces for the deepened module?** See [INTERFACE-DESIGN.md](INTERFACE-DESIGN.md).
