/**
 * Self-check for the opencode shim. Run it with:  bun plugins/flow/opencode/flow.test.ts
 *
 * The whole risk of the shim strategy is one thing: does the Claude-shaped JSON
 * this file synthesizes actually satisfy the real bash hooks? So the important
 * cases here run the REAL scripts in ../hooks, not mocks.
 */

import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import plugin, { interpret, runHook, toolInput } from './flow.ts';

const ROOT = resolve(import.meta.dir, '..', '..', '..');
let failures = 0;

async function check(name: string, fn: () => void | Promise<void>) {
  try {
    await fn();
    console.log(`  ok   ${name}`);
  } catch (e: any) {
    failures += 1;
    console.log(`  FAIL ${name}\n       ${e?.message ?? e}`);
  }
}

console.log('interpret() decodes the lib/hookout.sh protocol');

await check('exit 2 + stderr is a deny (hook_feedback)', () => {
  const v = interpret(2, '', 'size guard says no', 'size-guard.sh');
  assert.equal(v.kind, 'deny');
  assert.equal((v as any).reason, 'size guard says no');
});

await check('permissionDecision deny is a deny (hook_deny)', () => {
  const json = JSON.stringify({
    hookSpecificOutput: {
      hookEventName: 'PreToolUse',
      permissionDecision: 'deny',
      permissionDecisionReason: 'no force pushes',
    },
  });
  const v = interpret(0, json, '', 'git-guard.sh');
  assert.equal(v.kind, 'deny');
  assert.equal((v as any).reason, 'no force pushes');
});

await check('decision block is a deny (hook_block)', () => {
  const v = interpret(0, JSON.stringify({ decision: 'block', reason: 'tests are red' }), '', 's');
  assert.equal(v.kind, 'deny');
  assert.equal((v as any).reason, 'tests are red');
});

await check('additionalContext is context, not a deny (hook_soft)', () => {
  const json = JSON.stringify({
    hookSpecificOutput: { hookEventName: 'Stop', additionalContext: 'heads up' },
  });
  const v = interpret(0, json, '', 'stop-gate.sh');
  assert.equal(v.kind, 'context');
  assert.equal((v as any).text, 'heads up');
});

await check('systemMessage is context (hook_note)', () => {
  const v = interpret(0, JSON.stringify({ systemMessage: 'fyi' }), '', 's');
  assert.equal(v.kind, 'context');
  assert.equal((v as any).text, 'fyi');
});

await check('silent exit 0 is ok (hook_ok)', () => {
  assert.equal(interpret(0, '', '', 's').kind, 'ok');
});

await check('plain stdout is context (session-context.sh)', () => {
  const v = interpret(0, 'branch: main\ndirty: 0', '', 'session-context.sh');
  assert.equal(v.kind, 'context');
  assert.equal((v as any).text, 'branch: main\ndirty: 0');
});

await check('malformed JSON degrades to context, never to a deny', () => {
  const v = interpret(0, '{not really json', '', 's');
  assert.equal(v.kind, 'context');
});

console.log('\ntoolInput() maps opencode args onto Claude tool_input');

await check('bash -> command', () => {
  assert.deepEqual(toolInput('bash', { command: 'ls -la', description: 'list' }), {
    command: 'ls -la',
    description: 'list',
  });
});

await check('edit -> file_path / old_string / new_string', () => {
  assert.deepEqual(toolInput('edit', { filePath: '/a.ts', oldString: 'x', newString: 'y' }), {
    file_path: '/a.ts',
    old_string: 'x',
    new_string: 'y',
  });
});

await check('write -> file_path / content', () => {
  assert.deepEqual(toolInput('write', { filePath: '/b.ts', content: 'hi' }), {
    file_path: '/b.ts',
    content: 'hi',
  });
});

await check('missing args never yield undefined fields', () => {
  assert.deepEqual(toolInput('write', {}), { file_path: '', content: '' });
});

console.log('\nthe REAL bash hooks accept the synthesized payload');

const preToolPayload = (command: string) => ({
  session_id: 'shim-selfcheck',
  hook_event_name: 'PreToolUse',
  tool_name: 'Bash',
  tool_input: toolInput('bash', { command }),
  cwd: ROOT,
});

await check('git-guard.sh DENIES a destructive command', async () => {
  const destructive = ['git', 'push', '--force', 'origin', 'main'].join(' ');
  const v = await runHook('git-guard.sh', preToolPayload(destructive), ROOT);
  assert.equal(v.kind, 'deny', `expected a deny, got ${JSON.stringify(v)}`);
  assert.ok((v as any).reason.length > 0, 'a deny must carry a reason the model can read');
});

await check('git-guard.sh ALLOWS an ordinary command', async () => {
  const v = await runHook('git-guard.sh', preToolPayload('ls -la'), ROOT);
  assert.notEqual(v.kind, 'deny', `expected no deny, got ${JSON.stringify(v)}`);
});

await check('git-guard.sh allows a safe command that merely mentions force', async () => {
  const v = await runHook('git-guard.sh', preToolPayload('echo "do not --force it"'), ROOT);
  assert.notEqual(v.kind, 'deny', `expected no deny, got ${JSON.stringify(v)}`);
});

await check('an unknown script fails open, never closed', async () => {
  const v = await runHook('does-not-exist.sh', preToolPayload('ls'), ROOT);
  assert.notEqual(v.kind, 'deny', 'a missing hook must not deny every command');
});

console.log('\nthe plugin itself wires up the way opencode expects');

const logged: string[] = [];
const fakeClient = {
  app: { log: async ({ body }: any) => void logged.push(body.message) },
  session: { promptAsync: async () => {} },
};
const hooks: any = await plugin.server({ client: fakeClient, directory: ROOT, worktree: ROOT });

await check('server() returns only real opencode hook names', () => {
  const known = [
    'experimental.chat.system.transform',
    'chat.message',
    'tool.execute.before',
    'tool.execute.after',
    'experimental.session.compacting',
    'event',
    'dispose',
  ];
  for (const k of Object.keys(hooks)) assert.ok(known.includes(k), `unknown hook name: ${k}`);
});

await check('tool.execute.before THROWS on a destructive bash command', async () => {
  const destructive = ['git', 'push', '--force', 'origin', 'main'].join(' ');
  await assert.rejects(
    () =>
      hooks['tool.execute.before'](
        { tool: 'bash', sessionID: 'shim-selfcheck', callID: 'c1' },
        { args: { command: destructive } }
      ),
    (e: any) => e.__flowDeny === true && typeof e.message === 'string' && e.message.length > 0
  );
});

await check('tool.execute.before stays silent on an ordinary command', async () => {
  await hooks['tool.execute.before'](
    { tool: 'bash', sessionID: 'shim-selfcheck', callID: 'c2' },
    { args: { command: 'ls -la' } }
  );
});

await check('tool.execute.before ignores tools it does not guard', async () => {
  await hooks['tool.execute.before'](
    { tool: 'read', sessionID: 'shim-selfcheck', callID: 'c3' },
    { args: { filePath: '/etc/hosts' } }
  );
});

await check('tool.execute.after appends to output.output and never throws', async () => {
  const output = { title: 't', output: 'original', metadata: {} };
  await hooks['tool.execute.after'](
    { tool: 'write', sessionID: 'shim-selfcheck', callID: 'c4', args: { filePath: '/tmp/x.ts', content: 'x' } },
    output
  );
  assert.ok(output.output.startsWith('original'), 'the tool result must be preserved, not replaced');
});

await check('system.transform injects once per session, not every request', async () => {
  const out = { system: [] as string[] };
  await hooks['experimental.chat.system.transform']({ sessionID: 'once-test' }, out);
  const afterFirst = out.system.length;
  await hooks['experimental.chat.system.transform']({ sessionID: 'once-test' }, out);
  assert.equal(out.system.length, afterFirst, 'second request must not re-inject session context');
});

await check('event ignores everything that is not session.idle', async () => {
  await hooks.event({ event: { type: 'file.edited', properties: { file: '/a.ts' } } });
});

console.log('\nsetup() wires the opencode 2 host');

const makeHost = (directory: string) => {
  const hooks: Record<string, (p: any) => Promise<void>> = {};
  const disposed: string[] = [];
  const hook = (kind: string) => async (name: string, fn: (p: any) => Promise<void>) => {
    hooks[`${kind}:${name}`] = fn;
    return { dispose: () => void disposed.push(`${kind}:${name}`) };
  };
  return {
    hooks,
    disposed,
    api: { location: { directory }, tool: { hook: hook('tool') }, session: { hook: hook('session') } },
  };
};
const v2Host = makeHost(ROOT);
const teardown: any = await (plugin as any).setup(v2Host.api);
const before = (tool: string, input: any) =>
  v2Host.hooks['tool:execute.before']({ tool, sessionID: 'v2-selfcheck', id: 'call_1', input });
const after = async (tool: string, input: any, text: string, status = 'completed') => {
  const result = { output: {}, content: [{ type: 'text', text }], metadata: {} };
  await v2Host.hooks['tool:execute.after']({ tool, sessionID: 'v2-selfcheck', id: 'call_1', input, status, result });
  return result;
};
const resetHard = ['git', 'reset', '--hard'].join(' ');

await check('setup registers tool execute.before and execute.after', () => {
  assert.equal(typeof v2Host.hooks['tool:execute.before'], 'function');
  assert.equal(typeof v2Host.hooks['tool:execute.after'], 'function');
});

await check('execute.before on shell DENIES a destructive reset via the real git-guard', async () => {
  // catches: not mapping shell -> bash, so the guard never sees the command
  await assert.rejects(
    () => before('shell', { command: resetHard, workdir: ROOT }),
    (e: any) => /discards uncommitted work/.test(e.message)
  );
});

await check('execute.before on shell allows an ordinary command', async () => {
  // catches: denying every shell call
  await before('shell', { command: 'ls -la', workdir: ROOT });
});

await check('execute.before ignores tools flow does not guard', async () => {
  await before('read', { path: '/etc/hosts' });
});

const withNoteRepo = async (run: (host: ReturnType<typeof makeHost>, input: any) => Promise<void>) => {
  const dir = mkdtempSync(join(tmpdir(), 'flow-v2-'));
  try {
    spawnSync('git', ['init', '-q'], { cwd: dir });
    const file = join(dir, 'a.test.ts');
    writeFileSync(file, "test.skip('x', () => {});\n");
    const host = makeHost(dir);
    await (plugin as any).setup(host.api);
    await run(host, { path: file, oldString: "test('x'", newString: "test.skip('x'" });
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};

await check('execute.after leaves a failed call untouched', async () => {
  // catches: appending notes when status is not completed (same input DOES note when completed, below)
  await withNoteRepo(async (host, input) => {
    const result = { output: {}, content: [{ type: 'text', text: 'boom' }], metadata: {} };
    await host.hooks['tool:execute.after']({
      tool: 'edit', sessionID: 'v2-err', id: 'c', status: 'error', result, input,
    });
    assert.deepEqual(result.content, [{ type: 'text', text: 'boom' }]);
  });
});

await check('execute.after tolerates a completed result with no content array', async () => {
  // catches: pushing onto result.content when it is missing
  await withNoteRepo(async (host, input) => {
    const result: any = { output: {}, metadata: {} };
    await host.hooks['tool:execute.after']({
      tool: 'edit', sessionID: 'v2-nocontent', id: 'c', status: 'completed', result, input,
    });
    assert.equal(result.content, undefined);
  });
});

await check('execute.after maps v2 subagent to the task handler (subagent-log.sh)', async () => {
  // catches: dropping subagent -> task, so the subagent log never gets written
  const logDir = mkdtempSync(join(tmpdir(), 'flow-sublog-'));
  process.env.CC_SUBAGENT_LOG = logDir;
  try {
    await after('subagent', { prompt: 'p' }, 'subagent said hello');
    const file = join(logDir, 'v2-selfcheck.md');
    assert.ok(existsSync(file), 'subagent-log.sh did not write a log');
    assert.ok(readFileSync(file, 'utf8').includes('subagent said hello'));
  } finally {
    delete process.env.CC_SUBAGENT_LOG;
    rmSync(logDir, { recursive: true, force: true });
  }
});

await check('a handler crash is written to stderr when the host has no client.app.log', async () => {
  // catches: swallowing the crash silently so the guard quietly allows
  const lines: string[] = [];
  const orig = console.error;
  console.error = (...a: any[]) => void lines.push(a.join(' '));
  try {
    await before('shell', { command: 1n, workdir: ROOT });
  } finally {
    console.error = orig;
  }
  assert.ok(lines.some((l) => /^\[flow\] pre-tool failed: /.test(l)), `got ${JSON.stringify(lines)}`);
});

await check('execute.before tolerates a null input', async () => {
  // catches: v1Args throwing outside the guard
  await before('shell', null);
});

await check('execute.after appends a note as text content on a completed call', async () => {
  // catches: replacing result.content, or writing to result.output where the model never reads it
  const dir = mkdtempSync(join(tmpdir(), 'flow-v2-'));
  try {
    spawnSync('git', ['init', '-q'], { cwd: dir });
    const file = join(dir, 'a.test.ts');
    writeFileSync(file, "test.skip('x', () => {});\n");
    const host = makeHost(dir);
    await (plugin as any).setup(host.api);
    const result = { output: {}, content: [{ type: 'text', text: 'Edited a.test.ts' }], metadata: {} };
    await host.hooks['tool:execute.after']({
      tool: 'edit',
      sessionID: 'v2-note',
      id: 'c',
      status: 'completed',
      result,
      input: { path: file, oldString: "test('x'", newString: "test.skip('x'" },
    });
    const joined = result.content.map((p: any) => p.text).join('');
    assert.ok(joined.startsWith('Edited a.test.ts'), 'original text must be kept');
    assert.ok(joined.length > 'Edited a.test.ts'.length, `expected a note, got ${JSON.stringify(result.content)}`);
    assert.ok(result.content.every((p: any) => p.type === 'text'));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

await check('teardown disposes every hook it registered', async () => {
  // catches: forgetting dispose on one of the hooks
  assert.equal(typeof teardown, 'function');
  await teardown();
  assert.deepEqual(
    [...v2Host.disposed].sort(),
    ['session:compaction', 'session:context', 'session:experimental.idle', 'tool:execute.after', 'tool:execute.before']
  );
});

console.log('\nsetup() session hooks: context, compaction, idle');

// A second module instance reads FLOW_HOOKS_DIR at load, so these tests drive
// fake hook scripts that record every run; the real scripts are covered above.
const fakeDir = mkdtempSync(join(tmpdir(), 'flow-fake-hooks-'));
const runLog = join(fakeDir, 'runs.log');
const denyFlag = join(fakeDir, 'deny');
const fakeScript = (name: string, body: string) => {
  writeFileSync(join(fakeDir, name), `echo "${name} $(cat | tr -d '\\n')" >> "${runLog}"\n${body}\n`);
  chmodSync(join(fakeDir, name), 0o755);
};
for (const [name, text] of [
  ['session-context.sh', 'SC'],
  ['codebase-map.sh', 'CM'],
  ['worklog-hook.sh', 'WL'],
  ['pre-compact-backup.sh', 'PCB'],
  ['postcompact-context.sh', 'PCC'],
]) fakeScript(name, `echo ${text}`);
fakeScript('turn-stamp.sh', 'echo TS');
fakeScript(
  'stop-gate.sh',
  `sleep "\${FAKE_GATE_SLEEP:-0}"; [ -e "${denyFlag}" ] && echo '{"decision":"block","reason":"gates red"}'; exit 0`
);
process.env.FLOW_HOOKS_DIR = fakeDir;
const fake: any = (await import('./flow.ts?fake-hooks')).default;
delete process.env.FLOW_HOOKS_DIR;

const runs = (script: string) =>
  readFileSync(runLog, 'utf8').split('\n').filter((l) => l.startsWith(`${script} `));
const fakeSession = async () => {
  const host = makeHost(ROOT);
  const synthetic: any[] = [];
  (host.api as any).session.synthetic = async (a: any) => void synthetic.push(a);
  await fake.setup(host.api);
  return { host, synthetic };
};
const ctx = (sessionID: string, messages: any[]) => ({ sessionID, system: [{ type: 'text', text: 'base' }], messages });
const userMsg = (id: string) => ({ id, role: 'user', content: [{ type: 'text', text: 'hi' }] });
const toolMsg = { id: 't1', role: 'tool', content: [] };

await check('context pushes session notes into system as text parts, once per session', async () => {
  // catches: replacing system instead of mutating it; no per-session dedupe; one global flag for all sessions
  const { host } = await fakeSession();
  const a = ctx('s-ctx-a', [userMsg('u1')]);
  await host.hooks['session:context'](a);
  assert.deepEqual(
    a.system.map((p: any) => p.text),
    ['base', 'SC', 'CM', 'WL', 'TS']
  );
  assert.ok(a.system.every((p: any) => p.type === 'text'));
  const again = ctx('s-ctx-a', [userMsg('u1'), toolMsg]);
  await host.hooks['session:context'](again);
  assert.equal(again.system.length, 1, 'a second request must not re-inject session notes');
  const b = ctx('s-ctx-b', [userMsg('u9')]);
  await host.hooks['session:context'](b);
  assert.equal(b.system.length, 5, 'a sibling session gets its own notes');
});

await check('context runs turn-stamp once per user message id', async () => {
  // catches: stamping on every tool round; no dedupe by message id; stamping when the last message is not a user's
  const { host } = await fakeSession();
  const before = runs('turn-stamp.sh').length;
  await host.hooks['session:context'](ctx('s-stamp', [userMsg('m1')]));
  assert.equal(runs('turn-stamp.sh').length, before + 1, 'first sight of m1 stamps');
  await host.hooks['session:context'](ctx('s-stamp', [userMsg('m1')]));
  assert.equal(runs('turn-stamp.sh').length, before + 1, 'm1 again must not stamp');
  await host.hooks['session:context'](ctx('s-stamp', [userMsg('m1'), toolMsg]));
  assert.equal(runs('turn-stamp.sh').length, before + 1, 'a tool round must not stamp');
  await host.hooks['session:context'](ctx('s-stamp', [userMsg('m1'), toolMsg, userMsg('m2')]));
  assert.equal(runs('turn-stamp.sh').length, before + 2, 'a new user message stamps again');
});

await check('turn-stamp notes land in system as a text part', async () => {
  // catches: running turn-stamp but dropping its output, or pushing a bare string
  const { host } = await fakeSession();
  await host.hooks['session:context'](ctx('s-ts-note', [toolMsg]));
  const p = ctx('s-ts-note', [userMsg('m7')]);
  await host.hooks['session:context'](p);
  assert.deepEqual(p.system, [{ type: 'text', text: 'base' }, { type: 'text', text: 'TS' }]);
});

await check('hooks send the right stdin payloads to the scripts', async () => {
  // catches: a hardcoded wrong trigger or source reaching the bash hooks
  const { host } = await fakeSession();
  await host.hooks['session:context'](ctx('s-stdin', [toolMsg]));
  await host.hooks['session:compaction'](ctx('s-stdin', [toolMsg]));
  assert.ok(runs('session-context.sh').some((l) => l.includes('"session_id":"s-stdin"') && l.includes('"source":"startup"')));
  assert.ok(runs('pre-compact-backup.sh').some((l) => l.includes('"session_id":"s-stdin"') && l.includes('"trigger":"auto"')));
});

await check('context with no messages does not crash and does not stamp', async () => {
  // catches: reading .role of undefined outside the guard
  const { host } = await fakeSession();
  const before = runs('turn-stamp.sh').length;
  await host.hooks['session:context'](ctx('s-empty', []));
  assert.equal(runs('turn-stamp.sh').length, before);
});

await check('compaction pushes the pre-compact notes into system every time', async () => {
  // catches: running the session-start scripts instead; once-per-session dedupe on compaction
  const { host } = await fakeSession();
  for (const n of [1, 2]) {
    const p = ctx('s-compact', [userMsg('u1')]);
    await host.hooks['session:compaction'](p);
    assert.deepEqual(p.system.map((x: any) => x.text), ['base', 'PCB', 'PCC'], `call ${n}`);
  }
});

const idle = (host: any, sessionID: string, background: any[] = []) =>
  host.hooks['session:experimental.idle']({ sessionID, background });

await check('idle with a green gate posts nothing', async () => {
  // catches: nudging without checking the verdict
  const { host, synthetic } = await fakeSession();
  rmSync(denyFlag, { force: true });
  await idle(host, 's-green');
  assert.equal(synthetic.length, 0);
});

await check('idle with a red gate posts a synthetic message, 3 times then stops', async () => {
  // catches: wrong synthetic shape; > instead of >= on the valve; valve never engaging; shared counter across sessions
  const { host, synthetic } = await fakeSession();
  writeFileSync(denyFlag, '');
  for (let i = 0; i < 5; i++) await idle(host, 's-red');
  assert.equal(synthetic.length, 3, 'exactly three nudges then silence');
  assert.deepEqual(synthetic[0], { sessionID: 's-red', text: 'gates red', metadata: { source: 'flow' } });
  assert.equal(runs('stop-gate.sh').filter((l) => l.includes('"s-red"')).length, 3, 'the valve skips the gate itself');
  await idle(host, 's-red-sibling');
  assert.equal(synthetic.length, 4, 'a sibling session has its own valve');
  rmSync(denyFlag, { force: true });
});

await check('a new user message reopens the valve after 3 red idles', async () => {
  // catches: the valve staying shut for the rest of the session
  const { host, synthetic } = await fakeSession();
  writeFileSync(denyFlag, '');
  for (let i = 0; i < 4; i++) await idle(host, 's-reopen');
  assert.equal(synthetic.length, 3, 'the 4th idle is valved');
  await host.hooks['session:context'](ctx('s-reopen', [userMsg('r1')]));
  await idle(host, 's-reopen');
  assert.equal(synthetic.length, 4, 'a new user message reopens the gate');
  rmSync(denyFlag, { force: true });
});

await check('flow\'s own synthetic nudge fed back as a user message does not reset the valve', async () => {
  // catches: treating any unseen user id as a new prompt, so red gates nudge forever
  const { host } = await fakeSession();
  const fed: any[] = [];
  (host.api as any).session.synthetic = async (a: any) => {
    fed.push({ id: `syn-${fed.length}`, role: 'user', content: a.text });
  };
  writeFileSync(denyFlag, '');
  await host.hooks['session:context'](ctx('s-loop', [userMsg('real')]));
  const before = runs('turn-stamp.sh').length;
  for (let i = 0; i < 5; i++) {
    await idle(host, 's-loop');
    if (fed[i]) await host.hooks['session:context'](ctx('s-loop', [userMsg('real'), fed[i]]));
  }
  assert.equal(fed.length, 3, 'exactly three nudges, the 4th idle posts nothing');
  assert.equal(runs('turn-stamp.sh').length, before, 'a synthetic nudge is not stamped as a prompt');
  await host.hooks['session:context'](ctx('s-loop', [{ id: 'real2', role: 'user', content: [{ type: 'text', text: 'carry on' }] }]));
  await idle(host, 's-loop');
  assert.equal(fed.length, 4, 'a real user message still reopens the valve');
  rmSync(denyFlag, { force: true });
});

await check('a rejected synthetic does not count toward the valve', async () => {
  // catches: incrementing before the nudge resolves
  const { host, synthetic } = await fakeSession();
  const real = (host.api as any).session.synthetic;
  (host.api as any).session.synthetic = async () => {
    throw new Error('boom');
  };
  writeFileSync(denyFlag, '');
  const err = console.error;
  console.error = () => {};
  try {
    for (let i = 0; i < 3; i++) await idle(host, 's-reject');
  } finally {
    console.error = err;
  }
  (host.api as any).session.synthetic = real;
  await idle(host, 's-reject');
  assert.equal(synthetic.length, 1, 'three failed nudges must not close the valve');
  rmSync(denyFlag, { force: true });
});

await check('idle resets the valve after a green run', async () => {
  // catches: a running total that never resets on a non-deny
  const { host, synthetic } = await fakeSession();
  writeFileSync(denyFlag, '');
  await idle(host, 's-reset');
  await idle(host, 's-reset');
  rmSync(denyFlag, { force: true });
  await idle(host, 's-reset');
  writeFileSync(denyFlag, '');
  for (let i = 0; i < 4; i++) await idle(host, 's-reset');
  assert.equal(synthetic.length, 5, '2 + 3 nudges; the 4th red after the reset is valved');
  rmSync(denyFlag, { force: true });
});

await check('idle passes stop_hook_active once a nudge has been sent', async () => {
  // catches: never telling stop-gate.sh it is already continuing
  const { host } = await fakeSession();
  writeFileSync(denyFlag, '');
  await idle(host, 's-active');
  await idle(host, 's-active');
  const mine = runs('stop-gate.sh').filter((l) => l.includes('"s-active"'));
  assert.ok(mine[0].includes('"stop_hook_active":false'), mine[0]);
  assert.ok(mine[1].includes('"stop_hook_active":true'), mine[1]);
  rmSync(denyFlag, { force: true });
});

await check('idle does not re-enter while a gate run is in flight', async () => {
  // catches: no inFlight guard, so two idles run the gate twice
  const { host, synthetic } = await fakeSession();
  writeFileSync(denyFlag, '');
  process.env.FAKE_GATE_SLEEP = '0.4';
  try {
    await Promise.all([idle(host, 's-flight'), idle(host, 's-flight')]);
  } finally {
    delete process.env.FAKE_GATE_SLEEP;
    rmSync(denyFlag, { force: true });
  }
  assert.equal(synthetic.length, 1);
  assert.equal(runs('stop-gate.sh').filter((l) => l.includes('"s-flight"')).length, 1);
});

await check('idle skips the gate while background work is running', async () => {
  // catches: ignoring background, so the gate fires under a running subagent
  const { host, synthetic } = await fakeSession();
  writeFileSync(denyFlag, '');
  await idle(host, 's-bg', [{ id: 'bg1' }]);
  rmSync(denyFlag, { force: true });
  assert.equal(synthetic.length, 0);
  assert.equal(runs('stop-gate.sh').filter((l) => l.includes('"s-bg"')).length, 0);
});

rmSync(fakeDir, { recursive: true, force: true });

console.log(failures === 0 ? '\nall checks passed' : `\n${failures} check(s) failed`);
process.exit(failures === 0 ? 0 : 1);
