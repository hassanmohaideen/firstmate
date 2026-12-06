#!/usr/bin/env bash
# fm-ci-local.sh - run the behavior suite locally in Docker with CI parity.
#
# Usage:
#   fm-ci-local.sh [fm-test-run.sh args...]     (default: --portable)
#
# GitHub CI runs every Linux test job on the hosted ubuntu-24.04 x86_64 runner
# (.github/workflows/ci.yml). That runner is a VM image, not a published
# container, so this script uses the same OS release and architecture as its
# container base: ubuntu:24.04 on linux/amd64 (emulated on Apple Silicon).
# Inside it, it installs the interpreters the suites need (python3, ruby) and
# the same pinned tools CI installs - ShellCheck through
# bin/fm-install-shellcheck.sh and tasks-axi from npm - then runs
# bin/fm-test-run.sh with the given arguments from this checkout.
#
# The checkout and its git common directory are bind-mounted at their host
# paths so git history works inside a linked worktree, and the container runs
# as the invoking uid/gid so nothing it writes is root-owned on the host.
# The derived tool image is built (and cached by Docker) on every run, and the
# container exits with bin/fm-test-run.sh's status.
#
# On Apple Silicon, full suites (e.g. --portable) need Rosetta-backed amd64
# Docker (colima started with --vz-rosetta, or Docker Desktop with Rosetta
# enabled): plain qemu emulation is unreliable for heavy tests (python3
# segfaults, bearings-snapshot timeouts), while light focused tests run fine.
# The tool image uses Ubuntu 24.04's packaged Node (18.x), whereas GitHub's
# ubuntu-24.04 runner preinstalls a newer Node (20/22), so tasks-axi runs on a
# different Node major locally.
#
# Environment:
#   FM_CI_LOCAL_DOCKER   docker executable (default: docker)
set -eu

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DOCKER=${FM_CI_LOCAL_DOCKER:-docker}
BASE_IMAGE=ubuntu:24.04
PLATFORM=linux/amd64
TAG=fm-ci-local:ubuntu-24.04

case "${1:-}" in
  -h|--help)
    sed -n '2,/^set -eu$/{/^#/p;}' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
esac
[ "$#" -gt 0 ] || set -- --portable

command -v "$DOCKER" >/dev/null 2>&1 || {
  printf 'fm-ci-local.sh: %s is required; install Docker and retry\n' "$DOCKER" >&2
  exit 1
}

GIT_COMMON=$(cd "$ROOT" && cd "$(git rev-parse --git-common-dir)" && pwd)

printf '%s\n' \
  "FROM $BASE_IMAGE" \
  "RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends bash ca-certificates curl git jq nodejs npm procps python3 ruby tmux xz-utils && rm -rf /var/lib/apt/lists/*" |
  "$DOCKER" build --platform "$PLATFORM" -t "$TAG" -

mounts=(-v "$ROOT:$ROOT")
case "$GIT_COMMON/" in
  "$ROOT"/*) ;;
  *) mounts+=(-v "$GIT_COMMON:$GIT_COMMON") ;;
esac

# shellcheck disable=SC2016 # expanded inside the container, not here
inner='set -eu
mkdir -p "$HOME/bin"
bin/fm-install-shellcheck.sh "$HOME/bin"
npm install -g --silent --prefix "$HOME/npm" tasks-axi >/dev/null
export PATH="$HOME/bin:$HOME/npm/bin:$PATH"
exec bin/fm-test-run.sh "$@"'

exec "$DOCKER" run --rm --platform "$PLATFORM" \
  --user "$(id -u):$(id -g)" -e HOME=/tmp/fm-ci-home -e CI=true \
  "${mounts[@]}" -w "$ROOT" "$TAG" bash -c "$inner" fm-ci-local "$@"
