---
name: clean-docker
description: Audit and remove local Docker Desktop leftovers from deleted or merged checkouts. Use when Docker disk usage grows, after worktree cleanup, for portless compose stacks from merged branches, stopped containers, dangling or unused images, and orphaned anonymous volumes. Never a blanket prune.
---

# Clean Docker

Retire Docker objects whose owner is gone. Run `clean-worktrees` first, since removing a checkout is what turns its containers into leftovers.

```bash
uv run --no-project python -B ~/.claude/skills/clean-docker/scripts/clean_docker.py          # audit
uv run --no-project python -B ~/.claude/skills/clean-docker/scripts/clean_docker.py --apply  # remove
```

The script talks only to the Docker Desktop socket, never another context. It removes in order, containers then images then volumes, and takes a fresh inspection before each stage. It never forces a removal.

## What it removes

- **Stopped Compose containers** stopped for at least 24 hours whose `com.docker.compose.project.working_dir` no longer exists or is a clean linked worktree merged into `origin/HEAD`. `portless compose up` names each worktree's project after its checkout, so merged portless stacks retire here.
- **Images no container uses.** Dangling images and Compose-built images (including portless compose builds from merged branches) after 24 hours. Pulled images after 14 days since they were last tagged.
- **Anonymous volumes** with a 64-character hash name, no labels, no container attached, created at least 7 days ago. These come from test databases and `compose down` without `-v`.

## What it keeps

- Running containers, and anything from a primary checkout, a dirty worktree or an unmerged worktree.
- Containers without a Compose working directory, such as the Supabase CLI stacks.
- Named volumes. Review those by hand, and back up a volume before removing it.
- Eve sandbox containers and template images. The `clean-worktrees` nightly job owns them.

## Disk notes

- `Docker.raw` reports its maximum size. Check real usage with `ls -ls` or `docker system df`.
- Docker Desktop's disk usage limit is a hard cap, not a purge. Lowering the disk image size deletes every image and container.
- Space returns to macOS within seconds of a removal for `Docker.raw`.
