## stratus/dep — compatibility shim.
##
## The injection kernel lives in the `vessel` package now. Keep importing
## `stratus/dep` only in existing code; new code should `import vessel`.
##
## This module will be removed in stratus 1.0.

import vessel
export vessel
