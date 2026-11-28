# antigravity-codex-worker

A local Codex CLI toolkit for Antigravity to dispatch coding, focused tests,
code reviews, research, and programmatic visual assets. Agent TOMLs provide
role instructions and defaults; the wrapper captures results and session IDs.

## Setup

Use macOS or Linux with Bash and Python **3.11+** (standard library only).
Install and authenticate [Codex CLI](https://github.com/openai/codex).
Your CLI must support `exec`, `exec review`, `exec resume`, `--output-schema`,
and `--worktree` for the corresponding features. No GNU `timeout` is required.

Install this skill into one of Antigravity's skill directories:

- **Antigravity official global directory**: `~/.gemini/config/skills/codex-worker/`
- **Project-local directory** (shared with one repo): `<project-root>/.agents/skills/codex-worker/`
- **Cross-agent global directory** (used by `npx skills add` and also discovered by Antigravity): `~/.agents/skills/codex-worker/`

Then run from inside the installed skill directory:

```bash
bash scripts/setup.sh
bash scripts/run-codex.sh --doctor
bash scripts/run-codex.sh --list-agents
```

Note that `--doctor` verifies the local wrapper, Codex CLI, Python, and TOML configs — not whether Antigravity discovered the skill. To confirm Antigravity loaded it, open `/skills` in Antigravity inside a project and verify `codex-worker` appears with the expected path.

`scripts/setup.sh` interactively asks how you prefer to delegate tasks and writes an
idempotent managed block into `~/.gemini/config/GEMINI.md` (preserving your other rules):

- `explicit` — only invoke Codex when you explicitly ask for it
- `default` — Architect + Worker: default coding, unit tests, and code review to Codex
- `review-only` — Antigravity edits code directly, while code review / audit defaults to Codex

You can also run it non-interactively (`bash scripts/setup.sh --mode default --install-agents`)
or inspect the current setting with `bash scripts/setup.sh --status`. If you skip `setup.sh`,
Antigravity will ask you once on first use of the skill.

Optional starter roles live in [examples/agents](examples/agents/):
`coding-worker.toml`, `unit-test-worker.toml`, and `code-improvement-advisor.toml`.
Copy selected files into `${CODEX_HOME:-$HOME/.codex}/agents/` without overwriting
existing roles. Select a model available to your account; example model names
are placeholders. No credentials belong in the starter files.

`--doctor` displays the Codex path/version, Python version/tomllib availability,
config presence/syntax (only model and reasoning effort values), and agent
counts/syntax. It never dumps config, headers, tokens, or TOML error source text.
Missing or unusable Codex/Python returns nonzero. Invalid TOML is reported but
does not fail the diagnostic command; absent configs are valid defaults.
`--list-agents` lists role metadata, without developer instructions.
`CODEX_HOME` selects the config directory; otherwise `~/.codex` is used.

## Run a task

```bash
bash scripts/run-codex.sh --mode coder --work-dir /path/to/repo \
  --spec-file /path/to/repo/.codex-tasks/001-spec.md \
  --summary-file /path/to/repo/.codex-tasks/001-summary.md \
  --thread-file /path/to/repo/.codex-tasks/001.thread --timeout 600

# Native Git diff review (omit --spec-file; Codex CLI rejects [PROMPT] with Git target flags)
bash scripts/run-codex.sh --mode review --uncommitted --structured-review \
  --work-dir /path/to/repo \
  --summary-file /path/to/repo/.codex-tasks/001-review.json

# Custom prompt-driven review (include requirements and diff in --spec-file; omit Git target flags)
bash scripts/run-codex.sh --mode review --structured-review \
  --work-dir /path/to/repo --spec-file /path/to/repo/.codex-tasks/001-review-spec.md \
  --summary-file /path/to/repo/.codex-tasks/001-review.json

bash scripts/run-codex.sh --mode coder --work-dir /path/to/repo \
  --resume-file /path/to/repo/.codex-tasks/001.thread \
  --spec-file /path/to/repo/.codex-tasks/001-rework-1.md \
  --summary-file /path/to/repo/.codex-tasks/001-rework-1-summary.md
```

Default roles: coder → coding-worker, test → unit-test-worker, review →
code-improvement-advisor; visual/research use config defaults.
Model/effort precedence is flags > agent TOML > Codex config.
Initial exec sandbox precedence is flags > agent TOML > mode fallback
(workspace-write for coder/test/visual, read-only for research). Review/resume
use native Codex config/session sandbox handling; wrapper sandbox settings apply
only to initial exec. Role developer instructions are prepended only
on the initial run, so exact-thread resume avoids duplication.

## Flags

| Flag | Purpose |
| --- | --- |
| `--mode coder\|test\|review\|visual\|research` | Task mode; default coder |
| `--spec-file FILE` | Nonempty task specification read on stdin |
| `--summary-file FILE` | Last-message destination; events go to `FILE.events.jsonl` |
| `--work-dir DIR` | Workspace; default current directory |
| `--agent NAME` | Custom agent by filename stem or TOML name; hyphens/underscores normalize |
| `--no-agent` | Skip role loading |
| `--model MODEL`, `--reasoning-effort LEVEL` | Per-task overrides |
| `--sandbox POLICY` | Initial exec sandbox override; review/resume use native handling |
| `--thread-file FILE` | Save the first JSONL thread ID |
| `--resume-file FILE`, `--resume-thread ID`, `--resume-last` | Mutually exclusive resume targets |
| `--uncommitted`, `--base BRANCH`, `--commit SHA` | Mutually exclusive review targets |
| `--title TEXT` | Optional review title |
| `--output-schema FILE` | Forward a JSON Schema to exec/review/resume |
| `--structured-review` | Review only: default to bundled strict review schema |
| `--timeout SECONDS` | Nonnegative integer; default 600, 0 disables |
| `--worktree` | Ask Codex for a managed isolated Git worktree |
| `--image FILE` | Repeatable image attachment for exec/resume |
| `--skip-git-check` | Forward `--skip-git-repo-check` |
| `--list-agents` | Discover configured roles and exit |
| `--doctor` | Read-only environment/config diagnostics and exit |
| `--clean` | Prune workspace `.codex-tasks/` and exit |
| `--keep N` | With clean: retain N newest task prefixes; default 5 |

`CODEX_WORKER_BIN` overrides executable lookup and must name an executable file.
Otherwise the wrapper searches PATH and conventional local install locations.
Administrative commands need no specification or summary; clean/list do not
require a Codex executable. All commands require Python 3.11+.

The Python subprocess runner writes stdout/stderr to files, avoiding pipe
backpressure. On timeout it sends SIGTERM to the whole process group, allows
five seconds for shutdown, then sends SIGKILL and exits **124**. Partial JSONL
is retained. On failure the wrapper prints the last five JSONL error messages
and last twenty stderr lines. Available input/cached-input/output token usage
is totaled across usage events. These local logs may contain task content;
manage them like other workspace artifacts.

On success, coder/test/visual print `git status --short` and `git diff --stat`
for the supplied workspace when Git recognizes a repository. For managed
worktrees, separately inspect the resulting tree. The existing local Git exclude
mechanism keeps task artifacts out of status in ordinary repositories.

## Worktrees and artifact cleanup

Follow the [skill workflow](SKILL.md) to plan, dispatch, inspect, and rework.
With `--worktree`, use `git worktree list` and Codex output to locate changes.
Test and review inside that tree, then commit and merge/cherry-pick only with
authorization. Verify the integrated result before removing the tree with
`git worktree remove <path>`. Delete its temporary branch when no longer needed.
No merge, commit, or worktree cleanup happens automatically.

```bash
bash scripts/run-codex.sh --clean --work-dir /path/to/repo --keep 5
# Removes every artifact; inspect first and stop running tasks before cleanup.
bash scripts/run-codex.sh --clean --work-dir /path/to/repo --keep 0
```

Cleanup groups artifacts by the task ID before reserved suffixes `-spec`,
`-summary`, `-review`, `-test`, `-visual`, `-rework`, or the first extension.
For example `feature-one-spec.md`, `feature-one-summary.md.events.jsonl`,
`feature-one.thread`, and `feature-one-rework-1.md` belong to `feature-one`.
Avoid those reserved suffix words within task IDs. Each group is ranked by its
newest member's mtime. Cleanup includes nested artifact directories, unlinks
symlinks without following their targets, and rejects a symlinked `.codex-tasks`
root. It does not inspect whether a task is active.

## Offline verification

```bash
bash -n scripts/run-codex.sh scripts/setup.sh tests/test-run-codex.sh tests/test-setup.sh
bash tests/test-run-codex.sh
bash tests/test-setup.sh
python3 -m json.tool resources/review-schema.json >/dev/null
```

Tests use isolated temporary workspaces, a mock Codex executable, and mock Git
responses; they make **zero API calls**, perform no git initialization/commits,
and do not touch real workspace artifacts or account configuration.

## License

[MIT](LICENSE).
