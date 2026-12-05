#!/usr/bin/env bash
# Behavior tests for the tracked crew-dispatch defaults (defaults/crew-dispatch.json).
#
# These tests drive bootstrap's dispatch validation and verbose-info reporting
# interface against the real tracked defaults file. They verify that the general
# tier rules added alongside the existing Playop rules are accepted by the schema
# validator, produce the right resolved profiles in bootstrap's computed output,
# and preserve the ordering invariants documented in docs/configuration.md.
# They do not assert source bytes of the JSON; they assert bootstrap's computed
# profile-summary output, which is the resolver's public reporting interface.
set -u

# shellcheck source=tests/lib.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BASE_PATH=${FM_TEST_BASE_PATH:-/usr/bin:/bin:/usr/sbin:/sbin}
TMP_ROOT=$(fm_test_tmproot fm-crew-dispatch-defaults)

unset TMUX TMUX_PANE HERDR_ENV HERDR_PANE_ID HERDR_SESSION HERDR_SOCKET_PATH \
  CMUX_WORKSPACE_ID CMUX_SURFACE_ID CMUX_SOCKET_PATH CMUX_TAB_ID CMUX_PANEL_ID 2>/dev/null || true

make_defaults_home() {
  local case_dir=$1 home fakebin real_jq
  home="$case_dir/home"
  fakebin=$(fm_fakebin "$case_dir")
  mkdir -p "$home/config"
  printf '%s\n' manual > "$home/config/backlog-backend"
  fm_fake_exit0 "$fakebin" tmux node chrome-devtools-axi treehouse tasks-axi quota-axi no-mistakes
  fm_fake_version_tool "$fakebin" lavish-axi FM_FAKE_LAVISH_AXI_VERSION 0.1.46
  cat > "$fakebin/gh-axi" <<'SH'
#!/usr/bin/env bash
case "${1:-}" in
  auth) printf 'Logged in to github.com\n'; exit 0 ;;
  *) exit 0 ;;
esac
SH
  chmod +x "$fakebin/gh-axi"
  real_jq=$(command -v jq 2>/dev/null) || fail "jq is required for dispatch defaults tests"
  cat > "$fakebin/jq" <<SH
#!/usr/bin/env bash
exec '$real_jq' "\$@"
SH
  chmod +x "$fakebin/jq"
  printf '%s\n' "$home|$fakebin"
}

test_tracked_defaults_json_validates_against_schema() {
  local case_dir home fakebin out
  case_dir="$TMP_ROOT/defaults-validate"
  IFS='|' read -r home fakebin <<EOF
$(make_defaults_home "$case_dir")
EOF

  out=$(PATH="$fakebin:$BASE_PATH" FM_HOME="$home" FM_ROOT_OVERRIDE="$home" \
    FM_TEST_DISPATCH_DEFAULTS_PATH="$ROOT/defaults/crew-dispatch.json" \
    FM_FAKE_TREEHOUSE_LEASE_HELP=1 "$ROOT/bin/fm-bootstrap.sh" 2>&1)
  case "$out" in
    *"CREW_DISPATCH: invalid"*)
      fail "tracked defaults/crew-dispatch.json failed schema validation: $out" ;;
  esac
  pass "tracked defaults/crew-dispatch.json validates against the documented schema without errors"
}

test_tracked_defaults_easy_tier_resolves_sonnet_medium_with_advisor() {
  local case_dir home fakebin out
  case_dir="$TMP_ROOT/defaults-easy"
  IFS='|' read -r home fakebin <<EOF
$(make_defaults_home "$case_dir")
EOF

  out=$(PATH="$fakebin:$BASE_PATH" FM_HOME="$home" FM_ROOT_OVERRIDE="$home" \
    FM_TEST_DISPATCH_DEFAULTS_PATH="$ROOT/defaults/crew-dispatch.json" \
    FM_BOOTSTRAP_VERBOSE_FACTS=1 FM_FAKE_TREEHOUSE_LEASE_HELP=1 \
    "$ROOT/bin/fm-bootstrap.sh" 2>&1)
  assert_contains "$out" "-> claude/claude-sonnet-4-6/medium advisor=claude-opus-5-5" \
    "tracked easy general tier did not resolve to Sonnet 4.6 / medium / Opus 5.5 advisor"
  pass "tracked easy general tier resolves to Sonnet 4.6 / medium with Opus 5.5 advisor"
}

test_tracked_defaults_playop_rules_remain_opus() {
  local case_dir home fakebin out
  case_dir="$TMP_ROOT/defaults-playop"
  IFS='|' read -r home fakebin <<EOF
$(make_defaults_home "$case_dir")
EOF

  out=$(PATH="$fakebin:$BASE_PATH" FM_HOME="$home" FM_ROOT_OVERRIDE="$home" \
    FM_TEST_DISPATCH_DEFAULTS_PATH="$ROOT/defaults/crew-dispatch.json" \
    FM_BOOTSTRAP_VERBOSE_FACTS=1 FM_FAKE_TREEHOUSE_LEASE_HELP=1 \
    "$ROOT/bin/fm-bootstrap.sh" 2>&1)
  assert_contains "$out" "-> claude/claude-opus-5-5/xhigh" \
    "tracked unresolved-architecture Playop profile lost Opus 5.5 xhigh after adding general tiers"
  assert_contains "$out" "source-side privacy, persistence, authorization, replay, or authoritative undo. -> claude/claude-opus-5-5/high" \
    "tracked foundational Playop profile lost Opus 5.5 high after adding general tiers"
  assert_contains "$out" "changes no engine behavior, contract, or test. -> claude/claude-opus-5-5/low" \
    "tracked promotion-only Playop profile lost Opus 5.5 low after adding general tiers"
  pass "all tracked Playop rules remain on Opus 5.5 after adding the general tiers"
}

test_tracked_defaults_default_resolves_sonnet_medium_with_advisor() {
  local case_dir home fakebin out
  case_dir="$TMP_ROOT/defaults-default"
  IFS='|' read -r home fakebin <<EOF
$(make_defaults_home "$case_dir")
EOF

  out=$(PATH="$fakebin:$BASE_PATH" FM_HOME="$home" FM_ROOT_OVERRIDE="$home" \
    FM_TEST_DISPATCH_DEFAULTS_PATH="$ROOT/defaults/crew-dispatch.json" \
    FM_BOOTSTRAP_VERBOSE_FACTS=1 FM_FAKE_TREEHOUSE_LEASE_HELP=1 \
    "$ROOT/bin/fm-bootstrap.sh" 2>&1)
  assert_contains "$out" "BOOTSTRAP_INFO: crew dispatch default: claude/claude-sonnet-4-6/medium advisor=claude-opus-5-5" \
    "tracked default profile did not resolve to Sonnet 4.6 / medium / Opus 5.5 advisor"
  pass "tracked default resolves to Sonnet 4.6 / medium with Opus 5.5 advisor"
}

test_tracked_defaults_playop_rules_precede_general_tiers() {
  local case_dir home fakebin out
  case_dir="$TMP_ROOT/defaults-ordering"
  IFS='|' read -r home fakebin <<EOF
$(make_defaults_home "$case_dir")
EOF

  out=$(PATH="$fakebin:$BASE_PATH" FM_HOME="$home" FM_ROOT_OVERRIDE="$home" \
    FM_TEST_DISPATCH_DEFAULTS_PATH="$ROOT/defaults/crew-dispatch.json" \
    FM_BOOTSTRAP_VERBOSE_FACTS=1 FM_FAKE_TREEHOUSE_LEASE_HELP=1 \
    "$ROOT/bin/fm-bootstrap.sh" 2>&1)
  case "$out" in
    *"no harder tier above matches. -> claude/claude-opus-5-5/medium"*"claude/claude-sonnet-4-6/medium"*) : ;;
    *) fail "tracked Playop bounded-tier rule must appear before the general easy tier in verbose output" ;;
  esac
  pass "all tracked Playop rules precede the general tiers in the reported rule order"
}

test_tracked_defaults_requires_explicit_harness_on_ship_spawn() {
  local case_dir home proj wt fakebin launchlog out status
  case_dir="$TMP_ROOT/defaults-harness"
  home="$case_dir/home"
  proj="$case_dir/project"
  wt="$case_dir/wt"
  launchlog="$case_dir/launch.log"

  mkdir -p "$home/data" "$home/projects" "$home/state" "$home/config"
  printf '%s\n' claude > "$home/config/crew-harness"
  printf '%s\n' manual > "$home/config/backlog-backend"
  fm_git_worktree "$proj" "$wt" "wt-defaults-harness"
  touch "$home/state/.last-watcher-beat"
  mkdir -p "$home/data/defaults-harness-z1"
  printf 'brief for defaults-harness-z1\n' > "$home/data/defaults-harness-z1/brief.md"

  fakebin=$(fm_fakebin "$case_dir/fake")
  cat > "$fakebin/tmux" <<'SH'
#!/usr/bin/env bash
set -u
case "${1:-}" in
  display-message) printf 'firstmate\n'; exit 0 ;;
  list-windows|has-session|new-session|kill-window|new-window) exit 0 ;;
  send-keys) exit 0 ;;
  *) exit 0 ;;
esac
SH
  chmod +x "$fakebin/tmux"
  fm_fake_exit0 "$fakebin" treehouse
  : > "$launchlog"

  out=$(FM_ROOT_OVERRIDE='' FM_HOME="$home" \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    FM_PROJECTS_OVERRIDE="$home/projects" FM_CONFIG_OVERRIDE="$home/config" \
    FM_SPAWN_NO_GUARD=1 FM_FAKE_PANE_PATH="$wt" TMUX="fake,1,0" \
    CLAUDE_CONFIG_DIR='' FM_FAKE_LAUNCH_LOG="$launchlog" \
    FM_TEST_DISPATCH_DEFAULTS_PATH="$ROOT/defaults/crew-dispatch.json" \
    GROK_HOME="$home/grok-home" PATH="$fakebin:$PATH" \
    "$ROOT/bin/fm-spawn.sh" defaults-harness-z1 "$proj" --mode no-mistakes --yolo off 2>&1)
  status=$?
  expect_code 1 "$status" "ship spawn without explicit harness should fail when new tracked defaults are active"
  assert_contains "$out" "defaults/crew-dispatch.json is active - pass an explicit harness resolved from the dispatch rules" \
    "new tracked defaults did not enforce the explicit-harness consultation backstop"
  pass "tracked defaults with general tiers still enforce explicit harness resolution on ship spawns"
}

test_tracked_defaults_json_validates_against_schema
test_tracked_defaults_easy_tier_resolves_sonnet_medium_with_advisor
test_tracked_defaults_playop_rules_remain_opus
test_tracked_defaults_default_resolves_sonnet_medium_with_advisor
test_tracked_defaults_playop_rules_precede_general_tiers
test_tracked_defaults_requires_explicit_harness_on_ship_spawn

echo "# all fm-crew-dispatch-defaults tests passed"
