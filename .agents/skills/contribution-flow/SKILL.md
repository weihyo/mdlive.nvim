---
name: contribution-flow
description: Repository contribution workflow for mdlive.nvim changes intended for commit. Covers Issue handling, branch setup, verification gates, commit and PR conventions, pre-merge squash-rebase, CI checks, rebase merge authorization, and local cleanup.
---

# Contribution flow

Run commands from the repository root. Follow `AGENTS.md` for coding and testing rules. Stop at the user's requested stage; implementing a change does not by itself authorize committing, pushing, or merging.

## Project settings

Maintain these repository-specific settings to match the project configuration; reference `.github/` templates instead of duplicating their checklists:

- **Default branch**: `main`
- **Language**: English
- **Issue policy**: Optional for focused bug fixes and small enhancements; link an Issue when tracking larger features or user-reported bugs. No `.github/ISSUE_TEMPLATE/` directory is configured.
- **PR template**: `.github/PULL_REQUEST_TEMPLATE.md`
- **Local gate**: `make check` (`hk check --all --check`, pure Lua unit tests, and Neovim 0.13 integration tests), plus `make terminal` on Unix for rendering or runtime changes. Doc-only edits still require `hk check --all --check` and `:helptags doc` validation when editing `doc/mdlive.txt`.
- **Required CI checks**: All jobs in `.github/workflows/ci.yml` (`Format and lint` and `Tests` matrix on Linux, macOS, and Windows).
- **Merge strategy**: Rebase merge after rebasing onto the latest `main` and squashing branch commits locally.
- **Commit convention override**: Inherit the default rules below.
- **Changelog**: `none` (no release tag yet; enable `CHANGELOG.md` rules once `v0.1.0` is released).

## Commit and PR conventions

Apply these rules to final branch commits and PR titles (because merges use `--rebase`, the final commits on the branch land directly on `main`):

- **No `type:` prefix**: Do not use Conventional Commits prefixes (`feat:`, `fix:`, `chore:`, etc.). A single change often spans implementation, refactoring, tests, and docs, so one type distorts the summary.
- **Subject**: Write one imperative sentence describing the observable outcome, not the action, with no trailing period. Write `Wrap wide table cells without conceal_lines`, not `fix table`; never use vague titles such as `update`, `wip`, or `fix bug`. Match the repository language (English).
- **Length and area**: Keep the subject within about 70 characters. Add an `area: ` prefix only when the change is focused on one subsystem and needs disambiguation from other areas.
- **Body**: Explain why the change is needed and any constraints users or maintainers need to know. Include a body only when the subject cannot convey the motivation or the change is substantial; write 2 to 5 sentences or bullets without listing every file or restating the diff.
- **Audience**: Write for a reader who has not seen the conversation. Omit investigation history, discarded approaches, intermediate edits, tool usage, and local commands. State actual constraints directly instead of backward-looking phrases such as "preserve existing behavior".
- **Atomicity**: Keep one verifiable goal per final commit, with implementation, tests, and docs together. Separate unrelated changes—especially template syncs, dependency upgrades, and releases. Each final commit must pass repository checks and revert cleanly on its own.
- **Template syncs and releases**: Name the adopted capability for template syncs, such as `Adopt hk pre-commit checks`. Use `Release vX.Y.Z` for releases.
- **Trailers**: Never add `Signed-off-by` or fabricate `Co-authored-by` emails. Omit `Assisted-by` trailers by default.
- **Branch naming**: Use a short, descriptive lowercase `kebab-case` slug without a Conventional Commits prefix (prefix with `<issue>-` when linked to an Issue, such as `12-wrap-wide-tables`).
- **Body files**: Allocate a separate `mktemp` file for each Issue or PR body, carry its absolute path across shells, delete only that file after successful creation, and retain it on failure for retry.

## 1. Issue (when applicable)

Reuse the task's existing Issue, including for delegated work. Follow Project settings to decide whether a new Issue is required before opening a PR.

```sh
issue_body=$(mktemp "${TMPDIR:-/tmp}/mdlive-issue.XXXXXX")
gh issue create --title "<subject>" --body-file "$issue_body"
```

Delete `$issue_body` after creation succeeds and record the Issue number as `<issue>`.

## 2. Workspace and branch

Inspect Git status before writing or switching branches.

When multi-agent workspace coordination (such as `coord` or `.agent-coordination/`) is active in this checkout, inspect active sessions and follow the coordinator's rules: register write scopes, verify `held_scopes`, and work in the returned worktree and branch. Do not switch an isolated coordination worktree to `main`.

In a shared worktree, designate one owner for staging, hooks, commits, pushes, and the PR, and record that owner and any Issue in handoffs; other workers edit only their held paths. Pause Git mutations if branch ownership or staged inputs are unclear. Never `stash`, `reset`, `clean`, or move someone else's changes to obtain a clean tree.

For an ordinary clean, unoccupied checkout, branch from fresh `main`:

```sh
git checkout main && git pull --ff-only &&
  git checkout -b "<kebab-slug>"
```

## 3. Implement and run the gate

Follow `AGENTS.md` and run the local verification gate defined in Project settings (`make check`, plus `make terminal` on Unix for runtime changes).

Nothing smaller replaces the selected gate; a single targeted test does not. Run read-only checks when files must not be modified.

## 4. Commit

Stage only ready task files, including additions and deletions. Review the staged diff and status, and leave unrelated edits unstaged:

```sh
git add -- "<task-path>"
git diff --cached
git status --short
git commit -m "<subject>"
```

Add a commit body when needed, and reference `<issue>` when linked (`Refs #<issue>` or `Closes #<issue>`). Never pass `--no-verify` to bypass failing hooks. Multiple intermediate commits are allowed while iterating on the PR branch, as long as they are rebased and squashed into clean, atomic commits before merge.

## 5. Push and open the PR

Prepare the PR body in a new `mktemp` file filled from `.github/PULL_REQUEST_TEMPLATE.md`:

```sh
pr_body=$(mktemp "${TMPDIR:-/tmp}/mdlive-pr.XXXXXX")
git push -u origin HEAD &&
  gh pr create --base main --title "<subject>" --body-file "$pr_body"
```

Delete `$pr_body` after creation succeeds. Report the PR URL and record its number as `<pr>`.

## 6. Review, pre-merge squash-rebase, and CI

During active review, push fix commits to the same branch without force-pushing mid-review unless explicitly authorized.

Once review feedback is resolved and before merging, rebase the branch onto the latest upstream `main` and squash intermediate commits locally into clean, atomic commit(s):

```sh
git fetch origin main &&
  git rebase origin/main
```

Re-run the local verification gate on the rewritten tip and push safely with `--force-with-lease`:

```sh
git push --force-with-lease origin HEAD
```

Never use bare `--force`. Wait for all required CI checks on the latest rebased PR head `<head-sha>`. Inspect failures with `gh run view "<run-id>" --log-failed`; never bypass failed, pending, or skipped required checks.

## 7. Merge when authorized

Merge only on explicit user instruction; "merge when CI passes" authorizes waiting and then merging. Merge using rebase merge:

```sh
gh pr merge "<pr>" --rebase --match-head-commit "<head-sha>"
```

## 8. Clean up and report

After an authorized merge, finish local cleanup by default without a second confirmation unless asked to retain the branch. Confirm `gh pr view "<pr>" --json state,headRefOid` shows `MERGED` at the local `<branch>` tip SHA, refresh `origin/main`, confirm every commit in `git cherry origin/main "<branch>"` is prefixed with `-`, and then switch back to `main`, pull `--ff-only`, delete the verified local branch (`git branch -d` or `git branch -D` only after parity confirmation), and run `git fetch --prune`.
