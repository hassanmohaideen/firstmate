#!/usr/bin/env bash
# fm-test-run.sh - behavior-test selection, deterministic lane composition,
# duration inputs, credential-executor manifest construction, readable output,
# schema-v2 aggregation, and the complete-regression coverage guard.
#
# Selection modes (exactly one of: --portable, --all, --family, --changed,
# --lane, --proven-isolated, or script paths):
#   fm-test-run.sh                         (defaults to --changed --base origin/main)
#   fm-test-run.sh --portable              (complete local portable regression)
#   fm-test-run.sh --all                   (complete regression including real Herdr)
#   fm-test-run.sh --family <name>
#   fm-test-run.sh --changed [--base <git-ref>]
#   fm-test-run.sh --lane portable-parallel-1|portable-parallel-2|portable-serial
#   fm-test-run.sh --lane portable-serial-<k>of<n>   (one CI serial shard)
#   fm-test-run.sh --lane real-herdr-gated-<k>of<n>  (one CI real-Herdr shard)
#   fm-test-run.sh --proven-isolated
#   fm-test-run.sh tests/<name>.test.sh [more scripts...]
#
# Inspection (no execution):
#   fm-test-run.sh --list --all
#   fm-test-run.sh --list --family <name>
#   fm-test-run.sh --list --lane portable-parallel-1
#   fm-test-run.sh --list-scheduled --family <name>
#   fm-test-run.sh --list-scheduled --lane portable-parallel-1
#   fm-test-run.sh --list-families
#   fm-test-run.sh --list-concurrent-safe-families
#   fm-test-run.sh --concurrent-safe-family-jobs-max <name>
#   fm-test-run.sh --list-lanes
#   fm-test-run.sh --lane-ceiling-secs <lane|hc>   (CI job ceiling tier)
#   fm-test-run.sh --check-coverage
#
# Aggregation (no suite execution):
#   fm-test-run.sh --aggregate-json <out.json> <lane.json> [more lane.json...]
#   fm-test-run.sh --aggregate-json <out.json> --from-ci-artifacts <dir>
#
# --from-ci-artifacts reads a directory holding one subdirectory per downloaded
# CI lane artifact named fm-test-timing-<lane>-attempt-<N>, where N is the
# workflow run attempt that uploaded it. A partial rerun leaves every earlier
# attempt's artifact in the run beside the rerun's, so only the newest attempt
# of each lane is aggregated; every fm-test-timing-*.json under that newest
# directory is an input. Any other subdirectory, or an empty directory, is
# refused rather than guessed at.
#
# Options:
#   --json <path>   write a deterministic timing artifact after the run
#   --duration-baseline-ms N
#                   measured duration input for one explicitly selected script
#                   that is not part of the owned suite baseline table
#   --list          print selected script paths (one per line) and exit 0
#   --list-scheduled
#                   print selected paths longest-hint-first and exit 0, using
#                   the same measured weights the lane packer uses. Equal
#                   weights are ordered by path under LC_ALL=C.
#   --base <ref>    with --changed, compare against this ref (default: origin/main)
#   --exclude-family <name>
#                   drop scripts whose primary family matches <name> after selection
#                   (repeatable; portable CI lanes exclude real-herdr-gated so the
#                   dedicated required Herdr shards own that coverage)
#   --fail-on-gate-skip <token>
#                   after each script, fail the run if any output line contains
#                   "skip: <token>" (e.g. --fail-on-gate-skip 'herdr not found').
#                   Every required Herdr CI shard uses this so a missing pin cannot
#                   silently pass as a gate skip.
#   --jobs N        ask the lane executor to run scripts that are safe to run
#                   concurrently with up to N concurrent credential domains:
#                   individually in the proven-isolated set
#                   (bin/fm-test-isolation-proof.sh --list), or in a family
#                   carrying a recorded concurrent proof
#                   (list_concurrent_safe_families below). Overall cap is 8;
#                   family proofs may impose a lower cap. Individually proven
#                   scripts share one phase; scripts admitted only by a family
#                   proof run in a separate phase for each family. Outside the
#                   curated lanes, concurrent phases run longest-hint-first.
#                   --portable and --all default to 4 and keep every script
#                   outside the proven-isolated set strictly serial. Plain
#                   --changed and a plain list of script paths use the bounded
#                   automatic scheduler: up to 4 workers (never more than the
#                   host's CPUs), unproven stateful scripts serial after every
#                   concurrent phase. Other modes default to 1, and an explicit
#                   N>1 refuses a selection holding an unproven script.
#   --enforce-duration-budgets
#                   fail after functional results are reported when a script
#                   exceeds or lacks a data-driven baseline budget. The default
#                   warns.
#   --max-wall-ms N fail the run when its measured invocation wall clock exceeds
#                   N milliseconds, including an empty selection. It is
#                   evaluated after the executor returns and cannot interrupt a
#                   running script; the executor's deadlines bound each attempt.
#   --per-script-timeout-secs N
#                   terminate a script that runs longer than N seconds and
#                   record it as exit 124 (0 disables, the default). The bound
#                   is one more credential-domain executor deadline, so the
#                   executor still terminates and cleans up the attempt; it
#                   only ever tightens the CI deadline budget, never extends it.
#                   --changed applies 1500s automatically, above the current
#                   slowest CI hint with margin; exceeding it becomes a bounded
#                   failure, not proof of a hang.
#   --developer-non-enforcing
#                   run without credential-domain containment for local
#                   development. This mode is labeled in output and artifacts,
#                   is never accepted by credential-contained CI, and makes no
#                   hard descendant-cleanup claim.
#   -h, --help      print this header
#
# Per-script machine-parseable markers (stdout):
#   FM_TEST_BEGIN <iso8601> <script> family=<family> expected_gate_skip=<class>
#   FM_TEST_END <iso8601> <script> exit=<code> duration_ms=<n> gate_skip=<true|false>
#
# After all scripts (stdout):
#   FM_TEST_SUMMARY total=<n> failed=<n> skipped_gate=<n> duration_ms=<n>
#   FM_TEST_SUMMARY_FAMILY family=<name> count=<n> duration_ms=<n> failed=<n>
#   FM_TEST_SLOWEST rank=<k> script=<path> duration_ms=<n>
#   FM_TEST_BUDGET_SUMMARY checked=<n> exceeded=<n> missing=<n> mode=warn|enforce
#   FM_TEST_BUDGET max_wall_ms=<n> duration_ms=<n>   (only with --max-wall-ms)
#
# Placement refusal:
#   A task worker is assigned an isolated worktree, and that placement is
#   checked only when its task starts. When FM_TASK_ID marks such a worker and
#   this runner resolves to the repository's PRIMARY checkout, every executing
#   mode refuses before selecting a suite: the suite creates and switches
#   branches, and the primary is the checkout every linked worktree resolves
#   against. Inspection modes execute nothing and stay available, and a run with
#   no FM_TASK_ID set is unchanged.
#
# Exit status is non-zero if any selected script exits non-zero, a configured
# --fail-on-gate-skip token appears, or enforced duration budgets are exceeded
# or missing, or the measured duration exceeds --max-wall-ms. Other gate skips
# (first meaningful line matching ^skip:) remain successful and are counted as
# skipped_gate.
#
# expected_gate_skip classes name why a family is allowed to skip: herdr (the
# pinned real-Herdr lane), optional-binary (a backend whose binary is optional),
# live-capability (a live-harness guard governed by fm_live_gate, which records
# unavailable tools and explicit policy skips; see tests/lib.sh), or none.
#
# Family labels, the changed-file map, and production CI shard composition live
# in this script only (one owner). The proven-isolated candidate set remains
# owned by bin/fm-test-isolation-proof.sh; portable parallel shards are a
# duration-balanced partition of that exact set, packed from the measured hints
# in tests/fm-test-ci-timings.tsv plus supplemental_duration_hints below (see
# docs/fm-test-portable-shards.md). The concurrent-safe family list is an
# inspection interface for bin/fm-test-isolation-proof.sh; execution
# concurrency stays owned by the credential-domain executor's --jobs phases.
#
# portable-serial stays strictly serial. Its CI shards (portable-serial-<k>of<n>)
# split it across separate runners, so two of its stateful scripts still never
# share a machine. The required real-Herdr family splits the same way
# (real-herdr-gated-<k>of<n>): each shard is strictly serial on its own runner
# with its own default session, snapshot, and cleanup. This script owns each
# <n>: a lane whose <n> disagrees with the configured shard count is refused,
# so a CI matrix cannot silently drop a shard.
# --check-coverage also proves deadline feasibility: for every CI lane it prints
# FM_TEST_DEADLINE lane=<l> ceiling_secs=<n> need_secs=<n> margin_secs=<n> and
# fails when the setup reserve, the budgeted schedule (each test's 2x+10s
# budget plus executor startup and cleanup reserves, in --jobs waves), and the
# executor's terminal reserve exceed the lane's ceiling tier.
# --check-coverage also reports serial_max_ms (largest packed hint sum) against
# serial_budget_ms (the packing target), refusing a multi-script shard above
# that target, plus parallel_max_ms and parallel_imbalance_ms estimates.
# --changed is conservative: it over-selects related families rather than
# under-selecting, and never expands to the complete suite. The one place it is
# deliberately narrow is a bin/ path with no curated family: a test that names
# it is selected as that SCRIPT, because the reference is per-script evidence.
# tests/lib.sh, tests/fixtures.sh, tests/*-helpers.sh and tests/*-fixture.sh are
# shared files that map to the suites naming them; a fixture under
# tests/fixtures/<dir>/ or a recorded capture under tests/captures/<dir>/ is
# mapped by that directory instead.
# --portable is the routine complete local path: it excludes real-herdr-gated
# because the dedicated required CI shards own that integration coverage.
# --all remains the explicit operator path that includes that family.
set -eu

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

if command -v python3 >/dev/null 2>&1; then
  RUN_INVOKED_MS=$(python3 -c 'import time; print(int(time.time() * 1000))')
else
  RUN_INVOKED_MS=$(($(date +%s) * 1000))
fi

MODE=
LIST_ONLY=0
LIST_SCHEDULED=0
LIST_FAMILIES=0
LIST_CONCURRENT_SAFE_FAMILIES=0
LIST_LANES=0
CHECK_COVERAGE=0
AGGREGATE_OUT=
CI_ARTIFACT_DIR=
FAMILY=
LANE=
BASE_REF=origin/main
JSON_PATH=
SCRIPTS=()
EXCLUDE_FAMILIES=()
FAIL_ON_GATE_SKIP=
JOBS=
JOBS_EXPLICIT=0
JOBS_MAX=8
DURATION_BUDGET_MODE=warn
EXPLICIT_DURATION_BASELINE_MS=
MAX_WALL_MS=
PER_SCRIPT_TIMEOUT_SECS=0
# Bound applied automatically on the automatic --changed path, derived from
# measured healthy runtimes with margin rather than picked: the slowest measured
# script is tests/fm-watch-triage.test.sh at about 900s under CI load (the
# committed timings file records that loaded figure). 1500s keeps every
# measured script under the bound with headroom. It is a guard, not a speed
# control: a HUNG script becomes a bounded failure instead of an unbounded
# suite, which is the shape that silently outruns a caller's invocation budget.
CHANGED_DEFAULT_TIMEOUT_SECS=1500
CONTAINMENT_MODE=${FM_TEST_CONTAINMENT:-developer-non-enforcing}

# How many separate-runner shards the portable serial remainder splits into.
# One owner: CI lane names carry this count and are refused when they disagree.
PORTABLE_SERIAL_SHARDS=19

# How many duration-balanced shards the proven-isolated set splits into.
PORTABLE_PARALLEL_SHARDS=2

# How many separate-runner shards the required real-Herdr family splits into.
# Same contract as the serial shards: each shard is strictly serial in itself,
# separate runners keep every real-Herdr script on its own machine with its own
# default session and cleanup, and a lane whose "ofN" disagrees is refused.
REAL_HERDR_SHARDS=2

# Conservative balance hint for a script with no measurement, rounded above
# the current CI mean. It only orders and packs: the coverage guard still
# refuses a required-lane script without a measured baseline, because the
# executor sizes deadlines from baselines.
PORTABLE_SERIAL_DEFAULT_WEIGHT_MS=45000

# Packing target, not an execution timeout. --check-coverage refuses a modeled
# serial shard above this target unless that shard holds exactly one script
# (an indivisible suite whose own hint is the lower bound on any split). The
# executable per-job budget is owned by bin/fm-ci-deadlines.sh.
PORTABLE_SERIAL_MAX_WEIGHT_MS=900000

# CI job-ceiling tiers in seconds. Each deadline-consuming CI lane runs under
# one tier: the job's timeout-minutes times 60 and its FM_CI_JOB_CEILING_SECS,
# from which bin/fm-ci-deadlines.sh derives the interior deadlines. The
# coverage guard proves every lane's budgeted schedule fits its tier.
CI_CEILING_NORMAL_SECS=1800
CI_CEILING_HEAVY_SECS=2700

# Time a deadline-consuming CI job may spend between its T0 anchor and the
# first test: checkout, tool installs, and Herdr or herdr-core provisioning.
CI_SETUP_RESERVE_SECS=180

# Committed CI duration hints. docs/fm-test-portable-shards.md owns the
# measurement provenance.
CI_TIMINGS_FILE="$ROOT/tests/fm-test-ci-timings.tsv"

usage() {
  awk '
    NR == 1 { next }
    /^#/ { sub(/^# ?/, ""); print; next }
    { exit }
  ' "$0" >&2
}

die() {
  printf 'fm-test-run: %s\n' "$*" >&2
  exit 2
}

log() {
  printf 'fm-test-run: %s\n' "$*" >&2
}

# Enforce the placement refusal described in this script's header.
#
# The primary checkout is the working tree whose own git dir IS the repository's
# common git dir; every linked worktree has a git dir under it instead. That is
# the same predicate bin/fm-spawn.sh uses to keep a launch out of the primary,
# and unlike comparing top-level paths it still holds when the primary is
# reached through a different path. When git resolves neither directory - a
# non-repository fixture, a detached copy - nothing proves this is the primary,
# so the run proceeds.
refuse_primary_checkout_for_task() {
  local task_id git_dir common_dir top
  task_id=${FM_TASK_ID:-}
  [ -n "$task_id" ] || return 0
  git_dir=$(git -C "$ROOT" rev-parse --absolute-git-dir 2>/dev/null) \
    && git_dir=$(cd "$git_dir" 2>/dev/null && pwd -P) || git_dir=
  common_dir=$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) \
    && common_dir=$(cd "$common_dir" 2>/dev/null && pwd -P) || common_dir=
  [ -n "$git_dir" ] && [ -n "$common_dir" ] || return 0
  [ "$git_dir" = "$common_dir" ] || return 0
  top=$(cd "$ROOT" && pwd -P)
  die "refusing to run in the repository primary checkout $top while FM_TASK_ID=$task_id is set; run from the assigned task worktree instead"
}

now_ms() {
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import time; print(int(time.time() * 1000))'
  else
    # Second precision only when python3 is unavailable.
    echo $(($(date +%s) * 1000))
  fi
}

# Primary family for one tests/*.test.sh basename. Unmapped scripts are
# unclassified so new tests are still runnable and visible in summaries.
#
# `standalone` is the residual family: scripts that belong to no subsystem
# family above but each own their own surface. Its membership is enumerated
# rather than inherited from the `*)` catch-all precisely because the catch-all
# also swallows every test nobody has classified yet. Keeping the two separate
# is what lets `standalone` carry a concurrent proof while a brand-new test
# lands in `unclassified` and stays serial until someone proves it.
# The _into form sets FAMILY_FOR_BASENAME without a command substitution so
# whole-suite listing loops stay cheap; the printing wrapper keeps every
# existing call site working.
family_for_basename_into() {
  case "$1" in
    fm-ci-deadlines.test.sh|fm-ci-local.test.sh|fm-jev.test.sh|fm-no-mistakes-review.test.sh|\
    fm-rtk.test.sh|fm-rtk-fs-events.test.sh|fm-rtk-exec-trace.test.sh|\
    fm-arm-pretool-check.test.sh|fm-ask-user-authority.test.sh|\
    fm-bearings-board.test.sh|\
    fm-brief.test.sh|fm-dod-lib.test.sh|fm-merge-local.test.sh|fm-vendor-auth-probe.test.sh|\
    fm-calm-pi-extension.test.sh|fm-cd-pretool-check.test.sh|\
    fm-classify-decision-key.test.sh|\
    fm-composer-ghost.test.sh|fm-composer-lib.test.sh|\
    fm-crew-state.test.sh|fm-captain-hold-lifecycle.test.sh|\
    fm-captain-hold-teardown.test.sh|\
    fm-documentation-audiences.test.sh|fm-ensure-agents-md.test.sh|fm-forge-detect.test.sh|fm-grok-harness.test.sh|\
    fm-fork-free-helpers.test.sh|\
    fm-harness-precedence.test.sh|fm-install-herdr.test.sh|\
    fm-kimi-harness.test.sh|fm-devin-harness.test.sh|fm-commandcode-harness.test.sh|fm-cortex-harness.test.sh|fm-hermes-harness.test.sh|fm-muse-harness.test.sh|fm-rovo-harness.test.sh|fm-agy-harness.test.sh|fm-kiro-harness.test.sh|fm-omp-harness.test.sh|fm-polytoken-harness.test.sh|fm-herdr-lab.test.sh|fm-lint.test.sh|\
    fm-lint-workflows.test.sh|\
    fm-operational-input.test.sh|fm-pi-primary-types.test.sh|fm-read-repetition.test.sh|\
    fm-calm-claude-mod.test.sh|\
    fm-harness-adapter-references.test.sh|fm-project-mode.test.sh|\
    fm-send-popup-settle.test.sh|fm-send-settle.test.sh|\
    fm-subagent-pretool-check.test.sh|\
    fm-supervision-instructions.test.sh|fm-task-delivery.test.sh|\
    fm-timeout-lib.test.sh|fm-remote-inherit-generation.test.sh|\
    fm-tmux-submit-busy.test.sh|fm-trace-context-lib.test.sh|\
    fm-transition-lib.test.sh|\
    fm-test-run.test.sh|fm-test-isolation-proof.test.sh|fm-test-tap-verify.test.sh|\
    fm-test-linux.test.sh)
      FAMILY_FOR_BASENAME=pure-contract-unit
      ;;
    fm-discord-bot.test.sh|\
    fm-daemon.test.sh|fm-guard-stale-banner.test.sh|fm-pi-watch-extension.test.sh|\
    fm-session-lock-ancestry.test.sh|fm-cursor-primary.test.sh|fm-agy-primary.test.sh|\
    fm-parent-channel-scan-exclusion.test.sh|\
    fm-supervision-events.test.sh|fm-turnend-guard.test.sh|fm-wake-daemon-lifecycle-e2e.test.sh|\
    fm-wake-drain-unread-status.test.sh|\
    fm-tool-update-check.test.sh|\
    fm-mail.test.sh|fm-mail-check.test.sh|\
    fm-turnend-foreign-owner-arm-fix.test.sh|\
    fm-wake-queue.test.sh|fm-watch-arm.test.sh|fm-watch-checkpoint.test.sh|fm-watch-recovery-loop.test.sh|\
    fm-codex-stop-park.test.sh|\
    fm-watch-inbox-meta.test.sh|fm-watch-meta-index.test.sh|fm-watch-open-decisions.test.sh|\
    fm-watch-triage.test.sh|fm-watch-beacon-progress.test.sh|fm-watch-triage-pause.test.sh|\
    fm-watch-triage-wedge-defer.test.sh|fm-watch-triage-busy.test.sh|fm-task-inbox.test.sh|\
    fm-watcher-lock.test.sh|fm-inactive-reconcile.test.sh|fm-watch-wedge-cap.test.sh|\
    fm-watch-wedge-cap-unconfigured-parity.test.sh)
      FAMILY_FOR_BASENAME=watcher-wake-lock
      ;;
    fm-afk-inject-herdr-e2e.test.sh|fm-afk-launch.test.sh|fm-backend-autodetect-smoke.test.sh|\
    fm-backend-herdr-eventwait-smoke.test.sh|fm-backend-herdr-presentation-e2e.test.sh|\
    fm-backend-herdr-launcher-workspace-e2e.test.sh|\
    fm-backend-herdr-prune-safety-e2e.test.sh|fm-backend-herdr-respawn-idem-e2e.test.sh|\
    fm-backend-herdr-focus-flash-e2e.test.sh|\
    fm-backend-herdr-stale-active-tab-e2e.test.sh|\
    fm-backend-herdr-agent-exit-shell-e2e.test.sh|\
    fm-herdr-attached-viewer-live-e2e.test.sh|fm-herdr-session-cleanup-e2e.test.sh|\
    fm-backend-herdr-smoke.test.sh|fm-backend-herdr-workspace-per-home-e2e.test.sh|\
    fm-control-herdr-smoke.test.sh)
      FAMILY_FOR_BASENAME=real-herdr-gated
      ;;
    fm-backlog-handoff.test.sh|fm-on.test.sh|fm-remote-backlog-handoff.test.sh|\
    fm-remote-doctor.test.sh|fm-remote-herdr-guard.test.sh|fm-remote-job.test.sh|fm-remote-job-orphan-reap.test.sh|fm-remote-job-process-start.test.sh|\
    fm-remote-transport-lanes.test.sh|\
    fm-remote-reply.test.sh|fm-remote-secondmate-lifecycle-e2e.test.sh|\
    fm-remote-secondmate-trace-context.test.sh|\
    fm-secondmate-harness.test.sh|fm-secondmate-lifecycle-e2e.test.sh|\
    fm-secondmate-liveness.test.sh|fm-secondmate-reconcile.test.sh|\
    fm-secondmate-restart.test.sh|fm-remote-secondmate-relaunch.test.sh|\
    fm-secondmate-safety.test.sh|fm-secondmate-sync.test.sh|\
    fm-startup-memory-budget.test.sh|fm-stow-cascade.test.sh|\
    fm-send-secondmate-marker.test.sh|fm-shared-captain-inheritance.test.sh)
      FAMILY_FOR_BASENAME=secondmate
      ;;
    fm-backlog-atomicity.test.sh|\
    fm-bootstrap.test.sh|fm-bootstrap-network-parallel.test.sh|fm-fleet-sync.test.sh|fm-gate-refuse.test.sh|fm-gotmp.test.sh|\
    fm-session-start.test.sh|fm-sessionstart-nudge.test.sh|fm-startup-network.test.sh|\
    fm-tangle-guard.test.sh|fm-update.test.sh)
      FAMILY_FOR_BASENAME=session-bootstrap
      ;;
    fm-background-wait-live-e2e.test.sh|fm-playop-dispatch-live-e2e.test.sh|\
    fm-afk-pi-herdr-return-e2e.test.sh|\
    fm-bearings-board-lavish-live-e2e.test.sh|\
    fm-claude-stop-autoarm-live-e2e.test.sh|\
    fm-cmux-claude-composer-live-e2e.test.sh|\
    fm-composer-matrix-live-e2e.test.sh|\
    fm-composer-codex-idle-live-e2e.test.sh|\
    fm-codex-continuity-live-e2e.test.sh|fm-codex-hook-layer-live-e2e.test.sh|\
    fm-grok-continuity-live-e2e.test.sh|\
    fm-cursor-primary-live-e2e.test.sh|fm-agy-primary-live-e2e.test.sh|\
    fm-grok-stop-live-e2e.test.sh|fm-harness-adapter-instructions-live-e2e.test.sh|\
    fm-harness-liveness-drift-live-e2e.test.sh|fm-backend-hc-liveness-live-e2e.test.sh|\
    fm-kimi-trust-prompt-live-e2e.test.sh|\
    fm-devin-signals-live-e2e.test.sh|fm-commandcode-signals-live-e2e.test.sh|fm-cortex-signals-live-e2e.test.sh|fm-hermes-signals-live-e2e.test.sh|fm-hermes-profile-safety-live-e2e.test.sh|fm-hermes-gateway-coexistence-live-e2e.test.sh|fm-muse-signals-live-e2e.test.sh|fm-rovo-signals-live-e2e.test.sh|fm-agy-signals-live-e2e.test.sh|fm-kiro-signals-live-e2e.test.sh|fm-polytoken-signals-live-e2e.test.sh|\
    fm-launch-prompt-signals-live-e2e.test.sh|fm-backend-t3code-live-e2e.test.sh|\
    fm-backend-t3code-pr-tools-live-e2e.test.sh|\
    fm-pi-seeded-home-trust-live-e2e.test.sh|\
    fm-herdr-version-floor-live-e2e.test.sh|\
    fm-herdr-projected-cd-live-e2e.test.sh|\
    fm-herdr-pi-stale-registration-live-e2e.test.sh|\
    fm-worker-account-live-e2e.test.sh|\
    fm-opencode-primary-live-e2e.test.sh|fm-pi-branch-live-e2e.test.sh|\
    fm-pi-branch-responsiveness-live-e2e.test.sh|\
    fm-pi-primary-live-e2e.test.sh|fm-pi-worker-stream-live-e2e.test.sh|fm-pi-codex-native.test.sh|fm-omp-primary-live-e2e.test.sh|\
    fm-pr-state-live-e2e.test.sh|fm-pr-follow-live-e2e.test.sh|\
    fm-sessionstart-hook-live-e2e.test.sh|fm-sessionstart-instruction-refresh-live-e2e.test.sh|\
    fm-supervision-host-live-e2e.test.sh|fm-supervision-host-attended-live-e2e.test.sh|\
    fm-host-mirror-live-e2e.test.sh|\
    fm-quota-array-dispatch-live-e2e.test.sh|fm-send-secondmate-marker-herdr-e2e.test.sh|\
    fm-send-inbox-doorbell-live-e2e.test.sh|\
    fm-secondmate-busy-contract-live-e2e.test.sh|\
    fm-calm-claude-mod-plugin.test.sh|fm-calm-claude-mod-live-e2e.test.sh|\
    fm-calm-pi-queue-retention-live-e2e.test.sh|\
    fm-herdr-submit-confirm-live-e2e.test.sh|\
    fm-backend-rex-composer-live-e2e.test.sh|\
    fm-watch-wedge-cap-live.test.sh|fm-read-repetition-live.test.sh|\
    fm-claude-tool-exclude-live.test.sh)
      FAMILY_FOR_BASENAME=live-harness-optin
      ;;
    fm-crew-dispatch-defaults.test.sh|\
    fm-backend-herdr.test.sh|fm-backend-tmux-smoke.test.sh|fm-backend.test.sh|\
    fm-backend-t3code.test.sh|fm-t3-mcp.test.sh|fm-tmux-agent-liveness.test.sh|\
    fm-control.test.sh|fm-control-relaunch.test.sh|\
    fm-herdr-session-cleanup.test.sh|fm-send-resolve-key.test.sh|fm-send-strict.test.sh|\
    fm-send-inbox.test.sh|fm-spawn-batch.test.sh|\
    fm-spawn-dispatch-profile.test.sh|fm-claude-trust.test.sh|\
    fm-worker-account.test.sh|\
    fm-git-strip-ai-trailers.test.sh|\
    fm-trace-context-spawn.test.sh|fm-spawn-worktree-settle.test.sh|\
    fm-spawn-secondmate-pool.test.sh|\
    fm-spawn-compact-adviser-disable.test.sh|\
    fm-spawn-compact-adviser-disable-remote.test.sh|\
    fm-project-capacity.test.sh|fm-lane-capacity-integration.test.sh|\
    fm-teardown-endpoint-safety.test.sh)
      FAMILY_FOR_BASENAME=backend-dispatch
      ;;
    fm-check-unregister.test.sh|fm-park.test.sh|fm-pipeline-spend.test.sh|fm-pr-check-security.test.sh|\
    fm-pr-follow.test.sh|fm-pr-health.test.sh|fm-pr-merge.test.sh|fm-pr-reviewers.test.sh|fm-pr-state.test.sh|\
    fm-review-diff.test.sh|fm-teardown.test.sh|fm-x-mode.test.sh)
      FAMILY_FOR_BASENAME=pr-forge
      ;;
    fm-afk-contract.test.sh|fm-afk-inject-e2e.test.sh|fm-afk-return.test.sh|\
    fm-supervision-host.test.sh|fm-supervision-host-drain.test.sh|\
    fm-supervision-host-hook.test.sh|fm-supervision-host-park.test.sh|\
    fm-host-mirror.test.sh)
      FAMILY_FOR_BASENAME=afk
      ;;
    fm-bearings-board-render.test.sh|fm-bearings-snapshot.test.sh|fm-contributions.test.sh|\
    fm-fleet-snapshot-view.test.sh|fm-home-summary-refresh.test.sh)
      FAMILY_FOR_BASENAME=snapshot-bearings
      ;;
    fm-backend-cmux.test.sh|fm-backend-cmux-smoke.test.sh)
      FAMILY_FOR_BASENAME=cmux
      ;;
    fm-backend-paseo.test.sh|fm-backend-paseo-smoke.test.sh)
      FAMILY_FOR_BASENAME=paseo
      ;;
    fm-backend-rex.test.sh|fm-backend-rex-smoke.test.sh|fm-backend-rex-eventwait-smoke.test.sh)
      FAMILY_FOR_BASENAME=rex
      ;;
    fm-backend-zellij.test.sh|fm-backend-zellij-smoke.test.sh)
      FAMILY_FOR_BASENAME=zellij
      ;;
    fm-backend-orca.test.sh)
      FAMILY_FOR_BASENAME=orca
      ;;
    fm-backend-tern.test.sh|fm-backend-tern-smoke.test.sh)
      FAMILY_FOR_BASENAME=tern
      ;;
    fm-backend-hc.test.sh|fm-backend-hc-smoke.test.sh|fm-backend-hc-appdetect-smoke.test.sh)
      FAMILY_FOR_BASENAME=hc
      ;;
    fm-branch-supervision.test.sh|fm-busy-adapter-wiring.test.sh|\
    fm-busy-state.test.sh|fm-capacity.test.sh|fm-capacity-auto.test.sh|fm-lane-vitals.test.sh|\
    fm-classify-corr-token.test.sh|\
    fm-claude-account-quota.test.sh|fm-codex-account-quota.test.sh|\
    fm-claude-stop-autoarm.test.sh|fm-cursor-harness.test.sh|\
    fm-dispatch-resolve.test.sh|\
    fm-extension-binding.test.sh|fm-gitignore-config.test.sh|\
    fm-no-mistakes-required.test.sh|fm-peek-remote.test.sh|\
    fm-pending-reply.test.sh|fm-pi-branch-extension.test.sh|\
    fm-procevent-extension-errors.test.sh|fm-procevent-quota.test.sh|fm-procevent-when.test.sh|fm-procevent.test.sh|\
    fm-live-gate.test.sh|\
    fm-project-origin.test.sh|fm-public-followup.test.sh|fm-quota-choose.test.sh|\
    fm-remote-entrypoint.test.sh|fm-remote-secondmate-parent-binding.test.sh|\
    fm-send-remote-delivery.test.sh|fm-spawn-pool-base-freshen.test.sh|\
    fm-test-fixture-cleanup.test.sh|fm-test-fixtures.test.sh|\
    fm-voice-relay.test.sh|fm-wake-drain-open-decisions-cursor.test.sh|\
    fm-wake-drain-open-decisions.test.sh|fm-wake-drain-outcome-backstop.test.sh)
      FAMILY_FOR_BASENAME=standalone
      ;;
    *)
      FAMILY_FOR_BASENAME=unclassified
      ;;
  esac
}

family_for_basename() {
  family_for_basename_into "$1"
  printf '%s\n' "$FAMILY_FOR_BASENAME"
}

expected_gate_skip_for_family() {
  case "$1" in
    real-herdr-gated) printf '%s\n' herdr ;;
    live-harness-optin) printf '%s\n' live-capability ;;
    cmux|zellij|orca|paseo|rex|tern|hc) printf '%s\n' optional-binary ;;
    snapshot-bearings) printf '%s\n' optional-binary ;;
    *) printf '%s\n' none ;;
  esac
}

list_known_families() {
  cat <<'EOF'
pure-contract-unit
watcher-wake-lock
real-herdr-gated
secondmate
session-bootstrap
live-harness-optin
backend-dispatch
pr-forge
afk
snapshot-bearings
cmux
zellij
orca
paseo
rex
tern
hc
standalone
unclassified
EOF
}

list_known_lanes() {
  local i
  printf '%s\n' portable-parallel-1
  printf '%s\n' portable-parallel-2
  printf '%s\n' portable-serial
  i=1
  while [ "$i" -le "$PORTABLE_SERIAL_SHARDS" ]; do
    printf 'portable-serial-%sof%s\n' "$i" "$PORTABLE_SERIAL_SHARDS"
    i=$((i + 1))
  done
  printf '%s\n' real-herdr-gated
  i=1
  while [ "$i" -le "$REAL_HERDR_SHARDS" ]; do
    printf 'real-herdr-gated-%sof%s\n' "$i" "$REAL_HERDR_SHARDS"
    i=$((i + 1))
  done
}

# Exact proven-isolated candidate set (same paths as
# bin/fm-test-isolation-proof.sh --list). Do not expand without a new concurrent
# isolation proof archive.
list_proven_isolated() {
  cat <<'EOF'
tests/fm-arm-pretool-check.test.sh
tests/fm-backend-herdr.test.sh
tests/fm-backend-t3code.test.sh
tests/fm-brief.test.sh
tests/fm-captain-hold-lifecycle.test.sh
tests/fm-cd-pretool-check.test.sh
tests/fm-composer-ghost.test.sh
tests/fm-composer-lib.test.sh
tests/fm-crew-state.test.sh
tests/fm-ensure-agents-md.test.sh
tests/fm-grok-harness.test.sh
tests/fm-herdr-lab.test.sh
tests/fm-lint.test.sh
tests/fm-park.test.sh
tests/fm-pi-primary-types.test.sh
tests/fm-pr-merge.test.sh
tests/fm-review-diff.test.sh
tests/fm-send-popup-settle.test.sh
tests/fm-send-settle.test.sh
tests/fm-send-strict.test.sh
tests/fm-spawn-batch.test.sh
tests/fm-supervision-instructions.test.sh
tests/fm-t3-mcp.test.sh
tests/fm-test-run.test.sh
tests/fm-tmux-submit-busy.test.sh
tests/fm-transition-lib.test.sh
tests/fm-x-mode.test.sh
EOF
}

# Portable parallel shards: longest-processing-time balance of the
# proven-isolated set over the committed CI hints (tests/fm-test-ci-timings.tsv),
# printed longest first so wall-clock stays near the balanced sum.
portable_parallel_assignments() {
  lpt_shard_assignments "$PORTABLE_PARALLEL_SHARDS" list_proven_isolated
}

list_portable_parallel_shard() {  # <index>
  local want=$1
  portable_parallel_assignments | awk -F '\t' -v want="$want" '$1 == want { print $2 }'
}

list_portable_parallel_1() {
  list_portable_parallel_shard 1
}

# Portable parallel shard 2: the complementary LPT half of the proven set.
list_portable_parallel_2() {
  list_portable_parallel_shard 2
}

# Membership test against the proven-isolated set, cached once per process so
# whole-suite listing loops do not pay a subshell per script.
PROVEN_ISOLATED_SET_CACHE=
# Families whose scripts are proven safe to run concurrently WITH EACH OTHER
# under the bounded local scheduler. Deliberately separate from the
# proven-isolated set, which must stay exactly equal to the portable CI shard
# union (see the coverage guard); these families keep their serial CI lane and
# only gain concurrency for a local run.
#
# Membership is empirical, never assumed:
# `bin/fm-test-isolation-proof.sh --pool <family> --jobs 4` is the owner of the
# proof, and docs/fm-test-isolation-proof.md records the dated result.
list_concurrent_safe_families() {
  cat <<'EOF'
watcher-wake-lock
pure-contract-unit
pr-forge
secondmate
session-bootstrap
standalone
EOF
}

concurrent_safe_family_jobs_max() {
  case "$1" in
    watcher-wake-lock|pure-contract-unit|pr-forge) printf '4\n' ;;
    secondmate|session-bootstrap|standalone) printf '4\n' ;;
    *) printf '1\n' ;;
  esac
}

# True when <script> may share a concurrent phase: individually proven
# isolated, or a repository test whose family carries a recorded concurrent
# proof. A script outside tests/ that only shares a member's basename is not
# that member, so it is never admitted.
script_allows_concurrency() {
  is_proven_isolated_script "$1" && return 0
  case "$1" in
    tests/*/*) return 1 ;;
    tests/*.test.sh) [ -f "$1" ] || return 1 ;;
    *) return 1 ;;
  esac
  family_for_basename_into "${1##*/}"
  [ "$(concurrent_safe_family_jobs_max "$FAMILY_FOR_BASENAME")" -gt 1 ]
}

cpu_count() {
  local n
  n=$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)
  case "$n" in
    ''|*[!0-9]*) n=1 ;;
  esac
  [ "$n" -ge 1 ] || n=1
  printf '%s\n' "$n"
}

is_proven_isolated_script() {
  [ -n "$PROVEN_ISOLATED_SET_CACHE" ] || PROVEN_ISOLATED_SET_CACHE=$(list_proven_isolated)
  case "$PROVEN_ISOLATED_SET_CACHE" in
    "$1"|"$1"$'\n'*|*$'\n'"$1"|*$'\n'"$1"$'\n'*) return 0 ;;
  esac
  return 1
}

# The portable serial remainder: every tests/*.test.sh that is neither
# proven-isolated nor real-herdr-gated. Watcher, lock, AFK, real tmux, daemon,
# secondmate lifecycle, bootstrap, live-harness opt-in, GUI-backend, and other
# unproven work stays here. Derived rather than enumerated so a newly added test
# lands here by default instead of falling out of every lane.
list_portable_serial() {
  local s
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    family_for_basename_into "${s##*/}"
    if [ "$FAMILY_FOR_BASENAME" = "real-herdr-gated" ]; then
      continue
    fi
    if is_proven_isolated_script "$s"; then
      continue
    fi
    printf '%s\n' "$s"
  done < <(all_repo_tests)
}

# The required real-Herdr family as a listing, for shard assignment.
# shellcheck disable=SC2329 # Invoked indirectly through lpt_shard_assignments.
list_real_herdr_gated() {
  local s
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    family_for_basename_into "${s##*/}"
    [ "$FAMILY_FOR_BASENAME" = real-herdr-gated ] || continue
    printf '%s\n' "$s"
  done < <(all_repo_tests)
}

# Committed per-script CI duration hints, one "<path> <ms>" per line, from
# tests/fm-test-ci-timings.tsv. docs/fm-test-portable-shards.md owns the
# measurement provenance and refresh procedure.
portable_ci_weight_hints() {
  local f=$CI_TIMINGS_FILE
  [ -f "$f" ] || return 0
  awk -F '\t' '
    NF >= 2 && $1 !~ /^#/ && $1 != "path" {
      if ($2 ~ /^[0-9]+$/) print $1, $2
    }
  ' "$f"
}

# Measured durations for scripts the committed timings file does not carry yet
# (fork-only suites and scripts added since its last refresh), from their
# focused-run or earlier CI measurements. The credential-domain executor needs a
# measured baseline for every required-lane script, so the coverage guard
# refuses a script with neither row. Drop a row once the timings file carries it.
# tests/fm-spawn-shell-history-ignorespace.test.sh is unmeasured: its row is the
# conservative PORTABLE_SERIAL_DEFAULT_WEIGHT_MS until a green CI refresh.
supplemental_duration_hints() {
  cat <<'EOF'
tests/fm-auth-escalation-live-e2e.test.sh 236
tests/fm-background-wait-live-e2e.test.sh 40
tests/fm-ci-deadlines.test.sh 145
tests/fm-ci-local.test.sh 1400
tests/fm-crew-dispatch-defaults.test.sh 5000
tests/fm-discord-bot.test.sh 100000
tests/fm-fork-policy.test.sh 1000
tests/fm-github-context-lib.test.sh 4594
tests/fm-jev.test.sh 3400
tests/fm-no-mistakes-review.test.sh 91839
tests/fm-playop-dispatch-live-e2e.test.sh 33
tests/fm-rtk-exec-trace.test.sh 38
tests/fm-rtk-fs-events.test.sh 3974
tests/fm-rtk.test.sh 9394
tests/fm-spawn-shell-history-ignorespace.test.sh 45000
EOF
}

# Sum serial weights for paths on stdin, including the unmeasured default.
portable_serial_lane_weight() {
  awk -v fallback="$PORTABLE_SERIAL_DEFAULT_WEIGHT_MS" '
    NR == FNR { if (NF && !($1 in hint)) { hint[$1] = $2 }; next }
    NF { total += ($1 in hint) ? hint[$1] : fallback }
    END { printf "%d\n", total + 0 }
  ' <(all_duration_hints) -
}

# Weight used to order one script in --list-scheduled output and LPT packing.
script_weight_for() {
  local ms
  ms=$(all_duration_hints | awk -v want="$1" '$1 == want { print $2; exit }')
  printf '%s\n' "${ms:-$PORTABLE_SERIAL_DEFAULT_WEIGHT_MS}"
}

# All measured hint tables in first-match-wins order.
all_duration_hints() {
  portable_ci_weight_hints
  supplemental_duration_hints
}

script_duration_baseline_ms() {
  local ms
  ms=$(all_duration_hints | awk -v want="$1" '$1 == want { print $2; exit }')
  [ -n "$ms" ] || return 1
  printf '%s\n' "$ms"
}

# A budget is deliberately generous across macOS/Linux and loaded runners.
# Two times the measured baseline plus ten seconds catches material regressions
# without turning ordinary machine variance into a brittle wall-clock test.
duration_budget_ms_for() {
  local script=$1 baseline
  baseline=$(script_duration_baseline_ms "$script") || return 1
  printf '%s\t%s\n' "$baseline" "$((baseline * 2 + 10000))"
}

# Longest-processing-time assignment of one lane listing to <count> bins,
# printing "<shard>\t<script>" for every script. Deterministic: candidates are
# ordered by hint descending then path, and ties between equally loaded bins
# always take the lowest bin index.
lpt_shard_assignments() {  # <count> <list-function>
  local count=$1 list_fn=$2 ms script i best best_load ranked
  local -a loads=()
  # Rank every candidate before printing anything. One awk join replaces a
  # per-script lookup subshell; a script with no measured hint keeps the
  # conservative default weight. Finishing every child first matters on stock
  # Bash 3.2: a SIGCHLD arriving while the printf loop below is blocked on a
  # full pipe fails the write with EINTR instead of restarting it.
  ranked=$(
    awk -v def="$PORTABLE_SERIAL_DEFAULT_WEIGHT_MS" '
      FNR == NR { if (!($1 in hint)) hint[$1] = $2; next }
      NF { w = ($1 in hint) ? hint[$1] : def; printf "%s\t%s\n", w, $1 }
    ' <(all_duration_hints) <("$list_fn") | LC_ALL=C sort -t$'\t' -k1,1nr -k2,2
  )
  i=1
  while [ "$i" -le "$count" ]; do
    loads[i]=0
    i=$((i + 1))
  done
  while IFS=$'\t' read -r ms script; do
    [ -n "$script" ] || continue
    best=1
    best_load=${loads[1]}
    i=2
    while [ "$i" -le "$count" ]; do
      if [ "${loads[i]}" -lt "$best_load" ]; then
        best_load=${loads[i]}
        best=$i
      fi
      i=$((i + 1))
    done
    loads[best]=$((best_load + ms))
    printf '%s\t%s\n' "$best" "$script"
  done <<<"$ranked"
}

portable_serial_assignments() {
  lpt_shard_assignments "$PORTABLE_SERIAL_SHARDS" list_portable_serial
}

real_herdr_assignments() {
  lpt_shard_assignments "$REAL_HERDR_SHARDS" list_real_herdr_gated
}

# Parse "<k>of<n>" from a sharded lane name and echo <k>, refusing when <n>
# disagrees with this script's configured count so a CI matrix built for a
# different shard count fails loudly instead of dropping tests.
lane_shard_index() {  # <lane> <lane-prefix> <configured-count>
  local lane=$1 prefix=$2 configured=$3 spec index count
  spec=${lane#"$prefix"-}
  index=${spec%%of*}
  count=${spec#*of}
  case "$spec" in
    *of*) ;;
    *) die "unknown lane '$lane' (see --list-lanes)" ;;
  esac
  case "$index" in
    ''|*[!0-9]*) die "unknown lane '$lane' (see --list-lanes)" ;;
  esac
  case "$count" in
    ''|*[!0-9]*) die "unknown lane '$lane' (see --list-lanes)" ;;
  esac
  if [ "$count" -ne "$configured" ]; then
    die "lane '$lane' asks for $count $prefix shards but this runner is configured for $configured (see --list-lanes)"
  fi
  if [ "$index" -lt 1 ] || [ "$index" -gt "$configured" ]; then
    die "lane '$lane' shard index is outside 1..$configured (see --list-lanes)"
  fi
  printf '%s\n' "$index"
}

# Job ceiling for one CI lane (a lane name, or `hc` for the herdr-core
# family lane). Single owner of the per-lane tier; .github/workflows/ci.yml
# sets the matching timeout-minutes and FM_CI_JOB_CEILING_SECS.
lane_ceiling_secs() {  # <lane>
  case "$1" in
    portable-parallel-1|portable-parallel-2|portable-serial|portable-serial-*)
      printf '%s\n' "$CI_CEILING_HEAVY_SECS" ;;
    real-herdr-gated|real-herdr-gated-*|hc)
      printf '%s\n' "$CI_CEILING_NORMAL_SECS" ;;
    *) return 1 ;;
  esac
}

# Concurrent credential domains CI gives one lane (its --jobs value).
lane_ci_jobs() {  # <lane>
  case "$1" in
    portable-parallel-1|portable-parallel-2) printf '2\n' ;;
    *) printf '1\n' ;;
  esac
}

# Budgeted wall seconds of the paths on stdin, run in listed order in waves of
# <jobs> the way the executor schedules them: each wave costs its longest
# duration budget (2x baseline plus 10s, or the default weight's budget when
# unmeasured) plus the executor's 4s startup and 4s cleanup reserve per member.
lane_budget_schedule_secs() {  # <jobs>
  awk -v jobs="$1" -v def="$PORTABLE_SERIAL_DEFAULT_WEIGHT_MS" '
    NR == FNR { if (NF && !($1 in hint)) hint[$1] = $2; next }
    NF {
      b = ($1 in hint) ? hint[$1] : def
      ms = 2 * b + 10000
      if (ms > wave) wave = ms
      n++
      if (n == jobs) { total += wave + 8000 * n; wave = 0; n = 0 }
    }
    END {
      if (n > 0) total += wave + 8000 * n
      printf "%d\n", (total + 999) / 1000
    }
  ' <(all_duration_hints) -
}

# Seconds the executor keeps between its last ordinary work and the ceiling:
# the larger of the ordinary reserve and the terminal reserve plus the
# per-attempt publication reserve it charges for <jobs> concurrent attempts.
lane_execution_reserve_secs() {  # <jobs>
  local terminal=$((FM_CI_DEADLINE_RESERVE_TERMINAL + 15 * ($1 + 1)))
  if [ "$terminal" -gt "$FM_CI_DEADLINE_RESERVE_ORDINARY" ]; then
    printf '%s\n' "$terminal"
  else
    printf '%s\n' "$FM_CI_DEADLINE_RESERVE_ORDINARY"
  fi
}

# Print "FM_TEST_DEADLINE lane=... ceiling_secs=... need_secs=... margin_secs=..."
# for one CI lane whose paths are on stdin, and fail when the setup reserve,
# the budgeted schedule, and the executor's reserve do not fit the ceiling.
check_lane_deadline() {  # <lane>
  local lane=$1 ceiling jobs schedule reserve need
  ceiling=$(lane_ceiling_secs "$lane") || { log "coverage guard: no CI ceiling tier for lane $lane"; return 1; }
  jobs=$(lane_ci_jobs "$lane")
  schedule=$(lane_budget_schedule_secs "$jobs")
  reserve=$(lane_execution_reserve_secs "$jobs")
  need=$((CI_SETUP_RESERVE_SECS + schedule + reserve))
  printf 'FM_TEST_DEADLINE lane=%s ceiling_secs=%s need_secs=%s margin_secs=%s\n' \
    "$lane" "$ceiling" "$need" "$((ceiling - need))"
  if [ "$need" -gt "$ceiling" ]; then
    log "coverage guard: lane $lane needs ${need}s of budgeted schedule and reserves but its ceiling is ${ceiling}s"
    return 1
  fi
}

select_proven_isolated() {
  local s
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    add_script "$s"
  done < <(list_proven_isolated)
}

select_lane() {
  local want=$1 s shard idx found=0
  case "$want" in
    portable-parallel-1)
      while IFS= read -r s; do
        [ -n "$s" ] || continue
        add_script "$s"
        found=1
      done < <(list_portable_parallel_1)
      ;;
    portable-parallel-2)
      while IFS= read -r s; do
        [ -n "$s" ] || continue
        add_script "$s"
        found=1
      done < <(list_portable_parallel_2)
      ;;
    portable-serial)
      while IFS= read -r s; do
        [ -n "$s" ] || continue
        add_script "$s"
        found=1
      done < <(list_portable_serial)
      ;;
    portable-serial-*)
      # One separate-runner shard of the same remainder, still serial in itself.
      shard=$(lane_shard_index "$want" portable-serial "$PORTABLE_SERIAL_SHARDS")
      while IFS=$'\t' read -r idx s; do
        [ -n "$s" ] || continue
        if [ "$idx" = "$shard" ]; then
          add_script "$s"
          found=1
        fi
      done < <(portable_serial_assignments)
      ;;
    real-herdr-gated)
      select_family real-herdr-gated
      found=1
      ;;
    real-herdr-gated-*)
      # One separate-runner shard of the required real-Herdr family, still
      # serial in itself with its own default session and cleanup.
      shard=$(lane_shard_index "$want" real-herdr-gated "$REAL_HERDR_SHARDS")
      while IFS=$'\t' read -r idx s; do
        [ -n "$s" ] || continue
        if [ "$idx" = "$shard" ]; then
          add_script "$s"
          found=1
        fi
      done < <(real_herdr_assignments)
      ;;
    *)
      die "unknown lane '$want' (see --list-lanes)"
      ;;
  esac
  [ "$found" -eq 1 ] || die "lane '$want' selected no tests"
}

run_coverage_guard() {
  local tmp missing extra a b shard serial_ms serial_max_ms=0
  local p1_ms p2_ms parallel_max_ms parallel_imbalance_ms
  local -a saved_scripts=()
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-coverage.XXXXXX")

  all_repo_tests | LC_ALL=C sort -u >"$tmp/all"
  list_proven_isolated | LC_ALL=C sort -u >"$tmp/proven"
  list_portable_parallel_1 | LC_ALL=C sort -u >"$tmp/s1"
  list_portable_parallel_2 | LC_ALL=C sort -u >"$tmp/s2"

  cat "$tmp/s1" "$tmp/s2" | LC_ALL=C sort | uniq -d >"$tmp/shard_dups"
  if [ -s "$tmp/shard_dups" ]; then
    log "coverage guard: portable parallel shards share scripts:"
    cat "$tmp/shard_dups" >&2
    rm -rf "$tmp"
    return 1
  fi
  cat "$tmp/s1" "$tmp/s2" | LC_ALL=C sort -u >"$tmp/shards_union"
  missing=$(comm -23 "$tmp/proven" "$tmp/shards_union" || true)
  extra=$(comm -13 "$tmp/proven" "$tmp/shards_union" || true)
  if [ -n "$missing" ] || [ -n "$extra" ]; then
    log "coverage guard: portable shards must equal the proven-isolated set"
    [ -z "$missing" ] || { log "missing from shards:"; printf '%s\n' "$missing" >&2; }
    [ -z "$extra" ] || { log "extra beyond proven:"; printf '%s\n' "$extra" >&2; }
    rm -rf "$tmp"
    return 1
  fi

  # Serial (whole lane and each CI shard) + Herdr lane listings without
  # disturbing a caller's selection.
  saved_scripts=("${SCRIPTS[@]+"${SCRIPTS[@]}"}")
  SCRIPTS=()
  select_lane portable-serial
  printf '%s\n' "${SCRIPTS[@]+"${SCRIPTS[@]}"}" | LC_ALL=C sort -u >"$tmp/serial"
  : >"$tmp/serial_shards_raw"
  shard=1
  while [ "$shard" -le "$PORTABLE_SERIAL_SHARDS" ]; do
    SCRIPTS=()
    select_lane "portable-serial-${shard}of${PORTABLE_SERIAL_SHARDS}"
    if [ "${#SCRIPTS[@]}" -eq 0 ]; then
      log "coverage guard: portable serial shard $shard of $PORTABLE_SERIAL_SHARDS is empty"
      SCRIPTS=("${saved_scripts[@]+"${saved_scripts[@]}"}")
      rm -rf "$tmp"
      return 1
    fi
    printf '%s\n' "${SCRIPTS[@]}" >>"$tmp/serial_shards_raw"
    serial_ms=$(printf '%s\n' "${SCRIPTS[@]}" | portable_serial_lane_weight)
    [ "$serial_ms" -le "$serial_max_ms" ] || serial_max_ms=$serial_ms
    if [ "$serial_ms" -gt "$PORTABLE_SERIAL_MAX_WEIGHT_MS" ] && [ "${#SCRIPTS[@]}" -ne 1 ]; then
      printf '%s\n' "shard ${shard}: ${serial_ms}ms n=${#SCRIPTS[@]}" >>"$tmp/over_budget_multi"
    fi
    shard=$((shard + 1))
  done
  SCRIPTS=()
  select_family real-herdr-gated
  printf '%s\n' "${SCRIPTS[@]+"${SCRIPTS[@]}"}" | LC_ALL=C sort -u >"$tmp/herdr"
  : >"$tmp/herdr_shards_raw"
  shard=1
  while [ "$shard" -le "$REAL_HERDR_SHARDS" ]; do
    SCRIPTS=()
    select_lane "real-herdr-gated-${shard}of${REAL_HERDR_SHARDS}"
    if [ "${#SCRIPTS[@]}" -eq 0 ]; then
      log "coverage guard: real-Herdr shard $shard of $REAL_HERDR_SHARDS is empty"
      SCRIPTS=("${saved_scripts[@]+"${saved_scripts[@]}"}")
      rm -rf "$tmp"
      return 1
    fi
    printf '%s\n' "${SCRIPTS[@]}" >>"$tmp/herdr_shards_raw"
    shard=$((shard + 1))
  done
  SCRIPTS=("${saved_scripts[@]+"${saved_scripts[@]}"}")

  # Every real-Herdr script runs in exactly one CI shard: no duplicate work
  # across runners, and no script silently left out of the required lane.
  LC_ALL=C sort "$tmp/herdr_shards_raw" | uniq -d >"$tmp/herdr_shard_dups"
  if [ -s "$tmp/herdr_shard_dups" ]; then
    log "coverage guard: real-Herdr shards share scripts:"
    cat "$tmp/herdr_shard_dups" >&2
    rm -rf "$tmp"
    return 1
  fi
  LC_ALL=C sort -u "$tmp/herdr_shards_raw" >"$tmp/herdr_shards"
  missing=$(comm -23 "$tmp/herdr" "$tmp/herdr_shards" || true)
  extra=$(comm -13 "$tmp/herdr" "$tmp/herdr_shards" || true)
  if [ -n "$missing" ] || [ -n "$extra" ]; then
    log "coverage guard: real-Herdr shards must equal the real-herdr-gated family"
    [ -z "$missing" ] || { log "missing from real-Herdr shards:"; printf '%s\n' "$missing" >&2; }
    [ -z "$extra" ] || { log "extra beyond real-herdr-gated family:"; printf '%s\n' "$extra" >&2; }
    rm -rf "$tmp"
    return 1
  fi

  # Every serial script runs in exactly one CI shard: no duplicate work across
  # runners, and no script silently left out of the required lane.
  LC_ALL=C sort "$tmp/serial_shards_raw" | uniq -d >"$tmp/serial_shard_dups"
  if [ -s "$tmp/serial_shard_dups" ]; then
    log "coverage guard: portable serial shards share scripts:"
    cat "$tmp/serial_shard_dups" >&2
    rm -rf "$tmp"
    return 1
  fi
  LC_ALL=C sort -u "$tmp/serial_shards_raw" >"$tmp/serial_shards"
  missing=$(comm -23 "$tmp/serial" "$tmp/serial_shards" || true)
  extra=$(comm -13 "$tmp/serial" "$tmp/serial_shards" || true)
  if [ -n "$missing" ] || [ -n "$extra" ]; then
    log "coverage guard: portable serial shards must equal the portable serial lane"
    [ -z "$missing" ] || { log "missing from serial shards:"; printf '%s\n' "$missing" >&2; }
    [ -z "$extra" ] || { log "extra beyond serial lane:"; printf '%s\n' "$extra" >&2; }
    rm -rf "$tmp"
    return 1
  fi

  for pair in "shards_union:serial" "shards_union:herdr" "serial:herdr"; do
    a=${pair%%:*}
    b=${pair#*:}
    comm -12 "$tmp/$a" "$tmp/$b" >"$tmp/overlap"
    if [ -s "$tmp/overlap" ]; then
      log "coverage guard: overlap between $a and $b:"
      cat "$tmp/overlap" >&2
      rm -rf "$tmp"
      return 1
    fi
  done

  cat "$tmp/shards_union" "$tmp/serial" "$tmp/herdr" | LC_ALL=C sort >"$tmp/union_raw"
  uniq -d "$tmp/union_raw" >"$tmp/union_dups"
  if [ -s "$tmp/union_dups" ]; then
    log "coverage guard: duplicate scripts across lanes:"
    cat "$tmp/union_dups" >&2
    rm -rf "$tmp"
    return 1
  fi
  LC_ALL=C sort -u "$tmp/union_raw" >"$tmp/union"
  missing=$(comm -23 "$tmp/all" "$tmp/union" || true)
  extra=$(comm -13 "$tmp/all" "$tmp/union" || true)
  if [ -n "$missing" ] || [ -n "$extra" ]; then
    log "coverage guard: union of portable shards + portable serial + Herdr must equal tests/*.test.sh"
    [ -z "$missing" ] || { log "missing from union:"; printf '%s\n' "$missing" >&2; }
    [ -z "$extra" ] || { log "extra beyond inventory:"; printf '%s\n' "$extra" >&2; }
    rm -rf "$tmp"
    return 1
  fi

  awk 'FNR == NR { hinted[$1] = 1; next } NF && !($1 in hinted)' \
    <(all_duration_hints) "$tmp/union" >"$tmp/missing_budgets"
  if [ -s "$tmp/missing_budgets" ]; then
    log "coverage guard: required lane scripts lack duration baselines:"
    cat "$tmp/missing_budgets" >&2
    rm -rf "$tmp"
    return 1
  fi

  if [ -x "$ROOT/bin/fm-test-isolation-proof.sh" ]; then
    "$ROOT/bin/fm-test-isolation-proof.sh" --list | LC_ALL=C sort -u >"$tmp/proof_list"
    if ! cmp -s "$tmp/proven" "$tmp/proof_list"; then
      log "coverage guard: embedded proven-isolated set diverges from bin/fm-test-isolation-proof.sh --list"
      comm -3 "$tmp/proven" "$tmp/proof_list" >&2 || true
      rm -rf "$tmp"
      return 1
    fi
  fi

  if [ -s "$tmp/over_budget_multi" ]; then
    log "coverage guard: a portable serial shard packs above the ${PORTABLE_SERIAL_MAX_WEIGHT_MS}ms target with more than one script"
    cat "$tmp/over_budget_multi" >&2
    rm -rf "$tmp"
    return 1
  fi

  # Deadline feasibility: every CI lane's budgeted schedule must fit the job
  # ceiling tier it runs under (bin/fm-ci-deadlines.sh owns the reserves).
  if ! [ -f "$ROOT/bin/fm-ci-deadlines.sh" ]; then
    log "coverage guard: bin/fm-ci-deadlines.sh is missing, so lane deadlines cannot be proven"
    rm -rf "$tmp"
    return 1
  fi
  # shellcheck source=bin/fm-ci-deadlines.sh
  . "$ROOT/bin/fm-ci-deadlines.sh" || { rm -rf "$tmp"; return 1; }
  : >"$tmp/deadline_fail"
  {
    list_portable_parallel_1 | check_lane_deadline portable-parallel-1 || echo x >>"$tmp/deadline_fail"
    list_portable_parallel_2 | check_lane_deadline portable-parallel-2 || echo x >>"$tmp/deadline_fail"
    shard=1
    while [ "$shard" -le "$PORTABLE_SERIAL_SHARDS" ]; do
      portable_serial_assignments | awk -F '\t' -v want="$shard" '$1 == want { print $2 }' \
        | check_lane_deadline "portable-serial-${shard}of${PORTABLE_SERIAL_SHARDS}" \
        || echo x >>"$tmp/deadline_fail"
      shard=$((shard + 1))
    done
    shard=1
    while [ "$shard" -le "$REAL_HERDR_SHARDS" ]; do
      real_herdr_assignments | awk -F '\t' -v want="$shard" '$1 == want { print $2 }' \
        | check_lane_deadline "real-herdr-gated-${shard}of${REAL_HERDR_SHARDS}" \
        || echo x >>"$tmp/deadline_fail"
      shard=$((shard + 1))
    done
    list_family_scripts hc | check_lane_deadline hc || echo x >>"$tmp/deadline_fail"
  }
  if [ -s "$tmp/deadline_fail" ]; then
    rm -rf "$tmp"
    return 1
  fi

  p1_ms=$(list_portable_parallel_1 | portable_serial_lane_weight)
  p2_ms=$(list_portable_parallel_2 | portable_serial_lane_weight)
  parallel_max_ms=$p1_ms
  [ "$p2_ms" -le "$parallel_max_ms" ] || parallel_max_ms=$p2_ms
  parallel_imbalance_ms=$((p1_ms - p2_ms))
  [ "$parallel_imbalance_ms" -ge 0 ] || parallel_imbalance_ms=$((-parallel_imbalance_ms))

  # Unhinted counts are reported for parity with the packing estimates; the
  # missing-baseline refusal above keeps both at zero on a passing guard.
  printf 'FM_TEST_COVERAGE ok total=%s parallel=%s parallel_max_ms=%s parallel_imbalance_ms=%s parallel_unhinted=%s serial=%s serial_shards=%s serial_unhinted=%s serial_max_ms=%s serial_budget_ms=%s herdr=%s herdr_shards=%s\n' \
    "$(wc -l <"$tmp/all" | tr -d ' ')" \
    "$(wc -l <"$tmp/shards_union" | tr -d ' ')" \
    "$parallel_max_ms" \
    "$parallel_imbalance_ms" \
    "$(awk 'FNR == NR { hinted[$1] = 1; next } NF && !($1 in hinted)' <(all_duration_hints) "$tmp/shards_union" | wc -l | tr -d ' ')" \
    "$(wc -l <"$tmp/serial" | tr -d ' ')" \
    "$PORTABLE_SERIAL_SHARDS" \
    "$(awk 'FNR == NR { hinted[$1] = 1; next } NF && !($1 in hinted)' <(all_duration_hints) "$tmp/serial" | wc -l | tr -d ' ')" \
    "$serial_max_ms" \
    "$PORTABLE_SERIAL_MAX_WEIGHT_MS" \
    "$(wc -l <"$tmp/herdr" | tr -d ' ')" \
    "$REAL_HERDR_SHARDS"
  rm -rf "$tmp"
  return 0
}

# Fill SCRIPTS with the timing JSON of the newest run attempt of every lane
# artifact under <dir> (contract in the --from-ci-artifacts header note).
select_ci_lane_artifacts() { # <dir>
  local dir=$1 entry name lane attempt previous_lane previous_attempt json found
  local -a found_artifacts=() newest=()
  [ -d "$dir" ] && [ ! -L "$dir" ] || die "--from-ci-artifacts directory not found: $dir"
  for entry in "$dir"/* "$dir"/.[!.]*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    name=${entry##*/}
    [ -d "$entry" ] && [ ! -L "$entry" ] \
      || die "--from-ci-artifacts entry is not an artifact directory: $name"
    [[ "$name" =~ ^fm-test-timing-([a-z0-9-]+)-attempt-([1-9][0-9]{0,3})$ ]] \
      || die "--from-ci-artifacts entry is not a lane artifact named fm-test-timing-<lane>-attempt-<N>: $name"
    found_artifacts+=("${BASH_REMATCH[1]} ${BASH_REMATCH[2]}")
  done
  [ "${#found_artifacts[@]}" -gt 0 ] || die "--from-ci-artifacts found no lane artifacts in $dir"
  # Lane then numeric attempt order, so the last row of each lane is its newest.
  previous_lane=
  previous_attempt=
  while read -r lane attempt; do
    if [ "$lane" = "$previous_lane" ]; then
      log "aggregate: lane $lane attempt $previous_attempt superseded by rerun attempt $attempt"
      newest[${#newest[@]} - 1]="$lane $attempt"
    else
      newest+=("$lane $attempt")
    fi
    previous_lane=$lane
    previous_attempt=$attempt
  done < <(printf '%s\n' "${found_artifacts[@]}" | LC_ALL=C sort -k1,1 -k2,2n)
  for entry in "${newest[@]}"; do
    lane=${entry% *}
    attempt=${entry##* }
    found=0
    while IFS= read -r json; do
      SCRIPTS+=("$json")
      found=1
    done < <(find "$dir/fm-test-timing-$lane-attempt-$attempt" -type f -name 'fm-test-timing-*.json' | LC_ALL=C sort)
    [ "$found" -eq 1 ] \
      || die "--from-ci-artifacts lane $lane attempt $attempt holds no timing JSON"
  done
}

aggregate_timing_json() {
  local out=$1
  shift
  [ "$#" -gt 0 ] || die "--aggregate-json requires at least one input timing JSON"
  command -v python3 >/dev/null 2>&1 || die "--aggregate-json requires python3"
  python3 - "$out" "$ROOT/bin/fm-test-supervisor.py" "$@" <<'PY'
import importlib.util, json, os, pathlib, sys, tempfile

out = pathlib.Path(sys.argv[1])
supervisor_path = pathlib.Path(sys.argv[2])
spec = importlib.util.spec_from_file_location("fm_test_supervisor", supervisor_path)
supervisor = importlib.util.module_from_spec(spec)
sys.modules["fm_test_supervisor"] = supervisor
spec.loader.exec_module(supervisor)
lanes, scripts = [], []
summary = {
    "lanes": 0, "total": 0, "failed": 0, "skipped_gate": 0,
    "duration_budget_exceeded": 0, "duration_budget_missing": 0,
    "enforced_duration_budget_exceeded": 0,
    "enforced_duration_budget_missing": 0,
    "critical_path_duration_ms": 0,
}
errors = []
attempt_sources = {}
for path_text in sys.argv[3:]:
    path = pathlib.Path(path_text)
    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        errors.append(f"{path}: invalid JSON: {exc}")
        continue
    valid, reason = supervisor.validate_artifact_document(doc)
    if not valid:
        errors.append(f"{path}: {reason}")
        continue
    rows = doc["scripts"]
    for row in rows:
        identity = (row["path"], row["attempt"])
        previous = attempt_sources.get(identity)
        if previous is not None:
            errors.append(
                f"duplicate attempt identity path={identity[0]!r} attempt={identity[1]} "
                f"across lane artifacts {previous} and {path}"
            )
        else:
            attempt_sources[identity] = path
    lane_summary = doc["summary"]
    metrics = supervisor.artifact_terminal_metrics(rows)
    budget_mode = doc["duration_budget_mode"]
    lanes.append({
        "path": str(path), "run_id": doc.get("run_id"),
        "selection": doc.get("selection"), "started_at": doc.get("started_at"),
        "finished_at": doc.get("finished_at"), "summary": lane_summary,
        "duration_budget_mode": budget_mode,
    })
    summary["lanes"] += 1
    summary["total"] += metrics["total"]
    summary["failed"] += supervisor.artifact_failed_script_count(rows, budget_mode)
    summary["skipped_gate"] += metrics["skipped_gate"]
    summary["duration_budget_exceeded"] += metrics["duration_budget_exceeded"]
    summary["duration_budget_missing"] += metrics["duration_budget_missing"]
    if budget_mode == "enforce":
        summary["enforced_duration_budget_exceeded"] += metrics["duration_budget_exceeded"]
        summary["enforced_duration_budget_missing"] += metrics["duration_budget_missing"]
    summary["critical_path_duration_ms"] = max(
        summary["critical_path_duration_ms"],
        max((int(row.get("duration_ms") or 0) for row in rows), default=0),
    )
    for row in rows:
        item = dict(row)
        item["lane_selection"] = doc.get("selection")
        item["lane_run_id"] = doc.get("run_id")
        scripts.append(item)
if errors:
    for problem in errors:
        print(f"fm-test-run: aggregate rejected: {problem}", file=sys.stderr)
    raise SystemExit(1)
lanes.sort(key=lambda lane: (lane.get("selection") or "", lane.get("path") or ""))
scripts.sort(key=lambda row: (-int(row.get("duration_ms") or 0), row.get("path") or "", row.get("lane_selection") or ""))
aggregate = {
    "schema_version": 2, "kind": "fm-test-aggregate", "complete": True,
    "lanes": lanes, "summary": summary, "scripts": scripts, "slowest": scripts[:15],
}
out.parent.mkdir(parents=True, exist_ok=True)
fd, temporary_name = tempfile.mkstemp(prefix=f".{out.name}.tmp.", dir=out.parent)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as stream:
        json.dump(aggregate, stream, indent=2, sort_keys=True)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())
    os.replace(temporary_name, out)
    directory_fd = os.open(out.parent, os.O_RDONLY)
    try:
        os.fsync(directory_fd)
    finally:
        os.close(directory_fd)
finally:
    try:
        os.unlink(temporary_name)
    except FileNotFoundError:
        pass
print(
    f"FM_TEST_AGGREGATE lanes={summary['lanes']} total={summary['total']} "
    f"failed={summary['failed']} skipped_gate={summary['skipped_gate']} "
    f"critical_path_duration_ms={summary['critical_path_duration_ms']}"
)
if (
    summary["failed"]
    or summary["enforced_duration_budget_exceeded"]
    or summary["enforced_duration_budget_missing"]
):
    raise SystemExit(1)
PY
}

all_repo_tests() {
  # Deterministic lexical order (same as bash glob expansion under LC_ALL=C).
  local f
  # shellcheck disable=SC2035
  for f in tests/*.test.sh; do
    [ -f "$f" ] || continue
    printf '%s\n' "$f"
  done | LC_ALL=C sort
}

normalize_script_path() {
  local p=$1
  case "$p" in
    /*) printf '%s\n' "$p" ;;
    tests/*|./tests/*)
      p=${p#./}
      printf '%s\n' "$p"
      ;;
    *.test.sh)
      if [ -f "tests/$p" ]; then
        printf 'tests/%s\n' "$p"
      else
        printf '%s\n' "$p"
      fi
      ;;
    *)
      printf '%s\n' "$p"
      ;;
  esac
}

# Append unique relative-or-absolute script paths to SCRIPTS.
add_script() {
  local p existing
  p=$(normalize_script_path "$1")
  for existing in "${SCRIPTS[@]+"${SCRIPTS[@]}"}"; do
    [ "$existing" = "$p" ] && return 0
  done
  SCRIPTS+=("$p")
}

select_all() {
  local s
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    add_script "$s"
  done < <(all_repo_tests)
}

select_portable() {
  local s
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    family_for_basename_into "${s##*/}"
    [ "$FAMILY_FOR_BASENAME" = real-herdr-gated ] && continue
    add_script "$s"
  done < <(all_repo_tests)
}

# Paths of one family, without touching the caller's selection.
list_family_scripts() {  # <family>
  local s
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    family_for_basename_into "${s##*/}"
    [ "$FAMILY_FOR_BASENAME" = "$1" ] && printf '%s\n' "$s"
  done < <(all_repo_tests)
  return 0
}

select_family() {
  local want=$1 s found=0
  [ -n "$want" ] || die "--family requires a name"
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    family_for_basename_into "${s##*/}"
    if [ "$FAMILY_FOR_BASENAME" = "$want" ]; then
      add_script "$s"
      found=1
    fi
  done < <(all_repo_tests)
  [ "$found" -eq 1 ] || die "no tests mapped to family '$want'"
}

families_for_test_reference() {  # <needle>...
  local s needle
  local found=0
  local -a needles=()
  for needle in "$@"; do needles+=(-e "$needle"); done
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    if grep -Fq "${needles[@]}" "$s"; then
      family_for_basename "$(basename "$s")"
      found=1
    fi
  done < <(all_repo_tests)
  [ "$found" -eq 1 ]
}

scripts_for_test_reference() {
  local needle=$1 s
  local found=0
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    if grep -Fq "$needle" "$s"; then
      printf '__script__:%s\n' "$(basename "$s")"
      found=1
    fi
  done < <(all_repo_tests)
  [ "$found" -eq 1 ]
}

# bin/ scripts other than <needle> itself that name <needle>.
bin_consumers_of() {
  local needle=$1 b
  for b in bin/*.sh bin/backends/*.sh; do
    [ -f "$b" ] || continue
    [ "$(basename "$b")" = "$needle" ] || ! grep -Fq "$needle" "$b" || printf '%s\n' "$b"
  done
}

# An unmapped bin/ path has no curated family of its own. Its blast radius is
# the tests that name it, plus the curated families of the bin/ scripts that
# consume it. Direct test references resolve per script (above) while consumer
# scripts resolve back through the curated map, so genuine family-level
# coupling a maintainer recorded is preserved while an incidental single-script
# reference no longer selects that script's whole family.
BIN_FALLBACK_DEPTH=0
families_for_unmapped_bin() {
  local path=$1 needle consumer out found=0
  needle=$(basename "$path")
  if out=$(scripts_for_test_reference "$needle"); then
    printf '%s\n' "$out"
    found=1
  fi
  if [ "$BIN_FALLBACK_DEPTH" -lt 2 ]; then
    BIN_FALLBACK_DEPTH=$((BIN_FALLBACK_DEPTH + 1))
    while IFS= read -r consumer; do
      [ -n "$consumer" ] || continue
      out=$(families_for_changed_path "$consumer" | grep -v '^__unmapped__:' || true)
      if [ -n "$out" ]; then
        printf '%s\n' "$out"
        found=1
      fi
    done < <(bin_consumers_of "$needle")
    BIN_FALLBACK_DEPTH=$((BIN_FALLBACK_DEPTH - 1))
  fi
  [ "$found" -eq 1 ]
}

# Conservative path → family map. Over-selects rather than under-selects.
# Never expands to the complete suite.
# Conservative path → family map. Over-selects rather than under-selects.
# Never expands to the complete suite.
families_for_changed_path() {
  local path=$1 fixture_ref capture_ref
  case "$path" in
    bin/fm-remote*|bin/fm-secondmate*)
      printf '%s\n' "__script__:fm-remote-inherit-generation.test.sh"
      ;;
  esac
  case "$path" in
    tests/fm-backend-herdr-eventwait.test.py)
      printf '%s\n' real-herdr-gated
      printf '%s\n' backend-dispatch
      ;;
    tests/*.test.sh)
      # A single test file change selects only that script via basename family
      # resolution in the caller; emit a marker family of __script__
      printf '%s\n' "__script__:$(basename "$path")"
      ;;
    bin/fm-test-run.sh)
      # Deliberately the WHOLE family, not just the two contract tests. This
      # runner executes every pure-contract-unit script, so a change to it is
      # only proven by running them: its own contract test passing says the
      # runner's logic is right, not that the suite it drives still runs.
      printf '%s\n' pure-contract-unit
      # Only this script wraps each suite in run_script_bounded's fixture Git
      # isolation, and only a standalone-family script proves it.
      printf '%s\n' "__script__:fm-test-fixtures.test.sh"
      ;;
    bin/fm-test-supervisor.py|bin/fm-ci-deadlines.sh)
      # The credential-domain executor and its deadline budget run every
      # selected script, so prove them the same way as the runner itself.
      printf '%s\n' pure-contract-unit
      ;;
    bin/fm-test-isolation-proof.sh)
      # Same reason as the runner above: the proof drives every
      # pure-contract-unit script. It runs each candidate directly, never
      # through run_script_bounded, so it cannot regress fixture Git isolation.
      printf '%s\n' pure-contract-unit
      ;;
    bin/fm-test-tap-verify.sh)
      printf '%s\n' "__script__:fm-test-tap-verify.test.sh"
      ;;
    bin/fm-test-linux.sh|tests/linux/Dockerfile)
      printf '%s\n' "__script__:fm-test-linux.test.sh"
      ;;
    bin/backends/herdr*|bin/fm-herdr-lab.sh|tests/herdr-test-safety.sh|tests/herdr-client-pair-fixture.sh)
      printf '%s\n' real-herdr-gated
      printf '%s\n' backend-dispatch
      printf '%s\n' pure-contract-unit
      ;;
    bin/fm-herdr-session-cleanup.sh)
      printf '%s\n' session-bootstrap
      printf '%s\n' real-herdr-gated
      printf '%s\n' backend-dispatch
      ;;
    bin/backends/zellij*|tests/zellij-test-safety.sh)
      printf '%s\n' zellij
      printf '%s\n' backend-dispatch
      ;;
    bin/backends/cmux*|tests/cmux-test-safety.sh)
      printf '%s\n' cmux
      printf '%s\n' backend-dispatch
      ;;
    bin/backends/paseo*)
      printf '%s\n' paseo
      printf '%s\n' backend-dispatch
      ;;
    bin/backends/rex*|bin/fm-rex-marks.sh|tests/rex-test-safety.sh)
      printf '%s\n' rex
      printf '%s\n' backend-dispatch
      ;;
    bin/backends/tern*|tests/tern-test-safety.sh)
      printf '%s\n' tern
      printf '%s\n' backend-dispatch
      ;;
    bin/backends/hc.sh|bin/fm-hc-lab.sh|tests/hc-test-safety.sh)
      printf '%s\n' hc
      printf '%s\n' backend-dispatch
      printf '%s\n' "__script__:fm-backend-hc-liveness-live-e2e.test.sh"
      ;;
    bin/fm-install-hc.sh|bin/fm-hc-ci-cleanup.sh)
      printf '%s\n' pure-contract-unit
      # Pin or cleanup changes also select the hc family so the real lane's
      # coverage re-runs, mirroring the real-herdr-gated arm above.
      printf '%s\n' hc
      ;;
    bin/backends/orca*|bin/backends/tmux.sh)
      printf '%s\n' backend-dispatch
      printf '%s\n' orca
      ;;
    bin/backends/t3code*|bin/fm-t3-mcp.mjs)
      printf '%s\n' backend-dispatch
      families_for_unmapped_bin "$path" || true
      ;;
    tests/t3-fake-*)
      families_for_test_reference "$(basename "$path")" t3-fake-lib.sh \
        || printf '%s\n' "__unmapped__:$path"
      ;;
    bin/fm-backend.sh|bin/fm-backend-hometag-lib.sh)
      printf '%s\n' backend-dispatch
      printf '%s\n' real-herdr-gated
      ;;
    bin/fm-agent-process-lib.sh)
      # The shared harness-process classifier feeds both the tmux and Herdr
      # liveness verdicts, so a change to it is proven by both backends' suites.
      printf '%s\n' backend-dispatch
      printf '%s\n' real-herdr-gated
      printf '%s\n' pure-contract-unit
      ;;
    bin/fm-watch*|bin/fm-classify-lib.sh)
      printf '%s\n' watcher-wake-lock
      printf '%s\n' "__script__:fm-backend-t3code.test.sh"
      ;;
    bin/fm-wake*|bin/fm-inactive-reconcile.sh|bin/fm-discord*|\
    bin/fm-daemon*|bin/fm-turnend-guard*|bin/fm-guard.sh)
      printf '%s\n' watcher-wake-lock
      ;;
    bin/fm-afk*)
      printf '%s\n' afk
      printf '%s\n' real-herdr-gated
      ;;
    bin/fm-supervision-host.sh|bin/fm-supervision-handoff.sh|bin/fm-supervision-engine-lib.sh|\
    bin/fm-branch-report.sh|bin/fm-branch-dispatch.mjs)
      # The supervision host and its parts: its own suite and live guard, plus
      # the Claude Stop hook that runs it.
      printf '%s\n' afk
      printf '%s\n' "__script__:fm-claude-stop-autoarm.test.sh"
      printf '%s\n' live-harness-optin
      ;;
    bin/fm-supervisor-target-lib.sh)
      printf '%s\n' watcher-wake-lock
      printf '%s\n' real-herdr-gated
      printf '%s\n' live-harness-optin
      printf '%s\n' afk
      ;;
    bin/fm-startup-memory-budget.sh|bin/fm-startup-memory-budget-lib.sh)
      printf '%s\n' secondmate
      printf '%s\n' session-bootstrap
      ;;
    bin/fm-secondmate*)
      printf '%s\n' secondmate
      printf '%s\n' "__script__:fm-backend-t3code.test.sh"
      ;;
    bin/fm-remote*|bin/fm-on.sh|bin/fm-home-seed.sh|\
    bin/fm-backlog-handoff.sh|bin/fm-backlog-receive.sh|bin/fm-procevent-remote-reply.sh|\
    bin/fm-config-inherit-lib.sh|bin/fm-config-push.sh|bin/fm-shared*|\
    bin/fm-stow-cascade.sh)
      printf '%s\n' secondmate
      ;;
    bin/fm-session-start.sh|bin/fm-fleet-sync.sh|\
    bin/fm-sessionstart-nudge.sh|bin/fm-startup-network.sh|bin/fm-tangle*|bin/fm-update.sh|\
    bin/fm-gate-refuse*|bin/fm-lock*)
      printf '%s\n' session-bootstrap
      ;;
    bin/fm-bootstrap.sh)
      printf '%s\n' session-bootstrap
      printf '%s\n' "__script__:fm-brief.test.sh"
      ;;
    bin/fm-quota-axi-lib.sh)
      printf '%s\n' session-bootstrap
      printf '%s\n' "__script__:fm-procevent-quota.test.sh"
      printf '%s\n' "__script__:fm-quota-choose.test.sh"
      printf '%s\n' "__script__:fm-dispatch-resolve.test.sh"
      printf '%s\n' "__script__:fm-claude-account-quota.test.sh"
      printf '%s\n' "__script__:fm-codex-account-quota.test.sh"
      ;;
    bin/fm-procevent-quota.sh)
      printf '%s\n' "__script__:fm-procevent-quota.test.sh"
      ;;
    bin/fm-quota-choose.sh)
      printf '%s\n' "__script__:fm-quota-choose.test.sh"
      ;;
    bin/fm-claude-account-quota.sh)
      printf '%s\n' "__script__:fm-claude-account-quota.test.sh"
      ;;
    bin/fm-codex-account-quota.sh)
      printf '%s\n' "__script__:fm-codex-account-quota.test.sh"
      ;;
    bin/fm-account-quota-lib.sh)
      printf '%s\n' "__script__:fm-claude-account-quota.test.sh"
      printf '%s\n' "__script__:fm-codex-account-quota.test.sh"
      ;;
    bin/fm-dispatch-resolve.sh)
      printf '%s\n' "__script__:fm-dispatch-resolve.test.sh"
      ;;
    bin/fm-capacity.sh)
      printf '%s\n' "__script__:fm-capacity.test.sh"
      printf '%s\n' "__script__:fm-capacity-auto.test.sh"
      printf '%s\n' "__script__:fm-project-capacity.test.sh"
      printf '%s\n' "__script__:fm-lane-capacity-integration.test.sh"
      ;;
    bin/fm-lane-vitals-lib.sh)
      printf '%s\n' "__script__:fm-lane-vitals.test.sh"
      printf '%s\n' "__script__:fm-capacity-auto.test.sh"
      printf '%s\n' "__script__:fm-lane-capacity-integration.test.sh"
      ;;
    bin/fm-env-lib.sh)
      # The one .env accessor, sourced by bin/fm-x-lib.sh (Relay token),
      # bin/fm-dispatch-resolve.sh (TYPESAFE_API_KEY), and
      # bin/fm-mail-check.sh (FM_MAIL_CHECK_BUDGET).
      printf '%s\n' pr-forge
      printf '%s\n' "__script__:fm-dispatch-resolve.test.sh"
      printf '%s\n' "__script__:fm-mail-check.test.sh"
      ;;
    .pi/extensions/fm-primary-read-repetition.ts|.pi/extensions/lib/fm-primary-read-repetition-policy.ts|tests/fixtures/fm-read-repetition-sdk.mjs|tests/fixtures/fm-read-repetition-live.mjs)
      printf '%s\n' __script__:fm-read-repetition.test.sh
      printf '%s\n' __script__:fm-read-repetition-live.test.sh
      printf '%s\n' __script__:fm-pi-primary-types.test.sh
      ;;
    tests/fixtures/fm-claude-request-capture.py)
      printf '%s\n' __script__:fm-claude-tool-exclude-live.test.sh
      ;;
    .pi/extensions/fm-branch-supervision.ts|.pi/extensions/lib/fm-async-exec.ts|\
    .pi/extensions/lib/fm-branch-dispatch.ts|.pi/extensions/lib/fm-native-contract.ts)
      # The portable suites that actually load these files, named one by one.
      # Left unmapped, a Pi extension library resolves through the reference
      # scan, which widens to each referencing suite's WHOLE family - and
      # these suites sit in four different families, so that pulls in dozens
      # of suites with nothing to do with Pi.
      printf '%s\n' __script__:fm-pi-branch-extension.test.sh
      printf '%s\n' __script__:fm-pi-watch-extension.test.sh
      printf '%s\n' __script__:fm-calm-pi-extension.test.sh
      printf '%s\n' __script__:fm-watch-recovery-loop.test.sh
      printf '%s\n' __script__:fm-wake-queue.test.sh
      printf '%s\n' __script__:fm-pi-primary-types.test.sh
      printf '%s\n' __script__:fm-supervision-host.test.sh
      printf '%s\n' __script__:fm-supervision-host-drain.test.sh
      printf '%s\n' __script__:fm-supervision-host-hook.test.sh
      printf '%s\n' __script__:fm-supervision-host-park.test.sh
      # Whether an arriving outcome still lets the captain type is a fact only
      # a real Pi TUI can answer, so the live guards are selected too.
      printf '%s\n' live-harness-optin
      ;;
    .pi/extensions/lib/fm-operational-input.ts)
      # The same rule for the operational-input library, whose reach is wider:
      # every Pi extension that classifies or encodes operational text.
      printf '%s\n' __script__:fm-pi-windows-shell-invocation.test.sh
      printf '%s\n' __script__:fm-pi-branch-extension.test.sh
      printf '%s\n' __script__:fm-pi-watch-extension.test.sh
      printf '%s\n' __script__:fm-calm-pi-extension.test.sh
      printf '%s\n' __script__:fm-watch-recovery-loop.test.sh
      printf '%s\n' __script__:fm-turnend-guard.test.sh
      printf '%s\n' __script__:fm-sessionstart-nudge.test.sh
      printf '%s\n' __script__:fm-pi-primary-types.test.sh
      printf '%s\n' live-harness-optin
      ;;
    .claude/mods/firstmate-calm/*|.pi/extensions/lib/fm-calm-working-ship.ts|\
    .pi/extensions/lib/fm-calm-working-ship-sprite.ts|\
    .pi/extensions/lib/fm-calm-working-spaceship.ts)
      # The Claude Code Calm mod, the sprite core it shares with the Pi Calm
      # extension, and the Pi-only spaceship variant: the portable Node checks, the
      # Pi suites that draw the shared sprite and the banner, the Pi typecheck, and
      # the Claude-dependent guards.
      printf '%s\n' __script__:fm-calm-claude-mod.test.sh
      printf '%s\n' __script__:fm-calm-pi-extension.test.sh
      printf '%s\n' __script__:fm-pi-primary-types.test.sh
      printf '%s\n' live-harness-optin
      ;;
    .agents/hooks.json|bin/fm-sessionstart-agy.sh)
      printf '%s\n' session-bootstrap
      printf '%s\n' watcher-wake-lock
      printf '%s\n' pure-contract-unit
      printf '%s\n' live-harness-optin
      ;;
    bin/fm-sessionstart-run.sh|.claude/settings.json|.codex/hooks.json|\
    .pi/extensions/fm-primary-turnend-guard.ts)
      # The run tier's two harness-supplied facts (source vocabulary and
      # context-reset stdout injection) only show up against a real harness.
      printf '%s\n' __script__:fm-pi-windows-shell-invocation.test.sh
      printf '%s\n' session-bootstrap
      printf '%s\n' live-harness-optin
      ;;
    bin/fm-extension*.mjs|bin/fm-extension.sh|docs/examples/process-event-extension/*)
      printf '%s\n' __script__:fm-extension-binding.test.sh
      printf '%s\n' __script__:fm-procevent-extension-errors.test.sh
      ;;
    bin/fm-procevent.sh|bin/fm-procevent-lib.sh|bin/fm-procevent-extension-capture.pl)
      printf '%s\n' __script__:fm-extension-binding.test.sh
      printf '%s\n' __script__:fm-procevent-extension-errors.test.sh
      printf '%s\n' __script__:fm-procevent.test.sh
      printf '%s\n' __script__:fm-procevent-when.test.sh
      printf '%s\n' __script__:fm-remote-reply.test.sh
      ;;
    bin/fm-timeout-lib.sh)
      # The shared hard bound: session start's runtime bound, the fleet/bearings
      # snapshots, the vendor auth probe, the stow cascade's per-home step, and
      # the wedge detector's worktree write probe all depend on it.
      printf '%s\n' session-bootstrap
      printf '%s\n' snapshot-bearings
      printf '%s\n' pure-contract-unit
      printf '%s\n' secondmate
      printf '%s\n' watcher-wake-lock
      printf '%s\n' "__script__:fm-procevent-quota.test.sh"
      ;;
    bin/fm-teardown.sh)
      printf '%s\n' pr-forge
      printf '%s\n' "__script__:fm-backend-t3code.test.sh"
      ;;
    bin/fm-pr-*|bin/fm-merge-local.sh|bin/fm-review-diff.sh|\
    bin/fm-x-*|bin/fm-check*|bin/fm-pipeline-spend.sh)
      printf '%s\n' pr-forge
      ;;
    bin/fm-nm-run-lib.sh)
      # Shared no-mistakes run-attribution primitives, sourced by
      # bin/fm-crew-state.sh (pure-contract-unit), bin/fm-teardown.sh's
      # pre-teardown run abort (pr-forge), and bin/fm-rex-marks.sh's
      # validation progress (rex).
      printf '%s\n' pure-contract-unit
      printf '%s\n' pr-forge
      printf '%s\n' rex
      ;;
    bin/fm-control-lib.sh)
      printf '%s\n' backend-dispatch
      printf '%s\n' session-bootstrap
      printf '%s\n' "__script__:fm-quota-choose.test.sh"
      ;;
    bin/fm-composer-lib.sh)
      # The shared shape catalogue is vendor-rendered signal; a change to it
      # re-selects the live guard (fm-composer-matrix-live-e2e) alongside the
      # portable families.
      printf '%s\n' backend-dispatch
      printf '%s\n' pure-contract-unit
      printf '%s\n' live-harness-optin
      ;;
    bin/fm-spawn.sh|bin/fm-send.sh|bin/fm-harness.sh|bin/fm-dispatch-config-lib.sh|\
    bin/fm-peek.sh|bin/fm-composer*)
      printf '%s\n' backend-dispatch
      printf '%s\n' pure-contract-unit
      ;;
    bin/fm-kimi-trust-lib.sh)
      # Kimi's folder-prompt predicates are vendor-rendered signal: the Kimi
      # suite replays recorded prompts, and the live guard
      # (fm-kimi-trust-prompt-live-e2e) asks the installed binary.
      printf '%s\n' pure-contract-unit
      printf '%s\n' live-harness-optin
      ;;
    bin/fm-task-inbox-lib.sh)
      # The steering-inbox record/doorbell/ladder owner: fm-send's data plane
      # (backend-dispatch), the watcher's re-ring check (watcher-wake-lock),
      # and the live doorbell guard against real harnesses.
      printf '%s\n' backend-dispatch
      printf '%s\n' watcher-wake-lock
      printf '%s\n' live-harness-optin
      ;;
    bin/fm-bearings-snapshot.sh|bin/fm-fleet-snapshot.sh|bin/fm-fleet-view.sh|bin/fm-contributions.sh|bin/fm-contributions.jq|\
    bin/fm-home-summary-refresh.sh)
      printf '%s\n' snapshot-bearings
      ;;
    bin/fm-install-herdr.sh|bin/fm-install-treehouse.sh|bin/fm-herdr-ci-cleanup.sh)
      printf '%s\n' pure-contract-unit
      # Pin or cleanup changes also select the real-Herdr family so the required
      # lane's contract coverage re-runs.
      printf '%s\n' real-herdr-gated
      ;;
    bin/fm-lint.sh|bin/fm-lint-workflows.sh|bin/fm-install-shellcheck.sh|bin/fm-ci-local.sh|\
    bin/fm-install-actionlint.sh|\
    bin/fm-brief.sh|bin/fm-ensure-agents-md.sh|bin/fm-crew-state.sh|bin/fm-no-mistakes-review.sh|\
    bin/fm-captain-hold.sh|bin/fm-hold-reason-lib.sh|bin/fm-decision-hold.sh|bin/fm-supervision*|bin/fm-transition-lib.sh|\
    bin/fm-tmux-lib.sh|bin/fm-marker-lib.sh|bin/fm-operational-input.sh|bin/fm-tasks-axi-lib.sh|\
    bin/fm-vendor-auth-probe.sh|\
    bin/fm-primary-scope-lib.sh|bin/fm-project-mode.sh|bin/fm-forge-detect.sh|bin/fm-promote.sh|\
    bin/fm-ff-lib.sh|bin/fm-gotmp*|bin/*pretool*)
      printf '%s\n' pure-contract-unit
      ;;
    tests/helpers/fs-event-monitor.py)
      printf '%s\n' "__script__:fm-rtk-fs-events.test.sh"
      printf '%s\n' "__script__:fm-rtk-exec-trace.test.sh"
      ;;
    defaults/crew-dispatch.json)
      printf '%s\n' backend-dispatch
      printf '%s\n' session-bootstrap
      printf '%s\n' live-harness-optin
      ;;
    .agents/skills/quota-array-dispatch/SKILL.md)
      printf '%s\n' pure-contract-unit
      printf '%s\n' live-harness-optin
      ;;
    .agents/skills/harness-adapters/SKILL.md|.agents/skills/harness-adapters/references/*)
      printf '%s\n' pure-contract-unit
      printf '%s\n' live-harness-optin
      ;;
    .agents/skills/lavish-url/assets/*|.agents/skills/lavish-url/enhancers/*)
      # The layers bin/fm-lavish-url.sh injects into every snapshot.
      printf '%s\n' "__script__:fm-lavish-url.test.sh"
      ;;
    .agents/skills/*/SKILL.md)
      printf '%s\n' pure-contract-unit
      ;;
    .github/workflows/ci.yml|.no-mistakes.yaml)
      printf '%s\n' pure-contract-unit
      printf '%s\n' real-herdr-gated
      ;;
    docs/fm-test-portable-shards.md|docs/fm-test-isolation-proof.md|\
    docs/fm-test-isolation-proof.json|tests/fm-test-ci-timings.tsv)
      printf '%s\n' pure-contract-unit
      printf '%s\n' __script__:fm-test-run.test.sh
      ;;
    bin/fm-ci-budget-warn.sh)
      printf '%s\n' __script__:fm-ci-workflow.test.sh
      printf '%s\n' __script__:fm-test-run.test.sh
      ;;
    .github/*|.gitattributes|.tasks.toml|AGENTS.md|CLAUDE.md|CONTRIBUTING.md|\
    docs/configuration.md|docs/supervision-protocols/*)
      printf '%s\n' pure-contract-unit
      ;;
    tests/git-config-helpers.sh)
      # The reference scan is not transitive, so match the two helpers that
      # source this one as well: most suites inherit it only through them.
      families_for_test_reference git-config-helpers.sh lib.sh herdr-test-safety.sh \
        || printf '%s\n' "__unmapped__:$path"
      ;;
    tests/fixtures/*/*)
      # A fixture belongs to whichever suite reads its directory, found by the
      # same reference scan used for shared helpers. Keyed on the directory
      # rather than the file so adding a fixture selects the same suite.
      # A removed fixture directory has no consuming suite left to select.
      fixture_ref=${path#tests/fixtures/}
      fixture_ref=${fixture_ref%%/*}
      if [ -d "tests/fixtures/$fixture_ref" ]; then
        families_for_test_reference "fixtures/$fixture_ref" \
          || printf '%s\n' "__unmapped__:$path"
      fi
      ;;
    tests/captures/*/*)
      # A recorded capture selects the suites that read its directory, by the
      # same rule as a fixture directory.
      capture_ref=${path#tests/captures/}
      capture_ref=${capture_ref%%/*}
      if [ -d "tests/captures/$capture_ref" ]; then
        families_for_test_reference "captures/$capture_ref" \
          || printf '%s\n' "__unmapped__:$path"
      fi
      ;;
    tests/lib.sh|tests/*-helpers.sh|tests/fixtures.sh|tests/*-fixture.sh)
      # Shared top-level test files, selected by the suites that name them.
      # Must stay below the tests/fixtures/*/* arm: a case glob's * spans /, so
      # tests/*-fixture.sh would otherwise swallow a nested
      # tests/fixtures/<dir>/<name>-fixture.sh and scan for its basename
      # instead of the fixture directory its readers actually name.
      families_for_test_reference "$(basename "$path")" \
        || printf '%s\n' "__unmapped__:$path"
      ;;
    bin/*)
      # A deleted script has no consuming suite left to select, the same rule
      # the fixture case above applies. Refusing on its absent mapping would
      # make every retirement branch unable to select its changed tests.
      if [ -e "$path" ]; then
        families_for_unmapped_bin "$path" \
          || printf '%s\n' "__unmapped__:$path"
      fi
      ;;
    tests/*)
      printf '%s\n' "__unmapped__:$path"
      ;;
    README.md|LICENSE|assets/*|docs/*|.gitignore)
      ;;
    *)
      if [ -e "$path" ]; then
        families_for_test_reference "$path" \
          || printf '%s\n' "__unmapped__:$path"
      else
        # A retired source path with no remaining test consumer cannot select
        # a runnable suite. Known source paths above retain their mappings,
        # and a still-referenced removal is found by the same reference scan.
        families_for_test_reference "$path" || true
      fi
      ;;
  esac
}

select_changed() {
  local base=$1 path entry fam script_name s
  local -a wanted_families=()
  local -a wanted_scripts=()

  if ! git -C "$ROOT" rev-parse --verify "$base" >/dev/null 2>&1; then
    die "changed-file base ref not found: $base (pass --base <ref>)"
  fi

  while IFS= read -r path; do
    [ -n "$path" ] || continue
    while IFS= read -r entry; do
      [ -n "$entry" ] || continue
      case "$entry" in
        __script__:*)
          script_name=${entry#__script__:}
          wanted_scripts+=("$script_name")
          ;;
        __unmapped__:*)
          die "no changed-test mapping for source path: ${entry#__unmapped__:}"
          ;;
        *)
          wanted_families+=("$entry")
          ;;
      esac
    done < <(families_for_changed_path "$path")
  done < <(git -C "$ROOT" diff --name-only "${base}...HEAD" 2>/dev/null; \
           git -C "$ROOT" diff --name-only HEAD 2>/dev/null; \
           git -C "$ROOT" ls-files --others --exclude-standard 2>/dev/null)

  # Dedup families
  local f seen_f
  local -a unique_families=()
  for f in "${wanted_families[@]+"${wanted_families[@]}"}"; do
    seen_f=0
    for u in "${unique_families[@]+"${unique_families[@]}"}"; do
      [ "$u" = "$f" ] && { seen_f=1; break; }
    done
    [ "$seen_f" -eq 0 ] && unique_families+=("$f")
  done

  for f in "${unique_families[@]+"${unique_families[@]}"}"; do
    while IFS= read -r s; do
      [ -n "$s" ] || continue
      family_for_basename_into "${s##*/}"
      if [ "$FAMILY_FOR_BASENAME" = "$f" ]; then
        add_script "$s"
      fi
    done < <(all_repo_tests)
  done

  for script_name in "${wanted_scripts[@]+"${wanted_scripts[@]}"}"; do
    if [ -f "tests/$script_name" ]; then
      add_script "tests/$script_name"
    fi
  done

  if [ "${#SCRIPTS[@]}" -eq 0 ]; then
    log "no tests selected for changes vs $base (map is conservative; use --all for the complete suite)"
  fi
}

apply_exclude_families() {
  local s fam keep ex
  local -a kept=()
  [ "${#EXCLUDE_FAMILIES[@]}" -gt 0 ] || return 0
  for s in "${SCRIPTS[@]+"${SCRIPTS[@]}"}"; do
    family_for_basename_into "${s##*/}"
    fam=$FAMILY_FOR_BASENAME
    keep=1
    for ex in "${EXCLUDE_FAMILIES[@]}"; do
      if [ "$fam" = "$ex" ]; then
        keep=0
        break
      fi
    done
    [ "$keep" -eq 1 ] && kept+=("$s")
  done
  SCRIPTS=("${kept[@]+"${kept[@]}"}")
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --portable)
      [ -z "$MODE" ] || die "only one selection mode is allowed"
      MODE=portable
      shift
      ;;
    --all)
      [ -z "$MODE" ] || die "only one selection mode is allowed"
      MODE=all
      shift
      ;;
    --family)
      [ -z "$MODE" ] || die "only one selection mode is allowed"
      [ "$#" -gt 1 ] || die "--family requires a name"
      MODE=family
      FAMILY=$2
      shift 2
      ;;
    --family=*)
      [ -z "$MODE" ] || die "only one selection mode is allowed"
      MODE=family
      FAMILY=${1#--family=}
      shift
      ;;
    --lane)
      [ -z "$MODE" ] || die "only one selection mode is allowed"
      [ "$#" -gt 1 ] || die "--lane requires a name (see --list-lanes)"
      MODE=lane
      LANE=$2
      shift 2
      ;;
    --lane=*)
      [ -z "$MODE" ] || die "only one selection mode is allowed"
      MODE=lane
      LANE=${1#--lane=}
      shift
      ;;
    --proven-isolated)
      [ -z "$MODE" ] || die "only one selection mode is allowed"
      MODE=proven-isolated
      shift
      ;;
    --changed)
      [ -z "$MODE" ] || die "only one selection mode is allowed"
      MODE=changed
      shift
      ;;
    --base)
      [ "$#" -gt 1 ] || die "--base requires a git ref"
      BASE_REF=$2
      shift 2
      ;;
    --base=*)
      BASE_REF=${1#--base=}
      shift
      ;;
    --json)
      [ "$#" -gt 1 ] || die "--json requires a path"
      JSON_PATH=$2
      shift 2
      ;;
    --json=*)
      JSON_PATH=${1#--json=}
      shift
      ;;
    --jobs)
      [ "$#" -gt 1 ] || die "--jobs requires a positive integer"
      JOBS=$2
      JOBS_EXPLICIT=1
      shift 2
      ;;
    --jobs=*)
      JOBS=${1#--jobs=}
      JOBS_EXPLICIT=1
      shift
      ;;
    --duration-baseline-ms)
      [ "$#" -gt 1 ] || die "--duration-baseline-ms requires a positive integer"
      EXPLICIT_DURATION_BASELINE_MS=$2
      shift 2
      ;;
    --duration-baseline-ms=*)
      EXPLICIT_DURATION_BASELINE_MS=${1#--duration-baseline-ms=}
      shift
      ;;
    --enforce-duration-budgets)
      DURATION_BUDGET_MODE=enforce
      shift
      ;;
    --developer-non-enforcing)
      CONTAINMENT_MODE=developer-non-enforcing
      shift
      ;;
    --max-wall-ms)
      [ "$#" -gt 1 ] || die "--max-wall-ms requires a positive integer"
      MAX_WALL_MS=$2
      shift 2
      ;;
    --max-wall-ms=*)
      MAX_WALL_MS=${1#--max-wall-ms=}
      shift
      ;;
    --per-script-timeout-secs)
      [ "$#" -gt 1 ] || die "--per-script-timeout-secs requires a whole number of seconds (0 disables)"
      PER_SCRIPT_TIMEOUT_SECS=$2
      shift 2
      ;;
    --per-script-timeout-secs=*)
      PER_SCRIPT_TIMEOUT_SECS=${1#--per-script-timeout-secs=}
      shift
      ;;
    --list)
      LIST_ONLY=1
      shift
      ;;
    --list-scheduled)
      LIST_SCHEDULED=1
      shift
      ;;
    --list-families)
      LIST_FAMILIES=1
      shift
      ;;
    --list-concurrent-safe-families)
      LIST_CONCURRENT_SAFE_FAMILIES=1
      shift
      ;;
    --concurrent-safe-family-jobs-max)
      [ "$#" -gt 1 ] || die "--concurrent-safe-family-jobs-max requires a family name"
      concurrent_safe_family_jobs_max "$2"
      exit 0
      ;;
    --concurrent-safe-family-jobs-max=*)
      concurrent_safe_family_jobs_max "${1#--concurrent-safe-family-jobs-max=}"
      exit 0
      ;;
    --lane-ceiling-secs)
      [ "$#" -gt 1 ] || die "--lane-ceiling-secs requires a lane name (or hc)"
      lane_ceiling_secs "$2" || die "no CI ceiling tier for lane '$2' (see --list-lanes)"
      exit 0
      ;;
    --list-lanes)
      LIST_LANES=1
      shift
      ;;
    --check-coverage)
      CHECK_COVERAGE=1
      shift
      ;;
    --aggregate-json)
      [ "$#" -gt 1 ] || die "--aggregate-json requires an output path"
      AGGREGATE_OUT=$2
      shift 2
      # Remaining args after options will be collected as inputs below via MODE.
      # For aggregation we accept only input JSON paths as free args after this.
      MODE=aggregate
      ;;
    --from-ci-artifacts)
      [ "$#" -gt 1 ] || die "--from-ci-artifacts requires a directory"
      CI_ARTIFACT_DIR=$2
      shift 2
      ;;
    --exclude-family)
      [ "$#" -gt 1 ] || die "--exclude-family requires a name"
      EXCLUDE_FAMILIES+=("$2")
      shift 2
      ;;
    --exclude-family=*)
      EXCLUDE_FAMILIES+=("${1#--exclude-family=}")
      shift
      ;;
    --fail-on-gate-skip)
      [ "$#" -gt 1 ] || die "--fail-on-gate-skip requires a token (e.g. 'herdr not found')"
      FAIL_ON_GATE_SKIP=$2
      shift 2
      ;;
    --fail-on-gate-skip=*)
      FAIL_ON_GATE_SKIP=${1#--fail-on-gate-skip=}
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      while [ "$#" -gt 0 ]; do
        SCRIPTS+=("$1")
        shift
      done
      ;;
    -*)
      die "unknown option: $1"
      ;;
    *)
      if [ "${MODE:-}" = "aggregate" ]; then
        SCRIPTS+=("$1")
      elif [ -z "$MODE" ] || [ "$MODE" = scripts ]; then
        MODE=scripts
        SCRIPTS+=("$1")
      else
        die "script paths cannot be combined with --$MODE"
      fi
      shift
      ;;
  esac
done

if [ "$LIST_FAMILIES" -eq 1 ]; then
  list_known_families
  exit 0
fi

if [ "$LIST_CONCURRENT_SAFE_FAMILIES" -eq 1 ]; then
  list_concurrent_safe_families
  exit 0
fi

if [ "$LIST_LANES" -eq 1 ]; then
  list_known_lanes
  exit 0
fi

if [ "$CHECK_COVERAGE" -eq 1 ]; then
  run_coverage_guard
  exit $?
fi

if [ -n "$CI_ARTIFACT_DIR" ]; then
  [ "${MODE:-}" = "aggregate" ] || die "--from-ci-artifacts requires --aggregate-json"
  [ "${#SCRIPTS[@]}" -eq 0 ] || die "--from-ci-artifacts cannot be combined with explicit input timing JSON"
  select_ci_lane_artifacts "$CI_ARTIFACT_DIR"
fi

if [ "${MODE:-}" = "aggregate" ]; then
  [ -n "$AGGREGATE_OUT" ] || die "--aggregate-json requires an output path"
  [ "${#SCRIPTS[@]}" -gt 0 ] || die "--aggregate-json requires at least one input timing JSON"
  for s in "${SCRIPTS[@]}"; do
    [ -f "$s" ] || die "aggregate input not found: $s"
  done
  aggregate_timing_json "$AGGREGATE_OUT" "${SCRIPTS[@]}"
  exit 0
fi

if [ -z "${MODE:-}" ]; then
  MODE=changed
fi
if [ "$JOBS_EXPLICIT" -eq 0 ]; then
  case "$MODE" in
    portable|all) JOBS=4 ;;
    *) JOBS=1 ;;
  esac
fi
case "$JOBS" in
  ''|*[!0-9]*) die "--jobs must be a positive integer" ;;
esac
[ "$JOBS" -ge 1 ] || die "--jobs must be >= 1"
[ "$JOBS" -le "$JOBS_MAX" ] || die "--jobs is capped at $JOBS_MAX (got $JOBS)"

if [ -n "$MAX_WALL_MS" ]; then
  case "$MAX_WALL_MS" in
    ''|*[!0-9]*) die "--max-wall-ms requires a positive integer" ;;
  esac
  [ "$MAX_WALL_MS" -gt 0 ] || die "--max-wall-ms requires a positive integer"
fi
case "$PER_SCRIPT_TIMEOUT_SECS" in
  ''|*[!0-9]*) die "--per-script-timeout-secs requires a whole number of seconds (0 disables)" ;;
esac

# Refuse before any suite is selected or run. Every inspection mode except
# --list/--list-scheduled has already exited above, and those print their
# selection and exit below without executing anything.
if [ "$LIST_ONLY" -eq 0 ] && [ "$LIST_SCHEDULED" -eq 0 ]; then
  refuse_primary_checkout_for_task
fi

case "${MODE:-}" in
  portable)
    select_portable
    SELECTION_DESC="portable"
    ;;
  all)
    select_all
    SELECTION_DESC="all"
    ;;
  family)
    select_family "$FAMILY"
    SELECTION_DESC="family=$FAMILY"
    ;;
  lane)
    select_lane "$LANE"
    SELECTION_DESC="lane=$LANE"
    ;;
  proven-isolated)
    select_proven_isolated
    SELECTION_DESC="proven-isolated"
    ;;
  changed)
    select_changed "$BASE_REF"
    SELECTION_DESC="changed:base=$BASE_REF"
    ;;
  scripts)
    # Normalize and re-add through add_script for consistent paths.
    raw=("${SCRIPTS[@]}")
    SCRIPTS=()
    for s in "${raw[@]}"; do
      add_script "$s"
    done
    SELECTION_DESC="scripts"
    ;;
  *)
    die "select with --portable, --all, --family <name>, --lane <name>, --proven-isolated, --changed, or one or more script paths (see --help)"
    ;;
esac

apply_exclude_families
if [ "${#EXCLUDE_FAMILIES[@]}" -gt 0 ]; then
  SELECTION_DESC="${SELECTION_DESC};exclude-family=$(IFS=,; printf '%s' "${EXCLUDE_FAMILIES[*]}")"
fi
if [ -n "$FAIL_ON_GATE_SKIP" ]; then
  SELECTION_DESC="${SELECTION_DESC};fail-on-gate-skip=$FAIL_ON_GATE_SKIP"
fi
# Plain --changed and a plain list of script paths both use the bounded
# automatic scheduler; numeric --jobs retains the strict all-script admission
# rule below. Naming scripts is how a local verification round asks for exactly
# those subjects, so it gets bounded concurrency rather than a serial chain of
# separate runs. The curated selections stay untouched: --lane composes CI
# shards whose serial lane must stay strictly serial, --family is what the
# required Herdr lane runs, and --portable/--all keep their own default.
AUTO_CONCURRENCY=0
if { [ "$MODE" = changed ] || [ "$MODE" = scripts ]; } && [ "$JOBS_EXPLICIT" -eq 0 ]; then
  if [ "$MODE" = changed ] && [ "${#SCRIPTS[@]}" -gt 0 ] && [ "$PER_SCRIPT_TIMEOUT_SECS" -eq 0 ]; then
    PER_SCRIPT_TIMEOUT_SECS=$CHANGED_DEFAULT_TIMEOUT_SECS
  fi
  auto_admissible=0
  for s in "${SCRIPTS[@]+"${SCRIPTS[@]}"}"; do
    script_allows_concurrency "$s" && auto_admissible=$((auto_admissible + 1))
  done
  if [ "$auto_admissible" -gt 1 ]; then
    JOBS=$(cpu_count)
    [ "$JOBS" -le 4 ] || JOBS=4
    [ "$JOBS" -eq 1 ] || AUTO_CONCURRENCY=1
  fi
fi
if [ "$JOBS" -gt 1 ] || [ "$MODE" = changed ] || [ "$MODE" = scripts ]; then
  SELECTION_DESC="${SELECTION_DESC};jobs=$JOBS"
fi

if [ "$LIST_SCHEDULED" -eq 1 ]; then
  for s in "${SCRIPTS[@]+"${SCRIPTS[@]}"}"; do
    printf '%s\t%s\n' "$(script_weight_for "$s")" "$s"
  done | LC_ALL=C sort -t"$(printf '\t')" -k1,1nr -k2,2 | cut -f2-
  exit 0
fi

if [ "$LIST_ONLY" -eq 1 ]; then
  for s in "${SCRIPTS[@]+"${SCRIPTS[@]}"}"; do
    printf '%s\n' "$s"
  done
  exit 0
fi

if [ "${#SCRIPTS[@]}" -eq 0 ]; then
  log "nothing to run"
fi

# Verify selected scripts and concurrency eligibility before constructing the
# complete immutable manifest.
for s in "${SCRIPTS[@]+"${SCRIPTS[@]}"}"; do
  [ -f "$s" ] || die "test script not found: $s"
  [ -x "$s" ] || [ -r "$s" ] || die "test script not readable: $s"
done
# An explicit --jobs names a concurrency for exactly the selection given, so an
# unproven script in it is a refusal rather than something to schedule around.
if [ "$JOBS" -gt 1 ] && [ "$AUTO_CONCURRENCY" -eq 0 ] && [ "$MODE" != portable ] && [ "$MODE" != all ]; then
  # A single heavy suite can occupy a whole serial shard. Its family may have
  # a separate concurrency proof, but that never changes this lane's contract.
  if [ "$MODE" = lane ]; then
    case "$LANE" in
      portable-serial|portable-serial-*) die "--jobs $JOBS refused: portable serial lanes stay serial; use --jobs 1" ;;
    esac
  fi
  for s in "${SCRIPTS[@]}"; do
    if ! script_allows_concurrency "$s"; then
      die "--jobs $JOBS refused: $s is not in the proven-isolated set (see bin/fm-test-isolation-proof.sh --list) and its family has no recorded concurrent proof. Unproven stateful scripts stay serial."
    fi
    if ! is_proven_isolated_script "$s"; then
      family_for_basename_into "${s##*/}"
      family_jobs_max=$(concurrent_safe_family_jobs_max "$FAMILY_FOR_BASENAME")
      [ "$JOBS" -le "$family_jobs_max" ] \
        || die "--jobs $JOBS refused: family $FAMILY_FOR_BASENAME is proven only up to $family_jobs_max concurrent workers"
    fi
  done
fi
case "$CONTAINMENT_MODE" in
  required|developer-non-enforcing) ;;
  *) die "FM_TEST_CONTAINMENT must be required or developer-non-enforcing" ;;
esac
if [ -n "$EXPLICIT_DURATION_BASELINE_MS" ]; then
  [[ "$EXPLICIT_DURATION_BASELINE_MS" =~ ^[1-9][0-9]*$ ]] \
    || die "--duration-baseline-ms requires a positive integer"
  [ "${#SCRIPTS[@]}" -eq 1 ] \
    || die "--duration-baseline-ms is valid only with one explicitly selected script"
  [ "$MODE" = scripts ] \
    || die "--duration-baseline-ms is valid only with one explicitly selected script"
fi

command -v python3 >/dev/null 2>&1 || die "execution requires python3"
SUPERVISOR="$ROOT/bin/fm-test-supervisor.py"
[ -x "$SUPERVISOR" ] || die "credential-domain executor is missing or not executable: $SUPERVISOR"
RUN_TMP=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run.XXXXXX")
trap 'rm -rf "$RUN_TMP"' EXIT
MANIFEST="$RUN_TMP/manifest.json"
ROWS="$RUN_TMP/planned.tsv"
: >"$ROWS"

LOCAL_SCHEDULE_MS=0
for s in "${SCRIPTS[@]+"${SCRIPTS[@]}"}"; do
  family_for_basename_into "${s##*/}"
  family=$FAMILY_FOR_BASENAME
  expected=$(expected_gate_skip_for_family "$family")
  baseline=
  budget=
  if [ -n "$EXPLICIT_DURATION_BASELINE_MS" ]; then
    baseline=$EXPLICIT_DURATION_BASELINE_MS
    budget=$((baseline * 2 + 10000))
  elif budget_row=$(duration_budget_ms_for "$s"); then
    baseline=${budget_row%%$'\t'*}
    budget=${budget_row#*$'\t'}
  fi
  # Individually proven scripts share the `parallel` phase. A script admitted
  # only by its family's proof gets that family's own phase, because the proof
  # establishes safety only among members of that family. Everything else is
  # serial and runs after every concurrent phase, never beside another test.
  phase=serial
  if [ "$JOBS" -gt 1 ]; then
    if is_proven_isolated_script "$s"; then
      phase=parallel
    elif [ "$MODE" != portable ] && [ "$MODE" != all ] && script_allows_concurrency "$s"; then
      phase="parallel:$family"
    fi
  fi
  # Outside the curated lanes, whose order the coverage guard's deadline proof
  # models, workers are handed the longest script first so it is never
  # stranded at the tail of a concurrent phase.
  order=0
  if [ "$phase" != serial ] && [ "$MODE" != lane ] && [ "$MODE" != portable ] && [ "$MODE" != all ]; then
    order=$(script_weight_for "$s")
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$s" "$family" "$expected" "$baseline" "$budget" "$phase" "$order" >>"$ROWS"
  LOCAL_SCHEDULE_MS=$((LOCAL_SCHEDULE_MS + ${budget:-$((PORTABLE_SERIAL_DEFAULT_WEIGHT_MS * 2 + 10000))} + 8000))
done

REQUESTED_JSON_PATH=$JSON_PATH
if [ -z "$JSON_PATH" ]; then
  JSON_PATH="$RUN_TMP/fm-test-timing.json"
fi
mkdir -p "$(dirname "$JSON_PATH")"
# Normalize macOS's fixed, root-owned /var compatibility alias before sudo.
# Other intermediate links and the final component remain unresolved so the
# privileged executor still rejects caller-controlled symlink paths.
JSON_PATH=$(python3 -c 'import os,sys; p=os.path.abspath(sys.argv[1]); p="/private"+p if sys.platform=="darwin" and p.startswith("/var/") and os.path.realpath("/var")=="/private/var" else p; print(p)' "$JSON_PATH")
RUN_STARTED_MS=$(now_ms)
RUN_ID="fm-test-run-${RUN_STARTED_MS}-$$"
# Single owner of the CI deadline budget, sourced only on the executing path
# (inspection modes never need it) so the local-run defaults below derive from
# the same FM_CI_DEADLINE_OFFSET_* constants CI emits instead of hardcoding the
# schedule a second time.
# A local run that inherits no CI schedule and names no ceiling sizes its own
# from the selection's serial budget sum, never below the default 600s, so a
# local lane run gets the same per-test allowance its CI tier would give it.
if [ -z "${FM_TEST_ORDINARY_DEADLINE_EPOCH:-}" ] && [ -z "${FM_CI_JOB_CEILING_SECS:-}" ]; then
  FM_CI_JOB_CEILING_SECS=$(((LOCAL_SCHEDULE_MS + 999) / 1000 + 300))
  [ "$FM_CI_JOB_CEILING_SECS" -ge 600 ] || FM_CI_JOB_CEILING_SECS=600
fi
# shellcheck source=bin/fm-ci-deadlines.sh
. "$ROOT/bin/fm-ci-deadlines.sh" || die "invalid FM_CI_JOB_CEILING_SECS"
# CI exports these (bin/fm-ci-deadlines.sh). A local run without them falls back
# to the same schedule anchored at the current second, one owner for the offsets.
T0=${FM_TEST_JOB_T0_EPOCH:-$(date +%s)}
ORDINARY_DEADLINE=${FM_TEST_ORDINARY_DEADLINE_EPOCH:-$((T0 + FM_CI_DEADLINE_OFFSET_ORDINARY))}
TERMINAL_DEADLINE=${FM_TEST_TERMINAL_DEADLINE_EPOCH:-$((T0 + FM_CI_DEADLINE_OFFSET_TERMINAL))}
CLEANUP_DEADLINE=${FM_TEST_CLEANUP_DEADLINE_EPOCH:-$((T0 + FM_CI_DEADLINE_OFFSET_CLEANUP))}
CEILING_DEADLINE=${FM_TEST_CEILING_DEADLINE_EPOCH:-$((T0 + FM_CI_DEADLINE_OFFSET_CEILING))}

python3 -B - "$MANIFEST" "$ROWS" "$JSON_PATH" "$ROOT" "$RUN_ID" \
  "$SELECTION_DESC" "$JOBS" "$CONTAINMENT_MODE" "$DURATION_BUDGET_MODE" \
  "$FAIL_ON_GATE_SKIP" "$T0" "$ORDINARY_DEADLINE" "$TERMINAL_DEADLINE" \
  "$CLEANUP_DEADLINE" "$CEILING_DEADLINE" "$(command -v bash)" "$SUPERVISOR" \
  "$PER_SCRIPT_TIMEOUT_SECS" "$(list_concurrent_safe_families | paste -sd, -)" <<'PY'
import importlib.util, json, os, pathlib, sys
(
    manifest_path, rows_path, artifact, root, run_id, selection, jobs,
    containment, budget_mode, fail_token, t0, ordinary, terminal, cleanup,
    ceiling, bash_path, supervisor_path, per_script_timeout, family_order,
) = sys.argv[1:]
# The executor owns the environment allowlist; import it so the manifest that
# passes through sudo carries only allowlisted variables and never writes a
# runner secret (GITHUB_TOKEN, DATABASE_URL, SSH_AUTH_SOCK, ...) to disk. This is
# default-deny at the disk boundary; the executor re-applies the same allowlist
# at the child-exec boundary (bin/fm-test-supervisor.py is the single owner).
_spec = importlib.util.spec_from_file_location("fm_test_supervisor", supervisor_path)
_supervisor = importlib.util.module_from_spec(_spec)
sys.modules["fm_test_supervisor"] = _supervisor
_spec.loader.exec_module(_supervisor)
def _allowed(key):
    if any(part in key.upper() for part in _supervisor.SECRET_SUBSTRINGS):
        return False
    return key in _supervisor.ALLOWED_ENV_NAMES or key.startswith(_supervisor.ALLOWED_ENV_PREFIXES)
environment = {key: value for key, value in os.environ.items() if _allowed(key)}
ci_scope = [os.environ.get(name) for name in ("GITHUB_RUN_ID", "GITHUB_RUN_ATTEMPT", "GITHUB_JOB")]
job_scope = ":".join(ci_scope) if all(ci_scope) else run_id
scripts = []
for line in pathlib.Path(rows_path).read_text(encoding="utf-8").splitlines():
    if not line:
        continue
    path, family, expected, baseline, budget, phase, order = line.split("\t")
    scripts.append({
        "path": path, "family": family, "expected_gate_skip": expected,
        "duration_baseline_ms": int(baseline) if baseline else None,
        "duration_budget_ms": int(budget) if budget else None,
        "phase": phase, "_order": int(order),
    })
# Concurrent phases first: the proven-isolated phase, then one phase per family
# proof in list_concurrent_safe_families order; the serial remainder last in
# selection order. The sort is stable, so equal weights keep selection order.
family_rank = {f"parallel:{name}": rank for rank, name in enumerate(family_order.split(","), 1)}
phase_rank = lambda row: 0 if row["phase"] == "parallel" else family_rank.get(row["phase"], len(family_rank) + 1)
scripts.sort(key=lambda row: (phase_rank(row), -row["_order"]))
for row in scripts:
    del row["_order"]
manifest = {
    "manifest_version": 2, "artifact": artifact, "root": root,
    "run_id": run_id, "job_scope": job_scope,
    "selection": selection, "jobs": int(jobs),
    # Real-Herdr jobs deliberately run as the developer identity, but still use
    # a private child HOME. Share only Herdr's runtime directory so the client
    # can reach the job-owned server started before the lane; never serialize
    # the runner's HOME path or expose the rest of it.
    "share_herdr_runtime": (
        containment == "developer-non-enforcing"
        and selection.startswith("lane=real-herdr-gated-")
    ),
    "containment": containment, "duration_budget_mode": budget_mode,
    "fail_on_gate_skip": fail_token, "environment": environment,
    "bash": bash_path, "scripts": scripts,
    "per_script_timeout_secs": int(per_script_timeout),
    "deadlines": {
        "t0_epoch": int(t0), "ordinary_epoch": int(ordinary),
        "terminal_epoch": int(terminal), "cleanup_epoch": int(cleanup),
        "ceiling_epoch": int(ceiling),
    },
}
pathlib.Path(manifest_path).write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
PY

if [ "$CONTAINMENT_MODE" = required ]; then
  printf 'FM_TEST_CONTAINMENT mode=required enforcement=credential-domain\n'
else
  printf 'FM_TEST_CONTAINMENT mode=developer-non-enforcing enforcement=none\n'
  log "developer-non-enforcing mode does not provide hard descendant containment"
fi

if [ "$CONTAINMENT_MODE" = required ] && [ "$(id -u)" -ne 0 ] && sudo -n true >/dev/null 2>&1; then
  EXECUTOR_COMMAND=(sudo -n "$(command -v python3)" "$SUPERVISOR" execute --manifest "$MANIFEST")
else
  EXECUTOR_COMMAND=("$(command -v python3)" "$SUPERVISOR" execute --manifest "$MANIFEST")
fi
EXECUTOR_PID=
# shellcheck disable=SC2329 # Invoked indirectly by the signal traps below.
forward_executor_signal() { # <signal> <fallback-exit>
  local sig=$1 fallback=$2 rc
  trap - INT TERM HUP
  [ -z "$EXECUTOR_PID" ] || kill -"$sig" "$EXECUTOR_PID" 2>/dev/null || true
  set +e
  [ -z "$EXECUTOR_PID" ] || wait "$EXECUTOR_PID"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || rc=$fallback
  exit "$rc"
}
trap 'forward_executor_signal INT 130' INT
trap 'forward_executor_signal TERM 143' TERM
trap 'forward_executor_signal HUP 129' HUP
set +e
"${EXECUTOR_COMMAND[@]}" &
EXECUTOR_PID=$!
wait "$EXECUTOR_PID"
EXECUTOR_RC=$?
set -e
EXECUTOR_PID=
trap - INT TERM HUP

[ -f "$JSON_PATH" ] || die "executor did not publish the schema-v2 artifact: $JSON_PATH"
python3 - "$JSON_PATH" "$DURATION_BUDGET_MODE" "$PER_SCRIPT_TIMEOUT_SECS" <<'PY'
import json, pathlib, sys

per_script_timeout = sys.argv[3]

doc = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
for row in doc.get("scripts", []):
    starts = [item for item in row.get("events", []) if item.get("name") == "started"]
    if starts:
        print(
            f"FM_TEST_BEGIN {starts[0]['at']} {row['path']} "
            f"family={row['family']} expected_gate_skip={row['expected_gate_skip']}"
        )
    log_path = row.get("diagnostic_log")
    if log_path:
        try:
            print(pathlib.Path(log_path).read_text(encoding="utf-8", errors="replace"), end="")
        except OSError:
            pass
    terminal = row.get("terminal")
    if terminal:
        if terminal.get("per_script_timeout"):
            print(
                f"not ok - {row['path']} exceeded the per-script bound of "
                f"{per_script_timeout}s and was terminated"
            )
        print(
            f"FM_TEST_END {terminal['at']} {row['path']} exit={row.get('exit', 1)} "
            f"duration_ms={row.get('duration_ms', 0)} gate_skip={'true' if row.get('gate_skip') else 'false'}"
        )
        # A capability skip is the runner's only record of what this host could
        # not exercise, so name it rather than leaving a silent green.
        if row.get("gate_skip"):
            print(
                f"fm-test-run: gate skip: {row['path']}: {row.get('gate_skip_reason') or '<no reason given>'}",
                file=sys.stderr,
            )
summary = doc.get("summary") or {}
print(
    f"FM_TEST_SUMMARY total={summary.get('total', 0)} failed={summary.get('failed', 0)} "
    f"skipped_gate={summary.get('skipped_gate', 0)} duration_ms={summary.get('duration_ms', 0)}"
)
for family in doc.get("families", []):
    print(
        f"FM_TEST_SUMMARY_FAMILY family={family['name']} count={family['count']} "
        f"duration_ms={family['duration_ms']} failed={family['failed']}"
    )
for rank, row in enumerate(sorted(
    doc.get("scripts", []), key=lambda item: (-int(item.get("duration_ms") or 0), item.get("path") or "")
)[:15], 1):
    print(f"FM_TEST_SLOWEST rank={rank} script={row['path']} duration_ms={row.get('duration_ms', 0)}")
print(
    f"FM_TEST_BUDGET_SUMMARY checked={summary.get('total', 0) - summary.get('duration_budget_missing', 0)} "
    f"exceeded={summary.get('duration_budget_exceeded', 0)} missing={summary.get('duration_budget_missing', 0)} "
    f"mode={sys.argv[2]}"
)
PY

if [ -n "$FAIL_ON_GATE_SKIP" ] && python3 - "$JSON_PATH" "$FAIL_ON_GATE_SKIP" <<'PY'
import json, pathlib, sys
doc = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
raise SystemExit(0 if any(
    row.get("terminal", {}).get("result") == "failed" and row.get("required_gate_skip_seen") is True
    for row in doc.get("scripts", [])
) else 1)
PY
then
  log "required gate skip token seen: skip: $FAIL_ON_GATE_SKIP"
fi

if [ -n "$REQUESTED_JSON_PATH" ]; then
  log "wrote schema-v2 timing artifact: $JSON_PATH"
fi

# The budget covers the whole invocation, selection included, so an empty or
# fast selection whose setup outran it still fails.
if [ -n "$MAX_WALL_MS" ]; then
  RUN_DURATION=$(($(now_ms) - RUN_INVOKED_MS))
  [ "$RUN_DURATION" -ge 0 ] || RUN_DURATION=0
  printf 'FM_TEST_BUDGET max_wall_ms=%s duration_ms=%s\n' "$MAX_WALL_MS" "$RUN_DURATION"
  if [ "$RUN_DURATION" -gt "$MAX_WALL_MS" ]; then
    log "wall-clock budget exceeded: ${RUN_DURATION}ms > ${MAX_WALL_MS}ms for $SELECTION_DESC"
    [ "$EXECUTOR_RC" -ne 0 ] || EXECUTOR_RC=1
  fi
fi
trap - EXIT INT TERM HUP
rm -rf "$RUN_TMP"
exit "$EXECUTOR_RC"
