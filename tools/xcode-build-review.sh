#!/bin/sh
# First build phase of the Budgie target, in every configuration. It stops the build unless
# the build-reviewer passed this exact commit and nothing has changed since.
set -eu
cd "$SRCROOT"
if ! /usr/bin/python3 tools/guard.py build-check; then
  echo "error: Budgie needs a passed build review of this exact commit. See Safeguards in README.md. For fake data, build Budgie Dev instead."
  exit 1
fi
