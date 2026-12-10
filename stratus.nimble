version       = "0.6.1"
author        = "nim-nation"
description   = "HTTP framework for Nimony: typed routers, values and runtime (DI via vessel, JSON via jot)"
license       = "MIT"
srcDir        = "src"

# One package: http + serve. The HTTP layer knows vessel (DI) and jot (JSON);
# it must never import siphon or breeze. ci/check_nif_closure.sh enforces the
# boundary.
requires "nim >= 0.6.5"
requires "https://github.com/nim-nation/vessel#v0.1.0"
requires "https://github.com/nim-nation/jot#v0.1.0"
requires "https://github.com/nim-nation/glyph#v0.1.0"
