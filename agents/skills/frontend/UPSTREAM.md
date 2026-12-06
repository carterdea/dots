# Upstream

Source: [adamholter/frontend-skill](https://github.com/adamholter/frontend-skill).

Imported on 2026-12-03 from commit `2a0c5c85813f7094c7f28b143b50e327f843dea4`
The demo GIF is left out.

Local changes put Carter's global rules ahead of upstream's:

- Non-trivial UI goes through the `prototype` skill and waits for a pick, instead of choosing a direction without approval.
- A project's `DESIGN.md` palette, type and tokens win over a fresh palette.
- Removed the "too much at once" correction, which fights information-dense layouts.
- Removed the welcome for shaders and canvas rendering, which repaint continuously.
- Copy cleanup points at the local `unslop` skill.
- Script commands use `uv run` instead of `python3`.

`feedback/`, `TASTE.md`, and `work/` hold personal chat-derived data and stay
untracked through this directory's `.gitignore`. Run `SETUP.md` on each machine
to build the feedback library.
