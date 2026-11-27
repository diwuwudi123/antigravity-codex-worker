#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
SKILL_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd -P)
SETUP="$SKILL_DIR/scripts/setup.sh"

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/codex-worker-setup-test.XXXXXX")
trap 'rm -rf -- "$TMP_ROOT"' EXIT

RULES="$TMP_ROOT/GEMINI.md"
CODEX_HOME_TMP="$TMP_ROOT/codex-home"

assert_eq() {
  local expected=$1 actual=$2 label=$3
  if [[ "$expected" != "$actual" ]]; then
    echo "FAIL [$label]: expected '$expected', got '$actual'" >&2
    exit 1
  fi
  echo "PASS $label"
}

# 1. Unconfigured status when rules file does not exist
assert_eq "unconfigured" "$(bash "$SETUP" --status --rules-file "$RULES")" "status when missing"

# 2. Preserves existing user rules and writes default mode block
printf '# Existing Rule\nKeep this intact.\n' > "$RULES"
bash "$SETUP" --mode default --rules-file "$RULES" --no-install-agents >/dev/null
assert_eq "default" "$(bash "$SETUP" --status --rules-file "$RULES")" "status after default"
grep -q "Keep this intact." "$RULES" || { echo "FAIL: existing rule lost" >&2; exit 1; }
grep -q "Default Architect + Codex Worker Delegation" "$RULES" || { echo "FAIL: default block missing" >&2; exit 1; }
echo "PASS preserves existing rules on default"

# 3. Switching modes updates managed block in place without duplicating markers
bash "$SETUP" --mode review-only --rules-file "$RULES" --no-install-agents >/dev/null
assert_eq "review-only" "$(bash "$SETUP" --status --rules-file "$RULES")" "status after review-only"
count=$(grep -c "codex-worker:begin" "$RULES")
assert_eq "1" "$count" "single managed block after switch"
grep -q "Keep this intact." "$RULES" || { echo "FAIL: existing rule lost after switch" >&2; exit 1; }

# 4. Explicit mode keeps status explicit and removes default delegation text
bash "$SETUP" --mode explicit --rules-file "$RULES" --no-install-agents >/dev/null
assert_eq "explicit" "$(bash "$SETUP" --status --rules-file "$RULES")" "status after explicit"
if grep -q "Default Architect" "$RULES"; then
  echo "FAIL: default text remained after switching to explicit" >&2
  exit 1
fi
echo "PASS explicit mode replaces previous block"

# 5. Starter agent install does not overwrite existing custom agent
mkdir -p "$CODEX_HOME_TMP/agents"
printf '# custom\n' > "$CODEX_HOME_TMP/agents/coding-worker.toml"
CODEX_HOME="$CODEX_HOME_TMP" bash "$SETUP" --mode default --rules-file "$RULES" --install-agents >/dev/null
assert_eq "# custom" "$(cat "$CODEX_HOME_TMP/agents/coding-worker.toml")" "existing agent preserved"
[[ -f "$CODEX_HOME_TMP/agents/unit-test-worker.toml" ]] || { echo "FAIL: missing starter agent" >&2; exit 1; }
echo "PASS installs missing starter agents without overwrite"

echo "All setup.sh tests passed."
