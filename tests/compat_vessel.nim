## Helper for test_dep_compat: this module imports vessel directly, so the
## test only passes if stratus/dep exports the very same Key[T] type.

import std/result
import vessel

proc compatGet*[T](r: Resolver; k: Key[T]): Result[T, DepError] =
  r.get(k)
