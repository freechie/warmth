#!/bin/sh
# The deployed webhook secret is the dashboard endpoint secret. The stripe
# listen line is only the local http hint. server/.env stays untracked.
set -eu

root=$(git rev-parse --show-toplevel)
setup="$root/server/setup.js"
cd "$root"

if ! git check-ignore -q server/.env; then
  printf 'server webhook: server/.env is not ignored\n' >&2
  exit 1
fi
if git ls-files --error-unmatch server/.env >/dev/null 2>&1; then
  printf 'server webhook: server/.env is tracked\n' >&2
  exit 1
fi

if ! grep -q 'webhookEndpoints.create' "$setup"; then
  printf 'server webhook: setup.js does not create a dashboard endpoint\n' >&2
  exit 1
fi
if ! grep -q 'webhookSecret = endpoint.secret' "$setup"; then
  printf 'server webhook: setup.js does not keep endpoint.secret\n' >&2
  exit 1
fi
if ! grep -q 'localhost:8787/webhook' "$setup"; then
  printf 'server webhook: stripe listen hint does not forward to localhost\n' >&2
  exit 1
fi
count=$(grep -c 'stripe listen' "$setup" || true)
if [ "$count" -ne 1 ]; then
  printf 'server webhook: expected one stripe listen hint, found %s\n' "$count" >&2
  exit 1
fi

# create sits in the https branch. listen sits in the other branch.
awk '
  function count(s, ch,   n, i) {
    n = 0
    for (i = 1; i <= length(s); i++) if (substr(s, i, 1) == ch) n++
    return n
  }
  {
    opens = count($0, "{")
    closes = count($0, "}")
    if ($0 ~ /if \(base\.startsWith\("https:\/\/"\)\)/) {
      https = 1
      hdepth = opens - closes
      next
    }
    if ($0 ~ /if \(!base\.startsWith\("https:\/\/"\)\)/) {
      https = 0
      hdepth = 0
      local = 1
      ldepth = opens - closes
      next
    }
    if (/webhookEndpoints\.create/ && https != 1) bad = "create is outside the https branch"
    if (/stripe listen/ && local != 1) bad = "stripe listen is outside the local http branch"
    if (https == 1) {
      hdepth += opens - closes
      if (hdepth <= 0) https = 0
    }
    if (local == 1) {
      ldepth += opens - closes
      if (ldepth <= 0) local = 0
    }
  }
  END {
    if (bad != "") {
      print "server webhook: " bad > "/dev/stderr"
      exit 1
    }
  }
' "$setup"

printf 'server webhook: dashboard secret, local listen hint\n'
