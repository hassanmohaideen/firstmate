#!/usr/bin/env bash
# Regression tests for fork policies that an upstream merge can silently
# reverse even where the text merges cleanly: the delegation-first, hands-off
# main session and the independent address and roleplay axes in AGENTS.md, and
# the removed stock macOS Bash CI job with its pinned Ubuntu runners.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

AGENTS="$ROOT/AGENTS.md"
CI="$ROOT/.github/workflows/ci.yml"

# The AGENTS.md and docs/configuration.md sentence checks below are deliberate
# merge-revert guards, not proof that an agent honours the policy: they fail
# loudly when an upstream sync silently restores the wording the fork removed.

test_agents_md_keeps_the_hands_off_main_session() {
  assert_grep "1. **Every piece of work goes to a crewmate, unprompted, in the turn it arrives.**" "$AGENTS" \
    "AGENTS.md no longer makes delegation to a crewmate hard rule 1"
  assert_grep "The main session stays free and responsive to the captain at all times" "$AGENTS" \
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
  command -v ruby >/dev/null 2>&1 \
    || fail "ruby is required to parse .github/workflows/ci.yml as YAML"
  local report
  # Resolve every job's runs-on over its matrix. The credential-domain
  # containment matrix is the one deliberate macOS lane; every other job runs on
  # the pinned Ubuntu image, and no job is named for or runs stock macOS Bash.
  report=$(ruby -ryaml -e '
doc = YAML.load_file(ARGV[0])
containment = "test-containment-qualification"
problems = []
doc.fetch("jobs").each do |id, job|
  runs_on = job.fetch("runs-on")
  matrix = job.dig("strategy", "matrix") || {}
  runners = if runs_on.is_a?(String) && (m = runs_on.match(/\A\$\{\{\s*matrix\.(\w+)\s*\}\}\z/))
    Array(matrix.fetch(m[1]))
  else
    Array(runs_on)
  end
  runners = runners.map(&:to_s)
  label = "#{id} #{job["name"]}"
  problems << "#{id} is named for stock macOS Bash" if label =~ /macos[-\s_]*stock|stock[-\s_]*macos|macos-stock-bash/i
  if id == containment
    problems << "#{id} lost its pinned Ubuntu lane" unless runners.include?("ubuntu-24.04")
    problems << "#{id} runs on #{runners.inspect}" unless (runners - ["ubuntu-24.04", "macos-latest"]).empty?
  else
    problems << "#{id} runs on #{runners.inspect}" unless runners == ["ubuntu-24.04"]
  end
  (job["steps"] || []).each do |step|
    next unless step.is_a?(Hash)
    problems << "#{id} runs a step under stock macOS Bash" if step["shell"].to_s =~ %r{\A/bin/bash\b}
  end
end
problems << "#{containment} job is missing" unless doc.fetch("jobs").key?(containment)
puts problems
' "$CI") || fail "could not parse .github/workflows/ci.yml as YAML"
  [ -z "$report" ] || fail "CI runner policy violated:"$'\n'"$report"
  pass "CI keeps the stock macOS Bash job removed and every non-containment job pinned to ubuntu-24.04"
}

test_agents_md_keeps_the_hands_off_main_session
test_agents_md_keeps_independent_address_and_roleplay_axes
test_ci_has_no_stock_macos_bash_job

echo "# all fm-fork-policy tests passed"
