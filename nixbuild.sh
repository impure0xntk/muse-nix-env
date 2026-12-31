#!/usr/bin/env bash
# Wrapper around `nix build` for this VM.
#
# Without the build sandbox, some builders (Go etc.) create
# /homeless-shelter (their $HOME), and Nix then refuses the *next*
# derivation in the same invocation. Retry only when that actually
# happened; deterministic build failures fail fast instead of
# burning 30 attempts.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/env.sh"
LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT
for i in $(seq 1 30); do
  rm -rf /homeless-shelter
  if nix build --max-jobs 1 --keep-going "$@" 2> >(tee "$LOG" >&2); then
    rm -rf /homeless-shelter
    exit 0
  fi
  if [ ! -e /homeless-shelter ] && ! grep -q 'homeless-shelter' "$LOG"; then
    echo "nixbuild: failure is not the homeless-shelter issue; not retrying" >&2
    exit 1
  fi
  echo "nixbuild: attempt $i hit homeless-shelter, retrying" >&2
done
echo "nixbuild: giving up after 30 attempts" >&2
exit 1
