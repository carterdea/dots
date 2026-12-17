# Source

Source: [emilkowalski/skills](https://github.com/emilkowalski/skills/tree/64eb3deb9a5fbfa041faf783e0bc3fd635872e9c/skills/prototype).
Revision: `64eb3deb9a5fbfa041faf783e0bc3fd635872e9c`, resolved from upstream `main` on 2026-11-17.
License: MIT, Copyright (c) 2026 Emil Kowalski. The upstream root notice is copied to [LICENSE](LICENSE).

This skill replaces both the public `prototype` and the AI for UI course `emil-prototype`. Local changes:

- Model-invocable, because AGENTS.md routes non-trivial UI work through it.
- Craft bar points at `emil-design-eng`, the `emil-*` loadout, and the AGENTS.md standing constraints.
- Harness: never start a server; a route only on this checkout's already running dev server when the piece uses the app's reusable components; otherwise one `.prototypes/<slug>.html` file with Tailwind 4's browser build. The course's in-place picker branch is dropped.
- Verification uses the built-in browser for routes and `agent-browser` (regular Chrome) for HTML files, since the built-in browser blocks the Tailwind script on local files. Hosted links are not produced.
- `CONTROLS.md` and `MIX.md` are condensed from `emil-prototype`, with `tune` and `mix` invocations and the written decision on `keep`.
- `PICKER.md` takes the course's `type="button"` and keeps the local hover media query and `?v=` bounds check.

## Upstream SHA-256 values

| File | SHA-256 |
| --- | --- |
| `SKILL.md` | `30def86c5a5a0794a954b2a046d24c847c7129f316d79892abff73d54d79adc0` |
| `PICKER.md` | `6c1d7a8d1f34dbc83a2e2068cd49f42107f1d02fb4e80369bb4e978d1e026b8d` |
| Upstream root `LICENSE` | `4ff5bdb7887ec1435c9cab0e8d1a7caee704d894d65c2a008ccc68b1cc2f260b` |
