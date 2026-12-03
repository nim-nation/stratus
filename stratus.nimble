version       = "0.2.0"
author        = "stratus"
description   = "Backend framework for Nimony: typed DI, HTTP values, router and runtime"
license       = "MIT"
srcDir        = "src"

# One package, three layers. The layers are modules, not packages: dep must
# never import http/serve, and ci/check_nif_closure.sh enforces it.
requires "nim >= 0.6.4"
