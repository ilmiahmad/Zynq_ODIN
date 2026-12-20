#!/usr/bin/env bash
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
printf 'XSim logs: %s\n' "$work"
cd "$work"
xvlog "$root"/*.v
xvlog -sv "$root/tbench.sv"
test=tbench
xelab -timescale 1ns/1ps "$test" -s "$test"
timeout 600 xsim "$test" -runall >"$test.log"
tail -12 "$test.log"
grep -q 'All tests passed' "$test.log"
if grep -Eq 'Skipping|Fatal:|ERROR:' "$test.log"; then exit 1; fi
