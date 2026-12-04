# PASS — 4e16fd5 (spec 011, opencode 2 plugin port) — 2026-12-04

Base 9035175. Tree verified at 4e16fd5.

| Gate | Command | Exit | Executed |
|---|---|---|---|
| G001 test | `bun plugins/flow/opencode/flow.test.ts` | 0 | 49 |
| G001 build | `bun build --target=bun plugins/flow/opencode/flow.ts` | 0 | n/a |
| G002 review | review-diff 9035175..e62cf93, 5 lenses + panel; cross-file re-run 9035175..4e16fd5 | 0 | n/a |
| G003 evidence | `test -s verify/CHK001.md && test -s verify/CHK002.md` | 0 | n/a |

G001 substitutes for `flow check`, which exits 1 here ("No supported project file found"); see the NOTES.md Ruling. Gate-relaxation scan: slop-check exit 0, no NS-09/NS-13 findings; 0 "[skip ci]" commits.

G002: first run kept 1 finding at score 90 (flow's own synthetic nudge reset the stop-gate valve) → one fix dispatch, 96878b0, new test red first (5 !== 3). The cross-file lens read 2/6 files, so it was re-run over 9035175..4e16fd5: complete, 0 kept. 3 predates entries logged to NOTES.md.

Acceptance: verify/acceptance.md, every row met (FR-01..FR-05, three human rows backed by CHK001/CHK002).

Not checked: opencode 1.18.x live load of the dual export (only opencode 2.4.3 is installed; v1 covered by the server unit checks); v2 `write` input shape never seen live; size guard: flow.ts is 496 lines against 400 (Ruling, left for a human).
