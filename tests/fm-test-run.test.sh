#!/usr/bin/env bash
# Contract tests for bin/fm-test-run.sh - the single owner of behavior suite
# selection, CI lane composition, proven-isolated --jobs, timing markers,
# JSON artifacts, coverage guard, and aggregate exit status.
#
# These tests intentionally exercise the runner with fixtures, --list, and
# focused scheduler checks, not the complete Firstmate suite.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

RUNNER="$ROOT/bin/fm-test-run.sh"
SUPERVISOR="$ROOT/bin/fm-test-supervisor.py"
# The runner sources this deadline-budget lib at startup, so every fixture that
# copies the runner into a scratch repo must copy the lib beside it, exactly as
# it must copy the supervisor (bin/fm-ci-deadlines.sh).
DEADLINES_LIB="$ROOT/bin/fm-ci-deadlines.sh"

assert_present "$SUPERVISOR" "bin/fm-test-supervisor.py is missing"
[ -x "$SUPERVISOR" ] || fail "bin/fm-test-supervisor.py must be executable"
assert_present "$RUNNER" "bin/fm-test-run.sh is missing"
[ -x "$RUNNER" ] || fail "bin/fm-test-run.sh must be executable"
assert_present "$DEADLINES_LIB" "bin/fm-ci-deadlines.sh is missing"

test_list_all_exact_suite_coverage() {
  local listed expected missing extra f
  listed=$("$RUNNER" --list --all | LC_ALL=C sort)
  expected=$(
    for f in "$ROOT"/tests/*.test.sh; do
      [ -f "$f" ] || continue
      printf 'tests/%s\n' "$(basename "$f")"
    done | LC_ALL=C sort
  )
  [ -n "$listed" ] || fail "--list --all printed nothing"
  missing=$(comm -23 <(printf '%s\n' "$expected") <(printf '%s\n' "$listed") || true)
  extra=$(comm -13 <(printf '%s\n' "$expected") <(printf '%s\n' "$listed") || true)
  [ -z "$missing" ] || fail "--list --all missing scripts: $missing"
  [ -z "$extra" ] || fail "--list --all unexpected scripts: $extra"
  # No duplicates.
  [ "$(printf '%s\n' "$listed" | uniq | wc -l | tr -d ' ')" = \
    "$(printf '%s\n' "$listed" | wc -l | tr -d ' ')" ] \
    || fail "--list --all must not duplicate scripts"
  pass "exact suite coverage: --all lists every tests/*.test.sh once"
}

test_family_selection() {
  local listed line
  listed=$("$RUNNER" --list --family pure-contract-unit)
  [ -n "$listed" ] || fail "--family pure-contract-unit selected nothing"
  printf '%s\n' "$listed" | grep -Fq 'tests/fm-test-run.test.sh' \
    || fail "pure-contract-unit must include fm-test-run.test.sh"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$line" in
      tests/*.test.sh) ;;
      *) fail "family selection produced non-test path: $line" ;;
    esac
  done <<<"$listed"
  # Family mode must not equal the complete suite for a narrow family.
  local all_count fam_count
  all_count=$("$RUNNER" --list --all | wc -l | tr -d ' ')
  fam_count=$(printf '%s\n' "$listed" | wc -l | tr -d ' ')
  [ "$fam_count" -lt "$all_count" ] \
    || fail "pure-contract-unit must be a proper subset of --all"
  pass "family selection returns a proper subset of the suite"
}

test_single_script_selection() {
  local listed
  listed=$("$RUNNER" --list tests/fm-lint.test.sh)
  [ "$listed" = "tests/fm-lint.test.sh" ] \
    || fail "single-script list expected tests/fm-lint.test.sh, got: $listed"
  pass "single-script selection lists exactly that path"
}

test_changed_file_selection_is_conservative() {
  local listed all_count fam_count listed_count
  # A path-mapped pure unit should not expand to --all.
  listed=$("$RUNNER" --list --family pure-contract-unit)
  all_count=$("$RUNNER" --list --all | wc -l | tr -d ' ')
  fam_count=$(printf '%s\n' "$listed" | wc -l | tr -d ' ')
  [ "$fam_count" -lt "$all_count" ] || fail "changed-informed pure family still full suite"
  # Directly exercise --changed: empty or partial selection is ok; must not
  # exceed the suite and must never silently become --all by accident.
  listed=$("$RUNNER" --list --changed --base HEAD 2>/dev/null || true)
  if [ -n "$listed" ]; then
    listed_count=$(printf '%s\n' "$listed" | wc -l | tr -d ' ')
    [ "$listed_count" -le "$all_count" ] || fail "changed selection larger than suite"
  fi
  # A single test path selects only that script (same contract as a
  # tests/*.test.sh change entry in the map).
  listed=$("$RUNNER" --list tests/fm-brief.test.sh)
  [ "$listed" = "tests/fm-brief.test.sh" ] \
    || fail "test-file-only change contract should select one script"
  pass "changed-file selection stays conservative (never silent full suite)"
}

init_changed_fixture_repo() {
  local repo=$1 script
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  cp "$SUPERVISOR" "$repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"
  cp "$ROOT/tests/fm-test-ci-timings.tsv" "$repo/tests/"
  chmod +x "$repo/bin/fm-test-run.sh" "$repo/bin/fm-test-supervisor.py"
  for script in \
    fm-brief.test.sh \
    fm-ask-user-authority.test.sh \
    fm-documentation-audiences.test.sh \
    fm-test-isolation-proof.test.sh \
    fm-test-run.test.sh \
    fm-test-fixtures.test.sh \
    fm-cd-pretool-check.test.sh \
    fm-daemon.test.sh \
    fm-harness-adapter-instructions-live-e2e.test.sh \
    fm-harness-adapter-references.test.sh \
    fm-backend-herdr-smoke.test.sh \
    fm-secondmate-safety.test.sh \
    fm-session-start.test.sh \
    fm-afk-pi-herdr-return-e2e.test.sh \
    fm-backend.test.sh \
    fm-pr-merge.test.sh \
    fm-rtk-fs-events.test.sh \
    fm-rtk-exec-trace.test.sh \
    fm-procevent-quota.test.sh \
    fm-quota-choose.test.sh \
    fm-pi-watch-extension.test.sh \
    fm-pi-windows-shell-invocation.test.sh \
    fm-afk-return.test.sh \
    fm-bearings-snapshot.test.sh \
    fm-backend-cmux.test.sh \
    fm-backend-zellij.test.sh \
    fm-control-herdr-smoke.test.sh \
    fm-backend-orca.test.sh; do
    printf '#!/usr/bin/env bash\n# tests/lib.sh\n' >"$repo/tests/$script"
    chmod +x "$repo/tests/$script"
  done
  : >"$repo/tests/lib.sh"
  mkdir -p "$repo/tests/helpers"
  : >"$repo/tests/helpers/fs-event-monitor.py"
  : >"$repo/tests/fm-backend-herdr-eventwait.test.py"
  : >"$repo/bin/fm-supervisor-target-lib.sh"
  : >"$repo/bin/fm-control-lib.sh"
  : >"$repo/bin/fm-timeout-lib.sh"
  : >"$repo/bin/fm-procevent-quota.sh"
  : >"$repo/bin/fm-quota-axi-lib.sh"
  : >"$repo/bin/fm-quota-choose.sh"
  : >"$repo/bin/unmapped-source.sh"
  # A shared top-level test fixture read by two suites in different families,
  # beside a tests/ file nothing reads at all.
  : >"$repo/tests/shared-probe-fixture.sh"
  : >"$repo/tests/unread-thing.sh"
  printf '# shared-probe-fixture.sh\n' >>"$repo/tests/fm-pr-merge.test.sh"
  printf '# shared-probe-fixture.sh\n' >>"$repo/tests/fm-secondmate-safety.test.sh"
  # A nested fixture whose consuming suite names only the fixture directory,
  # the shape the tests/fixtures/<dir>/ arm is keyed for.
  mkdir -p "$repo/tests/fixtures/demo"
  : >"$repo/tests/fixtures/demo/demo-fixture.sh"
  printf '# tests/fixtures/demo\n' >>"$repo/tests/fm-backend-orca.test.sh"
  # A shared helper with no curated family of its own, named by exactly ONE
  # script of the expensive real-Herdr family and consumed by one curated
  # watcher script. This is the shape that made a one-line helper change select
  # every real-Herdr E2E.
  : >"$repo/bin/shared-probe-lib.sh"
  printf '# shared-probe-lib.sh\n' >>"$repo/tests/fm-backend-herdr-smoke.test.sh"
  # shellcheck disable=SC2016  # literal fixture text: the reference must reach
  # the file verbatim so the changed-file scan can find it, not expand here.
  printf '. "$ROOT/bin/shared-probe-lib.sh"\n' >"$repo/bin/fm-watch-probe.sh"
  printf '# .claude/settings.json\n# .pi/extensions/fm-primary-turnend-guard.ts\n' \
    >>"$repo/tests/fm-cd-pretool-check.test.sh"
  printf '# .pi/extensions/fm-primary-pi-watch.ts\n' >>"$repo/tests/fm-pi-watch-extension.test.sh"
  mkdir -p \
    "$repo/.agents/skills/example" \
    "$repo/.agents/skills/harness-adapters/references/common" \
    "$repo/.claude" "$repo/.pi/extensions" "$repo/docs" "$repo/src"
  : >"$repo/.agents/skills/example/SKILL.md"
  : >"$repo/.agents/skills/harness-adapters/SKILL.md"
  : >"$repo/.agents/skills/harness-adapters/references/common/dispatch.md"
  : >"$repo/.claude/settings.json"
  : >"$repo/.pi/extensions/fm-primary-pi-watch.ts"
  : >"$repo/.pi/extensions/fm-primary-turnend-guard.ts"
  mkdir -p "$repo/.pi/extensions/lib"
  : >"$repo/.pi/extensions/lib/fm-operational-input.ts"
  : >"$repo/docs/fm-test-isolation-proof.md"
  : >"$repo/CONTRIBUTING.md"
  : >"$repo/src/unmapped.ts"
  git -C "$repo" init -q
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm baseline
}

test_changed_dependency_selection_and_unmapped_failure() {
  local tmp repo listed rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-changed.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"

  printf '\n' >>"$repo/tests/lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-pr-merge.test.sh" "shared helper selects pr-forge dependents"
  assert_contains "$listed" "tests/fm-secondmate-safety.test.sh" "shared helper selects secondmate dependents"
  assert_contains "$listed" "tests/fm-bearings-snapshot.test.sh" "shared helper selects snapshot dependents"
  git -C "$repo" add tests/lib.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm helper-change

  printf '\n' >>"$repo/tests/fm-backend-herdr-eventwait.test.py"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-backend-herdr-smoke.test.sh" "eventwait test selects Herdr coverage"
  assert_contains "$listed" "tests/fm-backend.test.sh" "eventwait test selects backend coverage"
  git -C "$repo" add tests/fm-backend-herdr-eventwait.test.py
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm eventwait-change

  printf '\n' >>"$repo/tests/helpers/fs-event-monitor.py"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-rtk-fs-events.test.sh" "event monitor selects filesystem-event coverage"
  assert_contains "$listed" "tests/fm-rtk-exec-trace.test.sh" "event monitor selects execution-trace coverage"
  git -C "$repo" add tests/helpers/fs-event-monitor.py
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm event-monitor-change

  printf '\n' >>"$repo/bin/fm-supervisor-target-lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-daemon.test.sh" "supervisor target selects daemon coverage"
  assert_contains "$listed" "tests/fm-afk-return.test.sh" "supervisor target selects afk coverage"
  git -C "$repo" add bin/fm-supervisor-target-lib.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm supervisor-change

  printf '\n' >>"$repo/.agents/skills/example/SKILL.md"
  printf '\n' >>"$repo/.claude/settings.json"
  printf '\n' >>"$repo/.pi/extensions/fm-primary-pi-watch.ts"
  printf '\n' >>"$repo/.pi/extensions/fm-primary-turnend-guard.ts"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-ask-user-authority.test.sh" "skill source selects pure contract coverage"
  assert_contains "$listed" "tests/fm-cd-pretool-check.test.sh" "Claude and Pi source selects hook coverage"
  assert_contains "$listed" "tests/fm-pi-watch-extension.test.sh" "Pi source selects watcher coverage"
  git -C "$repo" add .agents .claude .pi
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm non-bin-source-change

  printf '\n' >>"$repo/src/unmapped.ts"
  set +e
  (cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD) >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "unmapped changed source must fail with exit 2, got $rc"
  grep -Fq 'no changed-test mapping for source path: src/unmapped.ts' "$tmp/err" \
    || fail "unmapped changed source failure is not actionable: $(cat "$tmp/err")"
  rm -rf "$tmp"
  pass "changed selection covers dependents and fails closed for unmapped source"
}

test_empty_selection_emits_summary() {
  local tmp repo out json
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-empty.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  printf 'documentation only\n' >"$repo/README.md"
  out=$(cd "$repo" && bin/fm-test-run.sh --changed --base HEAD --json "$tmp/artifacts/timing.json" 2>"$tmp/err") \
    || fail "empty valid changed selection must pass"
  assert_contains "$out" "FM_TEST_CONTAINMENT mode=developer-non-enforcing enforcement=none" "empty selection containment label"
  assert_contains "$out" "FM_TEST_SUMMARY total=0 failed=0 skipped_gate=0" "empty selection summary"
  assert_contains "$out" "FM_TEST_BUDGET_SUMMARY checked=0 exceeded=0 missing=0 mode=warn" "empty selection budget summary"
  json="$tmp/artifacts/timing.json"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["schema_version"] == 2
assert doc["run"]["complete"] is True
assert doc["summary"]["total"] == 0
assert doc["summary"]["failed"] == 0
assert doc["scripts"] == []
assert doc["planned"] == []
assert doc["families"] == []
' "$json" || { rm -rf "$tmp"; fail "empty selection JSON summary is wrong"; }
  rm -rf "$tmp"
  pass "empty changed selection emits deterministic text and JSON summaries"
}

test_timing_markers_and_json() {
  local tmp fixture out json begin_n end_n summary
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-timing.XXXXXX")
  fixture="$tmp/ok.test.sh"
  out="$tmp/out.txt"
  json="$tmp/timing.json"
  cat >"$fixture" <<'SH'
#!/usr/bin/env bash
echo "ok - fixture"
exit 0
SH
  chmod +x "$fixture"
  "$RUNNER" --json "$json" "$fixture" >"$out" 2>"$tmp/err.txt" \
    || { rm -rf "$tmp"; fail "runner should pass on a green fixture"; }
  begin_n=$(grep -c '^FM_TEST_BEGIN ' "$out" || true)
  end_n=$(grep -c '^FM_TEST_END ' "$out" || true)
  [ "$begin_n" -eq 1 ] || fail "expected one FM_TEST_BEGIN, got $begin_n"
  [ "$end_n" -eq 1 ] || fail "expected one FM_TEST_END, got $end_n"
  grep -Eq '^FM_TEST_BEGIN .+ family=unclassified expected_gate_skip=none$' "$out" \
    || fail "BEGIN line missing family/expected_gate_skip: $(grep '^FM_TEST_BEGIN' "$out")"
  grep -Eq '^FM_TEST_END .+ exit=0 duration_ms=[0-9]+ gate_skip=false$' "$out" \
    || fail "END line missing exit/duration/gate_skip: $(grep '^FM_TEST_END' "$out")"
  summary=$(grep '^FM_TEST_SUMMARY ' "$out" || true)
  assert_contains "$summary" "total=1" "summary total"
  assert_contains "$summary" "failed=0" "summary failed"
  assert_contains "$summary" "skipped_gate=0" "summary skipped_gate"
  grep -q '^FM_TEST_SLOWEST rank=1 ' "$out" \
    || fail "expected FM_TEST_SLOWEST rank=1"
  [ -f "$json" ] || fail "JSON timing artifact was not written"
  python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$json" \
    || fail "JSON timing artifact is not valid JSON"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
assert "scripts" in doc and len(doc["scripts"]) == 1, doc
assert doc["scripts"][0]["exit"] == 0
assert doc["scripts"][0]["gate_skip"] is False
assert doc["summary"]["total"] == 1
assert doc["summary"]["failed"] == 0
assert "duration_ms" in doc["scripts"][0]
assert "family" in doc["scripts"][0]
' "$json" || { rm -rf "$tmp"; fail "JSON timing artifact missing required fields"; }
  rm -rf "$tmp"
  pass "timing markers and JSON artifact are valid"
}

test_aggregate_exit_behavior() {
  local tmp pass_f fail_f rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-agg.XXXXXX")
  pass_f="$tmp/pass.test.sh"
  fail_f="$tmp/fail.test.sh"
  cat >"$pass_f" <<'SH'
#!/usr/bin/env bash
echo "ok - pass"
exit 0
SH
  cat >"$fail_f" <<'SH'
#!/usr/bin/env bash
echo "not ok - fail"
exit 1
SH
  chmod +x "$pass_f" "$fail_f"
  set +e
  "$RUNNER" "$pass_f" "$fail_f" >"$tmp/out.txt" 2>"$tmp/err.txt"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate exit must be non-zero when any script fails"
  grep -q 'FM_TEST_SUMMARY total=2 failed=1' "$tmp/out.txt" \
    || fail "summary should report total=2 failed=1: $(grep FM_TEST_SUMMARY "$tmp/out.txt")"
  # All-green stays 0.
  set +e
  "$RUNNER" "$pass_f" >"$tmp/out2.txt" 2>"$tmp/err2.txt"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || { rm -rf "$tmp"; fail "aggregate exit must be 0 when every script passes"; }
  rm -rf "$tmp"
  pass "aggregate exit reflects any script failure"
}

test_gate_skip_accounting() {
  local tmp skip_f out json
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-skip.XXXXXX")
  skip_f="$tmp/skip.test.sh"
  out="$tmp/out.txt"
  json="$tmp/timing.json"
  cat >"$skip_f" <<'SH'
#!/usr/bin/env bash
echo "skip: herdr not found"
exit 0
SH
  chmod +x "$skip_f"
  "$RUNNER" --json "$json" "$skip_f" >"$out" 2>"$tmp/err.txt" \
    || fail "gate-skip fixture must exit 0 from the runner"
  grep -Eq '^FM_TEST_END .+ exit=0 duration_ms=[0-9]+ gate_skip=true$' "$out" \
    || fail "END must mark gate_skip=true: $(grep '^FM_TEST_END' "$out")"
  grep -q 'FM_TEST_SUMMARY total=1 failed=0 skipped_gate=1' "$out" \
    || fail "summary must count skipped_gate=1: $(grep FM_TEST_SUMMARY "$out")"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["scripts"][0]["gate_skip"] is True
assert doc["summary"]["skipped_gate"] == 1
assert doc["summary"]["failed"] == 0
' "$json" || { rm -rf "$tmp"; fail "JSON gate_skip accounting is wrong"; }
  rm -rf "$tmp"
  pass "gate-skip accounting is honest and non-failing"
}

test_fail_on_gate_skip_token() {
  local tmp skip_f out rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-fail-skip.XXXXXX")
  skip_f="$tmp/skip.test.sh"
  out="$tmp/out.txt"
  cat >"$skip_f" <<'SH'
#!/usr/bin/env bash
echo "skip: herdr not found"
python3 - <<'PY'
print("x" * 40000)
PY
exit 0
SH
  chmod +x "$skip_f"
  set +e
  "$RUNNER" --fail-on-gate-skip 'herdr not found' "$skip_f" >"$out" 2>"$tmp/err.txt"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "fail-on-gate-skip must make herdr-not-found a hard failure"
  grep -q 'FM_TEST_SUMMARY total=1 failed=1' "$out" \
    || fail "summary must report failed=1 under fail-on-gate-skip: $(grep FM_TEST_SUMMARY "$out")"
  grep -q 'required gate skip token' "$tmp/err.txt" \
    || fail "runner must log the required gate skip token"
  rm -rf "$tmp"
  pass "fail-on-gate-skip converts herdr-not-found into a hard failure"
}

test_exclude_family() {
  local listed
  listed=$("$RUNNER" --list --all --exclude-family real-herdr-gated)
  printf '%s\n' "$listed" | grep -Fq 'tests/fm-backend-herdr-smoke.test.sh' \
    && fail "exclude-family real-herdr-gated left a real-herdr script"
  printf '%s\n' "$listed" | grep -Fq 'tests/fm-lint.test.sh' \
    || fail "exclude-family must retain pure-contract-unit scripts"
  # Explicit family mode still works; exclude of a different family is a no-op.
  listed=$("$RUNNER" --list --family real-herdr-gated)
  printf '%s\n' "$listed" | grep -Fq 'tests/fm-backend-herdr-smoke.test.sh' \
    || fail "family real-herdr-gated must list smoke test"
  pass "exclude-family drops the named primary family after selection"
}

test_portable_shard_union_and_coverage_guard() {
  local s1 s2 proven serial herdr all_count union_count overlap out first tmp rc
  s1=$("$RUNNER" --list --lane portable-parallel-1)
  s2=$("$RUNNER" --list --lane portable-parallel-2)
  proven=$("$RUNNER" --list --proven-isolated)
  serial=$("$RUNNER" --list --lane portable-serial)
  herdr=$("$RUNNER" --list --family real-herdr-gated)
  [ -n "$s1" ] && [ -n "$s2" ] || fail "portable parallel shards must be non-empty"
  # Shards disjoint.
  overlap=$(comm -12 <(printf '%s\n' "$s1" | LC_ALL=C sort) <(printf '%s\n' "$s2" | LC_ALL=C sort) || true)
  [ -z "$overlap" ] || fail "portable parallel shards overlap: $overlap"
  # Union of shards equals proven-isolated.
  [ "$(printf '%s\n' "$s1" "$s2" | LC_ALL=C sort -u)" = \
    "$(printf '%s\n' "$proven" | LC_ALL=C sort -u)" ] \
    || fail "shard union must equal proven-isolated set"
  # No herdr in portable lanes.
  printf '%s\n' "$s1" "$s2" "$serial" | grep -Fq 'tests/fm-backend-herdr-smoke.test.sh' \
    && fail "portable lanes must not include real-herdr-gated smoke"
  printf '%s\n' "$s1" "$s2" "$serial" | grep -Fq 'tests/fm-backend-herdr-focus-flash-e2e.test.sh' \
    && fail "portable lanes must not include the real-Herdr focus-flash regression"
  printf '%s\n' "$herdr" | grep -Fq 'tests/fm-backend-herdr-smoke.test.sh' \
    || fail "herdr family must include smoke"
  printf '%s\n' "$herdr" | grep -Fq 'tests/fm-backend-herdr-focus-flash-e2e.test.sh' \
    || fail "herdr family must own the real-Herdr focus-flash regression"
  out=$("$RUNNER" --check-coverage)
  assert_contains "$out" "FM_TEST_COVERAGE ok" "coverage guard success marker"

  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-coverage.XXXXXX")
  mkdir -p "$tmp/repo/bin" "$tmp/repo/tests"
  cp "$RUNNER" "$tmp/repo/bin/fm-test-run.sh"
  cp "$SUPERVISOR" "$tmp/repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$tmp/repo/bin/fm-ci-deadlines.sh"
  chmod +x "$tmp/repo/bin/fm-test-supervisor.py"
  cp "$ROOT"/tests/*.test.sh "$ROOT/tests/fm-test-ci-timings.tsv" "$tmp/repo/tests/"
  cat >"$tmp/repo/tests/fm-new-required.test.sh" <<'SH'
#!/usr/bin/env bash
exit 0
SH
  chmod +x "$tmp/repo/bin/fm-test-run.sh" "$tmp/repo/tests/fm-new-required.test.sh"
  set +e
  "$tmp/repo/bin/fm-test-run.sh" --check-coverage >"$tmp/missing.out" 2>"$tmp/missing.err"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "coverage guard accepted a required script without a duration baseline"
  grep -q '^tests/fm-new-required.test.sh$' "$tmp/missing.err" \
    || fail "coverage guard did not identify the required script missing its duration baseline"
  rm -rf "$tmp"

  all_count=$("$RUNNER" --list --all | wc -l | tr -d ' ')
  union_count=$(printf '%s\n' "$s1" "$s2" "$serial" "$herdr" | LC_ALL=C sort -u | wc -l | tr -d ' ')
  [ "$union_count" = "$all_count" ] \
    || fail "union of lanes ($union_count) must equal --all ($all_count)"
  # No duplicates across the four partitions.
  [ "$(printf '%s\n' "$s1" "$s2" "$serial" "$herdr" | LC_ALL=C sort | uniq -d | wc -l | tr -d ' ')" = "0" ] \
    || fail "lanes must not duplicate scripts"
  # LPT order: first script of shard 1 is the longest proven script.
  first=$(printf '%s\n' "$s1" | head -n 1)
  [ "$first" = "$("$RUNNER" --list-scheduled --proven-isolated | head -n 1)" ] \
    || fail "shard 1 must start with the longest proven script, got $first"
  pass "portable shard union, disjointness, and coverage guard hold"
}

test_portable_serial_shards_partition_the_serial_lane() {
  local lanes count serial shard listed union dups shard_lane total cap
  lanes=$("$RUNNER" --list-lanes)
  count=$(printf '%s\n' "$lanes" | grep -c '^portable-serial-[0-9]*of[0-9]*$')
  [ "$count" -ge 2 ] || fail "expected at least two portable serial shard lanes, got $count"
  printf '%s\n' "$lanes" | grep -q "^portable-serial-1of${count}\$" \
    || fail "shard lane names must carry the shard count ${count}: $lanes"

  serial=$("$RUNNER" --list --lane portable-serial | LC_ALL=C sort)
  union=""
  shard=1
  while [ "$shard" -le "$count" ]; do
    shard_lane="portable-serial-${shard}of${count}"
    listed=$("$RUNNER" --list --lane "$shard_lane")
    [ -n "$listed" ] || fail "$shard_lane selected no tests"
    union=$(printf '%s\n%s' "$union" "$listed")
    shard=$((shard + 1))
  done
  union=$(printf '%s\n' "$union" | grep -v '^$' || true)

  dups=$(printf '%s\n' "$union" | LC_ALL=C sort | uniq -d || true)
  [ -z "$dups" ] || fail "portable serial shards run the same script twice: $dups"
  [ "$(printf '%s\n' "$union" | LC_ALL=C sort)" = "$serial" ] \
    || fail "portable serial shards must exactly cover the portable serial lane"

  # Every shard carries a real share of the lane. A single measured-heavy test
  # may correctly occupy a shard by itself; still cap each shard by script count
  # so no runner receives nearly all of the lane.
  total=$(printf '%s\n' "$serial" | wc -l | tr -d ' ')
  cap=$((total * 6 / 10))
  shard=1
  while [ "$shard" -le "$count" ]; do
    listed=$("$RUNNER" --list --lane "portable-serial-${shard}of${count}" | wc -l | tr -d ' ')
    [ "$listed" -le "$cap" ] \
      || fail "portable-serial-${shard}of${count} holds $listed of $total scripts"
    shard=$((shard + 1))
  done

  # Assignment is deterministic across invocations.
  [ "$("$RUNNER" --list --lane "portable-serial-1of${count}")" = \
    "$("$RUNNER" --list --lane "portable-serial-1of${count}")" ] \
    || fail "portable serial shard membership must be deterministic"
  pass "portable serial shards are a deterministic disjoint cover of the serial lane"
}

test_portable_serial_shard_lane_refusals() {
  local tmp count rc other
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-shard-lane.XXXXXX")
  count=$("$RUNNER" --list-lanes | grep -c '^portable-serial-[0-9]*of[0-9]*$')
  other=$((count + 1))

  # A lane built for a different shard count must refuse rather than run a
  # partial suite: this is what keeps a CI matrix from silently dropping tests.
  set +e
  "$RUNNER" --list --lane "portable-serial-1of${other}" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "mismatched shard count must refuse (exit 2), got $rc"
  [ ! -s "$tmp/out" ] || fail "mismatched shard count must not list tests"
  grep -Fq "configured for $count" "$tmp/err" \
    || fail "mismatch refusal must name the configured count: $(cat "$tmp/err")"

  set +e
  "$RUNNER" --list --lane "portable-serial-$((count + 1))of${count}" >"$tmp/out2" 2>"$tmp/err2"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "out-of-range shard index must refuse (exit 2), got $rc"
  grep -Fq "outside 1..$count" "$tmp/err2" \
    || fail "range refusal message missing: $(cat "$tmp/err2")"

  set +e
  "$RUNNER" --list --lane portable-serial-1 >"$tmp/out3" 2>"$tmp/err3"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "shard lane without a count must refuse (exit 2), got $rc"
  rm -rf "$tmp"
  pass "portable serial shard lanes refuse mismatched, out-of-range, and countless names"
}

test_real_herdr_shards_partition_the_family() {
  local lanes count family shard shard_lane listed union dups out
  lanes=$("$RUNNER" --list-lanes)
  count=$(printf '%s\n' "$lanes" | grep -c '^real-herdr-gated-[0-9]*of[0-9]*$')
  [ "$count" -ge 2 ] || fail "expected at least two real-Herdr shard lanes, got $count"
  printf '%s\n' "$lanes" | grep -q "^real-herdr-gated-1of${count}\$" \
    || fail "real-Herdr shard lane names must carry the shard count ${count}: $lanes"

  family=$("$RUNNER" --list --family real-herdr-gated | LC_ALL=C sort)
  union=""
  shard=1
  while [ "$shard" -le "$count" ]; do
    shard_lane="real-herdr-gated-${shard}of${count}"
    listed=$("$RUNNER" --list --lane "$shard_lane")
    [ -n "$listed" ] || fail "$shard_lane selected no tests"
    union=$(printf '%s\n%s' "$union" "$listed")
    shard=$((shard + 1))
  done
  union=$(printf '%s\n' "$union" | grep -v '^$' || true)

  # Exactly once: disjoint shards whose union is the whole required family.
  dups=$(printf '%s\n' "$union" | LC_ALL=C sort | uniq -d || true)
  [ -z "$dups" ] || fail "real-Herdr shards run the same script twice: $dups"
  [ "$(printf '%s\n' "$union" | LC_ALL=C sort)" = "$family" ] \
    || fail "real-Herdr shards must exactly cover the real-herdr-gated family"

  # Assignment is deterministic across invocations.
  [ "$("$RUNNER" --list --lane "real-herdr-gated-1of${count}")" = \
    "$("$RUNNER" --list --lane "real-herdr-gated-1of${count}")" ] \
    || fail "real-Herdr shard membership must be deterministic"

  # The whole-family lane stays available for local operators.
  [ "$("$RUNNER" --list --lane real-herdr-gated | LC_ALL=C sort)" = "$family" ] \
    || fail "the real-herdr-gated lane must still select the whole family"

  # The coverage guard proves the shard partition alongside the serial one.
  out=$("$RUNNER" --check-coverage)
  printf '%s\n' "$out" | grep -q "herdr_shards=${count}" \
    || fail "coverage guard must report the real-Herdr shard count: $out"
  pass "real-Herdr shards are a deterministic disjoint cover of the required family"
}

test_real_herdr_shard_lane_refusals() {
  local tmp count rc other
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-herdr-lane.XXXXXX")
  count=$("$RUNNER" --list-lanes | grep -c '^real-herdr-gated-[0-9]*of[0-9]*$')
  other=$((count + 1))

  # A lane built for a different shard count must refuse rather than run a
  # partial family: this keeps a CI matrix from silently dropping coverage.
  set +e
  "$RUNNER" --list --lane "real-herdr-gated-1of${other}" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "mismatched real-Herdr shard count must refuse (exit 2), got $rc"
  [ ! -s "$tmp/out" ] || fail "mismatched real-Herdr shard count must not list tests"
  grep -Fq "configured for $count" "$tmp/err" \
    || fail "mismatch refusal must name the configured count: $(cat "$tmp/err")"

  set +e
  "$RUNNER" --list --lane "real-herdr-gated-$((count + 1))of${count}" >"$tmp/out2" 2>"$tmp/err2"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "out-of-range real-Herdr shard index must refuse (exit 2), got $rc"
  grep -Fq "outside 1..$count" "$tmp/err2" \
    || fail "range refusal message missing: $(cat "$tmp/err2")"

  set +e
  "$RUNNER" --list --lane real-herdr-gated-1 >"$tmp/out3" 2>"$tmp/err3"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "real-Herdr shard lane without a count must refuse (exit 2), got $rc"
  rm -rf "$tmp"
  pass "real-Herdr shard lanes refuse mismatched, out-of-range, and countless names"
}

test_real_herdr_lane_shares_only_runner_runtime() {
  local tmp repo shared evidence runner
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-herdr-runtime.XXXXXX")
  repo="$tmp/repo"; shared="$tmp/runner-home"; evidence="$tmp/evidence"
  mkdir -p "$repo/bin" "$repo/tests" "$shared/.config/herdr" "$evidence"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$SUPERVISOR" "$repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"
  runner="$repo/bin/fm-test-run.sh"
  chmod +x "$runner" "$repo/bin/fm-test-supervisor.py"
  printf 'job-owned-runtime\n' > "$shared/.config/herdr/session-marker"
  cat > "$repo/tests/fm-backend-herdr-presentation-e2e.test.sh" <<'SH'
#!/usr/bin/env bash
set -eu
[ "$(cat "$HOME/.config/herdr/session-marker")" = job-owned-runtime ]
[ ! -e "$HOME/runner-private-file" ]
printf '%s\n' "$HOME" > "$FM_TEST_ENV_EVIDENCE"
SH
  chmod +x "$repo/tests/fm-backend-herdr-presentation-e2e.test.sh"
  printf 'private\n' > "$shared/runner-private-file"
  HOME="$shared" FM_TEST_ENV_EVIDENCE="$evidence/home" \
    "$runner" --lane real-herdr-gated-1of2 --json "$tmp/artifact.json" \
    >"$tmp/out" 2>"$tmp/err" \
    || { cat "$tmp/out" "$tmp/err"; rm -rf "$tmp"; fail "real-Herdr runtime sharing fixture failed"; }
  [ -s "$evidence/home" ] || fail "real-Herdr child did not publish its observed HOME"
  [ "$(cat "$evidence/home")" != "$shared" ] \
    || fail "real-Herdr lane exposed the runner's whole HOME instead of only its runtime"
  python3 - "$tmp/artifact.json" <<'PY' || fail "real-Herdr runtime fixture did not pass"
import json, sys
row = json.load(open(sys.argv[1]))["scripts"][0]
assert row["terminal"]["result"] == "passed", row["terminal"]
PY
  rm -rf "$tmp"
  pass "real-Herdr lane reaches the job server without exposing the runner HOME"
}

test_jobs_requires_proven_isolated() {
  local tmp rc shard_lane
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-jobs.XXXXXX")
  set +e
  "$RUNNER" --jobs 2 --lane portable-serial >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--jobs with portable-serial must refuse (exit 2), got $rc"
  grep -Fq 'portable serial lanes stay serial' "$tmp/err" \
    || fail "--jobs refusal message missing: $(cat "$tmp/err")"
  set +e
  "$RUNNER" --jobs 2 tests/fm-afk-inject-e2e.test.sh >"$tmp/out2" 2>"$tmp/err2"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--jobs on a family with no recorded proof must refuse, got $rc"
  # Sharding across runners never relaxes the serial rule inside one shard.
  shard_lane=$("$RUNNER" --list-lanes | grep -m1 '^portable-serial-[0-9]*of[0-9]*$')
  set +e
  "$RUNNER" --jobs 2 --lane "$shard_lane" >"$tmp/out3" 2>"$tmp/err3"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--jobs with a portable serial shard must refuse, got $rc"
  grep -Fq 'portable serial lanes stay serial' "$tmp/err3" \
    || fail "shard --jobs refusal message missing: $(cat "$tmp/err3")"
  rm -rf "$tmp"
  pass "--jobs refuses non-proven / stateful selections"
}

test_jobs_parallel_scheduler_and_failure_propagation() {
  local tmp repo runner evidence fake_bin a b c d rc begin_n end_n
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-jobs-sched.XXXXXX")
  repo="$tmp/repo"
  runner="$repo/bin/fm-test-run.sh"
  evidence="$tmp/evidence"
  fake_bin="$tmp/fake-bin"
  a=tests/fm-brief.test.sh
  b=tests/fm-composer-lib.test.sh
  c=tests/fm-lint.test.sh
  d=tests/fm-supervision-instructions.test.sh
  mkdir -p "$repo/bin" "$repo/tests" "$evidence" "$fake_bin"
  cp "$RUNNER" "$runner"
  cp "$SUPERVISOR" "$repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"
  chmod +x "$repo/bin/fm-test-supervisor.py"
  cat >"$fake_bin/stat" <<'SH'
#!/usr/bin/env bash
if [ "$1" = "-c" ] && [ "$2" = "%a" ]; then
  printf '700\n'
  exit 0
fi
if [ "$1" = "-f" ] && [ "$2" = "%Lp" ]; then
  printf '  File: "%s"\n    ID: fake Namelen: 255 Type: ext2/ext3\n700\n' "$3"
  exit 0
fi
exit 1
SH
  # The slow fixture blocks on the replacement fixture's own signal rather than
  # a wall-clock sleep, so a loaded machine cannot let it finish first and turn
  # a correct scheduler into a failure. The bounded deadline is only there so a
  # scheduler that really does wait for the oldest worker still reports instead
  # of hanging.
  cat >"$repo/$a" <<'SH'
#!/usr/bin/env bash
if [ -n "${FM_TEST_ENV_SCHED_WAIT:-}" ]; then
  waited=0
  while [ ! -e "$FM_TEST_ENV_SCHED_EVIDENCE/replacement-started" ] && [ "$waited" -lt 600 ]; do
    sleep 0.05
    waited=$((waited + 1))
  done
fi
touch "$FM_TEST_ENV_SCHED_EVIDENCE/slow-done"
echo "ok - slow fixture"
SH
  cat >"$repo/$b" <<'SH'
#!/usr/bin/env bash
echo "ok - fast fixture"
SH
  cat >"$repo/$c" <<'SH'
#!/usr/bin/env bash
# Read the evidence before releasing the slow fixture, so the release can never
# race ahead of the check it is being used to make.
if [ -e "$FM_TEST_ENV_SCHED_EVIDENCE/slow-done" ]; then
  touch "$FM_TEST_ENV_SCHED_EVIDENCE/replacement-started"
  echo "not ok - scheduler waited for oldest worker"
  exit 1
fi
touch "$FM_TEST_ENV_SCHED_EVIDENCE/replacement-started"
echo "ok - replacement fixture started before slow fixture finished"
SH
  chmod +x "$runner" "$repo/$a" "$repo/$b" "$repo/$c" "$fake_bin/stat"
  set +e
  PATH="$fake_bin:$PATH" FM_TEST_ENV_SCHED_EVIDENCE="$evidence" FM_TEST_ENV_SCHED_WAIT=1 \
    "$runner" --jobs 2 --json "$tmp/timing.json" \
    "$a" "$b" "$c" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || { cat "$tmp/out" "$tmp/err"; rm -rf "$tmp"; fail "jobs=2 must refill the first completed slot"; }
  begin_n=$(grep -c '^FM_TEST_BEGIN ' "$tmp/out" || true)
  end_n=$(grep -c '^FM_TEST_END ' "$tmp/out" || true)
  [ "$begin_n" -eq 3 ] || fail "expected 3 BEGIN markers, got $begin_n"
  [ "$end_n" -eq 3 ] || fail "expected 3 END markers, got $end_n"
  grep -q 'FM_TEST_SUMMARY total=3 failed=0' "$tmp/out" \
    || fail "summary missing for jobs run: $(grep FM_TEST_SUMMARY "$tmp/out")"
  python3 -c '
import json,sys
doc=json.load(open(sys.argv[1]))
assert doc["summary"]["total"]==3
assert doc["summary"]["failed"]==0
assert "jobs=2" in doc["selection"]
' "$tmp/timing.json" || { rm -rf "$tmp"; fail "jobs JSON artifact wrong"; }

  # Non-proven path is refused before any worker starts (no race masking).
  cat >"$tmp/fail.test.sh" <<'SH'
#!/usr/bin/env bash
echo "not ok - deliberate fail"
exit 1
SH
  chmod +x "$tmp/fail.test.sh"
  set +e
  "$runner" --jobs 2 "$a" "$tmp/fail.test.sh" >"$tmp/out3" 2>"$tmp/err3"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "jobs with non-proven fail fixture must refuse before run, got $rc"

  # Parallel failure propagation stays inside the private runner fixture.
  cat >"$repo/$b" <<'SH'
#!/usr/bin/env bash
echo "not ok - deliberate proven-set fail"
exit 1
SH
  chmod +x "$repo/$b"
  set +e
  FM_TEST_ENV_SCHED_EVIDENCE="$evidence" "$runner" --jobs 2 "$a" "$b" >"$tmp/out4" 2>"$tmp/err4"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || { rm -rf "$tmp"; fail "jobs aggregate must be non-zero when a proven worker fails"; }
  grep -q 'FM_TEST_SUMMARY total=2 failed=1' "$tmp/out4" \
    || { rm -rf "$tmp"; fail "jobs failure summary wrong: $(grep FM_TEST_SUMMARY "$tmp/out4")"; }

  cat >"$repo/$d" <<'SH'
#!/usr/bin/env bash
echo "skip: herdr not found" >&2
exit 0
SH
  chmod +x "$repo/$d"
  set +e
  "$runner" --jobs 2 --fail-on-gate-skip 'herdr not found' "$d" >"$tmp/out5" 2>"$tmp/err5"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || { rm -rf "$tmp"; fail "parallel stderr gate skip must hard-fail"; }
  grep -q 'FM_TEST_SUMMARY total=1 failed=1' "$tmp/out5" \
    || { rm -rf "$tmp"; fail "parallel stderr hard-fail summary wrong: $(grep FM_TEST_SUMMARY "$tmp/out5")"; }

  "$runner" --jobs 2 "$d" >"$tmp/out6" 2>"$tmp/err6" \
    || { rm -rf "$tmp"; fail "ordinary parallel stderr gate skip must remain successful"; }
  grep -Eq '^FM_TEST_END .+ exit=0 duration_ms=[0-9]+ gate_skip=true$' "$tmp/out6" \
    || { rm -rf "$tmp"; fail "parallel stderr gate skip was not recorded"; }
  grep -q 'FM_TEST_SUMMARY total=1 failed=0 skipped_gate=1' "$tmp/out6" \
    || { rm -rf "$tmp"; fail "parallel stderr skip summary wrong: $(grep FM_TEST_SUMMARY "$tmp/out6")"; }

  rm -rf "$tmp"
  pass "jobs scheduler runs proven scripts; failure propagates; non-proven refused"
}

test_default_changed_and_portable_selection() {
  local tmp repo explicit implicit portable all herdr
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-defaults.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  printf '\n' >> "$repo/tests/fm-brief.test.sh"
  explicit=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  implicit=$(cd "$repo" && bin/fm-test-run.sh --list --base HEAD)
  [ "$implicit" = "$explicit" ] || fail "no-mode default diverged from conservative --changed selection"
  [ "$implicit" = tests/fm-brief.test.sh ] || fail "default changed selection was not focused: $implicit"

  portable=$($RUNNER --list --portable | LC_ALL=C sort)
  all=$($RUNNER --list --all | LC_ALL=C sort)
  herdr=$($RUNNER --list --family real-herdr-gated | LC_ALL=C sort)
  [ -n "$portable" ] && [ -n "$herdr" ] || fail "portable or Herdr selection was empty"
  [ "$(comm -12 <(printf '%s\n' "$portable") <(printf '%s\n' "$herdr"))" = "" ] \
    || fail "routine portable selection included real-Herdr integration"
  [ "$(printf '%s\n%s\n' "$portable" "$herdr" | LC_ALL=C sort -u)" = "$all" ] \
    || fail "portable plus required Herdr path must equal complete --all selection"
  rm -rf "$tmp"
  pass "defaults favor changed selection and portable complete excludes required Herdr ownership"
}

make_mixed_runner_fixture() { # <repo> <evidence>
  local repo=$1 evidence=$2 script
  mkdir -p "$repo/bin" "$repo/tests" "$evidence"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$SUPERVISOR" "$repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"
  chmod +x "$repo/bin/fm-test-supervisor.py"
  chmod +x "$repo/bin/fm-test-run.sh"
  for script in fm-brief.test.sh fm-composer-lib.test.sh; do
    cat > "$repo/tests/$script" <<'SH'
#!/usr/bin/env bash
name=$(basename "$0" .test.sh)
touch "$FM_TEST_ENV_MIXED_EVIDENCE/$name.started"
other=fm-brief
[ "$name" = fm-brief ] && other=fm-composer-lib
n=0
while [ ! -e "$FM_TEST_ENV_MIXED_EVIDENCE/$other.started" ] && [ "$n" -lt 200 ]; do
  sleep 0.01
  n=$((n + 1))
done
[ -e "$FM_TEST_ENV_MIXED_EVIDENCE/$other.started" ] || exit 9
printf '%s\n' "$name" >> "$FM_TEST_ENV_MIXED_EVIDENCE/counts"
touch "$FM_TEST_ENV_MIXED_EVIDENCE/$name.done"
echo "ok - $name"
SH
  done
  cat > "$repo/tests/fm-daemon.test.sh" <<'SH'
#!/usr/bin/env bash
[ -e "$FM_TEST_ENV_MIXED_EVIDENCE/fm-brief.done" ] || exit 8
[ -e "$FM_TEST_ENV_MIXED_EVIDENCE/fm-composer-lib.done" ] || exit 8
printf '%s\n' fm-daemon >> "$FM_TEST_ENV_MIXED_EVIDENCE/counts"
if [ "${FM_TEST_ENV_MIXED_SERIAL_FAIL:-0}" = 1 ]; then
  echo "not ok - serial failure"
  exit 1
fi
if [ "${FM_TEST_ENV_MIXED_SERIAL_SKIP:-0}" = 1 ]; then
  echo "skip: optional mixed fixture"
  exit 0
fi
echo "ok - serial"
SH
  cat > "$repo/tests/fm-backend-herdr-smoke.test.sh" <<'SH'
#!/usr/bin/env bash
touch "$FM_TEST_ENV_MIXED_EVIDENCE/herdr-ran"
exit 0
SH
  chmod +x "$repo"/tests/*.test.sh
}

test_mixed_complete_scheduler_exact_once_and_failures() {
  local tmp repo evidence runner rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-mixed.XXXXXX")
  repo="$tmp/repo"
  evidence="$tmp/evidence"
  make_mixed_runner_fixture "$repo" "$evidence"
  runner="$repo/bin/fm-test-run.sh"

  FM_TEST_ENV_MIXED_EVIDENCE="$evidence" "$runner" --portable > "$tmp/out" 2> "$tmp/err" \
    || { cat "$tmp/out" "$tmp/err"; rm -rf "$tmp"; fail "mixed portable fixture failed"; }
  [ ! -e "$evidence/herdr-ran" ] || fail "portable mixed scheduler ran real-Herdr family"
  [ "$(LC_ALL=C sort "$evidence/counts")" = "$(printf 'fm-brief\nfm-composer-lib\nfm-daemon')" ] \
    || fail "mixed scheduler did not run every portable script exactly once: $(cat "$evidence/counts")"
  grep -q 'FM_TEST_SUMMARY total=3 failed=0 skipped_gate=0' "$tmp/out" \
    || fail "mixed success summary was wrong: $(grep FM_TEST_SUMMARY "$tmp/out")"

  rm -rf "$evidence"; mkdir -p "$evidence"
  set +e
  FM_TEST_ENV_MIXED_EVIDENCE="$evidence" FM_TEST_ENV_MIXED_SERIAL_FAIL=1 "$runner" --portable > "$tmp/fail.out" 2> "$tmp/fail.err"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "mixed serial functional failure did not propagate"
  grep -q 'FM_TEST_SUMMARY total=3 failed=1' "$tmp/fail.out" \
    || fail "mixed failure summary was wrong: $(grep FM_TEST_SUMMARY "$tmp/fail.out")"

  rm -rf "$evidence"; mkdir -p "$evidence"
  FM_TEST_ENV_MIXED_EVIDENCE="$evidence" FM_TEST_ENV_MIXED_SERIAL_SKIP=1 "$runner" --portable > "$tmp/skip.out" 2> "$tmp/skip.err" \
    || fail "ordinary mixed gate skip should remain successful"
  grep -q 'FM_TEST_SUMMARY total=3 failed=0 skipped_gate=1' "$tmp/skip.out" \
    || fail "mixed gate-skip accounting was wrong: $(grep FM_TEST_SUMMARY "$tmp/skip.out")"
  rm -rf "$tmp"
  pass "mixed complete scheduling is parallel/serial exact-once with failure and gate-skip propagation"
}

make_executor_manifest() { # <manifest> <artifact> <root> <budget-ms:path>...
  local manifest=$1 artifact=$2 root=$3
  shift 3
  python3 - "$manifest" "$artifact" "$root" "$SUPERVISOR" "$@" <<'PY'
import json, os, pathlib, sys, time
manifest, artifact, root, _supervisor, *specs = sys.argv[1:]
scripts = []
for spec in specs:
    budget, path = spec.split(":", 1)
    scripts.append({
        "path": path, "family": "fixture", "expected_gate_skip": "none",
        "duration_baseline_ms": max(1, int(budget) // 2),
        "duration_budget_ms": int(budget), "phase": "serial",
    })
now = int(time.time())
doc = {
    "manifest_version": 2, "artifact": artifact, "root": root,
    "run_id": f"fixture-{os.getpid()}-{time.time_ns()}", "selection": "fixture",
    "jobs": 1, "containment": "developer-non-enforcing",
    "duration_budget_mode": "warn", "fail_on_gate_skip": "",
    "environment": dict(os.environ), "bash": "/bin/bash", "scripts": scripts,
    "deadlines": {
        "t0_epoch": now, "ordinary_epoch": now + 40,
        "terminal_epoch": now + 50, "cleanup_epoch": now + 55,
        "ceiling_epoch": now + 60,
    },
}
pathlib.Path(manifest).write_text(json.dumps(doc), encoding="utf-8")
PY
}

remove_privileged_fixture_tree() { # <path>
  local path=$1
  if rm -rf "$path" 2>/dev/null; then
    return 0
  fi
  sudo -n rm -rf "$path"
}

wait_for_started_artifact() { # <artifact>
  local artifact=$1 n=0
  while [ "$n" -lt 500 ]; do
    if python3 - "$artifact" <<'PY' >/dev/null 2>&1
import json, sys
rows = json.load(open(sys.argv[1])).get("scripts", [])
assert rows and any(event.get("name") == "started" for event in rows[0].get("events", []))
PY
    then
      return 0
    fi
    sleep 0.01
    n=$((n + 1))
  done
  return 1
}

test_timeout_then_remaining_exact_once() {
  local tmp manifest artifact rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-executor-timeout.XXXXXX")
  cat >"$tmp/hang.sh" <<'SH'
#!/usr/bin/env bash
printf 'hang\n' >>"$FM_TEST_ENV_EXEC_EVIDENCE"
trap '' TERM
while :; do sleep 1; done
SH
  cat >"$tmp/after.sh" <<'SH'
#!/usr/bin/env bash
printf 'after\n' >>"$FM_TEST_ENV_EXEC_EVIDENCE"
SH
  chmod +x "$tmp"/*.sh
  manifest="$tmp/manifest.json"; artifact="$tmp/artifact.json"
  FM_TEST_ENV_EXEC_EVIDENCE="$tmp/counts" make_executor_manifest "$manifest" "$artifact" "$tmp" \
    "1200:$tmp/hang.sh" "3000:$tmp/after.sh"
  python3 - "$manifest" <<'PY'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
doc = json.loads(path.read_text())
doc["duration_budget_mode"] = "enforce"
path.write_text(json.dumps(doc))
PY
  set +e
  FM_TEST_ENV_EXEC_EVIDENCE="$tmp/counts" python3 "$SUPERVISOR" execute --manifest "$manifest" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "timeout fixture unexpectedly passed"
  python3 - "$artifact" "$tmp/counts" <<'PY' || fail "timeout evidence or exact-once coverage is wrong"
import json, pathlib, sys
artifact = json.load(open(sys.argv[1]))
assert [row["terminal"]["result"] for row in artifact["scripts"]] == ["timeout", "passed"]
assert all(row.get("attempt_count") == 1 for row in artifact["scripts"])
assert artifact["scripts"][0]["duration_budget_exceeded"] is True, artifact["scripts"][0]
assert artifact["summary"]["duration_budget_exceeded"] == 1, artifact["summary"]
assert artifact["summary"]["failed"] == 1, artifact["summary"]
assert artifact["summary"]["failed"] <= artifact["summary"]["total"]
assert pathlib.Path(sys.argv[2]).read_text().splitlines() == ["hang", "after"]
PY
  rm -rf "$tmp"
  pass "timeout is terminal red and remaining coverage executes exactly once"
}

test_warn_budget_overrun_completes() {
  local tmp manifest artifact
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-executor-budget-warn.XXXXXX")
  cat >"$tmp/slow.sh" <<'SH'
#!/usr/bin/env bash
sleep 0.2
echo "ok - warn budget overrun"
SH
  chmod +x "$tmp/slow.sh"
  manifest="$tmp/manifest.json"; artifact="$tmp/artifact.json"
  make_executor_manifest "$manifest" "$artifact" "$tmp" "50:$tmp/slow.sh"
  python3 "$SUPERVISOR" execute --manifest "$manifest" >"$tmp/out" 2>"$tmp/err" \
    || { cat "$tmp/out" "$tmp/err"; rm -rf "$tmp"; fail "warn-mode budget overrun was killed"; }
  python3 - "$artifact" <<'PY' || fail "warn-mode budget evidence is wrong"
import json, sys
doc = json.load(open(sys.argv[1]))
row = doc["scripts"][0]
assert row["terminal"]["result"] == "passed", row["terminal"]
assert row["duration_budget_exceeded"] is True, row
assert row["duration_ms"] >= 50, row["duration_ms"]
assert doc["run"]["result"] == "passed", doc["run"]
PY
  rm -rf "$tmp"
  pass "warn-mode budget overruns complete and remain warnings"
}

test_interruption_and_atomic_evidence() {
  local tmp artifact pid rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-executor-interrupt.XXXXXX")
  chmod 0711 "$tmp"
  cat >"$tmp/hang.sh" <<'SH'
#!/usr/bin/env bash
trap '' TERM
while :; do sleep 1; done
SH
  chmod 0755 "$tmp/hang.sh"
  artifact="$tmp/artifact.json"
  "$RUNNER" --json "$artifact" "$tmp/hang.sh" >"$tmp/out" 2>"$tmp/err" &
  pid=$!
  wait_for_started_artifact "$artifact" \
    || { kill -KILL "$pid" 2>/dev/null || true; fail "interruption fixture never published started evidence"; }
  # The executor's durable started transition is the public proof that launch
  # and credential verification succeeded. Interrupt at that boundary rather
  # than adding a second filesystem handshake after the child is released;
  # that handshake made this timing test depend on platform scheduling.
  python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$artifact" \
    || { kill -KILL "$pid" 2>/dev/null || true; fail "started artifact is invalid JSON"; }
  kill -TERM "$pid" 2>/dev/null \
    || { wait "$pid" 2>/dev/null || true; fail "runner exited before catchable interruption"; }
  set +e
  wait "$pid"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "catchable interruption exited successfully"
  python3 - "$artifact" <<'PY' || fail "catchable interruption evidence is not terminal and truthful"
import json, sys
artifact = json.load(open(sys.argv[1]))
row = artifact["scripts"][0]
assert row["terminal"]["result"] == "interrupted", row["terminal"]
assert artifact["run"]["complete"] is False, artifact["run"]
# Schema v2 forbids durable result:active state. Assert that owned semantic
# contract rather than rejecting an unrelated string value that happens to
# contain the word "active" (for example a platform-specific path).
def values(value):
    if isinstance(value, dict):
        for key, child in value.items():
            if key == "result":
                yield child
            yield from values(child)
    elif isinstance(value, list):
        for child in value:
            yield from values(child)
assert "active" not in set(values(artifact)), set(values(artifact))
assert row.get("diagnostic_log"), row
PY
  remove_privileged_fixture_tree "$tmp"
  pass "catchable interruption terminalizes after atomic valid snapshots"
}

test_uncatchable_interruption_is_incomplete_red() {
  local tmp manifest artifact pid rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-executor-kill.XXXXXX")
  cat >"$tmp/short.sh" <<'SH'
#!/usr/bin/env bash
sleep 1
SH
  chmod +x "$tmp/short.sh"
  manifest="$tmp/manifest.json"; artifact="$tmp/artifact.json"
  make_executor_manifest "$manifest" "$artifact" "$tmp" "5000:$tmp/short.sh"
  python3 "$SUPERVISOR" execute --manifest "$manifest" >"$tmp/out" 2>"$tmp/err" &
  pid=$!
  wait_for_started_artifact "$artifact" \
    || { kill -KILL "$pid" 2>/dev/null || true; fail "uncatchable fixture never published started evidence"; }
  kill -KILL "$pid"
  set +e
  wait "$pid" 2>/dev/null
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "KILLed executor exited successfully"
  python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$artifact" \
    || fail "KILL left malformed evidence"
  set +e
  python3 "$SUPERVISOR" validate-artifact "$artifact" >"$tmp/validate"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "incomplete KILL evidence validated as complete"
  grep -Fq 'valid=false' "$tmp/validate" || fail "incomplete validator result is missing"
  sleep 1.2
  rm -rf "$tmp"
  pass "uncatchable executor death leaves valid incomplete red evidence"
}

test_required_unsupported_refuses_before_execution() {
  local tmp manifest artifact rc
  if [ "$(id -u)" -eq 0 ]; then
    printf 'skip: unsupported-privilege refusal fixture requires an unprivileged caller\n'
    return 0
  fi
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-executor-refusal.XXXXXX")
  cat >"$tmp/body.sh" <<'SH'
#!/usr/bin/env bash
touch "$FM_TEST_ENV_REFUSAL_BODY_MARKER"
SH
  chmod +x "$tmp/body.sh"
  manifest="$tmp/manifest.json"; artifact="$tmp/artifact.json"
  FM_TEST_ENV_REFUSAL_BODY_MARKER="$tmp/body-ran" make_executor_manifest \
    "$manifest" "$artifact" "$tmp" "3000:$tmp/body.sh"
  python3 - "$manifest" <<'PY'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
doc = json.loads(path.read_text())
doc["containment"] = "required"
path.write_text(json.dumps(doc))
PY
  set +e
  FM_TEST_ENV_REFUSAL_BODY_MARKER="$tmp/body-ran" python3 "$SUPERVISOR" execute --manifest "$manifest" \
    >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "missing required privilege became a pass"
  [ ! -e "$tmp/body-ran" ] || fail "unsupported containment executed the test body"
  python3 - "$artifact" <<'PY' || fail "unsupported refusal evidence is incomplete"
import json, sys
artifact = json.load(open(sys.argv[1]))
assert artifact["planned"] and artifact["summary"]["attempted"] == 0
assert artifact["run"]["result"] == "containment_unsupported"
assert artifact["run"]["complete"] is False
assert artifact["containment"]["blocker"]
PY
  rm -rf "$tmp"
  pass "unsupported required containment refuses red before test execution"
}

test_privileged_artifact_rejects_intermediate_symlink() {
  local tmp artifact rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-artifact-symlink.XXXXXX")
  mkdir "$tmp/owned"
  ln -s "$tmp/owned" "$tmp/linked"
  artifact="$tmp/linked/qualification.json"
  set +e
  python3 "$SUPERVISOR" qualify --artifact "$artifact" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || { rm -rf "$tmp"; fail "privileged artifact accepted an intermediate symlink"; }
  [ ! -e "$tmp/owned/qualification.json" ] \
    || { rm -rf "$tmp"; fail "privileged artifact wrote through an intermediate symlink"; }
  grep -Fq 'contains a symlink' "$tmp/err" \
    || { cat "$tmp/err"; rm -rf "$tmp"; fail "privileged artifact symlink refusal was not actionable"; }
  rm -rf "$tmp"
  pass "privileged artifact refuses intermediate symlink components"
}

test_required_platform_qualification() {
  local tmp rc qualification_pid lease guard observed
  local -a inspect=()
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-qualification.XXXXXX")
  mkdir "$tmp/private"
  if [ "$(id -u)" -eq 0 ]; then
    TMPDIR="$tmp/private" python3 "$SUPERVISOR" qualify --artifact "$tmp/qualification.json" &
    qualification_pid=$!
  elif sudo -n true >/dev/null 2>&1; then
    inspect=(sudo -n)
    sudo -n env TMPDIR="$tmp/private" "$(command -v python3)" "$SUPERVISOR" qualify --artifact "$tmp/qualification.json" &
    qualification_pid=$!
  else
    printf 'skip: privileged platform qualification unavailable; no containment pass claimed\n'
    rm -rf "$tmp"
    return 0
  fi
  observed=false
  for _ in $(seq 1 500); do
    lease=$("${inspect[@]}" find "$tmp/private" -name 'uid-*.lease' -type f -print -quit 2>/dev/null || true)
    if [ -n "$lease" ]; then
      guard="/tmp/fm-test-credential-leases/$(basename "$lease")"
      if "${inspect[@]}" test -f "$guard"; then
        observed=true
        break
      fi
    fi
    kill -0 "$qualification_pid" 2>/dev/null || break
    sleep 0.01
  done
  set +e
  wait "$qualification_pid"
  rc=$?
  set -e
  [ "$observed" = true ] || { rm -rf "$tmp"; fail "qualification lease was not job-local with host-wide exclusion"; }
  [ "$rc" -eq 0 ] || { rm -rf "$tmp"; fail "required platform qualification failed"; }
  python3 - "$tmp/qualification.json" <<'PY' || fail "qualification artifact is not a complete pass"
import json, sys
artifact = json.load(open(sys.argv[1]))
assert artifact["complete"] is True and artifact["passed"] is True
assert all(check["passed"] for check in artifact["checks"])
PY
  rm -rf "$tmp"
  pass "required platform qualification proves credential and signal scope"
}

test_environment_isolation_in_serial_and_parallel_children() {
  local tmp repo evidence runner fakebin name
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-env.XXXXXX")
  chmod 0711 "$tmp"
  repo="$tmp/repo"; evidence="$tmp/evidence"; fakebin="$tmp/fakebin"
  mkdir -p "$repo/bin" "$repo/tests" "$evidence" "$fakebin"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$SUPERVISOR" "$repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"
  chmod +x "$repo/bin/fm-test-supervisor.py"
  cp "$ROOT/bin/fm-backend.sh" "$repo/bin/fm-backend.sh"
  runner="$repo/bin/fm-test-run.sh"; chmod +x "$runner"
  printf '#!/bin/sh\necho Darwin\n' > "$fakebin/uname"
  printf '#!/bin/sh\nexit 0\n' > "$fakebin/lsappinfo"
  cat > "$fakebin/ps" <<'SH'
#!/bin/sh
case "${2:-}" in
  comm=) printf '%s\n' '/Applications/cmux.app/Contents/MacOS/cmux' ;;
  ppid=) printf '%s\n' 1 ;;
esac
SH
  chmod +x "$fakebin/uname" "$fakebin/lsappinfo" "$fakebin/ps"
  for name in fm-brief fm-daemon; do
    cat > "$repo/tests/$name.test.sh" <<'SH'
#!/usr/bin/env bash
# Fleet routing, an arbitrary non-allowlisted ambient variable, and a
# secret-shaped name must all be absent: the executor builds the child
# environment from an explicit allowlist, so none of these reach the test.
for key in FM_HOME FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_ROOT_OVERRIDE FM_PROJECTS_OVERRIDE FM_CONFIG_OVERRIDE FM_BACKEND \
  TMUX TMUX_PANE HERDR_ENV HERDR_SESSION HERDR_SOCKET_PATH HERDR_PANE_ID \
  CMUX_WORKSPACE_ID CMUX_SURFACE_ID CMUX_SOCKET_PATH CMUX_TAB_ID CMUX_PANEL_ID __CFBundleIdentifier \
  NOT_ALLOWLISTED_AMBIENT AMBIENT_API_TOKEN FM_TEST_ENV_TOKEN_PROBE; do
  eval "value=\${$key-}"
  [ -z "$value" ] || exit 9
done
# The sanctioned FM_TEST_ENV_ pass-through channel must survive, and PATH must
# be present so the child can still find its tools.
[ "${FM_TEST_ENV_ALLOWED_PROBE-}" = "carried" ] || exit 11
[ -n "${PATH-}" ] || exit 12
# Fixture Git isolation: the system layer is off, the global layer is the
# child's own private file, and an inherited repository location never leaks.
[ "${GIT_CONFIG_NOSYSTEM-}" = 1 ] || exit 17
case "${GIT_CONFIG_GLOBAL-}" in "$HOME"/*) ;; *) exit 18 ;; esac
for key in GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_CONFIG_SYSTEM; do
  eval "value=\${$key-}"
  [ -z "$value" ] || exit 19
done
# The only command-line Git config is the executor's own safe.directory entry
# for the checkout; the ambient GIT_CONFIG_COUNT/KEY/VALUE poison never leaks.
[ "${GIT_CONFIG_COUNT-}" = 1 ] || exit 20
[ "${GIT_CONFIG_KEY_0-}" = safe.directory ] || exit 21
[ "$(cd "${GIT_CONFIG_VALUE_0:-/nonexistent}" 2>/dev/null && pwd -P)" = "$(cd "$(dirname "$0")/.." && pwd -P)" ] || exit 22
# Installer scratch must follow the leased-writable temp, and the executor's
# private HOME must leave room for a 39-character Herdr session name on Darwin
# (sun_path includes a trailing NUL, so a 104-byte pathname is already too long).
[ "$RUNNER_TEMP" = "$TMPDIR" ] || exit 13
touch "$RUNNER_TEMP/installer-scratch" || exit 14
socket_dir="$HOME/.config/herdr/sessions/firstmate-real-herdr-regression-session"
mkdir -p "$socket_dir" || exit 15
python3 - "$socket_dir/herdr.sock" <<'PY' || exit 16
import socket, sys
sock = socket.socket(socket.AF_UNIX)
sock.bind(sys.argv[1])
sock.close()
PY
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/bin/fm-backend.sh"
if PATH="$FM_TEST_ENV_FAKEBIN:$PATH" fm_backend_detect >/dev/null; then
  exit 10
fi
touch "$FM_TEST_ENV_EVIDENCE/$(basename "$0").isolated"
SH
    chmod 0755 "$repo/tests/$name.test.sh"
  done
  chmod -R a+rX "$repo" "$fakebin"
  chmod 0777 "$evidence"
  FM_HOME=poison FM_STATE_OVERRIDE=poison FM_DATA_OVERRIDE=poison FM_ROOT_OVERRIDE=poison \
    FM_PROJECTS_OVERRIDE=poison FM_CONFIG_OVERRIDE=poison FM_BACKEND=poison \
    TMUX=poison TMUX_PANE=poison HERDR_ENV=1 HERDR_SESSION=poison \
    HERDR_SOCKET_PATH=poison HERDR_PANE_ID=poison CMUX_WORKSPACE_ID=poison \
    CMUX_SURFACE_ID=poison CMUX_SOCKET_PATH=poison CMUX_TAB_ID=poison \
    CMUX_PANEL_ID=poison __CFBundleIdentifier=com.cmuxterm.app \
    NOT_ALLOWLISTED_AMBIENT=poison AMBIENT_API_TOKEN=poison FM_TEST_ENV_TOKEN_PROBE=poison \
    GIT_DIR=/nonexistent/poison.git GIT_WORK_TREE=/nonexistent GIT_INDEX_FILE=/nonexistent/index \
    GIT_COMMON_DIR=/nonexistent GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=poison.key GIT_CONFIG_VALUE_0=x \
    GIT_CONFIG_SYSTEM=/nonexistent/system GIT_CONFIG_GLOBAL=/nonexistent/global \
    FM_TEST_ENV_ALLOWED_PROBE=carried \
    FM_TEST_ENV_EVIDENCE="$evidence" FM_TEST_ENV_FAKEBIN="$fakebin" \
    "$runner" --json "$tmp/artifact.json" --portable > "$tmp/out" 2> "$tmp/err" \
    || { cat "$tmp/out" "$tmp/err"; rm -rf "$tmp"; fail "isolated environment fixture failed"; }
  [ -e "$evidence/fm-brief.test.sh.isolated" ] \
    || fail "parallel child did not observe an isolated fleet environment"
  [ -e "$evidence/fm-daemon.test.sh.isolated" ] \
    || fail "serial child did not observe an isolated fleet environment"
  remove_privileged_fixture_tree "$tmp"
  pass "serial and parallel children isolate ambient fleet routing"
}

test_duration_budget_warns_and_ci_enforces() {
  local tmp repo runner rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-budget.XXXXXX")
  repo="$tmp/repo"; mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$SUPERVISOR" "$repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"
  cp "$ROOT/tests/fm-test-ci-timings.tsv" "$repo/tests/"
  runner="$repo/bin/fm-test-run.sh"
  chmod +x "$runner" "$repo/bin/fm-test-supervisor.py"
  cat >"$repo/tests/fm-backend-herdr.test.sh" <<'SH'
#!/usr/bin/env bash
echo "ok - measured budget fixture"
SH
  cat >"$repo/tests/fm-new-required.test.sh" <<'SH'
#!/usr/bin/env bash
echo "ok - unmeasured fixture"
SH
  chmod +x "$repo"/tests/*.test.sh

  "$runner" tests/fm-backend-herdr.test.sh >"$tmp/measured.out" 2>"$tmp/measured.err" \
    || fail "measured duration fixture failed"
  grep -q 'FM_TEST_BUDGET_SUMMARY checked=1 exceeded=0 missing=0 mode=warn' "$tmp/measured.out" \
    || fail "measured duration summary is missing"

  "$runner" tests/fm-new-required.test.sh >"$tmp/missing-warn.out" 2>"$tmp/missing-warn.err" \
    || fail "local execution must only warn for an unmeasured script"
  grep -q 'FM_TEST_BUDGET_SUMMARY checked=0 exceeded=0 missing=1 mode=warn' "$tmp/missing-warn.out" \
    || fail "local execution did not report an explicitly missing measurement"

  set +e
  "$runner" --enforce-duration-budgets tests/fm-new-required.test.sh \
    >"$tmp/missing-enforce.out" 2>"$tmp/missing-enforce.err"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "enforced execution accepted an unmeasured script"
  grep -q 'FM_TEST_BUDGET_SUMMARY checked=0 exceeded=0 missing=1 mode=enforce' "$tmp/missing-enforce.out" \
    || fail "enforced execution did not report the missing measurement"
  rm -rf "$tmp"
  pass "duration inventory warns locally and required execution rejects missing data"
}

test_aggregate_json() {
  local tmp out rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-aggjson.XXXXXX")
  cat >"$tmp/a.test.sh" <<'SH'
#!/usr/bin/env bash
echo ok
SH
  cat >"$tmp/b.test.sh" <<'SH'
#!/usr/bin/env bash
echo not-ok
exit 1
SH
  chmod +x "$tmp"/*.test.sh
  "$RUNNER" --json "$tmp/a.json" "$tmp/a.test.sh" >/dev/null 2>"$tmp/a.err" \
    || fail "aggregate passing input fixture failed"
  "$RUNNER" --aggregate-json "$tmp/warn.json" "$tmp/a.json" >/dev/null \
    || fail "aggregate enforced a warn-mode missing duration budget"
  python3 - "$tmp/a.json" "$tmp/enforce.json" <<'PY'
import json, sys
lane = json.load(open(sys.argv[1]))
lane["duration_budget_mode"] = "enforce"
lane["summary"]["failed"] += lane["summary"]["duration_budget_missing"]
lane["run"]["result"] = "failed"
json.dump(lane, open(sys.argv[2], "w"))
PY
  set +e
  "$RUNNER" --aggregate-json "$tmp/enforced.json" "$tmp/enforce.json" >/dev/null
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate ignored an enforced missing duration budget"
  set +e
  "$RUNNER" --json "$tmp/b.json" "$tmp/b.test.sh" >/dev/null 2>"$tmp/b.err"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate failing input fixture passed"
  python3 - "$tmp/b.json" "$tmp/failing-enforce.json" <<'PY'
import json, sys
lane = json.load(open(sys.argv[1]))
lane["duration_budget_mode"] = "enforce"
json.dump(lane, open(sys.argv[2], "w"))
PY
  set +e
  "$RUNNER" --aggregate-json "$tmp/failing-enforce-aggregate.json" "$tmp/failing-enforce.json" >/dev/null
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate ignored an enforced failing lane"
  python3 - "$tmp/failing-enforce-aggregate.json" <<'PY' \
    || fail "aggregate double-counted a failed script's budget violation"
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["summary"]["total"] == 1, doc["summary"]
assert doc["summary"]["failed"] == 1, doc["summary"]
PY
  set +e
  out=$("$RUNNER" --aggregate-json "$tmp/out.json" "$tmp/a.json" "$tmp/b.json")
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate with a failed lane exited successfully"
  assert_contains "$out" "FM_TEST_AGGREGATE lanes=2 total=2 failed=1" "aggregate summary line"
  set +e
  "$RUNNER" --aggregate-json "$tmp/reversed.json" "$tmp/b.json" "$tmp/a.json" >/dev/null
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "reversed aggregate with a failed lane exited successfully"
  cmp -s "$tmp/out.json" "$tmp/reversed.json" \
    || { rm -rf "$tmp"; fail "aggregate JSON depends on input order"; }
  python3 - "$tmp/out.json" <<'PY' || fail "aggregate JSON shape is wrong"
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["schema_version"] == 2 and doc["kind"] == "fm-test-aggregate"
assert doc["complete"] is True
assert doc["summary"]["lanes"] == 2 and doc["summary"]["total"] == 2
assert doc["summary"]["failed"] == 1 and len(doc["scripts"]) == 2
PY
  python3 - "$tmp/a.json" "$tmp/b.json" "$tmp/incomplete.json" "$tmp/duplicate.json" \
    "$tmp/dishonest.json" "$tmp/unattempted.json" "$tmp/green-required-skip.json" <<'PY'
import json, sys
passing = json.load(open(sys.argv[1]))
failing = json.load(open(sys.argv[2]))
incomplete = json.loads(json.dumps(passing))
incomplete["run"]["complete"] = False
json.dump(incomplete, open(sys.argv[3], "w"))
duplicate = json.loads(json.dumps(passing))
duplicate["scripts"][0]["events"].append(dict(duplicate["scripts"][0]["events"][-1]))
json.dump(duplicate, open(sys.argv[4], "w"))
dishonest = json.loads(json.dumps(failing))
dishonest["summary"]["failed"] = 0
dishonest["run"]["result"] = "passed"
json.dump(dishonest, open(sys.argv[5], "w"))
unattempted = json.loads(json.dumps(passing))
unattempted["scripts"][0]["terminal"]["attempted"] = False
json.dump(unattempted, open(sys.argv[6], "w"))
green_required_skip = json.loads(json.dumps(passing))
green_required_skip["scripts"][0]["required_gate_skip_seen"] = True
json.dump(green_required_skip, open(sys.argv[7], "w"))
PY
  for bad in "$tmp/incomplete.json" "$tmp/duplicate.json" "$tmp/dishonest.json" \
    "$tmp/unattempted.json" "$tmp/green-required-skip.json"; do
    set +e
    "$RUNNER" --aggregate-json "$tmp/rejected.json" "$bad" >"$tmp/reject.out" 2>"$tmp/reject.err"
    rc=$?
    set -e
    [ "$rc" -ne 0 ] || fail "aggregate accepted invalid evidence: $bad"
  done
  printf '{"schema_version":1}\n' >"$tmp/unknown.json"
  set +e
  "$RUNNER" --aggregate-json "$tmp/rejected.json" "$tmp/unknown.json" >/dev/null 2>"$tmp/unknown.err"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate accepted an unknown schema"
  cp "$tmp/a.json" "$tmp/cross-lane-duplicate.json"
  set +e
  "$RUNNER" --aggregate-json "$tmp/rejected.json" \
    "$tmp/a.json" "$tmp/cross-lane-duplicate.json" >/dev/null 2>"$tmp/cross-lane.err"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate accepted the same path and attempt across lane artifacts"
  grep -q 'duplicate attempt identity' "$tmp/cross-lane.err" \
    || fail "cross-lane duplicate rejection was not actionable"
  rm -rf "$tmp"
  pass "aggregate accepts complete schema-v2 lanes and rejects incomplete, duplicate, or mixed evidence"
}

test_aggregate_from_ci_artifacts_uses_newest_rerun_attempt() {
  local tmp art out rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-aggci.XXXXXX")
  art="$tmp/artifacts"
  # One lane script whose outcome the fixture flips between attempts, the way a
  # flaky lane fails its first run attempt and passes its rerun.
  # The runner passes only allowlisted environment to its children, so the flip
  # is a marker file rather than a variable.
  cat >"$tmp/lane.test.sh" <<SH
#!/usr/bin/env bash
echo ok
[ ! -e "$tmp/fail-marker" ]
SH
  cat >"$tmp/other.test.sh" <<'SH'
#!/usr/bin/env bash
echo ok
SH
  chmod +x "$tmp"/*.test.sh
  mkdir -p "$tmp/fail" "$tmp/pass" "$tmp/other"
  touch "$tmp/fail-marker"
  set +e
  "$RUNNER" --json "$tmp/fail/lane.json" "$tmp/lane.test.sh" >/dev/null 2>&1
  rc=$?
  set -e
  rm -f "$tmp/fail-marker"
  [ "$rc" -ne 0 ] || fail "ci-artifact failing attempt fixture passed"
  "$RUNNER" --json "$tmp/pass/lane.json" "$tmp/lane.test.sh" >/dev/null 2>&1 \
    || fail "ci-artifact passing attempt fixture failed"
  "$RUNNER" --json "$tmp/other/lane.json" "$tmp/other.test.sh" >/dev/null 2>&1 \
    || fail "ci-artifact second lane fixture failed"
  place() { # <source.json> <artifact-dir> <json-relative-path>
    mkdir -p "$art/$2/$(dirname "$3")"
    cp "$1" "$art/$2/$3"
  }
  # Attempt 9 failed and rerun attempt 10 passed: the newest attempt must win by
  # numeric order, not by name order, and a nested JSON (the Herdr artifact
  # shape) must still be found.
  place "$tmp/fail/lane.json" fm-test-timing-portable-serial-5-attempt-9 fm-test-timing-portable-serial-5.json
  place "$tmp/pass/lane.json" fm-test-timing-portable-serial-5-attempt-10 fm-test-timing-portable-serial-5.json
  place "$tmp/other/lane.json" fm-test-timing-herdr-1-attempt-1 fm-test/fm-test-timing-herdr-1.json
  set +e
  out=$("$RUNNER" --aggregate-json "$tmp/agg.json" --from-ci-artifacts "$art" 2>"$tmp/agg.err")
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || { cat "$tmp/agg.err"; fail "aggregate counted a superseded failed attempt over its passing rerun"; }
  assert_contains "$out" "FM_TEST_AGGREGATE lanes=2 total=2 failed=0" "rerun-aware aggregate summary"
  grep -q 'lane portable-serial-5 attempt 9 superseded by rerun attempt 10' "$tmp/agg.err" \
    || fail "aggregate did not report the superseded attempt"
  # The newest attempt failing stays red: supersession never hides a failure.
  rm -rf "$art/fm-test-timing-portable-serial-5-attempt-10"
  place "$tmp/fail/lane.json" fm-test-timing-portable-serial-5-attempt-11 fm-test-timing-portable-serial-5.json
  set +e
  "$RUNNER" --aggregate-json "$tmp/agg-red.json" --from-ci-artifacts "$art" >/dev/null 2>&1
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate passed when the newest lane attempt failed"
  # Anything other than attempt-named lane artifacts is refused, never guessed.
  mkdir -p "$art/fm-test-timing-aggregate"
  set +e
  "$RUNNER" --aggregate-json "$tmp/agg-bad.json" --from-ci-artifacts "$art" >/dev/null 2>"$tmp/bad.err"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate accepted a non-lane artifact directory"
  grep -q 'not a lane artifact' "$tmp/bad.err" || fail "non-lane artifact refusal was not actionable"
  mkdir -p "$tmp/empty"
  set +e
  "$RUNNER" --aggregate-json "$tmp/agg-empty.json" --from-ci-artifacts "$tmp/empty" >/dev/null 2>&1
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate accepted an empty artifact directory"
  mkdir -p "$tmp/nojson/fm-test-timing-portable-serial-1-attempt-1"
  set +e
  "$RUNNER" --aggregate-json "$tmp/agg-nojson.json" --from-ci-artifacts "$tmp/nojson" >/dev/null 2>&1
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate accepted a lane artifact holding no timing JSON"
  set +e
  "$RUNNER" --aggregate-json "$tmp/agg-mixed.json" --from-ci-artifacts "$art" "$tmp/pass/lane.json" >/dev/null 2>&1
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate accepted --from-ci-artifacts mixed with explicit inputs"
  rm -rf "$tmp"
  pass "aggregate from CI artifacts uses each lane's newest rerun attempt and refuses anything else"
}

make_parallel_dev_manifest() { # <manifest> <artifact> <root> <jobs> <budget-ms:path>...
  local manifest=$1 artifact=$2 root=$3 jobs=$4
  shift 4
  python3 - "$manifest" "$artifact" "$root" "$jobs" "$@" <<'PY'
import json, os, pathlib, sys, time
manifest, artifact, root, jobs, *specs = sys.argv[1:]
scripts = []
for spec in specs:
    budget, path = spec.split(":", 1)
    scripts.append({
        "path": path, "family": "fixture", "expected_gate_skip": "none",
        "duration_baseline_ms": max(1, int(budget) // 2),
        "duration_budget_ms": int(budget), "phase": "parallel",
    })
now = int(time.time())
doc = {
    "manifest_version": 2, "artifact": artifact, "root": root,
    "run_id": f"parallel-{os.getpid()}-{time.time_ns()}", "selection": "parallel-fixture",
    "jobs": int(jobs), "containment": "developer-non-enforcing",
    "duration_budget_mode": "warn", "fail_on_gate_skip": "",
    "environment": dict(os.environ), "bash": "/bin/bash", "scripts": scripts,
    "deadlines": {
        "t0_epoch": now, "ordinary_epoch": now + 40,
        "terminal_epoch": now + 50, "cleanup_epoch": now + 55,
        "ceiling_epoch": now + 60,
    },
}
pathlib.Path(manifest).write_text(json.dumps(doc), encoding="utf-8")
PY
}

make_required_fault_manifest() { # <manifest> <artifact> <root> <fault:budget:path>...
  local manifest=$1 artifact=$2 root=$3
  shift 3
  python3 - "$manifest" "$artifact" "$root" "$@" <<'PY'
import json, os, pathlib, sys, time
manifest, artifact, root, *specs = sys.argv[1:]
# The privileged executor accepts only physical, symlink-free output paths.
# Normalize macOS's fixed /var compatibility alias as the runner does without
# resolving any caller-controlled intermediate or final symlink.
artifact = os.path.abspath(artifact)
if sys.platform == "darwin" and artifact.startswith("/var/") and os.path.realpath("/var") == "/private/var":
    artifact = "/private" + artifact
secret = ("TOKEN", "SECRET", "PASSWORD", "COOKIE", "CREDENTIAL", "AUTHORIZATION", "PRIVATE_KEY")
scripts = []
for spec in specs:
    fault, budget, path = spec.split(":", 2)
    scripts.append({
        "path": path, "family": "fixture", "expected_gate_skip": "none",
        "duration_baseline_ms": max(1, int(budget) // 2),
        "duration_budget_ms": int(budget), "phase": "serial",
        "test_fault": None if fault == "none" else fault,
    })
now = int(time.time())
doc = {
    "manifest_version": 2, "artifact": artifact, "root": root,
    "run_id": f"fault-{os.getpid()}-{time.time_ns()}", "selection": "fault-fixture",
    "jobs": 1, "containment": "required", "duration_budget_mode": "warn",
    "fail_on_gate_skip": "",
    "environment": {
        key: value for key, value in os.environ.items()
        if not any(part in key.upper() for part in secret)
    },
    "bash": "/bin/bash", "scripts": scripts,
    "deadlines": {
        # Required mode reserves 30 seconds for two terminal publications plus
        # per-attempt startup and cleanup. Keep this fixture comfortably beyond
        # that conservative schedule model so host inventory latency cannot turn
        # the intended ambiguity execution into a preflight refusal.
        "t0_epoch": now, "ordinary_epoch": now + 90,
        "terminal_epoch": now + 100, "cleanup_epoch": now + 105,
        "ceiling_epoch": now + 120,
    },
}
pathlib.Path(manifest).write_text(json.dumps(doc), encoding="utf-8")
PY
}

test_concurrent_atomic_polling_across_parallel_transitions() {
  local tmp manifest artifact poll_pid rc i reads invalid
  local -a specs=()
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-executor-poll.XXXXXX")
  i=1
  while [ "$i" -le 6 ]; do
    cat >"$tmp/p$i.sh" <<'SH'
#!/usr/bin/env bash
# A short bounded body so the executor cycles started->terminal for several
# scripts concurrently while the artifact is polled from outside.
sleep 0.15
echo "ok - $(basename "$0")"
SH
    chmod +x "$tmp/p$i.sh"
    specs+=("2000:$tmp/p$i.sh")
    i=$((i + 1))
  done
  manifest="$tmp/manifest.json"; artifact="$tmp/artifact.json"
  make_parallel_dev_manifest "$manifest" "$artifact" "$tmp" 4 "${specs[@]}"
  # A tight in-process poller races the executor's atomic artifact replacements:
  # it reads the file as fast as it can for the whole run and records any
  # observation that is missing mid-write, truncated, or not valid JSON. Because
  # every publish uses os.replace, a racing reader must always see a complete
  # prior or next version, never a partial one.
  cat >"$tmp/poll.py" <<'PY'
import json, os, sys
artifact, stop_flag, result = sys.argv[1], sys.argv[2], sys.argv[3]
reads = invalid = 0
def read_once():
    global reads, invalid
    try:
        with open(artifact, encoding="utf-8") as handle:
            json.load(handle)
        reads += 1
    except FileNotFoundError:
        pass
    except (json.JSONDecodeError, ValueError):
        invalid += 1
while not os.path.exists(stop_flag):
    read_once()
for _ in range(500):  # keep racing the final replacements after the run stops
    read_once()
with open(result, "w", encoding="utf-8") as handle:
    handle.write(f"{reads} {invalid}")
PY
  python3 "$tmp/poll.py" "$artifact" "$tmp/stop" "$tmp/poll.result" &
  poll_pid=$!
  set +e
  python3 "$SUPERVISOR" execute --manifest "$manifest" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  : >"$tmp/stop"
  wait "$poll_pid" 2>/dev/null || true
  [ "$rc" -eq 0 ] || { cat "$tmp/out" "$tmp/err"; rm -rf "$tmp"; fail "parallel developer run should pass"; }
  reads=$(cut -d' ' -f1 "$tmp/poll.result"); invalid=$(cut -d' ' -f2 "$tmp/poll.result")
  [ "$invalid" -eq 0 ] \
    || { rm -rf "$tmp"; fail "poller saw $invalid truncated/invalid JSON reads while artifact replacements were in flight"; }
  [ "${reads:-0}" -ge 1 ] || { rm -rf "$tmp"; fail "poller never observed the artifact during the run"; }
  python3 - "$artifact" <<'PY' || { rm -rf "$tmp"; fail "final artifact wrong after parallel transitions"; }
import json, pathlib, sys
doc = json.load(open(sys.argv[1]))
assert doc["run"]["complete"] is True, doc["run"]
assert len(doc["scripts"]) == 6
assert all(row["terminal"]["result"] == "passed" for row in doc["scripts"])
assert all(row.get("attempt_count") == 1 for row in doc["scripts"])
# Terminal evidence references only durable diagnostics that survive transient
# cleanup at the end of the run.
for row in doc["scripts"]:
    log_path = row.get("diagnostic_log")
    assert log_path and pathlib.Path(log_path).exists(), log_path
PY
  rm -rf "$tmp"
  pass "concurrent JSON polling stays valid while artifact replacements are in flight"
}

test_required_containment_ambiguity_terminalizes() {
  local tmp tmp_root manifest artifact rc
  local -a py=()
  # A contained caller under NO_NEW_PRIVS cannot escalate, so this self-skips
  # there instead of failing; the dedicated executor-behavior CI job runs it
  # with real privilege on both platforms.
  if [ "$(id -u)" -eq 0 ]; then
    py=("$(command -v python3)")
  elif sudo -n true >/dev/null 2>&1; then
    py=(sudo -n "$(command -v python3)")
  else
    printf 'skip: privileged executor unavailable; no containment_ambiguous claim\n'
    return 0
  fi
  # Do not use macOS TMPDIR here: its per-user parent is mode 0700, so a
  # deliberately dropped leased UID cannot traverse it even when this leaf is
  # world-traversable. Use the physical shared temporary root: macOS exposes it
  # through the fixed /tmp -> /private/tmp compatibility symlink, while the
  # privileged executor deliberately refuses all symlinked artifact paths.
  tmp_root=$(python3 -c 'import os; print(os.path.realpath("/tmp"))')
  tmp=$(mktemp -d "$tmp_root/fm-test-executor-ambiguous.XXXXXX")
  chmod 0711 "$tmp"
  # Three normally-exiting bodies. The injected cleanup faults, not the process,
  # drive the required-mode ambiguity path: the real KILL still ran and the
  # process really exited, but the executor is forced to treat the domain as
  # unproven (non-quiescent or unreadable probe), so it must quarantine and
  # commit containment_ambiguous with no numeric fallback.
  local name
  for name in ok nq up; do
    cat >"$tmp/$name.sh" <<'SH'
#!/usr/bin/env bash
echo "ok - fixture"
exit 0
SH
    chmod 0755 "$tmp/$name.sh"
  done
  manifest="$tmp/manifest.json"; artifact="$tmp/artifact.json"
  make_required_fault_manifest "$manifest" "$artifact" "$tmp" \
    "none:3000:$tmp/ok.sh" "nonquiescent:3000:$tmp/nq.sh" "unreadable_probe:3000:$tmp/up.sh"
  set +e
  "${py[@]}" "$SUPERVISOR" execute --manifest "$manifest" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || { cat "$tmp/out" "$tmp/err"; remove_privileged_fixture_tree "$tmp"; fail "ambiguous containment must be red"; }
  python3 - "$artifact" <<'PY' || { cat "$tmp/err"; remove_privileged_fixture_tree "$tmp"; fail "containment ambiguity evidence is wrong"; }
import json, pathlib, sys
doc = json.load(open(sys.argv[1]))
rows = doc["scripts"]
results = [row["terminal"]["result"] for row in rows]
assert results == ["passed", "containment_ambiguous", "containment_ambiguous"], results
assert doc["run"]["complete"] is True
assert doc["run"]["result"] == "failed"
# Both faulted identities are quarantined; the passing one is not.
assert len(doc["containment"]["quarantined_uids"]) == 2, doc["containment"]["quarantined_uids"]
assert all(row.get("attempt_count") == 1 for row in rows)
nq, up = rows[1], rows[2]
names = lambda row: [event["name"] for event in row["events"]]
assert "nonquiescence_injected" in names(nq), names(nq)
assert "quiescence_unreadable" in names(up), names(up)
# No numeric fallback: the required cleanup path never signals by PID or group,
# so the terminal must record the ambiguity rather than a kill-by-pid outcome,
# and diagnostics survive the transient cleanup.
for row in (nq, up):
    log_path = row.get("diagnostic_log")
    assert log_path and pathlib.Path(log_path).exists(), log_path
    assert not any(event["name"] == "quiescence" and event.get("proved") for event in row["events"])
PY
  remove_privileged_fixture_tree "$tmp"
  pass "required non-quiescence and unreadable-probe cleanup terminalize as quarantined containment_ambiguous"
}

test_linux_inventory_skips_pids_reaped_mid_read() {
  # A cleanup probe inventories every /proc entry right after a test exits,
  # while that test's descendants are still being reaped. A pid reaped between
  # open() and read() of /proc/<pid>/status fails the read with ESRCH rather
  # than ENOENT; that is a vanished process, not an unreadable one, and must
  # not turn the probe into a sticky containment_ambiguous. Genuinely
  # unreadable entries must still fail the inventory closed. Drives the Linux
  # inventory against a simulated /proc so it runs on every platform.
  python3 - "$SUPERVISOR" <<'PY' || fail "Linux inventory mishandled a pid reaped mid-read"
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location("fm_test_supervisor", sys.argv[1])
supervisor = importlib.util.module_from_spec(spec)
sys.modules["fm_test_supervisor"] = supervisor
spec.loader.exec_module(supervisor)


def status(uid):
    return (f"Name:\tx\nState:\tS (sleeping)\nUid:\t{uid}\t{uid}\t{uid}\t{uid}\n"
            f"Gid:\t{uid}\t{uid}\t{uid}\t{uid}\nGroups:\t\nNoNewPrivs:\t1\n"
            "CapInh:\t0\nCapPrm:\t0\nCapEff:\t0\nCapAmb:\t0\n")


stat = "1 (x) S " + " ".join(["0"] * 17) + " 4242 0\n"
fake = {}
real_is_dir, real_iterdir, real_read_text = pathlib.Path.is_dir, pathlib.Path.iterdir, pathlib.Path.read_text


def is_dir(self):
    return True if str(self) == "/proc" else real_is_dir(self)


def iterdir(self):
    if str(self) == "/proc":
        return iter(pathlib.Path(f"/proc/{name}") for name in [*fake, "self"])
    return real_iterdir(self)


def read_text(self, *args, **kwargs):
    parts = str(self).split("/")
    if len(parts) == 4 and parts[1] == "proc" and parts[2] in fake:
        outcome = fake[parts[2]]
        if isinstance(outcome, BaseException):
            raise outcome
        return status(outcome) if parts[3] == "status" else stat
    return real_read_text(self, *args, **kwargs)


pathlib.Path.is_dir, pathlib.Path.iterdir, pathlib.Path.read_text = is_dir, iterdir, read_text
platform = supervisor.CredentialPlatform
fake.update({
    "100": 61001,
    "200": ProcessLookupError(3, "No such process"),
    "300": FileNotFoundError(2, "No such file or directory"),
})
inventory = platform._linux_inventory()
assert sorted(inventory) == [100], sorted(inventory)
assert inventory[100].uids[:3] == (61001, 61001, 61001), inventory[100].uids
linux = object.__new__(platform)
linux.name = "linux"
try:
    linux.pid_credentials(200)
except supervisor.InventoryError as exc:
    assert "disappeared before credential verification" in str(exc), exc
else:
    raise AssertionError("a pid reaped mid-read verified as a live child")
fake["400"] = PermissionError(13, "Permission denied")
try:
    platform._linux_inventory()
except supervisor.InventoryError as exc:
    assert "unreadable" in str(exc), exc
else:
    raise AssertionError("an unreadable /proc entry did not fail the inventory closed")
del fake["400"]
fake["500"] = OSError(5, "Input/output error")
try:
    platform._linux_inventory()
except supervisor.InventoryError:
    pass
else:
    raise AssertionError("an unexplained /proc read error did not fail the inventory closed")
PY
  pass "Linux inventory skips a pid reaped mid-read and still fails closed on unreadable entries"
}

test_required_public_runner_leased_uid() {
  local tmp tmp_root artifact fixture_runner rc
  # Proves the required credential-domain path through the PUBLIC runner: a test
  # script is executed as a leased high UID and terminalizes passed. Self-skips
  # when no root and no noninteractive sudo (the runner cannot self-escalate),
  # like the other privileged fixtures; the executor-behavior CI job runs it with
  # real privilege on both platforms. Unlike the interruption/env-isolation
  # fixtures, this one is designed for required mode: its fixture root is
  # traversable, while its checkout scripts begin runner-readable only and prove
  # the executor's leased-identity read grant. Five attempts under a bounded
  # window also prove the lane reserves launches without double-counting them.
  # The window is sized for a serial lane, so --jobs 1 keeps it independent of
  # the runner's automatic concurrency for an explicit script list.
  if [ "$(id -u)" -ne 0 ] && ! sudo -n true >/dev/null 2>&1; then
    printf 'skip: privileged executor unavailable; no required public-runner claim\n'
    return 0
  fi
  # macOS TMPDIR lives below a mode-0700 per-user directory. A leased UID must
  # be able to traverse every parent. Use the physical shared temporary root so
  # the artifact path does not retain macOS's /tmp compatibility symlink.
  tmp_root=$(python3 -c 'import os; print(os.path.realpath("/tmp"))')
  tmp=$(mktemp -d "$tmp_root/fm-test-required-runner.XXXXXX")
  chmod 0711 "$tmp"
  # The public runner makes its repository root the child's working directory.
  # A hosted checkout may itself sit below a private home directory, so execute
  # the current runner and supervisor from a minimal world-traversable fixture
  # root rather than accidentally testing the host checkout's parent modes.
  mkdir -p "$tmp/repo/bin" "$tmp/repo/.git"
  cp "$RUNNER" "$SUPERVISOR" "$DEADLINES_LIB" "$tmp/repo/bin/"
  chmod 0755 "$tmp/repo" "$tmp/repo/bin" "$tmp/repo/bin/fm-test-run.sh" "$tmp/repo/bin/fm-ci-deadlines.sh"
  chmod 0700 "$tmp/repo/bin/fm-test-supervisor.py"
  printf 'checkout_readable=true\n' >"$tmp/repo/support.sh"
  chmod 0600 "$tmp/repo/support.sh"
  printf 'fixture-git-metadata\n' >"$tmp/repo/.git/config"
  chmod 0700 "$tmp/repo/.git"
  chmod 0600 "$tmp/repo/.git/config"
  # An untracked FIFO must not block the deadline-bounded checkout grant.
  # Exercise this through the public required runner, not the implementation.
  mkfifo "$tmp/repo/untracked-pipe"
  chmod 0600 "$tmp/repo/untracked-pipe"
  printf 'runner-secret\n' >"$tmp/runner-secret"
  chmod 0600 "$tmp/runner-secret"
  ln -s "$tmp/runner-secret" "$tmp/repo/external-secret"
  fixture_runner="$tmp/repo/bin/fm-test-run.sh"
  mkdir -p "$tmp/repo/tests"
  # The required executor sizes its window from measured baselines in the
  # runner's committed timings table, so the fixture root owns its own table.
  : >"$tmp/repo/tests/fm-test-ci-timings.tsv"
  for name in fm-classify-decision-key fm-brief fm-composer-lib fm-supervision-instructions fm-transition-lib; do
    printf 'tests/%s.test.sh\t1000\n' "$name" >>"$tmp/repo/tests/fm-test-ci-timings.tsv"
    cat >"$tmp/repo/tests/$name.test.sh" <<'SH'
#!/usr/bin/env bash
. "$PWD/support.sh"
[ "$checkout_readable" = true ]
[ "$(cat "$PWD/.git/config")" = fixture-git-metadata ]
if cat "$PWD/external-secret" >/dev/null 2>&1; then
  echo "leased identity read an out-of-checkout symlink target" >&2
  exit 9
fi
echo "runuid=$(id -u) git_metadata=readable symlink_target=unreadable"
exit 0
SH
    chmod 0600 "$tmp/repo/tests/$name.test.sh"
  done
  artifact="$tmp/artifact.json"
  t0=$(date +%s)
  set +e
  FM_TEST_CONTAINMENT=required \
    FM_TEST_JOB_T0_EPOCH="$t0" \
    FM_TEST_ORDINARY_DEADLINE_EPOCH="$((t0 + 80))" \
    FM_TEST_TERMINAL_DEADLINE_EPOCH="$((t0 + 100))" \
    FM_TEST_CLEANUP_DEADLINE_EPOCH="$((t0 + 130))" \
    FM_TEST_CEILING_DEADLINE_EPOCH="$((t0 + 160))" \
    "$fixture_runner" --jobs 1 --json "$artifact" \
    tests/fm-classify-decision-key.test.sh tests/fm-brief.test.sh \
    tests/fm-composer-lib.test.sh tests/fm-supervision-instructions.test.sh \
    tests/fm-transition-lib.test.sh >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || { cat "$tmp/out" "$tmp/err"; remove_privileged_fixture_tree "$tmp"; fail "required public-runner leased-UID lane should fit and pass"; }
  python3 - "$artifact" "$(id -u)" <<'PY' || { cat "$tmp/err"; remove_privileged_fixture_tree "$tmp"; fail "required public-runner leased-UID evidence is wrong"; }
import json, re, sys
doc = json.load(open(sys.argv[1]))
caller = int(sys.argv[2])
assert doc["containment"]["mode"] == "required" and doc["containment"]["enforcing"] is True, doc["containment"]
assert doc["run"]["complete"] is True, doc["run"]
assert len(doc["scripts"]) == 5, doc["scripts"]
for row in doc["scripts"]:
    assert row["terminal"]["result"] == "passed", row["terminal"]
    match = re.search(r"runuid=(\d+)", row.get("output_tail", ""))
    assert match, row.get("output_tail")
    assert "git_metadata=readable symlink_target=unreadable" in row.get("output_tail", ""), row.get("output_tail")
    runuid = int(match.group(1))
    assert runuid != caller, f"script ran as caller uid {runuid}, expected a leased identity"
    assert 61000 <= runuid <= 64999, f"script uid {runuid} outside the leased range 61000-64999"
PY
  remove_privileged_fixture_tree "$tmp"
  pass "required public-runner path runs a test as a leased high UID with passed terminal"
}

# Selection, placement, and packing contracts adopted from upstream; the
# credential-domain executor owns execution, so upstream's in-runner
# scheduler, per-script timeout, and gate-reason tests do not apply here.

# Build a repository with a primary checkout and one linked worktree, each
# holding a runnable copy of the runner and a probe suite that records the fact
# that it ran. Untracked copies are enough: the runner resolves its root from
# its own path, and the probe is named explicitly.
init_primary_and_linked_worktree() {
  local repo=$1 linked=$2 tree
  fm_git_init_commit "$repo"
  git -C "$repo" worktree add --quiet -b linked-probe "$linked"
  for tree in "$repo" "$linked"; do
    mkdir -p "$tree/bin" "$tree/tests"
    cp "$RUNNER" "$tree/bin/fm-test-run.sh"
    cp "$ROOT/tests/git-config-helpers.sh" "$tree/tests/"
    cp "$SUPERVISOR" "$tree/bin/fm-test-supervisor.py"
    cp "$DEADLINES_LIB" "$tree/bin/fm-ci-deadlines.sh"
    chmod +x "$tree/bin/fm-test-run.sh" "$tree/bin/fm-test-supervisor.py"
    cat >"$tree/tests/probe.test.sh" <<PROBE
#!/usr/bin/env bash
echo "ok - probe suite"
: >"$tree/ran"
PROBE
    chmod +x "$tree/tests/probe.test.sh"
  done
}

write_fixture_timings() {  # <repo> <triage-ms> [second-script] [second-ms]
  local repo=$1 triage_ms=$2 second=${3:-} second_ms=${4:-1}
  local script
  {
    printf 'path\tduration_ms\n'
    while IFS= read -r script; do
      if [ "$script" = "tests/fm-watch-triage.test.sh" ]; then
        printf '%s\t%s\n' "$script" "$triage_ms"
      elif [ -n "$second" ] && [ "$script" = "$second" ]; then
        printf '%s\t%s\n' "$script" "$second_ms"
      else
        printf '%s\t1\n' "$script"
      fi
    done < <("$RUNNER" --list --all)
  } >"$repo/tests/fm-test-ci-timings.tsv"
}

# A task worker's isolated placement is checked once, when the task starts.
# Nothing re-checks it, so a worker that later changes directory into the
# repository's primary checkout would run this branch-switching suite in the one
# checkout every linked worktree resolves against. The runner refuses that.
test_task_marker_refuses_the_primary_checkout() {
  local tmp repo linked out rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-primary.XXXXXX")
  repo="$tmp/repo"
  linked="$tmp/linked"
  init_primary_and_linked_worktree "$repo" "$linked"

  # Marker set, primary checkout: refuse, name the primary, and run nothing.
  out=$(FM_TASK_ID=probe-task "$repo/bin/fm-test-run.sh" tests/probe.test.sh 2>&1) && rc=0 || rc=$?
  [ "$rc" -ne 0 ] || { rm -rf "$tmp"; fail "the runner must refuse the primary checkout under a task marker"; }
  assert_contains "$out" "primary checkout" "refusal did not name the primary checkout"
  assert_contains "$out" "FM_TASK_ID=probe-task" "refusal did not name the task marker"
  assert_contains "$out" "task worktree" "refusal did not point at the task worktree"
  assert_not_contains "$out" "FM_TEST_BEGIN" "the refusal must happen before any suite runs"
  assert_absent "$repo/ran" "the refused run still executed a suite"

  # Marker set, linked worktree: the assigned placement, so the suite runs.
  FM_TASK_ID=probe-task "$linked/bin/fm-test-run.sh" tests/probe.test.sh >/dev/null 2>&1 \
    || { rm -rf "$tmp"; fail "the runner must still run in a linked task worktree"; }
  assert_present "$linked/ran" "the linked-worktree run did not execute its suite"

  # No marker: a person in their own checkout is unaffected.
  "$repo/bin/fm-test-run.sh" tests/probe.test.sh >/dev/null 2>&1 \
    || { rm -rf "$tmp"; fail "an unmarked run in the primary checkout must be unchanged"; }
  assert_present "$repo/ran" "the unmarked run did not execute its suite"

  # Inspection executes nothing, so it stays available even in the primary.
  rm -f "$repo/ran"
  out=$(FM_TASK_ID=probe-task "$repo/bin/fm-test-run.sh" --list tests/probe.test.sh 2>&1) \
    || { rm -rf "$tmp"; fail "--list must remain available under a task marker"; }
  [ "$out" = "tests/probe.test.sh" ] \
    || { rm -rf "$tmp"; fail "--list under a task marker printed: $out"; }
  assert_absent "$repo/ran" "--list must not execute a suite"

  rm -rf "$tmp"
  pass "a task marker refuses execution in the primary checkout and leaves worktrees and inspection alone"
}

test_changed_runner_surfaces_select_their_family() {
  local tmp repo listed
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-owner-scope.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"

  # A change to the runner selects the WHOLE pure-contract-unit family, not
  # just its own contract test. The runner executes every script in that
  # family, so its own test passing proves its logic is right, not that the
  # suite it drives still runs. Narrowing this to the contract owners would
  # also make any wall-clock claim about the changed suite trivially true by
  # not running the work.
  printf '\n' >>"$repo/bin/fm-test-run.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD | LC_ALL=C sort)
  case "$listed" in
    *tests/fm-test-run.test.sh*) ;;
    *) fail "runner change did not select its own contract test: $listed" ;;
  esac
  case "$listed" in
    *tests/fm-brief.test.sh*) ;;
    *) fail "runner change did not select its pure-contract-unit family: $listed" ;;
  esac
  case "$listed" in
    *tests/fm-ask-user-authority.test.sh*) ;;
    *) fail "runner change did not select its pure-contract-unit family: $listed" ;;
  esac
  # The suite that proves the runner's per-suite fixture Git isolation lives in
  # the standalone family, which pure-contract-unit never reaches.
  case "$listed" in
    *tests/fm-test-fixtures.test.sh*) ;;
    *) fail "runner change did not select its fixture-isolation regression: $listed" ;;
  esac
  git -C "$repo" add bin/fm-test-run.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm runner-change

  # The same holds for the surfaces that document that contract.
  printf '\n' >>"$repo/docs/fm-test-isolation-proof.md"
  printf '\n' >>"$repo/CONTRIBUTING.md"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD | LC_ALL=C sort)
  case "$listed" in
    *tests/fm-documentation-audiences.test.sh*) ;;
    *) fail "documentation surface change did not select audience coverage: $listed" ;;
  esac
  case "$listed" in
    *tests/fm-brief.test.sh*) ;;
    *) fail "documentation surface change did not select its curated family: $listed" ;;
  esac

  rm -rf "$tmp"
  pass "runner and its documentation surfaces select their curated family, not just their contract owners"
}

test_shell_line_ending_policy_selects_runner_contract() {
  local tmp repo listed
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-attributes.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  printf '*.sh text eol=lf\n' >"$repo/.gitattributes"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-test-run.test.sh" \
    "shell line-ending policy selects the runner contract"
  rm -rf "$tmp"
  pass "shell line-ending policy selects runner coverage"
}

test_changed_remote_inheritance_selects_generation_contract() {
  local tmp repo listed source
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-inheritance.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  printf '#!/usr/bin/env bash\n' >"$repo/tests/fm-remote-inherit-generation.test.sh"
  chmod +x "$repo/tests/fm-remote-inherit-generation.test.sh"
  for source in fm-remote-inherit-push.sh fm-remote-inherit.sh fm-secondmate-nudge-lib.sh; do
    : >"$repo/bin/$source"
  done
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm inheritance-fixture
  for source in fm-remote-inherit-push.sh fm-remote-inherit.sh fm-secondmate-nudge-lib.sh; do
    printf '\n' >>"$repo/bin/$source"
    listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
    assert_contains "$listed" "tests/fm-remote-inherit-generation.test.sh" \
      "$source change must select the generation regression"
    assert_contains "$listed" "tests/fm-secondmate-safety.test.sh" \
      "$source change must retain secondmate coverage"
    assert_not_contains "$listed" "tests/fm-ask-user-authority.test.sh" \
      "$source change must not select the whole pure-contract-unit family"
    git -C "$repo" checkout -q -- "bin/$source"
  done
  rm -rf "$tmp"
  pass "changed inheritance sender, receiver and counter select the focused generation contract"
}

# A direct test reference is per-script evidence. Widening it to the referencing
# test's whole family is what turned a one-line change to a shared helper into
# every real-Herdr E2E, including scripts with no dependency on it at all.
# Consumer bin/ scripts must still resolve through the curated map, so recorded
# family-level coupling is not lost along the way.
test_changed_bin_reference_selects_per_script_not_per_family() {
  local tmp repo listed
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-changed-scope.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"

  printf '\n' >>"$repo/bin/shared-probe-lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)

  assert_contains "$listed" "tests/fm-backend-herdr-smoke.test.sh" \
    "the one gated script that names the helper must still be selected"
  case "$listed" in
    *tests/fm-control-herdr-smoke.test.sh*)
      fail "a single gated script's reference dragged in its whole family: $listed"
      ;;
  esac
  # The curated consumer keeps its family-level coupling.
  assert_contains "$listed" "tests/fm-daemon.test.sh" \
    "a curated consumer of the helper must still select its whole family"
  assert_contains "$listed" "tests/fm-pi-watch-extension.test.sh" \
    "a curated consumer of the helper must still select its whole family"

  rm -rf "$tmp"
  pass "a bin reference selects the referencing scripts, and consumers still select their curated families"
}

test_live_guards_expect_a_capability_skip_class() {
  local tmp out
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-liveclass.XXXXXX")
  out="$tmp/out.txt"
  # FM_LIVE=0 makes every live guard refuse without touching a harness, so this
  # exercises the real family through the real runner in bounded time.
  FM_LIVE=0 "$RUNNER" --json "$tmp/timing.json" \
    tests/fm-composer-matrix-live-e2e.test.sh >"$out" 2>"$tmp/err.txt" \
    || fail "a disabled live guard must not fail the runner: $(cat "$tmp/err.txt")"
  grep -q 'expected_gate_skip=live-capability' "$out" \
    || fail "the live-harness family must expect a capability skip: $(grep FM_TEST_BEGIN "$out")"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
record = doc["scripts"][0]
assert record["expected_gate_skip"] == "live-capability", record
assert record["gate_skip"] is True, record
' "$tmp/timing.json" || { rm -rf "$tmp"; fail "the live guard record is wrong"; }
  rm -rf "$tmp"
  pass "live guards are recorded as a capability class, not a bare env opt-in"
}

test_tern_family_selection() {
  local listed families
  families=$("$RUNNER" --list-families)
  printf '%s\n' "$families" | grep -qx tern || fail "--list-families must name the tern family"
  listed=$("$RUNNER" --list --family tern)
  assert_contains "$listed" "tests/fm-backend-tern.test.sh" "family tern must select the fake-CLI suite"
  assert_contains "$listed" "tests/fm-backend-tern-smoke.test.sh" "family tern must select the real-binary smoke test"
  assert_not_contains "$listed" "tests/tern-test-safety.sh" "the safety helper is a shared library, not a runnable suite"
  assert_not_contains "$listed" "tests/fm-backend-cmux.test.sh" "family tern must not absorb the cmux suite"
  # The scripts are real members of the portable lanes, so the coverage guard
  # (every tests/*.test.sh belongs to exactly one lane) sees them.
  "$RUNNER" --list-lanes >/dev/null || fail "--list-lanes failed with the tern scripts present"
  pass "fm-test-run: family tern selects the tern suite and smoke test, and the lane coverage guard accepts them"
}

test_list_scheduled_proven_isolated_uses_serial_weights() {
  local tmp
  tmp=$(fm_test_tmproot fm-test-run-proven-schedule)
  "$RUNNER" --list --proven-isolated >"$tmp/members" \
    || fail "--list --proven-isolated failed"
  awk -F '\t' '
    NR == FNR {
      if (NF >= 2 && $1 !~ /^#/ && $1 != "path" && $2 ~ /^[0-9]+$/) hint[$1] = $2 + 0
      next
    }
    NF { print hint[$1] + 0 "\t" $1 }
  ' "$ROOT/tests/fm-test-ci-timings.tsv" "$tmp/members" \
    | LC_ALL=C sort -t "$(printf '\t')" -k1,1nr -k2,2 \
    | awk -F '\t' '{ print $2 }' >"$tmp/expected"
  "$RUNNER" --list-scheduled --proven-isolated >"$tmp/actual" \
    || fail "--list-scheduled --proven-isolated failed"
  cmp -s "$tmp/expected" "$tmp/actual" \
    || fail "proven-isolated scheduling must use committed duration weights, longest first"
  pass "proven-isolated scheduling uses committed CI duration weights"
}

test_list_scheduled_non_lane_selections_use_serial_weights() {
  local tmp repo script selection
  local -a scripts=(
    tests/fm-operational-input.test.sh
    tests/fm-lint.test.sh
    tests/fm-muse-harness.test.sh
    tests/fm-captain-hold-lifecycle.test.sh
    tests/fm-kimi-harness.test.sh
    tests/fm-brief.test.sh
  )
  tmp=$(fm_test_tmproot fm-test-run-non-lane-schedule)
  repo="$tmp/repo"
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  mkdir -p "$repo/tests"
  cp "$ROOT/tests/fm-test-ci-timings.tsv" "$repo/tests/fm-test-ci-timings.tsv"
  for script in "${scripts[@]}"; do
    printf '#!/usr/bin/env bash\nexit 0\n' >"$repo/$script"
    chmod +x "$repo/$script"
  done
  git -C "$repo" init -q
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm baseline
  for script in "${scripts[@]}"; do
    printf '\n' >>"$repo/$script"
  done
  printf '%s\n' \
    tests/fm-lint.test.sh \
    tests/fm-captain-hold-lifecycle.test.sh \
    tests/fm-kimi-harness.test.sh \
    tests/fm-muse-harness.test.sh \
    tests/fm-brief.test.sh \
    tests/fm-operational-input.test.sh >"$tmp/expected"
  for selection in family all changed scripts; do
    case "$selection" in
      family) set -- --family pure-contract-unit ;;
      all) set -- --all ;;
      changed) set -- --changed --base HEAD ;;
      scripts) set -- "${scripts[@]}" ;;
    esac
    "$repo/bin/fm-test-run.sh" --list-scheduled "$@" >"$tmp/actual" \
      || fail "--list-scheduled $selection failed"
    cmp -s "$tmp/expected" "$tmp/actual" \
      || fail "$selection scheduling must use serial hints and path-ordered default ties"
  done
  pass "family, all, changed, and script selections ignore parallel hints"
}

# The two parallel lanes are only "duration-balanced" while every member has a
# measured hint and the packing over those hints stays even. Both halves went
# unchecked until one lane grew past its CI job cap and was cancelled on every
# run, so assert them through the guard's own reported numbers.
test_portable_parallel_lanes_stay_duration_balanced() {
  local out max imbalance unhinted
  out=$("$RUNNER" --check-coverage)
  unhinted=$(printf '%s\n' "$out" | sed -n 's/.*parallel_unhinted=\([0-9]*\).*/\1/p')
  max=$(printf '%s\n' "$out" | sed -n 's/.*parallel_max_ms=\([0-9]*\).*/\1/p')
  imbalance=$(printf '%s\n' "$out" | sed -n 's/.*parallel_imbalance_ms=\([0-9]*\).*/\1/p')
  [ -n "$unhinted" ] && [ -n "$max" ] && [ -n "$imbalance" ] \
    || fail "coverage guard must report parallel_unhinted, parallel_max_ms, parallel_imbalance_ms: $out"
  [ "$unhinted" = "0" ] \
    || fail "$unhinted proven-isolated scripts have no measured parallel hint, so the lanes are packed on a guess"
  [ "$max" -gt 0 ] || fail "parallel_max_ms must be a positive packed duration, got $max"
  # 5% of the worst lane: wide enough that one script's growth does not trip it,
  # narrow enough that a lopsided partition cannot call itself balanced.
  [ "$((imbalance * 20))" -le "$max" ] \
    || fail "parallel lanes differ by ${imbalance}ms against a ${max}ms worst lane, more than 5%"
  pass "portable parallel lanes are fully hinted and packed within 5% of each other"
}

test_portable_serial_packing_budget_boundary() {
  local tmp repo out rc
  tmp=$(fm_test_tmproot fm-test-run-packing-boundary)
  repo="$tmp/repo"
  mkdir -p "$repo/bin" "$repo/tests"
  # Preserve the real inventory and packing policy without executing suites.
  # Give every inventory member a fixture hint so an unmeasured real script
  # cannot take the default weight and join the at-budget shard.
  while IFS= read -r script; do
    printf '#!/usr/bin/env bash\nexit 0\n' >"$repo/$script"
  done < <("$RUNNER" --list --all)
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"

  write_fixture_timings "$repo" 900000
  out=$(bash "$repo/bin/fm-test-run.sh" --check-coverage 2>&1) && rc=0 || rc=$?
  expect_code 0 "$rc" "packing exactly at the budget must be accepted"
  assert_contains "$out" "FM_TEST_COVERAGE ok" "boundary coverage did not pass"
  assert_contains "$out" "serial_max_ms=900000" "fixture did not pack exactly at the budget"
  assert_contains "$out" "serial_budget_ms=900000" "fixture changed the packing budget"

  write_fixture_timings "$repo" 900001
  out=$(bash "$repo/bin/fm-test-run.sh" --check-coverage 2>&1) && rc=0 || rc=$?
  expect_code 0 "$rc" "an indivisible suite one millisecond above the budget must occupy its own shard"
  assert_contains "$out" "FM_TEST_COVERAGE ok" "singleton overflow coverage did not pass"
  assert_contains "$out" "serial_max_ms=900001" "singleton overflow did not keep the script's own hint"

  python3 - "$repo/bin/fm-test-run.sh" <<'PY' || fail "could not pin the fixture to one serial shard"
from pathlib import Path
import re, sys
runner = Path(sys.argv[1])
text = runner.read_text()
new, n = re.subn(
    r"^PORTABLE_SERIAL_SHARDS=[0-9]+$",
    "PORTABLE_SERIAL_SHARDS=1",
    text,
    count=1,
    flags=re.M,
)
if n != 1:
    sys.exit("serial shard count not found")
runner.write_text(new)
PY
  write_fixture_timings "$repo" 450001 tests/fm-watch-triage-pause.test.sh 450001
  out=$(bash "$repo/bin/fm-test-run.sh" --check-coverage 2>&1) && rc=0 || rc=$?
  expect_code 1 "$rc" "a multi-script shard above the budget must be refused"
  assert_contains "$out" "packs above the 900000ms target with more than one script" \
    "over-budget refusal did not explain the modeled excess"
  assert_not_contains "$out" "FM_TEST_COVERAGE ok" "over-budget packing reported success"
  pass "serial packing accepts the exact budget, keeps an indivisible overflow, and refuses a multi-script overflow"
}

test_changed_shared_fixture_selects_its_readers() {
  local tmp repo listed rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-fixture.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"

  printf '\n' >>"$repo/tests/shared-probe-fixture.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-pr-merge.test.sh" \
    "shared test fixture selects its pr-forge reader"
  assert_contains "$listed" "tests/fm-secondmate-safety.test.sh" \
    "shared test fixture selects its secondmate reader"
  case "$listed" in
    *fm-backend-orca.test.sh*)
      fail "shared test fixture selection widened past its readers: $listed" ;;
  esac
  git -C "$repo" add tests/shared-probe-fixture.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm fixture-change

  printf '\n' >>"$repo/tests/unread-thing.sh"
  set +e
  (cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD) >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "an unread tests/ path must still fail with exit 2, got $rc"
  grep -Fq 'no changed-test mapping for source path: tests/unread-thing.sh' "$tmp/err" \
    || fail "the refusal did not name the unread tests/ path: $(cat "$tmp/err")"
  git -C "$repo" checkout -q -- tests/unread-thing.sh

  # A nested tests/fixtures/<dir>/<name>-fixture.sh still reaches the
  # directory-scan arm rather than the top-level fixture arm's basename scan.
  printf '\n' >>"$repo/tests/fixtures/demo/demo-fixture.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-backend-orca.test.sh" \
    "a nested fixture selects the suite that reads its directory"

  rm -rf "$tmp"
  pass "a changed shared test fixture selects its readers while an unread tests/ path still refuses"
}

# Suites outside backend-dispatch source the T3 fake and the T3 adapter, so a
# change to either selects the suites that read them as well.
test_changed_t3_sources_select_their_readers() {
  local tmp repo listed
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-t3.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  mkdir -p "$repo/bin/backends"
  : >"$repo/bin/backends/t3code.sh"
  : >"$repo/tests/t3-fake-lib.sh"
  printf '#!/usr/bin/env bash\n# tests/lib.sh\n. tests/t3-fake-lib.sh\n' >"$repo/tests/fm-secondmate-restart.test.sh"
  chmod +x "$repo/tests/fm-secondmate-restart.test.sh"
  printf '# bin/backends/t3code.sh\n' >>"$repo/bin/fm-supervisor-target-lib.sh"
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm t3

  printf '\n' >>"$repo/tests/t3-fake-lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-secondmate-restart.test.sh" \
    "a changed T3 fake selects the suite that sources it"
  git -C "$repo" checkout -q -- tests/t3-fake-lib.sh

  printf '\n' >>"$repo/bin/backends/t3code.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-backend.test.sh" \
    "a changed T3 adapter still selects backend-dispatch"
  assert_contains "$listed" "tests/fm-daemon.test.sh" \
    "a changed T3 adapter selects the curated family of a script that consumes it"

  rm -rf "$tmp"
  pass "a changed T3 fake or adapter selects the suites that read it beyond backend-dispatch"
}

test_max_wall_ms_is_a_result_not_advice() {
  local tmp repo runner fast rc summary_duration budget_duration
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-budget.XXXXXX")
  repo="$tmp/repo"
  runner="$repo/bin/fm-test-run.sh"
  fast=tests/fm-budget-fixture.test.sh
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$runner"
  cp "$SUPERVISOR" "$repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"
  chmod +x "$repo/bin/fm-test-supervisor.py"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  cat >"$repo/$fast" <<'SH'
#!/usr/bin/env bash
sleep 1
echo "ok - budget fixture"
SH
  chmod +x "$runner" "$repo/$fast"

  # Comfortably inside budget: the run passes and states the budget it met.
  set +e
  "$runner" --max-wall-ms 60000 "$fast" >"$tmp/under" 2>"$tmp/under.err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || fail "a run inside its budget must pass, got $rc: $(cat "$tmp/under.err")"
  grep -Eq '^FM_TEST_BUDGET max_wall_ms=60000 duration_ms=[0-9]+$' "$tmp/under" \
    || fail "an inside-budget run did not report the budget: $(cat "$tmp/under")"

  # Same green script, budget it cannot meet: the run must FAIL.
  set +e
  "$runner" --max-wall-ms 500 "$fast" >"$tmp/over" 2>"$tmp/over.err"
  rc=$?
  set -e
  [ "$rc" -eq 1 ] || fail "an over-budget run must fail through the result path, got $rc"
  grep -Eq '^FM_TEST_SUMMARY total=1 failed=0 skipped_gate=0 duration_ms=[0-9]+$' "$tmp/over" \
    || fail "an over-budget run omitted its summary: $(cat "$tmp/over")"
  grep -Eq '^FM_TEST_SUMMARY_FAMILY .+$' "$tmp/over" \
    || fail "an over-budget run omitted its family summary: $(cat "$tmp/over")"
  grep -Eq '^FM_TEST_SLOWEST rank=1 .+$' "$tmp/over" \
    || fail "an over-budget run omitted its slowest result: $(cat "$tmp/over")"
  grep -Eq '^FM_TEST_BUDGET max_wall_ms=500 duration_ms=[0-9]+$' "$tmp/over" \
    || fail "an over-budget run omitted its budget result: $(cat "$tmp/over")"
  summary_duration=$(awk '/^FM_TEST_SUMMARY / { for (i=1;i<=NF;i++) if ($i ~ /^duration_ms=/) { sub(/^duration_ms=/, "", $i); print $i } }' "$tmp/over")
  budget_duration=$(awk '/^FM_TEST_BUDGET / { for (i=1;i<=NF;i++) if ($i ~ /^duration_ms=/) { sub(/^duration_ms=/, "", $i); print $i } }' "$tmp/over")
  # The executor's summary measures the suite; the budget measures the whole
  # invocation around it, so it can never be the smaller of the two.
  [ -n "$summary_duration" ] && [ "$budget_duration" -ge "$summary_duration" ] \
    || fail "budget verdict measured less than the suite summary: $(cat "$tmp/over")"

  # A malformed budget is refused rather than silently ignored.
  set +e
  "$runner" --max-wall-ms 0 "$fast" >"$tmp/bad" 2>"$tmp/bad.err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--max-wall-ms 0 must be refused (exit 2), got $rc"
  set +e
  "$runner" --max-wall-ms nope "$fast" >"$tmp/bad2" 2>"$tmp/bad2.err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--max-wall-ms with a non-number must be refused (exit 2), got $rc"

  rm -rf "$tmp"
  pass "--max-wall-ms fails an over-budget run and refuses a malformed budget"
}

# Deadline feasibility: every CI lane's budgeted schedule must fit the job
# ceiling tier it runs under, and a test whose budget cannot fit is refused by
# the coverage guard rather than discovered as a red CI timeout.
test_coverage_guard_proves_lane_deadlines() {
  local out tmp rc lane
  out=$("$RUNNER" --check-coverage) || fail "coverage guard failed: $out"
  for lane in portable-parallel-1 portable-parallel-2 portable-serial-1of19 real-herdr-gated-2of2 hc; do
    printf '%s\n' "$out" | grep -Eq "^FM_TEST_DEADLINE lane=$lane ceiling_secs=[0-9]+ need_secs=[0-9]+ margin_secs=[0-9]+\$" \
      || fail "coverage guard did not prove the $lane deadline: $out"
  done
  [ "$("$RUNNER" --lane-ceiling-secs portable-serial-3of19)" = 2700 ] || fail "serial lanes must use the heavy tier"
  [ "$("$RUNNER" --lane-ceiling-secs real-herdr-gated-1of2)" = 1800 ] || fail "Herdr lanes must use the normal tier"
  [ "$("$RUNNER" --lane-ceiling-secs hc)" = 1800 ] || fail "the herdr-core lane must use the normal tier"
  if "$RUNNER" --lane-ceiling-secs not-a-lane >/dev/null 2>&1; then
    fail "an unknown lane must have no ceiling tier"
  fi

  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-deadline.XXXXXX")
  mkdir -p "$tmp/repo/bin" "$tmp/repo/tests"
  cp "$RUNNER" "$tmp/repo/bin/fm-test-run.sh"
  cp "$DEADLINES_LIB" "$tmp/repo/bin/fm-ci-deadlines.sh"
  cp "$ROOT"/tests/*.test.sh "$tmp/repo/tests/"
  # One serial suite measured at 40 minutes cannot fit any tier once its 2x
  # budget is reserved, even alone in its shard.
  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "tests/fm-watch-arm.test.sh" { $2 = 2400000 } { print }' \
    "$ROOT/tests/fm-test-ci-timings.tsv" > "$tmp/repo/tests/fm-test-ci-timings.tsv"
  chmod +x "$tmp/repo/bin/fm-test-run.sh"
  set +e
  "$tmp/repo/bin/fm-test-run.sh" --check-coverage >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "coverage guard accepted a lane whose budgeted schedule exceeds its ceiling"
  grep -q 'needs [0-9]*s of budgeted schedule and reserves but its ceiling is 2700s' "$tmp/err" \
    || fail "coverage guard did not name the infeasible lane: $(cat "$tmp/err")"
  rm -rf "$tmp"
  pass "coverage guard proves every CI lane's deadline and refuses an infeasible one"
}

# Scheduling fixture body: each script records its begin and end with a
# sub-second clock into $FM_TEST_ENV_SCHED_LOG, so a test reads the real
# execution overlap instead of the runner's replayed, per-script output order.
write_overlap_fixture() { # <path>
  cat >"$1" <<'SH'
#!/usr/bin/env bash
name=${0##*/}
python3 -c 'import sys, time; print("begin", sys.argv[1], repr(time.time()))' "$name" >>"$FM_TEST_ENV_SCHED_LOG"
sleep 1
python3 -c 'import sys, time; print("end", sys.argv[1], repr(time.time()))' "$name" >>"$FM_TEST_ENV_SCHED_LOG"
echo "ok - scheduling fixture"
SH
  chmod +x "$1"
}

# Print the begin/end sequence of an overlap log in time order, comma-joined.
overlap_shape() { # <log> [count]
  python3 - "$1" "${2:-0}" <<'PY'
import sys
rows = sorted((float(t), kind) for kind, _name, t in (line.split() for line in open(sys.argv[1])))
kinds = [kind for _t, kind in rows]
count = int(sys.argv[2])
print(",".join(kinds[:count] if count else kinds))
PY
}

# Print the resolved worker count a timing artifact's selection recorded.
artifact_jobs() { # <artifact>
  python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["selection"].split(";")[-1])' "$1"
}

expected_automatic_jobs() {
  local n
  n=$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)
  case "$n" in
    ''|*[!0-9]*) n=1 ;;
  esac
  [ "$n" -le 4 ] || n=4
  [ "$n" -ge 1 ] || n=1
  printf '%s\n' "$n"
}

# Allowance, in whole seconds, the executor granted one script's attempt: the
# span from its start to the earliest deadline bounding it.
artifact_allowance_secs() { # <artifact> <script>
  python3 - "$1" "$2" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
row = next(row for row in doc["scripts"] if row["path"] == sys.argv[2])
started = next(item for item in row["events"] if item["name"] == "started")
print(started["allowance_ms"] // 1000)
PY
}

test_changed_uses_bounded_automatic_concurrency() {
  local tmp repo script parallel_shape serial_shape expected_jobs bound_repo allowance
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-changed-consent.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  for script in fm-backend-herdr-smoke.test.sh fm-daemon.test.sh fm-pi-watch-extension.test.sh; do
    write_overlap_fixture "$repo/tests/$script"
    printf '# shared-probe-lib.sh\n' >>"$repo/tests/$script"
  done
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm fixtures
  printf '\n' >>"$repo/bin/shared-probe-lib.sh"

  (cd "$repo" && FM_TEST_ENV_SCHED_LOG="$tmp/parallel.log" \
    bin/fm-test-run.sh --changed --base HEAD --json "$tmp/parallel.json") \
    >"$tmp/parallel.out" 2>"$tmp/parallel.err" \
    || fail "default changed fixture run failed: $(cat "$tmp/parallel.err")"
  expected_jobs=$(expected_automatic_jobs)
  [ "$(artifact_jobs "$tmp/parallel.json")" = "jobs=$expected_jobs" ] \
    || fail "plain --changed did not resolve $expected_jobs automatic workers: $(artifact_jobs "$tmp/parallel.json")"
  if [ "$expected_jobs" -gt 1 ]; then
    parallel_shape=$(overlap_shape "$tmp/parallel.log" 2)
    [ "$parallel_shape" = begin,begin ] \
      || fail "plain --changed did not use bounded concurrent scheduling: $parallel_shape"
  fi

  (cd "$repo" && FM_TEST_ENV_SCHED_LOG="$tmp/serial.log" \
    bin/fm-test-run.sh --changed --base HEAD --jobs 1 --json "$tmp/serial.json") \
    >"$tmp/serial.out" 2>"$tmp/serial.err" \
    || fail "explicit serial changed fixture run failed: $(cat "$tmp/serial.err")"
  serial_shape=$(overlap_shape "$tmp/serial.log")
  [ "$serial_shape" = begin,end,begin,end,begin,end ] \
    || fail "explicit --jobs 1 did not force serial execution: $serial_shape"
  [ "$(artifact_jobs "$tmp/serial.json")" = jobs=1 ] \
    || fail "explicit serial run did not record jobs=1: $(artifact_jobs "$tmp/serial.json")"

  # A single unproven changed script still gets the automatic 1500s bound. The
  # fixture's measured weight is large enough that the run's own deadline
  # budget would allow more, so the granted allowance shows the bound applied.
  bound_repo="$tmp/bound-repo"
  script=tests/fm-calm-pi-extension.test.sh
  mkdir -p "$bound_repo/bin" "$bound_repo/tests"
  cp "$RUNNER" "$bound_repo/bin/fm-test-run.sh"
  cp "$SUPERVISOR" "$bound_repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$bound_repo/bin/fm-ci-deadlines.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$bound_repo/tests/"
  printf 'path\tms\n%s\t1800000\n' "$script" >"$bound_repo/tests/fm-test-ci-timings.tsv"
  printf '#!/usr/bin/env bash\necho "ok - bounded changed fixture"\n' >"$bound_repo/$script"
  chmod +x "$bound_repo/bin/fm-test-run.sh" "$bound_repo/bin/fm-test-supervisor.py" "$bound_repo/$script"
  git -C "$bound_repo" init -q
  git -C "$bound_repo" add .
  git -C "$bound_repo" -c user.name=test -c user.email=test@example.invalid commit -qm baseline
  printf '\n' >>"$bound_repo/$script"
  (cd "$bound_repo" && bin/fm-test-run.sh --changed --base HEAD --json "$tmp/bound.json") \
    >"$tmp/bound.out" 2>"$tmp/bound.err" \
    || fail "single changed script failed: $(cat "$tmp/bound.err")"
  allowance=$(artifact_allowance_secs "$tmp/bound.json" "$script")
  [ "$allowance" -eq 1500 ] \
    || fail "single unproven changed script did not receive the automatic 1500s bound, got ${allowance}s"
  (cd "$bound_repo" && bin/fm-test-run.sh "$script" --json "$tmp/named.json") \
    >"$tmp/named.out" 2>"$tmp/named.err" \
    || fail "named script failed: $(cat "$tmp/named.err")"
  allowance=$(artifact_allowance_secs "$tmp/named.json" "$script")
  [ "$allowance" -gt 1500 ] \
    || fail "a named script took the --changed automatic bound, got ${allowance}s"

  rm -rf "$tmp"
  pass "changed defaults to bounded automatic scheduling with serial override"
}

test_changed_bound_gives_slow_watcher_suites_headroom() {
  local tmp repo script allowance budget
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-watch-bound.XXXXXX")
  repo="$tmp/repo"
  script=tests/fm-watch-triage.test.sh
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$SUPERVISOR" "$repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$ROOT/tests/fm-test-ci-timings.tsv" "$repo/tests/"
  printf '#!/usr/bin/env bash\necho "ok - healthy but slow watcher suite"\n' >"$repo/$script"
  chmod +x "$repo/bin/fm-test-run.sh" "$repo/bin/fm-test-supervisor.py" "$repo/$script"
  git -C "$repo" init -q
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm baseline
  printf '\n' >>"$repo/$script"
  (cd "$repo" && bin/fm-test-run.sh --changed --base HEAD --json "$tmp/out.json") >"$tmp/out" 2>"$tmp/err" \
    || fail "healthy changed watcher script must pass: $(cat "$tmp/out" "$tmp/err")"
  allowance=$(artifact_allowance_secs "$tmp/out.json" "$script")
  # The slowest measured suite needs its whole duration budget (2x its
  # committed hint plus 10s) inside the automatic bound.
  budget=$(awk -F '\t' -v s="$script" '$1 == s { print int($2 * 2 / 1000) + 10 }' "$ROOT/tests/fm-test-ci-timings.tsv")
  [ -n "$budget" ] || fail "$script has no committed duration hint"
  [ "$allowance" -ge "$budget" ] \
    || fail "automatic --changed allowance for $script (${allowance}s) is below its ${budget}s duration budget"
  [ "$allowance" -le 1500 ] \
    || fail "automatic --changed allowance for $script exceeds the 1500s bound, got ${allowance}s"
  rm -rf "$tmp"
  pass "the automatic --changed bound gives the slow watcher suite its full duration budget"
}

test_script_list_uses_bounded_automatic_concurrency() {
  local tmp repo script parallel_shape serial_shape mixed_shape expected_jobs
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-script-list.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  # fm-cd-pretool-check and fm-pr-merge are individually proven isolated;
  # fm-backend-orca is not, so it must still land in the serial tail.
  for script in fm-cd-pretool-check.test.sh fm-pr-merge.test.sh fm-backend-orca.test.sh; do
    write_overlap_fixture "$repo/tests/$script"
  done
  expected_jobs=$(expected_automatic_jobs)

  (cd "$repo" && FM_TEST_ENV_SCHED_LOG="$tmp/parallel.log" \
    bin/fm-test-run.sh tests/fm-cd-pretool-check.test.sh tests/fm-pr-merge.test.sh \
      --json "$tmp/parallel.json") >"$tmp/parallel.out" 2>"$tmp/parallel.err" \
    || fail "default script-list run failed: $(cat "$tmp/parallel.err")"
  [ "$(artifact_jobs "$tmp/parallel.json")" = "jobs=$expected_jobs" ] \
    || fail "a plain script list did not resolve $expected_jobs workers: $(artifact_jobs "$tmp/parallel.json")"
  if [ "$expected_jobs" -gt 1 ]; then
    parallel_shape=$(overlap_shape "$tmp/parallel.log")
    [ "$parallel_shape" = begin,begin,end,end ] \
      || fail "a plain script list did not use bounded concurrent scheduling: $parallel_shape"
  fi

  (cd "$repo" && FM_TEST_ENV_SCHED_LOG="$tmp/serial.log" \
    bin/fm-test-run.sh tests/fm-cd-pretool-check.test.sh tests/fm-pr-merge.test.sh \
      --jobs 1 --json "$tmp/serial.json") >"$tmp/serial.out" 2>"$tmp/serial.err" \
    || fail "explicit serial script-list run failed: $(cat "$tmp/serial.err")"
  serial_shape=$(overlap_shape "$tmp/serial.log")
  [ "$serial_shape" = begin,end,begin,end ] \
    || fail "explicit --jobs 1 did not force a serial script list: $serial_shape"
  [ "$(artifact_jobs "$tmp/serial.json")" = jobs=1 ] \
    || fail "explicit serial script list did not record jobs=1: $(artifact_jobs "$tmp/serial.json")"

  # An unproven script in the list is scheduled around, never refused and never
  # run beside another script.
  (cd "$repo" && FM_TEST_ENV_SCHED_LOG="$tmp/mixed.log" \
    bin/fm-test-run.sh tests/fm-cd-pretool-check.test.sh tests/fm-pr-merge.test.sh \
      tests/fm-backend-orca.test.sh) >"$tmp/mixed.out" 2>"$tmp/mixed.err" \
    || fail "mixed proven/unproven script list failed: $(cat "$tmp/mixed.err")"
  if [ "$expected_jobs" -gt 1 ]; then
    mixed_shape=$(overlap_shape "$tmp/mixed.log")
    [ "$mixed_shape" = begin,begin,end,end,begin,end ] \
      || fail "an unproven script was not kept in the serial tail: $mixed_shape"
  fi
  python3 - "$tmp/mixed.log" <<'PY' || fail "the unproven script did not run last: $(cat "$tmp/mixed.log")"
import sys
rows = sorted((float(t), kind, name) for kind, name, t in (line.split() for line in open(sys.argv[1])))
assert rows[-2][1:] == ("begin", "fm-backend-orca.test.sh"), rows
PY

  rm -rf "$tmp"
  pass "a plain script list defaults to bounded automatic concurrency with an unproven serial tail"
}

test_concurrent_runs_are_ordered_longest_first() {
  local tmp repo script
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-order.XXXXXX")
  repo="$tmp/repo"
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$SUPERVISOR" "$repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  chmod +x "$repo/bin/fm-test-run.sh" "$repo/bin/fm-test-supervisor.py"
  printf 'path\tms\ntests/fm-session-lock-ancestry.test.sh\t1000\ntests/fm-task-inbox.test.sh\t90000\n' \
    >"$repo/tests/fm-test-ci-timings.tsv"
  for script in fm-session-lock-ancestry.test.sh fm-task-inbox.test.sh; do
    printf '#!/usr/bin/env bash\necho "ok - ordering fixture"\n' >"$repo/tests/$script"
    chmod +x "$repo/tests/$script"
  done
  (cd "$repo" && bin/fm-test-run.sh --jobs 2 \
    tests/fm-session-lock-ancestry.test.sh tests/fm-task-inbox.test.sh --json "$tmp/out.json") \
    >"$tmp/out" 2>"$tmp/err" || fail "ordering fixture failed: $(cat "$tmp/err")"
  # The executor launches in its planned order, so the planned inventory is the
  # schedule the workers were handed.
  python3 - "$tmp/out.json" <<'PY' || fail "concurrent run did not start the longest script first: $(cat "$tmp/out")"
import json, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
planned = [row["path"] for row in doc["planned"]]
assert planned == ["tests/fm-task-inbox.test.sh", "tests/fm-session-lock-ancestry.test.sh"], planned
PY
  rm -rf "$tmp"
  pass "a concurrent run starts the longest-hint script first"
}

test_windows_posix_mode_emulation_does_not_fail_parallel_runs() {
  local tmp repo fakebin real_stat out rc script
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-windows-modes.XXXXXX")
  repo="$tmp/repo"
  fakebin="$tmp/fakebin"
  real_stat=$(command -v stat)
  init_changed_fixture_repo "$repo"
  mkdir -p "$fakebin"
  # A native-Windows Bash layer reports synthetic POSIX modes through stat.
  # Upstream's shell runner exempted that host from its worker-root mode check;
  # the credential-domain executor has no such check to exempt, because it
  # creates each private root itself. A run under that emulation must still
  # pass, and each child must still get its own kernel-0700 TMPDIR.
  cat >"$fakebin/stat" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = -c ] && [ "${2:-}" = %a ]; then
  printf '%s\n' 755
  exit 0
fi
exec "$FM_TEST_ENV_REAL_STAT" "$@"
SH
  chmod +x "$fakebin/stat"
  for script in fm-cd-pretool-check.test.sh fm-pr-merge.test.sh; do
    cat >"$repo/tests/$script" <<'SH'
#!/usr/bin/env bash
emulated=$(stat -c %a "$TMPDIR")
[ "$emulated" = 755 ] || { echo "not ok - the emulated stat did not reach the child: $emulated"; exit 1; }
mode=$(python3 -c 'import os, stat; print(oct(stat.S_IMODE(os.stat(os.environ["TMPDIR"]).st_mode)))')
[ "$mode" = 0o700 ] || { echo "not ok - private TMPDIR mode is $mode"; exit 1; }
printf '%s\n' "$TMPDIR" >>"$FM_TEST_ENV_TMPDIR_LOG"
echo "ok - private TMPDIR is 0700"
SH
    chmod +x "$repo/tests/$script"
  done
  set +e
  out=$(cd "$repo" && PATH="$fakebin:$PATH" FM_TEST_ENV_REAL_STAT="$real_stat" \
    FM_TEST_ENV_TMPDIR_LOG="$tmp/tmpdirs" \
    bin/fm-test-run.sh --jobs 2 tests/fm-cd-pretool-check.test.sh tests/fm-pr-merge.test.sh 2>&1)
  rc=$?
  set -e
  expect_code 0 "$rc" "POSIX-mode emulation"
  assert_contains "$out" "FM_TEST_SUMMARY total=2 failed=0" \
    "mode emulation did not complete both parallel scripts"
  [ "$(LC_ALL=C sort -u "$tmp/tmpdirs" | wc -l | tr -d ' ')" = 2 ] \
    || fail "parallel children did not get distinct private TMPDIRs: $(cat "$tmp/tmpdirs")"
  rm -rf "$tmp"
  pass "emulated POSIX modes never fail a parallel run, and each private root stays 0700"
}

test_per_script_timeout_bounds_a_hang() {
  local tmp repo runner hang rc began ended grandchild_pid grandchild waited
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-hang.XXXXXX")
  repo="$tmp/repo"
  runner="$repo/bin/fm-test-run.sh"
  hang=tests/fm-hang-fixture.test.sh
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$runner"
  cp "$SUPERVISOR" "$repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  grandchild_pid="$tmp/grandchild.pid"
  cat >"$repo/$hang" <<'SH'
#!/usr/bin/env bash
echo "ok - fixture is about to hang"
sh -c 'trap "" TERM; echo $$ >"$1"; sleep 600' _ "$FM_TEST_ENV_GRANDCHILD_PID" &
sleep 600
SH
  chmod +x "$runner" "$repo/bin/fm-test-supervisor.py" "$repo/$hang"

  began=$(date +%s)
  set +e
  FM_TEST_ENV_GRANDCHILD_PID="$grandchild_pid" \
    "$runner" --per-script-timeout-secs 3 "$hang" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  ended=$(date +%s)

  [ "$rc" -ne 0 ] || fail "a terminated script must fail the run: $(cat "$tmp/out")"
  [ "$((ended - began))" -lt 120 ] \
    || fail "the per-script bound did not stop a 600s hang (took $((ended - began))s)"
  grep -Fq 'exceeded the per-script bound' "$tmp/out" \
    || fail "the terminated script was not named: $(cat "$tmp/out")"
  grep -Eq 'FM_TEST_END .* exit=124 ' "$tmp/out" \
    || fail "a terminated script must be recorded as exit 124: $(cat "$tmp/out")"
  # The run still completes and accounts for the script, rather than dying.
  grep -Fq 'FM_TEST_SUMMARY total=1 failed=1' "$tmp/out" \
    || fail "the bounded run did not report a complete summary: $(cat "$tmp/out")"
  [ -s "$grandchild_pid" ] || fail "the hanging fixture did not record its grandchild"
  grandchild=$(cat "$grandchild_pid")
  waited=0
  while kill -0 "$grandchild" 2>/dev/null && [ "$waited" -lt 50 ]; do
    sleep 0.1
    waited=$((waited + 1))
  done
  if kill -0 "$grandchild" 2>/dev/null; then
    kill -KILL "$grandchild" 2>/dev/null || true
    fail "the timed-out script left grandchild $grandchild running"
  fi

  set +e
  "$runner" --per-script-timeout-secs nope "$hang" >"$tmp/o2" 2>"$tmp/e2"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--per-script-timeout-secs with a non-number must be refused, got $rc"

  rm -rf "$tmp"
  pass "--per-script-timeout-secs turns a hung script into a bounded failure"
}

test_herdr_ci_family_run_has_a_step_timeout() {
  # The required Herdr lane's hang tripwire is the executor's per-attempt
  # deadline inside the shard-run step, not the job cap: each attempt is bounded
  # by its enforced duration budget, and the job ceiling the executor's
  # interior deadlines derive from equals the job's timeout. A step-level
  # timeout-minutes would kill the step before the executor publishes its
  # terminal evidence, so the step must not carry one. Parse the workflow as
  # YAML so nested `with.name` artifact keys cannot masquerade as the contract.
  command -v ruby >/dev/null 2>&1 \
    || fail "ruby is required to parse .github/workflows/ci.yml as YAML"
  local json job_timeout ceiling_env lane_ceiling
  json=$(ruby -ryaml -rjson -rshellwords -e '
doc = YAML.load_file(ARGV[0])
job = doc.fetch("jobs").fetch("tests-herdr")
steps = job.fetch("steps").select { |s|
  s.is_a?(Hash) && s["run"].to_s.lines.any? { |l| (Shellwords.split(l) rescue [])[0] == "bin/fm-test-run.sh" }
}
raise "expected exactly one shard-run step, found #{steps.length}" unless steps.length == 1
step = steps.first
raise "shard-run step carries a step timeout-minutes" if step.key?("timeout-minutes")
words = Shellwords.split(step["run"].gsub("\\\n", " "))
start = words.index("bin/fm-test-run.sh")
argv = words[start..-1]
raise "shard run does not enforce duration budgets" unless argv.include?("--enforce-duration-budgets")
raise "shard run does not name a lane" unless argv.include?("--lane")
puts JSON.generate(
  "job_timeout" => job.fetch("timeout-minutes"),
  "ceiling_env" => job.fetch("env", {}).fetch("FM_CI_JOB_CEILING_SECS")
)
' "$ROOT/.github/workflows/ci.yml") \
    || fail "tests-herdr shard run is not bounded by the executor's per-attempt deadline"
  job_timeout=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["job_timeout"])' <<<"$json")
  ceiling_env=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["ceiling_env"])' <<<"$json")
  lane_ceiling=$("$RUNNER" --lane-ceiling-secs real-herdr-gated-1of2)
  [ "$((job_timeout * 60))" = "$lane_ceiling" ] \
    || fail "tests-herdr job timeout ${job_timeout}m disagrees with the runner's ${lane_ceiling}s Herdr tier"
  [ "$ceiling_env" = "$lane_ceiling" ] \
    || fail "tests-herdr FM_CI_JOB_CEILING_SECS ($ceiling_env) disagrees with its ${lane_ceiling}s tier"
  pass "Herdr CI shard run is bounded by enforced per-attempt deadlines under its tier ceiling"
}

test_jobs_admits_a_concurrent_safe_family() {
  local tmp repo rc external script
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-jobs-admit.XXXXXX")
  repo="$tmp/repo"
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$SUPERVISOR" "$repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$ROOT/tests/fm-test-ci-timings.tsv" "$repo/tests/"
  chmod +x "$repo/bin/fm-test-run.sh" "$repo/bin/fm-test-supervisor.py"
  # --list exits before the admission guard, so this has to be a real run for
  # the assertion to mean anything. Two watcher-wake-lock members exercise
  # admission and the concurrent scheduler for real.
  for script in fm-supervision-events.test.sh fm-session-lock-ancestry.test.sh; do
    write_overlap_fixture "$repo/tests/$script"
  done
  set +e
  (cd "$repo" && FM_TEST_ENV_SCHED_LOG="$tmp/admit.log" bin/fm-test-run.sh --jobs 2 \
    tests/fm-supervision-events.test.sh tests/fm-session-lock-ancestry.test.sh) \
    >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || fail "--jobs on a proven family must be admitted, got $rc: $(cat "$tmp/err") $(cat "$tmp/out")"
  grep -Fq 'FM_TEST_SUMMARY total=2 failed=0' "$tmp/out" \
    || fail "the admitted concurrent run did not report both scripts green: $(cat "$tmp/out")"
  [ "$(overlap_shape "$tmp/admit.log")" = begin,begin,end,end ] \
    || fail "the admitted family did not run concurrently: $(overlap_shape "$tmp/admit.log")"

  set +e
  (cd "$repo" && bin/fm-test-run.sh --jobs 5 tests/fm-session-lock-ancestry.test.sh) \
    >"$tmp/over-cap.out" 2>"$tmp/over-cap.err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "a family run above its proven four-worker cap must be refused, got $rc"

  external="$tmp/fm-session-lock-ancestry.test.sh"
  printf '#!/usr/bin/env bash\necho "ok - colliding external fixture"\n' >"$external"
  chmod +x "$external"
  set +e
  (cd "$repo" && bin/fm-test-run.sh --jobs 2 "$external") >"$tmp/external.out" 2>"$tmp/external.err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] \
    || fail "an external script colliding with a proven family member must be refused, got $rc"
  rm -rf "$tmp"
  pass "--jobs admits and schedules a family with a recorded concurrent proof"
}

test_family_proofs_run_in_separate_concurrent_phases() {
  local tmp repo script
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-family-phases.XXXXXX")
  repo="$tmp/repo"
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$SUPERVISOR" "$repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$ROOT/tests/fm-test-ci-timings.tsv" "$repo/tests/"
  chmod +x "$repo/bin/fm-test-run.sh" "$repo/bin/fm-test-supervisor.py"
  for script in \
    fm-calm-pi-extension.test.sh fm-vendor-auth-probe.test.sh \
    fm-pr-check-security.test.sh fm-teardown.test.sh; do
    write_overlap_fixture "$repo/tests/$script"
  done

  (cd "$repo" && FM_TEST_ENV_SCHED_LOG="$tmp/phases.log" bin/fm-test-run.sh \
      tests/fm-pr-check-security.test.sh tests/fm-calm-pi-extension.test.sh \
      tests/fm-teardown.test.sh tests/fm-vendor-auth-probe.test.sh --jobs 4) \
    >"$tmp/out" 2>"$tmp/err" \
    || fail "cross-family phase fixture failed: $(cat "$tmp/err")"

  python3 - "$tmp/phases.log" <<'PY' \
    || fail "family-proof scripts from different families overlapped: $(cat "$tmp/phases.log")"
import sys
family = {
    "fm-calm-pi-extension.test.sh": "pure-contract-unit",
    "fm-vendor-auth-probe.test.sh": "pure-contract-unit",
    "fm-pr-check-security.test.sh": "pr-forge",
    "fm-teardown.test.sh": "pr-forge",
}
rows = sorted((float(t), kind, name) for kind, name, t in (line.split() for line in open(sys.argv[1])))
active = set()
overlap = {"pure-contract-unit": False, "pr-forge": False}
for _t, kind, name in rows:
    if kind == "begin":
        assert all(family[other] == family[name] for other in active), (active, name)
        active.add(name)
        if len(active) > 1:
            overlap[family[name]] = True
    else:
        active.discard(name)
assert not active, active
assert all(overlap.values()), overlap
PY

  rm -rf "$tmp"
  pass "family proofs run concurrently only within separate family phases"
}

test_unmapped_new_test_never_inherits_family_concurrency() {
  local tmp repo rc script
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-unmapped.XXXXXX")
  repo="$tmp/repo"
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$SUPERVISOR" "$repo/bin/fm-test-supervisor.py"
  cp "$DEADLINES_LIB" "$repo/bin/fm-ci-deadlines.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  chmod +x "$repo/bin/fm-test-run.sh" "$repo/bin/fm-test-supervisor.py"
  # Two members of the proven residual family, plus a test basename the family
  # map has never seen - the shape of any test added tomorrow.
  for script in fm-procevent.test.sh fm-quota-choose.test.sh fm-zz-unmapped-fixture.test.sh; do
    printf '#!/usr/bin/env bash\necho "ok - %s fixture"\n' "$script" >"$repo/tests/$script"
    chmod +x "$repo/tests/$script"
  done

  set +e
  (cd "$repo" && bin/fm-test-run.sh --jobs 2 \
    tests/fm-procevent.test.sh tests/fm-quota-choose.test.sh) \
    >"$tmp/family.out" 2>"$tmp/family.err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] \
    || fail "two members of the proven residual family must be admitted, got $rc: $(cat "$tmp/family.err")"
  grep -Fq 'FM_TEST_SUMMARY total=2 failed=0' "$tmp/family.out" \
    || fail "the admitted residual-family run did not report both scripts green: $(cat "$tmp/family.out")"

  set +e
  (cd "$repo" && bin/fm-test-run.sh --jobs 2 \
    tests/fm-procevent.test.sh tests/fm-zz-unmapped-fixture.test.sh) \
    >"$tmp/unmapped.out" 2>"$tmp/unmapped.err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] \
    || fail "an unclassified new test must not be admitted under --jobs, got $rc: $(cat "$tmp/unmapped.out")"
  grep -Fq 'fm-zz-unmapped-fixture.test.sh' "$tmp/unmapped.err" \
    || fail "the refusal did not name the unclassified script: $(cat "$tmp/unmapped.err")"

  # It is only concurrency that is refused: the same script still runs serially.
  set +e
  (cd "$repo" && bin/fm-test-run.sh tests/fm-zz-unmapped-fixture.test.sh) \
    >"$tmp/serial.out" 2>"$tmp/serial.err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] \
    || fail "an unclassified test must still run serially, got $rc: $(cat "$tmp/serial.err")"
  grep -Eq '^FM_TEST_BEGIN .+ family=unclassified expected_gate_skip=none$' "$tmp/serial.out" \
    || fail "the unmapped fixture did not land in the catch-all family: $(cat "$tmp/serial.out")"
  rm -rf "$tmp"
  pass "an unclassified new test stays serial while the proven residual family runs concurrently"
}

test_jobs_lists_a_portable_parallel_lane() {
  local tmp rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-jobs-parallel.XXXXXX")
  set +e
  "$RUNNER" --jobs 2 --lane portable-parallel-1 --list >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || fail "--jobs 2 --lane portable-parallel-1 --list must succeed, got $rc: $(cat "$tmp/err")"
  [ -s "$tmp/out" ] || fail "portable parallel 1 listed no scripts under --jobs 2"
  rm -rf "$tmp"
  pass "--jobs 2 is accepted on a portable parallel lane"
}

test_portable_serial_hint_coverage_is_reported_and_bounded() {
  local out serial unhinted max budget
  # Shards are packed from measured duration hints, so an unmeasured script is
  # placed on a guess. Enough of them and the partition still looks balanced by
  # script count while one shard carries far more real work than another and
  # reaches its CI job cap. The coverage guard therefore reports the unmeasured
  # share and refuses past its bound; assert that contract is live rather than
  # trusting the hint table to stay fresh on its own.
  out=$("$RUNNER" --check-coverage)
  assert_contains "$out" "serial_unhinted=" "coverage guard must report the unmeasured serial share"
  serial=$(printf '%s\n' "$out" | sed -n 's/.*[^_]serial=\([0-9][0-9]*\).*/\1/p')
  unhinted=$(printf '%s\n' "$out" | sed -n 's/.*serial_unhinted=\([0-9][0-9]*\).*/\1/p')
  [ -n "$serial" ] && [ -n "$unhinted" ] \
    || fail "coverage summary must carry numeric serial counts: $out"
  [ "$serial" -gt 0 ] || fail "portable serial lane must be non-empty, got $serial"
  [ "$unhinted" -le "$serial" ] \
    || fail "unmeasured count $unhinted exceeds the serial lane size $serial"
  # 15% is the guard's own bound; staying well inside it is what keeps the
  # balance evidence-based. Refresh from a green run's timing artifacts when
  # this trips (docs/fm-test-portable-shards.md).
  [ "$((unhinted * 100))" -le "$((serial * 15))" ] \
    || fail "$unhinted of $serial portable serial scripts lack a measured hint; refresh them"
  # A complete partition can still overflow a CI job. Assert the runner's
  # modeled packing target through its executable interface, not source hints.
  # An indivisible suite may exceed the 15-minute target when it occupies a
  # shard alone; the guard still refuses a multi-script overflow.
  max=$(printf '%s\n' "$out" | sed -n 's/.*serial_max_ms=\([0-9][0-9]*\).*/\1/p')
  budget=$(printf '%s\n' "$out" | sed -n 's/.*serial_budget_ms=\([0-9][0-9]*\).*/\1/p')
  [ -n "$max" ] && [ -n "$budget" ] \
    || fail "coverage summary must carry serial packing and budget: $out"
  [ "$budget" -eq 900000 ] || fail "packing target must be fifteen minutes, got $budget"
  [ "$max" -gt 0 ] || fail "largest serial shard packed ${max}ms"
  pass "coverage guard bounds the unmeasured share and serial packing within fifteen minutes"
}

test_gate_skip_reason_is_recorded() {
  local tmp skip_f out json
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-skipreason.XXXXXX")
  skip_f="$tmp/skip.test.sh"
  out="$tmp/out.txt"
  json="$tmp/timing.json"
  cat >"$skip_f" <<'SH'
#!/usr/bin/env bash
echo "skip: live: fmnosuchharness absent"
exit 0
SH
  chmod +x "$skip_f"
  "$RUNNER" --json "$json" "$skip_f" >"$out" 2>"$tmp/err.txt" \
    || fail "a capability skip must still exit 0 from the runner"
  grep -q 'live: fmnosuchharness absent' "$tmp/err.txt" \
    || fail "the runner log must name what this host could not exercise: $(cat "$tmp/err.txt")"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
record = doc["scripts"][0]
assert record["gate_skip"] is True, record
assert record["gate_skip_reason"] == "live: fmnosuchharness absent", record
' "$json" || { rm -rf "$tmp"; fail "the timing artifact must carry the skip reason"; }
  rm -rf "$tmp"
  pass "a gate skip records why it skipped"
}

test_a_run_that_ran_records_no_skip_reason() {
  local tmp ran_f json
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-ranreason.XXXXXX")
  ran_f="$tmp/ran.test.sh"
  json="$tmp/timing.json"
  cat >"$ran_f" <<'SH'
#!/usr/bin/env bash
echo "ok - ran"
exit 0
SH
  chmod +x "$ran_f"
  "$RUNNER" --json "$json" "$ran_f" >"$tmp/out.txt" 2>&1 \
    || fail "a passing fixture must exit 0 from the runner"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
record = doc["scripts"][0]
assert record["gate_skip"] is False, record
assert record["gate_skip_reason"] == "", record
' "$json" || { rm -rf "$tmp"; fail "a script that ran must carry an empty skip reason"; }
  rm -rf "$tmp"
  pass "a script that actually ran records no skip reason"
}

test_ci_budget_warn_annotates_over_budget_lanes_without_failing() {
  local tmp out rc
  tmp=$(fm_test_tmproot fm-ci-budget-warn)
  cat >"$tmp/aggregate.json" <<'JSON'
{
  "kind": "aggregate",
  "lanes": [
    {"selection": "lane=portable-serial-1of18;fail-on-gate-skip=1", "summary": {"duration_ms": 1200000}},
    {"selection": "lane=portable-parallel-1", "summary": {"duration_ms": 1199999}}
  ]
}
JSON
  mkdir -p "$tmp/lint"
  printf 'partition\t2\nwall_seconds\t1200\n' >"$tmp/lint/partition-2.tsv"
  printf 'partition\t1\nwall_seconds\t1199\n' >"$tmp/lint/partition-1.tsv"

  rc=0
  out=$(GITHUB_ACTIONS=true bash "$ROOT/bin/fm-ci-budget-warn.sh" \
    "$tmp/aggregate.json" "$tmp/lint" 2>"$tmp/err") || rc=$?
  [ "$rc" -eq 0 ] || fail "budget warn must not fail, got $rc"$'\n'"$out"$'\n'"$(cat "$tmp/err")"
  assert_contains "$out" "::warning title=CI budget::lane portable-serial-1of18 command time was 20.0 minutes, above the 20-minute healthy budget" \
    "over-budget lane did not emit a GitHub warning annotation"
  printf '%s\n' "$out" | grep -q 'fail-on-gate-skip' \
    && fail "budget warning printed runner flags instead of the lane name"$'\n'"$out"
  assert_contains "$out" "::warning title=CI budget::lint partition 2 command time was 20.0 minutes, above the 20-minute healthy budget" \
    "over-budget lint partition did not emit a GitHub warning annotation"
  printf '%s\n' "$out" | grep -q 'portable-parallel-1' \
    && fail "a lane one millisecond under budget was warned"
  printf '%s\n' "$out" | grep -q 'lint partition 1' \
    && fail "a lint partition under budget was warned"

  rc=0
  out=$(GITHUB_ACTIONS=true bash "$ROOT/bin/fm-ci-budget-warn.sh" \
    "$tmp/missing.json" 2>"$tmp/missing.err") || rc=$?
  [ "$rc" -eq 0 ] || fail "missing aggregate must still exit 0, got $rc"
  assert_contains "$out" "::warning title=CI budget::no aggregate timing JSON" \
    "missing aggregate did not warn"
  pass "budget warn annotates 20-minute overruns and never fails the job"
}


ALL_TESTS=(
  test_list_all_exact_suite_coverage
  test_family_selection
  test_single_script_selection
  test_changed_file_selection_is_conservative
  test_changed_dependency_selection_and_unmapped_failure
  test_empty_selection_emits_summary
  test_timing_markers_and_json
  test_aggregate_exit_behavior
  test_gate_skip_accounting
  test_fail_on_gate_skip_token
  test_exclude_family
  test_portable_shard_union_and_coverage_guard
  test_portable_serial_shards_partition_the_serial_lane
  test_portable_serial_shard_lane_refusals
  test_real_herdr_shards_partition_the_family
  test_real_herdr_shard_lane_refusals
  test_real_herdr_lane_shares_only_runner_runtime
  test_jobs_requires_proven_isolated
  test_jobs_parallel_scheduler_and_failure_propagation
  test_default_changed_and_portable_selection
  test_mixed_complete_scheduler_exact_once_and_failures
  test_timeout_then_remaining_exact_once
  test_warn_budget_overrun_completes
  test_interruption_and_atomic_evidence
  test_uncatchable_interruption_is_incomplete_red
  test_concurrent_atomic_polling_across_parallel_transitions
  test_required_unsupported_refuses_before_execution
  test_required_containment_ambiguity_terminalizes
  test_linux_inventory_skips_pids_reaped_mid_read
  test_required_public_runner_leased_uid
  test_privileged_artifact_rejects_intermediate_symlink
  test_required_platform_qualification
  test_environment_isolation_in_serial_and_parallel_children
  test_duration_budget_warns_and_ci_enforces
  test_aggregate_json
  test_aggregate_from_ci_artifacts_uses_newest_rerun_attempt
  test_coverage_guard_proves_lane_deadlines
  test_task_marker_refuses_the_primary_checkout
  test_changed_runner_surfaces_select_their_family
  test_shell_line_ending_policy_selects_runner_contract
  test_changed_remote_inheritance_selects_generation_contract
  test_changed_bin_reference_selects_per_script_not_per_family
  test_live_guards_expect_a_capability_skip_class
  test_tern_family_selection
  test_list_scheduled_proven_isolated_uses_serial_weights
  test_list_scheduled_non_lane_selections_use_serial_weights
  test_portable_parallel_lanes_stay_duration_balanced
  test_portable_serial_packing_budget_boundary
  test_changed_shared_fixture_selects_its_readers
  test_changed_t3_sources_select_their_readers
  test_max_wall_ms_is_a_result_not_advice
  test_changed_uses_bounded_automatic_concurrency
  test_changed_bound_gives_slow_watcher_suites_headroom
  test_script_list_uses_bounded_automatic_concurrency
  test_concurrent_runs_are_ordered_longest_first
  test_gate_skip_reason_is_recorded
  test_a_run_that_ran_records_no_skip_reason
  test_windows_posix_mode_emulation_does_not_fail_parallel_runs
  test_per_script_timeout_bounds_a_hang
  test_ci_budget_warn_annotates_over_budget_lanes_without_failing
  test_herdr_ci_family_run_has_a_step_timeout
  test_jobs_lists_a_portable_parallel_lane
  test_jobs_admits_a_concurrent_safe_family
  test_family_proofs_run_in_separate_concurrent_phases
  test_unmapped_new_test_never_inherits_family_concurrency
  test_portable_serial_hint_coverage_is_reported_and_bounded
)

# Optional targeted subset: FM_TEST_RUN_ONLY="test_a test_b" runs only those,
# used by the cross-platform executor-behavior CI job to exercise the privileged
# executor paths on both required platforms. Unset runs the whole file.
if [ -n "${FM_TEST_RUN_ONLY:-}" ]; then
  for fn in $FM_TEST_RUN_ONLY; do
    declare -F "$fn" >/dev/null || fail "FM_TEST_RUN_ONLY names an unknown test: $fn"
    "$fn"
  done
else
  for fn in "${ALL_TESTS[@]}"; do
    "$fn"
  done
fi
