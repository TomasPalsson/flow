# PASS — 96c16b1 (spec 011, opencode 2 plugin port) — 2026-12-04

Re-run after the version bump commit (flow 0.14.2, two JSON lines). Earlier PASS: PASS-4e16fd5.md, which carries the full review record.

| Gate | Command | Exit | Executed |
|---|---|---|---|
| G001 test | `bun plugins/flow/opencode/flow.test.ts` | 0 | 49 |
| G001 build | `bun build --target=bun plugins/flow/opencode/flow.ts` | 0 | n/a |
| G001 manifests parse | `python3 -c "json.load(...)"` on plugin.json and marketplace.json | 0 | n/a |
| G002 review | review-diff 9035175..e62cf93 + cross-file 9035175..4e16fd5 (PASS-4e16fd5.md); 4e16fd5..96c16b1 changes only the version in two manifests, read by hand | 0 | n/a |
| G003 evidence | `[ -s verify/CHK001.md ] && [ -s verify/CHK002.md ]` | 0 | n/a |

Not checked: opencode 1.18.x live load of the dual export (only 2.4.3 installed); v2 `write` input shape never seen live; size guard: flow.ts is 496 lines against 400 (Ruling).
