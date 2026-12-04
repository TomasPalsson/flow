#!/usr/bin/env bash
# test_next.sh — the flow v2 router (spec 004 K-C, research 11 §3.4): one test
# per state row, over fixture .specs/ trees in a tmp_repo.
#
# Sourced by run.sh; every t_next_* function below is discovered and run.
# Self-contained: TEST_ONLY can restrict a run to this one file, so it must
# not depend on test_cli.sh having been sourced.
set -u

NX_CLI_PATH=""
NX_CLI_PATH=$(cd "$HERE/../../../.." && pwd -P)
NX_CLI_PATH="$NX_CLI_PATH/bin/.local/bin/flow"
[ -x "$SCAN_DIR/../bin/flow" ] && NX_CLI_PATH="$SCAN_DIR/../bin/flow"

# nx_cli_in <project-dir> <home-dir> <args...> — run the CLI with cwd=<dir>
# and HOME=<home>, without moving this runner's own cwd. Sets RC/OUT/ERR.
nx_cli_in() {
	local dir home
	dir=$1
	home=$2
	shift 2
	run_cmd bash -c 'cd "$1" || exit 1; export HOME="$2"; shift 2; exec "$@"' \
		_ "$dir" "$home" node "$NX_CLI_PATH" "$@"
}

# nx_tasks <file> <base-sha> <header-extra> <body-line...> — write a TASKS.md
# whose Base: is a real commit, so the git joins have something to check.
nx_tasks() {
	local f=$1 base=$2 extra=$3
	shift 3
	{
		printf '# Tasks — fixture\n'
		printf 'Spec: spec.md · Base: %s · Route: dispatch · Test: `true`\n' "$base"
		[ -n "$extra" ] && printf '%s\n' "$extra"
		printf '\n## Behaviors\n'
		printf '| ID | Given / When / Then | Task | Proven by |\n'
		printf '|----|---------------------|------|-----------|\n'
		printf '| B1 | given / when / then | T001 | t1 |\n'
		printf '\n## Phase 1 — p\nGoal: g\nIndependent test: `true`\n'
		printf '%s\n' "$@"
	} >"$f"
}

# nx_feature <repo> <slug> — a feature dir with spec.md, made current.
nx_feature() {
	mkdir -p "$1/.specs/$2"
	printf '# Spec\n' >"$1/.specs/$2/spec.md"
	printf '%s\n' "$2" >"$1/.specs/.current"
}

# nx_commit <repo> <path> — one commit touching <path>; echoes the short sha.
nx_commit() {
	(
		cd "$1" || exit 1
		mkdir -p "$(dirname "$2")"
		printf 'x\n' >"$2"
		git add -A && git commit -qm "$2"
	) >/dev/null 2>&1
	git -C "$1" rev-parse --short HEAD
}

# ---------------------------------------------------------------------------
# row 0 — scan-failed. "Refusing to report clean" is the whole point: today
# `terraform` reports clean while spec-gate denies every edit on that branch.
# ---------------------------------------------------------------------------

t_next_row0_not_a_git_repo() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_dir) # no git init
	nx_cli_in "$proj" "$home" next
	assert_rc 0 "row 0 outside a repo exits 0"
	assert_contains "$OUT" "Next: flow init" "outside a repo the runnable answer is flow init"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "scan-failed"' "outside a repo the state is scan-failed"
	assert_contains "$OUT" '"scan_failed": true' "outside a repo the scan_failed gate is set"
	rm -rf "$home" "$proj"
}

t_next_row0_git_missing_says_so() {
	# BUG 4: with git missing from PATH, `flow next` used to say the directory
	# is not a git repo — wrong diagnosis, wrong fix. PATH is emptied (not just
	# missing a dir) so no `git` anywhere is reachable; node is invoked by its
	# own absolute path so this does not also take node off the path.
	local home proj node_bin
	home=$(tmp_dir)
	proj=$(tmp_dir) # no git init — git is not even runnable here
	node_bin=$(command -v node)
	run_cmd bash -c 'cd "$1" || exit 1; export HOME="$2"; export PATH=""; shift 2; exec "$@"' \
		_ "$proj" "$home" "$node_bin" "$NX_CLI_PATH" next --json
	assert_contains "$OUT" '"state": "scan-failed"' "git missing from PATH is scan-failed, not idle"
	assert_contains "$OUT" '"why": "git not found on PATH"' "the why names the actual problem"
	assert_not_contains "$OUT" "is not a git repo" "and does not misdiagnose it as a missing repo"
	rm -rf "$home" "$proj"
}

t_next_row0_lint_crash_is_not_clean() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 a — files: a.py — verify: `true`'
	# FLOW_SCRIPTS_DIR pins the flow-lint lookup at an empty dir, so the router
	# cannot lint — and must say so rather than report a state.
	run_cmd bash -c 'cd "$1" || exit 1; export HOME="$2"; export FLOW_SCRIPTS_DIR="$3"; shift 3; exec "$@"' \
		_ "$proj" "$home" "$home" node "$NX_CLI_PATH" next --json
	assert_contains "$OUT" '"state": "scan-failed"' "a missing flow-lint is scan-failed, not clean"
	assert_contains "$OUT" 'refusing to report clean' "row 0 says it is refusing to report clean"
	rm -rf "$home" "$proj"
}

# ---------------------------------------------------------------------------
# row 1a — blocked. A [ -f ] presence test no fenced example can fake.
# ---------------------------------------------------------------------------

t_next_row1a_blocked() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	mkdir -p "$proj/.specs"
	printf 'the migration corrupts prod rows\n' >"$proj/.specs/BLOCKED.md"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "blocked"' "BLOCKED.md routes to blocked"
	assert_contains "$OUT" '"blocked": true' "the blocked gate is set"
	assert_contains "$OUT" 'the migration corrupts prod rows' "the deny text quotes BLOCKED.md's first line"
	assert_contains "$OUT" '/flow:next --force' "every hard stop names its own bypass"
	rm -rf "$home" "$proj"
}

t_next_row1a_force_bypasses_blocked() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	mkdir -p "$proj/.specs"
	printf 'stop\n' >"$proj/.specs/BLOCKED.md"
	nx_cli_in "$proj" "$home" next --json --force
	assert_not_contains "$OUT" '"state": "blocked"' "--force routes past BLOCKED.md"
	assert_contains "$OUT" '"blocked": true' "--force still reports the blocked gate as data"
	rm -rf "$home" "$proj"
}

# ---------------------------------------------------------------------------
# row 1b — the completeness scan. gsd reports and halts; it never switches.
# ---------------------------------------------------------------------------

t_next_row1b_other_approved_feature_reports_and_halts() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-a
	nx_feature "$proj" 002-b
	printf '002-b\n' >"$proj/.specs/.current"
	nx_tasks "$proj/.specs/001-a/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 unfinished — files: a.py — verify: `true`'
	nx_tasks "$proj/.specs/002-b/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 also open — files: b.py — verify: `true`'
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "disagreement"' "another approved feature with open tasks halts"
	assert_contains "$OUT" '001-a (1 open)' "the report names the other feature and its open count"
	assert_contains "$OUT" '"slug": "002-b"' "the pointer is authoritative — the scan does not switch it"
	assert_contains "$OUT" '--force' "the report names the bypass"
	rm -rf "$home" "$proj"
}

t_next_row1b_force_carries_on_here() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-a
	nx_feature "$proj" 002-b
	printf '002-b\n' >"$proj/.specs/.current"
	nx_tasks "$proj/.specs/001-a/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 unfinished — files: a.py — verify: `true`'
	nx_tasks "$proj/.specs/002-b/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 also open — files: b.py — verify: `true`'
	nx_cli_in "$proj" "$home" next --json --force
	assert_contains "$OUT" '"state": "building"' "--force carries on with the active feature"
	rm -rf "$home" "$proj"
}

# ---------------------------------------------------------------------------
# row 1c — looping. --unattended is meant to be looped; nothing bounded it.
# ---------------------------------------------------------------------------

t_next_row1c_five_calls_with_no_state_change() {
	local home proj base i
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 a — files: a.py — verify: `true`'
	i=0
	while [ "$i" -lt 4 ]; do
		nx_cli_in "$proj" "$home" next >/dev/null 2>&1
		i=$((i + 1))
	done
	# --peek: observing the counter must not move it (--json counts, F6)
	nx_cli_in "$proj" "$home" next --peek --json
	assert_contains "$OUT" '"consecutive_calls": 4' "the counter survives between calls"
	nx_cli_in "$proj" "$home" next
	assert_contains "$OUT" "consecutive flow next calls with no state change" "5 calls with no change stops"
	assert_contains "$OUT" "/flow:next --force" "the loop stop names its own bypass"
	rm -rf "$home" "$proj"
}

t_next_row1c_counter_resets_on_a_state_change() {
	local home proj base i
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "" \
		'- [ ] T001 a — files: a.py — verify: `true`'
	i=0
	while [ "$i" -lt 3 ]; do
		nx_cli_in "$proj" "$home" next >/dev/null 2>&1
		i=$((i + 1))
	done
	# approving changes the state, so the counter must start over
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 a — files: a.py — verify: `true`'
	nx_cli_in "$proj" "$home" next >/dev/null 2>&1
	nx_cli_in "$proj" "$home" next --peek --json
	assert_contains "$OUT" '"consecutive_calls": 1' "a state change resets the counter"
	rm -rf "$home" "$proj"
}

# ---------------------------------------------------------------------------
# rows 1d / 1e — invalid, and lying
# ---------------------------------------------------------------------------

t_next_row1d_lint_error_is_invalid() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 no verify at all — files: a.py'
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "invalid"' "a lint ERROR routes to invalid"
	assert_contains "$OUT" '"lint_error": true' "the lint_error gate is set"
	assert_contains "$OUT" 'has no verify:' "the first ERROR is printed verbatim"
	assert_contains "$OUT" 'fix:' "the ERROR's fix: string is printed with it"
	rm -rf "$home" "$proj"
}

t_next_row1d_preapproved_verified_without_claim_check_is_invalid() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" \
		$'Approved: 2026-10-09 by user\nVerified: 2026-10-09 by user (pre-approved: /flow:next --finish)' \
		'- [x] T001 a — files: a.py — verify: `true`'
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "invalid"' "a pre-approved Verified: with no claim-check file routes to invalid"
	assert_contains "$OUT" 'claim-check.md' "the router names the missing claim-check file"
	mkdir -p "$proj/.specs/001-x/verify"
	printf '1 confirmed, 0 unsupported, 0 inconclusive, 0 not-checkable.\n' >"$proj/.specs/001-x/verify/claim-check.md"
	nx_cli_in "$proj" "$home" next --json
	assert_not_contains "$OUT" 'claim-check' "a clean claim-check file clears the gate"
	rm -rf "$home" "$proj"
}

t_next_row1e_lying_tick() {
	local home proj base sha
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	sha=$(nx_commit "$proj" src/a.py)
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		"- [x] T001 claims a commit that touched none of its files — files: src/zzz.py — verify: \`true\` — done: $sha"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "lying"' "a tick whose commit touched none of files: routes to lying"
	assert_contains "$OUT" '"unreachable_done": true' "the unreachable_done gate is set"
	rm -rf "$home" "$proj"
}

# ---------------------------------------------------------------------------
# rows 2, 3, 4
# ---------------------------------------------------------------------------

t_next_row2_no_project() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	nx_cli_in "$proj" "$home" next
	assert_contains "$OUT" "Next: /flow:spec" "an empty repo points at the only door"
	assert_contains "$OUT" "nothing in flight" "row 2 says nothing is in flight"
	rm -rf "$home" "$proj"
}

t_next_row3_ambiguous_never_guesses() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	mkdir -p "$proj/.specs/001-a" "$proj/.specs/002-b"
	printf '# Spec\n' >"$proj/.specs/001-a/spec.md"
	printf '# Spec\n' >"$proj/.specs/002-b/spec.md"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "ambiguous"' "two features and no pointer is ambiguous"
	assert_contains "$OUT" '"command": "flow use ' "the answer is a runnable flow use"
	assert_contains "$OUT" '"feature": null' "row 3 never guesses a feature"
	rm -rf "$home" "$proj"
}

t_next_row3_branch_resolves_without_a_pointer() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	mkdir -p "$proj/.specs/001-entry-tagging"
	printf '# Spec\n' >"$proj/.specs/001-entry-tagging/spec.md"
	git -C "$proj" checkout -q -b flow/entry-tagging
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "drafting"' "an exact flow/<slug> branch resolves the feature"
	assert_contains "$OUT" '001-entry-tagging' "the resolved feature is named"
	rm -rf "$home" "$proj"
}

t_next_row3_a_pointer_naming_nothing_says_so() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	mkdir -p "$proj/.specs/001-a"
	printf '# Spec\n' >"$proj/.specs/001-a/spec.md"
	printf '009-gone\n' >"$proj/.specs/.current"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "ambiguous"' "a pointer at a missing dir is ambiguous, not a crash"
	assert_contains "$OUT" '009-gone' "the stale pointer's own value is named"
	rm -rf "$home" "$proj"
}

t_next_row4_drafting() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	nx_feature "$proj" 001-x
	nx_cli_in "$proj" "$home" next
	assert_contains "$OUT" "Next: /flow:next" "drafting continues with the only build verb"
	assert_contains "$OUT" "TASKS.md not yet" "row 4 says what is missing"
	assert_contains "$OUT" "Then: /clear" "a state that ends in work asks for a /clear"
	rm -rf "$home" "$proj"
}

# ---------------------------------------------------------------------------
# rows 5, 6, 7 — the build
# ---------------------------------------------------------------------------

t_next_row5_unapproved_is_a_hard_gate() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "" \
		'- [ ] T001 a — files: a.py — verify: `true`'
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "unapproved"' "a TASKS.md with no Approved: is unapproved"
	assert_contains "$OUT" '"human_gate": true' "row 5 is flagged as a human gate"
	assert_contains "$OUT" '"command": "reply' "row 5 asks for the word first, not a read of TASKS.md"
	assert_contains "$OUT" 'full plan: .specs/001-x/TASKS.md' "row 5 still names where the full plan lives"
	assert_contains "$OUT" '"after": null' "a hard gate never asks for a /clear"
	rm -rf "$home" "$proj"
}

t_next_row6_building_names_the_wave() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 first — files: a.py — verify: `true`' \
		'- [ ] T002 [P] second — files: b.py — verify: `true` — after: T001' \
		'- [ ] T003 [P] third — files: c.py — verify: `true` — after: T001'
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "building"' "an unchecked T### is building"
	assert_contains "$OUT" '"T001"' "wave 0 holds the dependency-free task"
	assert_not_contains "$OUT" '"T002"' "wave 1 does not start before wave 0 reports"
	assert_contains "$OUT" '"after": "/clear"' "building asks for a /clear"
	rm -rf "$home" "$proj"
}

t_next_why_names_before_ids() {
	local home proj proj2 base sha
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T004 [P] Tag filter chip — files: a.py — verify: `true`' \
		'- [ ] T005 [P] A very long title that goes well past forty characters for sure — files: b.py — verify: `true`' \
		'' '## Gates' '- [ ] G001 project gates clean — verify: `true`'
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" 'wave Tag filter chip (T004), A very long title that goes well past f' "building why wraps each name around its id"
	assert_contains "$OUT" '(T005)' "the truncated title still carries its id"
	assert_not_contains "$OUT" 'wave T004, T005' "no bare id list in the building why"
	assert_contains "$OUT" '"ids": [' "the wave ids stay machine-readable"
	proj2=$(tmp_repo)
	base=$(git -C "$proj2" rev-parse --short HEAD)
	nx_feature "$proj2" 001-x
	sha=$(nx_commit "$proj2" a.py)
	nx_tasks "$proj2/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		"- [x] T001 a — files: a.py — verify: \`true\` — done: $sha" \
		'' '## Gates' '- [ ] G001 project gates clean — verify: `true`' '- [ ] G002 branch review clean — verify: `true`'
	nx_cli_in "$proj2" "$home" next --json
	assert_contains "$OUT" 'gates open: project gates clean (G001), branch review clean (G002)' "gating why wraps each gate name around its id"
	assert_not_contains "$OUT" 'gates open: G001' "no bare gate id list"
	assert_contains "$OUT" 'flow tick G001 G002' "the tick command keeps bare ids"
	rm -rf "$home" "$proj" "$proj2"
}

t_next_row6_parallel_wave_is_flagged() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 [P] one — files: a.py — verify: `true`' \
		'- [ ] T002 [P] two — files: b.py — verify: `true`'
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"parallel": true' "two disjoint [P] tasks in one wave dispatch in parallel"
	rm -rf "$home" "$proj"
}

t_next_row7_checkpoint_prints_its_own_text() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] CHK011 look at the filter chip at 375px in dark mode — files: ui.tsx — verify: human: user says yes'
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "checkpoint"' "a leading CHK### is a checkpoint"
	assert_contains "$OUT" 'look at the filter chip at 375px in dark mode' "the CHK line's own text is printed verbatim"
	assert_contains "$OUT" '"human_gate": true' "a checkpoint is a human gate"
	rm -rf "$home" "$proj"
}

# ---------------------------------------------------------------------------
# BUG 3: nothing warned when a feature was being built on the default branch.
# ---------------------------------------------------------------------------

t_next_row6_building_on_main_warns() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	git -C "$proj" checkout -q -B main
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 a — files: a.py — verify: `true`'
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "building"' "sanity: still building"
	assert_contains "$OUT" 'warning: on main; run: git checkout -b flow/x' "building on main carries the warning and its fix"
	rm -rf "$home" "$proj"
}

t_next_row5_unapproved_on_master_warns() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	git -C "$proj" checkout -q -B master
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "" \
		'- [ ] T001 a — files: a.py — verify: `true`'
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "unapproved"' "sanity: still unapproved"
	assert_contains "$OUT" 'warning: on master; run: git checkout -b flow/x' "master is caught too, not just main"
	rm -rf "$home" "$proj"
}

t_next_a_feature_branch_carries_no_main_branch_warning() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	git -C "$proj" checkout -q -b flow/entry-tagging
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-entry-tagging
	nx_tasks "$proj/.specs/001-entry-tagging/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 a — files: a.py — verify: `true`'
	nx_cli_in "$proj" "$home" next --json
	assert_not_contains "$OUT" 'warning: on' "a flow/<slug> branch gets no main-branch warning"
	rm -rf "$home" "$proj"
}

# ---------------------------------------------------------------------------
# rows 8, 9, 10 — the two halves of done, deliberately kept apart
# ---------------------------------------------------------------------------

t_next_row8_gating() {
	local home proj base sha
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	sha=$(nx_commit "$proj" a.py)
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		"- [x] T001 a — files: a.py — verify: \`true\` — done: $sha" \
		'' '## Gates' '- [ ] G001 clean — verify: `true`'
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "gating"' "all tasks done with a gate open is gating"
	assert_contains "$OUT" 'G001' "the open gate is named"
	assert_contains "$OUT" 'PASS-' "row 8 says what it has to write"
	rm -rf "$home" "$proj"
}

# A PASS that covers HEAD does not finish the gates: a G### still open keeps
# the router in gating, and ticking it (TASKS.md only) keeps the PASS valid.
t_next_row8_green_pass_with_open_gate_stays_gating() {
	local home proj base sha
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	sha=$(nx_commit "$proj" a.py)
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		"- [x] T001 a — files: a.py — verify: \`true\` — done: $sha" \
		'' '## Gates' '- [ ] G001 clean — verify: `true`' '- [x] G002 lint — verify: `true`'
	printf 'gates green\n' >"$proj/.specs/001-x/PASS-$sha.md"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "gating"' "PASS covers HEAD but G001 is open: still gating"
	assert_contains "$OUT" "PASS-$sha.md is green; tick the gates: flow tick G001" "the why names the PASS and the open gate"
	assert_not_contains "$OUT" '"state": "unverified"' "an open gate never reaches unverified"
	rm -rf "$home" "$proj"
}

t_next_row8_ticking_the_gates_keeps_the_pass_valid() {
	local home proj base sha
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	sha=$(nx_commit "$proj" a.py)
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		"- [x] T001 a — files: a.py — verify: \`true\` — done: $sha" \
		'' '## Gates' '- [ ] G001 clean — verify: `true`'
	printf 'gates green\n' >"$proj/.specs/001-x/PASS-$sha.md"
	(cd "$proj" && git add -A && git commit -qm "pass") >/dev/null 2>&1
	nx_cli_in "$proj" "$home" tick G001
	# commit only the feature dir: flow tick also writes .specs/.next-call-count
	(cd "$proj" && git add .specs/001-x && git commit -qm "tick") >/dev/null 2>&1
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "unverified"' "flow tick G001 leaves the PASS valid; all gates ticked is unverified"
	rm -rf "$home" "$proj"
}

t_next_row9_unverified_is_a_hard_gate() {
	local home proj base sha
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	sha=$(nx_commit "$proj" a.py)
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		"- [x] T001 a — files: a.py — verify: \`true\` — done: $sha" \
		'' '## Gates' "- [x] G001 clean — verify: \`true\` — done: $sha"
	printf 'gates green\n' >"$proj/.specs/001-x/PASS-$sha.md"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "unverified"' "a PASS for HEAD with no Verified: is unverified"
	assert_contains "$OUT" '"human_gate": true' "row 9 is a human gate"
	assert_contains "$OUT" 'verify/' "row 9 points the human at the evidence dir"
	rm -rf "$home" "$proj"
}

t_next_row10_a_later_commit_invalidates_the_pass() {
	local home proj base sha
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	sha=$(nx_commit "$proj" a.py)
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user
Verified: 2026-09-08 by user" \
		"- [x] T001 a — files: a.py — verify: \`true\` — done: $sha" \
		'' '## Gates' "- [x] G001 clean — verify: \`true\` — done: $sha"
	printf 'gates green\n' >"$proj/.specs/001-x/PASS-$sha.md"
	nx_commit "$proj" b.py >/dev/null # PASS-<sha> is self-invalidating by design
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "stale-pass"' "a commit after the PASS drops back to the gates"
	assert_contains "$OUT" "PASS-$sha.md is not HEAD" "row 10 names the stale PASS"
	rm -rf "$home" "$proj"
}

# BUG 1: PASS-<sha>.md used to cover HEAD only when <sha> matched HEAD
# exactly — but writing PASS-<sha>.md and committing it moves HEAD, and so
# does ticking G### (which edits TASKS.md). Both used to gate forever. Neither
# commit ever leaves the feature dir, so passCovers must still say yes.
t_next_row9_pass_committed_then_tick_committed_still_covers() {
	local home proj base sha1 sha2
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	sha1=$(nx_commit "$proj" a.py)
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		"- [x] T001 a — files: a.py — verify: \`true\` — done: $sha1" \
		'' '## Gates' '- [ ] G001 clean — verify: `true`'
	printf 'gates green\n' >"$proj/.specs/001-x/PASS-$sha1.md"
	# commit the PASS file itself — HEAD moves, but the change never left .specs/
	sha2=$(nx_commit "$proj" ".specs/001-x/PASS-$sha1.md")
	# now tick G001 by hand, referencing the PASS commit, and commit that too —
	# another edit that never leaves .specs/001-x/
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		"- [x] T001 a — files: a.py — verify: \`true\` — done: $sha1" \
		'' '## Gates' "- [x] G001 clean — verify: \`true\` — done: $sha2"
	(cd "$proj" && git add -A && git commit -qm "tick G001") >/dev/null 2>&1
	nx_cli_in "$proj" "$home" next --json
	assert_not_contains "$OUT" '"state": "gating"' "a PASS committed, then a tick committed, still covers HEAD — no endless gating loop"
	assert_contains "$OUT" '"state": "unverified"' "with no Verified: yet the router asks a human instead of re-running the gates"
	rm -rf "$home" "$proj"
}

# The other half: a PASS that IS committed still has to go stale the moment a
# later commit touches something outside the feature dir — passCovers must
# not become a rubber stamp just because the PASS file itself was committed.
t_next_row10_commit_outside_feature_dir_after_committed_pass_is_stale() {
	local home proj base sha1
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	sha1=$(nx_commit "$proj" a.py)
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user
Verified: 2026-09-08 by user" \
		"- [x] T001 a — files: a.py — verify: \`true\` — done: $sha1" \
		'' '## Gates' "- [x] G001 clean — verify: \`true\` — done: $sha1"
	printf 'gates green\n' >"$proj/.specs/001-x/PASS-$sha1.md"
	nx_commit "$proj" ".specs/001-x/PASS-$sha1.md" >/dev/null # the PASS file, committed
	nx_commit "$proj" "src/other.py" >/dev/null # touches a file outside .specs/001-x/
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "stale-pass"' "a later commit outside the feature dir invalidates the pass, even though the pass itself was committed"
	assert_contains "$OUT" "PASS-$sha1.md is not HEAD" "row 10 still names the stale PASS"
	rm -rf "$home" "$proj"
}

# ---------------------------------------------------------------------------
# rows 11, 13
# ---------------------------------------------------------------------------

t_next_row11_shippable() {
	local home proj base sha
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	sha=$(nx_commit "$proj" a.py)
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user
Verified: 2026-09-08 by user" \
		"- [x] T001 a — files: a.py — verify: \`true\` — done: $sha" \
		'' '## Gates' "- [x] G001 clean — verify: \`true\` — done: $sha"
	printf 'gates green\n' >"$proj/.specs/001-x/PASS-$sha.md"
	# a gh that always fails makes "no PR" the deterministic answer, with no
	# network call and no dependence on gh being installed at all
	printf '#!/bin/sh\nexit 1\n' >"$home/gh"
	chmod +x "$home/gh"
	run_cmd bash -c 'cd "$1" || exit 1; export HOME="$2"; export PATH="$2:$PATH"; shift 2; exec "$@"' \
		_ "$proj" "$home" node "$NX_CLI_PATH" next --json
	assert_contains "$OUT" '"state": "shippable"' "verified with no PR is shippable"
	assert_contains "$OUT" '"after": "/clear"' "shippable ends in work, so it asks for a /clear"
	rm -rf "$home" "$proj"
}

t_next_row12_pr_found_by_upstream_name() {
	# stealth pushes HEAD:<plain-name>, so `gh pr view <local-branch>` finds
	# nothing; the PR is only findable by the upstream branch name
	local home proj base sha
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	sha=$(nx_commit "$proj" a.py)
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user
Verified: 2026-09-08 by user" \
		"- [x] T001 a — files: a.py — verify: \`true\` — done: $sha" \
		'' '## Gates' "- [x] G001 clean — verify: \`true\` — done: $sha"
	printf 'gates green\n' >"$proj/.specs/001-x/PASS-$sha.md"
	git -C "$proj" checkout -qb flow/x
	printf '#!/bin/sh\ncase "$*" in\n"pr list --head feat/x "*someone*) echo 77 ;;\n*) exit 1 ;;\nesac\n' >"$home/gh"
	chmod +x "$home/gh"
	run_cmd bash -c 'cd "$1" || exit 1; export HOME="$2"; export PATH="$2:$PATH"; shift 2; exec "$@"' \
		_ "$proj" "$home" node "$NX_CLI_PATH" next --json
	assert_contains "$OUT" '"state": "shippable"' "no upstream configured: the old no-PR answer holds"
	git -C "$proj" config branch.flow/x.remote fork
	git -C "$proj" config branch.flow/x.merge refs/heads/feat/x
	git -C "$proj" config remote.fork.url /somewhere/local/path
	run_cmd bash -c 'cd "$1" || exit 1; export HOME="$2"; export PATH="$2:$PATH"; shift 2; exec "$@"' \
		_ "$proj" "$home" node "$NX_CLI_PATH" next --json
	assert_contains "$OUT" '"state": "shippable"' "a remote url with no parseable owner is not guessed at"
	git -C "$proj" config remote.fork.url git@github.com:someone/repo.git
	run_cmd bash -c 'cd "$1" || exit 1; export HOME="$2"; export PATH="$2:$PATH"; shift 2; exec "$@"' \
		_ "$proj" "$home" node "$NX_CLI_PATH" next --json
	assert_contains "$OUT" '"state": "shipped"' "a PR under the upstream branch name is found"
	assert_contains "$OUT" 'PR #77' "and its number is reported"
	rm -rf "$home" "$proj"
}

t_next_row13_idle() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	mkdir -p "$proj/.specs/001-x" # a feature dir with nothing left in it
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "idle"' "a feature dir with no spec and no tasks is idle"
	assert_contains "$OUT" '/flow:spec' "idle points back at the only door"
	rm -rf "$home" "$proj"
}

t_next_an_empty_active_feature_is_not_idle() {
	# new-spec --current makes the dir before /flow:spec fills it. Reporting
	# "nothing unchecked anywhere" at someone three seconds into a feature is
	# true and useless; row 2 names the dir instead.
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	mkdir -p "$proj/.specs/001-x"
	printf '001-x\n' >"$proj/.specs/.current"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "no-project"' "an empty but pointed-at feature is row 2"
	assert_contains "$OUT" '.specs/001-x/ is empty' "and the why names the dir"
	rm -rf "$home" "$proj"
}

# ---------------------------------------------------------------------------
# sibling states: an active loop, and a prep waiting on its spec
# ---------------------------------------------------------------------------

t_next_loop_active_wins_over_everything() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	mkdir -p "$proj/.claude/loop" "$proj/.specs"
	printf 'stop\n' >"$proj/.specs/BLOCKED.md"
	{
		printf -- '---\n'
		printf 'status: active\n'
		printf 'shape: fresh\n'
		printf 'goal: x\n'
		printf 'verify: "true"\n'
		printf 'iteration: 0\n'
		printf 'max_iterations: 5\n'
		printf 'started_at: 2026-01-01T00:00:00Z\n'
		printf -- '---\n'
	} >"$proj/.claude/loop/loop.md"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "loop-active"' "an active loop contract is checked before the router"
	assert_contains "$OUT" 'flow loop run' "a fresh loop resumes with flow loop run"
	nx_cli_in "$proj" "$home" next
	# FR-02: the reason field is no longer empty, so the exact output is two
	# lines. Kept byte-exact on purpose — a loosened match here would stop
	# catching a why: that goes blank, or leaks JS `undefined`, again.
	assert_eq "$OUT" 'Next: flow loop run
Why: loop "x" at iteration 0/5 — inspect with flow loop status' "K-L's exact two-line contract survives the router rewrite"
	rm -rf "$home" "$proj"
}

# Finding 3: a corrupt contract still owns the repo (state stays
# loop-active — nothing else may run until it is dealt with), but `flow
# loop run` refuses it outright (cmdRun gates on contract.corrupt) and
# `flow loop tick` self-disarms it on the next call either way. The router
# must name the recovery instead of repeating a command that cannot
# actually make progress, with the corruption reason stated verbatim.
t_next_loop_active_corrupt_names_stop() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	mkdir -p "$proj/.claude/loop"
	{
		printf -- '---\n'
		printf 'status: active\n'
		printf 'shape: fresh\n'
		printf 'goal: x\n'
		printf 'verify: "true"\n'
		printf 'iteration: 0\n'
		printf 'max_iterations: 5\n'
		printf 'started_at: \n'
		printf -- '---\n'
	} >"$proj/.claude/loop/loop.md"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "loop-active"' "a corrupt contract still owns the repo"
	assert_contains "$OUT" '"command": "flow loop stop"' "corrupt names the recovery command instead of a command that would refuse"
	assert_contains "$OUT" '"why": "started_at is not a parseable timestamp' "the why states the corruption reason verbatim"
	nx_cli_in "$proj" "$home" next
	assert_eq "$OUT" "Next: flow loop stop
Why: started_at is not a parseable timestamp: ''" "the plain-text output is also byte-exact"
	rm -rf "$home" "$proj"
}

# B2/FR-02 — an armed loop names itself instead of leaving the reason field
# empty: the goal, the iteration, and the command that shows more.
t_next_loop_active_why() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	mkdir -p "$proj/.claude/loop"
	{
		printf -- '---\n'
		printf 'status: active\n'
		printf 'shape: session\n'
		printf 'goal: "ship the thing"\n'
		printf 'verify: "true"\n'
		printf 'iteration: 3\n'
		printf 'max_iterations: 10\n'
		printf 'started_at: 2026-01-01T00:00:00Z\n'
		printf -- '---\n'
	} >"$proj/.claude/loop/loop.md"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"why": "loop \"ship the thing\" at iteration 3/10 — inspect with flow loop status"' "the reason field names the goal, the iteration and the status command"
	nx_cli_in "$proj" "$home" next
	assert_contains "$OUT" 'Why: loop "ship the thing" at iteration 3/10 — inspect with flow loop status' "the plain-text Why line names the goal, the iteration and the status command"
	rm -rf "$home" "$proj"
}

t_next_prep_ready() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	mkdir -p "$proj/.specs/003-tagging"
	printf '# Prep\nStatus: ready for spec · Questions: 6 of 6\n' >"$proj/.specs/003-tagging/PREP.md"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "prep-ready"' "a finished PREP.md with no spec.md is prep-ready"
	assert_contains "$OUT" '"command": "/flow:spec"' "prep-ready hands off to /flow:spec"
	rm -rf "$home" "$proj"
}

t_next_prep_interviewing() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	mkdir -p "$proj/.specs/003-tagging"
	printf '# Prep\nStatus: interviewing · Questions: 2 of 6\n' >"$proj/.specs/003-tagging/PREP.md"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "prep-interviewing"' "an unfinished PREP.md resumes the interview"
	assert_contains "$OUT" '2 of 6' "the interview's position is reported"
	rm -rf "$home" "$proj"
}

t_next_prep_with_a_spec_is_ignored() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	nx_feature "$proj" 003-tagging
	printf '# Prep\nStatus: interviewing · Questions: 2 of 6\n' >"$proj/.specs/003-tagging/PREP.md"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "drafting"' "once spec.md exists the prep no longer routes"
	rm -rf "$home" "$proj"
}

# ---------------------------------------------------------------------------
# invariants that hold across every row
# ---------------------------------------------------------------------------

t_next_identical_from_root_and_subdirectory() {
	local home proj base root sub
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	mkdir -p "$proj/src/lib/api"
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 a — files: a.py — verify: `true`'
	# --peek on both sides: --json now counts (F6), and the counter is
	# per-invocation state, not a cwd-dependent answer — leaving it in would
	# make the two reads differ for a reason that has nothing to do with cwd.
	nx_cli_in "$proj" "$home" next --peek --json
	root=$OUT
	nx_cli_in "$proj/src/lib/api" "$home" next --peek --json
	sub=$OUT
	assert_eq "$sub" "$root" "the router answers identically at the root and in src/lib/api"
	rm -rf "$home" "$proj"
}

t_next_progress_md_never_outranks_the_router() {
	# L5: a stale `## Now` bullet used to return before any flow state was read.
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 a — files: a.py — verify: `true`'
	printf '# Progress\n\n## Now\n- resume: `/wrap` — leftover from three weeks ago\n' >"$proj/PROGRESS.md"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "building"' "the router owns the answer"
	assert_not_contains "$OUT" 'PROGRESS.md' "PROGRESS.md is not consulted at all"
	assert_not_contains "$OUT" '/wrap' "a stale resume bullet cannot outrank the router"
	rm -rf "$home" "$proj"
}

# REWRITTEN (spec 004 F6, was t_next_json_never_moves_the_counter): the
# read-only door is --peek, not --json. `flow next --json` is exactly what the
# /flow:next skill runs every turn, so if --json did not count, row 1c could
# never fire for the loop it exists to bound. The behaviour the old test
# guarded — a passive observer can ask without tripping the loop stop — is
# unchanged and asserted below; only the flag that buys it moved.
t_next_peek_never_moves_the_counter() {
	local home proj base i
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 a — files: a.py — verify: `true`'
	i=0
	while [ "$i" -lt 8 ]; do
		nx_cli_in "$proj" "$home" next --peek >/dev/null 2>&1
		i=$((i + 1))
	done
	nx_cli_in "$proj" "$home" next --peek --json
	assert_contains "$OUT" '"consecutive_calls": 0' "--peek leaves the counter where it found it"
	nx_cli_in "$proj" "$home" next
	assert_contains "$OUT" "Next: /flow:next" "a hook or status line can ask with --peek without tripping the loop stop"
	rm -rf "$home" "$proj"
}

# The skill reads `flow next --json`; that read IS the turn, so it counts.
t_next_json_moves_the_counter_and_trips_row_1c() {
	local home proj base i
	home=$(tmp_dir)
	proj=$(tmp_repo)
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-09-08 by user" \
		'- [ ] T001 a — files: a.py — verify: `true`'
	i=0
	while [ "$i" -lt 4 ]; do
		nx_cli_in "$proj" "$home" next --json >/dev/null 2>&1
		i=$((i + 1))
	done
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "looping"' "five --json reads with no state change is row 1c"
	assert_contains "$OUT" '"consecutive_calls": 5' "and --json counted every one of them"
	assert_contains "$OUT" '/flow:next --force' "the loop stop names its own bypass"
	rm -rf "$home" "$proj"
}

# session-context.sh prints the Next: banner at session start; that banner must
# not be what drives the loop guard.
t_next_session_context_hook_asks_with_peek() {
	assert_contains "$(cat "$SCAN_DIR/../hooks/session-context.sh")" 'next --peek' \
		"the session-start banner reads the router with --peek"
}

t_next_plain_output_is_one_line_per_field() {
	local home proj n
	home=$(tmp_dir)
	proj=$(tmp_repo)
	nx_feature "$proj" 001-x
	nx_cli_in "$proj" "$home" next
	n=$(printf '%s\n' "$OUT" | grep -c '^\(Next\|Why\|Then\): ')
	assert_eq "$n" "3" "drafting prints exactly Next:, Why: and Then:"
	n=$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')
	assert_eq "$n" "3" "and nothing else — a forged fourth line would be obeyed"
	rm -rf "$home" "$proj"
}

t_next_help_exits_0() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	nx_cli_in "$proj" "$home" next --help
	assert_rc 0 "flow next --help exits 0"
	assert_contains "$OUT" "flow next" "the help names the command"
	assert_contains "$OUT" "PROGRESS.md is never consulted" "the help states the deleted precedence"
	rm -rf "$home" "$proj"
}

t_next_flow_off_marker_still_works() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	nx_cli_in "$proj" "$home" off "$proj"
	assert_rc 0 "flow off exits 0"
	assert_file_exists "$proj/.claude/flow.off" "flow off writes its marker"
	nx_cli_in "$proj" "$home" on "$proj"
	assert_file_missing "$proj/.claude/flow.off" "flow on removes it"
	rm -rf "$home" "$proj"
}

# ---------------------------------------------------------------------------
# the prep states must be reachable for the ACTIVE feature, not only when the
# whole repo is empty (K-C puts them between rows 2 and 4)
# ---------------------------------------------------------------------------

t_next_prep_is_reachable_in_a_repo_that_has_other_features() {
	# Field report: a repo with 28 spec folders, `flow use 013-...` on one that
	# holds only a PREP.md, and the router answered "013 is empty — no spec.md
	# and no TASKS.md". It was not empty; it held a finished interview. The
	# prep branch was gated on the WHOLE repo having no spec anywhere, so it
	# could never fire once a second feature existed.
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	nx_feature "$proj" 001-already-specced # another feature, with a spec.md
	mkdir -p "$proj/.specs/013-measure"
	printf '# Prep — measure it\nStatus: ready for spec · Questions: 6 of 6\n' \
		>"$proj/.specs/013-measure/PREP.md"
	printf '013-measure\n' >"$proj/.specs/.current"

	nx_cli_in "$proj" "$home" next --peek --json
	assert_contains "$OUT" '"state": "prep-ready"' "a prep-only active feature is prep-ready, not no-project"
	assert_contains "$OUT" '"command": "/flow:spec"' "and the answer is the spec door"
	assert_not_contains "$OUT" "is empty" "the router never calls a folder with a PREP.md empty"
	assert_contains "$OUT" '"slug": "013-measure"' "the prep state names the active feature"
	rm -rf "$home" "$proj"
}

t_next_prep_interviewing_resumes_the_active_feature() {
	# The worse half of the same bug: an unfinished interview got the WRONG
	# command (/flow:spec instead of /flow:prep), so discovery restarted.
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	nx_feature "$proj" 001-already-specced
	mkdir -p "$proj/.specs/013-measure"
	printf '# Prep\nStatus: interviewing · Questions: 2 of 6\n' \
		>"$proj/.specs/013-measure/PREP.md"
	printf '013-measure\n' >"$proj/.specs/.current"

	nx_cli_in "$proj" "$home" next --peek --json
	assert_contains "$OUT" '"state": "prep-interviewing"' "an unfinished interview resumes"
	assert_contains "$OUT" '"command": "/flow:prep"' "and it resumes with /flow:prep, not /flow:spec"
	assert_contains "$OUT" '2 of 6' "the interview position is reported"
	rm -rf "$home" "$proj"
}

t_next_a_prep_with_no_status_line_still_routes_to_spec() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	nx_feature "$proj" 001-already-specced
	mkdir -p "$proj/.specs/013-measure"
	printf '# Prep — measure it\n\nSome answers, no Status: line at all.\n' \
		>"$proj/.specs/013-measure/PREP.md"
	printf '013-measure\n' >"$proj/.specs/.current"

	nx_cli_in "$proj" "$home" next --peek --json
	assert_contains "$OUT" '"state": "prep-ready"' "a PREP.md with no Status: is still a prep, not an empty dir"
	rm -rf "$home" "$proj"
}

t_next_a_genuinely_empty_active_feature_still_says_so() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	nx_feature "$proj" 001-already-specced
	mkdir -p "$proj/.specs/013-measure" # nothing in it at all
	printf '013-measure\n' >"$proj/.specs/.current"

	nx_cli_in "$proj" "$home" next --peek --json
	assert_contains "$OUT" '"state": "no-project"' "a truly empty dir is still row 2"
	assert_contains "$OUT" "no PREP.md" "and the why says which files are missing"
	rm -rf "$home" "$proj"
}

# --- babysit triggers in skills/next/SKILL.md (text assertions) -------------
NX_SKILL_MD="${NX_SKILL_PATH:-$SCAN_DIR/../skills/next/SKILL.md}"

t_next_babysit_finish_trigger_is_foreground_and_before_finish_off() {
	local txt
	txt=$(cat "$NX_SKILL_MD")
	assert_contains "$txt" "run the \`flow-extras:babysit\` skill in \`drive\` mode before rule 9's \`flow finish off\`" "finish trigger names drive and the finish-off ordering"
	assert_contains "$txt" "--max-minutes 9" "foreground chunk size"
	assert_contains "$txt" "timeout 600000" "Bash timeout raised so a 9 minute chunk is not killed at 2 minutes" # portable-ok: asserts prose, not a command
	assert_contains "$txt" "finish-gate Stop hook re-prompt in a loop" "the reason for foreground polling"
	assert_contains "$txt" "re-run the gates on \`stale-pass\`" "gates re-run after a push"
}

t_next_babysit_skips_quietly_without_ci_gh_or_flow_extras() {
	local txt
	txt=$(cat "$NX_SKILL_MD")
	assert_contains "$txt" "\`gh\` works" "skip when gh fails"
	assert_contains "$txt" ".github/workflows/*.yml" "skip when the head has no workflows"
	assert_contains "$txt" "\`flow-extras:babysit\` skill is available" "skip when flow-extras is absent"
	assert_contains "$txt" "skip it without a word" "the skip is quiet"
}

t_next_babysit_attended_shipped_prints_one_line_and_never_readies() {
	local txt
	txt=$(cat "$NX_SKILL_MD")
	assert_contains "$txt" "one \`pr-watch --once\` and print its single line" "attended shipped row"
	assert_contains "$txt" "/flow-extras:babysit <pr>" "Next: names babysit"
	assert_contains "$txt" "only when that line's action is \`fix-ci\` or \`resolve-conflict\`" "Next: only on a fix action"
	assert_contains "$txt" "never runs \`gh pr ready\`" "no gh pr ready"
}

t_next_babysit_exception_is_in_the_babysit_skill() {
	local txt
	txt=$(cat "$SCAN_DIR/../../flow-extras/skills/babysit/SKILL.md")
	assert_contains "$txt" "called from \`/flow:next --finish\`" "foreground exception heading"
	assert_contains "$txt" "--max-minutes 9" "chunk size in babysit"
	assert_contains "$txt" "timeout 600000" "babysit foreground chunk raises the Bash timeout" # portable-ok: asserts prose, not a command
}

t_next_ship_left_out_comes_from_flow_digest_json() {
	local home proj txt body
	home=$(tmp_dir)
	proj=$(tmp_repo)
	nx_feature "$proj" 001-x
	printf '# Notes\n- Discovered: a.py:4 — swallowed error — defer\n- Discovered: b.py:9 — typo — defer → I-003\n' >"$proj/.specs/001-x/NOTES.md"
	nx_cli_in "$proj" "$home" digest --json
	assert_rc 0 "flow digest --json exits 0"
	assert_contains "$OUT" '"kind": "discovered"' "the unfiled defer is in the digest JSON"
	assert_contains "$OUT" "swallowed error" "with its NOTES.md text"
	assert_not_contains "$OUT" "typo" "a filed defer is left out"
	txt=$(cat "$NX_SKILL_MD")
	body=$(cat "$SCAN_DIR/../skills/shared/pr-body.md")
	assert_contains "$txt" 'run `flow digest --json` yourself' "Ship names the digest call"
	assert_contains "$txt" '`## Left out`' "Ship names the Left out section"
	assert_contains "$txt" "Before \`gh pr create\`" "the digest runs before the PR is written"
	assert_contains "$txt" "rule 9's \`flow finish off\` prints the digest only after the PR is written" "Finish rule 6 explains the ordering"
	assert_contains "$body" '`flow digest --json`' "pr-body.md names the digest call"
	assert_contains "$body" "## Left out" "pr-body.md has the section"
	rm -rf "$home" "$proj"
}

t_next_checkpoints_name_evidence_by_chk_id() {
	local txt
	txt=$(cat "$NX_SKILL_MD")
	assert_contains "$txt" 'each named `verify/<CHK-id>*`' "Checkpoints name the evidence prefix"
	assert_contains "$txt" "no evidence for CHK011" "and the refusal it avoids"
}

t_next_checkpoints_generate_verify_skill_once_without_stopping() {
	local txt
	txt=$(cat "$NX_SKILL_MD")
	assert_contains "$txt" '`verify-skill` `create` once' "create runs once"
	assert_contains "$txt" "draft, not run" "a human-only input or dead app is a draft"
	assert_contains "$txt" "It never stops the run" "and never stops the run"
}

t_next_drafting_declares_parity_baseline_at_base() {
	local txt tpl
	txt=$(cat "$NX_SKILL_MD")
	tpl=$(cat "$SCAN_DIR/../flow-templates/TASKS.md")
	assert_contains "$txt" '`**Behaviour-preserving**: yes`' "keyed on the declaration"
	assert_contains "$txt" 'runs it at Base, before any other task commits, into `verify/baseline.txt`' "T000 captures at Base"
	assert_contains "$txt" '`<cmd> | diff verify/baseline.txt -`' "the gate diffs against the baseline"
	assert_contains "$tpl" "Parity: <cmd>" "the template documents the header field"
}

t_next_no_self_scheduled_reinvocation() {
	local txt
	txt=$(cat "$NX_SKILL_MD")
	assert_contains "$txt" "Never schedule a wakeup, cron or loop that re-runs" \
		"next forbids self-scheduled re-invocation (a stray wakeup started wave 2 in a live eval)"
}

# ---------------------------------------------------------------------------
# Prose rules in skills/next/SKILL.md, pinned (F61, F104, F120, F121, F124, F125)
# ---------------------------------------------------------------------------

NX_SKILL="$SCAN_DIR/../skills/next/SKILL.md"

t_next_skill_assumption_tags_rule() {
	assert_contains "$(cat "$NX_SKILL")" "Assumption: [mechanical|taste|challenge]" "tagged Assumption format"
	assert_contains "$(cat "$NX_SKILL")" "keeps the user's direction" "challenge keeps the user's direction"
}

t_next_skill_removal_proven_by_old_entry_point() {
	assert_contains "$(cat "$NX_SKILL")" "old entry point" "removal criteria exercise the old entry point"
}

t_next_skill_hedge_is_not_approval_at_both_gates() {
	local n
	assert_contains "$(cat "$NX_SKILL")" "looks reasonable" "hedge rule names a hedge"
	n=$(grep -c 'Hedge rule' "$NX_SKILL")
	[ "$n" -ge 3 ] || _fail "hedge rule defined once and referenced at unapproved and unverified (found $n)" "check failed"
}

t_next_skill_never_reverts_human_edits() {
	local line
	line=$(grep -n '^- Never restore' "$NX_SKILL")
	assert_contains "$line" '`TASKS.md`, `PREP.md` or `NOTES.md`' "NEVER line names the plan files"
	assert_contains "$line" "flow lint" "NEVER line names the lint error path"
}

t_next_skill_casual_entry_without_specs_answers_normally() {
	local row never
	row=$(grep -n '^| `no-project`' "$NX_SKILL")
	never=$(grep -n 'NEVER\*\* end a turn' "$NX_SKILL")
	assert_contains "$row" "keep going" "no-project row has the casual carve-out"
	assert_contains "$never" "keep going" "NEVER Next: line has the casual carve-out"
}

# F121: flow finish on refuses when a tracked dirty file is in an open task.
nx_finish_repo() {
	local proj base
	proj=$(tmp_repo)
	printf 'v1\n' >"$proj/a.py"
	printf 'v1\n' >"$proj/other.py"
	git -C "$proj" add -A >/dev/null 2>&1
	git -C "$proj" commit -qm "files" >/dev/null 2>&1
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-01-01 by user" \
		'- [ ] T001 a — files: a.py — verify: `true`'
	printf '%s\n' "$proj"
}

t_next_finish_on_refuses_dirty_file_of_open_task() {
	local home proj
	home=$(tmp_dir)
	proj=$(nx_finish_repo)
	printf 'edited\n' >"$proj/a.py"
	nx_cli_in "$proj" "$home" finish on
	assert_rc 1 "finish on refuses"
	assert_contains "$ERR" "a.py" "names the overlapping file"
	assert_contains "$ERR" "fix: commit or stash these, then flow finish on" "prints the fix"
	[ ! -e "$proj/.specs/001-x/FINISH.md" ] || _fail "FINISH.md must not be written" "check failed"
	nx_cli_in "$proj" "$home" next --json
	assert_contains "$OUT" '"state": "building"' "dirty tree mid-wave still routes building"
	rm -rf "$home" "$proj"
}

t_next_finish_on_refuses_dirty_non_ascii_file() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	printf 'v1\n' >"$proj/þing.py"
	git -C "$proj" add -A >/dev/null 2>&1
	git -C "$proj" commit -qm "files" >/dev/null 2>&1
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_feature "$proj" 001-x
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-01-01 by user" \
		'- [ ] T001 a — files: þing.py — verify: `true`'
	printf 'edited\n' >"$proj/þing.py"
	nx_cli_in "$proj" "$home" finish on
	assert_rc 1 "finish on refuses a dirty non-ASCII path"
	assert_contains "$ERR" "þing.py" "names the non-ASCII file"
	[ ! -e "$proj/.specs/001-x/FINISH.md" ] || _fail "FINISH.md must not be written" "check failed"
	rm -rf "$home" "$proj"
}

t_next_finish_on_ignores_dirty_tracked_specs_file() {
	local home proj base
	home=$(tmp_dir)
	proj=$(tmp_repo)
	nx_feature "$proj" 001-x
	printf 'v1\n' >"$proj/.specs/001-x/spec.md"
	git -C "$proj" add -A -f >/dev/null 2>&1
	git -C "$proj" commit -qm "specs" >/dev/null 2>&1
	base=$(git -C "$proj" rev-parse --short HEAD)
	nx_tasks "$proj/.specs/001-x/TASKS.md" "$base" "Approved: 2026-01-01 by user" \
		'- [ ] T001 a — files: .specs/001-x/spec.md — verify: `true`'
	printf 'edited\n' >"$proj/.specs/001-x/spec.md"
	nx_cli_in "$proj" "$home" finish on
	assert_rc 0 "finish on ignores .specs/ paths"
	rm -rf "$home" "$proj"
}

t_next_finish_on_arms_when_dirty_file_is_in_no_task() {
	local home proj
	home=$(tmp_dir)
	proj=$(nx_finish_repo)
	printf 'edited\n' >"$proj/other.py"
	printf 'note\n' >>"$proj/.specs/001-x/spec.md"
	nx_cli_in "$proj" "$home" finish on
	assert_rc 0 "finish on arms"
	[ -e "$proj/.specs/001-x/FINISH.md" ] || _fail "FINISH.md written" "check failed"
	rm -rf "$home" "$proj"
}

# --- Z3 (F59, F60, F72, F76, F81, F84): the gating step and the saved workflows agree ----
# The digest reads "- Minor: T### <finding>" lines into kind "minor" (F60).
t_next_z3_digest_parses_minor_lines() {
	local js out
	js="$SCAN_DIR/../bin/lib/digest.js"
	out=$(node -e '
const d = require(process.argv[1])
const items = d.collect("# Notes\n- Minor: T003 rename x (a.js:4)\n- Ruling: parked bugA\n- Minor: T004 stray blank line (b.js:9) — evidence: lint\n")
process.stdout.write(items.map(function (i) { return i.kind + "@" + i.line + "=" + i.text + "|" + i.evidence }).join(";"))
console.log("")
process.stdout.write(JSON.stringify(d.render(items)))
' "$js")
	assert_contains "$out" "minor@2=T003 rename x (a.js:4)|null" "z3: a Minor line is collected as kind minor with its NOTES.md line"
	assert_contains "$out" "minor@4=T004 stray blank line (b.js:9)|lint" "z3: a Minor line keeps an evidence field"
	assert_contains "$out" "ruling@3" "z3: rulings are still collected beside minors"
	assert_not_contains "$out" "Minor" "z3: minors stay out of the printed Attention text"
}

t_next_z3_digest_minor_sorts_last_and_json_keeps_it() {
	local js out
	js="$SCAN_DIR/../bin/lib/digest.js"
	out=$(node -e '
const d = require(process.argv[1])
const items = d.collect("- Minor: T001 nit\n- Assumption: [taste] a\n- Ruling: r\n- Discovered: x.js:1 — bug — defer\n")
process.stdout.write(items.map(function (i) { return i.kind }).join(","))
' "$js")
	assert_eq "$out" "discovered,assumption,ruling,minor" "z3: minors sort after rulings"
}

t_next_z3_skill_gating_text() {
	local s
	s=$(cat "$SCAN_DIR/../skills/next/SKILL.md")
	assert_contains "$s" "review not run: nested" "z3: SKILL.md gating names the nested stop"
	assert_contains "$s" "no PASS" "z3: SKILL.md gating forbids a PASS file when the review did not run"
	assert_contains "$s" "incomplete" "z3: SKILL.md gating acts on incomplete:true"
	assert_contains "$s" "incompleteLenses" "z3: SKILL.md gating re-runs only the incomplete lenses"
	assert_contains "$s" "repoRoot" "z3: SKILL.md passes repoRoot to the workflows"
	assert_contains "$s" "started:false" "z3: SKILL.md tells the caller what started:false means"
	assert_contains "$s" "- Minor: T###" "z3: SKILL.md has the caller write Minor lines"
	assert_contains "$s" "predates change — defer" "z3: SKILL.md has the caller write predates as Discovered lines"
	assert_contains "$s" "wave breaker" "z3: SKILL.md names the wave breaker stop"
	assert_not_contains "$s" "degraded: self-review" "z3: no degraded self-review path"
}

t_next_ignores_review_and_verify_dirs() {
	local home proj
	home=$(tmp_dir)
	proj=$(tmp_repo)
	nx_feature "$proj" 001-x
	nx_cli_in "$proj" "$home" next --json
	mkdir -p "$proj/.specs/001-x/review" "$proj/.specs/001-x/verify" "$proj/.specs/archive/2026-01-01-001-y/verify"
	touch "$proj/.specs/001-x/review/a" "$proj/.specs/001-x/verify/a" "$proj/.specs/archive/2026-01-01-001-y/verify/a" "$proj/.specs/001-x/spec.md"
	OUT=$(git -C "$proj" check-ignore .specs/001-x/review/a .specs/001-x/verify/a .specs/archive/2026-01-01-001-y/verify/a .specs/001-x/spec.md | tr '\n' ' ')
	assert_eq "$OUT" ".specs/001-x/review/a .specs/001-x/verify/a .specs/archive/2026-01-01-001-y/verify/a " "flow next git-ignores every review/ and verify/ under .specs, nothing else"
	nx_cli_in "$proj" "$home" next --json
	assert_eq "$(grep -c . "$proj/.specs/.gitignore")" "3" "the ignore lines are written once"
	assert_contains "$(cat "$proj/.specs/.gitignore")" ".next-call-count" "the call counter is git-ignored"
	assert_eq "$(git -C "$proj" check-ignore .specs/.current | wc -l | tr -d ' ')" "0" ".current stays tracked-able"
	rm -rf "$home" "$proj"
}
