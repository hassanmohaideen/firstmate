#!/usr/bin/env bash
# fm-ci-deadlines.sh - single owner of the CI test-job deadline budget.
#
# Both sourced and executed.
#
# Executed:  bin/fm-ci-deadlines.sh [t0_epoch] >> "$GITHUB_ENV"
#     Prints the five FM_TEST_*_EPOCH assignments a deadline-consuming test job
#     exports so bin/fm-test-run.sh and the credential-domain executor share one
#     absolute schedule. With no argument it reads FM_TEST_JOB_T0_EPOCH (the T0
#     a job anchors before checkout) and falls back to the current second.
#
# Sourced:   defines FM_CI_DEADLINE_OFFSET_{ORDINARY,TERMINAL,CLEANUP,CEILING},
#     FM_CI_DEADLINE_RESERVE_{ORDINARY,TERMINAL,CLEANUP}, fm_ci_deadline_offsets,
#     and fm_ci_deadline_env, so bin/fm-test-run.sh derives its local-run
#     defaults from the same constants instead of re-hardcoding them, and so
#     tests can assert the schedule without scraping this file.
#
# Job ceiling: FM_CI_JOB_CEILING_SECS (default 600) is the job's outer hard cap
# in seconds and must equal that job's `timeout-minutes` times 60. Each CI lane
# sets its own tier; bin/fm-test-run.sh --lane-ceiling-secs owns the per-lane
# value and its coverage guard proves every lane's schedule fits it. A ceiling
# below FM_CI_DEADLINE_MIN_CEILING (300) or a non-integer value is refused.
#
# timeout-minutes is the outer guillotine: it fails a hung job RED, but it
# kills mid-step and loses cleanup and evidence. The interior deadlines are
# fixed reserves below the ceiling, so they are the graceful inner bounds - the
# executor terminalizes a hung test as a RED incomplete result at its own
# per-test deadline, and these job deadlines reserve time to finish
# publications, drop credentials, and upload evidence before the guillotine
# falls:
#
#     ordinary  ceiling-120s  stop scheduling / running ordinary test work
#     terminal  ceiling-100s  finish terminal publications
#     cleanup   ceiling-70s   credential and process cleanup must be done
#     ceiling   ceiling       matches the job's own timeout-minutes hard cap
#
# With the default 600s ceiling that is T0+480/500/530/600.
#
# The ordinary bound sets each required serial test's per-test kill deadline
# (execution_deadline minus the time reserved for the tests still queued behind
# it). The heaviest test in a balanced serial shard runs first with its whole
# tail reserved, so it gets the least allowance of any test in the shard; that
# allowance must stay comfortably above the test's own duration budget (2x its
# measured baseline plus 10s) or ordinary CI runner variance terminalizes a
# non-regressed test RED. That is why each lane's ceiling is sized from the
# sum of its tests' budgets rather than their baselines.
#
# A single hung test therefore cannot wedge the whole job: it is bounded and
# terminalized RED at its own deadline, and these job deadlines plus
# timeout-minutes are the backstops if an entire lane overruns. A consuming job
# anchors T0 as its first step, before checkout, so the budget covers checkout
# and tool setup and not only the test run itself.

FM_CI_DEADLINE_RESERVE_ORDINARY=120
FM_CI_DEADLINE_RESERVE_TERMINAL=100
FM_CI_DEADLINE_RESERVE_CLEANUP=70
FM_CI_DEADLINE_MIN_CEILING=300

# fm_ci_deadline_offsets <ceiling_secs>
# Set the four FM_CI_DEADLINE_OFFSET_* values for a job ceiling. Returns 2 and
# changes nothing when the ceiling is not an integer of at least the minimum.
fm_ci_deadline_offsets() {
  local ceiling=$1
  case "$ceiling" in
    '' | *[!0-9]*)
      printf 'fm-ci-deadlines.sh: FM_CI_JOB_CEILING_SECS must be a whole number of seconds, got %s\n' "$ceiling" >&2
      return 2
      ;;
  esac
  if [ "$ceiling" -lt "$FM_CI_DEADLINE_MIN_CEILING" ]; then
    printf 'fm-ci-deadlines.sh: FM_CI_JOB_CEILING_SECS must be at least %s, got %s\n' \
      "$FM_CI_DEADLINE_MIN_CEILING" "$ceiling" >&2
    return 2
  fi
  FM_CI_DEADLINE_OFFSET_ORDINARY=$((ceiling - FM_CI_DEADLINE_RESERVE_ORDINARY))
  FM_CI_DEADLINE_OFFSET_TERMINAL=$((ceiling - FM_CI_DEADLINE_RESERVE_TERMINAL))
  FM_CI_DEADLINE_OFFSET_CLEANUP=$((ceiling - FM_CI_DEADLINE_RESERVE_CLEANUP))
  FM_CI_DEADLINE_OFFSET_CEILING=$ceiling
}

# fm_ci_deadline_env <t0_epoch>
# Print the five NAME=VALUE deadline assignments for the given T0 epoch.
fm_ci_deadline_env() {
  local t0=$1
  printf 'FM_TEST_JOB_T0_EPOCH=%s\n' "$t0"
  printf 'FM_TEST_ORDINARY_DEADLINE_EPOCH=%s\n' "$((t0 + FM_CI_DEADLINE_OFFSET_ORDINARY))"
  printf 'FM_TEST_TERMINAL_DEADLINE_EPOCH=%s\n' "$((t0 + FM_CI_DEADLINE_OFFSET_TERMINAL))"
  printf 'FM_TEST_CLEANUP_DEADLINE_EPOCH=%s\n' "$((t0 + FM_CI_DEADLINE_OFFSET_CLEANUP))"
  printf 'FM_TEST_CEILING_DEADLINE_EPOCH=%s\n' "$((t0 + FM_CI_DEADLINE_OFFSET_CEILING))"
}

# Executed directly: emit the assignments. Sourced: define only, mutate nothing
# beyond these definitions.
if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  set -eu
  fm_ci_deadline_offsets "${FM_CI_JOB_CEILING_SECS:-600}" || exit 2
  t0=${1:-${FM_TEST_JOB_T0_EPOCH:-$(date +%s)}}
  case "$t0" in
    '' | *[!0-9]*)
      printf 'fm-ci-deadlines.sh: T0 epoch must be a non-negative integer, got %s\n' "$t0" >&2
      exit 2
      ;;
  esac
  fm_ci_deadline_env "$t0"
else
  fm_ci_deadline_offsets "${FM_CI_JOB_CEILING_SECS:-600}" || return 2
fi
