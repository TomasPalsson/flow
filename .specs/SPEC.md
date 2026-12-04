# Current behaviours

<!-- Maintained by spec-merge from archived TASKS.md Behaviors rows. Change a row with a Replaces: or Retire: mark in a later feature, not by hand. -->

| Key | Given / When / Then | Proven by | Source |
|-----|---------------------|-----------|--------|
| opencode/v2-context | Given a new session, when the first model request is built, then session-context notes are in the messages once per session, and each user prompt gets the turn-stamp note | test_v2_context_once | 2026-12-04-011-opencode-2-plugin-port |
| opencode/v2-git-guard | Given opencode 2.4.3 with flow.ts linked, when the agent runs `git reset --hard`, then git-guard.sh denies it | test_v2_pre_tool_deny, human-verify | 2026-12-04-011-opencode-2-plugin-port |
| opencode/v2-loads | Given opencode 2.4.3, when it starts, then flow.ts loads with zero plugin load errors, and opencode 1 still loads it via `server` | test_v2_export_shape, human-verify | 2026-12-04-011-opencode-2-plugin-port |
| opencode/v2-post-tool | Given an edit or bash tool finished, when post-tool hooks print notes, then the notes are appended to the tool result | test_v2_post_tool_notes | 2026-12-04-011-opencode-2-plugin-port |
| opencode/v2-stop-gate | Given red gates, when the agent goes idle, then a synthetic message with stop-gate's reason keeps it working, at most 3 in a row | test_v2_idle_gate, human-verify | 2026-12-04-011-opencode-2-plugin-port |
