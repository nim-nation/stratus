#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
"$root/ci/check_nif_closure.sh"
"$root/ci/check_middleware_purity.sh"
"$root/ci/check_kernel_independence.sh"
"$root/run-tests.sh"
