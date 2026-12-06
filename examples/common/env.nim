## Shared boot helper for the stratus examples. This is application policy,
## not library API: a missing or invalid `.env` exits with a safe message.

import std/[syncio, result]
import loam

proc failEnv*(errors: seq[EnvError]) {.noreturn.} =
  for e in errors:
    echo "env: ", $e
  quit 1

proc loadOrExit*(paths: seq[string]): Env =
  case loadEnv(paths)
  of Ok(env): result = env
  of Err(errors): failEnv(errors)

proc valueOrExit*[T](r: Result[T, EnvError]): T =
  case r
  of Ok(v): result = v
  of Err(e):
    echo "env: ", $e
    quit 1