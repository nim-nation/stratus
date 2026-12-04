version       = "0.3.0"
author        = "stratus"
description   = "HTTP framework for Nimony: typed routers, values and runtime (DI via vessel)"
license       = "MIT"
srcDir        = "src"

# One package: http + serve, plus a dep shim over vessel. http and serve
# must never import siphon or breeze. ci/check_nif_closure.sh enforces the
# boundary.
requires "nim >= 0.6.4"
requires "vessel >= 0.1.0"
