---
name: codex-worker
description: >-
  Dispatch scoped coding, unit testing, code review, and programmatic visual/asset tasks
  to local Codex CLI using `~/.codex/agents/*.toml` configs while Antigravity plans and integrates.
  Use when asked to delegate implementation, testing, code review, or diagram/SVG generation to Codex
  (e.g., "让 Codex 写代码", "派发给 Codex", "让 Codex review", "用 Codex 生图", "架构师+Codex 模式"),
  or whenever the user's personal rule (`~/.gemini/config/GEMINI.md`) enables default delegation.
---

# Codex Worker

Antigravity owns the plan, task boundaries, verification, and integration; Codex executes the task.
Use the wrapper at `scripts/run-codex.sh`. Requirements: macOS/Linux, Bash,
Python >= 3.11, and an authenticated Codex CLI supporting the requested flags.

## First-time setup (user preference)

Different users prefer different delegation habits. On the first activation of this skill,
check the current preference with `bash <skill-dir>/scripts/setup.sh --status`:

- If it prints `unconfigured`, ask the user once (using a short choice prompt) which mode they prefer:
  1. **Explicit (`explicit`)**: only dispatch to Codex when the user mentions Codex.
  2. **Default Architect + Worker (`default`)**: default non-trivial coding, tests, and code reviews to Codex; Antigravity plans, dispatches, verifies, and integrates.
  3. **Review-only default (`review-only`)**: Antigravity edits code directly, while code reviews/audits default to Codex.
- Apply their choice idempotently with:
  `bash <skill-dir>/scripts/setup.sh --mode <explicit|default|review-only> --no-install-agents`
  (writes a managed `<!-- codex-worker:begin --> ... <!-- codex-worker:end -->` block in
  `~/.gemini/config/GEMINI.md` without disturbing other rules; users can re-run `setup.sh` anytime to switch).
- If already configured (`explicit`, `default`, or `review-only`), proceed directly with the task.

## Preflight and roles

Run `bash <skill-dir>/scripts/run-codex.sh --doctor` to check the executable,
Python/tomllib, config syntax, and agent TOMLs without displaying credentials.
Run `--list-agents` when selecting a custom role; choose it with `--agent <name>`.
Starter configs are in [examples/agents](examples/agents/); copy only needed roles
into `${CODEX_HOME:-$HOME/.codex}/agents/`, preserving existing customizations.

| Mode | Default agent | Execution |
| --- | --- | --- |
| `coder` | `coding-worker.toml` | Implementation |
| `test` | `unit-test-worker.toml` | Focused tests |
| `review` | `code-improvement-advisor.toml` | Native `codex exec review` |
| `visual` | None | Programmatic assets (SVG/Mermaid/Canvas/Pillow); for AI raster mockups, generate in Antigravity first and pass via `--image` |
| `research` | None | Read-only investigation |

Model/effort: CLI overrides > selected agent > Codex config defaults.
Initial exec sandbox: CLI overrides > selected agent > workspace-write for
coder/test/visual, read-only for research. Review/resume use native Codex
config/session sandbox handling; the wrapper sandbox override applies to initial exec.
`--no-agent` skips agent loading. Initial prompts prepend agent instructions;
resume prompts rely on the existing session instructions.

## Compose and dispatch

Inspect workspace status and choose bounded ownership before dispatching.
Use a task template: [coder/test](resources/coder-task.md),
[review](resources/review-task.md), or [visual](resources/visual-task.md).
Store specifications and results under `<workspace>/.codex-tasks/`.
Use stable task IDs; reserve `-spec`, `-summary`, `-review`, `-test`, `-visual`,
and `-rework` for artifact suffixes so cleanup can group related files.

```bash
bash <skill-dir>/scripts/run-codex.sh --mode coder \
  --work-dir <workspace> --spec-file <workspace>/.codex-tasks/001-spec.md \
  --summary-file <workspace>/.codex-tasks/001-summary.md \
  --thread-file <workspace>/.codex-tasks/001.thread --timeout 600
```

The timeout defaults to 600 seconds; `--timeout 0` disables it. Timeout sends
SIGTERM to the process group, then SIGKILL after a five-second grace period,
and returns 124. JSONL events remain beside the summary as `.events.jsonl`.
The wrapper prints thread ID, available token totals, and failure diagnostics.
Successful coder/test/visual runs print workspace Git status and diff statistics.
These describe the supplied workspace, so inspect a managed worktree separately.

For review, choose **either** a native Git target (`--uncommitted`, `--base <branch>`, or
`--commit <sha>`, with optional `--title <text>` and **no** `--spec-file`) **or** a custom
prompt review (`--spec-file <file>` containing the requirements and selected diff, with **no**
Git target flag). Codex CLI rejects combining `[PROMPT]` (`-`) with Git review target flags.
Add `--structured-review` for the bundled [review schema](resources/review-schema.json),
or supply `--output-schema <file>` in any mode, including resume.
An explicit schema overrides the structured-review default.

```bash
# Native Git diff review (no --spec-file)
bash <skill-dir>/scripts/run-codex.sh --mode review --uncommitted \
  --structured-review --work-dir <workspace> \
  --summary-file <workspace>/.codex-tasks/001-review.json

# Custom spec / independent review (requirements + diff in --spec-file, no Git target flag)
bash <skill-dir>/scripts/run-codex.sh --mode review \
  --structured-review --work-dir <workspace> \
  --spec-file <workspace>/.codex-tasks/001-review-spec.md \
  --summary-file <workspace>/.codex-tasks/001-review.json
```

Other overrides: `--model`, `--reasoning-effort`, `--sandbox`, repeatable
`--image <path>` for execution/resume, `--worktree`, and `--skip-git-check`.
Review uses native review flags; image attachments apply to other modes.
Respect the host's existing execution permissions when launching the wrapper.

## Verify and rework

Read the final summary and inspect actual files, diffs, and relevant tests.
Resume the exact captured session for concrete corrections:

```bash
bash <skill-dir>/scripts/run-codex.sh --mode coder \
  --resume-file <workspace>/.codex-tasks/001.thread --work-dir <workspace> \
  --spec-file <workspace>/.codex-tasks/001-rework-1.md \
  --summary-file <workspace>/.codex-tasks/001-rework-1-summary.md
```

`--resume-thread <id>` is equivalent; `--resume-last` is less precise when
multiple sessions exist. Report changed files, commands/results, and limitations.

## Worktree lifecycle and cleanup

Use `--worktree` for isolated work. Locate the resulting tree using Codex output
and `git worktree list`; verify changes and tests inside that tree.
Review its diff against the original branch before integrating. Once authorized,
commit in that tree and merge or cherry-pick into the destination branch;
resolve conflicts and rerun the relevant checks. Preserve uncommitted changes
before removal. After integration, remove the tree with `git worktree remove
<path>` and delete its temporary branch only when no longer needed.
The wrapper neither merges nor removes worktrees automatically.

Prune completed task artifacts after inspecting them:
`bash <skill-dir>/scripts/run-codex.sh --clean --work-dir <workspace> --keep 5`.
The default retains five task prefixes ranked by newest member mtime;
`--keep 0` removes all contents. Cleanup includes directories and unlinks
symlinks without following them; a symlinked artifact root is rejected.
Do not clean artifacts belonging to running tasks.
See [README.md](README.md) for the full flag reference and offline tests.
