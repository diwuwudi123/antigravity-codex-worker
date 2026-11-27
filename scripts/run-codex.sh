#!/usr/bin/env bash
set -euo pipefail

MODE="coder"
AGENT=""
NO_AGENT=0
LIST_AGENTS=0
SPEC_FILE=""
SUMMARY_FILE=""
THREAD_FILE=""
RESUME_THREAD=""
RESUME_FILE=""
RESUME_LAST=0
WORK_DIR="$(pwd)"
SANDBOX=""
MODEL=""
REASONING_EFFORT=""
WORKTREE=0
SKIP_GIT_CHECK=0
REVIEW_UNCOMMITTED=0
REVIEW_BASE=""
REVIEW_COMMIT=""
REVIEW_TITLE=""
IMAGES=()
TIMEOUT=600
OUTPUT_SCHEMA=""
STRUCTURED_REVIEW=0
DOCTOR=0
CLEAN=0
KEEP=5
KEEP_SET=0

fail() { echo "[CODEX-WORKER] $*" >&2; exit 2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode|--agent|--spec-file|--summary-file|--thread-file|--resume-thread|--resume-file|--work-dir|--sandbox|--model|--reasoning-effort|--base|--commit|--title|--image|--timeout|--output-schema|--keep)
      [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || fail "$1 requires a value." ;;
  esac
  case "$1" in
    --timeout)          TIMEOUT="$2"; shift 2 ;;
    --output-schema)    OUTPUT_SCHEMA="$2"; shift 2 ;;
    --structured-review) STRUCTURED_REVIEW=1; shift ;;
    --doctor)           DOCTOR=1; shift ;;
    --clean)            CLEAN=1; shift ;;
    --keep)             KEEP="$2"; KEEP_SET=1; shift 2 ;;
    --mode)             MODE="$2"; shift 2 ;;
    --agent)            AGENT="$2"; shift 2 ;;
    --no-agent)         NO_AGENT=1; shift ;;
    --list-agents)      LIST_AGENTS=1; shift ;;
    --spec-file)        SPEC_FILE="$2"; shift 2 ;;
    --summary-file)     SUMMARY_FILE="$2"; shift 2 ;;
    --thread-file)      THREAD_FILE="$2"; shift 2 ;;
    --resume-thread)    RESUME_THREAD="$2"; shift 2 ;;
    --resume-file)      RESUME_FILE="$2"; shift 2 ;;
    --resume-last)      RESUME_LAST=1; shift ;;
    --work-dir)         WORK_DIR="$2"; shift 2 ;;
    --sandbox)          SANDBOX="$2"; shift 2 ;;
    --model)            MODEL="$2"; shift 2 ;;
    --reasoning-effort) REASONING_EFFORT="$2"; shift 2 ;;
    --worktree)         WORKTREE=1; shift ;;
    --skip-git-check)   SKIP_GIT_CHECK=1; shift ;;
    --uncommitted)      REVIEW_UNCOMMITTED=1; shift ;;
    --base)             REVIEW_BASE="$2"; shift 2 ;;
    --commit)           REVIEW_COMMIT="$2"; shift 2 ;;
    --title)            REVIEW_TITLE="$2"; shift 2 ;;
    --image)            IMAGES+=("$2"); shift 2 ;;
    *)
      echo "[CODEX-WORKER] Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

CODEX_HOME_DIR="${CODEX_HOME:-$HOME/.codex}"
[[ "$TIMEOUT" =~ ^[0-9]+$ ]] || fail "--timeout must be a nonnegative integer."
[[ "$KEEP" =~ ^[0-9]+$ ]] || fail "--keep must be a nonnegative integer."
[[ "$KEEP_SET" -eq 0 || "$CLEAN" -eq 1 ]] || fail "--keep requires --clean."
[[ $((DOCTOR + CLEAN + LIST_AGENTS)) -le 1 ]] || fail "Choose only one of --doctor, --clean, --list-agents."
case "$MODE" in coder|test|review|visual|research) ;; *) fail "Invalid --mode: $MODE" ;; esac
[[ "$STRUCTURED_REVIEW" -eq 0 || "$MODE" == review ]] || fail "--structured-review requires --mode review."
[[ -z "$AGENT" || "$NO_AGENT" -eq 0 ]] || fail "--agent conflicts with --no-agent."
REVIEW_TARGETS=$REVIEW_UNCOMMITTED
[[ -z "$REVIEW_BASE" ]] || REVIEW_TARGETS=$((REVIEW_TARGETS + 1))
[[ -z "$REVIEW_COMMIT" ]] || REVIEW_TARGETS=$((REVIEW_TARGETS + 1))
[[ "$REVIEW_TARGETS" -le 1 ]] || fail "Choose only one review target."
[[ "$MODE" == review || ( "$REVIEW_TARGETS" -eq 0 && -z "$REVIEW_TITLE" ) ]] || fail "Review target flags require --mode review."
RESUME_TARGETS=$RESUME_LAST
[[ -z "$RESUME_THREAD" ]] || RESUME_TARGETS=$((RESUME_TARGETS + 1))
[[ -z "$RESUME_FILE" ]] || RESUME_TARGETS=$((RESUME_TARGETS + 1))
[[ "$RESUME_TARGETS" -le 1 ]] || fail "Choose only one resume target."
[[ "$MODE" != review || "$RESUME_TARGETS" -eq 0 ]] || fail "Review cannot resume a thread."

if ! command -v python3 >/dev/null 2>&1 || ! python3 -c 'import sys, tomllib; sys.exit(sys.version_info < (3, 11))' 2>/dev/null; then
  echo "[CODEX-WORKER] python3 >= 3.11 with tomllib is required." >&2
  exit 127
fi

CODEX_BIN=""
if [[ -n "${CODEX_WORKER_BIN:-}" ]]; then
  [[ -f "$CODEX_WORKER_BIN" && -x "$CODEX_WORKER_BIN" ]] || fail "CODEX_WORKER_BIN must name an executable file."
  CODEX_BIN="$(python3 -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "$CODEX_WORKER_BIN")"
elif command -v codex >/dev/null 2>&1; then
  CODEX_BIN="$(command -v codex)"
elif [[ -x "$HOME/.nvm/npm-global/bin/codex" ]]; then
  CODEX_BIN="$HOME/.nvm/npm-global/bin/codex"
elif [[ -x "$HOME/.codex/packages/standalone/current/bin/codex" ]]; then
  CODEX_BIN="$HOME/.codex/packages/standalone/current/bin/codex"
fi

if [[ "$DOCTOR" -eq 1 ]]; then
  python3 - "$CODEX_HOME_DIR" "$CODEX_BIN" <<'PY'
import pathlib, re, subprocess, sys, tomllib
home, binary = pathlib.Path(sys.argv[1]), sys.argv[2]
print("[CODEX-WORKER] Doctor")
print(f"  codex binary: {binary or 'MISSING'}")
ok = bool(binary)
if binary:
    try:
        result = subprocess.run([binary, "--version"], capture_output=True, text=True, timeout=10)
        # Display only a version number, never arbitrary subprocess output.
        match = re.fullmatch(r"(?:codex(?:-cli)?\s+)?(\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.]+)?)", result.stdout.strip())
        print(f"  codex version: {match[1] if match and result.returncode == 0 else 'unavailable'}")
        ok &= result.returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        print("  codex version: unavailable")
        ok = False
print(f"  python3: {sys.version.split()[0]} | tomllib: available")
print(f"  CODEX_HOME: {home}")
def load(path):
    try:
        with path.open('rb') as handle:
            data = tomllib.load(handle)
        print(f"  {path.name}: valid")
        return data
    except (OSError, ValueError):
        print(f"  {path.name}: INVALID (unreadable or malformed TOML)")
        return None
config = home / 'config.toml'
if config.exists():
    data = load(config)
    if data is not None:
        for key in ('model', 'model_reasoning_effort'):
            value = data.get(key)
            if isinstance(value, str):
                print(f"    {key}: {value!r}")
else:
    print('  config.toml: absent (defaults apply)')
files = sorted((home / 'agents').glob('*.toml'))
print(f"  agents: {len(files)}")
for path in files:
    load(path)
sys.exit(0 if ok else 1)
PY
  exit $?
fi

if [[ "$CLEAN" -eq 1 ]]; then
  [[ -d "$WORK_DIR" ]] || fail "Work directory does not exist: $WORK_DIR"
  python3 - "$WORK_DIR" "$KEEP" <<'PY'
import pathlib, re, shutil, sys
root = pathlib.Path(sys.argv[1]) / '.codex-tasks'
if root.is_symlink():
    sys.exit('[CODEX-WORKER] Refusing to clean a symlinked .codex-tasks directory.')
if not root.exists():
    print('[CODEX-WORKER] Clean: removed 0 files (no artifacts).')
    sys.exit(0)
if not root.is_dir():
    sys.exit('[CODEX-WORKER] .codex-tasks is not a directory.')
groups = {}
for path in root.iterdir():
    # Reserved suffixes distinguish task artifacts while preserving hyphenated IDs.
    prefix = re.split(r'-(?:spec|summary|review|test|visual|rework)(?=[-.]|$)|\.', path.name, maxsplit=1)[0]
    groups.setdefault(prefix, []).append(path)
ordered = sorted(groups.values(), key=lambda paths: (max(p.lstat().st_mtime_ns for p in paths), paths[0].name), reverse=True)
removed = 0
for paths in ordered[int(sys.argv[2]):]:
    for path in paths:
        if path.is_dir() and not path.is_symlink():
            removed += sum(1 for p in path.rglob('*') if p.is_file() or p.is_symlink())
            shutil.rmtree(path)
        else:
            path.unlink()
            removed += 1
print(f'[CODEX-WORKER] Clean: removed {removed} files; kept {min(len(groups), int(sys.argv[2]))} task prefixes.')
PY
  exit $?
fi

# Dynamic sub-agent discovery: list all ~/.codex/agents/*.toml configs and exit
if [[ "$LIST_AGENTS" -eq 1 ]]; then
  python3 - "$CODEX_HOME_DIR" <<'PY'
import pathlib, sys, tomllib

agents_dir = pathlib.Path(sys.argv[1]) / "agents"
if not agents_dir.is_dir():
    print(f"[CODEX-WORKER] No agents directory found at: {agents_dir}")
    sys.exit(0)

files = sorted(agents_dir.glob("*.toml"))
if not files:
    print(f"[CODEX-WORKER] No *.toml sub-agents found in: {agents_dir}")
    sys.exit(0)

print(f"Discovered Codex sub-agents in {agents_dir}:")
for p in files:
    try:
        d = tomllib.loads(p.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        print(f"- {p.stem}: [parse error: invalid or unreadable TOML]")
        continue
    name = d.get("name", p.stem)
    model = d.get("model", "(default)")
    effort = d.get("model_reasoning_effort", "(default)")
    sandbox = d.get("sandbox_mode", "(mode default)")
    desc = " ".join(str(d.get("description", "")).split())
    if len(desc) > 160:
        desc = desc[:157] + "..."
    print(f"- {p.stem} (name={name}) | model={model} | effort={effort} | sandbox={sandbox}")
    if desc:
        print(f"  description: {desc}")
PY
  exit 0
fi

# Default mode -> $CODEX_HOME/agents/<agent>.toml mapping (unless --agent or --no-agent is set)
if [[ -z "$AGENT" && "$NO_AGENT" -eq 0 ]]; then
  case "$MODE" in
    coder)    AGENT="coding-worker" ;;
    test)     AGENT="unit-test-worker" ;;
    review)   AGENT="code-improvement-advisor" ;;
    visual|research) AGENT="" ;;
    *)
      echo "[CODEX-WORKER] Invalid --mode: $MODE (expected: coder|test|review|visual|research)" >&2
      exit 2
      ;;
  esac
fi

HAS_REVIEW_TARGET=0
if [[ "$REVIEW_UNCOMMITTED" -eq 1 || -n "$REVIEW_BASE" || -n "$REVIEW_COMMIT" ]]; then
  HAS_REVIEW_TARGET=1
fi

if [[ -z "$SUMMARY_FILE" ]]; then
  echo "[CODEX-WORKER] --summary-file is required." >&2
  exit 2
fi

if [[ "$MODE" == "review" && "$HAS_REVIEW_TARGET" -eq 1 ]]; then
  if [[ -n "$SPEC_FILE" ]]; then
    echo "[CODEX-WORKER] In --mode review, --spec-file cannot be combined with --uncommitted, --base, or --commit (Codex CLI rejects [PROMPT] with Git review targets). Omit --spec-file for native Git review, or omit Git target flags and put requirements + diff in --spec-file for custom review." >&2
    exit 2
  fi
else
  if [[ -z "$SPEC_FILE" ]]; then
    echo "[CODEX-WORKER] --spec-file and --summary-file are required." >&2
    exit 2
  fi
fi

if [[ ! -d "$WORK_DIR" ]]; then
  echo "[CODEX-WORKER] Work directory does not exist: $WORK_DIR" >&2
  exit 2
fi

if [[ -n "$SPEC_FILE" && ! -s "$SPEC_FILE" ]]; then
  echo "[CODEX-WORKER] Spec file missing or empty: $SPEC_FILE" >&2
  exit 2
fi

if [[ -z "$CODEX_BIN" ]]; then
  echo "[CODEX-WORKER] Could not locate codex executable." >&2
  exit 127
fi

if [[ "$STRUCTURED_REVIEW" -eq 1 && -z "$OUTPUT_SCHEMA" ]]; then
  OUTPUT_SCHEMA="$(cd "$(dirname "${BASH_SOURCE[0]}")/../resources" && pwd)/review-schema.json"
fi
if [[ -n "$OUTPUT_SCHEMA" ]]; then
  [[ -f "$OUTPUT_SCHEMA" ]] || fail "Output schema does not exist: $OUTPUT_SCHEMA"
  OUTPUT_SCHEMA="$(python3 -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "$OUTPUT_SCHEMA")"
fi
# Resolve caller-relative paths before the subprocess changes its working directory.
WORK_DIR="$(cd "$WORK_DIR" && pwd)"
if [[ -n "$SPEC_FILE" ]]; then
  SPEC_FILE="$(python3 -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "$SPEC_FILE")"
fi
SUMMARY_FILE="$(python3 -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "$SUMMARY_FILE")"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

# Resolve sub-agent TOML from ~/.codex/agents/ (matches filename stem or TOML `name`)
AGENT_TOML=""
AGENT_MODEL=""
AGENT_EFFORT=""
AGENT_SANDBOX=""
AGENT_INSTRUCTIONS_FILE=""

if [[ -n "$AGENT" && "$NO_AGENT" -eq 0 ]]; then
  AGENT_META_FILE="$TEMP_DIR/agent-meta"
  AGENT_INSTRUCTIONS_FILE="$TEMP_DIR/agent-instructions"

  python3 - "$CODEX_HOME_DIR" "$AGENT" "$AGENT_META_FILE" "$AGENT_INSTRUCTIONS_FILE" <<'PY'
import pathlib, sys, tomllib

codex_home = pathlib.Path(sys.argv[1])
target = sys.argv[2].strip()
meta_out = pathlib.Path(sys.argv[3])
inst_out = pathlib.Path(sys.argv[4])
agents_dir = codex_home / "agents"

matched_path = None
matched_data = None
if agents_dir.is_dir():
    norm = target.replace("_", "-").lower()
    for p in sorted(agents_dir.glob("*.toml")):
        try:
            data = tomllib.loads(p.read_text(encoding="utf-8"))
        except Exception:
            continue
        stem = p.stem.replace("_", "-").lower()
        name = str(data.get("name", "")).replace("_", "-").lower()
        if target == p.stem or target == data.get("name") or norm in (stem, name):
            matched_path = p
            matched_data = data
            break

if matched_path is None:
    meta_out.write_text("", encoding="utf-8")
    inst_out.write_text("", encoding="utf-8")
    sys.exit(0)

lines = [
    f"AGENT_TOML={matched_path}",
    f"AGENT_MODEL={matched_data.get('model', '')}",
    f"AGENT_EFFORT={matched_data.get('model_reasoning_effort', '')}",
    f"AGENT_SANDBOX={matched_data.get('sandbox_mode', '')}",
]
meta_out.write_text("\n".join(lines) + "\n", encoding="utf-8")
inst = matched_data.get("developer_instructions", "")
inst_out.write_text(inst.strip() + "\n" if inst else "", encoding="utf-8")
PY

  if [[ -s "$AGENT_META_FILE" ]]; then
    while IFS='=' read -r k v; do
      case "$k" in
        AGENT_TOML)    AGENT_TOML="$v" ;;
        AGENT_MODEL)   AGENT_MODEL="$v" ;;
        AGENT_EFFORT)  AGENT_EFFORT="$v" ;;
        AGENT_SANDBOX) AGENT_SANDBOX="$v" ;;
      esac
    done < "$AGENT_META_FILE"
  else
    echo "[CODEX-WORKER] Warning: sub-agent '$AGENT' not found in ~/.codex/agents/; falling back to config.toml defaults." >&2
  fi
fi

# Apply defaults: CLI flags > sub-agent TOML > mode fallback > config.toml default
[[ -z "$MODEL" && -n "$AGENT_MODEL" ]] && MODEL="$AGENT_MODEL"
[[ -z "$REASONING_EFFORT" && -n "$AGENT_EFFORT" ]] && REASONING_EFFORT="$AGENT_EFFORT"
if [[ -z "$SANDBOX" ]]; then
  if [[ -n "$AGENT_SANDBOX" ]]; then
    SANDBOX="$AGENT_SANDBOX"
  else
    case "$MODE" in
      coder|test|visual) SANDBOX="workspace-write" ;;
      review|research)   SANDBOX="read-only" ;;
    esac
  fi
fi

# Resolve resume thread ID if --resume-file is provided
if [[ -n "$RESUME_FILE" ]]; then
  if [[ ! -s "$RESUME_FILE" ]]; then
    echo "[CODEX-WORKER] Resume thread file missing or empty: $RESUME_FILE" >&2
    exit 2
  fi
  RESUME_THREAD="$(tr -d '[:space:]' < "$RESUME_FILE")"
  [[ -n "$RESUME_THREAD" ]] || fail "Resume thread file contains no thread ID."
fi

if ! python3 - "$SPEC_FILE" "$SUMMARY_FILE" "${SUMMARY_FILE}.events.jsonl" "$THREAD_FILE" "$OUTPUT_SCHEMA" <<'PY'
import pathlib, sys
inputs = [pathlib.Path(value).resolve() for value in (sys.argv[1], sys.argv[5]) if value]
outputs = [pathlib.Path(value).resolve() for value in sys.argv[2:5] if value]
for index, output in enumerate(outputs):
    for other in inputs + outputs[:index]:
        if output == other or (output.exists() and other.exists() and output.samefile(other)):
            sys.exit('[CODEX-WORKER] Input, schema, summary, events, and thread paths must not overlap.')
PY
then
  exit 2
fi
mkdir -p "$(dirname "$SUMMARY_FILE")"
rm -f "$SUMMARY_FILE"
EVENTS_FILE="${SUMMARY_FILE}.events.jsonl"
rm -f "$EVENTS_FILE"

# Keep .codex-tasks/ out of git status without touching tracked .gitignore
if [[ -d "$WORK_DIR/.git" && -f "$WORK_DIR/.git/info/exclude" ]]; then
  if ! grep -qxF ".codex-tasks/" "$WORK_DIR/.git/info/exclude"; then
    printf "\n# Antigravity codex-worker task artifacts\n.codex-tasks/\n" >> "$WORK_DIR/.git/info/exclude"
  fi
fi

IS_RESUME=0
if [[ -n "$RESUME_THREAD" || "$RESUME_LAST" -eq 1 ]]; then
  IS_RESUME=1
fi

# Prepend sub-agent developer_instructions on initial run (skip on resume or native Git review without stdin prompt)
INPUT_SPEC="/dev/null"
COMBINED_SPEC=""
if [[ -n "$SPEC_FILE" ]]; then
  INPUT_SPEC="$SPEC_FILE"
  if [[ "$IS_RESUME" -eq 0 && -n "$AGENT_INSTRUCTIONS_FILE" && -s "$AGENT_INSTRUCTIONS_FILE" ]]; then
    COMBINED_SPEC="$TEMP_DIR/combined-spec"
    {
      printf "# Active Sub-Agent Role & Constraints (loaded from %s)\n\n" "$AGENT_TOML"
      cat "$AGENT_INSTRUCTIONS_FILE"
      printf "\n---\n\n"
      cat "$SPEC_FILE"
    } > "$COMBINED_SPEC"
    INPUT_SPEC="$COMBINED_SPEC"
  fi
fi

# Build command arguments according to codex-cli 0.172+ subcommand grammar
ARGS=("exec")
SCHEMA_ARGS=()
[[ -z "$OUTPUT_SCHEMA" ]] || SCHEMA_ARGS=("--output-schema" "$OUTPUT_SCHEMA")

if [[ "$MODE" == "review" ]]; then
  ARGS+=("review")
  if [[ "$REVIEW_UNCOMMITTED" -eq 1 ]]; then
    ARGS+=("--uncommitted")
  fi
  if [[ -n "$REVIEW_BASE" ]]; then
    ARGS+=("--base" "$REVIEW_BASE")
  fi
  if [[ -n "$REVIEW_COMMIT" ]]; then
    ARGS+=("--commit" "$REVIEW_COMMIT")
  fi
  if [[ -n "$REVIEW_TITLE" ]]; then
    ARGS+=("--title" "$REVIEW_TITLE")
  fi
  if [[ "$WORKTREE" -eq 1 ]]; then
    ARGS+=("--worktree")
  fi
  if [[ "$SKIP_GIT_CHECK" -eq 1 ]]; then
    ARGS+=("--skip-git-repo-check")
  fi
  if [[ -n "$MODEL" ]]; then
    ARGS+=("--model" "$MODEL")
  fi
  if [[ -n "$REASONING_EFFORT" ]]; then
    ARGS+=("-c" "model_reasoning_effort=\"$REASONING_EFFORT\"")
  fi
  if [[ "$HAS_REVIEW_TARGET" -eq 1 ]]; then
    ARGS+=(${SCHEMA_ARGS[@]+"${SCHEMA_ARGS[@]}"} "--json" "--output-last-message" "$SUMMARY_FILE")
  else
    ARGS+=(${SCHEMA_ARGS[@]+"${SCHEMA_ARGS[@]}"} "--json" "--output-last-message" "$SUMMARY_FILE" "-")
  fi
elif [[ "$IS_RESUME" -eq 1 ]]; then
  ARGS+=("resume")
  if [[ "$WORKTREE" -eq 1 ]]; then
    ARGS+=("--worktree")
  fi
  if [[ "$SKIP_GIT_CHECK" -eq 1 ]]; then
    ARGS+=("--skip-git-repo-check")
  fi
  if [[ -n "$MODEL" ]]; then
    ARGS+=("--model" "$MODEL")
  fi
  if [[ -n "$REASONING_EFFORT" ]]; then
    ARGS+=("-c" "model_reasoning_effort=\"$REASONING_EFFORT\"")
  fi
  for img in ${IMAGES[@]+"${IMAGES[@]}"}; do
    ARGS+=("--image" "$img")
  done
  ARGS+=(${SCHEMA_ARGS[@]+"${SCHEMA_ARGS[@]}"} "--json" "--output-last-message" "$SUMMARY_FILE")
  if [[ -n "$RESUME_THREAD" ]]; then
    ARGS+=("$RESUME_THREAD")
  else
    ARGS+=("--last")
  fi
  ARGS+=("-")
else
  ARGS+=("--cd" "$WORK_DIR" "--sandbox" "$SANDBOX" "--color" "never")
  if [[ "$WORKTREE" -eq 1 ]]; then
    ARGS+=("--worktree")
  fi
  if [[ "$SKIP_GIT_CHECK" -eq 1 ]]; then
    ARGS+=("--skip-git-repo-check")
  fi
  if [[ -n "$MODEL" ]]; then
    ARGS+=("--model" "$MODEL")
  fi
  if [[ -n "$REASONING_EFFORT" ]]; then
    ARGS+=("-c" "model_reasoning_effort=\"$REASONING_EFFORT\"")
  fi
  for img in ${IMAGES[@]+"${IMAGES[@]}"}; do
    ARGS+=("--image" "$img")
  done
  ARGS+=(${SCHEMA_ARGS[@]+"${SCHEMA_ARGS[@]}"} "--json" "--output-last-message" "$SUMMARY_FILE" "-")
fi

echo "[CODEX-WORKER] Binary  : $CODEX_BIN"
echo "[CODEX-WORKER] Mode    : $MODE | Agent: ${AGENT_TOML:-(none)} | Sandbox: $SANDBOX | Worktree: $WORKTREE | Resume: ${RESUME_THREAD:-$RESUME_LAST}"
echo "[CODEX-WORKER] WorkDir : $WORK_DIR"
echo "[CODEX-WORKER] Model   : ${MODEL:-(config.toml default)} | Effort: ${REASONING_EFFORT:-(config.toml default)}"
echo "[CODEX-WORKER] Spec    : ${SPEC_FILE:-(none; native git review)}"
echo "[CODEX-WORKER] Summary : $SUMMARY_FILE"
echo "------------------------------------------------------------"

STDERR_FILE="$TEMP_DIR/stderr"
set +e
python3 - "$TIMEOUT" "$WORK_DIR" "$INPUT_SPEC" "$EVENTS_FILE" "$STDERR_FILE" "$CODEX_BIN" "${ARGS[@]}" <<'PY'
import os, signal, subprocess, sys, time
seconds, cwd, spec, events, errors = sys.argv[1:6]
with open(spec, 'rb') as inp, open(events, 'wb') as out, open(errors, 'wb') as err:
    try:
        proc = subprocess.Popen(sys.argv[6:], cwd=cwd, stdin=inp, stdout=out, stderr=err, start_new_session=True)
    except OSError as exc:
        print(f'[CODEX-WORKER] Could not execute Codex: {exc}', file=sys.stderr)
        sys.exit(127)
    def kill_group(sig):
        try:
            os.killpg(proc.pid, sig)
        except ProcessLookupError:
            pass
    def stop(sig, frame):
        kill_group(signal.SIGKILL)
        proc.wait()
        sys.exit(128 + sig)
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    try:
        code = proc.wait(timeout=int(seconds) or None)
    except subprocess.TimeoutExpired:
        print(f'[CODEX-WORKER] Timeout after {seconds}s; terminating process group.', file=sys.stderr)
        kill_group(signal.SIGTERM)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            proc.poll()
            try:
                os.killpg(proc.pid, 0)
            except ProcessLookupError:
                break
            time.sleep(0.05)
        kill_group(signal.SIGKILL)
        proc.wait()
        sys.exit(124)
    sys.exit(code if code >= 0 else 128 - code)
PY
EXIT_CODE=$?
set -e

set +e
python3 - "$EVENTS_FILE" "$STDERR_FILE" "$THREAD_FILE" "$EXIT_CODE" <<'PY'
from collections import deque
import json, pathlib, sys
thread = None
telemetry_failed = False
usage = {}
errors = deque(maxlen=5)
keys = ('input_tokens', 'cached_input_tokens', 'output_tokens')
with open(sys.argv[1], encoding='utf-8', errors='replace') as stream:
    for line in stream:
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if not isinstance(event, dict):
            continue
        nested = event.get('thread')
        tid = event.get('thread_id') or (nested.get('id') if isinstance(nested, dict) else None)
        if thread is None and isinstance(tid, str) and tid:
            thread = tid
        value = event.get('usage') or (event if event.get('type') == 'usage' else None)
        if isinstance(value, dict):
            for key in keys:
                count = value.get(key)
                if isinstance(count, int) and not isinstance(count, bool) and count >= 0:
                    usage[key] = usage.get(key, 0) + count
        if event.get('type') == 'error' or event.get('error'):
            value = event.get('error') or event.get('message')
            if isinstance(value, dict):
                value = value.get('message') or json.dumps(value)
            if value:
                errors.append(str(value))
if thread:
    if sys.argv[3]:
        target = pathlib.Path(sys.argv[3])
        try:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(thread + '\n', encoding='utf-8')
        except OSError as exc:
            print(f'[CODEX-WORKER] Cannot save thread ID: {exc}', file=sys.stderr)
            telemetry_failed = True
    print(f'[CODEX-WORKER] Thread  : {thread}')
if usage:
    print('[CODEX-WORKER] Usage   : ' + ' | '.join(f'{key}={usage[key]}' for key in keys if key in usage))
if int(sys.argv[4]):
    for message in errors:
        print(f'[CODEX-WORKER] Error   : {message}', file=sys.stderr)
    with open(sys.argv[2], encoding='utf-8', errors='replace') as stream:
        tail = deque(stream, maxlen=20)
    if tail:
        print('[CODEX-WORKER] Stderr (last 20 lines):', file=sys.stderr)
        print(''.join(tail), end='', file=sys.stderr)
sys.exit(1 if telemetry_failed else 0)
PY
TELEMETRY_CODE=$?
set -e
if [[ "$EXIT_CODE" -eq 0 && "$TELEMETRY_CODE" -ne 0 ]]; then
  EXIT_CODE=$TELEMETRY_CODE
fi

echo "------------------------------------------------------------"
if [[ "$EXIT_CODE" -ne 0 ]]; then
  echo "[CODEX-WORKER] Codex exited with code: $EXIT_CODE" >&2
  echo "[CODEX-WORKER] Inspect JSONL log: $EVENTS_FILE" >&2
  exit "$EXIT_CODE"
fi

if [[ ! -f "$SUMMARY_FILE" ]]; then
  echo "[CODEX-WORKER] Warning: Codex exited 0, but summary file was not created at: $SUMMARY_FILE" >&2
else
  echo "[CODEX-WORKER] Completed successfully. Final summary saved to: $SUMMARY_FILE"
fi
if [[ "$MODE" == coder || "$MODE" == test || "$MODE" == visual ]]; then
  if git -C "$WORK_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "[CODEX-WORKER] Git Status:"
    git -C "$WORK_DIR" status --short
    git -C "$WORK_DIR" diff --stat
  fi
fi
