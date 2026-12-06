# Firstmate test shards

`bin/fm-test-run.sh` owns behavior-test selection, deterministic lane composition, duration inputs, manifest construction, coverage, aggregation, and human-readable output.
`bin/fm-test-supervisor.py` is the single owner of manifest scheduling, attempts, credential-domain containment, deadlines, diagnostics, interruption, cleanup, and durable evidence.
`bin/fm-test-isolation-proof.sh` owns the proven-isolated candidate set.
`tests/fm-test-ci-timings.tsv` holds the committed per-script CI duration hints the packer and the duration budgets read.

## Required containment

Required containment mode leases one otherwise-unused high numeric UID/GID for each selected script after proving that identity absent from account and process credential inventories under a root-owned job-local lock.
The executor remains outside every test identity, releases a blocked child only after permanent credential drop and verification, and uses an unprivileged helper in that exact identity for every signal and quiescence probe.
Numeric PIDs, process groups, mutable ancestry, and environment markers are diagnostics at most and are never cleanup authority in required CI.
The executor is the single owner of the contained child environment and builds it from an explicit default-deny allowlist, so fleet routing, runner secrets, and unknown ambient variables never reach a test and only the sanctioned `FM_TEST_ENV_` channel and a small safe base set pass through.
`bin/fm-test-run.sh` imports that same allowlist when it constructs the manifest, so secrets such as `GITHUB_TOKEN`, `DATABASE_URL`, or `SSH_AUTH_SOCK` are never written to the on-disk manifest that passes through `sudo` to the executor.
The executor gives each child a private `HOME` and `TMPDIR`, and redirects `RUNNER_TEMP` to the same location, so a test writes state and scratch where its identity can write rather than into the runner-owned checkout or the runner-owned temp directory.
That private home is rooted at a short, canonical base so a Unix-domain socket a test binds under `HOME`, such as a herdr session control socket, stays within the `sockaddr_un` path limit.
Because each leased identity runs its script with the runner-owned checkout as the working directory, the executor uses a deadline-bounded, in-process walk to grant world read and traverse on non-symlink checkout entries, including `.git` for required read-only Git commands, so any leased identity can read the selected script and the files it sources without granting tests write permission.
The grant never follows symlinks and fails containment preflight on any permission error.
Checkout credential persistence is disabled in every leased-test job, so the runner token is never written into the checkout the leased identities can read.
A released child that cannot start its script, for example because of a residual checkout permission problem, reports the exact failing operation on its captured output rather than exiting silently, so the durable per-lane log explains the outcome.
For in-process SSH fixtures, an accountless leased identity uses its inherited private home when no account-database home exists; the remote entrypoint accepts only an existing canonical directory owned by that identity, without trusting a test-mode marker.
The credential boundary remains stable across fork, exec, parent exit, reparenting, `setsid`, signal handlers, and PID reuse.
An unreadable, ambiguous, or non-quiescent identity is quarantined while later scripts use fresh identities.
Required Linux and macOS qualification fails closed before tests execute when noninteractive privilege, credential inspection, permanent drop, signal scope, or platform semantics are unavailable.
Qualification proves that a live different-UID process is never signaled by its numeric PID during a credential-scoped sweep, and Linux additionally manufactures a true same-numeric-PID reuse in a private PID namespace; macOS relies on the same UID-scoped `kill(-1)` making the numeric PID irrelevant, because deterministic same-number reuse is not available there without exhausting the PID space.
A dedicated per-platform job runs the executor-behavior subset through the public runner on both `ubuntu-latest` and `macos-latest`.
The required public-runner and non-quiescence/ambiguity fixtures self-escalate into credential domains, while timeout, interruption, atomic-evidence, environment-isolation, and scheduling fixtures exercise the same public interfaces in `developer-non-enforcing` mode because their runner-owned scratch is intentionally inaccessible to a leased identity.
Linux currently qualifies the full boundary, including true same-number PID reuse.
The credential-domain qualification jobs currently pass on both `ubuntu-latest` and `macos-latest`, qualifying the boundary through the required execute path and quiescence/non-quiescence proofs, so on that CI evidence macOS is a passing, supported containment platform.
Local execution defaults to the explicitly labeled `developer-non-enforcing` mode unless required containment is selected; that default makes no hard descendant-containment claim, and credential-contained CI lanes never accept it.

## Schema-v2 evidence

The executor atomically publishes the complete planned manifest before releasing the first script.
Each attempted script has immutable path, family, and attempt fields, append-preserving events, one historical `started` event, and exactly one terminal object.
There is no durable active result.
A started row without a terminal object remains valid JSON but makes the run incomplete and red after uncatchable executor death.
Every update uses a sibling temporary file, file fsync, atomic replacement, and directory fsync.
Diagnostics are durable before transient files are removed.
Aggregation rejects unknown or mixed schemas, incomplete runs, missing or duplicate attempts, missing or duplicate terminals, and planned/executed inventory mismatch.

## Verification inputs

Balance hints and duration baselines come from successful Ubuntu CI samples, not from local runs.
The concurrent isolation proof in [fm-test-isolation-proof.md](fm-test-isolation-proof.md) establishes concurrency safety, not serial CI duration.
Local timings are not interchangeable with CI timings: platform and machine load can affect each script differently and change their relative weights.

The committed table records the median successful `duration_ms` per `tests/*.test.sh` across green main CI runs [47097184207](https://github.com/kunchenguid/firstmate/actions/runs/47097184207), [47088910373](https://github.com/kunchenguid/firstmate/actions/runs/47088910373), [47083511760](https://github.com/kunchenguid/firstmate/actions/runs/47083511760), [46952505319](https://github.com/kunchenguid/firstmate/actions/runs/46952505319), [46917905059](https://github.com/kunchenguid/firstmate/actions/runs/46917905059), [46836205214](https://github.com/kunchenguid/firstmate/actions/runs/46836205214), and [46804713521](https://github.com/kunchenguid/firstmate/actions/runs/46804713521), refreshed 2026-12-03.
Each script contributes one successful sample per run.
Any entry that is not one of those medians is named in the file's own header, together with the refresh it waits for.
Failed or cancelled scripts are ignored, so a timeout does not become a packing weight.
The median is a packing weight, not an upper bound on future durations.
A passing coverage guard does not establish a healthy job duration; refresh the table from uploaded timing artifacts when a member grows or the lane gains scripts.

The native-Windows-only `tests/fm-pi-windows-shell-invocation.test.sh` is skipped by the portable CI shards, and the table records that Ubuntu skip duration.
Measure a real Windows duration through the focused Git Bash runner rather than a portable skip.

A timed-out shard may upload no artifact, so a complete green run is what keeps the slowest scripts measured in the shard that needs them most.

The new `tests/fm-ask-freshness.test.sh` serial hint is provisionally 1000 ms, above the slowest of five successful local macOS arm64 `bin/fm-test-run.sh` samples (613-635 ms) on 2026-11-13, until the next CI refresh replaces it with an Ubuntu timing-artifact median.

`supplemental_duration_hints` in `bin/fm-test-run.sh` carries measured durations for scripts the committed table does not carry yet, from focused-run or earlier CI measurements, and names any unmeasured provisional row in its own comment.
Drop a supplemental row once the committed table carries that script.

## Parallel lanes

The two parallel lanes use longest-processing-time assignment over the committed hints.
CI runs each lane with `--jobs 2`, so the executor runs two credential domains at once and wall time tracks the longest member rather than the sequential sum.
[`tests/fm-pi-primary-types.test.sh`](../tests/fm-pi-primary-types.test.sh) owns its typecheck dependencies independently of the lane's installed Pi runtime; both parallel jobs install the Pi package and fail on that gate skip so a packed move cannot silently skip it.
Read the derived packing estimates with `bin/fm-test-run.sh --check-coverage`; its header and `--help` own the output fields and the `--list-scheduled` weight rules.
The largest individual hint sets a lower bound on the estimated duration of any split, regardless of how evenly the remaining work is assigned.

[`tests/fm-test-run.test.sh`](../tests/fm-test-run.test.sh), in `test_portable_parallel_lanes_stay_duration_balanced`, requires every parallel member to have a hint and the lane sums to differ by no more than five percent of the larger sum.
These checks do not detect a script outgrowing an existing hint or establish measured job headroom.
Refresh `tests/fm-test-ci-timings.tsv` whenever the parallel set gains scripts or a member grows materially.

## Portable serial remainder

`portable-serial` includes every `tests/*.test.sh` that is neither proven-isolated nor `real-herdr-gated`.
It keeps watcher, lock, AFK, real tmux, daemon, secondmate lifecycle, bootstrap, live-harness opt-in, GUI-backend, and other unproven work serial.
Membership is derived rather than enumerated, so a newly added test lands here by default.

## Portable serial CI shards

`portable-serial-<k>of<n>` splits the remainder across `n` separate CI runners.
Each shard is still strictly serial in itself, and separate runners mean no two of these stateful scripts ever share a machine, so the split needs no concurrency isolation proof.

`bin/fm-test-run.sh` owns `n` (currently 19) and refuses any lane whose `of<n>` disagrees with it.
`.github/workflows/ci.yml` derives the same `n` from `strategy.job-total` rather than a literal, so changing the shard count in either file without the other fails the lane loudly instead of leaving part of the required suite unrun.

Assignment is longest-processing-time bin packing over the committed duration hints plus the supplemental rows.
A script with no hint is packed at the conservative `PORTABLE_SERIAL_DEFAULT_WEIGHT_MS` weight, but the coverage guard still refuses it from every required lane because the executor sizes each attempt's deadline from a measured baseline.
Hints otherwise only affect balance: the coverage guard keeps the partition complete and disjoint whatever they say, so a stale hint costs a slower shard rather than lost coverage.
The packing target is 15 minutes (`serial_budget_ms=900000`).
`--check-coverage` refuses a modeled multi-script shard above that target; an indivisible suite may occupy a shard alone when its own hint is already above the target.
The packing target is a balance check, not the executable job budget; the lane ceiling tiers and their feasibility proof are described in [Timeouts](#timeouts).

`bin/fm-test-run.sh` owns the per-shard packing, so its `--check-coverage` output is the current account of lane size and coverage rather than a copied inventory.
[`tests/fm-test-run.test.sh`](../tests/fm-test-run.test.sh), in `test_portable_serial_packing_budget_boundary`, verifies acceptance exactly at the target, a singleton overflow, and refusal of a multi-script overflow through the executable runner.

## Real-Herdr CI shards

`real-herdr-gated-<k>of<n>` splits the required real-Herdr family across `n` separate CI runners under the same contract as the serial shards.
Each shard is strictly serial in itself, and each runner provisions its own pinned Herdr, default session, pre-suite snapshot, and cleanup, so the split needs no concurrency isolation proof and every default-session tripwire stays job-local.
These GUI-backend integration shards explicitly use `developer-non-enforcing` mode because their runner-owned Herdr server is reached through a Unix socket under the runner's home that a leased identity cannot share; the required portable lanes and qualification jobs retain the hard containment claim.
`bin/fm-test-run.sh` owns this `n` with the same `of<n>` refusal, `.github/workflows/ci.yml` derives it from `strategy.job-total`, and every shard keeps `--fail-on-gate-skip 'herdr not found'` so a missing pin can never pass as a gate skip.
Assignment reuses the same longest-processing-time packing over the committed hints.

## Herdr-core lane

The `hc` family also runs in its own required lane against a pinned herdr-core install, with `--fail-on-gate-skip 'hc not found'`.
Its lab gives each session a private core and sweeps job-owned daemons at teardown, and it runs `developer-non-enforcing` for the same reason as the real-Herdr shards.

## Performance evidence

The original complete local `bin/fm-test-run.sh --all` measurement took 1,527 seconds for 146 scripts.
Focused before/after measurements retained from the optimization work are:

| Script | Before | Retained after |
|---|---:|---:|
| `tests/fm-backend-herdr.test.sh` | ~316.7 s | ~37.2 s |
| `tests/fm-backend-herdr-presentation-e2e.test.sh` | ~269.6 s | ~260.7 s |
| `tests/fm-pr-check-security.test.sh` | ~268.8 s | ~194.2 s |

Successful run [`31650453019`](https://github.com/hassanmohaideen/firstmate/actions/runs/31650453019) supplied the 2026-08-12 `fm-test-timing-herdr` baselines below except for focus-flash and presentation E2E.
Its presentation E2E result was 228,569 ms.
A separate historical observation of about 238.9 seconds has no retained raw artifact and is not treated as measured evidence or used as a budget baseline.

Presentation E2E was remeasured twice on 2026-08-13 through `/Users/hassanmohaideen/.hassanmohaideen-agent-workspace/bin/fm-herdr-lab.sh` (SHA-256 `3aadae228853e3f8a91199b116b816f18d91df844f1e7bf22b3b6105044ef6d6`) with Herdr 0.8.0 and Treehouse 2.1.1.
Both genuine non-default lab runs completed every functional assertion and the default-session tripwire in [261,092 ms](verification/fm-test-timing-herdr-presentation-e2e-2026-08-13.json) and [260,721 ms](verification/fm-test-timing-herdr-presentation-e2e-2026-08-13-rerun.json); the latest result is the current budget baseline.
The artifacts' `duration_baseline_ms` fields faithfully record the provisional 238,900 ms runner setting used during those runs, not another observed duration or the current baseline.
Focus-flash was measured separately on macOS aarch64 with Herdr 0.8.0 protocol 19 through the same named helper path.

| Script | Measured live-path baseline |
|---|---:|
| `tests/fm-afk-inject-herdr-e2e.test.sh` | 61,514 ms |
| `tests/fm-afk-launch.test.sh` | 33,459 ms |
| `tests/fm-backend-autodetect-smoke.test.sh` | 7,678 ms |
| `tests/fm-backend-herdr-eventwait-smoke.test.sh` | 1,703 ms |
| `tests/fm-backend-herdr-focus-flash-e2e.test.sh` | 3,760 ms |
| `tests/fm-backend-herdr-launcher-workspace-e2e.test.sh` | 33,330 ms |
| `tests/fm-backend-herdr-presentation-e2e.test.sh` | 260,721 ms |
| `tests/fm-backend-herdr-prune-safety-e2e.test.sh` | 6,385 ms |
| `tests/fm-backend-herdr-respawn-idem-e2e.test.sh` | 2,222 ms |
| `tests/fm-backend-herdr-smoke.test.sh` | 4,699 ms |
| `tests/fm-backend-herdr-workspace-per-home-e2e.test.sh` | 15,487 ms |
| `tests/fm-control-herdr-smoke.test.sh` | 5,821 ms |
| `tests/fm-herdr-session-cleanup-e2e.test.sh` | 2,047 ms |

These are historical measurements; runner-owned CI budgets now come from the committed timings file.

A subsequent portable regression attempt ran for about 1,500 seconds.
Its failures were pre-existing failures unrelated to the scheduling and slow-test optimizations, so the attempt remains classified as incomplete evidence rather than a green regression result or justification to omit coverage.

## CI wall-clock evidence

Green CI run [`31670936022`](https://github.com/hassanmohaideen/firstmate/actions/runs/31670936022) (2026-08-13) completed in 10 minutes 48 seconds of wall-clock at four serial shards.
Its critical path was portable serial shard 2's test step at 10 minutes 18 seconds, with shards 1 and 4 near 9 minutes 35 seconds, the single Herdr lane at 6 minutes 25 seconds, and the full-set lint job at 6 minutes 54 seconds under two bounded workers.
That recomposition answered each of those with ten balanced serial shards, two real-Herdr shards, and four lint workers over eight stable shards; the current composition is whatever `--check-coverage` reports.
A local full-set lint measurement on an arm64 host fell from 209.7 seconds at two workers to 126.4 seconds at four workers with byte-identical diagnostics.
The aggregate now finds nested timing JSON recursively; the prior top-level-only glob silently dropped the Herdr lane from the aggregate artifact.

Refresh the hints by downloading the per-lane timing artifacts from green CI runs (after a partial rerun, keep only each lane's highest `-attempt-<N>` directory), recording each script's median successful `duration_ms` in `tests/fm-test-ci-timings.tsv` with the source runs in its header, and rechecking the composition:

```sh
gh run download <run-id> -R hassanmohaideen/firstmate --pattern 'fm-test-timing-*-attempt-*' -D /tmp/fm-timing
find /tmp/fm-timing -type f -name 'fm-test-timing-*.json' -exec jq -r '.scripts[] | select(.terminal.result == "passed") | [.path, .duration_ms] | @tsv' {} \; | LC_ALL=C sort
bin/fm-test-run.sh --check-coverage
```

## Coverage guard

`bin/fm-test-run.sh --check-coverage` verifies that both parallel lanes partition the proven-isolated set and that the embedded set matches `bin/fm-test-isolation-proof.sh --list`.
It also verifies that the parallel lanes, portable serial lane, and real-Herdr family are disjoint and cover every `tests/*.test.sh` script.
It separately verifies that the portable serial CI shards are non-empty, disjoint, and together equal the portable serial lane.
It verifies the real-Herdr CI shards the same way against the real-herdr-gated family.
It refuses a required-lane script without a measured duration baseline and a multi-script serial shard above the packing target; neither check replaces inspection of actual CI timing artifacts.

## Timing artifacts and budgets

Portable shards, each portable serial shard, and each real-Herdr shard upload schema-v2 timing JSON with durable per-script diagnostics.
`bin/fm-test-run.sh --aggregate-json` creates the combined summary artifact with deterministic lane and script ordering and complete-evidence validation.
Lane artifacts carry their workflow run attempt in their name, and `--from-ci-artifacts` aggregates only each lane's newest attempt, so a failed attempt superseded by a passing partial rerun never reaches the aggregate.
The runner derives generous per-script duration budgets from the measured hints used for shard balance and archived timing artifacts.
An unmeasured script has no budget: local execution reports it as missing, enforced execution fails, and the coverage guard rejects it from every required lane.
Budget overruns warn during local runs and are enforced by required CI lanes without replacing the test's own exit evidence.
The committed timings file came from upstream's runner rather than this executor, so it remains a scheduling input until green required runs publish final-executor measurements; only those schema-v2 artifacts may refresh it.
`.github/workflows/ci.yml` owns the exact artifact names, enforcement wiring, and aggregation wiring.

## Lint partitions and end-to-end latency

`bin/fm-lint.sh` owns four canonical CI partitions.
Each partition attempts full source-aware ShellCheck analysis and runs workflow validation and backend-purity checks.
Pull requests pass `--changed` so only the canonical-set files changed since the merge-base are analyzed, still with `--external-sources` and full dataflow.
A change to lint definition files (`bin/fm-lint.sh`, `bin/fm-lint-workflows.sh`, the pinned installers, or `bin/fm-timeout-lib.sh`), including a delete or rename of any of those paths, upgrades that PR to the full canonical set.
A change to a file that another canonical script sources, found from `# shellcheck source=` directives rather than a hand list, also upgrades to the full set so an unchanged consumer cannot hide a new ShellCheck finding from the PR and then fail the full gate on main.
A delete or rename of that helper counts, including the old path of a rename.
Main pushes keep the full canonical gate.
CI caches the pinned ShellCheck and actionlint binaries and skips the download when the pin is already present.
`FM_LINT_JOBS=1` stays in force because a second concurrent ShellCheck process does not fit the hosted runner's memory envelope.

CI requires its per-root bounds, so an unenforceable deadline or address-space limit refuses lint rather than running uncapped; the script header owns the envelope, per-root execution contract, and memory fallback.
Its `--list-files` interface exposes partition membership; `tests/fm-lint.test.sh` verifies complete/disjoint executed roots, `--changed` source-aware analysis, definition-file upgrades, and fallback reporting.
The workflow uploads each partition's quiet telemetry plus its per-root lifecycle sidecar to distinguish analysis cost, memory use, and host contention.

## Local entry points

[CONTRIBUTING.md](../CONTRIBUTING.md) owns the local test policy and common entry points.
`bin/fm-test-run.sh --help` owns exact selection flags, lane names, duration enforcement, and bounded scheduling mechanics.

## Timeouts

CI job timeouts follow one three-tier policy, so the workflow reads as a policy rather than as a collection of per-job numbers.
Every job's `timeout-minutes` is an outer ceiling that fails an overrun rather than passing incomplete work.

| Tier | Jobs | Bound | Rationale |
|---|---|---|---|
| Fast | coverage guard, repo invariants, timing aggregate, Full suite verdict | 5 minutes | Seconds-long work, so the ceiling only catches a hung runner. |
| Normal | lint partitions, containment qualification, real-Herdr shards, herdr-core | 30 minutes | Lint and qualification consume no test deadline; the Herdr and herdr-core lanes' budgeted schedules need well under half of it. |
| Heavy | portable parallel shards, portable serial shards | 45 minutes | The executor's per-test budget is twice the measured baseline plus 10 seconds, and the indivisible `tests/fm-remote-secondmate-lifecycle-e2e.test.sh` alone needs about 32 minutes of budget, so 30 minutes cannot hold every shard. |

`bin/fm-test-run.sh --lane-ceiling-secs` owns each lane's tier in seconds, and a deadline-consuming job sets `FM_CI_JOB_CEILING_SECS` to exactly its `timeout-minutes` times 60.
`bin/fm-test-run.sh --check-coverage` proves feasibility: for every CI lane it prints an `FM_TEST_DEADLINE` line with the ceiling, the needed seconds, and the margin, and it fails when the setup reserve, the budgeted schedule in `--jobs` waves, and the executor's terminal reserve exceed the ceiling.
That check sizes from duration budgets rather than baselines, so a test may use its whole budget wherever it sits in its shard.
A lane that stops fitting needs a distribution fix or a new shard, not a quietly larger ceiling.
[`tests/fm-ci-workflow.test.sh`](../tests/fm-ci-workflow.test.sh) holds the tiers, the ceiling and `timeout-minutes` agreement, and the runner pins against the parsed workflow.

## Deadlines and reserves

Each deadline-consuming job (portable parallel, portable serial, real-Herdr, and herdr-core) anchors T0 before checkout so its interior budget covers checkout and tool setup, then expands that budget immediately after checkout.
The containment qualification fixtures carry their own deadlines, while timing aggregation does not consume the test deadline environment, so those jobs rely only on the outer ceiling.
`bin/fm-ci-deadlines.sh` is the single owner of the interior schedule: fixed ordinary, terminal, and cleanup reserves below the job ceiling `FM_CI_JOB_CEILING_SECS`, which defaults to 600 seconds.
A local run that inherits no CI schedule sizes its own ceiling from the selection's budget sum, never below that default.
`bin/fm-test-supervisor.py` owns per-attempt deadline enforcement, terminal publication, manifest feasibility, and cleanup reservations.
A timed-out attempt is terminal red, and later required scripts still execute exactly once when their reservations allow.
The executor refuses an impossible manifest instead of retrying, skipping, shortening, or truncating coverage.
