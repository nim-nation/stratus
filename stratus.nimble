version       = "0.5.1"
author        = "stratus"
description   = "HTTP framework for Nimony: typed routers, values and runtime (DI via vessel, JSON via jot)"
license       = "MIT"
srcDir        = "src"

# One package: http + serve. The HTTP layer knows vessel (DI) and jot (JSON);
# it must never import siphon or breeze. ci/check_nif_closure.sh enforces the
# boundary.
requires "nim >= 0.6.5"
requires "vessel >= 0.1.0"
requires "jot >= 0.1.0"
