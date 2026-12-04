/**
 * Self-check for the opencode shim. Run it with:  bun plugins/flow/opencode/flow.test.ts
 *
 * The whole risk of the shim strategy is one thing: does the Claude-shaped JSON
 * this file synthesizes actually satisfy the real bash hooks? So the important
 * cases here run the REAL scripts in ../hooks, not mocks.
 */

import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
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

await check('execute.after leaves a failed call untouched', async () => {
  // catches: appending notes when status is not completed
  const r = await after('write', { path: '/tmp/x.ts', content: 'x' }, 'boom', 'error');
  assert.deepEqual(r.content, [{ type: 'text', text: 'boom' }]);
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
  assert.deepEqual([...v2Host.disposed].sort(), ['tool:execute.after', 'tool:execute.before']);
});

console.log(failures === 0 ? '\nall checks passed' : `\n${failures} check(s) failed`);
process.exit(failures === 0 ? 0 : 1);
