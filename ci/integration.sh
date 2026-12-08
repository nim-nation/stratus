#!/bin/sh
# Integration stage: real servers + curl (each script owns its fixed port).
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
"$root/tests/integration.sh"
"$root/tests/inertia_integration.sh"
# inertia_extras exercises the live/session demos above; it moves with
# them to nim-nation/examples.
"$root/tests/http_features_integration.sh"
