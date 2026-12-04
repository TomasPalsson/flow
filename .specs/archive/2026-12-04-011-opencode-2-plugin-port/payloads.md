# opencode 2.4.3 plugin payloads (T001 probe)

Seen live on 2026-12-04: `opencode --standalone run --auto` in a scratch git repo, with a
throwaway `.opencode/plugin/probe.ts` exporting `{ id, setup }`. The prompt ran `cat a.txt`
and then edited `a.txt`. The probe forced one compaction from inside the first idle hook
with `api.session.compact({ sessionID })`. Two runs, same shapes.

## Loading

- A project plugin at `.opencode/plugin/*.ts` loads. So does `~/.config/opencode/plugin/flow.ts`,
  which today fails with: `Plugin must export a default definition with an id and an effect
  or setup function. (cause: SchemaError(Missing key at ["default"]["effect"] Missing key at
  ["default"]["setup"]))`.
- `setup(api)` is called once per instance. It may return a function, which runs on
  teardown (seen: `teardown` logged at the end of the run).
- `api` keys: app, location, options, agent, aisdk, command, credential, event, experimental,
  generate, model, provider, integration, mcp, permission, plugin, reference, rpc, skill,
  storage, tool, vcs, websearch, worktree, session, shell.
- `api.location.directory` is the project directory (v1's `directory`).
- `api.tool.hook(name, fn)` and `api.session.hook(name, fn)` each return a promise of
  `{ dispose }`.

## tool.hook("execute.before")

```
{ tool: "shell", info: { id, name, options, description, input(), output(), execute() },
  codemode: false, sessionID, agent: "build", messageID, id: "call_…",
  input: { command: "cat a.txt", workdir: "/abs/repo" } }
```
- Edit tool: `tool: "edit"`, `input: { path: "/abs/file", oldString, newString }`.
- Tool names are v2 names: `shell` (not `bash`), `edit`, `write`, `read`, `glob`, `grep`,
  `subagent` (not `task`), `webfetch`, `websearch`, `skill`, `question`, `execute`.
- From the binary's promise adapter: a throw (rejected promise) fails the call, and
  changes to `tool` / `input` on the payload are copied back.

## tool.hook("execute.after")

Same fields as before, plus:
```
status: "completed",
result: { output: { exitCode, wallTimeSeconds, output: "hi\n" },
          content: [ { type: "text", text: "hi\n" } ],
          metadata: { status, truncated, exit } }
```
- Edit: `result.content = [ { type: "text", text: "Edited a.txt (1 replacement)" } ]`.
- From the adapter: `result` is copied back when status stays `completed`, and `error`
  when status is `error`. So notes go into `result.content` (a new text part, or appended
  to the last text part).

## session.hook("context")

Called before every model request (three times in a two-tool turn).
```
{ sessionID, model: { id, providerID }, agent: "build", options: { maxTokens },
  system: [ { type: "text", text } ] (len 4),
  messages: [ … ], tools: { <name>: { description, input } } }
```
- First call: `messages` = one user message
  `{ id, role: "user", content: [ { type: "text", text: "<prompt>" } ] }`.
- Later calls end with `{ role: "tool", content: [ { type: "tool-result", id, name,
  result: { type: "text", value }, providerExecuted: false } ] }`.
- `system` is an array of `{ type: "text", text }`; opencode's own tools plugin pushes to it.
  Session notes can go there, or in a message spliced into `messages`.
- A new user prompt shows as the last message having `role: "user"`; that is the turn-stamp
  trigger.

## session.hook("compaction")

Same shape as `context` (sessionID, model, system, messages, options, agent, tools), with
the whole history in `messages` (len 6 here). Fired after `api.session.compact(...)`, which
returned `{ id, sessionID, time, type: "compaction", payload: {}, delivery: "steer" }`.

## session.hook("experimental.idle")

```
{ sessionID, background: [] }
```
- Fired when the turn ends; fired again after the forced compaction finished.
- Awaited (the probe awaited a 60 s race inside it and the run waited).
- Continuation call from the binary's goal plugin:
  `api.session.synthetic({ sessionID, text, metadata: { source } })`. Not exercised by the
  probe; T003 proves it.

## Not seen

- A denied tool call (T002's test covers the throw path with a fake host; CHK001 proves it live).
- `background` non-empty (needs a running subagent or shell in the background).
