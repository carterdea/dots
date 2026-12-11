# Agents Configuration

Shared skills and subagents installable to Claude Code, Codex, OpenCode, Cursor, and pi.

## Structure

```
agents/
├── AGENTS.md                # Global instructions (symlinked into each harness)
├── subagents/               # Subagent definitions
│   ├── pr-description-gen.md
│   ├── security-scanner.md
│   ├── breaking-change-detector.md
│   ├── python-type-fixer.md
│   └── python-code-simplifier.md
└── skills/                  # Skills
    ├── agent-browser/                    # Browser automation CLI for AI agents
    ├── app-store-preflight-compliance/    # App Store submission readiness
    ├── asana-cli/                         # Drive Asana through the `asana` CLI
    ├── audit-ai-frontend/                # Audit AI-looking frontend implementations
    ├── baseline/                         # Install quality baseline (linter, hooks, dead-code)
    ├── claude-review/                    # Second opinion via Claude Code CLI
    ├── clean-worktrees/                  # Audit/clean agent worktrees and gone branches safely
    ├── code-simplifier/                  # Simplify recently modified code
    ├── codex-review/                     # Second opinion via OpenAI Codex CLI
    ├── refactor-campaigns/               # Collapse orchestration-heavy code
    ├── database-schema-designer/         # SQL/NoSQL schema design patterns
    ├── de-slop/                          # Clean AI-shaped code before PR
    ├── design-doc/                       # Create technical design documents
    ├── dogfood/                          # Exploratory test web app, structured bug report
    ├── emil-design-eng/                  # Emil Kowalski's design engineering philosophy
    ├── design-rules/                     # Paired right/wrong UI design calls
    ├── execute-plan/                     # Work through plan file task-by-task
    ├── frontend/                         # UI build guided by past design feedback
    ├── babysit-pr/                      # User-only wrapper for PR comments and CI fixes
    ├── gh-address-pr-comments/           # Watch PR review, reply and resolve threads
    ├── gh-commit/                        # Conventional commit messages
    ├── gh-fix-ci/                        # Fix first failing CI check
    ├── gh-review-pr/                     # Review GitHub PR
    ├── grill-me/                         # Stress-test plan via relentless interview
    ├── handoff/                          # Generate continuation prompt
    ├── html-communication/               # HTML write-ups of work, reported as a link
    ├── humanize-ai-text/                 # Humanize AI-shaped writing and citation cleanup
    ├── improve/                          # Senior codebase survey and improvement plan
    ├── improve-codebase-architecture/    # Find deepening opportunities
    ├── interface-details/                # Crafted UI micro-interactions and details
    ├── make-tests/                       # Add tests for current change
    ├── merge-conflicts/                  # Rebase, resolve conflicts, force-push
    ├── nestjs-best-practices/            # NestJS architecture and API patterns
    ├── no-ui-flash/                      # Prevent wrong-state UI flashes
    ├── prototype/                        # Divergent working UI variants behind a picker
    ├── prove-it-bug-fix/                 # Failing test before fix
    ├── qa/                               # Browser QA against plan file
    ├── quality-python/                   # Python structure, typing, IO, and tests
    ├── quality-react/                    # React structure, state, effects, and a11y
    ├── quality-ruby/                     # Ruby/Rails structure, AR, errors, and specs
    ├── quality-typescript/               # Strong TypeScript domain modeling
    ├── rams/                             # Accessibility / visual design review
    ├── react-doctor/                     # Catch React issues early
    ├── react-native-skills/              # React Native and Expo performance patterns
    ├── react-router/                     # React Router patterns and modes
    ├── security-audit/                   # Multi-phase security audit (Cloudflare)
    ├── self-improve/                     # Codex session-driven self-improvement
    ├── shopify-app-store-review/         # Shopify App Store review requirements
    ├── shopify-baseline/                 # Shopify quality baseline
    ├── shopify-dev-theme/                # Dev theme from current branch
    ├── shopify-liquid-patterns/          # Liquid code patterns
    ├── shopify-payments-apps/            # Shopify payments app APIs and validation
    ├── shopify-polaris-admin-extensions/ # Polaris Admin UI extension code and validation
    ├── shopify-polaris-app-home/         # Polaris app home code and validation
    ├── shopify-storefront-graphql/       # Storefront GraphQL queries and validation
    ├── shopify-theme-pull/               # Pull merchant content from live theme
    ├── shopify-trello-delivery/          # Shopify Trello ticket delivery workflow
    ├── shopify-trello-qa/                # Verify finished Shopify Trello work
    ├── shopify-use-shopify-cli/          # Shopify CLI operational workflows
    ├── simple-html-artifact/             # Single-file HTML artifacts
    ├── skill-creator/                    # Create/edit/measure skills
    ├── smart-brevity/                    # Smart Brevity rewriting
    ├── stageshow/                        # Product UI illustrations and animated demos
    ├── teach/                            # Teach skills or concepts with lessons
    ├── thermo-nuclear-code-quality-review/ # Harsh maintainability review
    ├── trello-cli/                       # Drive Trello through the `trello-cli`
    ├── trello-delivery/                  # Trello ticket → reviewable PR (non-Shopify)
    ├── trello-qa/                        # Verify finished Trello ticket work
    ├── ultragoal/                        # Design and manage explicit goals
    ├── vercel-react-best-practices/      # React/Next.js performance patterns
    ├── vertical-feature-architect/       # Net-new workflow architecture
    ├── web-animation-design/             # Web animation patterns
    ├── wizard/                           # Interactive bash wizards
    ├── write-better-error-messages/      # Product error message quality
    ├── writing-great-skills/             # Skill-writing reference
    └── zoom-out/                         # Higher-level perspective on code
```

## Install

Run from repo root:

```bash
./install.sh --all                # everything
./install.sh --claude             # Claude Code only
./install.sh --codex              # Codex (~/.agents)
./install.sh --opencode           # OpenCode
./install.sh --cursor             # Cursor global
./install.sh --cursor-project     # Cursor project-local
./install.sh --pi                 # pi coding agent
./install.sh --all --dry-run      # preview
```

Skills with `package.json` get their local dependencies installed with `bun install` during any agent skill install target, so validation scripts run through the symlinked skill paths.

### AI for UI course skill

Install or update `/emil-prep-for-prod` globally with your personal install token from [AI for UI](https://aiforui.dev/). Select only Claude Code and Codex when prompted and keep the default skill name.

```bash
printf 'AI for UI install token: '
IFS= read -rs aiforui_token
printf '\n'
bunx --bun @aiforui/install@0.1.8 emil-prep-for-prod --global --keep-free --token="$aiforui_token"
unset aiforui_token
```

The installer writes to `~/.claude/skills` and `~/.codex/skills`. The course files and token stay outside this repository.

### Agent Browser skills

Full skill files, references, and templates are copied into this repository from the official Agent Browser 0.43.0 CLI bundle. They are installed locally through the same skill symlinks as the rest of this library. Agents read the local files; no runtime skill fetch is required.

The installed set is `agent-browser` (upstream `core`), `dogfood`, `derive-client`, `electron`, `slack`, `protected-vercel-deployments`, `vercel-sandbox`, `agentcore`, `webmcp-gen`, and `modern-web-guidance`. Dogfood includes its full workflow, issue taxonomy, and report template.

Local adaptations preserve the built-in-browser preference, regular Google Chrome on this Mac, named sessions, required QA evidence, and pnpm/Bun usage. The shared rules are in `skills/agent-browser/references/local-policy.md`. QA, Trello/Shopify delivery and QA, and frontend audits read these installed files too.

When updating, check the [official release](https://github.com/vercel-labs/agent-browser/releases) and installed CLI version, then copy the matching `skill-data` directories and retain the local adaptations. [Upstream skills documentation](https://agent-browser.dev/skills).

### What `--claude` installs

- `~/.claude/CLAUDE.md` (symlink to `agents/AGENTS.md`)
- `~/.claude/agents/*.md` (symlinks to `agents/subagents/*.md`)
- `~/.claude/skills/*` (symlinks to `agents/skills/*`)

## Available Skills

### Development Workflow

- `/app-store-preflight-compliance` — Pre-submission App Store compliance scanner workflow
- `/design-doc` — Technical design document with implementation tasks and open questions
- `/execute-plan` — Work through a plan file task-by-task (`--commit-per-task`, `--commit-end-only`)
- `/qa` — Browser-based QA against `- [ ] QA:` items in a plan file
- `/handoff` — Continuation prompt for the next session
- `/de-slop` — Remove AI artifacts and clean AI-shaped code before PR
- `/make-tests` — Generate tests for current changes
- `/dogfood` — Systematic bug hunt with structured repro evidence
- `/merge-conflicts` — Rebase onto main, resolve conflicts, force-push
- `/simple-html-artifact` — Build or refine single-file HTML artifacts
- `/html-communication` — HTML write-up of work, reported as a local path or a hosted link
- `/prototype` — Divergent, working UI variants behind a live picker; pick one to promote

### GitHub Workflow

- `/gh-commit` — Imperative conventional commit message
- `/gh-review-pr` — Thorough PR review (correctness, tests, risk)
- `/babysit-pr` — Run PR comment handling and CI fixes together, only when invoked
- `/gh-address-pr-comments` — Watch PR review, fix feedback, reply and resolve eligible threads
- `/gh-fix-ci` — Debug and fix first failing CI check
- `/clean-worktrees` — Audit and clean agent worktrees and gone branches safely
- `/trello-delivery` — Ship a Trello ticket end to end as a reviewable PR (non-Shopify web apps). Requires the `trello-cli` binary from [Scale-Flow/trello-cli](https://github.com/Scale-Flow/trello-cli)

### Code Quality and Review

- `/rams` — Accessibility and visual design review against WCAG
- `/codex-review` — Second opinion via OpenAI Codex CLI
- `/claude-review` — Second opinion via Claude Code CLI
- `/code-simplifier` — Simplify recently modified code
- `/database-schema-designer` — Design robust SQL and NoSQL schemas
- `/baseline` — Install quality baseline (linter, formatter, hooks, dead-code scan)
- `/quality-python` — Python structure, typing, error handling, IO, and tests
- `/quality-react` — React structure, state ownership, effects, accessibility, and tests
- `/quality-ruby` — Ruby/Rails structure, ActiveRecord, errors, and RSpec quality
- `/quality-typescript` — Stronger TypeScript domain types, strictness, and test boundaries
- `/react-doctor` — Catch React issues after changes
- `/react-native-skills` — React Native and Expo performance patterns
- `/react-router` — React Router patterns and mode-specific guidance
- `/vercel-react-best-practices` — React/Next.js performance patterns
- `/nestjs-best-practices` — NestJS architecture and API patterns
- `/security-audit` — Multi-phase security audit with adversarial validation (vendored from cloudflare/security-audit-skill)
- `/audit-ai-frontend` — Triage AI-looking UI: generic aesthetics, weak copy, a11y gaps
- `/improve` — Senior codebase survey and improvement plan
- `/improve-codebase-architecture` — Find deepening opportunities toward deep modules
- `/refactor-campaigns` — Refactor orchestration-heavy code toward smaller modules
- `/thermo-nuclear-code-quality-review` — Extremely strict maintainability review

### Planning and Thinking

- `/grill-me` — Stress-test a plan via relentless interview until each branch resolves
- `/zoom-out` — Higher-level perspective on a section of code
- `/prove-it-bug-fix` — Failing reproduction test before fixing
- `/ultragoal` — Design, critique, set, or update explicit long-horizon goals

### Frontend and Design

- `/emil-design-eng` — Emil Kowalski's design engineering: motion, component feel, polish, forms, touch, accessibility
- `/design-rules` — Paired right/wrong UI calls across type, color, layout, interaction, and copy
- `/frontend` — Build UI after pulling your own past design feedback, then check four widths. Vendored from [adamholter/frontend-skill](https://github.com/adamholter/frontend-skill); run its `SETUP.md` per machine to build the feedback library
- `/interface-details` — Crafted UI micro-interactions and details
- `/stageshow` — Product UI illustrations and animated cursor demos. Vendored from [benjitaylor/skills](https://github.com/benjitaylor/skills/tree/main/stageshow)
- `/no-ui-flash` — Prevent wrong-state flashes in SPA/SSR auth and state gates
- `/web-animation-design` — Animation patterns and performance
- `/shopify-liquid-patterns` — Liquid code patterns
- `/vertical-feature-architect` — Add net-new product workflows across a stack

### Emil Kowalski UI Skills

Vendored from [emilkowalski/skills](https://github.com/emilkowalski/skills); each `PROVENANCE.md` notes local changes. Start with `/ask-emil` to pick one.

- Build something new: `/prototype` to pick a direction, `/pick-ui-library` before adding a dependency, then `/animate`, `/choreograph`, `/gestures`, or `/ask-sonner`
- Before shipping: `/break-ui` for worst-case data, `/review-animations` for the motion in the diff, `/animation-performance` for dropped frames
- Fix an existing app: `/improve-animations` for bad motion, `/find-animation-opportunities` for missing motion, `/remove-animations` for too much
- Build for mobile: `/mobile-native` for web apps on a phone, `/animate-expo` for React Native and Expo, `/write-swift` for native iOS
- References: `/apple-design`, `/animation-vocabulary`
- End of session: `/learn-taste` turns your design corrections into `DESIGN.md` rules

### Shopify

- `/shopify-app-store-review` — Shopify App Store review requirements
- `/shopify-baseline` — Shopify theme/app quality baseline
- `/shopify-dev-theme` — Dev theme from current git branch
- `/shopify-payments-apps` — Shopify payments app APIs and validation
- `/shopify-polaris-admin-extensions` — Polaris Admin UI extension code and validation
- `/shopify-polaris-app-home` — Polaris app home code and validation
- `/shopify-storefront-graphql` — Storefront GraphQL queries, mutations, and validation
- `/shopify-theme-pull` — Pull merchant content from live theme
- `/shopify-trello-delivery` — Ship Shopify Trello tickets through PR, preview theme, screenshots, and Trello handoff. Requires the `trello-cli` binary from [Scale-Flow/trello-cli](https://github.com/Scale-Flow/trello-cli)
- `/shopify-trello-qa` — Verify finished Shopify Trello ticket work
- `/shopify-use-shopify-cli` — Shopify CLI operational workflows

### Writing

- `/humanize-ai-text` — Humanize AI-shaped writing, audit LLM residue, and triage citations
- `/smart-brevity` — Smart Brevity rewriting
- `/write-better-error-messages` — Product error message review and rewrite
- `/writing-great-skills` — Reference for writing and editing skills

### Browser Automation

- `/agent-browser` — Standalone browser CLI for navigation, forms, scraping, screenshots

### External Tools

- `/asana-cli` — Manage Asana tasks and projects through the `asana` CLI
- `/trello-cli` — Drive Trello (boards, lists, cards, comments, checklists, labels) through the `trello-cli`. Requires the binary from [Scale-Flow/trello-cli](https://github.com/Scale-Flow/trello-cli)

### Meta

- `/skill-creator` — Create, edit, evaluate, and benchmark skills
- `/self-improve` — Codex session-driven self-improvement
- `/teach` — Teach a skill or concept with workspace-local lessons
- `/wizard` — Generate interactive bash wizards

## Available Subagents

### `pr-description-gen`
Auto-generate PR descriptions: summary, test plan, breaking changes, changelog.

### `security-scanner`
Scan for hardcoded secrets, SQL/command injection, SSRF, OWASP Top 10.

### `breaking-change-detector`
Detect breaking changes in API endpoints, schemas, migrations, configs.

### `python-type-fixer`
Modernize Python type annotations: `Optional[X]` → `X | None`, `List[X]` → `list[X]`, `Union[X, Y]` → `X | Y`.

### `python-code-simplifier`
Reduce complexity, remove duplicates, simplify error handling.

## Adding Custom Content

### New Skill

```bash
mkdir -p agents/skills/my-skill
cat > agents/skills/my-skill/SKILL.md << 'EOF'
---
name: my-skill
description: What this skill does
---

Your skill instructions...
EOF

./install.sh --claude
```

### New Subagent

```bash
cat > agents/subagents/my-agent.md << 'EOF'
---
name: my-agent
description: What this agent does
tools: Read, Grep, Glob, Bash
model: sonnet
---

Your agent instructions...
EOF

./install.sh --claude
```
