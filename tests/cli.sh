#!/bin/sh
# Copyright 2026 John Richard Molina
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
# implied.
# See the License for the specific language governing permissions and
# limitations under the License.

set -u
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
BIN="${WARMTH_CLI_BIN:-$ROOT/warmth}"
SUPPORT="$HOME/Library/Application Support/warmth"
fail=0

stamp() {
  if [ -f "$1" ]; then
    stat -f %m "$1"
  else
    echo missing
  fi
}

before_max=$(stamp "$SUPPORT/max")
before_full=$(stamp "$SUPPORT/full")
before_secret=$(stamp "$SUPPORT/install-secret")

reject() {
  name=$1
  want=$2
  shift 2
  out=$(mktemp)
  err=$(mktemp)
  "$BIN" "$@" >"$out" 2>"$err"
  code=$?
  if [ "$code" -ne 1 ]; then
    echo "fail $name: exit $code want 1"
    fail=$((fail + 1))
  fi
  if ! grep -F -q -- "$want" "$err"; then
    echo "fail $name: stderr missing [$want]"
    cat "$err" >&2
    fail=$((fail + 1))
  fi
  if [ -s "$out" ]; then
    echo "fail $name: stdout not empty"
    cat "$out" >&2
    fail=$((fail + 1))
  fi
  rm -f "$out" "$err"
}

help_ok() {
  name=$1
  shift
  out=$(mktemp)
  err=$(mktemp)
  "$BIN" "$@" >"$out" 2>"$err"
  code=$?
  if [ "$code" -ne 0 ]; then
    echo "fail $name: exit $code want 0"
    fail=$((fail + 1))
  fi
  if ! grep -F -q "Menu bar:" "$out"; then
    echo "fail $name: help missing Menu bar"
    fail=$((fail + 1))
  fi
  if [ -s "$err" ]; then
    echo "fail $name: stderr not empty"
    cat "$err" >&2
    fail=$((fail + 1))
  fi
  rm -f "$out" "$err"
}

help_ok "-h" -h
help_ok "--help" --help
help_ok "help" help

doc_home=$(mktemp -d)
doc_out=$(mktemp)
doc_err=$(mktemp)
HOME="$doc_home" CFFIXED_USER_HOME="$doc_home" "$BIN" doctor >"$doc_out" 2>"$doc_err"
doc_code=$?
if [ "$doc_code" -ne 0 ] || [ -s "$doc_err" ] || \
   ! grep -F -q "macOS:" "$doc_out" || \
   ! grep -F -q "CBBlueLightClient: ok" "$doc_out" || \
   ! grep -F -q "SkyLight: ok" "$doc_out" || \
   ! grep -F -q "daemon:" "$doc_out" || \
   ! grep -F -q "license:" "$doc_out" || \
   [ -e "$doc_home/Library/Application Support/warmth/install-id" ]; then
  echo "fail doctor: exit $doc_code"
  cat "$doc_out" >&2
  cat "$doc_err" >&2
  fail=$((fail + 1))
fi
rm -rf "$doc_home" "$doc_out" "$doc_err"

reject "101" "usage: warmth" 101
reject "max" "usage: warmth" max
reject "max 0" "usage: warmth" max 0
reject "max 101" "usage: warmth" max 101
reject "max 60%" "usage: warmth" max 60%
reject "schedule nope" "use off, custom, or sunset" schedule nope
reject "clock 13" "use 12 or 24" clock 13
reject "login maybe" "use on or off" login maybe
reject "dark maybe" "use on or off" dark maybe
reject "tone maybe" "use on or off" tone maybe
# Brightness control was removed: these are unknown commands now, refused
# with usage before anything reaches the daemon.
reject "brightness" "usage: warmth" brightness
reject "brightness 3 40" "usage: warmth" brightness 3 40
reject "keys" "usage: warmth" keys
reject "ddc" "usage: warmth" ddc

# The install secret is read from stdin, never taken as an argument; these
# are refused before anything is read or saved.
value=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
reject "license secret value" "takes no value" license secret "$value"
reject "license secret --replace value" "takes no value" license secret --replace "$value"
reject "license secret value --replace" "takes no value" license secret "$value" --replace
reject "license secret --force" "takes no value" license secret --force
out=$(mktemp)
err=$(mktemp)
"$BIN" license secret "$value" >"$out" 2>"$err" </dev/null
if grep -F -q "$value" "$out" "$err"; then
  echo "fail license secret: echoed the value"
  fail=$((fail + 1))
fi
printf 'not-a-secret\n' | "$BIN" license secret >"$out" 2>"$err"
code=$?
if [ "$code" -ne 1 ] || ! grep -F -q "isn't an install secret" "$err" || grep -F -q "not-a-secret" "$out" "$err"; then
  echo "fail license secret: bad piped secret (exit $code)"
  cat "$err" >&2
  fail=$((fail + 1))
fi
"$BIN" license secret >"$out" 2>"$err" </dev/null
code=$?
if [ "$code" -ne 1 ] || ! grep -F -q "no install secret was entered" "$err"; then
  echo "fail license secret: empty stdin (exit $code)"
  cat "$err" >&2
  fail=$((fail + 1))
fi
rm -f "$out" "$err"

out=$(mktemp)
err=$(mktemp)
"$BIN" ramp '8:30pm;id' >"$out" 2>"$err"
code=$?
if [ "$code" -ne 1 ]; then
  echo "fail ramp inject: exit $code want 1"
  fail=$((fail + 1))
fi
if ! grep -F -q "use a time like 8:30 PM" "$err"; then
  echo "fail ramp inject: stderr"
  cat "$err" >&2
  fail=$((fail + 1))
fi
if grep -F -q "8:30pm;id" "$err" || grep -F -q "8:30pm;id" "$out"; then
  echo "fail ramp inject: echoed payload"
  fail=$((fail + 1))
fi
rm -f "$out" "$err"

# A 10-character hex code goes to seat redemption; anything else is checked as a token.
reject "license bad token" "that license was rejected" license not-a-token
home_code=$(mktemp -d)
out=$(mktemp)
err=$(mktemp)
HOME="$home_code" CFFIXED_USER_HOME="$home_code" "$BIN" license 0123456789 >"$out" 2>"$err"
code=$?
if [ "$code" -ne 1 ] || ! grep -F -q "could not reach the license server" "$err" || [ -s "$out" ]; then
  echo "fail license join code: exit $code"
  cat "$err" >&2
  fail=$((fail + 1))
fi
rm -rf "$out" "$err" "$home_code"

# Plain warmth only reports: with no app reachable it says so and
# starts nothing. A fresh home (CFFIXED_USER_HOME) has no socket.
home=$(mktemp -d)
before_procs=$(pgrep -x warmth-swift | wc -l)
out=$(mktemp)
err=$(mktemp)
CFFIXED_USER_HOME="$home" "$BIN" >"$out" 2>"$err"
code=$?
sleep 1
after_procs=$(pgrep -x warmth-swift | wc -l)
if [ "$code" -ne 1 ] || ! grep -F -q "Warmth isn't running" "$err" ||
  ! grep -F -q "warmth <0-100>" "$err" || [ -s "$out" ]; then
  echo "fail status not running: exit $code"
  cat "$err" >&2
  fail=$((fail + 1))
fi
if [ "$before_procs" -ne "$after_procs" ] || [ -e "$home/Library/Application Support/warmth/warmthd.sock" ]; then
  echo "fail status not running: started Warmth"
  fail=$((fail + 1))
fi
rm -rf "$out" "$err" "$home"

after_max=$(stamp "$SUPPORT/max")
after_full=$(stamp "$SUPPORT/full")
after_secret=$(stamp "$SUPPORT/install-secret")
if [ "$before_max" != "$after_max" ] || [ "$before_full" != "$after_full" ] ||
  [ "$before_secret" != "$after_secret" ]; then
  echo "fail files changed: max $before_max -> $after_max full $before_full -> $after_full secret $before_secret -> $after_secret"
  fail=$((fail + 1))
fi

# Live CLI-to-socket wire protocol test against a mock Unix socket server.
sock_home=$(mktemp -d /tmp/wcli.XXXXXX)
sock_dir="$sock_home/Library/Application Support/warmth"
mkdir -p "$sock_dir"
sock_path="$sock_dir/warmthd.sock"
python3 -c '
import os, socket, sys
sock_path = sys.argv[1]
replies = {
    "status": "50 75 idle 1320\n",
    "50": "50\n",
    "0": "0\n",
    "schedule": "custom\n",
    "clock 24": "24\n",
    "max 80": "80\n",
    "dark": "on\n",
}
if os.path.exists(sock_path):
    os.unlink(sock_path)
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(5)
s.bind(sock_path)
s.listen(8)
for _ in range(len(replies)):
    conn, _ = s.accept()
    data = conn.recv(256).decode("utf-8", "replace").strip()
    conn.sendall(replies.get(data, "failed\n").encode("utf-8"))
    conn.close()
s.close()
' "$sock_path" &
mock_pid=$!
trap 'kill "$mock_pid" 2>/dev/null || true; wait "$mock_pid" 2>/dev/null || true; rm -rf "$sock_home"' EXIT INT TERM
for _ in $(seq 1 30); do
  [ -S "$sock_path" ] && break
  sleep 0.05
done
if [ ! -S "$sock_path" ]; then
  kill "$mock_pid" 2>/dev/null || true
  wait "$mock_pid" 2>/dev/null || true
  rm -rf "$sock_home"
  echo "fail live socket setup: mock socket did not bind at $sock_path" >&2
  exit 1
fi
for cmd in "" "50" "0" "schedule" "clock 24" "max 80" "dark"; do
  out=$(mktemp)
  err=$(mktemp)
  if [ -z "$cmd" ]; then
    CFFIXED_USER_HOME="$sock_home" "$BIN" >"$out" 2>"$err"
  else
    # shellcheck disable=SC2086
    CFFIXED_USER_HOME="$sock_home" "$BIN" $cmd >"$out" 2>"$err"
  fi
  code=$?
  if [ "$code" -ne 0 ] || [ -s "$err" ]; then
    echo "fail live socket cmd '$cmd': exit $code"
    cat "$err" >&2
    fail=$((fail + 1))
  else
    want=""
    case "$cmd" in
      "") want="50%" ;;
      "50") want="50" ;;
      "0") want="0" ;;
      "schedule") want="custom" ;;
      "clock 24") want="24" ;;
      "max 80") want="max 80" ;;
      "dark") want="on" ;;
    esac
    if [ -n "$want" ] && ! grep -F -q "$want" "$out"; then
      echo "fail live socket cmd '$cmd': stdout missing '$want'"
      cat "$out" >&2
      fail=$((fail + 1))
    fi
  fi
  rm -f "$out" "$err"
done
wait "$mock_pid" 2>/dev/null || true
rm -rf "$sock_home"
trap - EXIT INT TERM

# Live mock socket error-response tests for warmth doctor (empty close and partial non-newline bytes).
doc_sock_home=$(mktemp -d /tmp/wcli-doc.XXXXXX)
doc_sock_dir="$doc_sock_home/Library/Application Support/warmth"
mkdir -p "$doc_sock_dir"
doc_sock_path="$doc_sock_dir/warmthd.sock"
python3 -c '
import os, socket, sys
sock_path = sys.argv[1]
if os.path.exists(sock_path):
    os.unlink(sock_path)
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(5)
s.bind(sock_path)
s.listen(4)
# Case A: accept and immediately close (0 bytes)
conn, _ = s.accept()
_ = conn.recv(256)
conn.close()
# Case B: send partial non-newline bytes and close
conn, _ = s.accept()
_ = conn.recv(256)
conn.sendall(b"partial")
conn.close()
s.close()
' "$doc_sock_path" &
doc_mock_pid=$!
trap 'kill "$doc_mock_pid" 2>/dev/null || true; wait "$doc_mock_pid" 2>/dev/null || true; rm -rf "$doc_sock_home"' EXIT INT TERM
for _ in $(seq 1 30); do
  [ -S "$doc_sock_path" ] && break
  sleep 0.05
done
if [ ! -S "$doc_sock_path" ]; then
  kill "$doc_mock_pid" 2>/dev/null || true
  wait "$doc_mock_pid" 2>/dev/null || true
  rm -rf "$doc_sock_home"
  echo "fail doctor mock socket setup: mock socket did not bind at $doc_sock_path" >&2
  exit 1
fi
doc_a_out=$(mktemp)
doc_a_err=$(mktemp)
CFFIXED_USER_HOME="$doc_sock_home" HOME="$doc_sock_home" "$BIN" doctor >"$doc_a_out" 2>"$doc_a_err"
doc_a_code=$?
if [ "$doc_a_code" -ne 0 ] || ! grep -F -q "daemon: running (error: failed)" "$doc_a_out"; then
  echo "fail doctor empty close: exit $doc_a_code"
  cat "$doc_a_out" >&2
  cat "$doc_a_err" >&2
  fail=$((fail + 1))
fi
rm -f "$doc_a_out" "$doc_a_err"

doc_b_out=$(mktemp)
doc_b_err=$(mktemp)
CFFIXED_USER_HOME="$doc_sock_home" HOME="$doc_sock_home" "$BIN" doctor >"$doc_b_out" 2>"$doc_b_err"
doc_b_code=$?
if [ "$doc_b_code" -ne 0 ] || ! grep -F -q "daemon: running (error: failed)" "$doc_b_out" || grep -F -q "partial" "$doc_b_out"; then
  echo "fail doctor partial reply: exit $doc_b_code"
  cat "$doc_b_out" >&2
  cat "$doc_b_err" >&2
  fail=$((fail + 1))
fi
rm -f "$doc_b_out" "$doc_b_err"
wait "$doc_mock_pid" 2>/dev/null || true
rm -rf "$doc_sock_home"
trap - EXIT INT TERM

if [ "$fail" -ne 0 ]; then
  echo "$fail failed"
  exit 1
fi
echo "cli ok"
