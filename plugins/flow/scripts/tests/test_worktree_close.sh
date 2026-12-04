#!/usr/bin/env bash
# test_worktree_close.sh — `flow worktree-close`: close a merged linked worktree
# without --force, tolerating flow bookkeeping files. Sourced by run.sh.

WTC_FLOW="$SCAN_DIR/../bin/flow"

# wtc_setup — sets WTC_MAIN, WTC_WT (branch "feat" in a linked worktree); origin is bare.
wtc_setup() {
	local d; d=$(tmp_dir)
	git init -q --bare -b main "$d/origin.git"
	git clone -q "$d/origin.git" "$d/main" 2>/dev/null
	(cd "$d/main" && git config user.email t@t && git config user.name t &&
		echo a >a && git add a && git commit -qm init && git push -q origin main &&
		git remote set-head origin main >/dev/null 2>&1 &&
		git worktree add -q -b feat "$d/wt" &&
		cd "$d/wt" && echo b >b && git add b && git commit -qm feat)
	WTC_MAIN=$(cd "$d/main" && pwd -P)
	WTC_WT=$(cd "$d/wt" && pwd -P)
}

# wtc_run <args...> — runs flow worktree-close with gh hidden from PATH.
wtc_run() {
	local bin; bin=$(tmp_dir)
	ln -s "$(command -v node)" "$bin/node"
	ln -s "$(command -v git)" "$bin/git"
	run_cmd env PATH="${WTC_EXTRA:+$WTC_EXTRA:}$bin:/usr/bin:/bin" node "$WTC_FLOW" worktree-close "$@"
}

wtc_merge_squash() {
	(cd "$WTC_MAIN" && git merge -q --squash feat && git commit -qm squash && git push -q origin main)
}

t_wtc_squash_merged_closes() {
	wtc_setup; wtc_merge_squash
	wtc_run "$WTC_WT"
	assert_rc 0 "squash-merged closes"
	assert_contains "$OUT" "cd $WTC_MAIN" "prints cd line"
	assert_file_missing "$WTC_WT" "worktree removed"
	assert_eq "$(git -C "$WTC_MAIN" branch --list feat)" "" "branch deleted"
}

t_wtc_regular_merge_closes() {
	wtc_setup
	(cd "$WTC_MAIN" && git merge -q feat && git push -q origin main)
	wtc_run "$WTC_WT"
	assert_rc 0 "regular merge closes"
	assert_file_missing "$WTC_WT" "worktree removed"
}

t_wtc_unmerged_refuses() {
	wtc_setup
	wtc_run "$WTC_WT"
	assert_rc 1 "unmerged refuses"
	assert_contains "$ERR" "unmerged" "says unmerged"
	assert_file_exists "$WTC_WT" "worktree kept"
}

t_wtc_real_dirty_refuses() {
	wtc_setup; wtc_merge_squash
	echo x >"$WTC_WT/real.txt"
	wtc_run "$WTC_WT"
	assert_rc 1 "dirty refuses"
	assert_contains "$ERR" "real.txt" "lists the dirty file"
	assert_file_exists "$WTC_WT" "worktree kept"
}

t_wtc_bookkeeping_dirty_closes() {
	wtc_setup; wtc_merge_squash
	mkdir -p "$WTC_WT/.specs/001-x/review" "$WTC_WT/.specs/001-x/verify" "$WTC_WT/.serena"
	echo 1 >"$WTC_WT/.specs/.next-call-count"
	echo 001-x >"$WTC_WT/.specs/.current"
	echo r >"$WTC_WT/.specs/001-x/review/r.md"
	echo v >"$WTC_WT/.specs/001-x/verify/v.md"
	echo s >"$WTC_WT/.serena/memo"
	wtc_run "$WTC_WT"
	assert_rc 0 "bookkeeping-only dirt closes"
	assert_file_missing "$WTC_WT" "worktree removed"
	assert_eq "$(git -C "$WTC_MAIN" branch --list feat)" "" "branch deleted"
}

t_wtc_non_worktree_refuses() {
	local r; r=$(tmp_repo)
	wtc_run "$r"
	assert_rc 1 "main checkout refuses"
	assert_contains "$ERR" "linked worktree" "says why"
}

t_wtc_dry_run_changes_nothing() {
	wtc_setup; wtc_merge_squash
	mkdir -p "$WTC_WT/.specs"; echo 1 >"$WTC_WT/.specs/.next-call-count"
	wtc_run "$WTC_WT" --dry-run
	assert_rc 0 "dry-run ok"
	assert_file_exists "$WTC_WT/.specs/.next-call-count" "bookkeeping kept"
	assert_contains "$(git -C "$WTC_MAIN" branch --list feat)" "feat" "branch kept"
}

t_wtc_multi_commit_squash_closes() {
	wtc_setup
	(cd "$WTC_WT" && echo c >c && git add c && git commit -qm feat2)
	wtc_merge_squash
	wtc_run "$WTC_WT"
	assert_rc 0 "multi-commit squash closes"
	assert_contains "$OUT" "(content)" "content proof"
	assert_eq "$(git -C "$WTC_MAIN" branch --list feat)" "" "branch deleted"
}

t_wtc_stale_local_main_closes() {
	wtc_setup
	local o; o=$(git -C "$WTC_MAIN" remote get-url origin)
	local c; c=$(tmp_dir)
	git clone -q "$o" "$c/o" 2>/dev/null
	(cd "$c/o" && git config user.email t@t && git config user.name t &&
		git fetch -q "$WTC_WT" feat && git merge -q FETCH_HEAD && git push -q origin main)
	wtc_run "$WTC_WT"
	assert_rc 0 "stale local main closes"
	assert_file_missing "$WTC_WT" "worktree removed"
	assert_eq "$(git -C "$WTC_MAIN" branch --list feat)" "" "branch deleted"
}

t_wtc_gh_wrong_oid_refuses() {
	wtc_setup
	local g; g=$(tmp_dir)
	cat >"$g/gh" <<'GH'
#!/bin/sh
case "$*" in *" -q "*) echo MERGED ;; *) echo '{"state":"MERGED","headRefOid":"0000000000000000000000000000000000000000"}' ;; esac
GH
	chmod +x "$g/gh"
	WTC_EXTRA=$g wtc_run "$WTC_WT"
	assert_rc 1 "gh MERGED with other oid refuses"
	assert_file_exists "$WTC_WT" "worktree kept"
}

t_wtc_spaced_path_dirty_listed_plain() {
	wtc_setup; wtc_merge_squash
	echo x >"$WTC_WT/my file.txt"
	wtc_run "$WTC_WT"
	assert_rc 1 "dirty spaced path refuses"
	assert_contains "$ERR" "?? my file.txt" "unquoted path"
}
