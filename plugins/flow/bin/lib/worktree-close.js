'use strict';

// worktree-close.js — `flow worktree-close [<path>] [--dry-run]`: close a linked
// worktree whose PR merged. ExitWorktree counts squash-merged commits as unmerged
// and flow bookkeeping files as dirty, which pushes agents toward --force /
// branch -D / reset --hard (all blocked by git-guard). This proves "merged"
// (ancestor, cherry, content, or gh), tolerates only bookkeeping dirt, then
// removes the worktree without --force.

const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');

function git(cwd, args, opts = {}) {
  const r = spawnSync('git', ['-C', cwd, ...args], { encoding: 'utf8', ...opts });
  return { ok: r.status === 0, raw: r.stdout || '', out: (r.stdout || '').trim(), err: (r.stderr || '').trim() };
}

const real = (p) => { try { return fs.realpathSync(p); } catch { return path.resolve(p); } };

// Bookkeeping flow/serena leave behind; never counts as dirt.
const BOOKKEEPING = [
  /^\.specs\/\.next-call-count$/,
  /^\.specs\/\.current$/,
  /^\.specs\/[^/]+\/(review|verify)\//,
];

// Merged proof: ancestor, cherry (single-commit squash/rebase), content (every
// file the branch touched is identical in base), then gh (state + head sha).
// ponytail: content proof fails if base later edited those files; refusing is safe.
function mergeProof(wt, branch, base) {
  let proof = git(wt, ['merge-base', '--is-ancestor', 'HEAD', base]).ok ? 'ancestor' : '';
  const cherry = git(wt, ['cherry', base, 'HEAD']).out.split('\n').filter(Boolean);
  if (!proof && cherry.every((l) => l.startsWith('-'))) proof = 'cherry';
  if (!proof) {
    const mb = git(wt, ['merge-base', base, 'HEAD']).out;
    const changed = mb ? git(wt, ['diff', '--name-only', '-z', mb, 'HEAD']).raw.split('\0').filter(Boolean) : [];
    if (changed.length && git(wt, ['diff', '--quiet', 'HEAD', base, '--', ...changed]).ok) proof = 'content';
  }
  if (!proof) {
    const sha = git(wt, ['rev-parse', 'HEAD']).out;
    const gh = spawnSync('gh', ['pr', 'view', branch, '--json', 'state,headRefOid'], { cwd: wt, encoding: 'utf8', timeout: 20000 });
    try {
      const j = JSON.parse(gh.stdout || '{}');
      if (gh.status === 0 && j.state === 'MERGED' && j.headRefOid === sha) proof = 'gh';
    } catch { /* not JSON: no proof */ }
  }
  return { proof, cherry };
}

// Split `status --porcelain -z` into real dirt and untracked bookkeeping to delete.
function scanDirt(wt) {
  const dirty = [];
  const removable = [];
  const ents = git(wt, ['status', '--porcelain', '-z', '-uall']).raw.split('\0');
  for (let i = 0; i < ents.length; i++) {
    const e = ents[i];
    if (!e) continue;
    const xy = e.slice(0, 2);
    const p = e.slice(3);
    if (xy[0] === 'R' || xy[0] === 'C') i++; // next entry is the rename source
    const untracked = xy === '??';
    if (BOOKKEEPING.some((re) => re.test(p)) || (untracked && p.startsWith('.serena/'))) {
      if (untracked) removable.push(p);
    } else dirty.push(`${xy} ${p}`);
  }
  return { dirty, removable };
}

function run(args, _root, { stdout, stderr }) {
  const dry = args.includes('--dry-run');
  const pos = args.filter((a) => !a.startsWith('--'));
  const refuse = (msg) => { stderr.write(`flow worktree-close: ${msg}\n`); return 1; };

  const top = git(pos[0] || process.cwd(), ['rev-parse', '--show-toplevel']);
  if (!top.ok) return refuse(`${pos[0] || process.cwd()} is not inside a git checkout`);
  const wt = real(top.out);
  const gd = git(wt, ['rev-parse', '--git-dir']);
  const cd = git(wt, ['rev-parse', '--git-common-dir']);
  const gitDir = real(path.resolve(wt, gd.out));
  const common = real(path.resolve(wt, cd.out));
  if (gitDir === common) return refuse(`${wt} is not a linked worktree (nothing to close)`);
  const main = path.dirname(common);

  const branch = git(wt, ['symbolic-ref', '--short', '-q', 'HEAD']).out;
  if (!branch) return refuse('worktree has a detached HEAD; no branch to close');

  // failure is fine (offline, no remote, timeout); never prompt for credentials
  git(wt, ['fetch', '-q', 'origin'], { timeout: 20000, env: { ...process.env, GIT_TERMINAL_PROMPT: '0' } });
  const head = git(wt, ['symbolic-ref', '-q', 'refs/remotes/origin/HEAD']).out.replace(/^refs\/remotes\//, '');
  const base = [head, 'origin/main', 'main'].find((b) => b && git(wt, ['rev-parse', '-q', '--verify', `${b}^{commit}`]).ok);
  if (!base) return refuse('no base branch found (origin/HEAD, origin/main, main)');

  const { proof, cherry } = mergeProof(wt, branch, base);
  if (!proof) {
    const plus = cherry.filter((l) => l.startsWith('+'));
    const n = git(wt, ['rev-list', '--count', `${base}..HEAD`]).out || String(plus.length);
    return refuse(`${n} unmerged commit(s) on ${branch} vs ${base}\n${plus.slice(0, 10).join('\n')}`);
  }

  const { dirty, removable } = scanDirt(wt);
  if (dirty.length) return refuse(`uncommitted changes in ${wt}:\n${dirty.join('\n')}`);

  const say = (s) => stdout.write(`${dry ? '[dry-run] ' : ''}${s}\n`);
  say(`merged into ${base} (${proof})`);
  for (const p of removable) {
    say(`delete untracked ${p}`);
    if (!dry) fs.rmSync(path.join(wt, p), { force: true });
  }
  say(`git worktree remove ${wt}`);
  if (!dry) {
    const r = git(main, ['worktree', 'remove', wt]);
    if (!r.ok) return refuse(`git worktree remove failed: ${r.err}`);
  }
  say(`git branch -d ${branch}`);
  const err = dry ? '' : deleteBranch(main, branch, proof, say);
  if (err) stderr.write(`flow worktree-close: worktree already removed, but branch delete failed: ${err}\n  delete it with: git -C ${main} branch -D ${branch}\n`);
  stdout.write(`cd ${main}\n`);
  return err ? 1 : 0;
}

// Returns '' on success, else git's error. -d fails for squash merges or a stale
// local base; -D is safe because every proof except gh shows the commits (or
// their content) are in base.
function deleteBranch(main, branch, proof, say) {
  let r = git(main, ['branch', '-d', branch]);
  if (!r.ok && proof !== 'gh') {
    say(`git branch -D ${branch}`);
    r = git(main, ['branch', '-D', branch]);
  }
  return r.ok ? '' : r.err || 'unknown error';
}

module.exports = { run };
