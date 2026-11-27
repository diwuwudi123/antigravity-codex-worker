#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
SKILL_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd -P)
RULES_FILE="${AGY_CONFIG_DIR:-$HOME/.gemini/config}/GEMINI.md"
CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"
MODE=""
INSTALL_AGENTS=""
SHOW_STATUS=0

usage() {
  cat <<'EOF'
Usage: bash scripts/setup.sh [options]

Configure your personal Antigravity <-> Codex Worker delegation preference
in ~/.gemini/config/GEMINI.md (idempotent managed block).

Options:
  --mode explicit|default|review-only   Set delegation mode non-interactively
  --rules-file PATH                     Target rules file (default: ~/.gemini/config/GEMINI.md)
  --install-agents                      Copy starter agent TOMLs into ~/.codex/agents/ (no overwrite)
  --no-install-agents                   Skip starter agent installation
  --status                              Print current configured mode and exit
  -h, --help                            Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      [[ $# -ge 2 ]] || { echo "error: --mode requires a value" >&2; exit 2; }
      MODE="$2"
      shift 2
      ;;
    --rules-file)
      [[ $# -ge 2 ]] || { echo "error: --rules-file requires a path" >&2; exit 2; }
      RULES_FILE="$2"
      shift 2
      ;;
    --install-agents)
      INSTALL_AGENTS="yes"
      shift
      ;;
    --no-install-agents)
      INSTALL_AGENTS="no"
      shift
      ;;
    --status)
      SHOW_STATUS=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ "$SHOW_STATUS" -eq 1 ]]; then
  python3 - "$RULES_FILE" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
if not path.exists():
    print("unconfigured")
    raise SystemExit(0)
text = path.read_text(encoding="utf-8")
match = re.search(r"<!--\s*codex-worker:begin\s+mode=([a-z-]+)\s*-->", text)
print(match.group(1) if match else "unconfigured")
PY
  exit 0
fi

if [[ -z "$MODE" ]]; then
  if [[ ! -t 0 ]]; then
    echo "error: --mode is required in non-interactive mode (explicit|default|review-only)" >&2
    exit 2
  fi
  cat <<'EOF'
Choose how Antigravity should delegate tasks to Codex Worker:
  1) explicit     - Only invoke Codex when you explicitly ask (e.g. "let Codex implement/review")
  2) default      - Architect + Worker: default coding, tests, and code review to Codex
  3) review-only  - Antigravity edits directly, but code review / audit defaults to Codex
EOF
  printf "Select [1-3] (default: 1): "
  read -r choice
  case "${choice:-1}" in
    1|explicit) MODE="explicit" ;;
    2|default) MODE="default" ;;
    3|review-only) MODE="review-only" ;;
    *)
      echo "error: invalid choice: $choice" >&2
      exit 2
      ;;
  esac
fi

case "$MODE" in
  explicit|default|review-only) ;;
  *)
    echo "error: invalid --mode '$MODE' (expected explicit, default, or review-only)" >&2
    exit 2
    ;;
esac

if [[ -z "$INSTALL_AGENTS" && -t 0 ]]; then
  printf "Copy starter agent TOMLs into %s/agents/ (without overwriting existing files)? [y/N]: " "$CODEX_DIR"
  read -r copy_choice
  case "${copy_choice:-n}" in
    y|Y|yes|YES) INSTALL_AGENTS="yes" ;;
    *) INSTALL_AGENTS="no" ;;
  esac
fi

python3 - "$RULES_FILE" "$MODE" "$SKILL_DIR/SKILL.md" <<'PY'
import os
import re
import sys
from pathlib import Path

rules_path = Path(sys.argv[1])
mode = sys.argv[2]
skill_path = sys.argv[3]

blocks = {
    "explicit": (
        "<!-- codex-worker:begin mode=explicit -->\n"
        "<!-- Codex Worker preference: explicit (invoke only when the user asks to use Codex). -->\n"
        "<!-- codex-worker:end -->"
    ),
    "default": (
        "<!-- codex-worker:begin mode=default -->\n"
        "# Default Architect + Codex Worker Delegation\n\n"
        f"Across workspaces, default to the **Architect (Antigravity) + Worker (Codex CLI)** workflow using the `codex-worker` skill (`{skill_path}`):\n\n"
        "- **Antigravity owns**: requirement clarification, codebase research, architecture/plan design, bounded task specs, diff/test verification, and git/PR integration.\n"
        "- **Delegate to `codex-worker` by default** (without waiting for the user to mention \"Codex\"):\n"
        "  - Non-trivial code implementation, bug fixes, and refactors (`--mode coder`)\n"
        "  - Writing or expanding tests (`--mode test`)\n"
        "  - Code review / audit requests (`--mode review`)\n"
        "  - Programmatic SVG/diagram/asset generation (`--mode visual`)\n"
        "- **Handle directly in Antigravity**:\n"
        "  - Pure questions, design discussions, and read-only exploration\n"
        "  - Trivial 1-3 line edits (typos, single-line config/copy tweaks)\n"
        "  - Git/PR operations, release verification gates, or when the user explicitly asks Antigravity to edit directly.\n"
        "<!-- codex-worker:end -->"
    ),
    "review-only": (
        "<!-- codex-worker:begin mode=review-only -->\n"
        "# Codex Worker Delegation (Review Default)\n\n"
        f"Using the `codex-worker` skill (`{skill_path}`):\n\n"
        "- **Delegate code review / audit requests to `codex-worker` by default** (`--mode review`, e.g., \"review\", \"audit\", \"check diff\") before committing or opening a PR.\n"
        "- **Keep coding and tests in Antigravity by default**, unless the user explicitly asks to delegate implementation or testing to Codex.\n"
        "<!-- codex-worker:end -->"
    ),
}

block = blocks[mode]
rules_path.parent.mkdir(parents=True, exist_ok=True)
existing = rules_path.read_text(encoding="utf-8") if rules_path.exists() else ""

pattern = re.compile(r"<!--\s*codex-worker:begin(?:\s+mode=[a-z-]+)?\s*-->.*?<!--\s*codex-worker:end\s*-->", re.DOTALL)
if pattern.search(existing):
    updated = pattern.sub(block, existing, count=1)
else:
    prefix = existing.rstrip()
    updated = f"{prefix}\n\n{block}\n" if prefix else f"{block}\n"

tmp_path = rules_path.with_name(f".{rules_path.name}.tmp.{os.getpid()}")
tmp_path.write_text(updated, encoding="utf-8")
os.replace(tmp_path, rules_path)
PY

echo "Configured codex-worker delegation mode: $MODE ($RULES_FILE)"

if [[ "$INSTALL_AGENTS" == "yes" ]]; then
  agents_dir="$CODEX_DIR/agents"
  mkdir -p "$agents_dir"
  for src in "$SKILL_DIR"/examples/agents/*.toml; do
    [[ -f "$src" ]] || continue
    name=$(basename "$src")
    dest="$agents_dir/$name"
    if [[ -e "$dest" ]]; then
      echo "Kept existing agent: $dest"
    else
      cp "$src" "$dest"
      echo "Installed starter agent: $dest"
    fi
  done
fi
