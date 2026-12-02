#!/usr/bin/env bash
# test_report_evidence_prose.sh — the worker report must carry RED output and the
# project's full check output, and the orchestrator must reject one that lacks them.
# Sourced by run.sh; SCAN_DIR is already set. Tests prefixed t_report_evidence_.

REPORT_EXEC="$SCAN_DIR/../skills/next/execution-prompt.md"
REPORT_NEXT="$SCAN_DIR/../skills/next/SKILL.md"

t_report_evidence_worker_slots() {
	local content
	content=$(cat "$REPORT_EXEC" 2>/dev/null)
	assert_contains "$content" 'RED output:' \
		"execution-prompt report has a RED output slot"
	assert_contains "$content" 'Full check:' \
		"execution-prompt report has a full-check slot"
	assert_contains "$content" 'not a lighter variant' \
		"execution-prompt names the full check, not a lighter one, and what to run instead"
}

t_report_evidence_brief_carries_the_slots() {
	# the worker is handed only the task-brief output, so the slots must be in it
	local d out
	d=$(tmp_dir)
	out="$d/b.md"
	bash "$SCAN_DIR/task-brief" "$SCAN_DIR/tests/fixtures/tasks-good.md" T001 --out "$out" >/dev/null
	OUT=$(cat "$out")
	assert_contains "$OUT" '"RED output:"' "the brief the worker receives names the RED output slot"
	assert_contains "$OUT" '"Full check:"' "the brief the worker receives names the Full check slot"
	assert_contains "$OUT" 'n/a: <reason>' "the brief gives a no-RED escape"
	rm -rf "$d"
}

t_report_evidence_orchestrator_rejects() {
	local content
	content=$(cat "$REPORT_NEXT" 2>/dev/null)
	assert_contains "$content" 'without a `RED output:` or a `Full check:`' \
		"next/SKILL.md rejects a report missing RED output or full-check output"
}
