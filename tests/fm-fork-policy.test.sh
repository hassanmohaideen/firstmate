#!/usr/bin/env bash
# Regression tests for fork policies that an upstream merge can silently
# reverse even where the text merges cleanly: the hands-off main session and
# the independent address and roleplay axes in AGENTS.md, and the removed
# stock macOS Bash CI job with its pinned Ubuntu runners.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

AGENTS="$ROOT/AGENTS.md"
CI="$ROOT/.github/workflows/ci.yml"

test_agents_md_keeps_the_hands_off_main_session() {
  assert_grep "The main session does no hands-on work and stays responsive to the captain at all times" "$AGENTS" \
    "AGENTS.md lost the hands-off main-session rule"
  assert_grep "Delegate changes to shared tracked material to a crewmate like any other project work" "$AGENTS" \
    "AGENTS.md no longer delegates shared tracked changes"
  assert_no_grep "when the fleet is empty, firstmate may change it directly" "$AGENTS" \
    "AGENTS.md re-permits main-session edits when the fleet is empty"
  assert_no_grep "Edit it like any prompt when the fleet is empty" "$ROOT/docs/configuration.md" \
    "docs/configuration.md re-permits main-session AGENTS.md edits"
  pass "AGENTS.md keeps the hands-off main session and never re-permits direct edits"
}

test_agents_md_keeps_independent_address_and_roleplay_axes() {
  assert_grep "Direct address and roleplay are independent choices" "$AGENTS" \
    "AGENTS.md lost the independent address and roleplay axes"
  assert_grep "omit direct address when they request no title or direct address" "$AGENTS" \
    "AGENTS.md lost the no-direct-address preference"
  assert_no_grep '^- Address the user as "captain" at least once in every chat message' "$AGENTS" \
    "AGENTS.md reinstated the unconditional captain address"
  pass "AGENTS.md keeps the independent address and roleplay axes"
}

test_ci_has_no_stock_macos_bash_job() {
  assert_no_grep "macos-stock-bash" "$CI" "CI reintroduced the stock macOS Bash job"
  # The credential-domain containment matrix is the one deliberate macOS lane;
  # every other job runs on the pinned Ubuntu image.
  if grep -E '^[[:space:]]*runs-on:' "$CI" | grep -v -e 'ubuntu-24.04' -e 'matrix.os' >/dev/null; then
    fail "CI has a runner other than the pinned ubuntu-24.04"
  fi
  pass "CI keeps the stock macOS Bash job removed and every fixed runner pinned to ubuntu-24.04"
}

test_agents_md_keeps_the_hands_off_main_session
test_agents_md_keeps_independent_address_and_roleplay_axes
test_ci_has_no_stock_macos_bash_job

echo "# all fm-fork-policy tests passed"
