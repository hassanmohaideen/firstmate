#!/usr/bin/env bash
# bin/fm-ci-local.sh: builds the CI-parity tool image from ubuntu:24.04 on
# linux/amd64, runs bin/fm-test-run.sh inside it with the caller's arguments
# (defaulting to --portable) as the invoking user with the checkout mounted,
# propagates the container's exit status, refuses without Docker, and prints
# its whole header for --help.
# A fake docker on FM_CI_LOCAL_DOCKER records each invocation.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-ci-local)
FAKE="$TMP_ROOT/docker"
LOG="$TMP_ROOT/docker.log"
cat > "$FAKE" <<'EOF'
#!/usr/bin/env bash
{ printf 'CALL'; for a in "$@"; do printf ' <%s>' "${a//$'\n'/\\n}"; done; printf '\n'; } >> "$FM_FAKE_DOCKER_LOG"
[ "$1" = build ] && { printf 'STDIN '; tr '\n' ' '; printf '\n'; } >> "$FM_FAKE_DOCKER_LOG"
[ "$1" = run ] && exit "${FM_FAKE_DOCKER_RUN_STATUS:-0}"
exit 0
EOF
chmod +x "$FAKE"

run_ci_local() {
  : > "$LOG"
  FM_CI_LOCAL_DOCKER="$FAKE" FM_FAKE_DOCKER_LOG="$LOG" "$ROOT/bin/fm-ci-local.sh" "$@"
}

test_default_portable_run_matches_ci_image() {
  run_ci_local >/dev/null 2>&1 || fail "fm-ci-local: default run should succeed with a passing container"
  grep -q '^CALL <build> <--platform> <linux/amd64> <-t> <fm-ci-local:ubuntu-24.04> <->$' "$LOG" ||
    fail "fm-ci-local: expected an amd64 build of the tool image; got: $(cat "$LOG")"
  grep -q '^STDIN FROM ubuntu:24.04 ' "$LOG" ||
    fail "fm-ci-local: tool image must derive from CI's ubuntu:24.04; got: $(cat "$LOG")"
  python3 - "$LOG" <<'PY' || fail "fm-ci-local: tool image lacks an interpreter the suites require; got: $(cat "$LOG")"
import shlex, sys
recipe = next(line for line in open(sys.argv[1]) if line.startswith("STDIN "))
words = shlex.split(recipe)
first = words.index("--no-install-recommends") + 1
packages = set(words[first:words.index("&&", first)])
missing = {"bash", "git", "python3", "ruby"} - packages
assert not missing, missing
PY
  grep -q "^CALL <run> <--rm> <--platform> <linux/amd64> <--user> <$(id -u):$(id -g)> .*<-v> <$ROOT:$ROOT> .*<-w> <$ROOT> <fm-ci-local:ubuntu-24.04> <bash> <-c> .*<fm-ci-local> <--portable>\$" "$LOG" ||
    fail "fm-ci-local: expected a non-root run of the portable suite in the checkout; got: $(cat "$LOG")"
  pass "fm-ci-local: default run builds from ubuntu:24.04 amd64 and runs --portable as the caller"
}

test_arguments_pass_through() {
  run_ci_local tests/fm-brief.test.sh >/dev/null 2>&1 || fail "fm-ci-local: focused run should succeed"
  grep -q '<fm-ci-local> <tests/fm-brief.test.sh>$' "$LOG" ||
    fail "fm-ci-local: explicit arguments must replace the --portable default; got: $(cat "$LOG")"
  pass "fm-ci-local: explicit fm-test-run.sh arguments pass through unchanged"
}

test_container_status_propagates() {
  local rc=0
  FM_FAKE_DOCKER_RUN_STATUS=3 run_ci_local >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 3 ] || fail "fm-ci-local: expected container status 3, got $rc"
  pass "fm-ci-local: the container's test status is the script's exit status"
}

test_missing_docker_refuses() {
  local rc=0 err
  err=$(FM_CI_LOCAL_DOCKER="$TMP_ROOT/no-such-docker" "$ROOT/bin/fm-ci-local.sh" 2>&1 >/dev/null) || rc=$?
  [ "$rc" -ne 0 ] || fail "fm-ci-local: must refuse when docker is missing"
  case "$err" in *"is required"*) ;; *) fail "fm-ci-local: missing-docker error should name the requirement; got: $err" ;; esac
  pass "fm-ci-local: refuses with a clear error when Docker is absent"
}

test_help_shows_whole_header() {
  local out
  out=$(FM_CI_LOCAL_DOCKER="$TMP_ROOT/no-such-docker" "$ROOT/bin/fm-ci-local.sh" --help) ||
    fail "fm-ci-local: --help must succeed without Docker"
  case "$out" in *"FM_CI_LOCAL_DOCKER"*) ;; *) fail "fm-ci-local: --help must document FM_CI_LOCAL_DOCKER; got: $out" ;; esac
  case "$out" in *"set -eu"*) fail "fm-ci-local: --help must stop at the header; got: $out" ;; esac
  pass "fm-ci-local: --help prints the whole header including the Docker override"
}

test_default_portable_run_matches_ci_image
test_help_shows_whole_header
test_arguments_pass_through
test_container_status_propagates
test_missing_docker_refuses
