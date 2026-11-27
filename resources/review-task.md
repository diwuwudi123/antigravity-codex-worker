# Code Review Specification: {{TASK_ID}}

## 1. Review Focus
<!-- What feature/bugfix is being reviewed, and which design/spec requirements matter most. -->

## 2. Review Checklist
Evaluate the diff strictly against:
1. **Correctness & Edge Cases**: Logic bugs, race conditions, nil/null handling, error paths, boundary values.
2. **Architecture & Repo Rules**: Compliance with `AGENTS.md`, layer boundaries, naming, and existing conventions.
3. **Security & Data Safety**: Auth/authz checks, injection risks, secret handling, destructive operations.
4. **Tests & Maintainability**: Missing regression tests, dead code, unnecessary complexity.

## 3. Hard Constraints
- Read-only review. Do NOT modify any repository files.
- Cite exact file paths, symbol names, and line numbers for every finding.
- Skip nitpicks unless they affect correctness, readability, or repo rules.

## 4. Required Output Format
1. **Verdict**: `APPROVE` | `REQUEST_CHANGES`
2. **Blocking Issues** (`[P0]` / `[P1]`): File:line, root cause, and concrete fix.
3. **Non-Blocking Suggestions** (`[P2]`): Optional improvements.
4. **Missing Verification**: Tests or checks that should be run.
