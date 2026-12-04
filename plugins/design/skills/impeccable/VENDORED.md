# Vendored

Copied from https://github.com/pbakaus/impeccable (Apache 2.0), `plugin/skills/impeccable` and `plugin/agents/` (now `plugins/design/agents/impeccable-*.md`).

- Version: 4.13.1, upstream commit 6b1eed9a (2026-12-03)
- Local changes: the agents pin `model: sonnet` instead of `inherit`; extra sections in `reference/audit.md` (web interface checks), `reference/live.md` (whole-page variants) and `reference/optimize.md` (measure-first rules), each with its credit line.
- Not copied: upstream's `plugin/hooks/hooks.json` (it runs the engine on every edit and turn end).

To update: copy the upstream folders over these, then re-apply the local changes above.
