# Tasks — opencode 2 plugin port
Approved: 2026-12-04 by user
Verified: 2026-12-04 by user (pre-approved: /flow:next --finish)
Spec: none · Design: none · Base: 9035175 · Route: oneshot · Test: `bun plugins/flow/opencode/flow.test.ts`

Context: opencode 2.4.3 refuses `plugins/flow/opencode/flow.ts` ("Plugin must export a default definition with an id and an effect or setup function."). v2 wants `{ id, setup }`; v1 wants `{ id, server }`. One default export carries both. The bash in `plugins/flow/hooks` stays the single source of truth (007 PREP D-01, D-02). No public v2 docs: shapes come from the binary (`~/.opencode/bin/opencode`) and the T001 probe.

v2 hook map (from the binary): `tool.hook("execute.before")` (throw = deny; fields tool, input), `tool.hook("execute.after")` (status, result, error), `session.hook("context")` (sessionID, messages array to splice into), `session.hook("compaction")`, `session.hook("experimental.idle")` (sessionID, background; awaited by the runner, and a `session.synthetic` added inside it keeps the turn going, as opencode's own goal plugin does). Each hook returns `{ dispose }`.

Not this: no new hooks, no bash changes, no other harnesses, no npm package.

## Behaviors
| ID | Given / When / Then | Task | Proven by | Key |
|----|---------------------|------|-----------|-----|
| FR-01 (P0) | Given opencode 2.4.3 with flow.ts linked, when the agent runs `git reset --hard`, then git-guard.sh denies it | T002, CHK001 | test_v2_pre_tool_deny, human-verify | opencode/v2-git-guard |
| FR-02 (P0) | Given opencode 2.4.3, when it starts, then flow.ts loads with zero plugin load errors, and opencode 1 still loads it via `server` | T002, CHK001 | test_v2_export_shape, human-verify | opencode/v2-loads |
| FR-03 (P1) | Given an edit or bash tool finished, when post-tool hooks print notes, then the notes are appended to the tool result | T002 | test_v2_post_tool_notes | opencode/v2-post-tool |
| FR-04 (P1) | Given a new session, when the first model request is built, then session-context notes are in the messages once per session, and each user prompt gets the turn-stamp note | T003 | test_v2_context_once | opencode/v2-context |
| FR-05 (P1) | Given red gates, when the agent goes idle, then a synthetic message with stop-gate's reason keeps it working, at most 3 in a row | T003, CHK002 | test_v2_idle_gate, human-verify | opencode/v2-stop-gate |

## Phase 1 — opencode 2 loads flow and guards tools
Goal: opencode 2 loads the plugin with no error, and tool calls run through the same bash guards as Claude Code.
Independent test: `bun plugins/flow/opencode/flow.test.ts` — a fake v2 host calls setup, then execute.before with `git reset --hard` and gets a deny from the real git-guard.sh.
- [x] T000 Run the Test command at Base into verify/baseline-tests.txt (exit code plus failing test names) — files: .specs/011-opencode-2-plugin-port/verify/baseline-tests.txt — verify: `test -s .specs/011-opencode-2-plugin-port/verify/baseline-tests.txt` — done: 5e2857f by user
- [x] T001 Probe the real v2 payloads: a throwaway plugin in the scratchpad logs the JSON keys of execute.before, execute.after, context, compaction and experimental.idle in a live opencode 2.4.3 session; write what was seen — files: .specs/011-opencode-2-plugin-port/payloads.md — verify: `test -s .specs/011-opencode-2-plugin-port/payloads.md` — after: T000 — done: aafabfd
- [x] T002 Add `setup` beside `server` in the default export; wire tool.hook execute.before/after to the existing pre/post handlers; dispose everything on teardown; tests with a fake v2 host (FR-01, FR-02, FR-03) — files: plugins/flow/opencode/flow.ts, plugins/flow/opencode/flow.test.ts — verify: `bun plugins/flow/opencode/flow.test.ts` — after: T001 — done: 3713412
- [x] CHK001 human-verify in real opencode 2.4.3: no plugin load error, and `git reset --hard` is blocked — files: plugins/flow/opencode/flow.ts — verify: human: opencode log shows flow loaded, the agent's `git reset --hard` is refused — after: T002 — done: 3713412 by user

## Phase 2 — Session context, compaction and a real stop gate
Goal: session notes reach the model, compaction keeps flow's context, and red gates stop the agent from ending its turn.
Independent test: `bun plugins/flow/opencode/flow.test.ts` — the fake host's context hook gets session notes once, and experimental.idle with a red stop-gate posts a synthetic message, stopping after 3.
- [x] T003 Wire session.hook context (session-context, codebase-map, worklog once per session; turn-stamp per user prompt), compaction (pre-compact scripts) and experimental.idle (stop-gate.sh, synthetic message, wedge valve 3) (FR-04, FR-05) — files: plugins/flow/opencode/flow.ts, plugins/flow/opencode/flow.test.ts — verify: `bun plugins/flow/opencode/flow.test.ts` — after: T002 — done: 43038be
- [x] CHK002 human-verify in real opencode 2.4.3: in a repo with a failing test the agent cannot end its turn while red — files: plugins/flow/opencode/flow.ts — verify: human: a flow continuation message appears and the agent keeps working until green or 3 tries — after: T003 — done: 43038be by user

## Gates
- [x] G001 project gates clean — files: . — verify: `bun plugins/flow/opencode/flow.test.ts && bun build --target=bun plugins/flow/opencode/flow.ts > /dev/null` — done: 97c17ea
- [x] G002 branch review clean — files: . — verify: `flow pass` — done: 97c17ea
- [x] G003 verification evidence exists — files: . — verify: `test -s .specs/011-opencode-2-plugin-port/verify/CHK001.md && test -s .specs/011-opencode-2-plugin-port/verify/CHK002.md` — done: 97c17ea
