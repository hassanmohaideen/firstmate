# Dispatch and start

Load this with the selected tool reference for dispatch, start, or adapter verification; add `references/common/model-and-effort.md` for either profile axis.

## Resolution

Use the router's detection and safety sections for static crew and secondmate harness resolution and all explicit overrides.
The layered dispatch profiles in home-local `config/crew-dispatch.json` and repository-owned `defaults/crew-dispatch.json` can override that static default for one crewmate or scout with concrete harness, model, effort, and (for a claude profile) advisor axes; `docs/configuration.md` owns their rule and default precedence.
The captain may override those profiles through the documented local layer; a per-task instruction such as "run this one on codex" overrides them for that dispatch only.
For a profile array, load `quota-array-dispatch` after establishing harness and provider facts here.
When the opt-in `bin/fm-dispatch-resolve.sh` is on, its `clear` answer already names the concrete axes; `docs/configuration.md` "Typed dispatch resolution" owns that contract.

`../secondmate-provisioning/SKILL.md` owns inherited local material.
Its harness consequence is that a secondmate's workers receive literal `config/crew-harness` and `config/crew-dispatch.json`, while the primary-only `config/secondmate-harness` is never inherited because secondmates do not spawn secondmates.
A concrete crew value such as `codex` carries that runtime into the secondmate home.
Unset or `default` carries no concrete value, so its workers use that home's own or detected harness rather than the primary's effective crew harness.
The inherited dispatch file, when present, layers with the synced repository's same tracked best-fit profiles there.

## Owners

`../../../bin/fm-spawn.sh` owns launch, autonomy, concrete flags, task-kind compatibility, and worker turn-end wiring.
Natural-language rules stay with firstmate, while scripts receive concrete axes.
The one exception is the optional Jev second opinion below, which forwards rule text to an external advisory and prints data but never selects a rule or effort.

`../../../bin/fm-busy-lib.sh` owns semantic busy trust.
Composer shapes, glyphs, placeholders, popups, rendered delivery signals, and the `empty` / `pending` / `pending-unproven` / `unknown` decision belong only to `../../../bin/fm-composer-lib.sh`.
Tool references record empirical knowledge for those executable owners.

## Optional Jev dispatch second opinion

When `bin/fm-jev.sh status` reports a configured key, firstmate consults `bin/fm-jev.sh dispatch-tier --task-file <task text> --task-id <id>` at crewmate or scout intake only when a consult trigger below holds; `effort` rates ambiguity alone when the rule is settled and only the effort is open.
`docs/configuration.md` "TypeSafe Jev dispatch advisory" owns the key file, data egress, audit log, and hard exclusions, and the script header owns its mechanics.

TypeSafe documents Jev as a fast, calibrated System One model to insert only where a judgment is actually needed, keeping deterministic decisions in code and acting on its confidence ([How to build with TypeSafe](https://docs.typesafe.ai/concepts/how-to-build-with-system-one), [Confidence](https://docs.typesafe.ai/confidence), [Confidence-gated routing](https://docs.typesafe.ai/patterns/confidence-routing)).
So a dispatch that a fixed rule already decides gets no consult, and a consult is warranted only where the rule or effort choice is a genuine judgment.

Consult when at least one of these holds after you have formed your own choice:

- **Rule tie:** two or more effective dispatch rules plausibly match the task, or you cannot tell whether any rule's `when` text matches rather than the default.
- **Effort split:** no explicit captain or configured effort applies, and the generic fallback leaves you genuinely between two adjacent levels because the approach's ambiguity is unclear.
- **High-consequence under-tiering:** the task is novel to the project or has a wide blast radius, such as a cross-subsystem change, a migration, or a shared contract, and your choice is below the strongest reasoning class or below `high` effort; [risk-based thresholds](https://docs.typesafe.ai/confidence) call for more certainty before acting when a wrong call costs more.

Skip the consult, and record nothing, when any of these holds:

- An explicit per-task captain override fixes the profile or effort.
- Exactly one rule's `when` text clearly matches, or clearly none does, and the effort is fixed by captain, configuration, or that rule's profile.
- The work is not new intake: a relaunch, recovery, resume, scout promotion, re-validation, or a re-run or follow-up of an already-dispatched task keeps that task's recorded choice.
- The action steers an existing worker rather than dispatching one, such as answering its decision or steering a rebase, conflict resolution, or mechanical merge.
- No trigger above holds; a consult with nothing genuinely open is the documented anti-pattern of asking the model what fixed logic already decides.

The captain-override, non-intake, and worker-steering skips always win; otherwise any consult trigger wins over the single-obvious-rule skip, which applies only when no trigger holds.

When you consult:

1. Decide first: settle your own rule and effort choice before consulting, so the advice cannot anchor it.
2. On `JEV_UNAVAILABLE` or a disabled key, proceed with your choice unchanged; never retry, wait, or escalate for it.
3. Read the advice through the documented confidence bands, using `tier_confidence` for the tier and for the effort when `effort_source=rule`, and the ambiguity `confidence` for the effort when `effort_source=ambiguity` or in `effort` mode.
   Below 0.5 is no signal, so proceed with your choice; when Jev agrees at any confidence, proceed.
4. When Jev favors a different tier or effort at 0.5 or above, re-read both rule texts against the task once, then keep or switch with judgment; at 0.9 or above, keep your choice only when you can name the concrete rule-text reason it fits better.
   When Jev's recommended effort is lower than yours at 0.5 or above, follow the lower effort unless you can name a concrete reason - new engine logic, security or privacy, replay or persistence, or a high blast radius - and record that reason.
   Your final choice stands and nothing switches automatically.
5. After every consult, record the actual choice and whether you followed the advice with `bin/fm-jev.sh record --task-id <id> --tier <label|none> --effort <effort> --followed yes|no|partial --reason <short why>`, naming the trigger that prompted the consult in the reason, so `bin/fm-jev.sh report` can judge Jev's value per confidence band through use.

The advice ranks rules, never a profile array's candidates: a matched array still goes through `quota-array-dispatch`, and the strongest-reasoning-class and effort precedence rules in `references/common/model-and-effort.md` are untouched.
Never consult Jev for merge approval or PR readiness, ask-user dispositions, destructive, irreversible, or security-sensitive determinations, quota-array profile selection, or any watcher, away-mode, supervision, or startup path.
Treat its output as internal evidence and never relay it verbatim to the captain.

## Adapter verification

For an approved new adapter check, use the spawn owner's raw-launch escape hatch only for a trivial supervised task.
Verify detection in `../../../bin/fm-harness.sh`, launch in `../../../bin/fm-spawn.sh`, busy state in `../../../bin/fm-busy-lib.sh`, shared composer behavior in `../../../bin/fm-composer-lib.sh`, lifecycle in `../../../bin/fm-control-lib.sh`, and tmux liveness in `../../../bin/backends/tmux.sh` when secondmate use is supported.
Also verify primary integration through `references/common/primary-hooks.md`, model discovery through `references/common/model-and-effort.md`, and one tool record.
A value remains unreachable until its executable owner, portable regression, applicable credentialed live guard, and verification record land together.
`../firstmate-coding-guidelines/SKILL.md` owns harness-dependent proof.
