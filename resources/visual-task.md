# Visual / Asset Generation Specification: {{TASK_ID}}

## 1. Visual Goal & Context
<!-- What visual asset, diagram, icon, or chart is needed and where it will be used. -->

## 2. Output Contract
- **Target File Path(s)**:
  - `path/to/output.svg` (or `.png` / `.mmd` / `.html`)
- **Format & Dimensions**:
  - Format: SVG / PNG / Mermaid / HTML+CSS
  - Aspect ratio / size: e.g., `1200x630` or `viewBox="0 0 64 64"`
- **Style & Palette**:
  - Theme, typography, color tokens, and layout constraints.

## 3. Generation Method & Constraints
- Generate programmatically (clean hand-crafted SVG, Mermaid/D2 diagram, or reproducible Python Pillow/matplotlib/HTML Canvas script).
- If generating a raster image via script, keep the generator script clean or clean up temporary scripts as specified.
- Ensure text is legible, has no clipping/overlap, and works on the target background.
- Do NOT run `git commit`, `git push`, or touch `.codex-tasks/`.

## 4. Self-Verification
- Verify the output file exists, is non-empty, and parses cleanly (e.g., valid XML for SVG, valid dimensions for PNG).

## 5. Final Response Format
1. **Generated Files**: Exact path, format, and dimensions.
2. **Design Notes**: Visual choices made (layout, palette, accessibility).
3. **Follow-ups**: Any tweaks needed after visual inspection.
