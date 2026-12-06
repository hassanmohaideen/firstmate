# Control and recovery

Load this with the running or recorded tool reference for trust, skill invocation, interrupt, exit, resume, or recovery.

## Typed data and lifecycle control

The router owns lifecycle-only control and recorded-harness selection.
Conversation and harness-native skill invocation use `../../../bin/fm-send.sh`.
`../../../docs/agent-control.md` owns the data-plane split, and `../../../bin/fm-control-lib.sh` owns executable capabilities.
Tool-reference exit and interrupt values are empirical records, not keys to improvise; a new adapter remains uncontrollable until they land in that owner.
Let the control plane verify postconditions.

## Trust and skill submission

Inspect after spawn within the tool's readiness window.
Select only its documented trust choice from the active Firstmate home, binding `FM_HOME` unless already correct, then inspect again under the router-owned completion postcondition.
No observed dialog proves only that launch.

Each supported harness handles its folder-trust gate differently, and the tool reference owns the detail.
For Claude, load `references/harness/claude.md`; its workspace-trust section owns the non-key-answerable gate and spawn-time pre-registration for every spawn kind.
agy gates every fresh worktree too; the spawn pre-registers it in agy's own store the same way, and a strict post-launch gate answers any dialog that still renders before the spawn reports success.
Cursor suppresses its dialog with launch-time `--trust`, and Muse suppresses its own with `--yolo`.
Kiro suppresses its `--trust-all-tools` confirmation modal with a `chat.disableTrustAllConfirmation` setting the spawn seeds into the per-task `KIRO_HOME`; `references/harness/kiro.md` owns that recipe and where the decision persists.
Grok renders a folder-trust gate in a linked worktree, and `references/harness/grok.md` owns how to verify the worker's real location, answer it, and where the decision persists; the project picker is a separate dialog that stays absent when the spawn starts in a git root.
Pi gates the fresh-worktree case too, but unlike Claude its dialog is answered with Enter, and `references/harness/pi.md` owns that recipe and where the decision persists.
Codex shows a directory-trust dialog on the first run for a repository root.

Use the tool's exact skill form, or natural language only when no separate command is verified or the form remains uncertain.
A successful send or key return is not proof of submission; require the tool-specific postcondition.
Popup, queued-input, and readiness handling belongs to `../../../bin/fm-composer-lib.sh` and the selected backend.

## Interrupt and exit

Use the control plane so capabilities are checked first.
Interrupt preserves the agent and work; exit stops only the agent and preserves its endpoint, isolated copy, and uncommitted changes.
Cleanup and discard are not lifecycle verbs.
The tool reference records repeat, acknowledgement, and clearing behavior, while the executable owner sends or refuses the sequence.

Compaction is a third lifecycle verb: `bin/fm-control.sh <task-id> compact` submits the harness's verified native compaction command at a committed seam and is a reported no-op elsewhere.

## Context compaction

A long-running crewmate should proactively compact its own context at a clean task-phase seam - after investigation and before implementation, before a validation run, or when moving to a distinct new subsystem - rather than relying only on the harness's automatic mid-thought compaction.
`bin/fm-brief.sh` carries that behavioral nudge (when and why to compact) in every ship and scout brief, and firstmate also compacts a worker automatically at its committed seams through `bin/fm-control.sh <id> compact` (`AGENTS.md` section 7 owns when).
`bin/fm-control-lib.sh`'s `fm_control_compact_command` is the single executable owner of the command each harness receives; this section owns only the per-harness verification status behind it.
Both paths are safe by construction: a harness with no verified manual compaction command no-ops rather than working around the gap.
Automatic in-run compaction, which several adapters' busy-state rows already note, is not a substitute, because a proactive at-a-seam compaction needs a command the worker can invoke.

Record only a manually verified command here, following this skill's verified-versus-unknown discipline; never guess one, because a fabricated command wastes a worker turn and can land as unintended composer text.
These commands are interactive TUI slash commands rather than `--help` subcommands, so verifying an unconfirmed one means driving the real harness in a live session, the same bar the harness-dependent-checks rule sets.

| Harness | Verified manual compaction | Status |
|---|---|---|
| claude | `/compact` (optionally `/compact <instructions>`) | Verified: claude is firstmate's own reference harness and exposes the native manual compaction slash command. |
| grok | `/compact` (argument-taking, so a genuine second Enter submits it) | Verified live - the same command is recorded in the Skill row of `references/harness/grok.md` (`/compact` expands to `/compact compaction instructions`). |
| codex | Not verified here | No manually verified command yet; the nudge no-ops on codex until a live session confirms one. |
| opencode | Not verified here | No manually verified command yet; the nudge no-ops on opencode until a live session confirms one. |
| pi / pi-signed | Not verified here | Pi performs automatic in-run compaction (`references/harness/pi.md` busy row and the `session_compact` reason in `docs/sessionstart-nudge.md`), but no manual worker command is verified; the nudge no-ops until a live session confirms one. |
| kimi | Not verified here | No manually verified command yet; the nudge no-ops on kimi until a live session confirms one. |
| muse | Not verified here | No manually verified command yet; the nudge no-ops on muse until a live session confirms one. |

## Resume and recovery

Native resume availability and form belong solely to the selected tool reference.
Use native resume only when both that reference and the recovery procedure call for it.
Deterministic relaunch instead trusts instructions on disk, not a private session, and never needs a session id printed at exit.
One relaunch-time exception is the runtime's own recorded session identity, used only to keep that runtime's status authority valid across the replacement - `../../../docs/agent-control.md` "Transactional relaunch" owns it.

`../stuck-crewmate-recovery/SKILL.md` owns worker recovery and `../secondmate-provisioning/SKILL.md` owns secondmate recovery; both preserve recorded work.
The router's recovery scenarios select the additional common references for replacement profiles and secondmates.
