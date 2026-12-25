#!/bin/bash
# Run server/setup.js with a temporary WARMTH_LICENSE_STORE without touching
# the real license file. With no STRIPE_SECRET_KEY, exit 2.
# Note: node setup.js updates server/.env in place.
set -euo pipefail

root="$(git rev-parse --show-toplevel)"
real="$HOME/Library/Application Support/warmth/license"

stamp() {
  if [[ -e "$1" ]]; then
    stat -f %m "$1"
  else
    echo missing
  fi
}

before="$(stamp "$real")"
fail() {
  echo "$*" >&2
  after="$(stamp "$real")"
  if [[ "$before" != "$after" ]]; then
    echo "real license mtime changed" >&2
    exit 1
  fi
  exit 2
}

if [[ -z "${STRIPE_SECRET_KEY:-}" ]]; then
  echo "missing STRIPE_SECRET_KEY" >&2
  after="$(stamp "$real")"
  if [[ "$before" != "$after" ]]; then
    echo "real license mtime changed" >&2
    exit 1
  fi
  exit 2
fi

store="$(mktemp -d "${TMPDIR:-/tmp}/nsstore.XXXXXX")"
cleanup() {
  rm -rf "$store"
}
trap cleanup EXIT INT TERM

export WARMTH_LICENSE_STORE="$store/licenses.json"
export PUBLIC_BASE_URL="${PUBLIC_BASE_URL:-http://127.0.0.1:8787}"
(
  cd "$root/server"
  node setup.js
) || fail "could not set up the test price"

echo "setup completed with a temp store (server/.env was updated in place)." >&2
after="$(stamp "$real")"
if [[ "$before" != "$after" ]]; then
  echo "real license mtime changed" >&2
  exit 1
fi
exit 0
