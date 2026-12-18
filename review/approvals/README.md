# Review records

Use `tools/shots.sh <suite> [--world testbench|meridian] [--preset low|medium|high|ultra]`.
The harness renders twice. Inspect the full PNGs, `contact.png` and RMSE results in
`review/out/<suite>/`. For a clip, inspect the MP4 and frame strip in `review/out/motion/`.

On the reference RTX 4090, copy reviewed PNGs to `review/baselines/<suite>/` under
the same filenames. Overrides use a `<world>-<preset>/` subdirectory. Missing default
baselines fail after writing the sheet. Run `tools/shot-diff.sh <suite>` to compare
again. Cite baseline files themselves so replacing one invalidates its review.

Write `review/approvals/<story>-<suite>.yaml` and run `tools/review-check.sh <file>`.
Use `sha256sum` on each file, including the sheet or strip and any metrics inspected.
Paths start at the repository root. Example schema, not an approval:

```yaml
reviewer: {id: "<own agent id>", model: "<model>"}
reviewer_kind: agent
evidence_kind: agent-inspection # or automated, local-live-test
kind: art # or motion, audio, legibility, experience
suite: night
verdict: changes # or approved when all checks pass
graybox: false
checklist:
  no_visible_light_leaks: false
notes: "<findings>"
inspected: "<full resolution views and metrics>"
not_inspected: "<limits>"
evidence:
  - path: review/baselines/night/arrival.png
    sha256: "<64 lowercase hex digits>"
    graybox: false
```

`inspected` and `not_inspected` are required for agent inspection. An optional human
record uses `reviewer_kind: human` and `reviewer: {name: ...}` without agent fields.
Agents never submit human records. Art and experience require non-graybox evidence.
The checker verifies labels and file integrity, not reviewer identity or artistic quality.
