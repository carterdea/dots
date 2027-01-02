# Source

Two sources, merged:

- [emilkowalski/skills](https://github.com/emilkowalski/skills/tree/f5ea3bc7340940483154e298c5c30905bad43b94/skills/emil-design-eng) 2.0. Revision `f5ea3bc7340940483154e298c5c30905bad43b94`, resolved from upstream `main` on 2027-01-01. MIT, Copyright (c) 2026 Emil Kowalski, copied to [LICENSE](LICENSE).
- The AI for UI course skill `emil-animate`, which this skill now replaces.

| File | Base |
| --- | --- |
| `SKILL.md` | Upstream build sequence, with the course's curves, durations, hover and spring defaults, and Radix variables |
| `RECIPES.md` | Upstream, with `emil-*` names and two notes |
| `TECHNIQUES.md` | Upstream, without the sections `css-techniques.md` covers |
| `css-techniques.md`, `framer-motion.md`, `svg-animation.md` | Course, with the 2.0 corrections (fill mode, hold timer, Motion 14.2 acceleration) |

To update, diff upstream from the revision above and apply what changed. Don't copy upstream over the course text.

The course reference files once merged in here (`ui-polish.md`, `forms-controls.md`, `touch-accessibility.md`, `marketing.md`) and the `design-rules` skill were removed. The AI for UI `emil-ui-polish`, `emil-forms-and-inputs`, `emil-touch-and-accessibility`, `emil-prep-for-prod`, and `emil-design-foundations` skills are their newer versions. Both are in git history.
