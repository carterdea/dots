---
name: clean-worktrees
description: Audit and clean agent-created Git worktrees, leftover worktree directories, and local branches whose upstream is gone. Use when disk usage appears inflated by `~/.codex/worktrees`, per-repo `.claude/worktrees`, `.worktrees`, other agent worktree roots, Git worktree metadata, detached worktrees, stale branch worktrees, `[gone]` branches, or when the user asks to map worktrees to pull requests before deletion.
---

# Clean Worktrees

Use this skill when any agent's worktree root is large, when `git worktree list` has accumulated cruft, when local branches are marked `[gone]`, or when the user asks which worktrees are safe to remove. Works for every harness that creates worktrees.

## Known Worktree Roots

Different agents use different conventions. Scan all that apply:

- **Codex**: `~/.codex/worktrees` (global, one dir per worktree)
- **T3 Code**: `~/.t3/worktrees/<repo>`
- **Claude Code**: per-repo, typically `<repo>/.claude/worktrees/*` or `<repo>/.worktrees/*`
- **OpenCode**: per-repo `<repo>/.opencode/worktrees/*` or shared `~/.config/opencode/worktrees`, depending on setup
- **Pi**: per-repo `<repo>/.pi/worktrees/*` or `~/.pi/agent/worktrees`
- **Manual**: any path created by `git worktree add <path> <branch>`

The default script mode scans **every registered worktree** for the target repo except the primary checkout, so all of the above are covered automatically. Use `--root` (repeatable) to narrow scope.

## Workflow

1. Measure disk first:
   ```bash
   df -h / /System/Volumes/Data
   du -sh ~/.codex/worktrees 2>/dev/null
   find . -maxdepth 3 -type d \( -name worktrees -o -name ".worktrees" \) -exec du -sh {} \; 2>/dev/null
   ```

2. Audit before cleanup. Locate `clean_worktrees.py` under whichever agent skill dir is installed (any of these symlink to the same file):
   - `~/.claude/skills/clean-worktrees/scripts/clean_worktrees.py`
   - `~/.agents/skills/clean-worktrees/scripts/clean_worktrees.py` (Codex)
   - `~/.config/opencode/skills/clean-worktrees/scripts/clean_worktrees.py`
   - `~/.pi/agent/skills/clean-worktrees/scripts/clean_worktrees.py`

   Audit-only (all worktrees for a repo):
   ```bash
   uv run ~/.claude/skills/clean-worktrees/scripts/clean_worktrees.py \
     --repo ~/path/to/repo \
     --audit-dir ~/.worktree-cleanup-audit \
     --min-age-hours 24
   ```

   Narrow to a specific root (repeatable):
   ```bash
   uv run ~/.claude/skills/clean-worktrees/scripts/clean_worktrees.py \
     --repo ~/path/to/repo \
     --root ~/.codex/worktrees \
     --root ~/path/to/repo/.claude/worktrees \
     --root ~/path/to/repo/.worktrees \
     --audit-dir ~/.worktree-cleanup-audit
   ```

3. Interpret risk:
   - **Clean detached worktrees**: safest to remove.
   - **Dirty detached worktrees**: back up status, diff, and untracked files before removal.
   - **Named branch worktrees without an open PR**: verify the branch tip is merged and check dirty status. A closed or missing PR alone proves nothing.
   - **Named branch worktrees with an open PR**: keep unless the user explicitly asks to remove them.
   - **Main checkout or non-worktree path**: never remove as part of automatic cleanup.
   - **Submodules**: the script reports `skip_submodules` for checkouts with Git links or submodule metadata. Review these separately, even if the parent checkout looks clean.

4. Apply cleanup only after the audit result is clear:
   ```bash
   uv run ~/.claude/skills/clean-worktrees/scripts/clean_worktrees.py \
     --repo ~/path/to/repo \
     --audit-dir ~/.worktree-cleanup-audit \
     --apply \
     --include-dirty \
     --min-age-hours 24
   ```

5. Prune repository metadata after removals (script already runs this on `--apply`, but safe to repeat):
   ```bash
   git -C ~/path/to/repo worktree prune
   ```

6. Verify:
   ```bash
   git -C ~/path/to/repo worktree list --porcelain
   du -sh ~/.codex/worktrees 2>/dev/null
   df -h / /System/Volumes/Data
   ```

## Local Eve sandboxes

Use the script before deleting an Eve checkout. Manual worktree removal can lose the ownership records. The default audit lists matched container IDs in `worktrees.json`. With `--apply`, the script backs up changed sandbox files before removing a checkout. It removes those exact stopped containers only after Git successfully removes the checkout.

For housekeeping without touching Git worktrees, branches, or leftover directories, audit with

```bash
uv run --offline --no-project --no-python-downloads python -B ~/.agents/skills/clean-worktrees/scripts/clean_worktrees.py --repo ~/Sites/rezio-app --sandboxes-only
```

Add `--apply` for the scheduled daily pass. It waits 24 hours after container exit. It records the ownership of stopped, finished sessions on clean linked checkouts, including those awaiting merge. If a checkout later disappears, the same container and exit time must still match and the recorded commit must be merged. An unknown orphan stays untouched.

- Scope is local Docker Desktop on macOS. The script matches the Eve session label to a unique workflow record in `.eve` or `agents/*/.eve` across registered worktrees. It skips the primary checkout, live dev servers, nonterminal workflows, mounts, restart policies, ambiguous matches, and dirty checkouts.
- The exact checkout commit must be an ancestor of the locally recorded `origin/HEAD`. Refresh the remote tracking refs separately if stale. Review squash merges separately. The daily pass does no network fetch.
- Find private backups under `~/.docker-sandbox-backups/eve/`. Each archive contains added and modified files from Docker's writable layer. Its manifest contains the structured Docker Engine change list, including deletions, and the SHA-256 digest. Keep these files private. Review old backups manually before discarding them.
- Before deleting a container, the script compares changed file contents against the backup and rechecks ownership across the current Git worktrees. Each Docker export has a ten-minute deadline. A timeout leaves the container in place.
- The container archive excludes host files. Preserve important ignored checkout data, including local workflow history, separately before worktree removal. A failed backup or changed session blocks removal. Never substitute a global Docker prune.
- For other Docker leftovers, such as Compose and portless stacks from merged or deleted checkouts, unused images and orphaned anonymous volumes, run the `clean-docker` skill after worktree cleanup.

## Nightly storage maintenance on the Mac mini

The 03:30 Arizona T3 job uses a separate entry point. Run a read-only assessment with

```bash
/opt/homebrew/bin/uv run --offline --no-project --no-python-downloads python -B ~/.agents/skills/clean-worktrees/scripts/nightly.py --repo ~/Sites/rezio-app
```

- Only the scheduled job adds `--apply` and one `--settled /absolute/worktree/path` per confirmed retired T3 checkout. Require settled, inactive threads for at least 24 hours, no open PR, no pending work and no other live thread at that path. If uncertain, omit the path. Never pass a wildcard. No branch deletion, Git metadata pruning or leftover directory moves.
- Containers must pass the existing ownership, 24-hour exit and backup checks. Unknown orphans stay. The job never starts Docker.
- A Git checkout needs exact merge ancestry, a clean and idle day, no open files or ongoing Git operations, and no unknown ignored data. Unique environment files stay. Missing PR information blocks branch cleanup. Detachments still need merge proof and T3 clearance.
- Eve history is shared by runs. Wait for every run to finish and all history to be idle for seven days. Verify a private compressed tar against the original data twice before retiring a checkout or its history. If other ignored files block checkout removal, only eligible history can retire. Backups in `~/.docker-sandbox-backups/eve/workflows/` use checkout-relative paths. Inspect them privately and restore to an empty directory. Backup retention is manual.
- Only this dedicated maintenance job can retire local Rezio template images. It checks exact labels, owner markers, source paths, containers and runtime snapshots across registered checkouts. A private receipt tracks the same image ID for 48 hours without references. A new reference resets that clock. No force, parent pruning or volume removal.
- QA cleanup only accepts marked disposable folders under `~/.cache/agent-qa/qa-*` after three idle days. A newer file, open handle, symlink or unexpected file type blocks removal.

The per-user LaunchAgent `com.dots.storage-watch` samples free space every 15 minutes. The target is 30 GiB. Below 25 GiB it runs a read-only assessment on entry and every six hours. Below 15 GiB it requests a local notification once, rearming after 17 GiB and a one-day cooldown. Inspect `~/.local/state/storage-watch/status.json` for the latest reading and assessment. Generate the plist with the same uv command, substituting `watch_storage.py --repo "$HOME/Sites/rezio-app" --plist`. Validate it with plutil before installing in `~/Library/LaunchAgents`. To stop monitoring, run `launchctl bootout gui/$(id -u)/com.dots.storage-watch` and move its plist out of LaunchAgents. Pause the separate T3 job to stop automatic cleanup.

## Pull Request Mapping

For named branch worktrees, map branches to PRs before deletion:

```bash
(cd <repo> && gh pr list --head <branch> --json number,title,url,state,headRefName,baseRefName)
```

Detached worktrees do not map cleanly to PRs by branch. Treat them as not PR-backed unless the worktree has a named branch or a remote branch can be inferred from local metadata.

## Gone Branch Cleanup

Use this only after the worktree audit is clear, because a branch marked `[gone]` can still have a local worktree with useful changes.

1. Refresh upstream state:
   ```bash
   git -C ~/path/to/repo fetch --prune
   git -C ~/path/to/repo branch -vv
   git -C ~/path/to/repo worktree list
   ```

2. Identify gone branches:
   ```bash
   git -C ~/path/to/repo branch -vv | grep ': gone]'
   ```

3. For each gone branch:
   - If it has a worktree, inspect that worktree first with `git -C <worktree-path> status --porcelain` and the audit script scoped to that path.
   - If it is dirty, save audit artifacts before removal.
   - If it has an open PR or looks active, keep it unless the user explicitly says to delete it.
   - If the branch is checked out in a clean/audited worktree, remove that worktree first with `git -C ~/path/to/repo worktree remove <path>`. Git cannot delete a branch while a linked worktree is using it.
   - Before deleting the branch, try `git -C ~/path/to/repo branch -d <branch>` so Git refuses unmerged commits.
   - If `-d` refuses, inspect `git -C ~/path/to/repo log --oneline <base>..<branch>` and save/merge/cherry-pick anything valuable before considering `-D`.
   - Use `git -C ~/path/to/repo worktree remove --force <path>` only after dirty work is saved, backed up, or explicitly approved for deletion.
   - Use `git -C ~/path/to/repo branch -D <branch>` only after the unmerged-commit check is understood and accepted.

4. Prune metadata after removals:
   ```bash
   git -C ~/path/to/repo worktree prune
   ```

## Safety Rules

- Default to audit-only.
- Do not delete by raw `rm` or `rm -rf`.
- Save audit artifacts under a dedicated audit directory, such as `~/.worktree-cleanup-audit`.
- For dirty worktrees, save:
  - `git status --porcelain`
  - `git diff --binary`
  - an archive of untracked files
- Skip worktrees modified within the configured age window, default `24` hours, to avoid deleting active sessions.
- Skip PR-backed branches unless the user explicitly says to delete them.
- Use Git's own `worktree remove` for registered worktrees. Reserve `--force` for approved dirty cleanup after backup.
- Move unregistered leftover directories (only under explicit `--root`) to `~/.Trash/worktrees/<timestamp>/` instead of deleting them directly. Override via `--trash-dir`.
