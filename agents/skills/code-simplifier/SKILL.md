---
name: code-simplifier
description: "Simplify the code changed on a branch and apply the fixes: restructure to delete complexity, reuse existing helpers, tighten types, remove AI slop, and cut wasted work. Use before a PR, after a feature or agent pass, or when asked to simplify, clean up, or de-slop code, or for a thermo-nuclear review, deep code quality audit, or harsh maintainability review. For prose use unslop; for visual design use emil-unslop-design."
user-invocable: true
---

# Code Simplifier

Make the changed code dramatically simpler without changing what it does. Look for the code-judo move first: a reframing that uses the existing architecture so well that whole branches, helpers, modes, or layers disappear. Deleting a concept beats polishing it, and moving complexity around is not simplifying it. The result should usually be net less code.

## Ground rules

- **Preserve behavior.** Keep outputs, public APIs, and what the tests prove. Bad input failing downstream instead of at a redundant check is fine. Fix a clear bug only when the fix is small, and report it separately.
- **Apply, don't just report.** No dry run and no approval step. Lean toward doing most or all of what you find, including the ambitious restructurings, even when that makes the diff bigger. Skip only what would change intended behavior, needs a product or API decision, or is churn with no payoff.
- **Stay on the change.** Work on the branch diff. Restructure surrounding code only where the change touches it and the result is simpler overall. A narrower scope from the user or calling skill wins.
- **Local idiom wins.** Follow the project's CLAUDE.md/AGENTS.md, then nearby handwritten code. Where neither says, JS/TS defaults to ES modules, `function` declarations, and explicit Props types.
- **Get to less code by deleting, not compressing.** No dense one-liners or clever tricks. Keep abstractions that earn their place.
- **There may be nothing to do.** If the diff is already simple, say so and stop. Don't invent changes to justify the pass.

## Flow

1. **Scope.** Diff against the merge base with the default branch, including uncommitted work; start with `git diff --check` and `--stat`. With no diff, use recently modified files. Ask one narrow question only if scope is genuinely ambiguous.
2. **Read.** Read every touched file in full, plus its callers, neighbors, and the helpers it could have used.
3. **Find.** Run all five passes over every file before editing anything. Merge repeated symptoms under one root cause and drop nits.
4. **Fix.** Work in pass order. Structure goes first because it deletes code the later passes would otherwise polish.
5. **Verify.** Run the narrowest useful checks for the touched files, then re-read the diff against the ground rules and the bar below.

## Passes

### 1. Structure

- Reframe the state model or ownership boundary so conditionals disappear instead of being centralized.
- Treat a special case bolted onto an unrelated or busy flow as a design problem. Fold it into the default flow, or give it its own typed model, dispatcher, or module.
- Keep files under 1000 lines. If the diff pushes one across, decompose it unless there is a compelling structural reason not to.
- Put logic in the layer that owns the concept. Pull feature logic out of shared paths and implementation details out of APIs.
- Reuse the canonical helper. Collapse duplicates, near-duplicates, shadow APIs, and one-off variants.
- Split functions and components that do several distinct jobs, and separate orchestration from business logic.
- Inline small helpers with one caller, unless the name explains something the code can't. Delete pass-through wrappers.
- Narrow overly general functions to what their callers use. Remove speculative parameters and generic "magic" that hides a simple data shape.
- Replace boolean modes, option bags, and nullable flags with explicit, cohesive APIs.

### 2. Types and boundaries

- Parse and validate once at the boundary, then trust the type. Remove internal shape-sniffing (`isRecord`, `x is T` predicates, `isinstance` ladders).
- Fix the underlying type instead of escaping it: `any`, `as unknown as T`, `!`, `@ts-ignore`, `# type: ignore`, `eslint-disable`, `noqa`.
- Remove validation, null guards, and optional chaining for anything already asserted upstream, or whose failure downstream is an acceptable error. Keep checks on untrusted input and anything that would fail silently or corrupt data.
- Make the invariant explicit where a silent fallback papers over an unclear one.

### 3. Slop introduced by the branch

- Debug leftovers, commented-out code, dead branches, and unused state. Keep intentional structured logging.
- Comments and docstrings that restate the code or clash with local style.
- Scratch markdown (NOTES, PLAN, IDEAS, TODO). Never delete `README.md`, `CONTRIBUTING.md`, `CHANGELOG.md`, or `docs/**` without confirmation.
- Broad exception wrappers and try/catch on trusted paths.
- Fixture-shaped branches, hard-coded data, and fake or uncited metrics. Parameterize a literal only when it is a real variation point.
- Emoji and decorative Unicode in logs, errors, comments, and CLI output, unless local style uses them.
- Hallucinated imports, packages, APIs, permissions, or defaults. Confirm each new one exists in the repo or dependency graph.

### 4. Clarity and efficiency

- Flatten nesting with early returns. Replace nested ternaries with `switch` or `if`/`else`.
- Rename anything whose name hides or misstates its purpose.
- Hoist repeated computation, merge redundant iterations, and remove N+1 patterns. Skip micro-optimizations with no plausible impact.
- Run independent async work in parallel when that also keeps the flow simple.
- Make related updates atomic where a failure could leave state half-applied.

### 5. Tests and safety

- Delete tests that are redundant or not worth their upkeep: ones that repeat another test's proof, mirror methods, or guard against something nobody would break.
- Rework tests that cover real behavior but assert only on mocks or snapshots, or can pass without exercising the code.
- Check the diff for secrets, injectable queries or shell commands, path traversal, unsafe deserialization, SSRF, missing auth, sensitive logs, swallowed errors, missing timeouts, unchecked returns, and check-then-act races.

## The bar

"It works" is not enough. Before finishing, confirm the diff has none of these, or name the reason one stays:

- a visible path to a dramatically simpler implementation, not taken
- a file newly over 1000 lines
- a new special case tangled into an existing flow
- a wrapper, one-use helper, cast, or guard that isn't earning its place
- a duplicate of an existing helper, or logic in the wrong layer

## Report

After applying fixes, say briefly what got simpler, the net line change, what you skipped and why, which checks ran, and any remaining risk.

If the user asks for review only, or you have no edit tools, change nothing and return up to 8 findings, structural ones first, or say there are none. Give each a file and line, the problem, why it matters, the smallest fix that solves it, and a severity (P0, P1, P2). Be direct: say plainly when code makes the codebase messier, and don't soften a structural problem into a naming suggestion.
