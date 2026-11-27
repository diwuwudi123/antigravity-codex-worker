# Coder Task Specification: {{TASK_ID}}

## 1. Objective & Acceptance Criteria
<!-- 1-3 sentences on what to build/fix and what "done" looks like. -->

## 2. Scope & File Boundaries
- **Allowed Files (Create / Modify)**:
  - `path/to/file` — purpose
- **Read-Only References**:
  - `path/to/ref`
- **Hard Constraints**:
  - Follow the repository's `AGENTS.md` / coding standards.
  - Do NOT modify files outside the allowed list unless strictly required for compilation (document why if so).
  - Do NOT add new external dependencies without explicit approval in this spec.
  - Do NOT run `git commit`, `git push`, `git reset --hard`, or `git checkout --`. Leave all edits unstaged.
  - Do NOT touch `.codex-tasks/`.

## 3. Architecture & Implementation Contract
<!-- Concrete signatures, data models, error handling, and edge cases. -->
1. ...
2. ...

## 4. Required Self-Verification
Run and ensure all pass before finishing:
```text
{{VERIFY_COMMANDS}}
```

## 5. Final Response Format
1. **Changed Files**: Path + 1-line summary per file.
2. **Verification**: Exact commands run and pass/fail results.
3. **Risks / Deviations**: Any assumptions, edge cases, or blockers.
